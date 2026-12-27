"""The frame's own app (Samsung "Custom" content source, docs/WAKE.md E16).

The panel always runs it: pictures are never pushed over MDC (the "Mobile"
source's content.json) any more. The panel asks for its pictures. On
every start and every wake it asks ``/panel/next`` what to show, how long to
sleep and whether to keep the Wi-Fi on; it draws the picture, sets its own
alarm (``webapis.epaper.setScheduleWakeupTime``) and goes to sleep. That
alarm is what the MDC on-timer could never be on firmware 1130.7, so the
economy mode works through the app, and in the online mode changes no
longer depend on Wake-on-LAN.

The alarms cannot be cancelled and the launcher sometimes reinstalls and
restarts the app as it goes to sleep, so the app keeps no plan of its own:
whenever it wakes, for whatever reason, it asks again.

After a sleep with the Wi-Fi off the panel boots cold and the launcher
mostly does not start the app: the server does, over MDC. A cold boot
alone leaves the screen as it is, while the app at every start drew its
picture again (~40 s of blinking). So for such a sleep the app sets the
alarms for every economy check up to the next change at once. Left alone
at a check with nothing new the panel draws Samsung's loading screen by
itself and went back to sleep in the middle of it (2026-12-20: the picture
gone, a dim screen with the loading dots); starting the app at every check
(``CHECK_REDRAWS``) would redraw the picture each time, and is off. At the
last of those alarms the app sets the next ones (and Tizen's alarm for it,
so it starts by itself, PLAN 2.6j). Its new page is white, so at every
start the server has it draw its picture again (``redraw``).

With ``base_screen_resolution`` "always" in its config.xml the app's page is
2560x1440, so it gets the very picture the Mobile source shows (passthrough
or our dither, whatever the settings render) and shows it 1:1.

The server builds and signs the package itself (panel_package.py) with the
Samsung certificates made for this panel, uploaded once to its data
directory. A new package is built whenever its files (config.xml,
index.html) or the server's address change; the app then reboots the panel
so the launcher installs it. The app's logic (``app.js``) comes from the
server at every start, so most changes need no new package.

When the panel does not run the app (a fresh panel, or one that fell back to
another source and fetched content.json) the server points its launcher at
the app and starts it over MDC (``0xC7 82 <url>``, ``0xC7 81 01``).
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import json
import logging
import re
from datetime import UTC, datetime, time, timedelta
from pathlib import Path
from typing import TYPE_CHECKING, Literal
from zoneinfo import ZoneInfo

from PIL import Image
from pydantic import BaseModel

from .device import MdcConnectionError, MdcError
from .device.mdc import CONTENT_SOURCE_CUSTOM
from .panel_package import CertificateInfo, Certificates, sign_package
from .progress import Stage
from .schedule import in_quiet_hours, next_check, quiet_hours

if TYPE_CHECKING:
    from .service import FrameService
    from .store import ContentInfo

log = logging.getLogger(__name__)

APP_KEY = "panel_app"
WIDGET = "Frame"
# On the charger the app stays awake and asks this often.
POLL = timedelta(seconds=10)
# A change is being prepared: ask again after this.
RETRY = timedelta(seconds=15)
# The panel's alarm reaches a week ahead at most (604800 s).
MAX_AHEAD = timedelta(days=7) - timedelta(hours=1)
# No word from the app this long after its alarm: the wake was missed.
MISSED_AFTER = timedelta(minutes=15)
# JS keeps running up to ~130 s after goToSleep(), and an alarm due before
# the panel is really down is lost (E16): never sleep for less than this.
MIN_SLEEP = timedelta(minutes=5)
# The alarms the app sets for one sleep with the Wi-Fi off at most: the
# economy checks before the next change (every hour there can be more: the
# server starts the app at the last one set, and it sets the next ones).
MAX_ALARMS = 12
# After a sleep with the Wi-Fi off the panel boots cold, and the launcher
# does not start the app when it finds the same version on the server (E16):
# MDC 0xC7 81 01 does (5 of 5 within 10 s), so this is the usual way, not a
# fallback. Tried this long after the alarm, then every ``KICK_EVERY`` until
# the wake is missed.
KICK_AFTER = timedelta(seconds=60)
KICK_EVERY = timedelta(minutes=2)
# The launcher asks for ``sssp_config.xml`` some 20-25 s after a cold boot
# (an alarm rings 20-40 s early, so before the alarm's time) and then waits:
# it never starts the app itself, with the server up or down (2026-11-05,
# 12.5 minutes after the button). Its question is the moment the panel can
# take a start: the app asks ~10 s later instead of ``KICK_AFTER`` after the
# alarm (nights of 2026-11-04/05: ~80 s lost at every change). An alarm
# counts this long before its time: the panel's clock still ran 152 s and
# 256 s fast at the checks of 2026-12-20 (13:57:45 for 14:00), which two
# minutes took for the button.
RING_EARLY = timedelta(minutes=5)
# Tizen's own alarm starts the app at the last alarm of a sleep (app.js
# launchAlarms), 82 s after the launcher's question on 2026-12-20. Silent
# this long after it the server starts the app: on 2026-12-22 the launcher
# asked at 20:55:46 for the 21:00 change, Tizen's alarm did not start the
# app, and ``KICK_AFTER`` after 21:00 the panel was asleep again (it stays
# up ~5.5 min), so the picture did not change.
SELF_START_WAIT = timedelta(seconds=90)
# An economy check with nothing new: left alone the panel stays up ~5.5 min
# with the Wi-Fi on (app.js AUTO_SLEEP, the panel refuses shorter) and goes
# back to sleep without redrawing.
# The server puts it to sleep over MDC this long after the launcher's
# question instead (2026-11-05, Mateusz: an empty check cost ~1% of the
# battery). A launcher question this long after the alarm's time is not its
# wake (the button).
EMPTY_SLEEP_AFTER = timedelta(seconds=15)
# Off since 2026-11-05 21:00: the camera saw the picture gone after the MDC
# sleep, the screen a flat yellow with a faint ghost of it (an e-paper
# refresh cut short; app.js had moved Samsung's daily refresh to that very
# check). On again since 1.104.1 (Mateusz 2026-11-06 00:05): the refresh
# rides on the last alarm of a sleep, and only a check the app's "sleep"
# report says carries no refresh is put to sleep (``refresh_for``).
# Off again since 2026-11-06 02:00: the picture stopped half redrawn. A cold
# boot redraws the screen twice by itself (Samsung's loading screen, then
# the page again, 0:59:00 and 0:59:40-1:00:10 on the camera at the 01:00
# change), and the MDC sleep ~35 s after the alarm cuts into that.
EMPTY_SLEEP = False
# Left alone at an economy check with nothing new, the panel drew Samsung's
# loading screen by itself some 4 min after it woke and went to sleep ~5.5
# min after it woke, in the middle of it (2026-12-20, 16:00 and 18:00 local:
# a flat yellow, then a dim brown-grey screen with the loading dots, the
# picture gone). Starting the app at every check of a sleep with the Wi-Fi
# off, as at a change, would have it draw the picture again and put the
# panel to sleep itself, which never cut a refresh short on the camera; but
# a check with nothing new is not to touch the screen at all (Mateusz
# 2026-12-20 19:28 UTC: "pobudki na sprawdzenie … nie powinny ruszać ekranu
# jeżeli nie ma zmiany obrazu"), so it stays off and the checks are off in
# his settings until a check is seen to leave the screen alone.
CHECK_REDRAWS = False
EMPTY_CHECK_FOR = timedelta(minutes=3)
# Woken by its alarm this long before a change (the alarm rings 20-40 s
# early, the panel's clock ran 138 s fast on 2026-11-06): the change is
# made at once. The app waits for the answer this long at most.
CHANGE_EARLY = timedelta(minutes=3)
# In the economy mode every wake is a cold boot (two refreshes, ~4 min up):
# woken this long before a change, the change is made at once rather than
# at a second wake for it (2026-11-15/16: woken at 20:49 for 21:00, the
# change came at a wake of its own 11 minutes later).
CHANGE_EARLY_DEEP = timedelta(minutes=15)
CHANGE_EARLY_WAIT = 20.0
# The panel's own clock (webapis.timer, the one its alarms go by) gains in
# a sleep with the Wi-Fi off: ~0.76 % (654 s in a day's sleep 2026-11-16,
# 2026-11-15 the same, ~7.5 h at 20:56 2026-11-14, "rings 20-40 s early"
# after hourly checks). The app sets it right when it is 2 min off or more
# (app.js setClock, at most hourly), so the server sets each such alarm
# later by what the clock gains until then, and learns the rate from the
# app's "clock" reports (``AppState.clock_gain``). Until it has: this one.
CLOCK_GAIN = 0.0076
# A rate read over less than this is too coarse (the clock reads to 1 s).
CLOCK_LEARN_AFTER = timedelta(hours=6)
# A rate further than this share from ``CLOCK_GAIN`` is no rate: a clock set
# by hand, a reset to 2024, or one the panel set right by itself somewhere in
# between (2026-12-17 and 20: 0.05 % and 0.10 % over three days of checks,
# where a sleep of its own gave 0.70-0.76 %). Those two brought the learnt
# rate down to 0.61 %, and the alarm of 2026-12-22 rang 4 min early.
CLOCK_GAIN_NEAR = 0.15
# The app sets the panel's clock when it is off by this much (CLOCK_RIGHT_MS).
CLOCK_SET_OFF = timedelta(minutes=2)
# An alarm rings this long before its time, as it did before the clock was
# made up for (``RING_EARLY``, Tizen's start alarm 30 s later, app.js).
ALARM_LEAD = timedelta(seconds=30)
# Alarms cannot be cancelled. The button during the day sets the evening's
# alarm anew, by a clock set right since: the old one, made up for a longer
# sleep, rings minutes after the change, boots the panel again and the same
# picture is drawn once more (2026-12-20 20:05 and 21:04, 2026-12-24 21:05).
# One change, one alarm: a second one seconds after it (the plan reckoned
# anew, since 2026-12-24; a spare for the change after, 2026-12-25 to 27)
# passed unheard at the wake of the first and came round again once the
# clock was set back, the likely cause of a wake at 21:10 (2026-12-27).
# One that passes while the app runs does nothing, so the app stays up past
# those due within ``HOLD_MOST``, by ``HOLD_PAST``. An alarm as far as
# ``RUNG_AHEAD`` ahead of the panel's clock at a wake is the one that rang.
HOLD_MOST = timedelta(minutes=15)
HOLD_PAST = timedelta(minutes=1)
HOLD_POLL = timedelta(seconds=20)
# Samsung's refresh rides on the last alarm by its hour and minute. Its old
# minute came round again in such a stay, the clock set right by then, and
# the screen was drawn once more (2026-12-26 21:08): meanwhile the refresh is
# out of the way, this far off. And the last alarm keeps to the refresh's
# minute when it is this near: the minute moves no more from day to day by
# the clock's gain being learnt, and there is nothing to stay up for.
PARK_AFTER = timedelta(hours=12)
SAME_MINUTE = timedelta(seconds=60)
RUNG_AHEAD = timedelta(minutes=2)
# Samsung's daily screen refresh rides on the last alarm of a sleep (app.js
# refreshAt), by the hour and minute of the panel's clock. Set right as it
# goes to sleep, that clock passes that hour and minute twice in a day's
# sleep when it gains: once at the alarm, and once ~10 min after it went
# to sleep (2026-11-17: woke at 21:10 for nothing, refresh moved to 21:10
# with the alarm). That first wake is left alone (no app, no redraw); the
# panel goes back to sleep by itself. Counted this long around it.
REFRESH_BEFORE = timedelta(minutes=2)
REFRESH_AFTER = timedelta(minutes=7)
# "Obudź ramkę" keeps the woken app awake (asking every ``POLL``) this long.
KEEP_AWAKE = timedelta(minutes=10)
# "Sprawdź stan" keeps it up this long after it asks: a picture sent right
# after the look gets there at its next question, with no wait for the panel
# to go down and no Wake-on-LAN (2026-11-01). The look's question counts
# within ``LOOK_FOR``.
LOOK_AWAKE = timedelta(minutes=2)
LOOK_FOR = timedelta(minutes=4)
# "Głęboki sen": the frame sleeps with the Wi-Fi off for up to this long.
REST_MAX = timedelta(days=3)
# Resting, the app asks again: a wake this close around an alarm set before
# the rest (alarms cannot be cancelled, E16), or this soon after it was put
# to sleep (the launcher restarts it at goToSleep now and then), puts it back
# to sleep; any other one is the button, which ends the rest.
STRAY_BEFORE = RING_EARLY
STRAY_AFTER = timedelta(minutes=12)
REST_SETTLE = timedelta(minutes=5)
# After the button's cold boot (any sleep with the Wi-Fi off: a rest, the
# economy mode, quiet hours, or unplugged) the launcher seldom starts the app
# (E16): the server looks for the panel over MDC this often and starts it.
# Asleep with the Wi-Fi off the panel is not on the network, so a look costs
# nothing but a failed connection.
BUTTON_LOOK_EVERY = timedelta(minutes=1)
# While the app is awake the server reads the battery over MDC (Tizen's
# systeminfo fails on the panel) at most this often.
BATTERY_EVERY = timedelta(minutes=10)
BATTERY_TIMEOUT = 10.0
# The panel does not run the app: point its launcher at it and start it this
# often while it is not asking (a panel asleep simply does not answer).
NUDGE_EVERY = timedelta(minutes=5)
# Awake, told to ask again within a minute, and silent this long: the app
# hung or quit, and 0xC7 81 01 restarts it. A few tries, then the panel is
# most likely asleep (unplugged: it sleeps at once, E8).
SILENT_AFTER = timedelta(minutes=3)
# An app that finds no server sleeps this long before it tries again (app.js
# ``offline``: 15 minutes after the first failure, ~20 s of attempts).
OFFLINE_RETRY = timedelta(minutes=15, seconds=30)
# Heard this long before the server started at most: silent since because
# the server was away (an update, a restart of the NAS).
SERVER_AWAY = timedelta(hours=1)
SILENT_KICKS = 3
# Told to sleep, the app's JS runs on up to ~130 s after goToSleep() (E16).
# A start over MDC in that time raced the sleep (2026-10-30): the panel went
# down halfway through the launcher's restart, and afterwards the app never
# ran again, though the panel answered MDC and every start was acknowledged.
# No start this soon after a sleep answer (the app may wait a minute for a
# refresh first) or after its sleep report, and none once the app asked.
GOING_DOWN = timedelta(minutes=3)
DOWN_AFTER_REPORT = timedelta(seconds=150)
# That many starts acknowledged over MDC without a question from the app:
# it is stuck (the launcher takes it for running and only brings it to the
# front). A new version makes the launcher install it afresh and start it;
# at most this often.
FROZEN_STARTS = 2
REINSTALL_EVERY = timedelta(minutes=30)
# A reboot for a newer package that did not happen (the app still asks
# with the older one): told again this much later, at most this many times.
REBOOT_RETRY = timedelta(minutes=10)
REBOOT_TRIES = 3
# Every MDC session keeps the panel up: starting a stuck app every few
# minutes kept it awake all night on battery (2026-10-30, 97 % to 58 %).
# Past ``FROZEN_STARTS`` on battery the starts space out, doubling from
# ``NUDGE_EVERY`` up to this.
BACKOFF_MAX = timedelta(hours=1)
# Still no word this long after the reinstall: the panel's whole web
# runtime is stuck (2026-10-30: not even the launcher fetched
# sssp_config.xml for hours, and MDC has no restart, 0x11 02 is NAKed).
# Put into deep sleep over MDC (network standby off, power off), the panel
# boots afresh at its next alarm or the button, which a sleep with the
# Wi-Fi off always ends in (E16), and the server starts the app then.
DOWN_AFTER_REINSTALL = timedelta(minutes=10)
# Awake, the app is heard from at least this often: a question every 10 s on
# the charger, a minute at most while it waits, progress reports during a
# long download. Silent longer it may well be asleep after all (unplugged,
# the panel sleeps at once, E8), so "Obudź ramkę" and a picture wake it.
HEARD_EVERY = timedelta(seconds=90)
# Server-built packages count from here, above the ones signed by hand (1.x).
FIRST_BUILD = (2, 0, 0)
# Warn in the iOS app this long before the certificates expire.
CERTIFICATES_WARN = timedelta(days=60)
# The panel needs an icon; any small PNG will do (1x1 white).
ICON = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYGAAAAAEAAH2FzhVAAAAAElFTkSuQmCC"
)
# Unplugged, the panel sleeps at once without the Wi-Fi and without a word to
# the app (E8, 2026-10-29): nothing but the button would wake it. So on the
# charger the app keeps spare alarms (in the economy mode just the next
# change or check, 2026-11-04) at every half hour (at least
# ``SPARE_LEAD`` ahead, an alarm due as the panel goes down being lost, E16):
# unplugged, the next one wakes it, the server starts the app, and from then
# on it sleeps the usual way. Alarms cannot be cancelled: the ones left ring
# once more after the app went back to sleep, which costs a wake each.
SPARE_EVERY = timedelta(minutes=30)
SPARE_LEAD = timedelta(minutes=5)
SPARE_ALARMS = 2
# A screenshot ordered on battery: the wake it is taken at lasts this much
# longer (the app takes it a minute after drawing the wake's picture and
# 100 s after its start at the earliest, ~0.3 MB to send; app.js).
CAPTURE_AWAKE = timedelta(minutes=4)
# A full-colour (passthrough) picture goes to the app as a JPEG (4:4:4): ~1 MB
# instead of 3-4 MB of PNG over the panel's weak Wi-Fi (60-215 KB/s), and
# the loss does not show (E16). A dithered one, a handful of inks, stays the
# lossless PNG.
JPEG_QUALITY = 95
DITHERED_COLOURS = 16
# The app reports when it has downloaded a picture and put it on the page;
# after a push the progress bar waits for that this long at most.
SHOWN_WAIT = 300.0
# The frame's "next" button reaches the app as ArrowRight (E18): one press
# is the next work; presses closer than this are one.
BUTTON_EVERY = timedelta(seconds=15)


_CLOCK = re.compile(r"\d\d:\d\d:\d\d")


def _launch_set(launch: object) -> bool:
    """A "sleep" report's ``launch``: Tizen's alarm to start the app was set
    (``{"ok": true, "set": ["08:20:30"]}``, an error in place of a time)."""
    if not isinstance(launch, dict) or launch.get("ok") is not True:
        return False
    times = launch.get("set")
    if not isinstance(times, list):
        return False
    return any(isinstance(t, str) and _CLOCK.fullmatch(t) for t in times)


def _refresh_for(data: dict[str, object], state: AppState | None = None) -> str | None:
    """A "sleep" report's ``refreshFor`` (ms), when the refresh was set or
    already there (``refresh`` null or ok). One of the alarms as sent
    (``AppState.alarm_ms``, the panel's clock) is that alarm's own time."""
    at, refresh = data.get("refreshFor"), data.get("refresh")
    if not isinstance(at, int | float) or isinstance(at, bool):
        return None
    if refresh is not None and not (isinstance(refresh, dict) and refresh.get("ok") is True):
        return None
    if state is not None and int(at) in state.alarm_ms:
        index = state.alarm_ms.index(int(at))
        if index < len(state.wakes):
            return state.wakes[index]
    return datetime.fromtimestamp(at / 1000, UTC).isoformat(timespec="seconds")


class AppState(BaseModel):
    active: bool = False  # the panel's content comes from our app
    seen_at: str | None = None  # the app's last question (ISO)
    build: str | None = None  # the installed package's version
    code: str | None = None  # the version of the logic it ran (app.js)
    screen: str | None = None  # the page as the app sees it, e.g. "2560x1440@1"
    asleep: bool = False  # told to sleep at its last question
    wake_at: str | None = None  # when its alarm wakes it (ISO)
    # Every alarm set for this sleep (ISO), the first one ``wake_at``.
    wakes: list[str] = []
    shown: str | None = None  # the picture on the screen (file_id), as the app says
    standby: bool = True  # network standby through that sleep
    missed_wake: str | None = None  # an alarm it did not show up for
    reboot_for: str | None = None  # the package version it last rebooted to install
    reboot_at: str | None = None  # when it was told to, for that version (ISO)
    reboot_tries: int = 0  # times told to, for that version
    installed_at: str | None = None  # the server last started it over MDC (ISO)
    mode: str | None = None  # the power mode it went to sleep in
    slept_at: str | None = None  # told to sleep (ISO)
    # Asleep deeply although it was to keep the Wi-Fi on (or stay up):
    # unplugged, the panel sleeps at once and Wake-on-LAN does not wake it,
    # even when it shows up on the Wi-Fi again (E8, 2026-10-29), or a look
    # found it off the Wi-Fi. Only the button (or an alarm still set) wakes it.
    wifi_lost: bool = False
    # "Głęboki sen" until ``rest_until``, or switched off (no alarm at all):
    # the Wi-Fi off, no changes, only the button ends it.
    rest_until: str | None = None
    off: bool = False
    rested_at: str | None = None  # put to sleep for it (None: not yet)
    # The app set Tizen's alarm to start itself at the last alarm of this
    # sleep (its "sleep" report, PLAN 2.6j): the server does not start it
    # on the launcher's question there, only ``KICK_AFTER`` later if silent.
    self_start: bool = False
    # Alarms set before the rest, still to ring (they cannot be cancelled).
    stray: list[str] = []
    # Spare alarms set on the charger (ISO), for a frame unplugged.
    spare: list[str] = []
    # The owner asked for a screenshot (ISO), not taken yet: on the charger
    # at the next question, on battery at the next wake (it stays up for it).
    capture_asked: str | None = None
    # An empty check put to sleep over MDC (``EMPTY_SLEEP_AFTER``): the alarm
    # it rang at (ISO), until the panel shows up again. Whether its later
    # alarms survive that sleep: "untested", "works", "failed" (it did not
    # wake at the next one; not done again).
    empty_sleep_at: str | None = None
    empty_sleep: Literal["untested", "works", "failed"] = "untested"
    # The alarm Samsung's daily refresh rides on this sleep (ISO), as its
    # "sleep" report says (app.js since 1.104.1). None: not said, an empty
    # check is left alone (a sleep mid-refresh, 2026-11-05 21:00, yellow).
    refresh_for: str | None = None
    # The alarms as sent to the app (ms, the panel's clock), ``wakes`` in
    # the panel's terms: its clock gains in a deep sleep (``CLOCK_GAIN``).
    alarm_ms: list[int] = []
    # Every alarm set and still to ring, of older plans too (ms, the panel's
    # clock), and the one Samsung's refresh was last set to (``HOLD_MOST``).
    set_ms: list[int] = []
    refresh_ms: int | None = None
    # The app last set the panel's clock right (ISO), and what the clock
    # gains per second as learnt from its reports (None: ``CLOCK_GAIN``).
    clock_set_at: str | None = None
    clock_gain: float | None = None


class AppHello(BaseModel):
    """What the app says when it asks (all optional: old builds say less)."""

    reason: str = "start"  # start, resume, wake, poll, retry, late, up
    build: str | None = None
    code: str | None = None
    screen: str | None = None
    battery: int | None = None  # percent
    charging: bool | None = None  # the charger is in (getBatteryPowerSource), full or not
    shown: str | None = None  # file_id on the screen, "" for none
    now: int | None = None  # the panel's own clock, ms since 1970


class NextAnswer(BaseModel):
    """What the app does next. ``sleep``: draw ``image``, set the alarm to
    ``wake_ms`` and sleep with network standby ``standby``; ``stay``: draw
    and ask again in ``wait_s`` (on the charger); ``wait``: a change is
    being prepared, ask again in ``wait_s``; ``reboot``: restart the panel,
    so the launcher installs the package the server now offers."""

    action: Literal["sleep", "stay", "wait", "reboot"]
    file_id: str | None = None
    image: str | None = None
    title: str = ""
    wait_s: int = 0
    wake_at: str | None = None
    wake_ms: int | None = None
    # More alarms after ``wake_ms`` (a sleep with the Wi-Fi off), set at once.
    wakes_ms: list[int] = []
    # Samsung's refresh goes here for as long as the app stays up past an old
    # alarm (``PARK_AFTER``); the sleep puts it on its alarm.
    park_ms: int | None = None
    standby: Literal["ON", "OFF"] = "ON"
    code: str = ""  # app.js on the server: a different one is loaded at once
    # Take a screenshot and send it to /panel/capture (asked by the owner,
    # only with ``stay``: on the charger, or on battery kept up for it).
    capture: bool = False
    # Draw ``image`` even when the app remembers it on the screen: the app
    # just started (over MDC, by the launcher or by Tizen's alarm) and its
    # new page or the launcher's install screen drew over the picture
    # (2026-11-04, white after a server update; 2026-11-05, white all night).
    redraw: bool = False


class ScreenshotView(BaseModel):
    """The frame's screen as its app drew it (Konfiguracja → Aplikacja
    ramki → „Pokaż ekran ramki”): 640x360, on the charger at once, on
    battery at the next wake."""

    asked_at: str | None = None  # asked and not taken yet (ISO)
    taken_at: str | None = None  # the last screenshot (ISO)
    on_charger: bool = False
    wake_at: str | None = None  # asleep: its next alarm (ISO), when it takes one


class PackageInfo(BaseModel):
    version: str
    size: int
    uploaded_at: str  # when it was built
    source: str | None = None  # fingerprint of what it was built from


class AppView(BaseModel):
    """The app as the iOS app shows it."""

    active: bool
    package: PackageInfo | None
    state: AppState
    certificates: list[CertificateInfo] = []
    # The earliest expiry, when within ``CERTIFICATES_WARN`` (or past).
    certificates_expire_at: str | None = None


APP_DIR = Path(__file__).parent / "web" / "panel_app"


def app_code() -> bytes:
    return (APP_DIR / "app.js").read_bytes()


CODE_VERSION = hashlib.sha256(app_code()).hexdigest()[:10]


class PanelApp:
    def __init__(self, service: FrameService) -> None:
        self.service = service
        self.dir: Path = service.settings.data_dir / "panel-app"
        # The app was told to take the screenshot asked for (answer.capture),
        # and on battery kept up for it until then.
        self._capture_sent: datetime | None = None
        self._capture_awake_until: datetime | None = None
        # Up past an old alarm (``_hold``), its alarms given already.
        self._holding = False
        self._button_at: datetime | None = None
        self.contact = asyncio.Event()  # set at every question of the app
        self.contacts = 0  # questions so far, to wait for the next one
        self.heard_at: datetime | None = None  # the last question or report
        self.awake_until: datetime | None = None
        self._look_until: datetime | None = None  # "Sprawdź stan" waits for a question
        self.sleep_requested = False
        self.restart_requested = False
        self._kicked: datetime | None = None
        self._woken_for: str | None = None  # the alarm woken for over the network
        self._alarm_wake: asyncio.Task[None] | None = None
        self._nudged: datetime | None = None
        self._looked: datetime | None = None  # for the button in a rest
        self._silent_kicks = 0
        self._unanswered = 0  # starts acknowledged over MDC since the last question
        self._reinstalled: datetime | None = None
        self._reinstall_pending = False  # reinstalled, and not heard from since
        self._sleep_reported: datetime | None = None  # its last "sleep" report
        self._kick_error: MdcError | None = None  # why the last start failed
        self._next_alarm: datetime | None = None  # as the status shows it
        self.started_at = datetime.now(UTC)  # this server's start
        self._restart_wake: asyncio.Task[None] | None = None
        self.certificates = Certificates(self.dir / "certs")
        self._images: dict[str, str] = {}  # file_id -> the path the app gets
        self._shown: dict[str, asyncio.Event] = {}
        self._waiting: set[asyncio.Task[None]] = set()
        self.empty_sleep_after = EMPTY_SLEEP_AFTER.total_seconds()
        self.change_early_wait = CHANGE_EARLY_WAIT
        self.self_start_wait = SELF_START_WAIT.total_seconds()
        self._self_starting = False
        self._early: asyncio.Task[object] | None = None

    # -- persisted state ------------------------------------------------------

    @property
    def state(self) -> AppState:
        return AppState.model_validate(self.service.library.get_state(APP_KEY, {}))

    def _save(self, state: AppState) -> None:
        self.service.library.keep_state(APP_KEY, state.model_dump(mode="json"))
        self.service.power.publish_status()

    @property
    def active(self) -> bool:
        return self.state.active

    def asleep(self) -> bool:
        state = self.state
        return state.active and state.asleep

    def awake(self, now: datetime | None = None) -> bool:
        """Running and heard from lately: it asks again within seconds. Not
        told to sleep but silent longer than ``HEARD_EVERY`` does not count."""
        state = self.state
        if not state.active or state.asleep:
            return False
        heard = self.heard_at or (datetime.fromisoformat(state.seen_at) if state.seen_at else None)
        return heard is not None and (now or datetime.now(UTC)) - heard < HEARD_EVERY

    def note_down(self, now: datetime) -> None:
        """Told to sleep and down for sure by now (``GOING_DOWN``), though no
        "sleep" report came: the status says it sleeps, not "online" until
        a look finds the panel gone (10 s for MDC to give up, and only when
        someone looks). An "online" from after it went down (the button,
        found by a look) stays."""
        state = self.state
        if not (state.active and state.asleep) or state.slept_at is None:
            return
        if self._going_down(now):
            return
        status = self.service.status.status
        if status.power_state != "online":
            return
        down = datetime.fromisoformat(state.slept_at) + GOING_DOWN
        if status.last_seen is not None and datetime.fromisoformat(status.last_seen) > down:
            return
        log.info("the frame's app went to sleep at %s without a word: asleep", state.slept_at)
        self.service.status.note_sleep(deep=not state.standby, now=now)

    def silent_since(self, now: datetime) -> datetime | None:
        """The panel answered MDC at the last look, but the app has not been
        heard from for ``SILENT_AFTER``: since when. Not while it goes down
        after being told to sleep (the panel answers for a while then)."""
        state = self.state
        if not state.active or self.service.status.status.power_state != "online":
            return None
        if _settling(state, now) or self._going_down(now):
            return None
        heard = self.heard_at or (datetime.fromisoformat(state.seen_at) if state.seen_at else None)
        if heard is None or now - heard < SILENT_AFTER:
            return None
        return heard

    def wakes_at(self, now: datetime | None = None) -> datetime | None:
        """When the sleeping app's alarm wakes it next (the last one once
        all have passed)."""
        state = self.state
        alarms = _alarms(state)
        if not (state.active and state.asleep and alarms):
            return None
        now = now or datetime.now(UTC)
        return next((a for a in alarms if a > now), alarms[-1])

    def alarms_rang(self, start: datetime, end: datetime) -> int:
        """How many of the alarms set for this sleep rang in ``(start, end]``."""
        state = self.state
        return sum(start < a <= end for a in _alarms(state)) if state.active else 0

    def deep_asleep(self) -> bool:
        """Asleep with the Wi-Fi off: only its alarm or the button wakes it."""
        state = self.state
        return state.active and state.asleep and not state.standby

    def mode_pending(self) -> str | None:
        """The power mode was changed while the app sleeps: it switches to
        it (returned) at its alarm or the button, not before; out of the
        economy mode's deep sleep nothing reaches it sooner."""
        state = self.state
        mode = self.service.player.settings.power_mode
        if not (state.active and state.asleep) or state.mode in (None, mode):
            return None
        return mode

    # -- the package ----------------------------------------------------------

    def package(self) -> PackageInfo | None:
        try:
            info = PackageInfo.model_validate_json((self.dir / "package.json").read_text())
        except (OSError, ValueError):
            return None
        return info if self.package_path().is_file() else None

    def package_path(self) -> Path:
        return self.dir / f"{WIDGET}.wgt"

    def package_files(self, version: str) -> dict[str, bytes]:
        """What goes into the package: the page, the fallback copy of the
        logic, config.xml with ``version`` and where the server is."""
        config = (APP_DIR / "config.xml").read_text()
        config = re.sub(r'version="[^"]*" viewmodes', f'version="{version}" viewmodes', config)
        where = (
            f'window.FRAME_SERVER = "{self.service.settings.base_url()}";\n'
            f'window.FRAME_BUILD = "{version}";\n'
        )
        return {
            "app.js": app_code(),
            "config.js": where.encode(),
            "config.xml": config.encode(),
            "icon.png": ICON,
            "index.html": (APP_DIR / "index.html").read_bytes(),
        }

    def source(self) -> str:
        """What a package depends on: a change means a new one. Not app.js,
        which the app loads from the server anyway."""
        digest = hashlib.sha256()
        for part in (
            (APP_DIR / "config.xml").read_bytes(),
            (APP_DIR / "index.html").read_bytes(),
            self.service.settings.base_url().encode(),
        ):
            digest.update(hashlib.sha256(part).digest())
        return digest.hexdigest()[:12]

    def ensure_package(self) -> PackageInfo | None:
        """The package for the current files and address, built and signed
        here when it is missing or out of date (and the certificates are
        there); a new version makes the app reboot the panel to install it."""
        current = self.package()
        source = self.source()
        if (current is not None and current.source == source) or not self.certificates.present():
            return current
        version = _next_version(current.version if current else None)
        try:
            data = sign_package(self.package_files(version), self.certificates)
        except (OSError, ValueError) as err:
            log.warning("could not build the frame's app: %s", err)
            return current
        return self.store_package(data, version, source)

    def _rebuild_package(self) -> PackageInfo | None:
        """The same package with the next version: the launcher installs it
        and starts the app afresh. None without the certificates."""
        current = self.package()
        if current is None or not self.certificates.present():
            return None
        version = _next_version(current.version)
        try:
            data = sign_package(self.package_files(version), self.certificates)
        except (OSError, ValueError) as err:
            log.warning("could not build the frame's app: %s", err)
            return None
        return self.store_package(data, version, self.source())

    def store_certificates(
        self, author: bytes, distributor: bytes, password: bytes, new_author: bool = False
    ) -> AppView:
        """The Samsung certificates (once, and again when renewed): kept in
        the data directory, and a package built with them at once."""
        self.certificates.save(author, distributor, password, new_author)
        state = self.state
        if state.active:
            # Whatever ran so far, the next tick points the panel at the app
            # built with these and starts it; the app is back at its question.
            state.active = False
            self._save(state)
        self._nudged = None
        current = self.package()
        if current is not None and current.source is not None:
            # Signed with other certificates: build again.
            current.source = None
            (self.dir / "package.json").write_text(current.model_dump_json())
        self.ensure_package()
        self.service.power.publish_status()
        return self.view()

    def certificates_warning(self, now: datetime) -> str | None:
        """When the certificates expire, if that is soon (or past)."""
        expires = self.certificates.expires_at()
        if expires is None or expires - now > CERTIFICATES_WARN:
            return None
        return expires.isoformat(timespec="seconds")

    def store_package(self, data: bytes, version: str, source: str | None = None) -> PackageInfo:
        """A signed package; the app reboots the panel to install it at its
        next question (``answer``)."""
        self.dir.mkdir(parents=True, exist_ok=True)
        tmp = self.dir / f"{WIDGET}.wgt.part"
        tmp.write_bytes(data)
        tmp.replace(self.package_path())
        info = PackageInfo(
            version=version,
            size=len(data),
            uploaded_at=datetime.now(UTC).isoformat(timespec="seconds"),
            source=source,
        )
        (self.dir / "package.json").write_text(info.model_dump_json())
        log.info("panel app package %s (%d bytes) stored", version, len(data))
        return info

    def sssp_config(self) -> str | None:
        info = self.package()
        if info is None:
            return None
        return (
            '<?xml version="1.0" encoding="UTF-8"?>\n'
            f"<widget>\n<ver>{info.version}</ver>\n<size>{info.size}</size>\n"
            f"<widgetname>{WIDGET}</widgetname>\n<webtype>tizen</webtype>\n</widget>\n"
        )

    def view(self) -> AppView:
        state = self.state
        return AppView(
            active=state.active,
            package=self.package(),
            state=state,
            certificates=self.certificates.info(),
            certificates_expire_at=self.certificates_warning(datetime.now(UTC)),
        )

    # -- the app's questions --------------------------------------------------

    async def ask(self, hello: AppHello) -> NextAnswer:
        """``answer``, with the battery and charger read over MDC first when
        the last read is old (Tizen's systeminfo fails on the panel): on the
        charger the app stays awake."""
        self.ensure_package()  # the files or the address changed: a new one
        self.heard_at = datetime.now(UTC)  # asking: not started anew by a look
        status = self.service.status
        checked = status.status.checked_at
        now = datetime.now(UTC)
        stale = checked is None or now - datetime.fromisoformat(checked) >= BATTERY_EVERY
        if stale and hello.charging is None and self.service.device_configured:
            try:
                await asyncio.wait_for(status.refresh(force=True), BATTERY_TIMEOUT)
            except (TimeoutError, MdcError) as err:
                log.info("no battery reading for the app: %s", err)
        await self._change_early(hello, now)
        waiting = self.service.power.state.pending_push
        answer = self.answer(hello)
        if waiting and answer.action != "reboot" and answer.file_id not in (None, hello.shown):
            self._deliver(answer)
        return answer

    async def _change_early(self, hello: AppHello, now: datetime) -> None:
        """Woken for a change a little before its time: the new picture at
        once. Waiting for the time cost a redraw of the old picture first
        (2026-11-06 01:00 on the camera: launcher screen, old picture, new
        picture, ~1 min longer up). Waits ``CHANGE_EARLY_WAIT`` at most for
        the picture; a slower one is still shown, the app asks again."""
        if hello.reason not in ("start", "wake"):
            return
        player = self.service.player
        if player.busy or self.service.power.state.pending_push:
            return
        state = player.state
        if state.hold is not None and state.hold.active(now):
            return
        due = state.next_change_at
        early = (
            CHANGE_EARLY_DEEP
            if self.service.player.settings.power_mode == "economy"
            else CHANGE_EARLY
        )
        if due is None or not timedelta(0) < datetime.fromisoformat(due) - now <= early:
            return
        log.info("woken for the change at %s: shown now", due)
        task = asyncio.create_task(player.next_early())
        self._early = task  # keep a reference until it ends
        await asyncio.wait({task}, timeout=self.change_early_wait)

    def _deliver(self, answer: NextAnswer) -> None:
        """The picture that waited for the panel goes to it now (it woke:
        the button, an alarm): the progress bar in the iOS app shows its
        download and refresh as for a picture sent."""
        assert answer.file_id is not None
        progress = self.service.progress
        if not progress.active:
            from .notifications import shown_item_id

            origin = self.service.player.state.last_change_origin
            content = self.service.store.current()
            same = content is not None and content.file_id == answer.file_id
            item_id = shown_item_id(content) if same else None
            progress.begin(
                answer.title,
                render=False,
                start=Stage.DOWNLOADING,
                origin=origin,
                item_id=item_id,
            )
        progress.advance(Stage.DOWNLOADING)
        self.follow(answer.file_id)
        log.info("the waiting picture %s goes to the frame's app", answer.file_id)

    def answer(self, hello: AppHello, now: datetime | None = None) -> NextAnswer:
        """What the app shows and does next; it asked, so it is awake."""
        service = self.service
        now = now or datetime.now(UTC)
        # Started over MDC since its last question: the launcher showed its
        # install screen over the picture, which the new page does not know.
        started = self._unanswered > 0 and hello.reason == "start"
        if hello.reason == "start" and not started:
            # The launcher (or Tizen's alarm, PLAN 2.6j) started it, not the
            # server: after a cold boot that is what the test looks for.
            log.info("the frame's app started without a start over MDC")
        self._note_contact(hello, now)
        if hello.now:
            service.status.note_clock(hello.now, now)
        content = service.store.current()
        power = service.power
        if power.state.pending_push:
            # It waited for the panel: it stays until the next change.
            power.mark_pending(False)
            service.player.postpone(now)
        common: dict[str, object] = {"code": CODE_VERSION}
        if content is not None:
            common |= {
                "file_id": content.file_id,
                "image": f"{service.settings.base_url()}{self.image_path(content)}",
                "title": content.title,
            }
            if hello.reason == "start" and hello.shown:
                # Any start is a new, white page, whoever started it: the
                # server over MDC, the launcher or Tizen's alarm (2026-11-05,
                # white all night after self-starts at checks with nothing new).
                common["redraw"] = True
                if hello.shown == content.file_id:
                    log.info("the frame's app started: it draws %s again", content.file_id)
        if self._resting(now, still_up=hello.reason == "up"):
            return self._rest(now, common)
        if self.restart_requested:
            self.restart_requested = False
            return self._reboot(None, now, common)
        package = self.package()
        newer = package is not None and hello.build and hello.build != package.version
        if newer and package is not None and self._reboot_due(package.version, now):
            return self._reboot(package.version, now, common)
        if power.change_due(now):
            return self._awake(NextAnswer(action="wait", wait_s=_s(RETRY), **common))
        if self._look_until is not None:
            if now < self._look_until and not self.sleep_requested:
                until = now + LOOK_AWAKE
                self.awake_until = max(self.awake_until or until, until)
            self._look_until = None
        awake = self.awake_until is not None and now < self.awake_until
        charger = service.status.status.power_source == "ac"
        capture = self._capture_due(now, charger)
        if capture and not charger and not self.sleep_requested:
            # Ordered from the iOS app: up a little longer at this wake.
            self._capture_awake_until = now + CAPTURE_AWAKE
        up = self._capture_awake_until
        awake = awake or (up is not None and now < up)
        if not self.sleep_requested and (awake or charger):
            answer = NextAnswer(action="stay", wait_s=_s(POLL), **common)
            if capture:
                self._capture_sent = now
                answer.capture = True
                log.info("the frame's app is asked for a screenshot")
            spare = self._spare(now) if charger else []
            if spare:
                answer.wake_ms = _ms(spare[0])
                answer.wakes_ms = [_ms(a) for a in spare[1:]]
            return self._awake(answer)
        wake = self.next_wake(now)
        if wake - now < MIN_SLEEP:
            # Too close to sleep for: stay up for it.
            wait = min(60, max(_s(RETRY), int((wake - now).total_seconds())))
            return self._awake(NextAnswer(action="wait", wait_s=wait, **common))
        standby = not self._deep(now)
        alarms = [wake] if standby else self.alarms(now, wake)
        alarm_ms = (
            [_ms(a) for a in alarms]
            if standby
            else self._as_set(self._on_refresh(self._on_panel(alarms, now)))
        )
        hold = None if standby or self.sleep_requested else self._hold(now, alarm_ms)
        if hold is not None:
            answer = NextAnswer(action="stay", wait_s=_s(HOLD_POLL), **common)
            if not self._holding:
                # The alarms at once, should the panel go down meanwhile.
                self._holding = True
                answer.wake_ms, answer.wakes_ms = alarm_ms[0], alarm_ms[1:]
                answer.park_ms = _ms(now + PARK_AFTER)
                state = self.state
                _note_set(state, alarm_ms)
                self._save(state)
                log.info(
                    "the frame stays up until %s: an old alarm or Samsung's refresh is due",
                    hold.isoformat(timespec="seconds"),
                )
            return self._awake(answer)
        self._holding = False
        self.sleep_requested = False
        self.awake_until = None
        self._capture_awake_until = None
        state = self.state
        state.asleep = True
        state.wake_at = wake.isoformat(timespec="seconds")
        new_wakes = [a.isoformat(timespec="seconds") for a in alarms]
        state.stray = _still_to_ring(state, new_wakes, now)
        state.wakes = new_wakes
        state.standby = standby
        state.mode = self.service.player.settings.power_mode
        state.slept_at = now.isoformat(timespec="seconds")
        state.wifi_lost = False
        state.self_start = False  # until its "sleep" report says so
        state.refresh_for = None  # likewise
        state.alarm_ms = alarm_ms
        _note_set(state, alarm_ms)
        self._save(state)
        return NextAnswer(
            action="sleep",
            wake_at=state.wake_at,
            wake_ms=state.alarm_ms[0],
            wakes_ms=state.alarm_ms[1:],
            standby="ON" if standby else "OFF",
            **common,
        )

    # -- "Głęboki sen" and "Wyłącz ramkę" ---------------------------------------

    def request_rest(self, now: datetime, until: datetime | None) -> None:
        """Sleep with the Wi-Fi off until ``until`` (at most ``REST_MAX``),
        or with no alarm at all (None, "Wyłącz ramkę"), from the app's next
        question on. Only the button (or the end) wakes it; the schedule's
        changes wait."""
        state = self.state
        state.off = until is None
        state.rest_until = (
            None if until is None else min(until, now + REST_MAX).isoformat(timespec="seconds")
        )
        state.rested_at = None
        self._save(state)
        self.awake_until = None
        self.sleep_requested = False
        log.info(
            "frame %s",
            "switched off" if until is None else f"to deep sleep until {state.rest_until}",
        )

    def end_rest(self, why: str) -> None:
        state = self.state
        if not (state.off or state.rest_until):
            return
        state.off = False
        state.rest_until = None
        state.rested_at = None
        state.stray = []
        self._save(state)
        log.info("frame rest over: %s", why)

    def rest_pending(self) -> bool:
        """A rest asked for, not yet slept into."""
        state = self.state
        return (state.off or state.rest_until is not None) and state.rested_at is None

    def _resting(self, now: datetime, still_up: bool = False) -> bool:
        """Whether this question gets the rest's sleep: asked for and not
        over yet, and the app does not ask because of the button
        (``still_up``: it asks because the panel never went down)."""
        state = self.state
        if not (state.off or state.rest_until):
            return False
        if (
            state.rest_until is not None
            and now >= datetime.fromisoformat(state.rest_until) - MIN_SLEEP
        ):
            self.end_rest("its end")
            return False
        if state.rested_at is None or still_up:
            return True
        if now - datetime.fromisoformat(state.rested_at) < REST_SETTLE:
            return True  # restarted by the launcher as it went to sleep
        strays = [datetime.fromisoformat(a) for a in state.stray]
        if any(a - STRAY_BEFORE <= now <= a + STRAY_AFTER for a in strays):
            return True  # an old alarm rang: back to sleep
        self.end_rest("the button")
        return False

    def _rest(self, now: datetime, common: dict[str, object]) -> NextAnswer:
        state = self.state
        until = datetime.fromisoformat(state.rest_until) if state.rest_until else None
        # Whatever alarms were set so far still ring (minus the ones past).
        set_before = {a.isoformat(timespec="seconds") for a in _alarms(state) if a > now}
        strays = {a for a in state.stray if datetime.fromisoformat(a) + STRAY_AFTER > now}
        if state.rested_at is None:
            strays |= set_before
        state.stray = sorted(strays)
        state.rested_at = now.isoformat(timespec="seconds")
        state.asleep = True
        state.wake_at = state.rest_until
        state.wakes = [state.rest_until] if state.rest_until else []
        state.standby = False
        state.mode = self.service.player.settings.power_mode
        state.slept_at = state.rested_at
        state.wifi_lost = False
        state.self_start = False  # until its "sleep" report says so
        state.refresh_for = None  # likewise
        state.alarm_ms = self._on_panel([until], now) if until else []
        _note_set(state, state.alarm_ms)
        self._save(state)
        return NextAnswer(
            action="sleep",
            wake_at=state.rest_until,
            wake_ms=state.alarm_ms[0] if state.alarm_ms else None,
            standby="OFF",
            **common,
        )

    def _on_panel(self, alarms: list[datetime], now: datetime) -> list[int]:
        """Alarms of a sleep with the Wi-Fi off as the app sets them (ms):
        by the panel's clock, which gains in that sleep (``CLOCK_GAIN``),
        each ``ALARM_LEAD`` early. The app sets the clock right as it goes
        to sleep when it is ``CLOCK_SET_OFF`` off by then (app.js); else it
        keeps gaining from the last time it was set."""
        state = self.state
        gain = _clock_gain(state)
        since = now
        if state.clock_set_at is not None:
            set_at = min(datetime.fromisoformat(state.clock_set_at), now)
            off = gain * (now - set_at).total_seconds()
            if abs(off) < CLOCK_SET_OFF.total_seconds():
                since = set_at
        return [
            _ms(a - ALARM_LEAD + timedelta(seconds=gain * (a - since).total_seconds()))
            for a in alarms
        ]

    def _on_refresh(self, alarm_ms: list[int]) -> list[int]:
        """The last alarm within the minute Samsung's refresh is set to, when
        it is no more than ``SAME_MINUTE`` out of it."""
        refresh_ms = self.state.refresh_ms
        if refresh_ms is None:
            return alarm_ms
        tz = self.service.player.settings.tz()
        last = datetime.fromtimestamp(alarm_ms[-1] / 1000, tz)
        at = datetime.fromtimestamp(refresh_ms / 1000, tz)
        first = last.replace(hour=at.hour, minute=at.minute, second=5, microsecond=0)
        kept = min(max(last, first), first + timedelta(seconds=50))
        if abs(kept - last) > SAME_MINUTE or (len(alarm_ms) > 1 and _ms(kept) <= alarm_ms[-2]):
            return alarm_ms
        return [*alarm_ms[:-1], _ms(kept)]

    def _as_set(self, alarm_ms: list[int]) -> list[int]:
        """Each alarm at the very moment one is set for already, when that is
        no more than ``SAME_MINUTE`` off. Reckoned anew at every question it
        came out a little later or earlier, and the app, which sets each
        moment once, set one more: two for one change since 2026-12-24."""
        near = int(SAME_MINUTE.total_seconds() * 1000)
        standing = self.state.set_ms
        kept: list[int] = []
        for alarm in alarm_ms:
            nearest = min(standing, key=lambda a: abs(a - alarm), default=alarm)
            kept.append(nearest if abs(nearest - alarm) <= near else alarm)
        return kept

    def _forget_rung(self, state: AppState, now: datetime) -> None:
        """Drops the alarms that rang or passed. At a wake the panel's clock
        is ahead by what it gained in the sleep; the app sets it right a
        moment later, and what had passed by the fast clock comes round
        again: only the first of them, the one that rang, is done with
        (2026-12-27: of two a few seconds apart the second is the likely
        cause of the wake at 21:10, after the change at 21:01)."""
        if state.asleep:
            clock = now
            if state.clock_set_at is not None and not state.standby:
                spent = (now - datetime.fromisoformat(state.clock_set_at)).total_seconds()
                clock += timedelta(seconds=_clock_gain(state) * max(0.0, spent))
            ahead = _ms(clock + RUNG_AHEAD)
            left = sorted(a for a in {*state.set_ms, *state.alarm_ms} if a > _ms(now))
            state.set_ms = left[1:] if left and left[0] <= ahead else left
            self._holding = False
        else:
            passed = _ms(now - HOLD_PAST)
            state.set_ms = [a for a in state.set_ms if a > passed]

    def _hold(self, now: datetime, alarm_ms: list[int]) -> datetime | None:
        """Up until then before a sleep with the Wi-Fi off, past the alarms
        of older plans due soon (``HOLD_MOST``), and past the minute the
        refresh moves to: set before it, it wakes the panel the same evening
        (2026-11-17 21:10; left where it was it does not, 2026-11-18)."""
        state = self.state
        past = _ms(now)
        near = int(HOLD_PAST.total_seconds() * 1000)
        due = [
            datetime.fromtimestamp(a / 1000, UTC)
            for a in state.set_ms
            if a > past - near and all(abs(a - own) > near for own in alarm_ms)
        ]
        if state.refresh_ms is not None:
            tz = self.service.player.settings.tz()
            old, new = (
                datetime.fromtimestamp(ms / 1000, tz) for ms in (state.refresh_ms, alarm_ms[-1])
            )
            if (old.hour, old.minute) != (new.hour, new.minute):
                at = now.astimezone(tz).replace(
                    hour=new.hour, minute=new.minute, second=0, microsecond=0
                )
                due.append(at if at + HOLD_PAST > now else at + timedelta(days=1))
        until = [a + HOLD_PAST for a in due if a - now <= HOLD_MOST]
        return max(until, default=None)

    def _note_clock(self, data: dict[str, object], now: datetime) -> None:
        """The app's "clock" report: the panel's clock was ``before_s`` off
        and was set right (``after_s`` ~0). Off since the last time it was
        set: what it gains per second, the next alarms made up for it."""
        state = self.state
        before, after = data.get("before_s"), data.get("after_s")
        if not isinstance(before, int | float) or isinstance(before, bool):
            return
        if state.clock_set_at is not None:
            spent = now - datetime.fromisoformat(state.clock_set_at)
            if spent >= CLOCK_LEARN_AFTER:
                gain = before / spent.total_seconds()
                if _is_rate(gain):
                    old = state.clock_gain
                    known = old is not None and _is_rate(old)
                    state.clock_gain = (old + gain) / 2 if known and old is not None else gain
                    log.info(
                        "the panel's clock gained %+d s in %.1f h (%.2f %%), counted as %.2f %%",
                        before,
                        spent.total_seconds() / 3600,
                        gain * 100,
                        state.clock_gain * 100,
                    )
        right = isinstance(after, int | float) and abs(after) < CLOCK_SET_OFF.total_seconds()
        if data.get("ok") is True and right:
            state.clock_set_at = now.isoformat(timespec="seconds")
        self._save(state)

    def alarms(self, now: datetime, wake: datetime) -> list[datetime]:
        """The alarms for a sleep with the Wi-Fi off: ``wake`` and every
        economy check after it up to the next change."""
        settings = self.service.player.settings
        change = self.service.power.next_change_wake(now)
        alarms = [wake]
        while alarms[-1] < change and len(alarms) < MAX_ALARMS:
            check = next_check(alarms[-1], settings)
            alarms.append(check if check is not None and check < change else change)
        return [a for a in alarms if a - now <= MAX_AHEAD]

    def _reboot_due(self, version: str, now: datetime) -> bool:
        """Reboot for ``version``: once, and again ``REBOOT_RETRY`` later
        while the app still runs the older one (the answer may not have
        reached it: 2026-11-04 18:58, a queue of questions after a restart
        of the server, and the app slept instead), at most ``REBOOT_TRIES``
        times, so a package that does not install cannot keep the panel
        rebooting."""
        state = self.state
        if state.reboot_for != version:
            return True
        if state.reboot_tries >= REBOOT_TRIES or state.reboot_at is None:
            return False
        return now - datetime.fromisoformat(state.reboot_at) >= REBOOT_RETRY

    def _reboot(self, version: str | None, now: datetime, common: dict[str, object]) -> NextAnswer:
        """The app reboots the panel (``webapis.systemcontrol.rebootDevice``):
        for a newer package (``version``), which the launcher installs at the
        cold boot, or for "Uruchom ponownie" from the iOS app (None). The
        launcher does not start the app after it, so ``tick`` does over MDC
        (E16, tested 2026-10-28). Once per version, so a package that does
        not install cannot keep the panel rebooting."""
        state = self.state
        if version is not None:
            state.reboot_tries = state.reboot_tries + 1 if state.reboot_for == version else 1
            state.reboot_for = version
            state.reboot_at = now.isoformat(timespec="seconds")
        state.asleep = True
        state.wake_at = now.isoformat(timespec="seconds")  # back in a minute
        state.wakes = []
        state.shown = None  # the boot and the install draw over it
        self._save(state)
        if version is None:
            log.info("panel app %s reboots the panel, as asked from the app", state.build)
        else:
            log.info("panel app %s reboots to install %s", state.build, version)
        return NextAnswer(action="reboot", **common)

    def _awake(self, answer: NextAnswer) -> NextAnswer:
        state = self.state
        if state.asleep:
            state.asleep = False
            self._save(state)
        return answer

    def _note_contact(self, hello: AppHello, now: datetime) -> None:
        state = self.state
        if not state.active:
            log.info("the panel runs the Frame app (%s)", hello.build)
        state.active = True
        state.seen_at = now.isoformat(timespec="seconds")
        package = self.package()
        if hello.build and package is not None and hello.build != package.version:
            # The launcher checks the version as the panel goes to sleep and
            # installs (and redraws) whatever sssp_config.xml offers (E16).
            log.warning(
                "the panel runs Frame app %s but the server offers %s: it will reinstall",
                hello.build,
                package.version,
            )
        state.build = hello.build or state.build
        state.code = hello.code or state.code
        state.screen = hello.screen or state.screen
        if hello.shown is not None:
            state.shown = hello.shown or None
        self._forget_rung(state, now)
        state.asleep = False
        state.wifi_lost = False
        state.missed_wake = None
        self._woke_after_empty_sleep(state, now)
        self._save(state)
        self._silent_kicks = 0
        self._unanswered = 0
        self._reinstall_pending = False
        self.heard_at = now
        self.service.status.note_app(now, hello.battery, hello.charging)
        self.contacts += 1
        self.contact.set()
        self.contact = asyncio.Event()

    def report(self, event: str, data: dict[str, object]) -> None:
        """What the app did: drew a picture, set its alarm, fell asleep, failed."""
        text = json.dumps(data, ensure_ascii=False)[: 12000 if event == "probe" else 600]
        if event not in ("sleep", "visibility"):
            self.heard_at = datetime.now(UTC)  # hidden as it goes down is no sign of life
        if event == "error":
            log.warning("panel app: %s", text)
        else:
            log.info("panel app %s: %s", event, text)
        if event == "sleep":
            self._sleep_reported = datetime.now(UTC)
            self.service.status.note_sleep(deep=not self.state.standby)
            self.service.status.battery.auto_sleep(data.get("autoSleep"))
            state = self.state
            state.self_start = _launch_set(data.get("launch")) or state.self_start
            state.refresh_for = _refresh_for(data, state)
            at = data.get("refreshFor")
            if state.refresh_for is not None and isinstance(at, int | float):
                state.refresh_ms = int(at)
            self._save(state)
        elif event == "clock":
            self._note_clock(data, datetime.now(UTC))
        elif event == "progress":
            loaded, total = data.get("loaded"), data.get("total")
            if isinstance(loaded, int | float) and isinstance(total, int | float) and total > 0:
                self.service.progress.note_download(loaded / total)
        elif event == "wifi":
            self.service.status.note_wifi(data)
        elif event == "key":
            self._button(data)
        elif event == "shown":
            self.service.status.note_drawn()
            file_id = str(data.get("file_id", ""))
            state = self.state
            if file_id and state.shown != file_id:
                state.shown = file_id
                self._save(state)
                self._tell_shown(file_id)
            shown = self._shown.pop(file_id, None)
            if shown is not None:
                shown.set()

    def _button(self, data: dict[str, object]) -> None:
        """The "next" button on the frame: the next work, as the arrow in
        the iOS app. (An app.js of 1.93-1.95 sent the key code as ``code``.)"""
        if data.get("type") != "keydown":
            return
        if data.get("key") != "ArrowRight" and 39 not in (data.get("key_code"), data.get("code")):
            return
        now = datetime.now(UTC)
        if self._button_at is not None and now - self._button_at < BUTTON_EVERY:
            return
        self._button_at = now
        log.info("the frame's next button: the next work")
        player = self.service.player
        player.set_hold(None)
        try:
            self.service.background(player.next("button"))
        except RuntimeError:  # no event loop (a test calling report directly)
            log.warning("the frame's next button: no event loop")

    @property
    def capture_path(self) -> Path:
        return self.dir / "screenshot.jpg"

    def ask_capture(self, now: datetime | None = None) -> ScreenshotView:
        """A screenshot at least a minute after the app's last drawing: on
        the charger at its next question (every 10 s), on battery at its
        next wake, which then lasts ``CAPTURE_AWAKE`` longer (2026-11-05,
        Mateusz: "zamówienie" zrzutu przy kolejnym budzeniu). Kept over a
        restart of the server."""
        now = now or datetime.now(UTC)
        state = self.state
        state.capture_asked = now.isoformat()
        self._save(state)
        self._capture_sent = None
        return self.screenshot(now)

    def _capture_due(self, now: datetime, charger: bool) -> bool:
        """Asked for and not sent to the app yet: on the charger, again
        ``CAPTURE_AWAKE`` after a try that brought nothing; on battery once
        per wake (a failing app would keep the frame up for good)."""
        if self.state.capture_asked is None:
            return False
        sent = self._capture_sent
        if sent is None:
            return True
        if charger:
            return now - sent >= CAPTURE_AWAKE
        slept = self.state.slept_at
        return slept is not None and sent < datetime.fromisoformat(slept)

    def screenshot(self, now: datetime | None = None) -> ScreenshotView:
        now = now or datetime.now(UTC)
        state = self.state
        taken = None
        if self.capture_path.exists():
            taken = datetime.fromtimestamp(self.capture_path.stat().st_mtime, UTC)
        asked = datetime.fromisoformat(state.capture_asked) if state.capture_asked else None
        if asked is not None and taken is not None and taken >= asked:
            asked = state.capture_asked = None
            self._save(state)
        wake = self.wakes_at(now) if state.asleep else None
        return ScreenshotView(
            asked_at=asked.isoformat(timespec="seconds") if asked else None,
            taken_at=taken.isoformat(timespec="seconds") if taken else None,
            on_charger=self.service.status.status.power_source == "ac",
            wake_at=wake.isoformat(timespec="seconds") if wake else None,
        )

    def save_capture(self, data: bytes) -> bool:
        """The screenshot the app took when asked; False when not a JPEG."""
        if not data.startswith(b"\xff\xd8"):
            log.warning("panel app capture: not a JPEG (%d bytes)", len(data))
            return False
        self.dir.mkdir(parents=True, exist_ok=True)
        tmp = self.capture_path.with_suffix(".part")
        tmp.write_bytes(data)
        tmp.replace(self.capture_path)
        log.info("panel app capture: %d bytes", len(data))
        state = self.state
        if state.capture_asked is not None:
            state.capture_asked = None
            self._save(state)
        # Taken: on battery the next question puts it to sleep.
        self._capture_sent = self._capture_awake_until = None
        return True

    def _tell_shown(self, file_id: str) -> None:
        """The owner's phone hears of a picture new on the frame."""
        from .notifications import shown_item_id, shown_text

        service = self.service
        content = service.store.current()
        if content is not None and content.file_id != file_id:
            content = None
        title, artist = shown_text(service, content)
        service.notifier.shown(
            title, artist, service.player.state.last_change_origin, shown_item_id(content)
        )

    # -- pictures -------------------------------------------------------------

    def image_path(self, content: ContentInfo) -> str:
        """What the app downloads for ``content``: the Mobile source's picture,
        as a JPEG when it is full colour."""
        path = self._images.get(content.file_id)
        if path is None:
            jpeg = self.picture(content.file_id)
            path = (
                f"/panel/app-images/{content.file_id}.jpg"
                if jpeg is not None
                else f"/panel/images/{content.file_name}"
            )
            self._images = {content.file_id: path}  # only the current one
        return path

    def picture(self, file_id: str) -> Path | None:
        """The JPEG copy of a full-colour picture (made once); None for a
        dithered one or an unknown ``file_id``."""
        store = self.service.store
        path = store.app_image_path(file_id)
        if path.is_file():
            return path
        source = store.panel_file(file_id)
        if source is None:
            return None
        try:
            with Image.open(source) as img:
                if img.mode == "P" or img.getcolors(DITHERED_COLOURS) is not None:
                    return None
                img.convert("RGB").save(path, "JPEG", quality=JPEG_QUALITY, subsampling=0)
        except OSError as err:  # the panel gets it as it is
            log.warning("no JPEG of %s for the panel app: %s", source.name, err)
            return None
        return path

    def follow(self, file_id: str) -> None:
        """A push reached the app: the bar moves on to the refresh once the
        app has the whole picture on its page (or after ``SHOWN_WAIT``)."""
        shown = self._shown[file_id] = asyncio.Event()

        async def wait() -> None:
            try:
                await asyncio.wait_for(shown.wait(), SHOWN_WAIT)
            except TimeoutError:
                log.info("the panel app did not report %s shown", file_id)
            self._shown.pop(file_id, None)
            self.service.progress.advance(Stage.REFRESHING)

        task = asyncio.create_task(wait())
        self._waiting.add(task)
        task.add_done_callback(self._waiting.discard)

    def next_wake(self, now: datetime) -> datetime:
        """The next change (or check, in the economy mode); on battery in the
        online mode also the start of quiet hours, so the Wi-Fi goes off
        for the night."""
        service = self.service
        settings = service.player.settings
        wake = service.power.next_wake(now)
        hours = quiet_hours(settings)
        if hours is not None and not in_quiet_hours(now, settings):
            wake = min(wake, _next_at(now, hours[0], settings.tz()))
        return min(wake, now + MAX_AHEAD)

    def _deep(self, now: datetime) -> bool:
        """The Wi-Fi off through the sleep: in the economy mode, and in quiet
        hours (on the charger the app does not sleep at all)."""
        settings = self.service.player.settings
        return settings.power_mode == "economy" or in_quiet_hours(now, settings)

    async def wait_for_contact(self, timeout: float, since: int | None = None) -> bool:
        """Whether the app asks within ``timeout``; with ``since`` (a count
        of ``contacts``) a question already asked after it counts too."""
        if since is not None and self.contacts > since:
            return True
        try:
            await asyncio.wait_for(self.contact.wait(), timeout)
        except TimeoutError:
            return False
        return True

    async def panel_answers(self) -> bool:
        """Whether the panel is up: it accepts an MDC session (asleep it
        does not)."""
        try:
            async with self.service.panel.session():
                return True
        except MdcConnectionError:
            return False
        except MdcError:
            return True  # it answered, and something else went wrong

    def look(self, now: datetime) -> None:
        """ "Sprawdź stan": up ``LOOK_AWAKE`` from the app's next question
        (or now, when it is awake already); not a wake, a rest goes on."""
        if self.awake(now):
            until = now + LOOK_AWAKE
            self.awake_until = max(self.awake_until or until, until)
        else:
            self._look_until = now + LOOK_FOR

    def look_over(self) -> None:
        """The look found no app to ask: no window for a later question."""
        self._look_until = None

    def keep_awake(self, now: datetime) -> None:
        self.end_rest("woken from the app")
        self.awake_until = now + KEEP_AWAKE
        self.sleep_requested = False

    def request_restart(self) -> None:
        """ "Uruchom ponownie": the app reboots the panel at its next question."""
        self.restart_requested = True
        self.sleep_requested = False

    def request_sleep(self) -> None:
        """ "Uśpij ramkę": the app sleeps at its next question."""
        self.end_rest("put to sleep from the app")
        self.awake_until = None
        self.sleep_requested = True

    async def tick(self, now: datetime) -> None:
        """Keep the app running: start it after its alarm when it does not
        ask (a cold boot after a sleep with the Wi-Fi off), restart it when it
        went silent while awake, note a wake it never showed up for, and
        point the panel at it again when it is not running or has not been
        heard of for long."""
        state = self.state
        seen = datetime.fromisoformat(state.seen_at) if state.seen_at else None
        if self.heard_at is not None and (seen is None or self.heard_at > seen):
            seen = self.heard_at  # a long download: it reports, not asks
        installed = datetime.fromisoformat(state.installed_at) if state.installed_at else None
        if installed is not None and installed <= now and (seen is None or installed > seen):
            seen = installed  # just started: not silent before it had a chance to ask
        silent = seen is None or now - seen >= SILENT_AFTER
        self.note_down(now)
        self._empty_sleep_missed(now)
        if self.wakes_at(now) != self._next_alarm:
            # An alarm rang and the panel went back to sleep: show the next.
            self._next_alarm = self.wakes_at(now)
            self.service.power.publish_status()
        # The alarm that last rang, if the app has to run for it.
        wake = self._rung(now) if state.asleep else None
        put = state.empty_sleep_at
        if wake is not None and put is not None and wake <= datetime.fromisoformat(put):
            # Up at it with nothing new and put to sleep: a picture sent
            # since waits for the next alarm, this one was not missed
            # (2026-11-05 18:00, "Ramka nie obudziła się o 18:00").
            wake = None
        missed = wake is not None and now >= wake + MISSED_AFTER
        rung = wake.isoformat(timespec="seconds") if wake is not None else None
        if state.active and missed and state.missed_wake != rung:
            state.missed_wake = rung
            self._save(state)
            log.warning("panel app did not wake at %s", rung)
        lost = (
            not state.active
            or missed
            or (not state.asleep and silent and self._silent_kicks >= SILENT_KICKS)
        )
        if self._stuck_after_reinstall():
            await self._put_down(now)
            return
        if self._backing_off(now):
            return
        if lost:
            # Whatever the launcher points at (another source, another
            # server's app): ours, started, whenever the panel answers.
            if self._nudged is None or now - self._nudged >= NUDGE_EVERY:
                self._nudged = now
                await self._nudge()
            return
        if not state.asleep:
            due = self._kicked is None or now - self._kicked >= KICK_EVERY
            if silent and due and self._silent_kicks < SILENT_KICKS:
                self._kicked = now
                self._silent_kicks += 1
                log.info("the frame's app has been silent since %s", state.seen_at)
                if not await self._kick():
                    await self._fell_asleep(now, seen)
            return
        if self._button_look_due(now):
            # Up although nothing rang: the button. Started, the app asks (a
            # rest is over, a waiting picture goes out).
            self._looked = now
            await self._kick(quiet=True)
            return
        after_alarm = wake is not None and wake + KICK_AFTER <= now
        if after_alarm and (self._kicked is None or now - self._kicked >= KICK_EVERY):
            self._kicked = now
            if not await self._kick() and state.standby and rung != self._woken_for:
                self._wake_after_alarm(rung)

    def _wake_after_alarm(self, rung: str | None) -> None:
        """Asleep in the network, the panel did not wake at its alarm: the
        alarm was gone (2026-11-02, 07:00 and 07:04 set before a wake, neither
        rang; the server only tried MDC every 2 min and the frame slept on
        with a new picture waiting). Wake-on-LAN, once for each alarm."""
        if not self.service.settings.device_mac:
            return
        if self._alarm_wake is not None and not self._alarm_wake.done():
            return
        self._woken_for = rung
        log.warning("the frame did not wake at its alarm at %s: waking it over the network", rung)

        async def wake() -> None:
            try:
                await self.service.power.reach()
            except MdcError as err:
                log.info("could not wake the frame after its alarm: %s", err)

        self._alarm_wake = asyncio.create_task(wake())

    def _rung(self, now: datetime) -> datetime | None:
        """The last alarm at or before ``now``, when the app has to run for
        it: the last one set (the app sets the next ones), or there is
        something new to show or another power mode to switch to, and at
        every check of a sleep with the Wi-Fi off (``CHECK_REDRAWS``). At any
        other (an empty check in the network) the panel is left alone."""
        state = self.state
        alarms = [a for a in _alarms(state) if a <= now]
        if not alarms:
            return None
        wake = alarms[-1]
        if wake == _alarms(state)[-1]:
            return wake
        content = self.service.store.current()
        power = self.service.power
        new = content is not None and content.file_id != state.shown
        news = new or power.state.pending_push or power.change_due(now)
        if news or self.mode_pending() is not None or self.rest_pending() or state.wifi_lost:
            return wake  # asleep without the Wi-Fi by itself: back to the usual sleep
        if state.capture_asked is not None:
            return wake  # a screenshot ordered from the iOS app
        if self._plan_changed(wake):
            return wake  # it sets the alarms of the new plan
        if CHECK_REDRAWS and not state.standby:
            return wake  # left alone the panel cuts its own loading screen short
        return None

    def _plan_changed(self, wake: datetime) -> bool:
        """The alarms after ``wake``, set by the app before this sleep, are
        not the plan now: a change added or moved, other check hours. Only
        the app sets alarms, so it is started at this check (2026-11-05: a
        change added for 22:10 while the frame slept would have waited for
        the 23:00 check). Compared as far as both lists go: a list cut at
        ``MAX_ALARMS`` is no change."""
        state = self.state
        if state.standby:
            return False
        later = [a for a in _alarms(state) if a > wake]
        if not later:
            return False
        planned = [a for a in self.alarms(wake, self.next_wake(wake)) if a > wake]
        count = min(len(later), len(planned))
        return later[:count] != planned[:count] or not planned

    def _button_look_due(self, now: datetime) -> bool:
        """Asleep with the Wi-Fi off (a rest, the economy mode, quiet hours,
        unplugged), or in the network with a picture waiting for it,
        settled, no alarm about to ring or ringing (at a check with nothing
        new the panel is left alone), and not looked for a while: time to
        see whether the button woke it."""
        if not self._button_wake(now):
            return False
        return self._looked is None or now - self._looked >= BUTTON_LOOK_EVERY

    def _button_wake(self, now: datetime) -> bool:
        """Up now, the panel was woken by the button: asleep with the Wi-Fi
        off (or in the network with a picture waiting), settled, and no
        alarm about to ring or ringing."""
        state = self.state
        waiting = self.service.power.state.pending_push
        if not state.asleep or (state.standby and not waiting):
            return False
        if self._refresh_wake(state, now):
            return False
        return not (_settling(state, now) or _near_alarm(state, now))

    def _refresh_wake(self, state: AppState, now: datetime) -> bool:
        """Up now for Samsung's screen refresh, not an alarm: its hour and
        minute come round before the alarm it rides on (``REFRESH_BEFORE``),
        about a panel's day earlier, in a sleep with the Wi-Fi off."""
        if not state.asleep or state.standby or state.refresh_for is None:
            return False
        if _near_alarm(state, now):
            return False
        gain = _clock_gain(state)
        day = timedelta(days=1) / (1 + gain)  # a day of the panel's clock
        slept = datetime.fromisoformat(state.slept_at) if state.slept_at else None
        moment = datetime.fromisoformat(state.refresh_for) - day
        while slept is not None and moment > slept:
            if moment - REFRESH_BEFORE <= now <= moment + REFRESH_AFTER:
                return True
            moment -= day
        return False

    async def panel_up(self, now: datetime) -> None:
        """The panel answered MDC (a status look): it is up. An app asleep as
        far as the server knows, or silent, is not running then (after the
        button's cold boot the launcher seldom starts it, E16): started. Not
        while it asks (it was heard just now), goes down after being told
        to sleep, or around an alarm, and not again too soon."""
        state = self.state
        # Not heard since the server started: it asks within a poll or two
        # (9 s after a restart it was started anew for nothing, 2026-11-05).
        heard = self.heard_at or self.started_at
        if not state.active or now - heard < HEARD_EVERY:
            return
        if _settling(state, now) or _near_alarm(state, now) or self._refresh_wake(state, now):
            return
        if self._kicked is not None and now - self._kicked < KICK_EVERY:
            return
        if self._backing_off(now):
            return
        self._kicked = now
        await self._kick(why="did not run although the panel is up")

    def launcher_asked(self) -> None:
        """The panel's launcher fetched ``sssp_config.xml``: started at once
        when the server would start the app anyway a little later
        (``RING_EARLY``), in the background."""
        task = asyncio.create_task(self.launcher_up(datetime.now(UTC)))
        self._waiting.add(task)
        task.add_done_callback(self._waiting.discard)

    async def launcher_up(self, now: datetime) -> None:
        """The launcher is up and waits (a cold boot: it does not start the
        app itself): the app is started now after an alarm it has to run
        for, after the button, or silent while awake. Not while it is heard
        from (the launcher also looks at some goToSleep() and restarts the
        app itself), goes down, or was started moments ago (``KICK_EVERY``);
        at a check with nothing new the panel is put to sleep over MDC."""
        state = self.state
        if self._woke_after_empty_sleep(state, now):
            self._save(state)
        heard = self.heard_at
        if not state.active or (heard is not None and now - heard < HEARD_EVERY):
            return
        if self._going_down(now) or self._backing_off(now):
            return
        if self._kicked is not None and now - self._kicked < KICK_EVERY:
            return
        if not state.asleep:
            await self.panel_up(now)
            return
        rung = self._rung(now + RING_EARLY)
        if (
            rung is not None
            and state.self_start
            and rung == _alarms(state)[-1]
            and now <= rung + RING_EARLY
        ):
            await self._self_start(rung)
            return
        if rung is not None:
            self._kicked = now
            await self._kick(why="was not started by the launcher after its alarm")
        elif self._refresh_wake(state, now):
            log.info("Samsung's screen refresh woke the frame: left alone")
        elif CHECK_REDRAWS and not state.standby and _stray_rung(state, now):
            # Left alone it would cut its own loading screen short.
            self._kicked = now
            await self._kick(why="was woken by an alarm of an older plan")
        elif self._button_wake(now):
            self._kicked = self._looked = now
            await self._kick(quiet=True)
        else:
            await self._sleep_empty_check(now)

    async def _self_start(self, rung: datetime) -> None:
        """Tizen's alarm starts the app some 30 s after the panel's; silent
        ``SELF_START_WAIT`` after the launcher's question, the server does,
        while the panel is still up."""
        if self._self_starting:
            return  # the launcher asks twice within seconds now and then
        contacts, kicked = self.contacts, self._kicked
        self._self_starting = True
        try:
            await asyncio.sleep(self.self_start_wait)
        finally:
            self._self_starting = False
        state = self.state
        if self.contacts != contacts or self._kicked != kicked:
            return
        if not state.active or not state.asleep or rung not in _alarms(state):
            return
        self._kicked = datetime.now(UTC)
        await self._kick(why="was not started by Tizen's alarm")

    def _empty_check(self, now: datetime) -> datetime | None:
        """The economy check whose alarm woke the panel just now: not the
        last alarm of the sleep (the app runs there), rung at most
        ``EMPTY_CHECK_FOR`` ago, asleep with the Wi-Fi off, on battery, no
        new package waiting."""
        state = self.state
        if not EMPTY_SLEEP:
            return None
        if not state.asleep or state.standby or state.wifi_lost or state.empty_sleep == "failed":
            return None
        if self.service.status.status.power_source == "ac":
            return None
        package = self.package()
        if package is not None and state.build is not None and state.build != package.version:
            return None  # the launcher may be installing the new package
        alarms = _alarms(state)[:-1]
        alarm = next((a for a in alarms if a - STRAY_BEFORE <= now <= a + EMPTY_CHECK_FOR), None)
        if alarm is None or state.refresh_for is None:
            return None  # an older app.js may have put the refresh on it
        if abs(datetime.fromisoformat(state.refresh_for) - alarm) < timedelta(minutes=1):
            return None  # Samsung's refresh: a sleep cuts it short
        return alarm

    async def _sleep_empty_check(self, now: datetime) -> None:
        """An economy check with nothing new: to sleep over MDC at once
        (``EMPTY_SLEEP_AFTER``), not ~5 min up with the Wi-Fi on. Its next
        alarms were set by the app before it slept; whether they survive an
        MDC sleep is watched (``empty_sleep``). Not when the app asked, was
        started, or there is something to show meanwhile; not on the
        charger (read in the same session)."""
        alarm = self._empty_check(now)
        if alarm is None:
            return
        contacts, kicked = self.contacts, self._kicked
        if self.empty_sleep_after > 0:
            await asyncio.sleep(self.empty_sleep_after)
        if self.contacts != contacts or self._kicked != kicked or self._rung(now) is not None:
            return
        woken = self.awake_until is not None and self.awake_until > now
        if self._look_until is not None or woken:
            return  # "Sprawdź stan" or "Obudź ramkę" meanwhile
        status = self.service.status
        try:
            async with self.service.panel.session() as mdc:
                try:
                    await status.read_battery(mdc)
                except MdcConnectionError:
                    raise
                except MdcError as err:
                    log.info("empty check: no battery reading (%s)", err)
                if status.status.power_source == "ac":
                    log.info("empty check at %s: on the charger, the panel stays up", alarm)
                    return
                await mdc.set_network_standby(False)
                await mdc.set_power(False)
        except MdcError as err:
            log.info("empty check at %s: could not put the panel to sleep: %s", alarm, err)
            return
        state = self.state
        state.empty_sleep_at = alarm.isoformat(timespec="seconds")
        self._save(state)
        status.note_sleep(deep=True)
        status.battery.check_slept(now + timedelta(seconds=self.empty_sleep_after), alarm)
        later = [a for a in _alarms(state) if a > alarm]
        log.info(
            "empty check at %s: the panel sleeps again over MDC at once (next alarm %s, %s)",
            alarm.isoformat(timespec="seconds"),
            later[0].isoformat(timespec="seconds") if later else None,
            state.empty_sleep,
        )

    def _woke_after_empty_sleep(self, state: AppState, now: datetime) -> bool:
        """The panel shows up (the launcher or the app) after an empty
        check's MDC sleep: at a later alarm, which therefore survived it."""
        put = state.empty_sleep_at
        if put is None or now <= datetime.fromisoformat(put) + EMPTY_CHECK_FOR:
            return False
        state.empty_sleep_at = None
        if _near_alarm(state, now) and state.empty_sleep != "works":
            state.empty_sleep = "works"
            log.info("the frame woke at its alarm after an empty check's MDC sleep: alarms survive")
        return True

    def _empty_sleep_missed(self, now: datetime) -> None:
        """Not shown up at the alarm after an empty check's MDC sleep: the
        alarms did not survive it. Not done again; asleep without the Wi-Fi
        as far as the app shows, only the button wakes it."""
        state = self.state
        put = state.empty_sleep_at
        if put is None:
            return
        later = [a for a in _alarms(state) if a > datetime.fromisoformat(put)]
        if later and now < later[0] + STRAY_AFTER:
            return
        state.empty_sleep_at = None
        if later:
            state.empty_sleep = "failed"
            self.service.status.battery.checks_stay_up()
            state.wifi_lost = True
            log.warning(
                "the frame did not wake at %s after an empty check's MDC sleep: its alarms "
                "do not survive it, empty checks are left alone from now on (the button wakes it)",
                later[0].isoformat(timespec="seconds"),
            )
        self._save(state)

    def _stuck_after_reinstall(self) -> bool:
        reinstalled = self._reinstalled
        return (
            self._reinstall_pending
            and reinstalled is not None
            and datetime.now(UTC) - reinstalled >= DOWN_AFTER_REINSTALL
        )

    async def _put_down(self, now: datetime) -> None:
        """The app stays stuck after a reinstall (``DOWN_AFTER_REINSTALL``):
        deep sleep over MDC, so the panel boots afresh at its next alarm or
        the button; asleep without the Wi-Fi as far as the app shows."""
        self._reinstall_pending = False
        try:
            async with self.service.panel.session() as mdc:
                await mdc.set_network_standby(False)
                await mdc.set_power(False)
        except MdcError as err:
            log.info("could not put the panel to sleep: %s", err)
            return
        state = self.state
        state.asleep = True
        state.standby = False
        state.wifi_lost = True  # only an alarm or the button wakes it
        kept = [a for a in state.wakes if datetime.fromisoformat(a) > now]
        state.wakes = sorted(set(kept) | set(self._spare_left(state, now)))
        state.wake_at = state.wakes[0] if state.wakes else None
        state.slept_at = now.isoformat(timespec="seconds")
        self._save(state)
        self.service.status.note_sleep(deep=True)
        log.warning(
            "the frame's app stays stuck after a reinstall: the panel sleeps deeply now and "
            "boots afresh at its next alarm (%s) or the button",
            state.wake_at,
        )

    def _backing_off(self, now: datetime) -> bool:
        """On battery, with starts unanswered past ``FROZEN_STARTS``: too soon
        for another one (``BACKOFF_MAX``), so the panel can go to sleep."""
        extra = self._unanswered - FROZEN_STARTS
        if extra <= 0 or self.service.status.status.power_source == "ac":
            return False
        gap = min(BACKOFF_MAX, NUDGE_EVERY * 2 ** (extra - 1))
        tried = [t for t in (self._kicked, self._nudged, self._looked) if t is not None]
        return bool(tried) and now - max(tried) < gap

    async def _fell_asleep(self, now: datetime, seen: datetime | None = None) -> None:
        """Not told to sleep, silent, and the panel does not answer MDC: it
        went to sleep by itself, with no alarm of ours. On the charger the
        app never sleeps, so the panel was unplugged: it sleeps at once then,
        and Wake-on-LAN does not wake it, whatever network standby says (E8;
        2026-10-29: no ARP answer at first, then UniFi showed it associated
        again on "Ch. 0" and still no magic packet woke it, the button did).
        So unplugged, only the button (or a spare alarm) wakes it, and the
        server looks for it over MDC to start the app. Asleep by itself on
        battery, the Wi-Fi decides (ARP): on it, a picture and "Obudź ramkę"
        send Wake-on-LAN.

        Silent since before this server started (``seen``): the server was
        away, not the charger. An app that finds no server sleeps until it
        tries again (app.js ``offline``, on the charger too before 1.92.1),
        and the charger stays in (2026-11-03, 22:56: a server update, the
        phone said "Na baterii" though the frame was on the charger). That
        sleep on the charger left the panel off the Wi-Fi as unplugged: no
        ping, no MDC, neither its alarms (23:00, 23:30, 00:00) nor a magic
        packet woke it. So without the Wi-Fi as far as the app shows (the
        button), but with the charger, its own alarm for the next try noted,
        and Wake-on-LAN tried once anyway."""
        status = self.service.status
        on_network = await status.look_for_panel(self._kick_error)
        away = seen is not None and self.started_at - SERVER_AWAY <= seen < self.started_at
        unplugged = status.status.power_source == "ac" and not away
        wifi = not unplugged and not away and on_network is not False
        state = self.state
        state.asleep = True
        state.standby = wifi
        state.wifi_lost = not wifi
        state.wakes = self._spare_left(state, now)
        if away and seen is not None:
            # Its own alarm for the next try (15 minutes after the first
            # failed question, app.js).
            retry = (seen + OFFLINE_RETRY).astimezone(UTC)
            if retry > now:
                state.wakes = sorted({*state.wakes, retry.isoformat(timespec="seconds")})
        state.wake_at = state.wakes[0] if state.wakes else None
        state.slept_at = None  # down already: the panel did not answer
        self._save(state)
        status.note_fell_asleep(on_network, unplugged=unplugged, wifi=wifi)
        if away:
            log.warning(
                "the frame's app fell silent while the server was away and the panel does not "
                "answer: asleep for lack of the server (on the network: %s), trying Wake-on-LAN",
                on_network,
            )
            self._wake_after_restart()
            return
        log.warning(
            "the frame's app fell silent and the panel does not answer: asleep by itself, %s",
            "in the network" if wifi else "deeply (unplugged or off the Wi-Fi: only the button)",
        )

    def _wake_after_restart(self) -> None:
        """Asleep for lack of the server: magic packets, and the app started
        once the panel answers (should the sleep be one in the network)."""
        if not self.service.settings.device_mac:
            return
        if self._restart_wake is not None and not self._restart_wake.done():
            return

        async def wake() -> None:
            try:
                await self.service.power.reach()
            except MdcError as err:
                log.info("could not wake the frame after the server's restart: %s", err)

        self._restart_wake = asyncio.create_task(wake())

    def _spare(self, now: datetime) -> list[datetime]:
        """The spare alarms the app on the charger keeps set (it sets each
        only once): in the online mode the next ``SPARE_ALARMS`` half hours
        at least ``SPARE_LEAD`` ahead; in the economy mode the next change
        (or check), so a frame unplugged sleeps without the Wi-Fi until then
        (2026-11-04 20:31: unplugged with none, it slept until the button).
        Noted as set, the future ones only."""
        if self.service.player.settings.power_mode == "economy":
            wake = self.next_wake(now)
            alarms = [wake] if wake - now >= SPARE_LEAD else []
        else:
            step = SPARE_EVERY.total_seconds()
            first = (now + SPARE_LEAD).timestamp() // step * step + step
            alarms = [datetime.fromtimestamp(first + i * step, UTC) for i in range(SPARE_ALARMS)]
        state = self.state
        kept = {a for a in state.spare if datetime.fromisoformat(a) > now}
        spare = sorted(kept | {a.isoformat(timespec="seconds") for a in alarms})
        if spare != state.spare:
            state.spare = spare
            self._save(state)
        return alarms

    @staticmethod
    def _spare_left(state: AppState, now: datetime) -> list[str]:
        """The spare alarms still to ring: what wakes a frame unplugged."""
        return [a for a in state.spare if datetime.fromisoformat(a) > now]

    def lost_wifi(self, now: datetime) -> bool:
        """A look found the panel off the Wi-Fi (no ARP answer): an app taken
        to sleep in the network, or silent for a while, is asleep without
        the Wi-Fi after all (unplugged), and Wake-on-LAN cannot reach it.
        The alarm it set still rings. Whether that changed anything."""
        state = self.state
        if not state.active or self.awake(now) or (state.asleep and not state.standby):
            return False
        if not state.asleep:
            state.wakes = self._spare_left(state, now)
            state.wake_at = state.wakes[0] if state.wakes else None
        state.asleep = True
        state.standby = False
        state.wifi_lost = True
        state.slept_at = None
        self._save(state)
        log.warning("the frame is not on the Wi-Fi: asleep without it, only the button wakes it")
        return True

    async def _kick(self, quiet: bool = False, why: str = "was silent") -> bool:
        """Start the app (or restart a hung one): selecting the Custom source
        again starts it. The launcher's address is set again first, so a
        panel left pointing elsewhere (a test server) comes back to ours.
        ``quiet``: only looking whether the panel is up (a rest). Whether the
        panel answered.

        Not sent when the app asked meanwhile (the session takes seconds to
        open on a panel just up) or was just told to sleep (``GOING_DOWN``).
        After ``FROZEN_STARTS`` starts without a question the app is
        installed afresh instead (``_reinstall``)."""
        self._kick_error = None
        contacts = self.contacts
        now = datetime.now(UTC)
        frozen = self._unanswered >= FROZEN_STARTS and (
            self._reinstalled is None or now - self._reinstalled >= REINSTALL_EVERY
        )
        if frozen and await self._reinstall():
            return True
        try:
            async with self.service.panel.session() as mdc:
                if self.contacts != contacts or self._going_down(datetime.now(UTC)):
                    log.info("the frame's app asked or goes to sleep: not started")
                    return True
                try:
                    source = f"{await mdc.content_source():02x}"
                except MdcConnectionError:
                    raise
                except MdcError:
                    source = "unknown"
                await mdc.set_custom_app_url(self.app_url())
                await mdc.set_content_source(CONTENT_SOURCE_CUSTOM)
        except MdcError as err:
            self._kick_error = err
            if not quiet:
                log.info("could not start the frame's app: %s", err)
            return not isinstance(err, MdcConnectionError)
        self._unanswered += 1
        log.info(
            "the frame's app %s: started it over MDC (source was %s, %d without an answer)",
            "woke by the button" if quiet else why,
            source,
            self._unanswered,
        )
        return True

    def _going_down(self, now: datetime) -> bool:
        """Told to sleep moments ago: its JS still runs towards goToSleep(),
        or the panel is not down yet."""
        return self.down_in(now) > 0

    def down_in(self, now: datetime) -> float:
        """Seconds until a panel told to sleep is down for sure
        (``GOING_DOWN``, ``DOWN_AFTER_REPORT``); 0 when it is not going down."""
        ends: list[datetime] = []
        if (slept := self.state.slept_at) is not None:
            ends.append(datetime.fromisoformat(slept) + GOING_DOWN)
        if (reported := self._sleep_reported) is not None:
            ends.append(reported + DOWN_AFTER_REPORT)
        return max([0.0] + [(end - now).total_seconds() for end in ends])

    async def _reinstall(self) -> bool:
        """The app does not start though the panel acknowledges every start:
        a new version of the package, and the launcher pointed at it, which
        installs it and starts it afresh (E16: 0xC7 81 01 installs at once).
        Built only once the panel answers. Whether the panel took it."""
        try:
            async with self.service.panel.session() as mdc:
                info = self._rebuild_package()
                if info is None:
                    return False
                self._reinstalled = datetime.now(UTC)
                self._reinstall_pending = True
                log.warning(
                    "the frame's app did not start after %d starts over MDC: "
                    "installing it again as %s",
                    self._unanswered,
                    info.version,
                )
                self._unanswered = 0
                await mdc.set_custom_app_url(self.app_url())
                await mdc.set_content_source(CONTENT_SOURCE_CUSTOM)
        except MdcError as err:
            self._kick_error = err
            log.info("could not install the frame's app again: %s", err)
            return False
        return True

    async def start(self, why: str) -> bool:
        """Start (or restart) the app over MDC, if the panel answers; not
        while it goes to sleep (False: try again later)."""
        if self._going_down(datetime.now(UTC)):
            return False
        return await self._kick(why=why)

    async def _nudge(self) -> None:
        """The panel does not run the app: install and start it, if the
        panel answers (asleep it does not, and is left alone)."""
        if self.ensure_package() is None:
            return
        try:
            await self.install(waking=False)
        except MdcError as err:
            log.info("could not start the frame's app: %s", err)

    # -- getting the app onto the panel -----------------------------------------

    def app_url(self) -> str:
        return f"{self.service.settings.base_url()}/panel/app"

    async def install(self, waking: bool = True) -> AppState:
        """Point the panel's launcher at the app and select it: it installs
        the package (when the version differs) and starts the app at once.
        ``waking``: Wake-on-LAN when the panel does not answer."""
        if self.ensure_package() is None:
            raise MdcError(
                "Ramka nie ma aplikacji Frame: wgraj certyfikaty Samsunga w Konfiguracji."
            )
        panel = self.service.panel
        async with panel.waking_session() if waking else panel.session() as mdc:
            await mdc.set_custom_app_url(self.app_url())
            await mdc.set_content_source(CONTENT_SOURCE_CUSTOM)
        self._unanswered += 1
        state = self.state
        state.asleep = False
        state.installed_at = datetime.now(UTC).isoformat(timespec="seconds")
        self._save(state)
        log.info("the panel's launcher points at the frame's app: started it")
        return state

    def left(self) -> None:
        """The panel fetched content.json: its launcher is on another source
        (Mobile), not the app. The next tick starts the app again. Not while
        the app sleeps (a test of Samsung's player drawing the picture)."""
        state = self.state
        if state.active and state.asleep:
            # Content pushed over MDC (0xC7 53 80) at a wake the app does not
            # run for: the source stays Custom (read 81 01 before and after,
            # 2026-11-06 22:00), and starting the app drew the launcher's
            # screen over the player's picture 5 s later (PLAN 2.6t).
            log.info("the panel fetched content.json while the app sleeps: left alone")
            return
        self._nudged = None
        if state.active:
            state.active = False
            state.asleep = False
            self._save(state)
            self.service.status.forget_wifi()
            log.warning("the panel left the frame's app (it fetched content.json)")


