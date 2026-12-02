"""The artists the catalogue has too few works of, asked for by name at
night (Mateusz 2026-12-02: „a gdyby szukać od razu tego czego chcemy? Na
podstawie katalogu szykować zapytania o to czego brakuje”; „skoro ten
mechanizm działa, to może dobierajmy korzystając właśnie z tego
mechanizmu”; the plan of 2026-12-02, „Plan doboru dzieł do katalogu”).

A search for one artist, as Szukaj's for Magritte, brings page after page
of works that are taken; the random draws bring one here and one there (a
run of 2026-12-02: 252 of 321 works from the twelve painters asked for).
The list that comes with the server (:data:`SHIPPED`, written by
``scripts/creator_list.py``) holds, for every share of the draws (the
paintings of each period, watercolours, drawings, prints, posters), the
artists Wikidata has works of that kind with a picture on Commons, with
how many and how many Wikipedias write of them.

Each batch every share of :func:`draw_plan.shares` takes :data:`NAMED` of
its works from its artists asked for by name, the rest from the random
draws (Mateusz: „ok” to 10 % left to chance). An artist has no bound
(„to chyba niskie limity… nie wiem czy są potrzebne”): asked for, he gives
all the sources have. The catalogue stays wide by the order: first the
artists the catalogue has the smallest part of, the better known first,
watercolours before drawings (he prefers colour, „preferuję kolorowe
dzieła (malarstwo, akwarele)”, with no bound on them either). An artist
asked is left :data:`REST` days; one the catalogue has all of is asked no
more until the list says the sources have more.

What the catalogue has of each artist is kept (:class:`Have`, library
state) and added to as works come in, counted anew once in
:data:`RECOUNT_DAYS` or when the list changes (his „dodaj pamięć tego i
uzupełnianie po dobraniu”): works taken out since are caught then.
"""

from __future__ import annotations

import csv
import gzip
import io
import logging
import math
from collections import Counter, defaultdict
from collections.abc import Callable, Iterable, Sequence
from dataclasses import dataclass
from datetime import date, timedelta
from functools import lru_cache
from pathlib import Path
from typing import Any

from .draw_plan import Share, kind_of, period_of
from .models import Item
from .vocabulary import fold

log = logging.getLogger(__name__)

SHIPPED = Path(__file__).parent.parent / "data" / "creators.tsv.gz"
#: Raised with every new list: what the catalogue has is counted anew.
LIST = 1
#: Library state: the artists asked for (``"<list>|<qid>"``), with the day.
ASKED_KEY = "artist-gaps"
#: Library state: what the catalogue has of each name (:class:`Have`).
HAVE_KEY = "artist-gaps-have"
#: Days what the catalogue has is kept before it is counted anew.
RECOUNT_DAYS = 7
#: The part of a share's works asked for by name; the rest is drawn.
NAMED = 0.9
#: Artists asked for in a share, at most, in a batch.
A_SHARE = 30
#: The works asked for in a share, against its part of the batch: the
#: sources give fewer than the list says (some are taken, some not found).
ASK_OVER = 3
#: Works an artist is counted on for a share's asking (he gives all he
#: has): a share asks several artists, not one with a thousand works.
COUNTED_EACH = 20
#: Never asked for, whatever the list says.
BARRED = frozenset({"Q352"})  # Adolf Hitler: his paintings are on Wikidata
#: Watercolours (gouaches, pastels) ahead of drawings in drawings' share.
COLOUR = 2.0
#: Days an artist asked is left.
REST = 30


@dataclass(frozen=True)
class Creator:
    #: The list: ``painting:<period>`` (``draw_plan.PERIODS``), ``watercolour``,
    #: ``drawing``, ``print`` or ``poster``.
    list: str
    qid: str
    name: str
    #: Wikipedias writing of the artist.
    links: int
    #: Works of the list's kind Wikidata has of the artist with a picture.
    works: int
    #: Another name the catalogue may know the artist by (Polish label).
    other: str = ""

    def names(self) -> set[str]:
        return {fold(n).strip() for n in (self.name, self.other) if n.strip()}


@lru_cache(maxsize=1)
def shipped() -> tuple[Creator, ...]:
    """The list that comes with the server."""
    found: list[Creator] = []
    try:
        with gzip.open(SHIPPED, "rt", encoding="utf-8") as f:
            for row in csv.reader(io.StringIO(f.read()), delimiter="\t"):
                if len(row) < 5 or not row[1].startswith("Q"):
                    continue
                if not row[3].isdigit() or not row[4].isdigit():
                    continue
                other = row[5] if len(row) > 5 else ""
                found.append(Creator(row[0], row[1], row[2], int(row[3]), int(row[4]), other))
    except OSError as err:
        log.warning("artist gaps: the list that comes with the server not read (%s)", err)
    return tuple(found)


