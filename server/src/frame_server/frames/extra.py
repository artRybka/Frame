"""The further frames: their settings, each one's line of works drawn
ahead, and what a frame is answered when it asks for its picture.

A frame of this kind cannot be told anything: it wakes by its own clock
(or its button), asks its one address, and sleeps for as long as the
answer says. So its next picture is always drawn before it asks, the
answer only decides whether its hour has come, and what is sent from the
app waits for its next wake.

Nothing here touches the main frame: its settings, its line and state,
when its works were last shown. A further frame keeps its own.
"""

from __future__ import annotations

import contextlib
import hashlib
import io
import json
import logging
import math
import random
import secrets
import shutil
import threading
from collections.abc import Callable, Iterable, Iterator, Mapping, Sequence
from dataclasses import dataclass
from datetime import UTC, datetime, time, timedelta
from email.utils import format_datetime
from pathlib import Path
from typing import TYPE_CHECKING, Literal
from zoneinfo import ZoneInfo

import numpy as np
from PIL import Image

from ..imaging import brightness
from ..imaging.color import linear_to_u8
from ..imaging.interest import interest_of
from ..imaging.layout import (
    Crop,
    Fit,
    Orientation,
    Plan,
    crop_box,
    load_image,
    resize_linear,
    resolve_fit,
)
from ..imaging.palette import Palette
from ..imaging.pipeline import RenderSettings, plan_for
from ..library import Item, ItemKind, ItemSummary, PlaylistRules, day_picks
from ..library.models import Framing
from . import bmp, chart, inked
from .aims import Aims, Found, Wanted, picture_of
from .kinds import KINDS, Kind
from .models import (
    Drawn,
    ExtraFrame,
    FrameDrawing,
    FrameState,
    FrameUpdate,
    FrameView,
    InkSwatch,
    NewFrame,
    Seen,
    Show,
)

if TYPE_CHECKING:
    from ..service import FrameService

log = logging.getLogger(__name__)

#: The firmware takes a sleep of a minute to a day.
SLEEP_LEAST, SLEEP_MOST = 60, 86400
#: A frame that asks this long before its change gets the change now: its
#: clock is no quartz, and a second wake for a few minutes costs battery.
SOON = timedelta(minutes=20)
#: A picture is being drawn for it (its first, one sent while it was
#: awake): it comes back for it after this long.
BACK_FOR_IT = 120
#: Its change was due and nothing was drawn: it tries again after this.
BACK_LATER = 300
#: A frame told to come back and given nothing new comes back after longer
#: each time (seconds), and after the last at its own hours again: every
#: wake costs its batteries, and a playlist may stay empty for days.
BACK_STEPS = (120, 300, 900, 3600)
#: The firmware asks twice in one wake (his OpenPaper L's first picture,
#: 2026-12-20: two questions 59 ms apart, EXPERIMENTS P1): of an
#: ``http://`` address it first looks for a redirect (`getRedirect`, with
#: the frame's headers and no ``If-None-Match``, the answer's body and
#: its sleep not read), then asks for the picture. A question this soon
#: after the last is the same wake, told the same sleep and taken for no
#: further step of `BACK_STEPS`: before, the question that counts was
#: always given the step after the one meant.
TWICE = 10.0
#: What a frame's wake takes besides its sleep: its start and its Wi-Fi,
#: and the screen's change where it took a picture. Left out of what its
#: clock is learnt from.
WAKE_TAKES = 8
CHANGE_TAKES = 30
#: Sleeps from which the frame's clock is learnt, and what is believed of it.
CLOCK_FROM = 3600
CLOCK_RANGE = (0.9, 1.1)
#: Under this many millivolts the firmware no longer changes the picture
#: (4.0 V); told of a little before.
BATTERY_LOW = 4400
#: The batteries' level for the app: none of it left where the firmware
#: stops (four cells at 1.0 V), all of it at four fresh alkaline cells'
#: 1.5 V. A rough measure: cells of another kind start lower.
BATTERY_EMPTY = 4000
BATTERY_FULL = 6000
#: A frame is late once its wake is this long past, and its clock's leave.
LATE = timedelta(minutes=30)
LATE_SHARE = 0.06
#: Batteries, 0-100, of a frame its maker's cloud speaks for: low from here.
PUSHED_LOW = 15
SHOWN_KEPT = 4000
HISTORY_KEPT = 60
#: Of those, what the app goes back through (as ``player_api``'s).
HISTORY_SHOWN = 12
#: "Opis": its letters over the main frame's for their canvas. The body is
#: some 4 mm there, 2.5 without this (13.3 inches, read from near).
TEXT_SCALE = 1.4
#: How long a work about to be drawn with its text waits for its Polish one.
POLISH_SECONDS = 60.0

#: A drawn picture's files: the panel's, the framed picture in its own
#: colours, and what is sent to a frame that is sent its pictures.
SUFFIXES = ("bmp", "jpg", "png")
#: A trial of whose dots look better, the maker's cloud's or ours: the work
#: by halves (``Inked.halves``).
HALVES = "halves"
#: Works the phone is asked to look at in one go (``frames/aims.py``).
AIMS_ASKED = 24
#: A cut moved by less than this share of the picture is the same cut: what
#: waits is not drawn again for it.
AIM_MOVED = 0.02
#: A scan of the chart is looked for among this many of his newest works.
CHART_AMONG = 8
#: The scan the frame's inks were last read from, in its folder.
CHART_SCAN = "chart-scan.jpg"
#: A scan made from the frame's page that could not be read, for the looking into.
CHART_FAILED = "chart-scan-failed.jpg"
#: What is said of inks asked to be read anew or given up while the
#: frame's look is kept (``ExtraFrames.settled``).
SETTLED = (
    "Wygląd obrazów na tej ramce jest dobrany do farb, które ma teraz. "
    "Nowy pomiar przesunąłby wszystkie barwy, dlatego jest wyłączony."
)


def utcnow() -> datetime:
    return datetime.now(UTC)


def _iso(moment: datetime) -> str:
    return moment.astimezone(UTC).isoformat(timespec="seconds")


def _parse(text: str | None) -> datetime | None:
    if not text:
        return None
    moment = datetime.fromisoformat(text)
    return moment if moment.tzinfo else moment.replace(tzinfo=UTC)


def next_change(after: datetime, frame: ExtraFrame, tz: ZoneInfo) -> datetime:
    """The frame's next change strictly after ``after``: at each of its
    times on the day of ``after``, then every ``change_every_days`` days."""
    local = after.astimezone(tz)
    times = [time.fromisoformat(t) for t in frame.change_times]
    day = local.date()
    for _ in range(3):
        for moment in times:
            slot = datetime.combine(day, moment, tzinfo=tz)
            if slot > local:
                return slot
        day += timedelta(days=frame.change_every_days)
    raise AssertionError("no change time found")  # pragma: no cover


