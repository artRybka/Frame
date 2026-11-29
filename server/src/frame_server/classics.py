"""The classics: the paintings every collection of art should have (Mateusz
2026-11-29: „dobierzmy jeszcze w jakiś sposób »klasykę«, najważniejsze
dzieła. Taki must-have”).

What a work is known by is told by Wikipedia: a painting with an article in
many of its languages is one the world knows (the Mona Lisa in over a
hundred, Chełmoński's "Bociany" in a few). The list is every painting on
Wikidata with articles in at least :data:`WIDE` languages, and every one
with an article in Polish: some 4 400 works (2026-11-29), read again every
:data:`READ_EVERY`.

Each is brought in at night, :data:`A_NIGHT` at a time, the most known
first, from its picture on Commons (Wikidata's P18), wherever the work
hangs: a museum of ours or none. A work the catalogue has already, in any
copy (by its Wikidata item, ``Item.work_qid``, or as the same work), is
marked; the better copy of the two stays, as always (``duplicates``). The
classics count among the museums' most important works (``Item.highlight``:
"Arcydzieła muzeów"). A work with no picture on Commons (most paintings of
the 20th century still in copyright) is left out.

Nothing is taken in while the catalogue is full (Mateusz 2026-11-07); the
artist's bounds of the random draws (``draw_plan.ARTIST_MOST``) do not
apply.
"""

from __future__ import annotations

import gzip
import logging
import time
from collections.abc import Callable
from pathlib import Path
from typing import TYPE_CHECKING, Any
from urllib.parse import unquote

import httpx

from .library.importer import Job
from .library.models import Item
from .library.museums import WikimediaCommons

if TYPE_CHECKING:
    from .library import Library
    from .library.importer import Importer

log = logging.getLogger(__name__)

SPARQL = "https://query.wikidata.org/sparql"
#: Articles in this many Wikipedias make a painting a classic.
WIDE = 8
#: Wikidata's item of a painting.
PAINTING = "Q3305213"
#: The list in parts, each small enough to come whole: a whole list in
#: one answer (1.2 MB of JSON) came cut off at the NAS on 2026-11-29.
BANDS = ((30, None), (14, 29), (WIDE, 13))
QUERIES = (
    *(
        f"SELECT ?w ?n ?img WHERE {{ ?w wdt:P31 wd:{PAINTING}; wikibase:sitelinks ?n. "
        f"FILTER(?n >= {low}{f' && ?n <= {high}' if high else ''}) "
        "OPTIONAL { ?w wdt:P18 ?img } }"
        for low, high in BANDS
    ),
    *(
        "SELECT ?w ?n ?img WHERE { ?a schema:about ?w; "
        "schema:isPartOf <https://pl.wikipedia.org/>. "
        f"?w wdt:P31 wd:{PAINTING}; wikibase:sitelinks ?n. FILTER(?n {test}) "
        "OPTIONAL { ?w wdt:P18 ?img } }"
        for test in (f">= {WIDE}", f"< {WIDE}")
    ),
)
#: Times a part is asked before the reading gives up (an answer cut off).
TRIES = 3
#: The list and how far the nights came: {"at", "works": {qid: [n, file]}, "done": [qid]}.
KEY = "classics"
READ_EVERY = 30 * 24 * 3600.0
#: Works brought in a night at most.
A_NIGHT = 400
#: Commons files asked in one request.
FILES_A_REQUEST = 25
#: Raised when what keeps a classic out changes: the classics not in the
#: catalogue are asked once more. 2: their reproductions on Commons are no
#: one's photographs (``WikimediaCommons.files(known=True)``), and a copy
#: deleted for a museum's keeps its marks (``Player.drop_spare_copies``),
#: 2026-11-29.
ROUND = 2
#: Seconds the query service may take for a query.
QUERY_FOR = 180.0
#: The list as read for the release (``scripts/classics_list.py``): the
#: query service is too slow for these queries now and then (504 at the
#: NAS on 2026-11-29), so a server never waits on it for its first list.
SHIPPED = Path(__file__).parent / "data" / "classics.tsv.gz"
#: When it was read (2026-11-29 12:41 UTC): read again a month on.
SHIPPED_AT = 1795956060.0
#: A reading that failed is tried again after this.
READ_AGAIN_AFTER = 7 * 24 * 3600.0


