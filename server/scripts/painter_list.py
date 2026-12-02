"""Writes the list of painters that comes with the server
(``src/frame_server/data/painters.tsv.gz``, ``library/artist_gaps.py``):
the painters Wikidata has at least :data:`LEAST` paintings of with a picture
on Commons, counted twenty years at a time on its query service, with their
English and Polish names and how many Wikipedias write of them.

    uv run python scripts/painter_list.py [counts.json]

``counts.json``: the counts of an earlier run (written beside it), so that
only the names are asked again.
"""

from __future__ import annotations

import gzip
import json
import sys
import time
from collections import Counter
from pathlib import Path

import httpx

from frame_server.library.artist_gaps import SHIPPED
from frame_server.library.museums import USER_AGENT
from frame_server.library.wikidata_draws import SPARQL, TYPES

#: Paintings of a painter for the list, at least.
LEAST = 10
#: Painters on the list, at most (the most paintings first).
MOST = 6000
#: Painters named in one question.
NAMED = 400
#: "Anonymous" and "unknown" are no painters to ask for.
NOBODY = frozenset({"Q4233718", "Q24238356"})


def ask(http: httpx.Client, query: str) -> list[str] | None:
    for attempt in range(1, 5):
        try:
            resp = http.post(
                SPARQL,
                data={"query": query},
                headers={"Accept": "text/tab-separated-values"},
                timeout=120.0,
            )
            if resp.status_code == 200 and resp.text.startswith("?"):
                return resp.text.splitlines()[1:]
            print("status", resp.status_code, flush=True)
        except httpx.HTTPError as err:
            print("error", err, flush=True)
        time.sleep(5 * attempt)
    return None


def counts(http: httpx.Client) -> Counter[str]:
    found: Counter[str] = Counter()
    ranges = [(None, 1400), *((y, y + 20) for y in range(1400, 2000, 20)), (2000, 2100)]
    for low, high in ranges:
        years = f"?y < {high}" if low is None else f"?y >= {low} && ?y < {high}"
        query = (
            "SELECT ?a (COUNT(DISTINCT ?w) AS ?c) WHERE { "
            f"?w wdt:P31 wd:{TYPES['painting']}; wdt:P18 ?i; wdt:P571 ?d; wdt:P170 ?a. "
            f"BIND(YEAR(?d) AS ?y) FILTER({years}) }} GROUP BY ?a"
        )
        rows = ask(http, query)
        print(low, high, None if rows is None else len(rows), flush=True)
        for line in rows or []:
            cells = line.split("\t")
            qid = cells[0].strip("<>").rsplit("/", 1)[-1]
            found[qid] += int(cells[1].split("^^")[0].strip('"'))
        time.sleep(3)
    return found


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
        for line in ask(http, query) or []:
            cells = ([*line.split("\t"), "", "", "", ""])[:4]
            qid = cells[0].strip("<>").rsplit("/", 1)[-1]
            en, pl = (c.rsplit("@", 1)[0].strip('"') for c in cells[1:3])
            links = cells[3].split("^^")[0].strip('"')
            if en or pl:
                out[qid] = (en or pl, pl if pl != en else "", int(links) if links.isdigit() else 0)
        print("named", start, len(out), flush=True)
        time.sleep(2)
    return out


def main() -> None:
    with httpx.Client(headers={"User-Agent": USER_AGENT}) as http:
        if len(sys.argv) > 1 and Path(sys.argv[1]).exists():
            found = Counter(json.loads(Path(sys.argv[1]).read_text()))
        else:
            found = counts(http)
            if len(sys.argv) > 1:
                Path(sys.argv[1]).write_text(json.dumps(found))
        listed = [
            (q, n)
            for q, n in found.most_common(MOST)
            if n >= LEAST and q.startswith("Q") and q not in NOBODY
        ]
        known = names(http, [q for q, _ in listed])
    with gzip.open(SHIPPED, "wt", encoding="utf-8") as f:
        f.write("qid\tname\twikis\tpaintings\tpl\n")
        for qid, n in listed:
            if qid in known:
                en, pl, wikis = known[qid]
                f.write(f"{qid}\t{en}\t{wikis}\t{n}\t{pl}\n")
    print(len(listed), "painters,", len(known), "named")


if __name__ == "__main__":
    main()
