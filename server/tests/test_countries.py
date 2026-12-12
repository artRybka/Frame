"""Szukaj's countries: a work's country, the ways it is typed, the search."""

from __future__ import annotations

from pathlib import Path
from types import SimpleNamespace

from frame_server.library import Item, PlaylistRules, countries
from frame_server.library.repo import Library
from frame_server.library.vocabulary import museum_queries
from frame_server.web.discover_api import _term_hits


def _item(n: int, **kw: str) -> Item:
    return Item(id=f"met:{n}", source="met", source_id=str(n), **{"title": f"Work {n}", **kw})


def test_every_way_of_typing_a_country_finds_it() -> None:
    for typed in (
        "Włoch",
        "Włochy",
        "wlochy",
        "włoskie",
        "Włoszka",
        "Włosi",
        "ital",
        "Italy",
        "Wenecja",
    ):
        assert [c.key for c in countries.typed(typed)] == ["it"], typed
    assert [c.key for c in countries.typed("hol")] == ["nl"]
    assert [c.key for c in countries.typed("Brytania")] == ["gb"]
    assert [c.key for c in countries.typed("flamandzkie")] == ["be"]
    assert [c.key for c in countries.typed("niderlandzki")] == ["low-countries"]
    # Two letters are no country yet, nor a word of no country.
    assert countries.typed("wł") == []
    assert countries.typed("pejzaż") == []


def test_the_artists_line_tells_the_country_before_the_works_place() -> None:
    assert countries.country_of(_item(1, artist_bio="Dutch, Delft 1632–1675")) == "nl"
    assert countries.country_of(_item(2, artist_bio="Italian (Venetian), 1696–1770")) == "it"
    assert countries.country_of(_item(3, artist_bio="American, born Germany, 1830–1902")) == "us"
    # AIC writes where a work was made: Teniers, a Fleming, "Italy".
    teniers = _item(
        4, artist="David Teniers the Younger", artist_bio="Flemish, 1610–1690", culture="Italy"
    )
    assert countries.country_of(teniers) == "be"
    # Nobody named: the culture.
    assert countries.country_of(_item(5, culture="Edo period, Japan")) == "jp"
    assert countries.country_of(_item(6, culture="India (Rajasthan)")) == "in"
    assert countries.country_of(_item(7, culture="Roman")) == ""
    assert countries.country_of(_item(8, artist_bio="1853–1890")) == ""


def test_an_artists_works_without_a_line_take_it_from_another() -> None:
    lined = _item(10, artist="Caravaggio Testowy", artist_bio="Italian, 1571–1610")
    bare = Item(
        id="wmc:11", source="wmc", source_id="11", artist="Caravaggio Testowy", culture="Malta"
    )
    countries.remember(lined)
    assert countries.country_of(bare) == "it"
    # Nobody's works never pass a country on.
    countries.remember(_item(12, artist="Unknown", artist_bio="French"))
    assert countries.country_of(_item(13, artist="Unknown")) == ""


def test_an_artist_takes_the_country_most_of_their_works_say_under_any_spelling() -> None:
    from frame_server.library.artists import ArtistNames, known_names, learn

    before = known_names()
    learn(
        ArtistNames(
            works={
                "Petrus Testowy Rubens": {"a", "b", "c"},
                "Testowy Rubens": {"d"},
                "Petrus Testowy Rubens (Petrus Testowy Rubens)": {"e"},
            }
        )
    )
    try:
        for n, bio in ((20, "Flemish, 1577–1640"), (21, "Flemish"), (22, "German, born Siegen")):
            countries.remember(_item(n, artist="Petrus Testowy Rubens", artist_bio=bio))
        # Another spelling with no line of its own: the most lines' country.
        bare = Item(id="wmc:23", source="wmc", source_id="23", artist="Testowy Rubens")
        assert countries.country_of(bare) == "be"
        # Its own line still speaks for the work.
        assert countries.country_of(_item(24, artist="Testowy Rubens", artist_bio="German")) == "de"
        # A tie is nobody's, unless Wikidata says one of the two.
        countries.remember(_item(25, artist="Hans Remis Testowy", artist_bio="German"))
        countries.remember(_item(26, artist="Hans Remis Testowy", artist_bio="Swiss"))
        tied = Item(id="wmc:27", source="wmc", source_id="27", artist="Hans Remis Testowy")
        assert countries.country_of(tied) == ""
        assert countries.chosen(["de", "ch"], told="ch") == "ch"
        assert countries.chosen(["de", "ch", "de"], told="ch") == "de"
        assert countries.chosen([], told="nl") == "nl"
    finally:
        learn(before)


