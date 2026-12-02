"""Paintings and posters of every period through Wikidata, for the catalogue's
random draws (Mateusz 2026-12-01: „Czy my pytamy także Commons, Wikiart
bezpośrednio przy takim dopełnianiu katalogu?”; card „Tak, epoki +
plakaty”).

The museums' draws brought the 1800s fast and the 1500s, the 1600s and the
1900s hardly at all (a batch of 2026-12-01: 41 of 61 paintings from the
1800s, one from 1400–1599, one from the 1900s, no poster). Wikidata knows
where a painting was made in time (P571) and its picture on Commons (P18):
some 8 600 paintings of the 1400s, 25 000 of the 1500s and 63 000 of the
1600s have one (2026-12-01). Its query service is asked for them a decade
at a time, :data:`PER_DECADE` of each at most, by ``scripts/period_list.py``
for the release; the list comes with the server (:data:`SHIPPED`).

A draw of a period takes that period's works in random order and brings
them from Commons as any Commons file (``wmc``), typed by their item
(``wikidata_places.kind_of``) and placed in the museum that holds them when
the app knows it. What Commons keeps is free to use; its files whose licence
is not are left out as any Commons file is (``WikimediaCommons._map``).
"""

from __future__ import annotations

import csv
import gzip
import io
import logging
import random
import time
from collections.abc import Callable, Iterator
from functools import lru_cache
from pathlib import Path

import httpx

from .models import Item
from .museums import Discovery, Kind
from .places import known_places
from .wikidata import API
from .wikidata_places import WikidataPlaces, statements

log = logging.getLogger(__name__)

#: The key the draws know this source by (not a museum of ``MUSEUMS``:
#: Szukaj never asks it).
KEY = "wdd"
SPARQL = "https://query.wikidata.org/sparql"
#: What a work is (P31) for each kind drawn.
TYPES: dict[Kind, str] = {"painting": "Q3305213", "poster": "Q429785"}
#: Works of one decade on the list at most.
PER_DECADE = 1500
#: The decades asked one by one; before the first, one query for all.
FIRST_DECADE = 1300
LAST_DECADE = 1990
#: Posters are few: asked in one query.
POSTERS = 6000
SHIPPED = Path(__file__).parent.parent / "data" / "wikidata_draws.tsv.gz"
#: Works brought from Commons at once.
PAGE = 24
#: Works of one artist asked of Wikidata's search, at most (its own end).
ARTIST_MOST = 10_000
#: What a work of each kind may be (P31) when an artist is asked for.
ARTIST_TYPES: dict[str, tuple[str, ...]] = {
    "painting": ("Q3305213",),
    "drawing": ("Q93184", "Q18761202"),
    "print": ("Q11060274",),
    "poster": ("Q429785",),
}
#: Times a query is asked before it is left out, and the wait between.
TRIES = 3
WAIT = 5.0


def queries() -> Iterator[tuple[Kind, str]]:
    """(kind, query) for the whole list: paintings a decade at a time (all
    before :data:`FIRST_DECADE` in one), then posters."""
    painting = TYPES["painting"]
    base = f"?w wdt:P31 wd:{painting}; wdt:P18 ?img; wdt:P571 ?d. BIND(YEAR(?d) AS ?y) "
    yield (
        "painting",
        f"SELECT DISTINCT ?w ?y WHERE {{ {base}FILTER(?y < {FIRST_DECADE}) }} LIMIT {PER_DECADE}",
    )
    for low in range(FIRST_DECADE, LAST_DECADE + 10, 10):
        yield (
            "painting",
            f"SELECT DISTINCT ?w ?y WHERE {{ {base}FILTER(?y >= {low} && ?y < {low + 10}) }} "
            f"LIMIT {PER_DECADE}",
        )
    poster = TYPES["poster"]
    yield (
        "poster",
        f"SELECT DISTINCT ?w ?y WHERE {{ ?w wdt:P31 wd:{poster}; wdt:P18 ?img. "
        f"OPTIONAL {{ ?w wdt:P571 ?d. BIND(YEAR(?d) AS ?y) }} }} LIMIT {POSTERS}",
    )


