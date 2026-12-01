"""Szukaj's "Muzeum": the places works are in, rather than the sources their
pictures come from (Mateusz 2026-11-08)."""

from __future__ import annotations

import json
from typing import Any

import httpx
from fastapi.testclient import TestClient

from frame_server.library import Item, ItemKind, PlaylistRules
from frame_server.library.museums import (
    PLACES_EUROPEANA,
    PLACES_WD,
    Access,
    Europeana,
    available,
    museum,
    reachable,
    walled_off,
)
from frame_server.library.places import Places, known_places, learn_places, migrate_sources
from frame_server.library.search import MuseumSearch
from frame_server.library.wikidata_places import WikidataPlaces
from frame_server.museum_places import (
    ORIGINAL_NOTE,
    MuseumPlaces,
    commons_picture,
    reproduction,
)
from frame_server.schedule import FrameSettings

PRADO = "Q160112"
GHENT = "Q1810524"  # St Bavo's Cathedral
RIJKS = "Q190804"


def _item(source: str, n: int | str = 1, **kw: Any) -> Item:
    kw.setdefault("title", "The Milkmaid")
    kw.setdefault("artist", "Johannes Vermeer")
    return Item(id=f"{source}:{n}", source=source, source_id=str(n), **kw)


# -- places and their keys ----------------------------------------------------------


def test_a_museum_source_is_its_place() -> None:
    assert _item("rijks").held_at == RIJKS
    assert _item("rijks").held_by == "Rijksmuseum"
    # Yale's own works say which of its two museums.
    yale = _item("yale", museum="Yale Center for British Art")
    assert yale.held_at == "Q6352575"


def test_a_place_found_wins_over_the_source() -> None:
    known_places().learn(PRADO, "Muzeum Prado", "Madryt")
    copy = _item("wmc", place=PRADO)
    assert copy.held_at == PRADO
    assert copy.held_by == "Muzeum Prado"


def test_names_not_known_yet_are_keys_of_their_own() -> None:
    places = known_places()
    key = places.key_of("Musée Rodin")
    assert key.startswith("name:")
    # Once Wikidata names it, the old key means the item.
    places.learn("Q1340069", "Muzeum Rodina", "Paryż", aliases=["Musée Rodin"])
    assert places.canon(key) == "Q1340069"
    assert places.key_of("musee rodin") == "Q1340069"


def test_places_learnt_are_kept() -> None:
    places = Places()
    places.learn(PRADO, "Muzeum Prado", "Madryt", aliases=["Museo del Prado"])
    places.provides(PRADO, "Museo Nacional del Prado")
    places.pictured(PRADO, "Las Meninas.jpg")
    again = Places.from_state(json.loads(json.dumps(places.state())))
    assert again.name(PRADO) == "Muzeum Prado"
    assert again.place(PRADO).city == "Madryt"
    assert again.key_of("Museo del Prado") == PRADO
    assert again.provider(PRADO) == "Museo Nacional del Prado"
    assert again.picture(PRADO) == "Las Meninas.jpg"
    assert again.picture(GHENT) is None


def test_old_museum_choices_become_places() -> None:
    places, kept = migrate_sources(["rijks", "wmc", "yale", "paris", "photos"])
    assert places == [RIJKS, "Q6352575", "Q1568434"]
    assert kept == ["wmc", "paris", "photos"]
    rules = PlaylistRules(sources=["rijks", "europeana"], exclude_sources=["aic"])
    assert rules.places == [RIJKS]
    assert rules.sources == ["europeana"]
    assert rules.exclude_places == ["Q239303"]
    assert rules.exclude_sources == []


# -- what a search of places asks ------------------------------------------------------