def test_wikidata_tells_the_country_of_an_artist_no_museum_lines() -> None:
    from frame_server.library.artists import ArtistNames, known_names, learn

    before = known_names()
    learn(
        ArtistNames(
            works={"Jan Wikidatowy Testowy": {"a", "b"}}, ids={"Jan Wikidatowy Testowy": "Q999001"}
        )
    )
    try:
        countries.learn_people({"Q999001": "nl"})
        bare = Item(
            id="wmc:30",
            source="wmc",
            source_id="30",
            artist="Jan Wikidatowy Testowy",
            culture="Italy",
        )
        # Before the place the work was made.
        assert countries.country_of(bare) == "nl"
    finally:
        countries.learn_people({})
        learn(before)


def test_wikidatas_states_are_todays_countries() -> None:
    of = countries.of_wikidata
    assert of([("", "Dutch Republic")], ("NL", "Netherlands")) == "nl"
    assert of([("", "Republic of Florence")], ("IT", "Italy")) == "it"
    # Rubens, born in Siegen: Flemish.
    assert of([("", "Spanish Netherlands")], ("DE", "Germany")) == "be"
    # Chagall: France, not the Russian Empire nor Belarus.
    chagall = [("FR", "France"), ("", "statelessness"), ("", "Russian Empire")]
    assert of(chagall, ("BY", "Belarus")) == "fr"
    # Of several, where they were born; of a state of many, too.
    assert of([("FR", "France"), ("ES", "Spain")], ("ES", "Spain")) == "es"
    assert of([("", "Holy Roman Empire")], ("CZ", "Czech Republic")) == "cz"
    assert of([("", "Austria-Hungary")], ("CZ", "Czech Republic")) == "cz"
    assert of([], ("PL", "Poland")) == "pl"
    assert of([], None) == ""


def test_a_country_is_searched_and_suggested_with_its_count(tmp_path) -> None:
    lib = Library(tmp_path / "lib.db")
    lib.upsert(_item(1, artist="Guido Reni Testowy", artist_bio="Italian, 1575–1642"))
    lib.upsert(
        Item(
            id="wikiart:2",
            source="wikiart",
            source_id="2",
            title="Salome",
            artist="Guido Reni Testowy",
        )
    )
    lib.upsert(_item(3, artist="Jan Steen Testowy", artist_bio="Dutch, 1626–1679"))
    lib.upsert(
        _item(
            4, title="Italian landscape", artist="Jan Both Testowy", artist_bio="Dutch, 1618–1652"
        )
    )
    count, works = lib.query(PlaylistRules(terms=["country:it"]))
    assert count == 2 and {w.id for w in works} == {"met:1", "wikiart:2"}
    hits = _term_hits(SimpleNamespace(library=lib), "Włoch", 10)  # type: ignore[arg-type]
    country = [h for h in hits if h.kind == "country"]
    assert [(h.key, h.name, h.detail, h.count) for h in country] == [
        ("country:it", "Włochy", "Włosi", 2)
    ]
    # The typed words stay the last row (the app's Return).
    assert hits[-1].kind == "word"


def test_museums_are_asked_by_the_nationalitys_word() -> None:
    assert museum_queries(["country:it"]) == ["italian"]
    assert museum_queries(["country:it", "style:baroque"]) == [
        "baroque italian",
        "baroque",
        "italian",
    ]


def test_every_flag_is_in_the_apps_assets() -> None:
    """The app draws ``flag-<key>`` (``CountryFlag``); a land with no flag
    has a globe. ``ios/scripts/make-flags.py`` draws them anew."""
    assets = Path(__file__).resolve().parents[2] / "ios/Frame/Resources/Assets.xcassets/Flags"
    drawn = {p.name.removesuffix(".imageset") for p in assets.glob("*.imageset")}
    flagged = {f"flag-{c.key}" for c in countries.COUNTRIES if c.flag}
    assert drawn == flagged
