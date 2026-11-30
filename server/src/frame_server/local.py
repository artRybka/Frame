"""The day it is where the frame hangs.

The server's own clock is UTC in its container, and "today" was asked of
it (``date.today()``) in nearly forty places: Propozycje dnia, the study of
the day, Odkrywaj's cards and Galeria's good works turned over at 01:00 by
the frame's clock in winter and at 02:00 in summer, and the night's work,
begun at 01:30 by the frame's clock (``night.NIGHT_START``), would have
made "today's" things for yesterday all summer (the audit of 2026-11-30).
The day is the frame's own, by the time zone in its settings
(``FrameSettings.timezone``), which the night and the schedule go by
already.

``follow`` says whose zone; with none followed (a library alone in a test,
a tool) the day is the machine's, as before.
"""

from __future__ import annotations

import time
from collections.abc import Callable
from datetime import date, datetime, tzinfo

#: The zone is asked again this often: the settings are read and checked
#: whole each time, too much for every "today" of a list's works.
ZONE_KEPT = 5.0

_zone: Callable[[], tzinfo | None] | None = None
_kept: tuple[float, tzinfo | None] | None = None


def follow(zone: Callable[[], tzinfo | None] | None) -> None:
    """From now on the day is that of ``zone()`` (None, or a zone of None:
    the machine's own)."""
    global _zone, _kept
    _zone = zone
    _kept = None


def zone() -> tzinfo | None:
    """The frame's time zone, None when nobody said whose to follow."""
    global _kept
    asked = _zone
    if asked is None:
        return None
    kept = _kept
    now = time.monotonic()
    if kept is not None and now - kept[0] < ZONE_KEPT:
        return kept[1]
    try:
        found = asked()
    except Exception:  # the settings unread just now: as last known
        found = kept[1] if kept is not None else None
    _kept = (now, found)
    return found


def today() -> date:
    """The day by the frame's clock."""
    where = zone()
    return date.today() if where is None else datetime.now(where).date()
