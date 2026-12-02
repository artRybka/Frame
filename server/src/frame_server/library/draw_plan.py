"""What the catalogue's random draws ask the museums for (Mateusz
2026-11-29: "za dużo grafiki i rysunku … chciałbym większej różnorodności w
malarstwie").

Until then every kind (painting, print, drawing, poster) had one stream per
museum and the turns went round them alike: three streams in four brought
works on paper, and in the week to 2026-11-29 the catalogue took in 46 %
prints, 20 % drawings and 14.5 % paintings. Now each kind, and each period
of painting, has a share of a batch (:data:`KINDS`, :data:`PERIODS`): the
streams of a share stop being asked once it has its works. A period the
catalogue's paintings have too little of gets more than its target, one
they have too much of less (:func:`shares`), so the catalogue moves towards
the targets. A period asked of a museum is also a search of its own: the
draws reach past the first 10 000 results of "every painting".

A share's museums are drawn by how many new works each brought the last
times (:class:`Yields`): one whose paintings are mostly in the catalogue
already, or who has few, is asked less and less, never not at all.

What the server takes in unasked takes a work of nobody known
(``artists.is_artist``) only :data:`NOBODY_TAKEN` of the times; Szukaj,
hearts, playlists and the classics (``classics.py``) take every one. An
artist has no bound (Mateusz 2026-12-02: „limit 150 dla autora jest bez
sensu”), and a work whose picture came is taken, in the share it is of
(„Jeżeli coś już do nas przyszło, to trzeba to brać!”).
"""

from __future__ import annotations

import random
from collections import Counter
from collections.abc import Callable, Iterable, Sequence
from dataclasses import dataclass
from functools import lru_cache
from typing import Any

from .artists import is_artist
from .models import Item
from .museums import Kind
from .vocabulary import fold, term, term_matches


@dataclass(frozen=True)
class Share:
    """A part of a batch: ``share`` of its works of ``kind``, made between
    ``year_from`` and ``year_to`` when given."""

    kind: Kind
    share: float
    year_from: int | None = None
    year_to: int | None = None
    #: How its works are asked for: "" drawn at random, "names" asked for
    #: by their artists' names (``artist_gaps``).
    by: str = ""

    def holds(self, year: int | None) -> bool:
        """``year`` is within the share's years (any without them)."""
        if self.year_from is None and self.year_to is None:
            return True
        return year is not None and (
            (self.year_from is None or year >= self.year_from)
            and (self.year_to is None or year <= self.year_to)
        )

    @property
    def key(self) -> str:
        way = f"~{self.by}" if self.by else ""
        if self.year_from is None and self.year_to is None:
            return self.kind + way
        return f"{self.kind}:{self.year_from or ''}-{self.year_to or ''}{way}"


#: The kinds' shares of a batch's random draws. Watercolours, gouaches and
#: pastels are drawings to the museums.
KINDS: dict[Kind, float] = {"painting": 0.55, "drawing": 0.25, "print": 0.15, "poster": 0.05}
#: Periods of painting and the share of the catalogue's paintings each is
#: to come to (2026-11-29: before 1400 1 %, 1400–1599 8.5 %, 1600s 14.5 %,
#: 1700s 13 %, 1800s 36 %, 1900s 21 %).
PERIODS: tuple[tuple[int | None, int | None, float], ...] = (
    (None, 1399, 0.03),
    (1400, 1599, 0.12),
    (1600, 1699, 0.15),
    (1700, 1799, 0.14),
    (1800, 1899, 0.30),
    (1900, None, 0.26),
)
#: How far a period's share of a batch may move off its target, both ways.
LEANS = (0.25, 3.0)
#: Museums asked for each share in a batch (each a stream of its own): of
#: nine shares and 16 museums all were 144 streams, each asking its first
#: page before a work came.
MUSEUMS_A_SHARE = 6
#: Of works by nobody known, the share taken in.
NOBODY_TAKEN = 0.35
#: The state with each museum's yield for each share.
YIELDS_KEY = "draw_yields"
#: How much a batch's yield counts against what was known (moving average).
YIELD_WEIGHT = 0.3
#: A museum never asked yields this until it has been.
YIELD_FIRST = 0.5
#: The least weight a museum keeps for a share.
YIELD_FLOOR = 0.05


#: How far a share may run ahead of the batch's pace (its part of its
#: quota taken, against the whole batch's) while a share behind it can still
#: be asked: the 1800s filled a batch before the 1500s brought a work
#: (2026-12-01: 41 of 61 paintings, the 1500s 1).
PACE_LEAD = 0.15


