"""The painters the catalogue has too few works of, asked for by name at
night (Mateusz 2026-12-02: „a gdyby szukać od razu tego czego chcemy? Na
podstawie katalogu szykować zapytania o to czego brakuje”; „Dokładnie o to
mi chodziło”).

A search for one painter, as Szukaj's for Magritte, brings page after page
of works that are taken; the random draws bring one here and one there.
The list that comes with the server (:data:`SHIPPED`, written by
``scripts/painter_list.py``) holds the painters Wikidata has many paintings
of with a picture on Commons, with how many and how many Wikipedias write
of them. Each night the painters whose gap is widest (the paintings the
catalogue has of them, by name, against :data:`ENOUGH` or as many as there
are), the better known first, are asked for: their paintings through
Wikidata and Commons (``WikidataDraws.by_artist``) and, with "Użytek
prywatny", on WikiArt. A painter asked is left :data:`REST` days.
"""

from __future__ import annotations

import csv
import gzip
import io
import logging
import math
from collections import Counter
from collections.abc import Iterable
from dataclasses import dataclass
from datetime import date, timedelta
from functools import lru_cache
from pathlib import Path

from .models import Item
from .vocabulary import fold

log = logging.getLogger(__name__)

SHIPPED = Path(__file__).parent.parent / "data" / "painters.tsv.gz"
#: Library state: the painters asked for, with the day.
ASKED_KEY = "artist-gaps"
#: Paintings of one painter the catalogue is to have, at most.
ENOUGH = 40
#: Painters asked for in a night.
A_NIGHT = 12
#: Works of a painter taken from one source in a night, at most.
EACH = 20
#: The part of a batch the painters asked for take, at most; the shares
#: of kinds and periods the rest (Mateusz 2026-12-02).
SHARE = 1 / 3
#: Days a painter asked is left.
REST = 30


@dataclass(frozen=True)
class Painter:
    qid: str
    name: str
    #: Wikipedias writing of the painter.
    links: int
    #: Paintings Wikidata has of the painter with a picture on Commons.
    paintings: int
    #: Other names the catalogue may know the painter by (Polish label).
    other: str = ""


@lru_cache(maxsize=1)
def shipped() -> tuple[Painter, ...]:
    """The list that comes with the server."""
    found: list[Painter] = []
    try:
        with gzip.open(SHIPPED, "rt", encoding="utf-8") as f:
            for row in csv.reader(io.StringIO(f.read()), delimiter="\t"):
                if len(row) < 4 or not row[0].startswith("Q") or not row[2].isdigit():
                    continue
                other = row[4] if len(row) > 4 else ""
                found.append(Painter(row[0], row[1], int(row[2]), int(row[3]), other))
    except OSError as err:
        log.warning("artist gaps: the list that comes with the server not read (%s)", err)
    return tuple(found)


def have(items: Iterable[Item]) -> Counter[str]:
    """Works of each artist's name (folded) in the catalogue."""
    return Counter(fold(i.artist).strip() for i in items if i.artist)


def wanted(
    items: Iterable[Item],
    asked: dict[str, str],
    today: date,
    most: int = A_NIGHT,
    painters: Iterable[Painter] | None = None,
) -> list[Painter]:
    """The ``most`` painters whose gap is widest, the better known first,
    of those not asked for in the last :data:`REST` days."""
    counts = have(items)
    since = (today - timedelta(days=REST)).isoformat()
    scored: list[tuple[float, Painter]] = []
    for painter in shipped() if painters is None else painters:
        if asked.get(painter.qid, "") > since:
            continue
        names = {fold(n).strip() for n in (painter.name, painter.other) if n.strip()}
        got = max((counts[n] for n in names), default=0)
        gap = min(painter.paintings, ENOUGH) - got
        if gap <= 0:
            continue
        scored.append((gap * math.log1p(painter.links), painter))
    scored.sort(key=lambda s: s[0], reverse=True)
    return [p for _, p in scored[:most]]
