"""Writes the list of artists that comes with the server
(``src/frame_server/data/creators.tsv.gz``, ``library/artist_gaps.py``):
for every share of the catalogue's draws (the paintings of each period,
drawings, prints, posters) the artists Wikidata has works of that kind of
with a picture on Commons, counted on its query service, and those its
occupations name (printmakers, draughtsmen, poster artists) when many
Wikipedias write of them; with their English and Polish names and how many
Wikipedias write of them.

    uv run python scripts/creator_list.py [counts.json]
    uv run python scripts/creator_list.py --traits   # countries, movements only

``counts.json``: the counts of an earlier run (written beside it), so that
only the names are asked again.
"""

from __future__ import annotations

import gzip
import json
import sys
import time
from collections import Counter, defaultdict
from pathlib import Path

import httpx

from frame_server.library.artist_gaps import SHIPPED
from frame_server.library.draw_plan import period_of
from frame_server.library.museums import USER_AGENT
from frame_server.library.wikidata_draws import SPARQL

#: Works of one kind (and period) an artist needs for the list, at least.
LEAST = 5
#: What a work is (P31) for each kind other than painting.
TYPES = {
    "drawing": ("Q93184",),
    #: Kept apart: coloured, preferred to drawings (Mateusz 2026-12-02).
    "watercolour": ("Q18761202",),
    "print": ("Q11060274",),
    "poster": ("Q429785",),
}
#: Occupations (P106) that put an artist on a kind's list, and the
#: Wikipedias that must write of them: poster artists alone (Wikidata has
#: few posters). Draughtsmen and printmakers by occupation brought Goethe,
#: Sylvia Plath and Frank Gehry to the drawings (night of 2026-12-03).
OCCUPATIONS = {
    "poster": (("Q739437",), 5),
}
#: "Anonymous" and "unknown" are no artists to ask for.
NOBODY = frozenset({"Q4233718", "Q24238356"})
#: Artists named in one question.
NAMED = 400


def _ask(http: httpx.Client, query: str) -> list[list[str]] | None:
    for attempt in range(1, 5):
        try:
            resp = http.post(
                SPARQL,
                data={"query": query},
                headers={"Accept": "text/tab-separated-values"},
                timeout=120.0,
            )
            if resp.status_code == 200 and resp.text.startswith("?"):
                return [line.split("\t") for line in resp.text.splitlines()[1:]]
            print("status", resp.status_code, flush=True)
        except httpx.HTTPError as err:
            print("error", err, flush=True)
        time.sleep(5 * attempt)
    return None


def _qid(cell: str) -> str:
    return cell.strip("<>").rsplit("/", 1)[-1]


def _number(cell: str) -> int:
    value = cell.split("^^")[0].strip('"')
    return int(value) if value.isdigit() else 0


def counts(http: httpx.Client, part: Path | None = None) -> dict[str, dict[str, int]]:
    """``"kind"`` or ``"painting:<period>"`` → artist → works; each answer
    kept in ``part`` as it comes, so that a run cut off goes on from there."""
    found: dict[str, Counter[str]] = defaultdict(Counter)
    kept: dict[str, list[list[str]]] = (
        json.loads(part.read_text()) if part is not None and part.exists() else {}
    )

    def ask(http: httpx.Client, query: str) -> list[list[str]] | None:
        if query in kept:
            return kept[query]
        rows = _ask(http, query)
        if rows is not None and part is not None:
            kept[query] = rows
            part.write_text(json.dumps(kept))
        return rows

    ranges = [(None, 1400), *((y, y + 20) for y in range(1400, 2000, 20)), (2000, 2100)]
    for low, high in ranges:
        years = f"?y < {high}" if low is None else f"?y >= {low} && ?y < {high}"
        query = (
            "SELECT ?a (COUNT(DISTINCT ?w) AS ?c) WHERE { "
            "?w wdt:P31 wd:Q3305213; wdt:P18 ?i; wdt:P571 ?d; wdt:P170 ?a. "
            f"BIND(YEAR(?d) AS ?y) FILTER({years}) }} GROUP BY ?a"
        )
        rows = ask(http, query)
        print("painting", low, high, None if rows is None else len(rows), flush=True)
        period = period_of(low if low is not None else high - 1)
        for cells in rows or []:
            found[f"painting:{period}"][_qid(cells[0])] += _number(cells[1])
        time.sleep(3)
    for kind, types in TYPES.items():
        for qid in types:
            query = (
                "SELECT ?a (COUNT(DISTINCT ?w) AS ?c) WHERE { "
                f"?w wdt:P31 wd:{qid}; wdt:P18 ?i; wdt:P170 ?a. }} GROUP BY ?a"
            )
            rows = ask(http, query)
            print(kind, qid, None if rows is None else len(rows), flush=True)
            for cells in rows or []:
                found[kind][_qid(cells[0])] += _number(cells[1])
            time.sleep(3)
    for kind, (jobs, wikis) in OCCUPATIONS.items():
        values = " ".join(f"wd:{j}" for j in jobs)
        query = (
            f"SELECT DISTINCT ?a WHERE {{ VALUES ?j {{ {values} }} ?a wdt:P106 ?j; "
            f"wikibase:sitelinks ?s. FILTER(?s >= {wikis}) }}"
        )
        rows = ask(http, query)
        print(kind, "occupation", None if rows is None else len(rows), flush=True)
        for cells in rows or []:
            # Known by their occupation alone: as many works as are enough.
            found[kind][_qid(cells[0])] = max(found[kind][_qid(cells[0])], LEAST)
        time.sleep(3)
    return {key: dict(c) for key, c in found.items()}


