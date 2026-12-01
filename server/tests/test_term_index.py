"""The suggestions' index counts what the catalogue's search finds."""

from __future__ import annotations

import random
import time
from types import SimpleNamespace

from frame_server.library import Item, ItemKind, PlaylistRules
from frame_server.library import repo as repo_module
from frame_server.library import term_index as term_index_module
from frame_server.library.phrases import quote
from frame_server.library.repo import Library
from frame_server.library.term_index import TermIndex
from frame_server.library.vocabulary import TERMS
from frame_server.web.discover_api import _term_hits

WORDS = [
    "sea",
    "seascape",
    "boats",
    "harbour",
    "portrait",
    "woman",
    "women",
    "seated",
    "still",
    "life",
    "flowers",
    "garden",
    "mountain",
    "snow",
    "night",
    "city",
    "street",
    "horse",
    "birds",
    "landscape",
    "river",
    "ukiyo-e",
    "woodblock",
    "impressionist",
    "nocturne",
    "madonna",
    "angel",
    "saint",
    "ship",
    "o'keeffe",
    "pre-raphaelite",
]
ARTISTS = ["Edward Hopper", "Claude Monet", "Katsushika Hokusai", "Unknown", "Jan Matejko"]


def _catalogue(lib: Library, n: int = 160) -> None:
    rnd = random.Random(7)
    for i in range(n):
        source = ("aic", "met", "europeana", "rijks")[i % 4]
        lib.upsert(
            Item(
                id=f"{source}:{i}",
                source=source,
                source_id=str(i),
                # Every fifth one a copy of another's work (same title and artist).
                title="Nighthawks" if i % 5 == 0 else " ".join(rnd.sample(WORDS, 3)).title(),
                artist=rnd.choice(ARTISTS),
                year=rnd.randint(1500, 1950),
                medium=rnd.choice(["Oil on canvas", "Woodblock print", "Albumen print", ""]),
                classification=rnd.choice(["Painting", "Print", "Photograph", "Sculpture", ""]),
                styles=rnd.sample(["Impressionism", "Ukiyo-e", "Baroque", "Realism"], 1),
                subjects=rnd.sample(WORDS, 2),
                description=" ".join(rnd.choices(WORDS, k=12)),
                keywords=rnd.sample(WORDS, 2),
                terms=["subject:sea"] if i % 11 == 0 else [],
                pooled=i % 3 == 0,
                excluded=i % 17 == 0,
                highlight=i % 13 == 0,
                kind=ItemKind.ARTWORK if i % 23 else ItemKind.PHOTO,
            )
        )


def test_counts_agree_with_the_catalogue(tmp_path) -> None:
    lib = Library(tmp_path / "lib.db")
    _catalogue(lib)
    index = lib.term_index()
    for found in TERMS:
        expected = lib.query(PlaylistRules(terms=[found.key]))[0]
        assert index.term_count(found.key) == expected, found.key
    for words in [
        "sea",
        "SEA",
        "hopper",
        "o'keeffe",
        "still life",
        "life still",
        "ea",
        "pre-rap",
        "-",
        "zzz",
    ]:
        # One chip: a phrase when it has several words.
        expected = lib.query(PlaylistRules(query=quote([words])))[0]
        assert index.word_count(words) == expected, words
    hopper = dict(index.artists("hop"))
    assert list(hopper) == ["Edward Hopper"]
    assert hopper["Edward Hopper"] == lib.query(PlaylistRules(artists=["Edward Hopper"]))[0]
    assert "Unknown" not in dict(index.artists("unk"))


def test_a_changed_catalogue_is_counted_again_in_the_background(tmp_path, monkeypatch) -> None:
    monkeypatch.setattr(repo_module, "TERM_INDEX_EVERY", 0.0)
    lib = Library(tmp_path / "lib.db")
    _catalogue(lib, 20)
    before = lib.term_index()
    had = before.word_count("rain")
    lib.upsert(Item(id="aic:999", source="aic", source_id="999", title="Rain at sea"))
    # The old index answers at once; a new one follows.
    assert lib.term_index() is before
    for _ in range(200):
        if lib.term_index() is not before:
            break
        time.sleep(0.01)
    after = lib.term_index()
    assert after is not before
    assert after.word_count("rain") == had + 1


