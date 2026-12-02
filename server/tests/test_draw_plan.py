"""The catalogue's random draws by shares (draw_plan.py, Mateusz 2026-11-29)."""

from __future__ import annotations

import random
from collections import Counter
from collections.abc import Iterator

import pytest
from test_pools import _wait
from test_pools import museums as museums

from frame_server.library import Item
from frame_server.library.draw_plan import (
    KINDS,
    PERIODS,
    YIELD_FIRST,
    YIELDS_KEY,
    Limits,
    Share,
    Shared,
    Yields,
    fits,
    painted,
    period_of,
    shares,
)
from frame_server.library.museums import MUSEUMS, Discovery, Museum


def _painting(n: int, year: int | None, artist: str = "Jan Matejko") -> Item:
    return Item(
        id=f"t:{n}",
        source="t",
        source_id=str(n),
        title=f"Work {n}",
        artist=artist,
        classification="Painting",
        year=year,
    )


def test_periods_cover_every_year_once() -> None:
    assert period_of(None) is None
    assert period_of(1399) == 0 and period_of(1400) == 1 and period_of(1599) == 1
    assert period_of(1899) == 4 and period_of(1900) == 5 and period_of(2020) == 5
    assert sum(t for _, _, t in PERIODS) == pytest.approx(1.0)
    assert sum(KINDS.values()) == pytest.approx(1.0)


def test_shares_lean_towards_the_periods_the_catalogue_lacks() -> None:
    # Only 19th-century paintings: every other period gets more than its target.
    items = [_painting(n, 1850) for n in range(100)]
    found = {s.key: s.share for s in shares(items)}
    assert sum(found.values()) == pytest.approx(1.0)
    painting = [s for s in shares(items) if s.kind == "painting"]
    assert sum(s.share for s in painting) == pytest.approx(KINDS["painting"])
    by_period = {s.year_from: s.share / KINDS["painting"] for s in painting}
    assert by_period[1800] < PERIODS[4][2]  # has too many
    assert by_period[1400] > PERIODS[1][2]  # has none
    # An empty catalogue draws by the targets themselves.
    plain = {s.year_from: s.share / KINDS["painting"] for s in shares([]) if s.kind == "painting"}
    assert plain == pytest.approx({low: t for low, _, t in PERIODS})


def test_yields_ask_the_museums_that_bring_new_works() -> None:
    share = Share("painting", 0.5)
    yields = Yields(None)
    assert yields.weight("met", share) == YIELD_FIRST
    yields.learn({"painting@met": (100, 0), "painting@louvre": (100, 90)})
    yields = Yields(yields.kept())
    assert yields.weight("louvre", share) > yields.weight("met", share) > 0
    rng = random.Random(1)
    firsts = Counter(yields.pick(share, ["met", "louvre"], rng)[0] for _ in range(400))
    assert firsts["louvre"] > 3 * firsts["met"] > 0  # less, never not at all


def test_limits_take_any_artist_and_nobody_rarely() -> None:
    """No bound for an artist (Mateusz 2026-12-02: „limit 150 dla autora
    jest bez sensu”); works by nobody known now and then."""
    rng = random.Random(3)
    limits = Limits([_painting(n, 1900, "Honoré Daumier") for n in range(400)], rng)
    assert limits.before(_painting(9999, 1900, "Honoré Daumier"))
    nobody = sum(limits.before(_painting(n, 1900, "Unknown")) for n in range(1000))
    assert 200 < nobody < 500


def test_shared_streams_stop_when_their_share_is_full() -> None:
    shared = Shared(10, random.Random(0))
    a, b = iter([]), iter([])
    shared.add(a, Share("painting", 0.3), "met")
    shared.add(b, Share("print", 0.7), "aic")
    other = iter([])
    assert shared.open(a) and shared.open(other)
    for _ in range(3):
        shared.drew(a)
        shared.took(a, _painting(1, 1800))
    assert not shared.open(a) and shared.open(b) and shared.open(other)
    assert shared.tally() == {"painting@met": (3, 3)}


def test_a_share_ahead_of_the_batch_waits_for_those_behind() -> None:
    """The 1800s filled a batch before the 1500s brought a work (2026-12-01)."""
    shared = Shared(20, random.Random(0))
    fast, slow, theme = iter([]), iter([]), iter([])
    shared.add(fast, Share("painting", 0.5, 1800, 1899), "met")
    shared.add(slow, Share("painting", 0.5, 1400, 1599), "aic")
    assert not shared.ahead(fast) and shared.behind(slow) and not shared.behind(theme)
    for n in range(4):
        shared.took(fast, _painting(n, 1850))
    assert shared.ahead(fast) and not shared.ahead(slow) and not shared.ahead(theme)
    shared.took(slow, _painting(9, 1500))
    shared.took(slow, _painting(10, 1510))
    assert not shared.ahead(fast)