def test_yale_behind_its_wall_is_asked_of_wikidata() -> None:
    """LUX answered every search with AWS's challenge (2026-11-29): while it
    rests, Yale's two places are asked of Wikidata and Commons."""
    from frame_server.library import hosts

    ycba, yuag = "Q6352575", "Q1568434"
    search = MuseumSearch.of(PlaylistRules(), places=[ycba, yuag])
    offered = ["yale", "wmc"]
    assert search.asked(offered) == ["yale"]
    lux = "lux.collections.yale.edu"
    with hosts.guard._lock:
        hosts.guard._resting[lux] = (hosts.guard.clock() + 600, 600.0)
    try:
        assert search.asked(offered) == [f"{PLACES_WD}{ycba}|{yuag}"]
        # The night's draws leave it out (Mateusz 2026-12-01: "Tylko w Szukaj").
        assert walled_off("yale") and not walled_off("rijks")
    finally:
        with hosts.guard._lock:
            hosts.guard._resting.pop(lux, None)


def test_a_place_with_a_source_asks_it_and_others_wikidata() -> None:
    known_places().learn(PRADO, "Muzeum Prado", "Madryt")
    search = MuseumSearch.of(PlaylistRules(), places=[RIJKS, PRADO, GHENT])
    offered = ["rijks", "aic", "europeana"]
    # Commons turned off: still reachable for chosen places.
    keys = search.asked(offered, [*offered, "wmc"])
    assert keys == ["rijks", f"{PLACES_WD}{PRADO}|{GHENT}"]
    # Europeana is asked for those its data providers are known for.
    known_places().provides(PRADO, "Museo Nacional del Prado")
    keys = search.asked(offered, [*offered, "wmc"])
    assert keys[-1] == f"{PLACES_EUROPEANA}{PRADO}"


def test_works_of_places_left_out_dont_come() -> None:
    search = MuseumSearch.of(PlaylistRules(query="Vermeer"), skip_places=[RIJKS])
    assert not search.in_place(_item("rijks"))
    assert search.in_place(_item("aic"))
    # Every place of a source left out: the source is not asked.
    assert search.asked(["rijks", "aic"]) == ["aic"]


def test_sources_turned_off_are_not_offered() -> None:
    access = Access(private_use=True, sources_off=frozenset({"wmc", "openverse"}))
    assert "wmc" not in available(access)
    assert "openverse" not in available(access)
    assert "wmc" in reachable(access)
    # The works of a chosen museum still come through Wikidata and Commons.
    with httpx.Client() as http:
        assert isinstance(museum(f"{PLACES_WD}{PRADO}", http, access), WikidataPlaces)
        assert museum("wmc", http, access).key == "wmc"


def test_europeana_asks_its_data_providers() -> None:
    known_places().provides(PRADO, "Museo Nacional del Prado")
    with httpx.Client() as http:
        found = museum(f"{PLACES_EUROPEANA}{PRADO}", http, Access())
    assert isinstance(found, Europeana)
    assert found.providers == ("Museo Nacional del Prado",)


def test_settings_keep_the_sources_turned_off() -> None:
    settings = FrameSettings(sources_off=["wmc", "wikiart"])
    assert FrameSettings.model_validate(settings.model_dump()).sources_off == ["wmc", "wikiart"]


# -- Wikidata ------------------------------------------------------------------------


def _claims(**props: list[str]) -> dict[str, Any]:
    def value(v: str) -> Any:
        return {"id": v} if v[:1] == "Q" and v[1:].isdigit() else v

    return {
        "claims": {
            p: [{"mainsnak": {"datavalue": {"value": value(v)}}} for v in values]
            for p, values in props.items()
        }
    }


