"""Szukaj by a work's title (Mateusz 2026-11-13: "trzeba jeszcze ogarnąć
szukanie po tytule dzieła"): the titles among the suggestions, and a title
asked finds the works with it in their title, also by their Polish one."""

from __future__ import annotations

import hashlib
import json

from fastapi.testclient import TestClient

from frame_server.library import Item, ItemKind
from frame_server.library.models import Note, PlaylistRules
from frame_server.service import FrameService


def _work(service: FrameService, n: int, title: str, **fields: object) -> Item:
    return service.library.upsert(
        Item(
            id=f"aic:{n}",
            source="aic",
            source_id=str(n),
            title=title,
            artist=str(fields.pop("artist", "Vincent van Gogh")),
            kind=ItemKind.ARTWORK,
            **fields,  # type: ignore[arg-type]
        )
    )


def test_a_title_is_suggested_and_found_by_itself(service: FrameService) -> None:
    from frame_server.web import create_app

    night = _work(service, 1, "The Starry Night")
    _work(service, 2, "Starry Night over the Rhône")
    _work(service, 3, "Café Terrace", description="Painted under a starry night sky.")
    _work(service, 4, "Słoneczniki", artist="Claude Monet")
    service.library.save_note(
        Note(
            item_id=night.id,
            kind="pl_text",
            model="m",
            prompt_version="x",
            source_hash="h",
            data={"title": "Gwiaździsta noc"},
        )
    )
    library = service.library

    # Only the works with it in their title, not those that mention it.
    found = library.query(PlaylistRules(title="starry night"))[1]
    assert {i.id for i in found} == {"aic:1", "aic:2"}
    # Words aren't looked for in the museum's description (Mateusz
    # 2026-11-13): a sky "under a starry night" is no Starry Night.
    words = library.query(PlaylistRules(query='"starry night"'))[1]
    assert {i.id for i in words} == {"aic:1", "aic:2"}
    # By its Polish title, and with other choices.
    assert [i.id for i in library.query(PlaylistRules(title="Gwiaździsta noc"))[1]] == ["aic:1"]
    assert library.query(PlaylistRules(title="starry night", artists=["Claude Monet"]))[0] == 0

    app = create_app(service.settings)
    app.state.service = service
    with TestClient(app) as client:
        hits = client.get("/api/terms", params={"q": "starry night"}).json()
        titles = [h for h in hits if h["kind"] == "title"]
        assert [h["name"] for h in titles] == ["The Starry Night", "Starry Night over the Rhône"]
        assert titles[0]["exact"] and titles[0]["item"] == "aic:1"
        assert titles[1]["exact"]  # the title starts with the two words
        assert titles[0]["detail"]  # the artist
        polish = client.get("/api/terms", params={"q": "gwiaździsta noc"}).json()
        assert [(h["name"], h["exact"]) for h in polish if h["kind"] == "title"] == [
            ("Gwiaździsta noc", True)
        ]
        partly = client.get("/api/terms", params={"q": "słoneczn"}).json()
        assert [(h["name"], h["exact"]) for h in partly if h["kind"] == "title"] == [
            ("Słoneczniki", False)
        ]
        page = client.get("/api/library/items", params={"title": "Gwiaździsta noc"}).json()
        assert [i["id"] for i in page["items"]] == ["aic:1"]


def test_searches_without_a_title_keep_their_keys() -> None:
    """Works remember the museum searches that found them by this key."""
    rules = PlaylistRules(query="morze", artists=["Monet"])
    asked = ["morze", ["Monet"], [], [], None, None]
    text = json.dumps(asked, ensure_ascii=False)
    assert rules.search_key() == "s:" + hashlib.sha1(text.encode()).hexdigest()[:16]
    assert PlaylistRules(query="morze", title="Fala").search_key() != rules.search_key()
    assert PlaylistRules(title="Fala").search_key()
    assert not PlaylistRules(title="Fala").is_empty()


def test_an_artists_title_is_found_in_other_languages_by_what_the_work_shows(
    service: FrameService,
) -> None:
    """Mateusz 2026-11-20: Cézanne's "Baigneuses" (c. 1870) was not on his
    "Paul Cezanne · Bathers": its title is French only. With an artist
    asked, a work whose keywords hold the title whole fits too; without
    one a title stays a title."""
    cezanne = "Paul Cézanne"
    _work(service, 1, "The Bathers", artist=cezanne, keywords=["bathers", "trees"])
    _work(service, 2, "Baigneuses", artist=cezanne, keywords=["bathers", "night sky"])
    _work(service, 3, "Mont Sainte-Victoire", artist=cezanne, keywords=["mountain"])
    # A bather among other things is no "Bathers": the keyword is whole.
    _work(service, 4, "Le Lac", artist=cezanne, keywords=["bathers on the shore"])
    _work(service, 5, "Baigneuses", artist="Pierre-Auguste Renoir", keywords=["bathers"])
    library = service.library

    found = library.query(PlaylistRules(title="Bathers", artists=["Paul Cezanne"]))[1]
    assert {i.id for i in found} == {"aic:1", "aic:2"}
    alone = library.query(PlaylistRules(title="Bathers"))[1]
    assert {i.id for i in alone} == {"aic:1"}


def test_polish_titles_read_again_behind_the_ones_read_before(service: FrameService) -> None:
    """Only the first read is waited for: past their time the titles read
    before are given and read again in a thread (a summary asks for them
    on the event loop too; 2026-11-28 a read there held the server 51 s)."""
    import time

    from frame_server.library import repo

    def pl(item: Item, title: str) -> None:
        service.library.save_note(
            Note(
                item_id=item.id,
                kind="pl_text",
                model="m",
                prompt_version="x",
                source_hash="h",
                data={"title": title},
            )
        )

    night = _work(service, 1, "The Starry Night")
    pl(night, "Gwiaździsta noc")
    assert service.library.polish_titles()[night.id][0] == "Gwiaździsta noc"
    sunflowers = _work(service, 2, "Sunflowers")
    pl(sunflowers, "Słoneczniki")
    kept = service.library._polish_titles
    assert kept is not None
    service.library._polish_titles = (kept[0] - repo.POLISH_TITLES_FRESH - 1, kept[1])
    assert sunflowers.id not in service.library.polish_titles()
    for _ in range(200):
        if sunflowers.id in service.library.polish_titles():
            break
        time.sleep(0.01)
    assert service.library.polish_titles()[sunflowers.id][0] == "Słoneczniki"