def _made_anew(lib: Library, before: TermIndex) -> TermIndex:
    """The index that takes ``before``'s place once the library has changed."""
    assert lib.term_index() is before  # the old one answers at once
    for _ in range(500):
        if lib.term_index() is not before:
            break
        time.sleep(0.01)
    after = lib.term_index()
    assert after is not before
    return after


def test_counts_asked_lately_are_counted_before_a_new_index_takes_over(
    tmp_path, monkeypatch
) -> None:
    """A new index started with no count: what was typed a minute before
    was counted again by the one typing (the same "mon" 18.2 s, 6.6 s, then
    0.06 s on the NAS, 2026-12-01)."""
    monkeypatch.setattr(repo_module, "TERM_INDEX_EVERY", 0.0)
    lib = Library(tmp_path / "lib.db")
    _catalogue(lib, 20)
    before = lib.term_index()
    rain = before.word_count("rain")
    sea = before.term_count("subject:sea")
    hopper = before.artist_count("Edward Hopper")
    before.word_count("night")
    # Asked too long ago: let go.
    before._asked[("words", "night")] -= 2 * term_index_module.COUNTS_AHEAD_FOR
    lib.upsert(
        Item(
            id="aic:999",
            source="aic",
            source_id="999",
            title="Rain at sea",
            artist="Edward Hopper",
            terms=["subject:sea"],
        )
    )
    after = _made_anew(lib, before)
    asked = dict(after._asked)
    assert after._counts == {
        ("words", "rain"): rain + 1,
        ("term", "subject:sea"): sea + 1,
        ("artist", "Edward Hopper"): hopper + 1,
    }
    # As lately asked as they were: one nobody asks again is let go in time.
    assert asked == {key: before._asked[key] for key in after._counts}
    counted: list[PlaylistRules] = []
    with monkeypatch.context() as patched:
        patched.setattr(after, "_query", lambda rules: counted.append(rules) or 0)
        assert after.word_count("rain") == rain + 1
        assert after.term_count("subject:sea") == sea + 1
    assert counted == []
    assert after._asked[("words", "rain")] > asked[("words", "rain")]

    # What is asked of the old index while the new one's counts are made is
    # counted after them.
    lib.upsert(Item(id="aic:1001", source="aic", source_id="1001", title="Rain once more"))
    query = lib.query

    def typing_on(rules: PlaylistRules | None = None, **how: object) -> tuple[int, list[Item]]:
        if how.get("limit") == 0 and ("words", "boats") not in after._counts:
            after._counts[("words", "boats")] = 7  # asked of the old one meanwhile
            after._asked[("words", "boats")] = time.monotonic()
        return query(rules, **how)  # type: ignore[arg-type]

    with monkeypatch.context() as patched:
        patched.setattr(lib, "query", typing_on)
        again = _made_anew(lib, after)
    assert again._counts[("words", "boats")] == lib.query(PlaylistRules(query="boats"))[0]
    after = again

    # The latest asked first, so many at most.
    monkeypatch.setattr(term_index_module, "COUNTS_AHEAD", 2)
    lib.upsert(Item(id="aic:1000", source="aic", source_id="1000", title="Rain again"))
    after.term_count("subject:sea")
    after.word_count("rain")
    third = _made_anew(lib, after)
    assert set(third._counts) == {("words", "rain"), ("term", "subject:sea")}
    assert third._counts[("words", "rain")] == rain + 3