def _wikidata(handler_extra=None) -> httpx.MockTransport:
    """Wikidata knowing Las Meninas in the Prado, and Commons its file."""

    def handle(request: httpx.Request) -> httpx.Response:
        q = dict(request.url.params)
        if handler_extra and (answer := handler_extra(q)) is not None:
            return answer
        if request.url.host == "www.wikidata.org" and q.get("list") == "search":
            assert f"P195={PRADO}" in q["srsearch"] or "P170=" in q["srsearch"]
            return httpx.Response(
                200, json={"query": {"searchinfo": {"totalhits": 1}, "search": [{"title": "Q1"}]}}
            )
        if q.get("action") == "wbgetentities" and q.get("ids") == "Q1":
            entity = _claims(
                P18=["Las Meninas, by Diego Velázquez.jpg"], P195=[PRADO], P31=["Q3305213"]
            )
            return httpx.Response(200, json={"entities": {"Q1": entity}})
        if q.get("action") == "wbgetentities" and q.get("ids") == PRADO:
            labels = {"labels": {"pl": {"value": "Muzeum Prado"}}}
            return httpx.Response(200, json={"entities": {PRADO: labels}})
        if request.url.host == "commons.wikimedia.org":
            page = {
                "pageid": 77,
                "ns": 6,
                "title": "File:Las Meninas, by Diego Velázquez.jpg",
                "imageinfo": [
                    {
                        "url": "https://upload.wikimedia.org/meninas.jpg",
                        "thumburl": "https://upload.wikimedia.org/meninas-640.jpg",
                        "width": 2000,
                        "height": 2300,
                        "descriptionurl": "https://commons.wikimedia.org/wiki/File:Las_Meninas.jpg",
                        "extmetadata": {
                            "LicenseShortName": {"value": "Public domain"},
                            "Artist": {"value": "Diego Velázquez"},
                            "ObjectName": {"value": "Las Meninas"},
                            "DateTimeOriginal": {"value": "1656"},
                        },
                    }
                ],
            }
            return httpx.Response(200, json={"query": {"pages": {"77": page}}})
        return httpx.Response(404)

    return httpx.MockTransport(handle)


def test_wikidata_finds_the_works_of_a_place() -> None:
    known_places().learn(PRADO, "Muzeum Prado", "Madryt")
    with httpx.Client(transport=_wikidata()) as http:
        total, items = WikidataPlaces(http, places=(PRADO,)).search_kind("", "painting")
    assert total == 1
    [meninas] = items
    assert meninas.source == "wmc"
    assert meninas.place == PRADO
    assert meninas.held_by == "Muzeum Prado"


def test_a_place_picture_is_looked_for_once(service) -> None:
    asked: list[str] = []

    def count(q: dict[str, str]) -> None:
        asked.append(q.get("action", ""))
        return None

    places = MuseumPlaces(service.library, lambda: httpx.Client(transport=_wikidata(count)))
    assert places.picture(PRADO) == "Las Meninas, by Diego Velázquez.jpg"
    n = len(asked)
    assert places.picture(PRADO) == "Las Meninas, by Diego Velázquez.jpg"
    assert len(asked) == n
    assert commons_picture("Las Meninas.jpg", 720) == (
        "https://commons.wikimedia.org/wiki/Special:FilePath/Las_Meninas.jpg?width=720"
    )


# -- reproductions -------------------------------------------------------------------


def _lamb(**kw: Any) -> Item:
    kw.setdefault("artist", "Jan van Eyck")
    kw.setdefault("artist_bio", "ok. 1390–1441")
    kw.setdefault("medium", "Chromolithograph")
    return Item(
        id="wellcome:1",
        source="wellcome",
        source_id="1",
        kind=ItemKind.ARTWORK,
        title="The adoration of the mystic lamb",
        **kw,
    )


def test_a_chromolithograph_of_van_eyck_is_a_copy() -> None:
    assert reproduction(_lamb()) == "Chromolitografia"
    # A chromolithograph of an artist alive then is the work itself.
    assert reproduction(_lamb(artist="Jules Chéret", artist_bio="1836–1932")) == ""
    # A painting is never a copy.
    assert reproduction(_lamb(medium="Oil on panel")) == ""