def next_check(after: datetime, frame: ExtraFrame, tz: ZoneInfo) -> datetime | None:
    """Its next look for what the app sent: on the clock's hours."""
    every = frame.check_every_hours
    if not every:
        return None
    local = after.astimezone(tz)
    hour = (local.hour // every + 1) * every
    start = local.replace(hour=0, minute=0, second=0, microsecond=0)
    return start + timedelta(hours=hour)


def _plain(tag: str | None) -> str:
    """An entity tag as it was given, without its quotes or weakness."""
    tag = (tag or "").strip()
    return tag.removeprefix("W/").strip('"').removeprefix("etag:")


class Settled(RuntimeError):
    """The frame's inks are not to change while its look is kept."""


@dataclass
class Answer:
    """What a frame is answered."""

    frame_id: str
    status: int  # 200 with the file, 304 without
    path: Path
    etag: str
    modified: str  # an HTTP date
    sleep: int
    #: Something is to be drawn for it after this answer.
    draw: bool = False

    def headers(self) -> dict[str, str]:
        return {
            # Both, always: without a Last-Modified the firmware compares
            # two empty strings and takes a new picture for the one it has.
            "ETag": f'"{self.etag}"',
            "Last-Modified": self.modified,
            "X-OpenPaper-Sleep-Seconds": str(self.sleep),
            "Cache-Control": "no-cache",
        }


class Calibration:
    """A frame's inks as read from its chart."""

    def __init__(self, path: Path) -> None:
        self.path = path

    def palette(self) -> Palette | None:
        """The inks by their plain fields. The inks that told the chart's
        mixed fields best were his to try until 1.145.627 and are kept in
        the file for the record alone: a chequer of single dots through a
        phone's camera is not how a dither's mixes look (they gave his
        frame a violet black, 2026-12-20), and the plain inks mixing as
        light are (docs/EXPERIMENTS.md P4)."""
        if not self.path.is_file():
            return None
        try:
            return Palette.from_json(json.loads(self.path.read_text())["palette"])
        except (ValueError, KeyError, OSError) as err:
            log.warning("frame inks at %s unreadable: %s", self.path, err)
            return None

    def at(self) -> str | None:
        if not self.path.is_file():
            return None
        try:
            return str(json.loads(self.path.read_text()).get("at") or "") or None
        except (ValueError, OSError):
            return None


class ExtraFrames:
    def __init__(self, service: FrameService) -> None:
        self.service = service
        data = service.settings.data_dir
        self._file = data / "frames.json"
        self.folder = data / "frames"
        self._lock = threading.RLock()  # the list and every frame's state
        self._drawing: dict[str, threading.Lock] = {}
        #: Frames a picture to be shown at once is being drawn for: taken
        #: off the line already, not waiting yet.
        self._at_once: set[str] = set()
        #: The next work of a frame's line while it is drawn, and whether it
        #: was added from the app: off the line already, not waiting yet.
        self._making: dict[str, tuple[str, bool]] = {}
        self._frames: dict[str, ExtraFrame] | None = None
        self._states: dict[str, FrameState] = {}
        #: Where the phone found the subject of works that fill a frame.
        self.aims = Aims(self.folder / "aims.json")

    # -- the list -------------------------------------------------------------

    def _load(self) -> dict[str, ExtraFrame]:
        with self._lock:
            if self._frames is None:
                found: dict[str, ExtraFrame] = {}
                if self._file.is_file():
                    try:
                        for raw in json.loads(self._file.read_text()).get("frames", []):
                            frame = ExtraFrame.model_validate(raw)
                            if frame.kind in KINDS:
                                found[frame.id] = frame
                    except (ValueError, OSError) as err:
                        log.error("the further frames' list is unreadable: %s", err)
                self._frames = found
            return self._frames

    def _save(self) -> None:
        frames = [frame.model_dump(mode="json") for frame in self._load().values()]
        _write(self._file, json.dumps({"frames": frames}, ensure_ascii=False, indent=1).encode())

    def all(self) -> list[ExtraFrame]:
        return list(self._load().values())

    def get(self, frame_id: str) -> ExtraFrame | None:
        return self._load().get(frame_id)

    def by_token(self, token: str) -> ExtraFrame | None:
        for frame in self._load().values():
            if secrets.compare_digest(frame.token, token):
                return frame
        return None

    def kind(self, frame: ExtraFrame) -> Kind:
        return KINDS[frame.kind]

    def canvas(self, frame: ExtraFrame) -> tuple[int, int]:
        return self.kind(frame).canvas(frame.upright)

    def palette(self, frame: ExtraFrame) -> Palette:
        read = self._calibration(frame.id).palette()
        return read or self.kind(frame).palette

    def _calibration(self, frame_id: str) -> Calibration:
        return Calibration(self._dir(frame_id) / "inks.json")

    def url(self, frame: ExtraFrame) -> str:
        return f"{self.service.settings.base_url()}/op/{frame.token}.bmp"

    def _tz(self) -> ZoneInfo:
        return self.service.player.settings.tz()

    # -- files ----------------------------------------------------------------

    def _dir(self, frame_id: str) -> Path:
        return self.folder / frame_id

    def file(self, frame_id: str, which: str, suffix: str = "bmp") -> Path:
        """``which``: ``current`` or ``next``; ``suffix``: the panel's file
        (``bmp``) or the framed picture in its own colours (``jpg``)."""
        return self._dir(frame_id) / f"{which}.{suffix}"

    def state(self, frame_id: str) -> FrameState:
        with self._lock:
            if frame_id not in self._states:
                path = self._dir(frame_id) / "state.json"
                state = FrameState()
                if path.is_file():
                    try:
                        state = FrameState.model_validate_json(path.read_text())
                    except (ValueError, OSError) as err:
                        log.error("frame %s: its state is unreadable: %s", frame_id, err)
                self._states[frame_id] = state
            return self._states[frame_id]

    def _keep(self, frame_id: str) -> None:
        state = self._states[frame_id]
        if len(state.shown) > SHOWN_KEPT:
            newest = sorted(state.shown.items(), key=lambda kv: kv[1])[-SHOWN_KEPT:]
            state.shown = dict(newest)
        _write(self._dir(frame_id) / "state.json", state.model_dump_json(indent=1).encode())

    # -- adding, changing, removing ------------------------------------------

    def add(self, new: NewFrame) -> ExtraFrame:
        if new.kind not in KINDS:
            raise ValueError(f"no such kind of frame: {new.kind}")
        if KINDS[new.kind].pushed:
            if not new.device_id:
                raise ValueError("wybierz ramkę z konta InkJoy")
            if any(frame.device_id == new.device_id for frame in self.all()):
                raise ValueError("ta ramka jest już dodana")
        with self._lock:
            frames = self._load()
            frame = ExtraFrame(
                id=secrets.token_hex(4),
                token=secrets.token_urlsafe(12),
                kind=new.kind,
                name=new.name,
                upright=new.upright,
                flipped=new.flipped,
                device_id=new.device_id if KINDS[new.kind].pushed else "",
                playlist_id=new.playlist_id,
                created_at=_iso(utcnow()),
            )
            frames[frame.id] = frame
            self._dir(frame.id).mkdir(parents=True, exist_ok=True)
            self._save()
            self._notice(frame)
        log.info("a further frame added: %s (%s)", frame.name, frame.kind)
        return frame

    def _notice(self, frame: ExtraFrame) -> None:
        """What the frame shows until its first picture is drawn: it is
        never left without an answer."""
        state = self.state(frame.id)
        lines = [frame.name, "Frame", "Pierwszy obraz jest w drodze."]
        made = inked.notice(lines, self.canvas(frame), self.kind(frame).palette)
        self._put(frame, "current", made)
        state.current = Drawn(
            what="notice", title=frame.name, etag=_tag(frame, "notice"), drawn_at=_iso(utcnow())
        )
        self._keep(frame.id)

    def _put(self, frame: ExtraFrame, which: str, made: inked.Inked) -> None:
        _write(self.file(frame.id, which), made.file(self.kind(frame), frame.flipped))
        _write(self.file(frame.id, which, "jpg"), made.original_jpeg())

    def _sent(
        self, frame: ExtraFrame, made: inked.Inked, what: str, manners: Sequence[str]
    ) -> bytes | None:
        """What is sent to the frame of a picture drawn for it; None of one
        that fetches the panel's file itself. A chart or a trial of manners
        is our own dots, or it says nothing."""
        kind = self.kind(frame)
        if not kind.pushed:
            return None
        if what == "trial" and tuple(manners) == (HALVES,):
            return made.halves(kind, frame.flipped)
        return made.sent(kind, frame.flipped, frame.dots or what != "work")

    def update(self, frame_id: str, update: FrameUpdate) -> ExtraFrame | None:
        """The frame with ``update``; a change of how its pictures look
        has the current one drawn again, to be shown when it next asks."""
        with self._lock:
            old = self.get(frame_id)
            if old is None:
                return None
            changes = update.model_dump(exclude_unset=True, exclude={"suggestions"})
            changes = {k: v for k, v in changes.items() if v is not None}
            if update.suggestions:
                changes["playlist_id"] = None
            new = ExtraFrame.model_validate(old.model_dump() | changes)
            self._load()[frame_id] = new
            self._save()
            state = self.state(frame_id)
            looks = ["upright", "flipped", "art", "photo", "dots"]
            if self._dithered(new):
                looks += ["look", "grade", "manner", "tint"]
            if any(getattr(old, k) != getattr(new, k) for k in looks):
                self._again(new, state)
            elif (old.playlist_id, old.shuffle) != (new.playlist_id, new.shuffle):
                state.queue, state.passed = [], []
                if state.ahead is not None and not state.ahead.now:
                    self._drop_ahead(frame_id, state)
            if (old.change_times, old.change_every_days) != (
                new.change_times,
                new.change_every_days,
            ):
                base = _parse(state.last_change_at) or utcnow()
                state.next_change_at = _iso(next_change(max(base, utcnow()), new, self._tz()))
            self._keep(frame_id)
            return new

    def _dithered(self, frame: ExtraFrame) -> bool:
        """Its pictures are dithered here, to its inks and its look."""
        return frame.dots or not self.kind(frame).pushed

    def _again(self, frame: ExtraFrame, state: FrameState) -> None:
        """What the frame shows is drawn again as its settings now say."""
        state.version += 1
        waiting = state.ahead
        self._drop_ahead(frame.id, state, back=False)
        if waiting is not None and waiting.item_id:
            # What waited (sent from the app, the next in line) keeps its place.
            if waiting.now and state.at_once is None:
                state.at_once = waiting.item_id
            else:
                self._back(state, waiting.item_id, waiting.asked)
        if waiting is not None and waiting.what == "chart":
            state.chart = True
        if waiting is not None and waiting.what == "trial" and not waiting.given:
            state.trial = waiting.manners
        if state.at_once is None and not state.chart and not state.trial:
            current = state.current
            if current is not None and current.what == "work" and current.item_id:
                state.at_once = current.item_id
            elif current is not None and current.what == "chart":
                state.chart = True
            elif current is not None and current.what == "trial" and not current.given:
                state.trial = current.manners

    @staticmethod
    def _back(state: FrameState, item_id: str, asked: bool) -> None:
        """A work taken off the line goes back to its front, to the picks
        if it was one."""
        if item_id not in (*state.requested, *state.queue, *state.passed):
            (state.requested if asked else state.queue).insert(0, item_id)

    def _drop_ahead(self, frame_id: str, state: FrameState, back: bool = True) -> None:
        ahead = state.ahead
        if ahead is None:
            return
        if back and ahead.item_id and ahead.what == "work":
            self._back(state, ahead.item_id, ahead.asked)
        state.ahead = None
        for suffix in SUFFIXES:
            self.file(frame_id, "next", suffix).unlink(missing_ok=True)

    def remove(self, frame_id: str) -> bool:
        with self._lock:
            if self._load().pop(frame_id, None) is None:
                return False
            self._save()
            self._states.pop(frame_id, None)
            shutil.rmtree(self._dir(frame_id), ignore_errors=True)
            return True

    # -- from the app ---------------------------------------------------------

    def show(self, frame_id: str, item_id: str, now: bool = True) -> bool:
        """``item_id`` on the frame: at its next call (``now``) or next in
        its line. Drawn after this (:meth:`draw`)."""
        with self._lock:
            if self.get(frame_id) is None:
                return False
            state = self.state(frame_id)
            state.queue = [i for i in state.queue if i != item_id]
            state.requested = [i for i in state.requested if i != item_id]
            state.passed = [i for i in state.passed if i != item_id]
            if now:
                state.chart = False
                state.trial = None
                state.at_once = item_id
                self._drop_ahead(frame_id, state)
            else:
                # Before the rest and before earlier picks, as on the main
                # frame (``Player.queue_next``).
                if state.ahead is not None and not state.ahead.now:
                    self._drop_ahead(frame_id, state, back=state.ahead.item_id != item_id)
                state.requested.insert(0, item_id)
            state.version += 1
            self._keep(frame_id)
            return True

    def unqueue(self, frame_id: str, item_id: str) -> bool:
        """Taken out of the frame's line: one added from the app is taken
        back, one of its rotation leaves this round (``passed``: without it
        the work was new to the frame and came right back as the next)."""
        with self._lock:
            if self.get(frame_id) is None:
                return False
            state = self.state(frame_id)
            if item_id not in state.passed:
                state.passed.append(item_id)
            state.requested = [i for i in state.requested if i != item_id]
            state.queue = [i for i in state.queue if i != item_id]
            if state.at_once == item_id:
                state.at_once = None
            if state.ahead is not None and state.ahead.item_id == item_id:
                self._drop_ahead(frame_id, state, back=False)
                state.version += 1
            elif self._making.get(frame_id, ("", False))[0] == item_id:
                state.version += 1  # being drawn: let go once it is
            self._keep(frame_id)
            return True

    def arrange(self, frame_id: str, item_ids: list[str]) -> bool:
        """The frame's line in the order its works were moved to with a
        finger, by the main frame's rules (``Player.arrange``): the works
        named go first, the rest after them as they were; one of the
        rotation put before a pick becomes a pick. The work already drawn
        is a part of the line: with another put before it, that one is
        drawn instead, as a pick (what is new in what the frame plays would
        come before it otherwise)."""
        with self._lock:
            if self.get(frame_id) is None:
                return False
            state = self.state(frame_id)
            ahead = state.ahead
            drawn = ahead is not None and not ahead.now and ahead.what == "work"
            first = ahead.item_id if ahead is not None and drawn else None
            asked = set(state.requested)
            if first and ahead is not None and ahead.asked:
                asked.add(first)
            making = self._making.get(frame_id)
            if ahead is None and making is not None:  # being drawn just now
                first = making[0]
                if making[1]:
                    asked.add(first)
            line = list(dict.fromkeys(i for i in (first, *state.requested, *state.queue) if i))
            named = list(dict.fromkeys(i for i in item_ids if i in line))
            order = [*named, *(i for i in line if i not in set(named))]
            if order == line:
                return True
            cut = max((n + 1 for n, i in enumerate(order) if i in asked), default=0)
            if order[0] != line[0]:
                if first is not None:  # drawn, or being drawn: no longer the next
                    state.version += 1
                    self._drop_ahead(frame_id, state, back=False)
                cut = max(cut, 1)
            elif first is not None:
                order, cut = order[1:], max(cut - 1, 0)
            state.requested, state.queue = order[:cut], order[cut:]
            self._keep(frame_id)
            return True

    def set_fit(
        self,
        frame_id: str,
        item_id: str,
        fit: Literal["fit", "fill", "description"] | None,
    ) -> bool:
        """The work's own way on this frame (None: as its settings say);
        what the frame shows or has waiting of it is drawn again."""
        with self._lock:
            frame = self.get(frame_id)
            if frame is None:
                return False
            state = self.state(frame_id)
            if state.fits.get(item_id) == fit:
                return True
            if fit is None:
                del state.fits[item_id]
            else:
                state.fits[item_id] = fit
            state.version += 1  # one being drawn now is drawn again
            self._recut(frame, item_id)
            self._keep(frame_id)
            return True

    def skip(self, frame_id: str) -> bool:
        """The next work at the frame's next call, whatever the hour."""
        with self._lock:
            if self.get(frame_id) is None:
                return False
            state = self.state(frame_id)
            if state.ahead is not None:
                state.ahead.now = True
            else:
                state.skip = True
            self._keep(frame_id)
            return True

    def show_chart(self, frame_id: str, on: bool = True) -> bool:
        """The inks' chart at the frame's next call; ``on`` False: back to
        the work it showed before."""
        with self._lock:
            if self.get(frame_id) is None:
                return False
            state = self.state(frame_id)
            current = state.current
            if on:
                if current is not None and current.what == "work":
                    state.before_chart = current.item_id
                state.chart = True
                state.trial = None
            else:
                state.chart = False
                showing = current is not None and current.what == "chart"
                waiting = state.ahead is not None and state.ahead.what == "chart"
                if (showing or waiting) and state.before_chart and state.at_once is None:
                    state.at_once = state.before_chart
                state.before_chart = None
            self._drop_ahead(frame_id, state)
            state.version += 1
            self._keep(frame_id)
            return True

    def show_trial(
        self,
        frame_id: str,
        manners: Sequence[str] | None = None,
        on: bool = True,
        further: Sequence[str] = (),
    ) -> bool:
        """The work the frame shows in several manners side by side at its
        next call (``inked.trial``; ``manners`` None: ``inked.TRIAL``; each
        a manner's name, or one with a tint of its own, ``inked.spec``), for
        him to say which looks right on the frame itself. ``further``: these
        works too, a row each under it and the manners side by side in every
        row. ``on`` False, or
        its button once he has looked: back to the work. False: no such
        frame, or it shows no work to try them on."""
        with self._lock:
            if self.get(frame_id) is None:
                return False
            state = self.state(frame_id)
            current = state.current
            if on:
                if current is not None and current.what == "work" and current.item_id:
                    state.before_chart = current.item_id
                if not state.before_chart:
                    return False
                state.trial = list(manners or inked.TRIAL)[: inked.TRIAL_MOST]
                state.trial_with = [
                    item_id for item_id in further if item_id != state.before_chart
                ][: inked.TRIAL_WORKS - 1]
                state.chart = False
            else:
                state.trial, state.trial_with = None, []
                showing = current is not None and current.what == "trial"
                waiting = state.ahead is not None and state.ahead.what == "trial"
                if (showing or waiting) and state.before_chart and state.at_once is None:
                    state.at_once = state.before_chart
                state.before_chart = None
            self._drop_ahead(frame_id, state)
            state.version += 1
            self._keep(frame_id)
            return True

    def give(self, frame_id: str, data: bytes) -> bool:
        """A sheet drawn away from the server put to wait for the frame as
        a trial of the server's own is: shown at its next call, the work
        back at its button once he has looked. ``data``: the panel's own
        file (``Inked.file``), made with this code as a branch has it
        (``frames/given.py``), so that a further round of a look tried by
        eye needs no release (Mateusz 2026-12-22 16:50 UTC: "Po co
        wydajemy serwer co chwilę? Ograj to tak, żeby mac sam wysyłał
        obraz."). False: no such frame. ValueError: not its panel's file."""
        frame = self.get(frame_id)
        if frame is None:
            return False
        kind = self.kind(frame)
        codes = bmp.checked(data, kind)
        table = np.zeros(16, dtype=np.uint8)
        for index, name in enumerate(kind.palette.names):
            table[bmp.INK_CODES[name]] = index
        file = bmp.encode(table[codes], kind.palette)  # the head as we write it
        seen = io.BytesIO()
        self._as_seen(frame, codes).save(seen, "JPEG", quality=88)
        nominal = np.zeros((16, 3), dtype=np.uint8)
        nominal[[bmp.INK_CODES[name] for name in kind.palette.names]] = kind.palette.device_u8()
        sent = inked.png(nominal[codes]) if kind.pushed else None
        with self._lock:
            if self.get(frame_id) is None:
                return False
            state = self.state(frame_id)
            current = state.current
            if current is not None and current.what == "work" and current.item_id:
                state.before_chart = current.item_id
            state.trial, state.trial_with, state.chart = None, [], False
            self._drop_ahead(frame_id, state)
            state.version += 1  # a drawing begun before it is not put in its place
            _write(self.file(frame_id, "next"), file)
            _write(self.file(frame_id, "next", "jpg"), seen.getvalue())
            if sent is not None:
                _write(self.file(frame_id, "next", "png"), sent)
            state.ahead = Drawn(
                what="trial",
                given=True,
                title="Próba wyglądu",
                etag=hashlib.sha256(file).hexdigest()[:20],
                drawn_at=_iso(utcnow()),
                now=True,
            )
            state.last_error = None
            self._keep(frame_id)
        log.info("frame %s: a sheet drawn elsewhere was given, waits for it", frame.name)
        return True

    def original(self, item: Item) -> Path:
        """The picture ``item`` is drawn from (fetched if need be)."""
        return self.service.player._original(item, False)

    def drawing(self, frame: ExtraFrame, item: Item) -> FrameDrawing:
        """How ``item`` is drawn for the frame, said to whoever draws a
        sheet of it away from the server (:meth:`give`): what
        :meth:`render` goes by for a trial's field."""
        size = load_image(self.original(item).read_bytes()).size
        plain = frame.model_copy(update={"look": inked.InkLook(), "grade": inked.InkLook()})
        return FrameDrawing(
            kind=frame.kind,
            canvas=self.canvas(frame),
            flipped=frame.flipped,
            palette=self.palette(frame).to_json(),
            settings=self.settings_for(plain, item, size),
        )

    # -- the frame asks ---------------------------------------------------------

    def answer(
        self, token: str, headers: Mapping[str, str], now: datetime | None = None
    ) -> Answer | None:
        """What the frame with ``token`` gets for its question; None: no
        such frame. Quick: nothing is drawn here."""
        now = now or utcnow()
        with self._lock:
            frame = self.by_token(token)
            if frame is None or self.kind(frame).pushed:
                return None
            state = self.state(frame.id)
            if state.current is None or not self.file(frame.id, "current").is_file():
                self._notice(frame)
            if not any(name.lower().startswith("x-openpaper-") for name in headers):
                # Not the frame (a browser, the maker's page trying the
                # address): what the frame shows, and nothing changes.
                shown = state.current
                assert shown is not None
                made = _parse(shown.drawn_at) or now
                return Answer(
                    frame_id=frame.id,
                    status=200,
                    path=self.file(frame.id, "current"),
                    etag=shown.etag,
                    modified=format_datetime(made.astimezone(UTC), usegmt=True),
                    sleep=BACK_LATER,
                    draw=False,
                )
            seen = _seen(headers, now)
            asked_at = _parse(state.slept_at)
            again = (
                state.seen is not None
                and bool(state.slept)
                and asked_at is not None
                and 0 <= (now - asked_at).total_seconds() < TWICE
            )
            if not again:
                self._learn_clock(frame, state, seen, now)
                shown = state.current
                further = state.trial is not None or (
                    state.ahead is not None and state.ahead.what == "trial"
                )
                if (
                    shown is not None
                    and shown.what == "trial"
                    and shown.taken_at is not None
                    and seen.wakeup in ("button", "motion")
                    and state.before_chart
                    and state.at_once is None
                    and not further
                ):
                    # Looked at: its button brings the work back. Not
                    # while a further sheet waits or is being drawn: the
                    # button is for that one then (his second sheet of
                    # tints, 2026-12-22 16:18 UTC: "Nadal nie mam
                    # planszy.", the work had come back in its place).
                    state.at_once, state.before_chart = state.before_chart, None
                    self._drop_ahead(frame.id, state)
            if self._change_if_due(frame, state, seen, now):
                again = False
            current = state.current
            assert current is not None
            has = _plain(headers.get("if-none-match"))
            fresh = has != current.etag
            if fresh or current.taken_at is None:
                # A 304 means the frame has it; a 200 that it takes it now.
                current.taken_at = current.taken_at or _iso(now)
            told = state.slept if again else None
            sleep = told if told else self._sleep(frame, state, now)
            seen.status = 200 if fresh else 304
            state.seen = seen
            if not again:
                state.slept, state.slept_at = sleep, _iso(now)
            draw = state.ahead is None
            self._keep(frame.id)
            drawn = _parse(current.drawn_at) or now
            answer = Answer(
                frame_id=frame.id,
                status=seen.status,
                path=self.file(frame.id, "current"),
                etag=current.etag,
                modified=format_datetime(drawn.astimezone(UTC), usegmt=True),
                sleep=sleep,
                draw=draw,
            )
        log.info(
            "frame %s asked (%s, %s mV): %s, to sleep %d s",
            frame.name,
            seen.wakeup or "?",
            seen.battery_mv if seen.battery_mv is not None else "?",
            "a new picture" if fresh else "nothing new",
            sleep,
        )
        return answer

    # -- the frame is sent its picture (push.py) ----------------------------------

    def turn(self, frame_id: str, now: datetime) -> tuple[FrameState, bool] | None:
        """The state of a frame that is sent its pictures, the next one put
        in place where its hour has come, and whether it was; None: no such
        frame."""
        with self._lock:
            frame = self.get(frame_id)
            if frame is None:
                return None
            state = self.state(frame_id)
            current, ahead = state.current, state.ahead
            missed = (
                current is not None
                and current.what != "notice"
                and current.taken_at is None
                and not (ahead is not None and ahead.now)
            )
            changed = False
            if not missed:
                said = Seen(at=_iso(now))
                changed = self._change_if_due(frame, state, said, now, timedelta(0))
            due_at = _parse(state.next_change_at)
            if missed and due_at is not None and now >= due_at:
                # The frame is away and has not shown its last work yet:
                # that one still comes, and the line does not run on.
                state.next_change_at = _iso(next_change(now, frame, self._tz()))
                self._keep(frame_id)
            if changed:
                # What was on its way stays noted: the next waits for it
                # (`push.Sender._still_going`).
                self._keep(frame_id)
            return state.model_copy(deep=True), changed

    def note(self, frame_id: str, change: Callable[[FrameState], None]) -> None:
        """The frame's state changed and kept, if there still is one."""
        with self._lock:
            if self.get(frame_id) is not None:
                change(self.state(frame_id))
                self._keep(frame_id)

    def to_send(self, frame_id: str, etag: str) -> bytes | None:
        """The current picture as it is sent, if it still is ``etag``."""
        with self._lock:
            current = self.state(frame_id).current if self.get(frame_id) else None
            path = self.file(frame_id, "current", "png")
            if current is None or current.etag != etag or not path.is_file():
                return None
            return path.read_bytes()

    def _learn_clock(self, frame: ExtraFrame, state: FrameState, seen: Seen, now: datetime) -> None:
        slept_at = _parse(state.slept_at)
        if seen.wakeup != "timer" or not state.slept or slept_at is None:
            return
        if state.slept < CLOCK_FROM:
            return
        took = WAKE_TAKES
        if state.seen is not None and state.seen.status == 200:
            took += CHANGE_TAKES  # it changed its screen before it slept
        ratio = ((now - slept_at).total_seconds() - took) / state.slept
        if not CLOCK_RANGE[0] <= ratio <= CLOCK_RANGE[1]:
            return  # a wake missed, or not the sleep it was sent
        learnt = 0.5 * state.clock + 0.5 * ratio
        if abs(learnt - state.clock) > 0.002:
            log.info(
                "frame %s: slept %.0f s for %d sent, its clock counted as %.4f",
                frame.name,
                (now - slept_at).total_seconds(),
                state.slept,
                learnt,
            )
        state.clock = learnt

    def _change_if_due(
        self,
        frame: ExtraFrame,
        state: FrameState,
        seen: Seen,
        now: datetime,
        soon: timedelta = SOON,
    ) -> bool:
        ahead, current = state.ahead, state.current
        if ahead is None or not self.file(frame.id, "next").is_file():
            return False
        due_at = _parse(state.next_change_at)
        due = due_at is None or now >= due_at - soon
        # Its button (or a shake): the next work, of a frame that showed one.
        pressed = (
            frame.button_next
            and seen.wakeup in ("button", "motion")
            and current is not None
            and current.what == "work"
            and current.taken_at is not None
            and ahead.what == "work"
        )
        first = current is None or current.what == "notice"
        if not (ahead.now or due or pressed or first):
            return False
        if ahead.item_id is not None and not self._showable(ahead.item_id):
            self._drop_ahead(frame.id, state, back=False)
            return False
        for suffix in SUFFIXES:
            source = self.file(frame.id, "next", suffix)
            if source.is_file():
                source.replace(self.file(frame.id, "current", suffix))
        if current is not None and current.item_id and current.what == "work":
            state.history = [*state.history, current.item_id][-HISTORY_KEPT:]
        state.current = ahead.model_copy(update={"now": False, "taken_at": None})
        state.ahead = None
        state.back = 0
        state.last_change_at = _iso(now)
        if ahead.item_id is not None and ahead.what == "work":
            state.shown[ahead.item_id] = _iso(now)
        if due or due_at is None:
            # From its own hour when it came early: not that hour again.
            base = max(now, due_at) if due_at is not None else now
            state.next_change_at = _iso(next_change(base, frame, self._tz()))
        return True

    def _sleep(self, frame: ExtraFrame, state: FrameState, now: datetime) -> int:
        tz = self._tz()
        change = _parse(state.next_change_at)
        if change is None:
            change = next_change(now, frame, tz)
            state.next_change_at = _iso(change)
        wake = change
        check = next_check(now + timedelta(seconds=SLEEP_LEAST), frame, tz)
        if check is not None:
            wake = min(wake, check)
        seconds = (wake - now).total_seconds()
        current = state.current
        coming = (
            state.at_once is not None
            or state.chart
            or bool(state.trial)
            or state.skip
            or frame.id in self._at_once
        )
        first = current is not None and current.what == "notice"
        if coming or first or seconds < BACK_LATER:
            # A picture is being drawn for it, or its change was due and
            # nothing was ready: back soon, later each time.
            if state.back < len(BACK_STEPS):
                step = BACK_STEPS[state.back]
                if not (coming or first):
                    step = max(step, BACK_LATER)
                seconds = min(seconds, step) if seconds >= BACK_LATER else step
                state.back += 1
            elif seconds < BACK_LATER:
                # Nothing to show for an hour and more: this change is let go.
                change = next_change(now, frame, tz)
                state.next_change_at = _iso(change)
                check = next_check(now + timedelta(seconds=SLEEP_LEAST), frame, tz)
                wake = min(change, check) if check is not None else change
                seconds = (wake - now).total_seconds()
        else:
            state.back = 0
        return int(min(max(seconds / state.clock, SLEEP_LEAST), SLEEP_MOST))

    # -- drawing ahead --------------------------------------------------------

    def _showable(self, item_id: str) -> bool:
        item = self.service.library.get(item_id)
        return item is not None

    def candidates(self, frame: ExtraFrame) -> tuple[list[Item], bool]:
        """The works the frame plays, and whether their order is to be
        kept. Read only: Propozycje dnia as they are kept, never made (the
        main frame's line is drawn again when they are)."""
        from ..player import album_order

        library = self.service.library
        if frame.playlist_id is not None:
            playlist = library.playlist(frame.playlist_id)
            if playlist is not None:
                items = [i for i in library.playlist_items(playlist) if not i.excluded]
                if playlist.album is not None:
                    return album_order(items, playlist.album.order), True
                return items, False
        player = self.service.player
        picked = day_picks.kept(library, player.suggestions_user)
        if picked is not None and picked.ids:
            found = (library.get(i) for i in picked.ids)
            items = [i for i in found if i is not None and not i.excluded]
            if items:
                return items, False
        items = [i for i in player.suggestions() if not i.excluded]
        if items:
            return items, False
        rules = PlaylistRules(kinds=[ItemKind.ARTWORK, ItemKind.OWN])
        return library.query(rules, sort="recent")[1], False

    def _pick(
        self,
        frame: ExtraFrame,
        state: FrameState,
        items: list[Item],
        in_order: bool,
        skip: frozenset[str],
    ) -> tuple[Item | None, bool]:
        """The next work of the frame's line (taken off it) and whether it
        is to be shown at once. ``items``: what the frame plays
        (:meth:`candidates`); ``skip``: spare copies and hidden works."""
        library = self.service.library
        if state.at_once is not None:
            item = library.get(state.at_once)
            state.at_once = None
            if item is not None:
                return item, True
        now = state.skip
        state.skip = False
        while state.requested:
            item = library.get(state.requested.pop(0))
            if item is not None:
                return item, now
        by_id = {i.id: i for i in items}
        current = state.current.item_id if state.current is not None else None
        queue = [i for i in state.queue if i in by_id]
        known = {*queue, *state.shown, *state.passed, current}
        new = [i.id for i in items if i.id not in known]
        if new and not in_order and frame.shuffle:
            random.shuffle(new)
        queue = new + queue
        if not queue:
            state.passed = []
            queue = self._line(frame, state, items, in_order)
        unavailable = self.service.images.unavailable
        found: Item | None = None
        while queue:
            item = by_id.get(queue.pop(0))
            if item is None or item.excluded or item.id in skip or unavailable(item):
                continue
            found = item
            break
        state.queue = queue
        return found, now

    def _line(
        self, frame: ExtraFrame, state: FrameState, items: list[Item], in_order: bool
    ) -> list[str]:
        """The whole rotation anew: works not on this frame lately first."""
        current = state.current.item_id if state.current is not None else None
        rest = [i for i in items if i.id != current] or items
        cutoff = _iso(utcnow() - timedelta(days=frame.avoid_repeat_days))
        fresh = [i for i in rest if state.shown.get(i.id, "") < cutoff]
        lately = [i for i in rest if state.shown.get(i.id, "") >= cutoff]
        if frame.shuffle and not in_order:
            random.shuffle(fresh)
            random.shuffle(lately)
        # What the main frame shows now comes last: not the same on both.
        on_main = self.service.player.state.current_item_id
        line = [i.id for i in (*fresh, *lately)]
        if on_main in line and len(line) > 1:
            line.remove(on_main)
            line.append(on_main)
        return line

    def _show(self, frame: ExtraFrame, item: Item, size: tuple[int, int]) -> tuple[Show, Fit]:
        """How the frame lays out a work like ``item``, and whether one of
        ``size`` goes over the whole of it or in a passe-partout."""
        photo = item.kind == ItemKind.PHOTO or item.look is not None
        show: Show = frame.photo if photo else frame.art
        fit = Fit(show.fit)
        if item.look is not None:  # sent once from the camera roll, with its own look
            look = item.look
            fit = look.fit
            show = Show(fit=show.fit, mat=look.mat, margin=look.margin, label=False)
        own = self.state(frame.id).fits.get(item.id)
        if own is not None:  # chosen for this work on this frame
            fit = Fit(own)
        if fit == Fit.AUTO:
            filled = resolve_fit(size, self.canvas(frame), Fit.AUTO) == Fit.FILL
            fit = Fit.FILL if filled else Fit.FIT
        return show, fit

    def _aimed(self, item: Item, size: tuple[int, int], canvas: tuple[int, int]) -> Crop | None:
        """The cut of a work that fills a canvas and that he did not cut
        himself: about its subject as Galeria cuts it, where a phone found
        it (``frames/aims.py``), else about what the server finds in its
        thumbnail (the same for the frame's picture and for its tile in
        the app). None: no thumbnail here yet."""
        aspect = canvas[0] / canvas[1]
        point = self.aims.point(item, shape(canvas))
        if point is not None:
            return _within(size, aspect, Crop(x=point[0], y=point[1]))
        thumb = self.service.images.thumb_path(item)
        if not thumb.is_file():
            return None
        return interest_of(thumb).auto(aspect, [1.0])[0]

    def settings_for(
        self, frame: ExtraFrame, item: Item, size: tuple[int, int], own: Framing | None = None
    ) -> RenderSettings:
        """How ``item`` (a picture of ``size``) is drawn for the frame.
        ``own``: its cuts for the frame's shape to go by, not the kept ones
        (a cut tried in the app; an empty one: as if none were kept)."""
        from ..player import caption_for, text_block_for

        player = self.service.player
        canvas = self.canvas(frame)
        show, fit = self._show(frame, item, size)
        mat, margin, label = show.mat, show.margin, show.label
        preset = player.preset_for(item, player.settings)
        base = inked.PRESETS.get(preset, inked.PRESETS["painting"]).model_copy(deep=True)
        orientation = Orientation.PORTRAIT if frame.upright else Orientation.LANDSCAPE
        base.layout.fit = fit
        base.layout.mat = mat
        base.layout.margin = margin
        base.layout.orientation = orientation
        # His cut for a canvas of this shape (:func:`shape`); where he set
        # none, the one he set for the main frame, read only: the same
        # point of the work on a canvas of another shape.
        if own is None:
            own = item.framing.get(shape(canvas))
        own = own or Framing()
        main = item.framing.get(orientation.value) or Framing()
        base.layout.crop = own.fill or main.fill
        if fit == Fit.FILL and base.layout.crop is None:
            base.layout.crop = self._aimed(item, size, canvas)
        base.layout.fit_crop = own.fit or main.fit
        if fit == Fit.DESCRIPTION:
            base.layout.close_ups = False
            base.layout.picture_crop = own.picture or main.picture
            base.text = text_block_for(item, self.service.pl_text.text(item))
            base.text.scale, base.text.meta_lines = TEXT_SCALE, 2
        elif label:
            base.caption = caption_for(item, self.service.pl_text.text(item), dated=False)
        base.tone = inked.tuned(base.tone, inked.both(frame.grade, frame.look))
        return base

    def render(
        self,
        frame: ExtraFrame,
        item: Item,
        trial: tuple[str, ...] | None = None,
        beside: Sequence[Item] = (),
    ) -> inked.Inked:
        """``item`` drawn for the frame (its original fetched if need be),
        in the frame's manner; ``trial``: in each of these, side by side,
        and the works ``beside`` it under it the same way."""
        img = load_image(self.original(item).read_bytes())
        settings = self.settings_for(frame, item, img.size)
        canvas, palette = self.canvas(frame), self.palette(frame)
        if trial is not None:
            # Each field is tuned by its own look or the frame's.
            plain = frame.model_copy(update={"look": inked.InkLook(), "grade": inked.InkLook()})
            works = []
            for work in (item, *beside):
                picture = load_image(self.original(work).read_bytes())
                works.append((picture, self.settings_for(plain, work, picture.size)))
            hows = tuple(trial or inked.TRIAL)
            look = inked.both(frame.grade, frame.look)
            return inked.trial(
                *works[0], canvas, palette, hows, frame.tint, look, further=works[1:]
            )
        return inked.render(img, settings, canvas, palette, frame.manner, frame.tint)

    # -- a work's cut for the frame's shape -----------------------------------

    def framing(
        self, frame: ExtraFrame, item: Item, own: Framing | None = None
    ) -> tuple[Plan, tuple[int, int], RenderSettings]:
        """Where ``item`` goes on the frame's canvas and which part of it
        shows: the plan, the picture's size and how it is drawn (``own`` as
        for :meth:`settings_for`). Slow where the cut is the server's to
        choose: never on the event loop."""
        img = load_image(self.service.images.ensure_image(item))
        settings = self.settings_for(frame, item, img.size, own)
        plan = plan_for(
            img, settings.layout, bool(settings.caption), settings.text, self.canvas(frame)
        )
        return plan, img.size, settings

    # -- where works are cut about -------------------------------------------

    def _soon(self, frame: ExtraFrame) -> Iterator[str]:
        """The works the frame is to show, the next one first."""
        with self._lock:
            state = self.state(frame.id)
            ahead = state.ahead.item_id if state.ahead is not None else None
            first = [i for i in (state.at_once, ahead, *state.requested) if i]
            queue = list(state.queue)
        yield from first
        if frame.playlist_id is None:  # new ones go before the rest of its line
            yield from (i.id for i in self.service.player.suggestions())
        yield from queue

    def _unaimed(self, frame: ExtraFrame, item: Item) -> bool:
        """Whether ``item`` fills the frame and nobody said where it is
        cut: he did not, no phone looked at it as it is now."""
        size = (item.width or 0, item.height or 0)
        if min(size) <= 0:
            size = (1, 1)
        canvas = self.canvas(frame)
        if self._show(frame, item, size)[1] != Fit.FILL:
            return False
        orientation = Orientation.PORTRAIT if frame.upright else Orientation.LANDSCAPE
        kept = (item.framing.get(shape(canvas)), item.framing.get(orientation.value))
        if any(framing is not None and framing.fill is not None for framing in kept):
            return False
        return self.aims.point(item, shape(canvas)) is None

    def wanted(self, item_id: str | None = None) -> list[Wanted]:
        """The works the phone is to look at (:data:`AIMS_ASKED` of them at
        most), or ``item_id`` alone, about to be sent to a frame."""
        library = self.service.library
        lines = [
            (frame, iter([item_id] if item_id is not None else self._soon(frame)))
            for frame in self.all()
            if "fill" in (frame.art.fit, frame.photo.fit)
            or "auto" in (frame.art.fit, frame.photo.fit)
        ]
        found: dict[str, Wanted] = {}
        # A work of each frame's line in turn: none waits for another's.
        while lines and len(found) < AIMS_ASKED:
            for line in list(lines):
                frame, ids = line
                work_id = next(ids, None)
                if work_id is None:
                    lines.remove(line)
                    continue
                item = library.get(work_id)
                if item is None or item.excluded or not self._unaimed(frame, item):
                    continue
                w, h = self.canvas(frame)
                asked = found.setdefault(
                    item.id, Wanted(item_id=item.id, picture=picture_of(item), shapes={})
                )
                asked.shapes[shape((w, h))] = w / h
        return list(found.values())[:AIMS_ASKED]

    def aim(self, some: Iterable[Found]) -> list[str]:
        """What a phone found, kept. What a frame has waiting of these works
        is drawn again where its cut moves (the frames with something to
        draw are the answer); what a frame shows already stays as it is."""
        library = self.service.library
        looked = []
        for found in some:
            item = library.get(found.item_id)
            if item is not None and found.picture == picture_of(item):  # else another picture's
                looked.append((item, found.points))
        if not looked:
            return []
        before = {
            (frame.id, item.id): self._corner(frame, item)
            for frame in self.all()
            for item, _ in looked
            if self._waits(frame, item.id)
        }
        self.aims.keep(looked)
        draw = []
        for frame in self.all():
            moved = [
                item.id
                for item, _ in looked
                if (was := before.get((frame.id, item.id))) is not None
                and (now := self._corner(frame, item)) is not None
                and max(abs(a - b) for a, b in zip(was, now, strict=True)) > AIM_MOVED
            ]
            with self._lock:
                drawing = self._drawing.get(frame.id)
                if drawing is not None and drawing.locked():
                    # Perhaps of one of these, cut as it was: thrown away,
                    # and drawn again in its place.
                    self.state(frame.id).version += 1
                for item_id in moved:
                    if self._waits(frame, item_id):
                        self._redraw_ahead(frame, item_id)
                        self._keep(frame.id)
                        draw.append(frame.id)
        return draw

    def _waits(self, frame: ExtraFrame, item_id: str) -> bool:
        ahead = self.state(frame.id).ahead
        return ahead is not None and ahead.what == "work" and ahead.item_id == item_id

    def _corner(self, frame: ExtraFrame, item: Item) -> tuple[float, float] | None:
        """Where the part of ``item`` over the whole frame begins, as
        fractions of the work; None: it is not cut by the server."""
        if not item.width or not item.height:
            return None
        size, canvas = (item.width, item.height), self.canvas(frame)
        layout = self.settings_for(frame, item, size).layout
        if layout.fit != Fit.FILL or layout.crop is None:
            return None
        x, y, _, _ = crop_box(size, canvas[0] / canvas[1], layout.crop)
        return x / size[0], y / size[1]

    # -- the tiles of its line --------------------------------------------------

    def tile_stamp(self, frame: ExtraFrame, item: Item) -> str:
        """Changes with whatever changes how ``item`` looks on the frame."""
        canvas = self.canvas(frame)
        show = frame.photo if item.kind == ItemKind.PHOTO or item.look is not None else frame.art
        framing = {key: value.model_dump(mode="json") for key, value in item.framing.items()}
        said = [
            shape(canvas),
            show.model_dump(mode="json"),
            item.look.model_dump(mode="json") if item.look is not None else None,
            framing,
            picture_of(item),
            self.aims.point(item, shape(canvas)),
            self.state(frame.id).fits.get(item.id),
            self._said(frame, item),
        ]
        return hashlib.sha256(json.dumps(said, sort_keys=True).encode()).hexdigest()[:12]

    def _described(self, frame: ExtraFrame, item: Item) -> bool:
        size = (item.width or 1, item.height or 1)
        return self._show(frame, item, size)[1] == Fit.DESCRIPTION

    def _said(self, frame: ExtraFrame, item: Item) -> str | None:
        """The text beside the work ("Opis"), None where there is none."""
        from ..player import text_block_for

        if not self._described(frame, item):
            return None
        return text_block_for(item, self.service.pl_text.text(item)).model_dump_json()

    def _wait_for_polish(self, frame: ExtraFrame, item: Item) -> None:
        """A work shown with its text is asked its Polish one ahead of
        everything else and waited for a while, as the main frame does
        (``Player.wait_for_polish``); without it, it goes in the museum's
        words."""
        job = self.service.pl_text
        if (
            not self._described(frame, item)
            or job.text(item) is not None
            or not job.enabled()
            or not job.applies(item)
        ):
            return
        try:
            self.service.ai.need_now(item.id, job.kind).result(timeout=POLISH_SECONDS)
        except Exception as err:
            log.info("frame %s: no Polish text of %s yet: %s", frame.name, item.id, err)

    def tile(self, frame: ExtraFrame, item: Item, width: int) -> bytes:
        """``item`` as it is to lie on the frame, small, for its line in the
        app (Mateusz 2026-12-25: "pomimo że wybrano opcję „wypełnij” pokazuje
        się passe-partout na miniaturach"): made of its thumbnail, in its own
        colours, with no caption (too small to be read)."""
        img = load_image(self.service.images.ensure_thumb(item))
        w, h = self.canvas(frame)
        settings = self.settings_for(frame, item, img.size)
        settings.caption = None
        small = (width, max(1, round(width * h / w)))
        described = settings.layout.fit == Fit.DESCRIPTION
        # Letters are drawn as on the frame and made small with the picture.
        canvas = (w, h) if described else small
        made = Image.fromarray(inked.framed(img, settings, canvas, self.palette(frame)))
        if described:
            made = Image.fromarray(linear_to_u8(resize_linear(made, small)))
        out = io.BytesIO()
        made.save(out, "JPEG", quality=88)
        return out.getvalue()

    # -- his own cuts ---------------------------------------------------------

    def cut(self, frame: ExtraFrame, item: Item, crop: Crop | None) -> Item:
        """``item``'s cut for frames of this one's shape kept (None: back
        to the cut chosen for it), in the way the frame shows it now: over
        the whole frame or in a passe-partout. Whatever of it such a frame
        shows or has waiting is drawn again (:meth:`draw` after this).
        ValueError: nothing of it can be cut as the frame shows it."""
        plan, _, _ = self.framing(frame, item)
        field = {Fit.FILL: "fill", Fit.FIT: "fit", Fit.DESCRIPTION: "picture"}.get(plan.fit)
        if field is None:
            raise ValueError(f"{plan.fit.value}: nothing to cut")
        key = shape(self.canvas(frame))
        kept = dict(item.framing)
        own = kept.get(key, Framing()).model_copy(update={field: crop})
        if own == Framing():
            kept.pop(key, None)
        else:
            kept[key] = own
        item = self.service.library.update(item.id, framing=kept) or item
        with self._lock:
            for other in self.all():
                if shape(self.canvas(other)) == key:
                    self._recut(other, item.id)
        return item

    def _recut(self, frame: ExtraFrame, item_id: str) -> None:
        """``item_id`` was cut anew: what the frame shows of it is shown
        again at its next call, what waits of it is drawn again in its
        place."""
        state = self.state(frame.id)
        current, waiting = state.current, state.ahead
        if current is not None and current.what == "work" and current.item_id == item_id:
            self._again(frame, state)
        elif waiting is not None and waiting.what == "work" and waiting.item_id == item_id:
            self._redraw_ahead(frame, item_id)
        else:
            return
        self._keep(frame.id)

    def _redraw_ahead(self, frame: ExtraFrame, item_id: str) -> None:
        """What waits, a picture of ``item_id``, to be drawn again in its
        place."""
        state = self.state(frame.id)
        now = state.ahead is not None and state.ahead.now
        asked = state.ahead is not None and state.ahead.asked
        state.version += 1
        self._drop_ahead(frame.id, state, back=False)
        if now and state.at_once is None:
            state.at_once = item_id
        else:
            self._back(state, item_id, asked)

    def framed(
        self, frame: ExtraFrame, item: Item, own: Framing | None = None, width: int | None = None
    ) -> bytes:
        """``item`` framed for the frame in its own colours, a JPEG
        ``width`` pixels wide: what the app lays its cut's windows over.
        Nothing is dithered and nothing kept."""
        img = load_image(self.service.images.ensure_image(item))
        settings = self.settings_for(frame, item, img.size, own)
        made = Image.fromarray(inked.framed(img, settings, self.canvas(frame), self.palette(frame)))
        if width is not None and width < made.width:
            size = (width, max(1, round(made.height * width / made.width)))
            made = Image.fromarray(linear_to_u8(resize_linear(made, size)))
        out = io.BytesIO()
        made.save(out, "JPEG", quality=88)
        return out.getvalue()

    def draw(self, frame_id: str) -> bool:
        """The frame's next picture drawn and kept, unless one waits
        already. Slow (an original, a dither): never on the event loop.
        Never raises. Returns whether a picture waits now."""
        with self._lock:
            lock = self._drawing.setdefault(frame_id, threading.Lock())
        if not lock.acquire(blocking=False):
            return False  # being drawn: that drawing sees what changed
        try:
            for _ in range(4):
                done = self._draw_once(frame_id)
                if done is not None:
                    return done
            return False
        except Exception:
            log.exception("frame %s: drawing its next picture failed", frame_id)
            return False
        finally:
            lock.release()

    def _draw_once(self, frame_id: str) -> bool | None:
        """None: what was drawn is out of date, to be drawn again."""
        frame = self.get(frame_id)
        if frame is None:
            return False
        # Asked of the library before the lock: a frame's question waits
        # for the lock, never for a playlist's rules gone through.
        library = self.service.library
        items, in_order = self.candidates(frame)
        skip = frozenset(library.spare_copies() | library.hidden().ids)
        with self._lock:
            if self.get(frame_id) != frame:
                return None
            state = self.state(frame_id)
            if state.way != inked.WAY:
                # Drawn the way of an earlier release: what the frame shows
                # and what waits for it are drawn again, as after a change
                # of its look.
                if self._dithered(frame) and (state.current is not None or state.ahead is not None):
                    self._again(frame, state)
                shown = state.current
                if (
                    state.way < inked.TRIAL_FIRST <= inked.WAY
                    and not frame.manner
                    and not state.chart
                    and self._dithered(frame)
                ):
                    # The update that brings manners to try: the work it
                    # shows in four of them first, the work itself at its
                    # button. A trial of earlier ones it still shows (or
                    # has waiting) gives way to this one.
                    if (
                        shown is not None
                        and shown.what == "work"
                        and shown.item_id
                        and state.at_once == shown.item_id
                    ):
                        state.before_chart, state.at_once = shown.item_id, None
                        state.trial, state.trial_with = list(inked.TRIAL), []
                    elif state.trial and state.before_chart:
                        state.trial, state.trial_with = list(inked.TRIAL), []
                state.way = inked.WAY
                self._keep(frame_id)
            if state.ahead is not None and self.file(frame_id, "next").is_file():
                return True
            state.ahead = None
            version = state.version
            trying = None
            if state.trial and not state.chart:
                trying = library.get(state.before_chart) if state.before_chart else None
                if trying is None:
                    state.trial = None
            asked = False
            manners = tuple(state.trial or ())
            beside = [w for w in map(library.get, state.trial_with) if w is not None]
            if state.chart:
                item, now, what = None, True, "chart"
            elif trying is not None:
                item, now, what = trying, True, "trial"
            else:
                picks = set(state.requested)
                item, now = self._pick(frame, state, items, in_order, skip)
                asked = item is not None and item.id in picks - set(state.requested)
                what = "work"
                self._keep(frame_id)
                if item is None:
                    return False
            if now:
                self._at_once.add(frame_id)
            elif item is not None:
                self._making[frame_id] = (item.id, asked)
        try:
            return self._drawn(frame, item, now, what, version, manners, beside, asked)
        finally:
            with self._lock:
                self._at_once.discard(frame_id)
                self._making.pop(frame_id, None)

    def _drawn(
        self,
        frame: ExtraFrame,
        item: Item | None,
        now: bool,
        what: str,
        version: int,
        manners: tuple[str, ...] = (),
        beside: Sequence[Item] = (),
        asked: bool = False,
    ) -> bool | None:
        """The picked work (or the chart) drawn and put to wait (the slow
        half of :meth:`_draw_once`, outside the lock)."""
        frame_id = frame.id
        try:
            if item is None:
                palette = self.kind(frame).palette  # the chart is read against the maker's
                made = chart.draw(self.canvas(frame), palette)
                title = "Plansza barw"
            elif manners == (HALVES,):
                made = self.render(frame, item)
                title = "Próba barw"
            elif what == "trial":
                made = self.render(frame, item, manners, beside)
                title = "Próba wyglądu"
            else:
                self._wait_for_polish(frame, item)
                made = self.render(frame, item)
                title = item.title
        except Exception as err:
            log.warning(
                "frame %s: %s could not be drawn: %s", frame.name, item.id if item else what, err
            )
            with self._lock:
                state = self.state(frame_id)
                state.last_error = f"{item.title if item else what}: {err}"[:300]
                if what == "trial":
                    state.trial = None  # not tried again by itself
                self._keep(frame_id)
            if what == "trial":
                return False
            return None if item is not None else False  # the next of the line
        data = made.file(self.kind(frame), frame.flipped)
        sent = self._sent(frame, made, what, manners)
        with self._lock:
            now_frame = self.get(frame_id)
            state = self.state(frame_id)
            if now_frame is None:
                return False
            if state.version != version or now_frame != frame:
                if what == "trial":
                    pass  # asked for again, or taken back: nothing of it is kept
                elif item is not None and not now:
                    self._back(state, item.id, asked)  # its turn is not lost
                elif item is not None and now and state.at_once is None:
                    state.at_once = item.id
                self._keep(frame_id)
                return None
            _write(self.file(frame_id, "next"), data)
            _write(self.file(frame_id, "next", "jpg"), made.original_jpeg())
            if sent is not None:
                _write(self.file(frame_id, "next", "png"), sent)
            digest = hashlib.sha256(sent or data).hexdigest()[:20]
            trying = what == "trial"
            state.ahead = Drawn(
                item_id=item.id if item is not None and not trying else None,
                what="chart" if item is None else "trial" if trying else "work",
                manners=list(manners) if trying else [],
                title=title,
                etag=digest,
                drawn_at=_iso(utcnow()),
                now=now,
                asked=asked,
            )
            if item is None:
                state.chart = False
            if trying:
                state.trial = None
            if state.sending is None:  # what is said of a picture on its way stays
                state.last_error = None
            self._keep(frame_id)
        if what == "trial" and manners != (HALVES,):
            log.info(
                "frame %s: a trial of %s drawn (%s), waits for it",
                frame.name,
                ", ".join(work.id for work in (item, *beside) if work is not None) or "?",
                ", ".join(
                    f"{k + 1} {name}" if inked.numbered(manners) else f"{inked.letter(name)} {name}"
                    for k, name in enumerate(manners)
                ),
            )
            return True
        log.info("frame %s: %s drawn, waits for it", frame.name, item.id if item else what)
        return True

    def draw_all(self) -> None:
        """Every frame's next picture drawn where none waits."""
        for frame in self.all():
            self.draw(frame.id)

    def warm_up(self) -> None:
        if self.all():
            inked.warm_up()

    # -- its inks ---------------------------------------------------------------

    def read_inks(
        self,
        frame_id: str,
        item_id: str | None = None,
        token: str | None = None,
        charted: bool | None = None,
    ) -> chart.Reading:
        """The frame's inks read from a scan of its chart and kept; what
        the frame showed before the chart is drawn again by them.

        ``token``: the scan as the phone just made it from the frame's own
        page (Mateusz 2026-12-20 12:38 UTC: "Kalibrację barw w całości
        przeprowadź w karcie kalibracja farb. Pomiń dodawanie do galerii
        etc."): the photograph that waits under it, which is read and
        waits no longer, whatever came of it. It is never a work of his.
        ``charted`` False: the phone found no colour chart beside the
        frame, and says so.

        Without it (an older app): ``item_id``, or the newest of his own
        works that shows the chart; once read that leaves his collection
        (it would be proposed, shown on the main frame and looked at by
        the night's tasks as a work). The scan read last is kept beside
        the frame."""
        frame = self.get(frame_id)
        if frame is None:
            raise chart.ChartError("Nie ma takiej ramki.")
        if self.settled(frame):
            raise Settled(SETTLED)
        library = self.service.library
        kind = self.kind(frame)
        photo: Image.Image | None = None
        source: Item | None = None
        scanned = b""
        known: float | None = None
        if token is not None:
            try:
                scanned, made = self.service.own_works.given(token, f"chart of frame {frame_id}")
                photo = load_image(scanned)
            except Exception as err:
                log.info("frame inks: the scan %s cannot be read: %s", token, err)
                raise chart.ChartError(
                    "Skan planszy nie dotarł na serwer w całości. Zeskanuj planszę jeszcze raz."
                ) from err
            known = self._told_bright(made)
            if not chart.has_chart(photo):
                _write(self._dir(frame_id) / CHART_FAILED, scanned)
                raise chart.ChartError(
                    "Na skanie nie widać całej planszy barw tej ramki: cztery znaczniki "
                    "w jej rogach muszą być w kadrze. Zeskanuj planszę jeszcze raz."
                )
        else:
            if item_id is not None:
                found = library.get(item_id)
                items = [found] if found is not None else []
            else:
                own = library.query(PlaylistRules(kinds=[ItemKind.OWN]), sort="recent")[1]
                items = own[:CHART_AMONG]
            for item in items:
                try:
                    scanned = self.service.images.ensure_image(item, True).read_bytes()
                    img = load_image(scanned)
                except Exception as err:
                    log.info("frame inks: %s cannot be opened: %s", item.id, err)
                    continue
                if chart.has_chart(img):
                    photo, source = img, item
                    break
            if photo is None or source is None:
                raise chart.ChartError(
                    "Wśród ostatnich skanów w Kolekcji prywatnej nie ma planszy barw tej ramki."
                )
            known = self._scan_bright(source)
        # A scan whose making is not known was most likely left as the
        # phone starts it (:data:`..imaging.brightness.DEFAULT`), not at
        # the chart's own light.
        bright = brightness.DEFAULT if known is None else known
        # The chart was drawn for the frame as it hung then: either way up.
        reading: chart.Reading | None = None
        error: chart.ChartError | None = None
        for upright in (frame.upright, not frame.upright):
            try:
                name = f"{kind.id}-{frame.id}"
                reading = chart.read(photo, kind.canvas(upright), kind.palette, name, bright)
                break
            except chart.ChartError as err:
                error = error or err
        if reading is None:
            if token is not None:
                _write(self._dir(frame_id) / CHART_FAILED, scanned)
            raise error or chart.ChartError("Nie udało się odczytać planszy.")
        if known is None:
            reading.warnings.append(
                "Nie wiem, z jaką jasnością zrobiono ten skan: przyjąłem ustawienie, "
                "od którego suwak jasności skanu zaczyna. Jeśli suwak był przestawiony, "
                "zeskanuj planszę jeszcze raz."
            )
        if charted is False:
            reading.warnings.append(
                "Telefon nie znalazł na skanie karty koloru, więc barwy są mniej pewne. "
                "Połóż kartę koloru obok ramki i zeskanuj planszę jeszcze raz."
            )
        of = source.id if source is not None else f"the scan {token}"
        kept = {
            "at": _iso(utcnow()),
            "item_id": source.id if source is not None else None,
            "bright": bright,
            "palette": reading.palette.to_json(),
            "plain": {name: list(rgb) for name, rgb in reading.plain.items()},
            "off": reading.off,
            "warnings": reading.warnings,
        }
        with self._lock:
            _write(self._calibration(frame_id).path, json.dumps(kept, indent=1).encode())
            state = self.state(frame_id)
            state.version += 1
            self._after_chart(frame, state)
            self._keep(frame_id)
        log.info(
            "frame %s: its inks read from %s (an ink's fields %.4f apart at most): %s",
            frame.name,
            of,
            reading.off,
            ", ".join(f"{c.name} {c.perceived}" for c in reading.palette.colors),
        )
        _write(self._dir(frame_id) / CHART_SCAN, scanned)
        if source is not None and source.kind == ItemKind.OWN:
            library.delete(source.id)
            self.service.images.remove(source)
            log.info(
                "frame %s: the scan of its chart (%s) left his collection", frame.name, source.id
            )
        return reading

    @staticmethod
    def _told_bright(note: object) -> float | None:
        """How light the phone made a scan, by what it said of its making
        (0: as its colour chart measured it); None where it said nothing."""
        if not isinstance(note, dict):
            return None
        value = note.get("bright")
        if isinstance(value, int | float):
            return float(value)
        if "balance" in note:
            return 0.0  # no colour chart beside it: nothing was lit
        return None

    def _scan_bright(self, item: Item) -> float | None:
        """How light the phone made the scan ``item`` came of (0: as its
        colour chart measured it), by what it said with the scan itself
        or in the note of what the scan was made of; None where neither
        is kept (a scan older than two weeks, a photograph that was no
        scan)."""

        try:
            for scan in self.service.own_works.kept_sources():
                if scan.get("item") != item.id:
                    continue
                note = scan.get("note")
                inner = note.get("note") if isinstance(note, dict) else None
                for said in (scan.get("made"), note, inner):
                    value = self._told_bright(said)
                    if value is not None:
                        return value
        except Exception as err:
            log.info("frame inks: the scan's note of %s unreadable: %s", item.id, err)
        return None

    def _after_chart(self, frame: ExtraFrame, state: FrameState) -> None:
        """New inks: what waited is drawn again, and the work the chart
        took the place of comes back."""
        state.chart = False
        waiting = state.ahead
        self._drop_ahead(frame.id, state)
        showing = state.current is not None and state.current.what == "chart"
        if showing or (waiting is not None and waiting.what == "chart"):
            if state.before_chart and state.at_once is None:
                state.at_once = state.before_chart
            state.before_chart = None
        elif state.at_once is None and state.current is not None and state.current.item_id:
            state.at_once = state.current.item_id

    @staticmethod
    def settled(frame: ExtraFrame) -> bool:
        """The frame's look was found by his eye on its sheets, for the
        inks it has (a manner is kept with it): other inks would move
        every colour of that look, so they are neither read anew nor
        given up while it is kept (Mateusz 2026-12-24 08:35 UTC, of the
        app's "Kalibracja farb": "Może je usuń? Bo chyba mogą popsuć
        całą kalibrację."; that page is out of the app since, and an
        app before it is refused here). To measure them again the
        manner is taken off first, from his Mac as it was put on."""
        return bool(frame.manner)

    def forget_inks(self, frame_id: str) -> bool:
        """Back to the inks as the frame's maker measured them."""
        with self._lock:
            frame = self.get(frame_id)
            if frame is None:
                return False
            if self.settled(frame):
                raise Settled(SETTLED)
            self._calibration(frame_id).path.unlink(missing_ok=True)
            state = self.state(frame_id)
            state.version += 1
            self._after_chart(frame, state)
            self._keep(frame_id)
            return True

    # -- for the app ------------------------------------------------------------

    def view(self, frame: ExtraFrame, now: datetime | None = None) -> FrameView:
        now = now or utcnow()
        library = self.service.library
        with self._lock:
            state = self.state(frame.id).model_copy(deep=True)

        def titled(item: Item) -> ItemSummary:
            """With its Polish title once it has one, as the main frame's."""
            made = ItemSummary.of(item)
            if (text := self.service.pl_text.text(item)) is not None:
                made.title_pl = text.title
            return made

        def summary(item_id: str | None) -> ItemSummary | None:
            item = library.get(item_id) if item_id else None
            return titled(item) if item is not None else None

        current, ahead = state.current, state.ahead
        waiting = ahead if ahead is not None and ahead.now else None
        making = self._making.get(frame.id) if ahead is None else None
        line = [i for i in (state.at_once, *state.requested) if i]
        if ahead is not None and ahead.item_id and not ahead.now:
            line.insert(0, ahead.item_id)
        if making is not None:
            line.insert(0, making[0])
        asked = {i for i in (state.at_once, *state.requested) if i}
        if ahead is not None and ahead.asked and ahead.item_id:
            asked.add(ahead.item_id)
        if making is not None and making[1]:
            asked.add(making[0])
        now_on = current.item_id if current is not None else None
        before = [i for i in dict.fromkeys(reversed(state.history)) if i != now_on]
        history = [i for i in map(library.get, before[:HISTORY_SHOWN]) if i is not None]
        coming = list(dict.fromkeys([*line, *state.queue]))[:8]
        works = [i for i in map(library.get, coming) if i is not None]
        upcoming = [titled(item) for item in works]
        slept_at = _parse(state.slept_at)
        wake = (
            slept_at + timedelta(seconds=(state.slept or 0) * state.clock)
            if slept_at is not None and state.slept
            else None
        )
        leave = max(LATE, timedelta(seconds=(state.slept or 0) * LATE_SHARE))
        seen = state.seen
        canvas = self.canvas(frame)
        palette = self.palette(frame)
        low = bool(
            seen is not None
            and seen.battery_mv is not None
            and not seen.usb
            and seen.battery_mv < BATTERY_LOW
        )
        level = None
        if seen is not None and seen.battery_mv is not None and not seen.usb:
            share = (seen.battery_mv - BATTERY_EMPTY) / (BATTERY_FULL - BATTERY_EMPTY)
            level = round(100 * min(max(share, 0.0), 1.0))
        kind = self.kind(frame)
        missed = wake is not None and now > wake + leave
        if kind.pushed:
            # Its maker's cloud says how it is; nothing is known of wakes.
            level = seen.battery if seen is not None else None
            low = level is not None and level <= PUSHED_LOW and not (seen and seen.charging)
            away = _parse(seen.at) if seen is not None else None
            asleep = seen is not None and seen.link == "SLEEPING"
            missed = away is not None and not asleep and now > away + LATE
        return FrameView(
            frame=frame,
            kind_name=kind.name,
            url="" if kind.pushed else self.url(frame),
            pushed=kind.pushed,
            sending=kind.pushed and state.sending is not None and state.sending.number is not None,
            width=canvas[0],
            height=canvas[1],
            short_mm=self.kind(frame).short_mm,
            current=summary(current.item_id) if current is not None else None,
            current_what=current.what if current is not None else None,
            picture=current.etag if current is not None else None,
            taken_at=current.taken_at if current is not None else None,
            waiting=summary(waiting.item_id) if waiting is not None else None,
            waiting_what=waiting.what if waiting is not None else None,
            waiting_picture=waiting.etag if waiting is not None else None,
            upcoming=upcoming,
            tiles={item.id: self.tile_stamp(frame, item) for item in (*works, *history)},
            queued=[s.id for s in upcoming if s.id in asked],
            history=[titled(item) for item in history],
            history_at={i.id: state.shown[i.id] for i in history if i.id in state.shown},
            fits={
                i: state.fits[i]
                for i in (now_on, *(w.id for w in (*works, *history)))
                if i is not None and i in state.fits
            },
            last_change_at=state.last_change_at,
            next_change_at=state.next_change_at,
            next_wake_at=_iso(wake) if wake is not None else None,
            seen=seen,
            missed=missed,
            battery_low=low,
            battery_level=level,
            calibrated_at=self._calibration(frame.id).at(),
            inks=[InkSwatch(name=c.name, rgb=c.perceived) for c in palette.colors],
            last_error=state.last_error,
        )

    def _as_seen(self, frame: ExtraFrame, codes: np.ndarray) -> Image.Image:
        """About how the frame's inks show a panel's file of ``codes``,
        the way the frame is looked at."""
        if frame.flipped:
            codes = codes[::-1, ::-1]
        if (codes.shape[1], codes.shape[0]) != self.canvas(frame):
            codes = np.rot90(codes, k=-1)  # back from the panel's own way
        measured = self.palette(frame)
        table = np.full(16, measured.white_index(), dtype=np.uint8)
        for index, name in enumerate(measured.names):
            table[bmp.INK_CODES[name]] = index
        return inked.simulated(table[codes], measured)

    def picture(
        self, frame_id: str, which: str = "current", inks: bool = True, width: int | None = None
    ) -> bytes | None:
        """What the frame shows (or is to show next) for the app, as a
        JPEG ``width`` pixels wide: about as its inks show it (the dots
        run together in a smaller picture as they do for the eye), or the
        framed picture in its own colours."""
        frame = self.get(frame_id)
        if frame is None or which not in ("current", "next"):
            return None
        if inks:
            path = self.file(frame_id, which)
            if not path.is_file():
                return None
            img = self._as_seen(frame, bmp.decode(path.read_bytes()))
        else:
            path = self.file(frame_id, which, "jpg")
            if not path.is_file():
                return None
            img = Image.open(io.BytesIO(path.read_bytes())).convert("RGB")
        if width is not None and width < img.width:
            size = (width, max(1, round(img.height * width / img.width)))
            img = Image.fromarray(linear_to_u8(resize_linear(img, size)))
        out = io.BytesIO()
        img.save(out, "JPEG", quality=88)
        return out.getvalue()


def shape(canvas: tuple[int, int]) -> str:
    """Where a work's cuts for a canvas of this shape are kept in
    ``Item.framing``, beside the main frame's by its orientation: "3x4"
    for an OpenPaper L hung upright, "4x3" lying. Frames of one shape
    share them."""
    w, h = canvas
    part = math.gcd(w, h) or 1
    return f"{w // part}x{h // part}"


def _within(size: tuple[int, int], aspect: float, crop: Crop) -> Crop:
    """``crop`` with the middle of the part it shows, moved in from the
    picture's edges, as its place (the app's crop screen starts from it)."""
    left, top, right, bottom = crop_box(size, aspect, crop)
    w, h = size
    return Crop(x=(left + right) / 2 / w, y=(top + bottom) / 2 / h, zoom=crop.zoom)


def _tag(frame: ExtraFrame, what: str) -> str:
    text = f"{what}:{frame.id}:{frame.name}:{frame.upright}:{frame.flipped}"
    return hashlib.sha256(text.encode()).hexdigest()[:20]


def _write(path: Path, data: bytes) -> None:
    """The file whole or not at all (a frame may ask while it is written)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.{secrets.token_hex(4)}.tmp")
    try:
        tmp.write_bytes(data)
        tmp.replace(path)
    finally:
        with contextlib.suppress(OSError):
            tmp.unlink(missing_ok=True)


def _number(text: str | None) -> int | None:
    try:
        return int(float(text)) if text not in (None, "") else None
    except ValueError:
        return None


def _flag(text: str | None) -> bool | None:
    return None if text in (None, "") else text.strip() in ("1", "true", "True")


def _seen(headers: Mapping[str, str], now: datetime) -> Seen:
    def said(name: str) -> str | None:
        return headers.get(f"x-openpaper-{name}")

    return Seen(
        at=_iso(now),
        battery_mv=_number(said("battery-millivolts")),
        usb=_flag(said("usb-connected")),
        charging=_flag(said("charging")),
        firmware=(said("firmware-version") or "")[:40] or None,
        display=(said("display") or "")[:20] or None,
        wakeup=(said("wakeup") or "")[:20] or None,
        rssi=_number(said("wifi-rssi")),
        orientation=_number(said("orientation")),
    )
