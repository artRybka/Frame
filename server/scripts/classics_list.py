"""Writes the classics' list that comes with the server
(``src/frame_server/data/classics.tsv.gz``) from Wikidata's query service.

    uv run python scripts/classics_list.py

Then set ``classics.SHIPPED_AT`` to now. The service is slow for these
queries: a part answered 504 is asked again (``classics.read``)."""

from __future__ import annotations

import gzip

import httpx

from frame_server.classics import SHIPPED, read
from frame_server.library.museums import USER_AGENT


def main() -> None:
    with httpx.Client(headers={"User-Agent": USER_AGENT}) as http:
        works = read(http)
    rows = sorted(works.items(), key=lambda kv: (-kv[1][0], kv[0]))
    with gzip.open(SHIPPED, "wt", encoding="utf-8") as f:
        f.write("qid\tarticles\tfile\n")
        for qid, (links, name) in rows:
            f.write(f"{qid}\t{links}\t{name}\n")
    print(f"{len(rows)} paintings, {sum(1 for _, (_, n) in rows if n)} with a picture")


if __name__ == "__main__":
    main()