def test_a_copy_is_put_where_the_original_is(service) -> None:
    library = service.library
    library.upsert(_lamb())

    def wikidata(q: dict[str, str]) -> httpx.Response | None:
        if q.get("action") == "wbsearchentities":
            hit = {"id": "Q5432", "description": "Flemish painter (c.1390-1441)"}
            return httpx.Response(200, json={"search": [hit]})
        if q.get("list") == "search":
            assert "P170=Q5432" in q["srsearch"] and "adoration" in q["srsearch"]
            return httpx.Response(200, json={"query": {"search": [{"title": "Q2"}]}})
        if q.get("ids") == "Q2":
            return httpx.Response(200, json={"entities": {"Q2": _claims(P195=[GHENT])}})
        if q.get("ids") == GHENT:
            labels = {"labels": {"pl": {"value": "Katedra św. Bawona"}}}
            return httpx.Response(200, json={"entities": {GHENT: labels}})
        return None

    places = MuseumPlaces(library, lambda: httpx.Client(transport=_wikidata(wikidata)))
    assert places.originals() == 1
    lamb = library.get("wellcome:1")
    assert lamb.place == GHENT
    assert lamb.reproduction == "Chromolitografia"
    assert lamb.held_at == GHENT
    assert lamb.held_by == "Katedra św. Bawona"
    assert library.notes(ORIGINAL_NOTE)["wellcome:1"].data == {"place": GHENT}
    # Asked once: not again the next night.
    assert places.originals() == 0


# -- the app's list ------------------------------------------------------------------


def test_the_list_has_the_catalogues_places_and_our_museums(service, monkeypatch) -> None:
    from frame_server.web import create_app

    app = create_app(service.settings)
    with TestClient(app) as client:
        library = app.state.service.library
        library.upsert(_item("rijks", 1))
        library.upsert(_item("rijks", 2, title="The Night Watch", artist="Rembrandt"))
        library.upsert(_item("aic", 3, title="Nighthawks", artist="Edward Hopper"))
        known_places().pictured(PRADO, "Las Meninas.jpg")
        known_places().learn(PRADO, "Muzeum Prado", "Madryt")
        monkeypatch.setattr(
            app.state.service.museum_places,
            "hits",
            lambda text, limit=7: [],
        )
        rows = client.get("/api/places").json()
        assert [r["key"] for r in rows[:2]] == [RIJKS, "Q239303"]
        assert rows[0]["item_id"] in ("rijks:1", "rijks:2")
        assert all(r["key"] for r in rows)
        found = client.get("/api/places", params={"q": "amster"}).json()
        assert [r["name"] for r in found] == ["Rijksmuseum"]
        # A museum with no work here yet shows Wikidata's picture.
        monkeypatch.setattr(
            app.state.service.museum_places, "picture", lambda key: "Las Meninas.jpg"
        )
        answer = client.get(f"/api/places/{PRADO}/picture").json()
        assert answer["picture"].endswith("Las_Meninas.jpg?width=720")


def test_learnt_places_survive_a_restart(service) -> None:
    known_places().learn(PRADO, "Muzeum Prado", "Madryt")
    service.library.save_places()
    learn_places(Places())
    from frame_server.library import Library

    Library(service.settings.data_dir / "library.db")
    assert known_places().name(PRADO) == "Muzeum Prado"


def test_a_museum_named_and_found_on_wikidata_is_one_row(service, monkeypatch) -> None:
    """The catalogue's "Prado" (its works only name it) and Wikidata's
    Prado typed: one row, Wikidata's key, the catalogue's work."""
    from frame_server.museum_places import PlaceHit
    from frame_server.web import create_app

    app = create_app(service.settings)
    with TestClient(app) as client:
        library = app.state.service.library
        library.upsert(_item("wmc", 5, title="The Garden of Earthly Delights", holder="Prado"))
        assert library.get("wmc:5").held_at == "name:prado"
        monkeypatch.setattr(
            app.state.service.museum_places,
            "hits",
            lambda text, limit=7: [PlaceHit(key=PRADO, name="Prado")],
        )
        rows = client.get("/api/places", params={"q": "prado"}).json()
        assert [(r["key"], r["name"], r["item_id"]) for r in rows] == [(PRADO, "Prado", "wmc:5")]
        # Learnt: the works count for it, and the search asks for it.
        assert library.get("wmc:5").held_at == PRADO
        assert [r["key"] for r in client.get("/api/places").json()][:1] == [PRADO]


