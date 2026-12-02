"""The painters the catalogue lacks, asked for by name at night
(library/artist_gaps.py, Mateusz 2026-12-02)."""

from __future__ import annotations

import random
from datetime import date
from typing import Any

import httpx

from frame_server.library import Item
from frame_server.library.artist_gaps import ENOUGH, REST, Painter, wanted
from frame_server.library.wikidata_draws import WikidataDraws

TODAY = date(2026, 12, 2)


def _by(artist: str, n: int) -> list[Item]:
    return [
        Item(id=f"t:{artist}{k}", source="t", source_id=f"{artist}{k}", title="W", artist=artist)
        for k in range(n)
    ]


def test_the_widest_gaps_of_the_best_known_come_first() -> None:
    painters = [
        Painter("Q1", "Jan Matejko", 60, 300),
        Painter("Q2", "Vincent van Gogh", 200, 900),
        Painter("Q3", "Olga Boznańska", 30, 50, other="Olga Boznańska"),
        Painter("Q4", "Little Known", 2, 12),
    ]
    items = [*_by("Vincent van Gogh", ENOUGH), *_by("Jan Matejko", 5)]
    found = wanted(items, {}, TODAY, most=3, painters=painters)
    assert [p.qid for p in found] == ["Q1", "Q3", "Q4"]  # van Gogh has enough
    # Asked lately: left for :data:`REST` days.
    asked = {"Q1": "2026-11-30", "Q3": "2026-10-01"}
    assert [p.qid for p in wanted(items, asked, TODAY, painters=painters)] == ["Q3", "Q4"]
    assert REST < 60


def test_a_painters_works_come_through_wikidata(monkeypatch) -> None:
    asked: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(request.url.params.get("srsearch", ""))
        return httpx.Response(200, json={"query": {"search": [{"title": "Q11"}, {"title": "Q12"}]}})

    got: list[list[str]] = []

    def works(self: Any, qids: list[str]) -> list[Item]:
        got.append(qids)
        return [Item(id=f"wmc:{q}", source="wmc", source_id=q, title=q) for q in qids]

    monkeypatch.setattr(WikidataDraws, "_works", works)
    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        found = list(WikidataDraws(http).by_artist("Q5598", random.Random(0)))
    assert sorted(i.id for i in found) == ["wmc:Q11", "wmc:Q12"]
    assert "P170=Q5598" in asked[0] and "P31=Q3305213" in asked[0]