@lru_cache(maxsize=1)
def _painting_term() -> Any:
    return term("technique:painting")


@lru_cache(maxsize=4)
def _term(name: str) -> Any:
    return term(name)


def kind_of(item: Item) -> Kind | None:
    """The kind of share ``item`` counts in, as Szukaj's techniques tell
    it; None for what is none of them (ceramics, furniture...)."""
    if painted(item):
        return "painting"
    for kind in ("poster", "print", "drawing"):
        if term_matches(_term(f"technique:{kind}"), item):
            return kind
    return None


def painted(item: Item) -> bool:
    """A painting as Szukaj's "Malarstwo" tells it: Paris's "huile sur
    toile" is one, a drawing touched with gouache is not (``is_painting``
    took the one for no painting and the other for one, 2026-12-01)."""
    return term_matches(_painting_term(), item)


def fits(source: str, share: Share) -> bool:
    """Whether ``source`` is drawn from for ``share``: Wikidata for
    paintings and posters (``wikidata_draws``), WikiArt for the paintings of
    the 1900s alone; the museums for all."""
    if source == "wdd":
        return share.kind in ("painting", "poster")
    if source == "wikiart":
        return share.kind == "painting" and (share.year_from or 0) >= 1900
    return True


def period_of(year: int | None) -> int | None:
    """The index in :data:`PERIODS` of ``year``; None without one."""
    if year is None:
        return None
    for n, (low, high, _) in enumerate(PERIODS):
        if (low is None or year >= low) and (high is None or year <= high):
            return n
    return None


def shares(items: Iterable[Item]) -> list[Share]:
    """The shares of a batch, the periods of painting leaning towards those
    the catalogue's ``items`` have too few paintings of."""
    have = Counter(period_of(i.year) for i in items if painted(i))
    dated = sum(n for period, n in have.items() if period is not None)
    weights = []
    for n, (_, _, target) in enumerate(PERIODS):
        now = have[n] / dated if dated else target
        lean = target / now if now else LEANS[1]
        weights.append(target * min(max(lean, LEANS[0]), LEANS[1]))
    total = sum(weights)
    painting = KINDS["painting"]
    found = [
        Share("painting", painting * w / total, low, high)
        for (low, high, _), w in zip(PERIODS, weights, strict=True)
    ]
    return found + [Share(kind, share) for kind, share in KINDS.items() if kind != "painting"]


class Yields:
    """How many new works a museum's draws for a share brought, as a share
    of what they drew, averaged over the batches (library state)."""

    def __init__(self, kept: dict[str, Any] | None) -> None:
        self.known: dict[str, float] = {
            k: float(v) for k, v in (kept or {}).items() if isinstance(v, int | float)
        }

    def weight(self, source: str, share: Share) -> float:
        return max(self.known.get(f"{share.key}@{source}", YIELD_FIRST), YIELD_FLOOR)

    def pick(self, share: Share, offered: Sequence[str], rng: random.Random) -> list[str]:
        """Up to :data:`MUSEUMS_A_SHARE` of ``offered``, drawn by weight."""
        left = list(offered)
        chosen: list[str] = []
        while left and len(chosen) < MUSEUMS_A_SHARE:
            weights = [self.weight(s, share) for s in left]
            pick = rng.choices(range(len(left)), weights=weights)[0]
            chosen.append(left.pop(pick))
        return chosen

    def learn(self, tally: dict[str, tuple[int, int]]) -> None:
        """A batch's (drawn, taken) for each "share@museum"."""
        for key, (drawn, taken) in tally.items():
            if not drawn:
                continue
            now = taken / drawn
            was = self.known.get(key, now)
            self.known[key] = round((1 - YIELD_WEIGHT) * was + YIELD_WEIGHT * now, 4)

    def kept(self) -> dict[str, float]:
        return dict(self.known)


def artist_key(item: Item) -> str:
    """The name a work's artist is counted by; "" for nobody known."""
    return _artist_key(item.artist)


@lru_cache(maxsize=1 << 16)
def _artist_key(name: str) -> str:
    return fold(name).strip() if is_artist(name) else ""