def _next_version(previous: str | None) -> str:
    """The next server-built version: x.y.z with z one up, from 2.0.0."""
    try:
        parts = tuple(int(p) for p in (previous or "").split("."))
    except ValueError:
        parts = ()
    if len(parts) != 3 or parts < FIRST_BUILD:
        return ".".join(map(str, FIRST_BUILD))
    return f"{parts[0]}.{parts[1]}.{parts[2] + 1}"


def _alarms(state: AppState) -> list[datetime]:
    wakes = state.wakes or ([state.wake_at] if state.wake_at else [])
    return [datetime.fromisoformat(w) for w in wakes]


def _note_set(state: AppState, alarm_ms: list[int]) -> None:
    """Remembers the alarms just given. In the caller's own copy of the
    state: saved apart, the caller's save took them away again (2026-12-26,
    the spare alarm was missing from what the server knew)."""
    state.set_ms = sorted({*state.set_ms, *alarm_ms})


def _still_to_ring(state: AppState, new: list[str], now: datetime) -> list[str]:
    """The alarms set before that a new plan leaves out: they ring all the
    same (alarms cannot be cancelled, E16), and such a wake is no button
    (2026-12-20: the 20:00 check, out of the plan since 18:48, rang at
    20:00:51 and was taken for the button)."""
    kept = {a for a in state.stray if datetime.fromisoformat(a) + STRAY_AFTER > now}
    kept |= {a for a in state.wakes if datetime.fromisoformat(a) > now}
    return sorted(kept - set(new))