def shipped() -> dict[str, tuple[int, str]]:
    """The list that comes with the server: item → (articles, file)."""
    works: dict[str, tuple[int, str]] = {}
    try:
        with gzip.open(SHIPPED, "rt", encoding="utf-8") as f:
            for line in f:
                cells = line.rstrip("\n").split("\t")
                if len(cells) == 3 and cells[0].startswith("Q") and cells[1].isdigit():
                    works[cells[0]] = (int(cells[1]), cells[2])
    except OSError as err:
        log.warning("classics: the list that comes with the server not read (%s)", err)
    return works


def read(
    http: httpx.Client, sleep: Callable[[float], None] = time.sleep
) -> dict[str, tuple[int, str]]:
    """Every classic: its Wikidata item → (articles, Commons file or ""),
    asked in parts (:data:`QUERIES`) as tab-separated values, each part
    again when its answer came cut off."""
    works: dict[str, tuple[int, str]] = {}
    for query in QUERIES:
        for attempt in range(1, TRIES + 1):
            try:
                rows = _ask(http, query)
                break
            except (httpx.HTTPError, ValueError) as err:
                if attempt == TRIES:
                    raise
                log.info("classics: a part of the list again (%s)", err)
                sleep(10.0 * attempt)
        for qid, links, name in rows:
            had = works.get(qid)
            works[qid] = (links, name or (had[1] if had else ""))
    return works


def _ask(http: httpx.Client, query: str) -> list[tuple[str, int, str]]:
    """One part's rows; ValueError when the answer is not whole."""
    resp = http.get(
        SPARQL,
        params={"query": query},
        headers={"Accept": "text/tab-separated-values"},
        timeout=QUERY_FOR,
    )
    resp.raise_for_status()
    text = resp.text
    lines = text.split("\n")
    if not lines or not lines[0].startswith("?w") or not text.endswith("\n"):
        raise ValueError(f"the list came cut off after {len(text)} characters")
    rows: list[tuple[str, int, str]] = []
    for line in lines[1:]:
        if not line:
            continue
        cells = line.split("\t")
        if len(cells) != 3:
            raise ValueError(f"a row of the list is not whole: {line[:80]!r}")
        work, links, image = (c.strip().strip("<>") for c in cells)
        qid = work.rsplit("/", 1)[-1]
        if not qid.startswith("Q"):
            continue
        count = links.split("^^", 1)[0].strip('"')
        name = unquote(image.rsplit("/", 1)[-1]) if image else ""
        rows.append((qid, int(count) if count.isdigit() else 0, name))
    return rows