def test_an_index_made_anew_behind_typing_stands_back_for_the_app(tmp_path, monkeypatch) -> None:
    """It is made because someone types in Szukaj while the catalogue
    changes: right beside their suggestions. For so long in all; one made
    for another reason (who is who told anew) does not stand back."""
    monkeypatch.setattr(repo_module, "TERM_INDEX_EVERY", 0.0)
    lib = Library(tmp_path / "lib.db")
    _catalogue(lib, 20)
    rested: list[int] = []
    lib.stands_back = lambda: rested.append(1)
    before = lib.term_index()
    before.word_count("rain")
    assert rested == []  # the first one is waited for
    lib.upsert(Item(id="aic:999", source="aic", source_id="999", title="Rain at sea"))
    after = _made_anew(lib, before)
    assert len(rested) >= 3  # the titles, between its pieces, the count
    del rested[:]
    lib.refresh_names()
    assert lib.term_index() is not after
    assert rested == []

    # Patience: once it has rested its time, it rests no more.
    clock = [0.0]
    monkeypatch.setattr(repo_module.time, "monotonic", lambda: clock[0])

    def rest() -> None:
        rested.append(1)
        clock[0] += 4.0

    patient = repo_module._patient(rest, 10.0)
    assert patient is not None
    for _ in range(6):
        patient()
    assert len(rested) == 3  # 4 + 4 + 4 s: over
    assert repo_module._patient(None, 10.0) is None


def test_keywords_and_subjects_are_suggested(tmp_path) -> None:
    lib = Library(tmp_path / "lib.db")
    wave = {"title": "Under the Wave off Kanagawa", "artist": "Katsushika Hokusai"}
    lib.upsert(
        Item(id="met:1", source="met", source_id="1", keywords=["wielka fala", "góra fuji"], **wave)
    )
    lib.upsert(
        Item(
            id="aic:2",
            source="aic",
            source_id="2",
            title="Red Fuji",
            keywords=["góra fuji", "niebo"],
            subjects=["Mount Fuji"],
        )
    )
    lib.upsert(Item(id="aic:3", source="aic", source_id="3", title="Waves", keywords=["fala"]))
    index = lib.term_index()
    # Phrases starting so first, then those with a word starting so; the commonest first.
    assert index.phrases("fuj") == ["góra fuji", "Mount Fuji"]
    assert index.phrases("gora") == ["góra fuji"]
    assert index.phrases("wielka f") == ["wielka fala"]
    assert index.phrases("fal") == ["fala", "wielka fala"]
    assert index.phrases("fala") == ["wielka fala"]  # "fala" itself is the typed words' row
    assert index.phrases("f") == []

    # In /api/terms: words to search by, counted like typed words, before the typed ones.
    hits = _term_hits(SimpleNamespace(library=lib), "fuj", 10)  # type: ignore[arg-type]
    words = [(h.name, h.count) for h in hits if h.kind == "word"]
    assert words == [("góra fuji", 2), ("Mount Fuji", 1), ("fuj", 2)]
    assert hits[0].name == "góra fuji" and hits[-1].name == "fuj"


def test_one_artist_under_many_spellings_is_one_suggestion(tmp_path) -> None:
    """Mateusz, 2026-11-08: "Rembrandt van Rijn" 169, "Rembrandt" 48,
    "Rembrandt (Rembrandt van Rijn)" 36 and "Rembrandt Harmensz. van Rijn"
    15 in the search are one artist; so are "Jan van Eyck" and "Jan Van
    Eyck"."""
    lib = Library(tmp_path / "lib.db")
    spellings = [
        ("rijks", "Rembrandt van Rijn", 4),
        ("commons", "Rembrandt", 2),
        ("met", "Rembrandt (Rembrandt van Rijn)", 2),
        ("europeana", "Rembrandt Harmensz. van Rijn", 1),
        ("nga", "Rembrandt Peale", 1),
        ("aic", "Pupil of Rembrandt", 1),
        ("rijks", "Jan van Eyck", 2),
        ("europeana", "Jan Van Eyck", 1),
    ]
    n = 0
    for source, artist, count in spellings:
        for _ in range(count):
            n += 1
            lib.upsert(
                Item(
                    id=f"{source}:{n}",
                    source=source,
                    source_id=str(n),
                    title=f"Work {n}",
                    artist=artist,
                )
            )
    index = lib.term_index()
    # Each with what its chip finds: the pupil's chip found nothing (a work
    # "Pupil of Rembrandt" is by no one asked for), so it is not offered.
    assert index.artists("rembrandt") == [("Rembrandt van Rijn", 9), ("Rembrandt Peale", 1)]
    # Any spelling finds the person.
    assert index.artists("harmensz") == [("Rembrandt van Rijn", 9)]
    assert index.artists("eyck") == [("Jan van Eyck", 3)]
    # The chip finds every spelling, not the pupil's or Peale's works.
    for name in ["Rembrandt van Rijn", "Rembrandt (Rembrandt van Rijn)"]:
        assert lib.query(PlaylistRules(artists=[name]))[0] == 9, name
    assert lib.query(PlaylistRules(artists=["Jan Van Eyck"]))[0] == 3