def test_a_share_of_paintings_takes_what_malarstwo_calls_one() -> None:
    oil = _painting(1, 1880).model_copy(
        update={"source": "paris", "classification": "Peinture", "medium": "Huile sur toile"}
    )
    washed = _painting(2, 1880).model_copy(
        update={"classification": "Drawings", "medium": "Pen and ink, wash, white gouache"}
    )
    jug = _painting(3, 1880).model_copy(update={"classification": "Ceramics", "medium": ""})
    assert painted(oil) and not painted(washed) and not painted(jug)
    shared = Shared(10, random.Random(0))
    stream = iter([])
    shared.add(stream, Share("painting", 1.0), "europeana")
    assert shared.keeps(stream, oil) and shared.keeps(stream, jug)
    shared.took(stream, oil)
    shared.took(stream, jug)  # taken, counted in no share
    assert shared.got() == {"painting": 1}


def _dated_fake(key: str) -> type[Museum]:
    class Fake(Museum):
        name = key.upper()

        def search(self, query: str, limit: int = 20, page: int = 1) -> tuple[int, list[Item]]:
            return 0, []

        def fetch(self, source_id: str) -> Item | None:
            return None

        def random_draw(self, spec: Discovery, rng: random.Random) -> Iterator[Item]:
            low = spec.year_from if spec.year_from is not None else 1300
            high = spec.year_to if spec.year_to is not None else 1990
            kind = spec.kind.capitalize()
            for n in range(80):
                url = f"https://{key}.invalid/{n % 4}.jpg"
                yield self._item(
                    f"{spec.kind}-{low}-{n}",
                    artist=f"{key} {spec.kind} {low} {n % 7}",
                    title=f"{kind} {n}",
                    image_url=url,
                    thumb_url=url,
                    classification=kind,
                    year=low + (n * 7) % max(1, high - low + 1),
                    width=3200,
                    height=2400,
                )

    Fake.key = key
    return Fake


def test_the_catalogue_takes_its_kinds_by_their_shares(museums, monkeypatch) -> None:
    service = museums
    for key in [k for k, m in MUSEUMS.items() if m.draws]:
        monkeypatch.setitem(MUSEUMS, key, _dated_fake(key))
    monkeypatch.setattr("frame_server.player.CATALOGUE_BATCH", 120)
    monkeypatch.setattr("frame_server.player.SEARCHABLE", [])
    job = service.player.grow_catalogue()
    _wait(job)
    taken = [service.library.get(i) for i in job.item_ids]
    kinds = Counter(i.classification for i in taken if i is not None)
    assert kinds["Painting"] >= 0.45 * len(taken)
    assert kinds["Print"] <= 0.2 * len(taken) + 1
    painted = [i for i in taken if i is not None and i.classification == "Painting"]
    assert len({period_of(i.year) for i in painted}) >= 5  # every period, not the 1800s alone
    assert service.library.get_state(YIELDS_KEY)


def test_a_museum_behind_its_wall_is_left_out_of_the_draws(museums, monkeypatch) -> None:
    """Yale's places through Wikidata took 926 of the night's 1835 works
    (2026-12-01): while a museum rests behind its wall, the others draw."""
    service = museums
    for key in [k for k, m in MUSEUMS.items() if m.draws]:
        monkeypatch.setitem(MUSEUMS, key, _dated_fake(key))
    monkeypatch.setattr("frame_server.library.importer.walled_off", lambda key: key == "yale")
    monkeypatch.setattr("frame_server.player.CATALOGUE_BATCH", 60)
    monkeypatch.setattr("frame_server.player.SEARCHABLE", [])
    job = service.player.grow_catalogue()
    _wait(job)
    taken = [service.library.get(i) for i in job.item_ids]
    assert taken and not [i for i in taken if i is not None and i.source == "yale"]


def test_wikidata_and_wikiart_are_drawn_where_they_help() -> None:
    """Wikidata for paintings and posters, WikiArt for the 1900s alone
    (Mateusz 2026-12-01)."""
    modern, older = Share("painting", 0.1, 1900, None), Share("painting", 0.1, 1600, 1699)
    poster, prints = Share("poster", 0.05), Share("print", 0.15)
    assert fits("wdd", modern) and fits("wdd", older) and fits("wdd", poster)
    assert not fits("wdd", prints)
    assert fits("wikiart", modern) and not fits("wikiart", older) and not fits("wikiart", poster)
    assert fits("met", prints) and fits("met", older)
    from frame_server.library.museums import WikiArt

    art = WikiArt.__new__(WikiArt)  # asks nothing for what it does not draw
    spec = Discovery(kind="painting", year_from=1800, year_to=1899)
    assert list(art.random_draw(spec, random.Random(0))) == []


def test_wikiart_draws_a_few_of_each_painter(monkeypatch) -> None:
    """A movement's search is its best known painter's (2026-12-01: of
    WikiArt's 56, Lichtenstein 25 and Malevich 20)."""
    from frame_server.library.museums import WikiArt

    art = WikiArt.__new__(WikiArt)
    art.page_size = 60

    def results(term: str, limit: int, page: int) -> tuple[int, list[Item]]:
        works = [_painting(n, 1965, "Roy Lichtenstein") for n in range(20)]
        return 0, [*works, _painting(99, 1915, f"Painter of {term}")]

    monkeypatch.setattr(art, "_results", results)
    spec = Discovery(kind="painting", year_from=1900)
    drawn = Counter(i.artist for i in art.random_draw(spec, random.Random(0)))
    assert drawn["Roy Lichtenstein"] == WikiArt.MODERN_EACH
    assert len(drawn) == len(WikiArt.MODERN) + 1


