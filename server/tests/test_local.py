"""The day is the frame's own, by the time zone in its settings, not the
day of the server's clock (UTC in its container): "today" turned at 01:00
by the frame's clock in winter and at 02:00 in summer, and the night's
work, begun at 01:30, would have made today's things for yesterday all
summer (the audit of 2026-11-30)."""

from __future__ import annotations

from datetime import date, datetime
from pathlib import Path
from zoneinfo import ZoneInfo

import frame_server
from frame_server import gallery, local
from frame_server import player as player_module
from frame_server.config import Settings
from frame_server.service import FrameService

#: 25 hours apart: never the same day in both.
EAST = ZoneInfo("Pacific/Kiritimati")
WEST = ZoneInfo("Pacific/Pago_Pago")


def _day_in(zone: ZoneInfo) -> set[date]:
    """The day there, read around a call (midnight may fall between)."""
    return {datetime.now(zone).date()}


def test_the_day_is_that_of_the_zone_followed() -> None:
    try:
        local.follow(lambda: EAST)
        before = _day_in(EAST)
        east = local.today()
        assert east in before | _day_in(EAST)
        local.follow(lambda: WEST)
        assert local.today() < east
        local.follow(lambda: None)  # a service that is gone
        assert local.today() in {date.today(), datetime.now().date()}
    finally:
        local.follow(None)
    assert local.zone() is None and local.today() == date.today()


def test_the_service_follows_its_frames_time_zone(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.setattr(local, "ZONE_KEPT", 0.0)  # the setting is read each time here
    service = FrameService(Settings(data_dir=tmp_path, seed_library=False, scheduler=False))
    # What the day decides goes by it: Galeria's good works of the day.
    days: list[date] = []
    monkeypatch.setattr(gallery, "_good_works", lambda lib, user, day: days.append(day) or [])
    try:
        assert local.zone() == ZoneInfo("Europe/Warsaw")  # as the frame is set at first
        service.library.set_state(player_module.SETTINGS_KEY, {"timezone": EAST.key})
        before = _day_in(EAST)
        east = local.today()
        assert east in before | _day_in(EAST)
        gallery.next_works(service.library, "owner", 1, lambda *_: [])
        service.library.set_state(player_module.SETTINGS_KEY, {"timezone": WEST.key})
        west = local.today()
        assert west < east
        gallery.next_works(service.library, "owner", 1, lambda *_: [])
        # One of the two is never the day of the server's own clock.
        assert days[0] >= east and days[-1] in (west, _day_in(WEST).pop()) and days[-1] < days[0]
    finally:
        local.follow(None)


def test_the_zone_is_not_read_for_every_day_asked(monkeypatch) -> None:
    reads: list[int] = []

    def zone() -> ZoneInfo:
        reads.append(1)
        return EAST

    try:
        local.follow(zone)
        for _ in range(1000):  # a list's works, each asked about today
            local.today()
        assert len(reads) == 1
    finally:
        local.follow(None)


def test_nothing_asks_the_servers_own_clock_for_the_day() -> None:
    """``date.today()`` is the container's day (UTC). Only the periods'
    names made when the vocabulary is read take the year from it."""
    source = Path(frame_server.__file__).parent
    found = sorted(
        str(path.relative_to(source))
        for path in source.rglob("*.py")
        if path.name != "local.py"
        for line in path.read_text().splitlines()
        if "date.today()" in line
    )
    assert found == ["library/vocabulary.py"]