class Classics:
    def __init__(
        self,
        library: Library,
        importer: Importer,
        full: Callable[[], bool] = lambda: False,
        clock: Callable[[], float] = time.time,
    ) -> None:
        self.library = library
        self.importer = importer
        self.full = full
        self.clock = clock

    def _state(self) -> dict[str, Any]:
        kept = self.library.get_state(KEY) or {}
        return kept if isinstance(kept, dict) else {}

    def listed(self) -> dict[str, tuple[int, str]]:
        works = self._state().get("works") or {}
        return {q: (int(v[0]), str(v[1])) for q, v in works.items()}

    def _read_again(self) -> dict[str, Any]:
        """The list as kept; at first the one that comes with the server
        (:data:`SHIPPED`), then read again from Wikidata every
        :data:`READ_EVERY`. The query service is often too slow for these
        queries (504 at the NAS, 2026-11-29): a reading that fails keeps
        the list there is and is tried again after :data:`READ_AGAIN_AFTER`."""
        state = self._state()
        works = {q: (int(v[0]), str(v[1])) for q, v in (state.get("works") or {}).items()}
        if not works:
            works = shipped()
            state = {"at": SHIPPED_AT, "works": {q: [n, f] for q, (n, f) in works.items()}}
            state["done"] = []
        if self.clock() - float(state.get("at") or 0) >= READ_EVERY:
            try:
                with self.importer.http() as http:
                    works = read(http)
            except (httpx.HTTPError, ValueError) as err:
                log.info("classics: the list not read again (%s), kept as it is", err)
                state["at"] = self.clock() - READ_EVERY + READ_AGAIN_AFTER
            else:
                state["works"] = {q: [n, f] for q, (n, f) in works.items()}
                state["at"] = self.clock()
                log.info(
                    "classics: %d paintings listed, %d with a picture",
                    len(works),
                    self._pictured(works),
                )
        state.setdefault("done", [])
        self.library.set_state(KEY, state)
        return state

    @staticmethod
    def _pictured(works: dict[str, tuple[int, str]]) -> int:
        return sum(1 for _, name in works.values() if name)

    def _mark(self, item: Item, qid: str) -> None:
        changes: dict[str, Any] = {}
        if not item.highlight:
            changes["highlight"] = True
        if not item.work_qid or item.work_qid == "-":
            changes["work_qid"] = qid
        if changes:
            self.library.update(item.id, **changes)

    def at_night(self, quiet: Callable[[], bool] = lambda: True) -> tuple[int, int]:
        """The night's classics: (marked in the catalogue, brought in)."""
        if self.full():
            return 0, 0
        state = self._read_again()
        works = {q: (int(v[0]), str(v[1])) for q, v in (state.get("works") or {}).items()}
        done = set(state.get("done") or [])
        by_qid: dict[str, Item] = {}
        for item in self.library.all_items():
            if item.work_qid and item.work_qid != "-":
                by_qid.setdefault(item.work_qid, item)
        if int(state.get("round") or 1) < ROUND:
            # Once more for those not in the catalogue (see ROUND).
            done = {q for q in done if q in by_qid}
            state["round"] = ROUND
        marked = brought = 0
        for qid in works:
            if qid in by_qid and qid not in done:
                self._mark(by_qid[qid], qid)
                done.add(qid)
                marked += 1
        left = sorted(
            (q for q, (_, name) in works.items() if name and q not in done),
            key=lambda q: -works[q][0],
        )[:A_NIGHT]
        try:
            for start in range(0, len(left), FILES_A_REQUEST):
                if not quiet():
                    break
                part = left[start : start + FILES_A_REQUEST]
                found = self._files({q: works[q][1] for q in part})
                fresh: list[Item] = []
                for qid, item in found.items():
                    item = item.model_copy(update={"work_qid": qid, "highlight": True})
                    known = self.library.get(item.id) or self.importer.copy_of(item)
                    if known is not None:
                        self._mark(known, qid)
                        marked += 1
                    else:
                        fresh.append(item)
                if fresh:
                    job = Job(id="classics", description="classics")
                    self.importer._take(
                        [iter(fresh)],
                        len(fresh),
                        job,
                        before=lambda item: True,
                        after=lambda item: True,
                        pooled=True,
                    )
                    brought += job.done
                done.update(part)
        finally:
            state["done"] = sorted(done)
            self.library.set_state(KEY, state)
        if marked or brought:
            log.info("classics: %d marked in the catalogue, %d brought in", marked, brought)
        return marked, brought

    def _files(self, names: dict[str, str]) -> dict[str, Item]:
        """The works in the Commons files ``names`` (item → file), twenty-five
        a request; a file Commons has not, or no work of art, left out."""
        with self.importer.http() as http:
            commons = WikimediaCommons(http, access=self.importer.access())
            return commons.files(names, known=True)