class Limits:
    """What a batch the server draws itself takes in: works by nobody known
    only now and then."""

    def __init__(
        self,
        items: Iterable[Item],
        rng: random.Random,
        also: Callable[[Item], None] | None = None,
    ) -> None:
        self.rng = rng
        self.count: Counter[str] = Counter(artist_key(i) for i in items)
        #: Told of every work taken in, too (``artist_gaps.Have``).
        self.also = also

    def before(self, item: Item) -> bool:
        """On the museum's data, before anything is downloaded."""
        if not artist_key(item):
            return self.rng.random() < NOBODY_TAKEN
        return True

    def taken(self, item: Item) -> None:
        if who := artist_key(item):
            self.count[who] += 1
        if self.also is not None:
            self.also(item)


class Shared:
    """A batch's streams of its shares (:class:`Share`): which share and
    museum each draws for, and how many works each share may take
    (:meth:`Importer._take`). Streams added otherwise (a theme's search,
    highlights) take turns as before."""

    def __init__(self, count: int, rng: random.Random) -> None:
        self.count = count
        self.rng = rng
        self._of: dict[int, tuple[Share, str]] = {}
        self._shares: dict[str, Share] = {}
        #: The share a work :meth:`keeps` counts in, till it is :meth:`took`.
        self._home: dict[str, str] = {}
        #: Works a share's draw brought that counted in another's.
        self.moved = 0
        self._quota: dict[str, int] = {}
        self._got: Counter[str] = Counter()
        self._drawn: Counter[str] = Counter()
        self._taken: Counter[str] = Counter()

    def add(self, stream: Any, share: Share, source: str) -> Any:
        """``stream`` draws for ``share`` from ``source``; returned."""
        self._of[id(stream)] = (share, source)
        self._shares[share.key] = share
        self._quota[share.key] = max(1, round(share.share * self.count))
        return stream

    def _share(self, stream: Any) -> tuple[Share, str] | None:
        return self._of.get(id(stream))

    def open(self, stream: Any) -> bool:
        """``stream`` may be asked: its share still wants works."""
        found = self._share(stream)
        return found is None or self._got[found[0].key] < self._quota[found[0].key]

    def drew(self, stream: Any) -> None:
        if (found := self._share(stream)) is not None:
            self._drawn[f"{found[0].key}@{found[1]}"] += 1

    def keeps(self, stream: Any, item: Item) -> bool:
        """``item`` (analysed) is taken, whatever it is: its picture came
        (Mateusz 2026-12-02: „Jeżeli coś już do nas przyszło, to trzeba to
        brać!”). It counts in the share it is of (:meth:`_home_of`)."""
        found = self._share(stream)
        if found is not None:
            home = self._home_of(found[0], item)
            self._home[item.id] = home.key if home is not None else ""
        return True

    def _home_of(self, share: Share, item: Item) -> Share | None:
        """The share ``item`` counts in: ``share`` when it is of its kind
        (and its years), else the first of its kind that wants works, else
        any of its kind. A work of no kind (Europeana's ceramics drawn as
        paintings, 2026-12-01) counts in none."""
        kind = kind_of(item)
        if kind is None:
            return None
        if kind == share.kind and (kind != "painting" or share.holds(item.year)):
            return share
        own = [
            other
            for other in self._shares.values()
            if other.kind == kind and (kind != "painting" or other.holds(item.year))
        ]
        wanting = [o for o in own if self._got[o.key] < self._quota[o.key]]
        return next(iter(wanting or own), share)

    def behind(self, stream: Any) -> bool:
        """``stream`` draws for a share not ahead of the batch's pace."""
        return self._share(stream) is not None and not self.ahead(stream)

    def ahead(self, stream: Any) -> bool:
        """``stream``'s share has run ahead of the batch's pace by more than
        :data:`PACE_LEAD`: it waits while those behind it are asked."""
        found = self._share(stream)
        if found is None:
            return False
        quota = sum(self._quota.values())
        pace = sum(self._got.values()) / quota if quota else 0.0
        key = found[0].key
        return self._got[key] / self._quota[key] > pace + PACE_LEAD

    def took(self, stream: Any, item: Item) -> None:
        if (found := self._share(stream)) is not None:
            home = self._home.pop(item.id, found[0].key)
            if home != found[0].key:
                self.moved += 1
            if home:
                self._got[home] += 1
            self._taken[f"{found[0].key}@{found[1]}"] += 1

    def got(self) -> dict[str, int]:
        """Works each share took."""
        return dict(self._got)

    def tally(self) -> dict[str, tuple[int, int]]:
        """(drawn, taken) for each "share@museum" asked."""
        return {k: (n, self._taken[k]) for k, n in self._drawn.items()}