def test_van_gogh_is_suggested_as_himself(tmp_path) -> None:
    """Mateusz, 2026-11-09: for "van Gogh" the suggestions led with
    "Olbracht Dürer" 3033, then "Roeloffzen & Hübner (mentioned on ob…" and
    "Wincenty van Gogh (possibly)", never Vincent van Gogh; his playlist
    showed Renoir, Tiepolo and Abraham Storck. A "(signed by artist)" after
    each of their names had made them one person."""
    lib = Library(tmp_path / "lib.db")
    spellings = [
        ("rijks", "Albrecht Dürer", 5),
        ("rijks", "Albrecht Dürer (signed by artist)", 1),
        ("rijks", "Vincent van Gogh", 3),
        ("rijks", "Vincent van Gogh (signed by artist)", 1),
        ("rijks", "Vincent van Gogh (possibly)", 1),
        ("smithsonian", "Vincent Van Gogh, The Netherlands", 1),
        ("rijks", "Abraham Storck (signed by artist)", 2),
        ("rijks", "Roeloffzen & Hübner (mentioned on object), Vincent van Gogh", 1),
    ]
    n = 0
    for source, artist, count in spellings:
        for _ in range(count):
            n += 1
            lib.upsert(
                Item(
                    id=f"{source}:{n}",
                    source=source,
                    source_id=str(n),
                    title=f"Work {n}",
                    artist=artist,
                )
            )
    index = lib.term_index()
    found = index.artists("van gogh")
    # Counted as his chip finds them: the list of names too.
    assert found[0] == ("Vincent van Gogh", 7)
    assert "Albrecht Dürer" not in dict(found)
    assert lib.query(PlaylistRules(artists=["Vincent van Gogh"]))[0] == 6 + 1  # and the list
    assert lib.query(PlaylistRules(artists=["Albrecht Dürer"]))[0] == 6


def test_a_count_is_worked_out_once_and_few_at_a_time() -> None:
    """Many askers of one count wait for the one under way, and at most
    ``COUNTING`` counts go through the catalogue at once (2026-11-13:
    22-40 threads counted the whole catalogue together while typing)."""
    import threading

    from frame_server.library import term_index as term_module
    from frame_server.library.search_index import SearchIndex

    lock = threading.Lock()
    running = most = calls = 0

    def query(rules: PlaylistRules) -> int:
        nonlocal running, most, calls
        with lock:
            running += 1
            calls += 1
            most = max(most, running)
        time.sleep(0.05)
        with lock:
            running -= 1
        return 7

    index = term_module.TermIndex(SearchIndex([]), {}, 1, query)
    words = [f"w{n % 6}" for n in range(30)]
    counts: list[int] = []
    threads = [
        threading.Thread(target=lambda w=w: counts.append(index.word_count(w))) for w in words
    ]
    for t in threads:
        t.start()
    for t in threads:
        t.join(5)
    assert counts == [7] * 30
    assert calls == 6
    assert most <= term_module.COUNTING