def test_a_slow_wikidata_does_not_hold_the_list(service, monkeypatch) -> None:
    """Wikidata answered in 3-13 s on an evening and "Muzeum" waited so at
    every letter (2026-11-25): it waits a moment at most, the answer that
    comes later is there for the next question."""
    import threading
    import time

    from frame_server.museum_places import PlaceHit
    from frame_server.web import create_app, discover_api

    app = create_app(service.settings)
    with TestClient(app) as client:
        go = threading.Event()
        asked: list[str] = []

        def slow(text: str, limit: int = 7) -> list[PlaceHit]:
            asked.append(text)
            go.wait(5)
            return [PlaceHit(key=PRADO, name="Muzeum Prado")]

        monkeypatch.setattr(app.state.service.museum_places, "hits", slow)
        monkeypatch.setattr(discover_api, "PLACE_SEARCH_WAIT", 0.1)
        started = time.monotonic()
        first = client.get("/api/places", params={"q": "prado"}).json()
        assert time.monotonic() - started < 2
        assert PRADO not in [r["key"] for r in first]
        go.set()
        for _ in range(50):
            rows = client.get("/api/places", params={"q": "prado"}).json()
            if PRADO in [r["key"] for r in rows]:
                break
            time.sleep(0.05)
        assert PRADO in [r["key"] for r in rows]
        assert asked == ["prado"]  # asked once, kept


def test_a_town_on_the_list_asks_no_wikidata(service, monkeypatch) -> None:
    """Mateusz 2026-11-25: "Po co pytamy wikidate o muzea zamiast znaleźć
    wpisywane miasto w ramach istniejącej listy muzeów?" """
    from frame_server.web import create_app

    app = create_app(service.settings)
    with TestClient(app) as client:
        app.state.service.library.upsert(_item("aic", 3, title="Nighthawks"))
        asked: list[str] = []
        monkeypatch.setattr(
            app.state.service.museum_places,
            "hits",
            lambda text, limit=7: asked.append(text) or [],
        )
        rows = client.get("/api/places", params={"q": "chicago"}).json()
        assert [r["key"] for r in rows] == ["Q239303"]
        assert asked == []
        client.get("/api/places", params={"q": "lyon"})
        assert asked == ["lyon"]  # not on the list: Wikidata


def test_the_draws_take_a_period_s_paintings_through_wikidata(monkeypatch) -> None:
    """The 1600s came one work a batch from the museums (2026-12-01): Wikidata
    gives a period's paintings, from Commons, held where the app knows."""
    import random

    from frame_server.library import wikidata_draws
    from frame_server.library.museums import Discovery
    from frame_server.library.wikidata_draws import WikidataDraws

    known_places().learn(PRADO, "Muzeum Prado", "Madryt")
    listed = {"painting": [("Q1", 1656), ("Q2", 1850)], "poster": [("Q3", 1896)]}
    monkeypatch.setattr(wikidata_draws, "shipped", lambda: listed)
    with httpx.Client(transport=_wikidata()) as http:
        draws = WikidataDraws(http)
        spec = Discovery(kind="painting", year_from=1600, year_to=1699)
        [meninas] = list(draws.random_draw(spec, random.Random(0)))
        assert meninas.source == "wmc" and meninas.work_qid == "Q1"
        assert meninas.place == PRADO and meninas.classification == "Painting"
        assert list(draws.random_draw(Discovery(kind="print"), random.Random(0))) == []
    assert wikidata_draws.KEY == "wdd"


def test_the_period_queries_cover_every_decade() -> None:
    from frame_server.library.wikidata_draws import FIRST_DECADE, LAST_DECADE, queries

    asked = list(queries())
    paintings = [q for kind, q in asked if kind == "painting"]
    assert len(paintings) == (LAST_DECADE - FIRST_DECADE) // 10 + 2
    assert any("?y >= 1500 && ?y < 1510" in q for q in paintings)
    assert [kind for kind, _ in asked][-1] == "poster"
