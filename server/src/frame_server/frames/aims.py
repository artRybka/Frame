"""What a work is cut about where it fills a further frame: the points the
phone finds, as Galeria finds them (Mateusz 2026-12-25 13:04 UTC:
"kadruj na temat dla ramek dodatkowych podobnie jak kadruje Galeria w
podglądzie na pełen ekran").

Galeria cuts about what Apple's Vision sees in the picture (its faces,
figures and what draws the eye, ``SubjectFocus.swift``), which only a phone
can ask. So the app asks which works the frames are to show soon
(:class:`Wanted`), looks at their thumbnails for the frames' shapes and
hands the points over; they are kept here by the canvas's shape, for the
picture they were found on. Until it did, a work is cut about what the
server itself finds (``imaging/interest.py``).
"""

from __future__ import annotations

import hashlib
import json
import logging
import threading
from collections.abc import Iterable, Mapping
from pathlib import Path
from typing import Annotated

from pydantic import BaseModel, Field

from ..library import Item

log = logging.getLogger(__name__)

#: Works whose points are kept, the last found of them.
KEPT = 5000
Share = Annotated[float, Field(ge=0, le=1)]
Point = tuple[Share, Share]


class Wanted(BaseModel):
    """A work the phone is to look at: its thumbnail as it is now
    (``picture``), for frames of these shapes (width to height)."""

    item_id: str
    picture: str
    shapes: dict[str, float]


class Found(BaseModel):
    """What it found: fractions of the thumbnail from its top left."""

    item_id: str
    picture: str
    points: dict[str, Point]


def picture_of(item: Item) -> str:
    """Which picture of the work a point was found on: another copy or
    another cut of the photograph has other places in it."""
    text = f"{item.picture_key()}|{item.picture_stamp}|{item.cut_version()}"
    return hashlib.sha256(text.encode()).hexdigest()[:12]


class Aims:
    def __init__(self, path: Path) -> None:
        self.path = path
        self._lock = threading.Lock()
        self._kept: dict[str, Found] | None = None

    def _load(self) -> dict[str, Found]:
        if self._kept is None:
            kept: dict[str, Found] = {}
            if self.path.is_file():
                try:
                    for raw in json.loads(self.path.read_text()):
                        found = Found.model_validate(raw)
                        kept[found.item_id] = found
                except (ValueError, TypeError, OSError) as err:
                    log.warning("the frames' aims are unreadable: %s", err)
            self._kept = kept
        return self._kept

    def point(self, item: Item, shape: str) -> Point | None:
        with self._lock:
            found = self._load().get(item.id)
        if found is None or found.picture != picture_of(item):
            return None
        return found.points.get(shape)

    def keep(self, some: Iterable[tuple[Item, Mapping[str, Point]]]) -> None:
        with self._lock:
            kept = self._load()
            for item, points in some:
                picture = picture_of(item)
                was = kept.pop(item.id, None)
                before = was.points if was is not None and was.picture == picture else {}
                kept[item.id] = Found(item_id=item.id, picture=picture, points={**before, **points})
            while len(kept) > KEPT:
                del kept[next(iter(kept))]
            rows = [found.model_dump(mode="json") for found in kept.values()]
            self.path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.path.with_suffix(".tmp")
            tmp.write_text(json.dumps(rows, ensure_ascii=False))
            tmp.replace(self.path)