def counted_in(item: Item) -> str | None:
    """Where ``item`` counts in :class:`Have`: ``painting:<period>`` or its
    kind; None for a work of no kind, or a painting of no known year."""
    kind = kind_of(item)
    if kind != "painting":
        return kind
    period = period_of(item.year)
    return None if period is None else f"painting:{period}"


def _have_of(lst: str) -> str:
    """The count a list's artists are measured by: watercolours are
    drawings to the shares."""
    return "drawing" if lst == "watercolour" else lst


def lists_of(share: Share) -> list[str]:
    """The lists whose artists ``share`` asks for."""
    if share.kind == "painting":
        period = period_of(share.year_from if share.year_from is not None else share.year_to)
        return [] if period is None else [f"painting:{period}"]
    if share.kind == "drawing":
        return ["watercolour", "drawing"]
    return [share.kind]


class Have:
    """Works of each artist's name (folded) the catalogue has, by where
    they count (:func:`counted_in`): kept in the library's state, added to
    as works come in (:meth:`took`), counted anew from ``items`` once in
    :data:`RECOUNT_DAYS` or with a new list."""

    def __init__(
        self, kept: dict[str, Any] | None, items: Callable[[], Iterable[Item]], today: date
    ) -> None:
        kept = kept or {}
        since = (today - timedelta(days=RECOUNT_DAYS)).isoformat()
        self.counts: dict[str, Counter[str]] = defaultdict(Counter)
        if kept.get("list") == LIST and str(kept.get("counted", "")) > since:
            self.counted = str(kept["counted"])
            for where, names in (kept.get("have") or {}).items():
                self.counts[where].update({n: int(c) for n, c in names.items()})
            return
        self.counted = today.isoformat()
        for item in items():
            self.took(item)

    def took(self, item: Item) -> None:
        if not item.artist or (where := counted_in(item)) is None:
            return
        self.counts[where][fold(item.artist).strip()] += 1

    def of(self, creator: Creator) -> int:
        counts = self.counts.get(_have_of(creator.list))
        if not counts:
            return 0
        return max((counts[n] for n in creator.names()), default=0)

    def kept(self) -> dict[str, Any]:
        return {
            "list": LIST,
            "counted": self.counted,
            "have": {where: dict(c) for where, c in self.counts.items()},
        }


def wanted(
    have: Have,
    asked: dict[str, str],
    today: date,
    shares: Sequence[Share],
    count: int,
    creators: Iterable[Creator] | None = None,
) -> list[tuple[Share, Creator]]:
    """The artists each of ``shares`` asks for in a batch of ``count``:
    those the catalogue has the smallest part of, the better known first,
    until they hold :data:`ASK_OVER` times its works asked for by name, each
    counted on for :data:`COUNTED_EACH` at most (at most :data:`A_SHARE`),
    of those not asked for in :data:`REST` days."""
    since = (today - timedelta(days=REST)).isoformat()
    by_list: dict[str, list[Creator]] = defaultdict(list)
    for creator in shipped() if creators is None else creators:
        by_list[creator.list].append(creator)
    found: list[tuple[Share, Creator]] = []
    taken: set[str] = set()
    for share in shares:
        scored: list[tuple[float, int, Creator]] = []
        for lst in lists_of(share):
            for creator in by_list.get(lst, ()):
                if (
                    creator.qid in taken
                    or creator.qid in BARRED
                    or asked.get(f"{lst}|{creator.qid}", "") > since
                ):
                    continue
                gap = creator.works - have.of(creator)
                if gap <= 0:
                    continue
                score = gap / creator.works * math.log1p(creator.links)
                if lst == "watercolour":
                    score *= COLOUR
                scored.append((score, gap, creator))
        scored.sort(key=lambda s: s[0], reverse=True)
        enough = share.share * NAMED * count * ASK_OVER
        asked_for = 0
        for _, gap, creator in scored[:A_SHARE]:
            if asked_for >= enough:
                break
            found.append((share, creator))
            taken.add(creator.qid)
            asked_for += min(gap, COUNTED_EACH)
    return found


def mark(asked: dict[str, str], chosen: Iterable[tuple[Share, Creator]], today: date) -> None:
    """Note ``chosen`` as asked for ``today``; forget those past their rest."""
    since = (today - timedelta(days=REST)).isoformat()
    for key in [k for k, day in asked.items() if day <= since]:
        del asked[key]
    for _, creator in chosen:
        asked[f"{creator.list}|{creator.qid}"] = today.isoformat()
