"""Szukaj's "Nowe w katalogu" (Mateusz 2026-12-02: "gdy wpiszę w pasku
szukaj »katalog« - to pojawi się wyszukiwanie ułożone chronologicznie od
najnowszych"): the owner's suggestion, its works the latest added first,
whatever else is asked with them."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta
from pathlib import Path

from conftest import jpeg_bytes
from fastapi.testclient import TestClient

from frame_server.config import Settings
from frame_server.library import ItemKind
from frame_server.library.models import MINE_NEW, PlaylistRules
from frame_server.library.repo import sort_items
from frame_server.web import create_app
from frame_server.web.discover_api import NEW_WORDS, asks_new

OWNER = {"Authorization": "Bearer secret"}


def _app(tmp_path: Path):
    settings = Settings(
        data_dir=tmp_path,
        seed_library=False,
        scheduler=False,
        public_host="127.0.0.1",
        api_token="secret",
    )
    return create_app(settings)


def test_the_app_knows_the_same_words() -> None:
    """The app shows the suggestion itself at once (Mateusz 2026-12-03),
    by the same words (`TermLookup.newWords`)."""
    swift = Path(__file__).parents[2] / "ios/Frame/Views/Discover/TermSearch.swift"
    text = swift.read_text(encoding="utf-8")
    listed = text.split("static let newWords = [", 1)[1].split("]", 1)[0]
    assert tuple(w.strip().strip('"') for w in listed.split(",") if w.strip()) == NEW_WORDS


def test_the_words_that_ask_for_it() -> None:
    for words in ("katalog", "Kat", "nowe", "nowe w katalogu", "ostatnio dodane", "Nowości", "dod"):
        assert asks_new(words), words
    for words in ("ka", "w", "do", "nowy jork", "monet", "katarzyna", "", "dom"):
        assert not asks_new(words), words


def test_the_latest_added_first_and_the_owners_suggestion(tmp_path: Path) -> None:
    app = _app(tmp_path)
    svc = app.state.service
    now = datetime.now(UTC)
    ids = []
    for n, (title, days) in enumerate(
        [("Stary pejzaż", 9), ("Nowy pejzaż", 0), ("Wczorajszy portret", 1)]
    ):
        added = svc.importer.add_upload(
            jpeg_bytes((40 * n + 20, 80, 120)), kind=ItemKind.OWN, title=title, artist="Ala"
        )
        at = (now - timedelta(days=days, minutes=n)).isoformat(timespec="seconds")
        svc.library.update(added.id, added_at=at)
        ids.append(added.id)
    old, new, yesterday = ids

    with TestClient(app) as client:
        found = client.get(
            "/api/library/items", params={"term": MINE_NEW, "sort": "suitability"}, headers=OWNER
        ).json()
        assert [i["id"] for i in found["items"]] == [new, yesterday, old]
        # With words too: still by when each came.
        found = client.get(
            "/api/library/items",
            params={"term": MINE_NEW, "q": "pejzaż", "sort": "suitability"},
            headers=OWNER,
        ).json()
        assert [i["id"] for i in found["items"]] == [new, old]

        hits = client.get("/api/terms", params={"q": "katalog"}, headers=OWNER).json()
        first = hits[0]
        assert first["kind"] == "mine" and first["key"] == MINE_NEW
        assert first["name"] == "Nowe w katalogu" and first["count"] == 1  # today's
        monet = client.get("/api/terms", params={"q": "pejzaż"}, headers=OWNER).json()
        assert all(h["key"] != MINE_NEW for h in monet)

        invite = client.post("/api/users/invites", json={"name": "P"}, headers=OWNER).json()
        token = client.post("/api/join", json={"code": invite["code"], "device": "iPhone"}).json()
        theirs = {"Authorization": f"Bearer {token['token']}"}
        hits = client.get("/api/terms", params={"q": "katalog"}, headers=theirs).json()
        assert all(h["key"] != MINE_NEW for h in hits)


def test_pages_from_the_last_days_are_the_whole_lists(tmp_path: Path) -> None:
    """Mateusz 2026-12-04: "Może trzeba je wczytywać partiami? Na start
    tylko ostatnie dni": a page is looked for among the last days, the
    window widened until it holds the page, in the whole list's order."""
    app = _app(tmp_path)
    svc = app.state.service
    now = datetime.now(UTC)
    for n, days in enumerate([0, 0, 1, 2, 5, 9, 20, 40, 100, 400, 700]):
        added = svc.importer.add_upload(
            jpeg_bytes((20 * n + 10, 60, 140)), kind=ItemKind.OWN, title=f"Dzieło {n}", artist="Ala"
        )
        at = (now - timedelta(days=days, minutes=n)).isoformat(timespec="seconds")
        svc.library.update(added.id, added_at=at)
    rules = PlaylistRules(terms=[MINE_NEW])
    whole = [i.id for i in sort_items(svc.library.all_items(), "recent", 0)]
    paged: list[str] = []
    for offset in range(0, 12, 3):
        total, items = svc.library.query(rules, sort="recent", offset=offset, limit=3, paged=True)
        assert total >= len(whole)  # at most: the app asks until a page brings nothing
        paged += [i.id for i in items]
    assert paged == whole
    since = (now - timedelta(days=1, hours=12)).isoformat(timespec="seconds")
    assert [i.id for i in svc.library.newest(rules, since)] == whole[:3]