def names(http: httpx.Client, qids: list[str]) -> dict[str, tuple[str, str, int]]:
    """qid → (English name, Polish name, Wikipedias), :data:`NAMED` at a
    time from the query service (the wikis' API turned the many questions
    away, 2026-12-02)."""
    out: dict[str, tuple[str, str, int]] = {}
    for start in range(0, len(qids), NAMED):
        values = " ".join(f"wd:{q}" for q in qids[start : start + NAMED])
        query = (
            "SELECT ?a ?en ?pl ?s WHERE { VALUES ?a { " + values + " } "
            "?a wikibase:sitelinks ?s. "
            'OPTIONAL { ?a rdfs:label ?en. FILTER(LANG(?en) = "en") } '
            'OPTIONAL { ?a rdfs:label ?pl. FILTER(LANG(?pl) = "pl") } }'
        )
        for cells in _ask(http, query) or []:
            cells = [*cells, "", "", "", ""][:4]
            en, pl = (c.rsplit("@", 1)[0].strip('"') for c in cells[1:3])
            if en or pl:
                out[_qid(cells[0])] = (en or pl, pl if pl != en else "", _number(cells[3]))
        print("named", start, len(out), flush=True)
        time.sleep(2)
    return out


def traits(http: httpx.Client, qids: list[str]) -> dict[str, tuple[str, str]]:
    """qid → (the country the artist was born in, as it is now (P19, P17);
    the movements he belongs to (P135), "|"-joined), :data:`NAMED` at a
    time (stage 2 of the plan, 2026-12-04)."""
    out: dict[str, tuple[str, str]] = {}
    for start in range(0, len(qids), NAMED):
        values = " ".join(f"wd:{q}" for q in qids[start : start + NAMED])
        query = (
            "SELECT ?a (SAMPLE(?c) AS ?country) "
            '(GROUP_CONCAT(DISTINCT ?m; separator="|") AS ?moves) '
            "WHERE { VALUES ?a { " + values + " } "
            "OPTIONAL { ?a wdt:P19/wdt:P17 ?c. } OPTIONAL { ?a wdt:P135 ?m. } } GROUP BY ?a"
        )
        for cells in _ask(http, query) or []:
            cells = [*cells, "", ""][:3]
            country = _qid(cells[1]) if cells[1] else ""
            moves = "|".join(_qid(m) for m in cells[2].strip('"').split("|") if m)
            out[_qid(cells[0])] = (country, moves)
        print("traits", start, len(out), flush=True)
        time.sleep(2)
    return out


def add_traits(http: httpx.Client) -> None:
    """The shipped list with :func:`traits` added (or asked again)."""
    with gzip.open(SHIPPED, "rt", encoding="utf-8") as f:
        rows = [line.rstrip("\n").split("\t") for line in f]
    body = [r[:6] + [""] * (6 - len(r[:6])) for r in rows[1:] if len(r) > 1]
    found = traits(http, sorted({r[1] for r in body}))
    with gzip.open(SHIPPED, "wt", encoding="utf-8") as f:
        f.write("share\tqid\tname\twikis\tworks\tpl\tcountry\tmovements\n")
        for r in body:
            country, moves = found.get(r[1], ("", ""))
            f.write("\t".join([*r, country, moves]) + "\n")


def main() -> None:
    if sys.argv[1:] == ["--traits"]:
        with httpx.Client(headers={"User-Agent": USER_AGENT}) as http:
            add_traits(http)
        return
    with httpx.Client(headers={"User-Agent": USER_AGENT}) as http:
        if len(sys.argv) > 1 and Path(sys.argv[1]).exists():
            found = json.loads(Path(sys.argv[1]).read_text())
        else:
            part = Path(sys.argv[1] + ".part") if len(sys.argv) > 1 else None
            found = counts(http, part)
            if len(sys.argv) > 1:
                Path(sys.argv[1]).write_text(json.dumps(found))
        listed = {
            key: {q: n for q, n in works.items() if n >= LEAST and q.startswith("Q")}
            for key, works in found.items()
        }
        everyone = sorted({q for works in listed.values() for q in works} - NOBODY)
        known = names(http, everyone)
        traited = traits(http, everyone)
    rows = 0
    with gzip.open(SHIPPED, "wt", encoding="utf-8") as f:
        f.write("share\tqid\tname\twikis\tworks\tpl\tcountry\tmovements\n")
        for key in sorted(listed):
            for qid, n in sorted(listed[key].items(), key=lambda kv: -kv[1]):
                if qid in known:
                    en, pl, wikis = known[qid]
                    country, moves = traited.get(qid, ("", ""))
                    f.write(f"{key}\t{qid}\t{en}\t{wikis}\t{n}\t{pl}\t{country}\t{moves}\n")
                    rows += 1
    print(rows, "rows,", len(known), "artists named")


if __name__ == "__main__":
    main()