def test_a_work_drawn_for_another_share_counts_in_its_own() -> None:
    """What came is taken where it belongs (Mateusz 2026-12-02: „Jeżeli coś
    już do nas przyszło, to trzeba to brać!”): a drawing drawn for the
    paintings counts in the drawings, a painting of the 1600s in its period;
    what no share of its kind wants any more is taken all the same.
    """
    shared = Shared(10, random.Random(0))
    old, modern, drawings = iter([]), iter([]), iter([])
    shared.add(old, Share("painting", 0.4, 1600, 1699), "met")
    shared.add(modern, Share("painting", 0.4, 1900, None), "wdd")
    shared.add(drawings, Share("drawing", 0.2), "aic")
    drawing = _painting(1, 1650).model_copy(
        update={"classification": "Drawings", "medium": "Pen and ink"}
    )
    assert shared.keeps(old, drawing)
    shared.took(old, drawing)
    assert shared.got() == {"drawing": 1} and shared.moved == 1
    baroque = _painting(2, 1650)
    assert shared.keeps(modern, baroque)
    shared.took(modern, baroque)
    assert shared.got()["painting:1600-1699"] == 1
    for n in (3, 4):  # the drawings' two are full: the third is taken too
        more = drawing.model_copy(update={"id": f"t:{n}"})
        assert shared.keeps(old, more)
        shared.took(old, more)
    assert shared.got()["drawing"] == 3


def test_the_artists_asked_for_take_their_share_but_its_part_left_to_chance(
    museums, monkeypatch
) -> None:
    """By name they took 252 of 321 works (2026-12-02): now each share takes
    most of its works from its artists asked for, the rest drawn (Mateusz:
    „ok” to 10 %), the catalogue's other shares as before."""
    from frame_server.library import artist_gaps
    from frame_server.library.draw_plan import shares
    from frame_server.library.wikidata_draws import WikidataDraws

    service = museums
    for key in [k for k, m in MUSEUMS.items() if m.draws]:
        monkeypatch.setitem(MUSEUMS, key, _dated_fake(key))
    painter = artist_gaps.Creator("painting:2", "Q1", "Gap Painter", 50, 400)
    monkeypatch.setattr(artist_gaps, "shipped", lambda: (painter,))
    monkeypatch.setattr(
        "frame_server.library.importer.WikimediaCommons.offered", staticmethod(lambda a: True)
    )

    def by_artist(self, qid: str, rng: random.Random, kind: str = "painting") -> Iterator[Item]:
        for n in range(400):
            url = f"https://wmc.invalid/{n % 4}.jpg"
            yield Item(
                id=f"wmc:g{n}",
                source="wmc",
                source_id=f"g{n}",
                title=f"Gap {n}",
                artist="Gap Painter",
                classification="Painting",
                year=1650,
                image_url=url,
                thumb_url=url,
                width=3200,
                height=2400,
            )

    monkeypatch.setattr(WikidataDraws, "by_artist", by_artist)
    monkeypatch.setattr("frame_server.player.CATALOGUE_BATCH", 60)
    monkeypatch.setattr("frame_server.player.SEARCHABLE", [])
    baroque = next(s for s in shares(service.library.all_items()) if s.year_from == 1600)
    job = service.player.grow_catalogue()
    _wait(job)
    taken = [service.library.get(i) for i in job.item_ids]
    theirs = [i for i in taken if i is not None and i.artist == "Gap Painter"]
    assert theirs and len(theirs) <= round(baroque.share * artist_gaps.NAMED * 60) + 1
    # What the catalogue has of him is kept for the next batch.
    have = service.library.get_state(artist_gaps.HAVE_KEY)
    assert have["have"]["painting:2"]["gap painter"] == len(theirs)
    assert "painting:2|Q1" in service.library.get_state(artist_gaps.ASKED_KEY)


def test_an_artist_the_batch_did_not_reach_is_not_noted_as_asked(museums, monkeypatch) -> None:
    """A batch whose time ran out before an artist's works were asked for
    leaves him for the next one, not for 30 days."""
    from frame_server.library import artist_gaps

    painter = artist_gaps.Creator("painting:2", "Q1", "Gap Painter", 50, 400)
    monkeypatch.setattr(artist_gaps, "shipped", lambda: (painter,))
    monkeypatch.setattr("frame_server.player.CATALOGUE_BATCH", 60)
    monkeypatch.setattr("frame_server.player.SEARCHABLE", [])
    # The batch's time is over before any stream is asked.
    monkeypatch.setattr(
        "frame_server.library.importer.Importer._take_from", lambda self, *a, **k: None
    )
    job = museums.player.grow_catalogue()
    _wait(job)
    assert "painting:2|Q1" not in (museums.library.get_state(artist_gaps.ASKED_KEY) or {})