def read(
    http: httpx.Client, sleep: Callable[[float], None] = time.sleep
) -> list[tuple[Kind, str, int | None]]:
    """Every work of :func:`queries`: (kind, item, year or None)."""
    rows: list[tuple[Kind, str, int | None]] = []
    seen: set[str] = set()
    for kind, query in queries():
        for attempt in range(1, TRIES + 1):
            try:
                resp = http.post(
                    SPARQL,
                    data={"query": query},
                    headers={"Accept": "text/tab-separated-values"},
                    timeout=120.0,
                )
                resp.raise_for_status()
                lines = resp.text.splitlines()
                if not lines or not lines[0].startswith("?w"):
                    raise ValueError("not a table")
                break
            except (httpx.HTTPError, ValueError) as err:
                log.info("wikidata draws: %s (try %d)", err, attempt)
                sleep(WAIT * attempt)
        else:
            continue
        for line in lines[1:]:
            cells = line.split("\t")
            qid = cells[0].strip("<>").rsplit("/", 1)[-1]
            if not qid.startswith("Q") or qid in seen:
                continue
            seen.add(qid)
            year = cells[1].split("^^")[0].strip('"') if len(cells) > 1 else ""
            rows.append((kind, qid, int(year) if year.lstrip("-").isdigit() else None))
        sleep(WAIT)
    return rows


@lru_cache(maxsize=1)
def shipped() -> dict[str, list[tuple[str, int | None]]]:
    """The list that comes with the server: kind → [(item, year)]."""
    works: dict[str, list[tuple[str, int | None]]] = {}
    try:
        with gzip.open(SHIPPED, "rt", encoding="utf-8") as f:
            for row in csv.reader(io.StringIO(f.read()), delimiter="\t"):
                if len(row) != 3 or not row[1].startswith("Q"):
                    continue
                year = int(row[2]) if row[2].lstrip("-").isdigit() else None
                works.setdefault(row[0], []).append((row[1], year))
    except OSError as err:
        log.warning("wikidata draws: the list that comes with the server not read (%s)", err)
    return works


class WikidataDraws(WikidataPlaces):
    """The draws' source of paintings of a period, and posters."""

    key = KEY
    name = "Wikidata"
    draws = True

    def _here(self, collections: list[str]) -> str | None:
        """The museum that holds the work when the app knows it, else none:
        every work is taken, wherever it is."""
        known = known_places()
        return next((p for p in collections if known.name(p)), "")

    def random_draw(self, spec: Discovery, rng: random.Random) -> Iterator[Item]:
        if spec.highlight or spec.kind not in TYPES:
            return
        low, high = spec.year_from, spec.year_to
        works = [
            qid
            for qid, year in shipped().get(spec.kind, [])
            if (low is None or (year is not None and year >= low))
            and (high is None or (year is not None and year <= high))
        ]
        rng.shuffle(works)
        for start in range(0, len(works), PAGE):
            items = self._works(works[start : start + PAGE])
            rng.shuffle(items)
            yield from items

    def by_artist(self, qid: str, rng: random.Random, kind: Kind = "painting") -> Iterator[Item]:
        """The works of ``kind`` of the artist ``qid`` with a picture on
        Commons, a page of the search at a time in random order
        (``artist_gaps``; all of them, Mateusz 2026-12-02)."""
        words = " ".join(
            [
                statements("P170", (qid,)),
                statements("P31", ARTIST_TYPES.get(kind, ARTIST_TYPES["painting"])),
                "haswbstatement:P18",
            ]
        )
        offset: int | None = 0
        while offset is not None and offset < ARTIST_MOST:
            resp = self.http.get(
                API,
                params={
                    "action": "query",
                    "list": "search",
                    "srsearch": words,
                    "srnamespace": 0,
                    "srlimit": 50,
                    "sroffset": offset,
                    "srprop": "",
                    "format": "json",
                },
            )
            resp.raise_for_status()
            body = resp.json()
            qids = [str(h["title"]) for h in body.get("query", {}).get("search") or []]
            more = (body.get("continue") or {}).get("sroffset")
            offset = int(more) if more is not None else None
            rng.shuffle(qids)
            for start in range(0, len(qids), PAGE):
                yield from self._works(qids[start : start + PAGE])
