"""The artists the catalogue lacks, asked for by name in every share of the
draws (library/artist_gaps.py, Mateusz 2026-12-02)."""

from __future__ import annotations

import random
from datetime import date
from typing import Any

import httpx

from frame_server.library import Item
from frame_server.library.artist_gaps import (
    A_SHARE,
    COLOUR,
    LIST,
    REST,
    Creator,
    Have,
    mark,
    wanted,
)
from frame_server.library.draw_plan import Share
from frame_server.library.wikidata_draws import WikidataDraws

TODAY = date(2026, 12, 2)
BAROQUE = Share("painting", 0.2, 1600, 1699)
DRAWINGS = Share("drawing", 0.25)


def _by(artist: str, n: int, year: int = 1650, kind: str = "Painting") -> list[Item]:
    return [
        Item(
            id=f"t:{artist}{kind}{k}",
            source="t",
            source_id=f"{artist}{k}",
            title="W",
            artist=artist,
            year=year,
            classification=kind,
        )
        for k in range(n)
    ]


def _have(items: list[Item]) -> Have:
    return Have(None, lambda: items, TODAY)


def test_the_smallest_part_of_the_best_known_comes_first() -> None:
    creators = [
        Creator("painting:2", "Q1", "Rembrandt", 200, 400),
        Creator("painting:2", "Q2", "Judith Leyster", 60, 30),
        Creator("painting:2", "Q3", "Jan Steen", 80, 100),
        Creator("painting:1", "Q4", "Albrecht Dürer", 200, 100),  # another period
        Creator("painting:2", "Q5", "Little Known", 2, 12),
    ]
    items = [*_by("Rembrandt", 380), *_by("Jan Steen", 10), *_by("Judith Leyster", 30)]
    found = wanted(_have(items), {}, TODAY, [BAROQUE], 1000, creators)
    # Leyster: all of hers are in; Rembrandt has 5 % to come, Steen 90 %.
    assert [c.qid for _, c in found] == ["Q3", "Q5", "Q1"]
    assert all(s == BAROQUE for s, _ in found)
    # Asked lately: left for REST days; a share wanting few asks few.
    asked = {"painting:2|Q3": "2026-11-30"}
    assert [c.qid for _, c in wanted(_have(items), asked, TODAY, [BAROQUE], 10, creators)] == ["Q5"]
    assert REST < 60


def test_watercolours_come_before_drawings_in_drawings_share() -> None:
    creators = [
        Creator("drawing", "Q1", "Draughtsman", 40, 100),
        Creator("watercolour", "Q2", "Watercolourist", 40, 100),
    ]
    found = wanted(_have([]), {}, TODAY, [DRAWINGS], 10_000, creators)
    assert [c.qid for _, c in found] == ["Q2", "Q1"]
    assert COLOUR > 1


def test_a_share_asks_at_most_its_number_of_artists() -> None:
    creators = [Creator("drawing", f"Q{n}", f"Name {n}", 10, 10) for n in range(100)]
    found = wanted(_have([]), {}, TODAY, [DRAWINGS], 100_000, creators)
    assert len(found) == A_SHARE


def test_the_polish_name_counts_too() -> None:
    serov = Creator("painting:4", "Q1", "Valentin Serov", 50, 10, other="Walentin Sierow")
    items = _by("Walentin Sierow", 10, year=1890)
    assert _have(items).of(serov) == 10
    assert wanted(_have(items), {}, TODAY, [Share("painting", 0.3, 1800, 1899)], 100, [serov]) == []


def test_what_the_catalogue_has_is_kept_and_added_to() -> None:
    counted: list[int] = []

    def items() -> list[Item]:
        counted.append(1)
        return _by("Jan Steen", 3)

    have = Have(None, items, TODAY)
    steen = Creator("painting:2", "Q3", "Jan Steen", 80, 100)
    have.took(_by("Jan Steen", 1, year=1660)[0].model_copy(update={"id": "t:new"}))
    assert have.of(steen) == 4
    kept = have.kept()
    again = Have(kept, items, date(2026, 12, 5))
    assert again.of(steen) == 4 and len(counted) == 1
    # Counted anew a week on, and with a new list.
    assert Have(kept, items, date(2026, 12, 10)).of(steen) == 3 and len(counted) == 2
    Have({**kept, "list": LIST + 1}, items, TODAY)
    assert len(counted) == 3


def test_asked_artists_are_noted_and_forgotten_after_their_rest() -> None:
    asked = {"painting:2|Q9": "2026-10-01"}
    mark(asked, [(BAROQUE, Creator("painting:2", "Q1", "A", 1, 1))], TODAY)
    assert asked == {"painting:2|Q1": "2026-12-02"}


def test_an_artists_works_come_through_wikidata_page_after_page(monkeypatch) -> None:
    asked: list[httpx.QueryParams] = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(request.url.params)
        if request.url.params.get("sroffset") == "0":
            hits = [{"title": f"Q{n}"} for n in range(50)]
            return httpx.Response(
                200, json={"query": {"search": hits}, "continue": {"sroffset": 50}}
            )
        return httpx.Response(200, json={"query": {"search": [{"title": "Q99"}]}})

    def works(self: Any, qids: list[str]) -> list[Item]:
        return [Item(id=f"wmc:{q}", source="wmc", source_id=q, title=q) for q in qids]

    monkeypatch.setattr(WikidataDraws, "_works", works)
    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        found = list(WikidataDraws(http).by_artist("Q5598", random.Random(0), "drawing"))
    assert len(found) == 51 and len(asked) == 2
    words = asked[0]["srsearch"]
    assert "P170=Q5598" in words and "P31=Q93184|P31=Q18761202" in words


def test_a_country_the_catalogue_lacks_comes_first_and_the_askings_go_round() -> None:
    """Stage 2 (Mateusz 2026-12-04): countries the catalogue has a smaller
    part of than the sources come first; a share's artists go round them."""
    french = [
        Creator("painting:4", f"QF{n}", f"Peintre {n}", 50, 100, country="Q142") for n in range(5)
    ]
    finnish = Creator("painting:4", "QS1", "Maalari", 50, 100, country="Q33")
    items = [w for n in range(5) for w in _by(f"Peintre {n}", 50, year=1880)]
    found = wanted(
        _have(items), {}, TODAY, [Share("painting", 0.3, 1800, 1899)], 100, [*french, finnish]
    )
    names = [c.qid for _, c in found]
    # The Finn, whose country the catalogue has nothing of, before the French
    # it has half of; and the French not all first even with equal gaps.
    assert names[0] == "QS1"


def test_the_countries_of_a_share_take_turns() -> None:
    dutch = [Creator("drawing", f"QD{n}", f"D {n}", 50, 100, country="Q55") for n in range(4)]
    czech = [Creator("drawing", f"QC{n}", f"C {n}", 40, 100, country="Q213") for n in range(2)]
    found = wanted(_have([]), {}, TODAY, [DRAWINGS], 100_000, [*dutch, *czech])
    countries = [c.country for _, c in found][:3]
    assert "Q213" in countries