def _stray_rung(state: AppState, now: datetime) -> bool:
    """An alarm of an older plan rings about now."""
    return any(
        datetime.fromisoformat(a) - STRAY_BEFORE <= now <= datetime.fromisoformat(a) + STRAY_AFTER
        for a in state.stray
    )


def _settling(state: AppState, now: datetime) -> bool:
    """Just told to sleep: still going down, or restarted by the launcher as
    it does."""
    since = state.rested_at or state.slept_at
    return since is not None and now - datetime.fromisoformat(since) < REST_SETTLE


def _near_alarm(state: AppState, now: datetime) -> bool:
    """An alarm about to ring or just rung (set now or before a rest)."""
    return any(
        datetime.fromisoformat(a) - STRAY_BEFORE <= now <= datetime.fromisoformat(a) + STRAY_AFTER
        for a in [*state.stray, *state.wakes]
    )


def _is_rate(gain: float) -> bool:
    """What the panel's clock can gain in a sleep (``CLOCK_GAIN_NEAR``)."""
    return abs(gain - CLOCK_GAIN) <= CLOCK_GAIN * CLOCK_GAIN_NEAR


def _clock_gain(state: AppState) -> float:
    """What the panel's clock gains per second: as learnt, unless what was
    learnt (before 1.145.637) is no rate."""
    learnt = state.clock_gain
    return learnt if learnt is not None and _is_rate(learnt) else CLOCK_GAIN


def _ms(moment: datetime) -> int:
    return int(moment.timestamp() * 1000)


def _s(delta: timedelta) -> int:
    return int(delta.total_seconds())


def _next_at(now: datetime, at: time, tz: ZoneInfo) -> datetime:
    local = now.astimezone(tz)
    moment = datetime.combine(local.date(), at, tzinfo=tz)
    return moment if moment > local else moment + timedelta(days=1)
