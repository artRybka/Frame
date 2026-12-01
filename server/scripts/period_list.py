"""Writes the list of paintings by period and of posters that comes with
the server (``src/frame_server/data/wikidata_draws.tsv.gz``) from
Wikidata's query service, a decade at a time.

    uv run python scripts/period_list.py
"""

from __future__ import annotations

import gzip
from collections import Counter

import httpx

from frame_server.library.museums import USER_AGENT
from frame_server.library.wikidata_draws import SHIPPED, read


def main() -> None:
    with httpx.Client(headers={"User-Agent": USER_AGENT}) as http:
        rows = read(http)
    with gzip.open(SHIPPED, "wt", encoding="utf-8") as f:
        f.write("kind\tqid\tyear\n")
        for kind, qid, year in rows:
            f.write(f"{kind}\t{qid}\t{'' if year is None else year}\n")
    print(Counter(kind for kind, _, _ in rows))


if __name__ == "__main__":
    main()
