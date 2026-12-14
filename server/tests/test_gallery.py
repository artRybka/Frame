"""Galeria: each person's works one after another, from their hearts, works
like them and a few new ones; the works given out lately not again."""

from __future__ import annotations

import random
import threading
import time
from datetime import date
from pathlib import Path

from conftest import jpeg_bytes
from fastapi.testclient import TestClient

from frame_server import gallery, gallery_looks
from frame_server.config import Settings
from frame_server.library import ItemKind
from frame_server.web import create_app

OWNER = {"Authorization": "Bearer secret"}
DAY = date(2026, 11, 23)


def _app(tmp_path: Path):
    settings = Settings(
        data_dir=tmp_path,
        seed_library=False,
        scheduler=False,
        public_host="127.0.0.1",
        api_token="secret",
    )
    return create_app(settings)


def _works(svc, artist: str, n: int) -> list[str]:
    return [
        svc.importer.add_upload(
            jpeg_bytes((10 * i % 255, 40 * len(artist) % 255, 90)),
            kind=ItemKind.ARTWORK,
            title=f"{artist} {i}",
            artist=artist,
        ).id
        for i in range(n)
    ]


def test_hearts_and_their_look_alikes_come_first_and_nothing_twice(tmp_path: Path) -> None:
    app = _app(tmp_path)
    svc = app.state.service
    with TestClient(app):
        liked = _works(svc, "Ala Malarka", 3)
        alike = _works(svc, "Ola Rytowniczka", 4)
        _works(svc, "Ela Inna", 30)
        for i in liked:
            svc.library.set_favorite("owner", i, True)
        near = {i: alike for i in liked}
        lib = svc.library
        got = gallery.next_works(
            lib, "owner", 8, lambda i, n: near.get(i, []), day=DAY, rng=random.Random(1)
        )
        ids = [i.id for i in got]
        assert len(ids) == 8 and len(set(ids)) == 8
        # Hearts and look-alikes far more than their share of the catalogue.
        assert len([i for i in ids if i in liked or i in alike]) >= 4
        again = gallery.next_works(
            lib, "owner", 8, lambda i, n: near.get(i, []), day=DAY, rng=random.Random(2)
        )
        assert not set(ids) & {i.id for i in again}


def test_a_round_starts_again_when_everything_was_shown(tmp_path: Path) -> None:
    app = _app(tmp_path)
    svc = app.state.service
    with TestClient(app):
        _works(svc, "Ala Malarka", 2)
        _works(svc, "Ola Rytowniczka", 2)
        lib = svc.library
        first = gallery.next_works(lib, "owner", 4, lambda i, n: [], day=DAY)
        assert len(first) == 4
        second = gallery.next_works(lib, "owner", 4, lambda i, n: [], day=DAY)
        assert len(second) == 4  # the round began again


def test_good_works_are_kept_while_works_join_the_catalogue(tmp_path: Path, monkeypatch) -> None:
    """Galeria's good works are one query of the whole catalogue. It ran
    again after every work that joined, and the NAS's Galeria answered in
    5.5 s (2026-11-30): the kept ones are given out as they are, newer ones
    worked out behind them once they are old, and the last ones are there
    after a restart."""
    app = _app(tmp_path)
    svc = app.state.service
    with TestClient(app):
        lib = svc.library
        first = set(_works(svc, "Ala Malarka", 3))
        asked: list[str] = []  # the threads that worked the good works out
        query = lib.query

        def counted(rules, *args, **kwargs):
            if kwargs.get("sort") == "good" and not rules.artists:
                asked.append(threading.current_thread().name)
            return query(rules, *args, **kwargs)

        monkeypatch.setattr(lib, "query", counted)
        here = threading.current_thread().name
        assert set(gallery._good_works(lib, "owner", DAY)) == first
        assert asked == [here]
        new = set(_works(svc, "Ola Rytowniczka", 2))
        assert set(gallery._good_works(lib, "owner", DAY)) == first  # as kept
        assert asked == [here]

        monkeypatch.setattr(gallery, "GOOD_FOR", 0.0)  # old now
        assert set(gallery._good_works(lib, "owner", DAY)) == first  # at once, as kept
        _until(lambda: set(gallery._good_works(lib, "owner", DAY)) == first | new)
        assert asked == [here, "gallery-good"]  # worked out behind it
        gallery._good_works(lib, "owner", DAY)  # the catalogue as it was: not again
        assert asked == [here, "gallery-good"]

        # After a restart: what the library kept at once, newer ones behind.
        del gallery._good[lib]
        assert set(gallery._good_works(lib, "owner", DAY)) == first | new
        _until(lambda: len(asked) == 3)
        assert asked[-1] == "gallery-good"
        _until(lambda: not gallery._good[lib]["owner"].making)


def test_a_hearted_works_look_alikes_are_kept(tmp_path: Path, monkeypatch) -> None:
    """A work's look-alikes are a pass over every work's numbers, and Galeria
    asked six for every batch: all of its 8-10 s on the NAS (2026-12-01).
    Each work's are given out as kept, looked for again behind the batch
    once old, and there after a restart; the hearted works not asked yet
    are asked behind the batch too."""
    app = _app(tmp_path)
    svc = app.state.service
    with TestClient(app):
        lib = svc.library
        liked = _works(svc, "Ala Malarka", 8)
        alike = _works(svc, "Ola Rytowniczka", 4)
        newer = _works(svc, "Ela Inna", 2)
        near = {i: alike for i in liked}
        asked: list[tuple[str, str]] = []  # the work, and the thread that asked

        def neighbours(item_id: str, limit: int) -> list[str]:
            asked.append((item_id, threading.current_thread().name))
            return list(near.get(item_id, []))

        def settled() -> bool:
            with gallery._near_lock:
                return not gallery._near[lib].asking

        here = threading.current_thread().name
        seeds = liked[:6]
        assert gallery._look_alikes(lib, seeds, neighbours, liked) == alike * 6
        assert [a for a in asked if a[1] == here] == [(i, here) for i in seeds]
        # The two not asked yet: behind the batch.
        _until(lambda: {i for i, name in asked if name == "gallery-near"} == set(liked[6:]))
        _until(settled)
        assert len(asked) == 8

        near = {i: newer for i in liked}
        assert gallery._look_alikes(lib, liked[2:], neighbours, liked) == alike * 6  # as kept
        assert len(asked) == 8

        monkeypatch.setattr(gallery, "NEAR_FOR", 0.0)  # old now
        assert gallery._look_alikes(lib, seeds, neighbours, liked) == alike * 6  # at once
        _until(lambda: len(asked) == 14)
        _until(settled)
        assert {name for _, name in asked[8:]} == {"gallery-near"}  # behind it
        monkeypatch.setattr(gallery, "NEAR_FOR", 3600.0)
        assert gallery._look_alikes(lib, seeds, neighbours, liked) == newer * 6

        # After a restart: what the library kept.
        del gallery._near[lib]
        assert gallery._look_alikes(lib, seeds, neighbours, liked) == newer * 6
        assert gallery._look_alikes(lib, liked[6:], neighbours, liked) == alike * 2
        assert len(asked) == 14

        # None found (no numbers yet, far from every work) is kept too, a
        # shorter while: a pass each time for nothing otherwise.
        other = _works(svc, "Iza Nowa", 1)
        near = {}
        assert gallery._look_alikes(lib, other, neighbours) == []
        near = {other[0]: alike}
        assert gallery._look_alikes(lib, other, neighbours) == []
        assert asked[14:] == [(other[0], here)]
        monkeypatch.setattr(gallery, "NEAR_NONE_FOR", 0.0)
        assert gallery._look_alikes(lib, other, neighbours) == []  # at once, as kept
        _until(lambda: asked[15:] == [(other[0], "gallery-near")])
        _until(settled)
        assert gallery._look_alikes(lib, other, neighbours) == alike


def _until(done, timeout: float = 5.0) -> None:
    end = time.monotonic() + timeout
    while not done():
        assert time.monotonic() < end, "not in time"
        time.sleep(0.01)


def test_the_endpoint_gives_light_works(tmp_path: Path) -> None:
    app = _app(tmp_path)
    svc = app.state.service
    with TestClient(app) as client:
        _works(svc, "Ala Malarka", 5)
        got = client.get("/api/gallery?count=3", headers=OWNER)
        assert got.status_code == 200, got.text
        assert len(got.json()) == 3
        assert client.get("/api/gallery").status_code == 401


def test_no_more_than_two_of_one_artist_while_there_are_others(tmp_path: Path) -> None:
    app = _app(tmp_path)
    svc = app.state.service
    with TestClient(app):
        for n in range(6):
            _works(svc, f"Artysta {n}", 4)
        got = gallery.next_works(svc.library, "owner", 10, lambda i, n: [], day=DAY)
        assert len(got) == 10
        counts: dict[str, int] = {}
        for item in got:
            counts[item.artist] = counts.get(item.artist, 0) + 1
        assert max(counts.values()) <= gallery.SAME_ARTIST


def test_a_hearted_work_comes_only_as_a_heart(tmp_path: Path, monkeypatch) -> None:
    """Works he likes that look like other works he likes are not drawn as
    their look-alikes, nor as their artist's other works or good ones
    (Mateusz 2026-11-25)."""
    app = _app(tmp_path)
    svc = app.state.service
    with TestClient(app):
        liked = _works(svc, "Ala Malarka", 4)
        others = _works(svc, "Ala Malarka", 2)
        for name in ("Ola Rytowniczka", "Ela Inna", "Iza Rzeźbiarka", "Ewa Graficzka"):
            others += _works(svc, name, 3)
        for i in liked:
            svc.library.set_favorite("owner", i, True)
        # Each hearted work's look-alikes: the other hearted ones first.
        near = {i: [j for j in liked if j != i] + others for i in liked}
        # No heart drawn as a heart: whatever comes is from the other pools.
        monkeypatch.setattr(gallery, "WEIGHTS", {**gallery.WEIGHTS, "heart": 0.0})
        got = gallery.next_works(
            svc.library, "owner", 6, lambda i, n: near.get(i, []), day=DAY, rng=random.Random(3)
        )
        ids = [i.id for i in got]
        assert ids and not set(ids) & set(liked)
        assert set(ids) <= set(others)


def test_the_joke_is_the_owners_and_everyone_reads_it(tmp_path: Path) -> None:
    app = _app(tmp_path)
    with TestClient(app) as client:
        assert client.get("/api/gallery/joke", headers=OWNER).json() == {"on": False, "after": 30}
        put = client.put("/api/gallery/joke", json={"on": True, "after": 12}, headers=OWNER)
        assert put.status_code == 200, put.text
        invite = client.post(
            "/api/users/invites", json={"name": "Paulina", "role": "guest"}, headers=OWNER
        )
        assert invite.status_code == 200, invite.text
        joined = client.post(
            "/api/join", json={"code": invite.json()["code"], "device": "iPhone Pauliny"}
        )
        member = {"Authorization": f"Bearer {joined.json()['token']}"}
        assert client.get("/api/gallery/joke", headers=member).json() == {"on": True, "after": 12}
        no = client.put("/api/gallery/joke", json={"on": False, "after": 12}, headers=member)
        assert no.status_code == 403
        bad = client.put("/api/gallery/joke", json={"on": True, "after": 0}, headers=OWNER)
        assert bad.status_code == 422
    # Kept over a start of the server.
    with TestClient(_app(tmp_path)) as client:
        assert client.get("/api/gallery/joke", headers=OWNER).json() == {"on": True, "after": 12}


def test_only_works_high_enough_for_the_screen_come(tmp_path: Path) -> None:
    """Galeria gives a work only when its picture is at least
    ``LEAST_HEIGHT`` px high on the phone's screen (Mateusz 2026-11-29:
    "1200 px"); one of unknown size is measured first and comes later."""
    from frame_server.library import Item

    app = _app(tmp_path)
    svc = app.state.service
    with TestClient(app):
        lib = svc.library
        works = {
            "wmc:high": (3000, 2000),  # landscape, 2000 px high
            "wmc:wide": (4000, 1000),  # long side 4000, only 1000 px high
            "wmc:narrow": (520, 3000),  # a scroll: as wide as the screen
            "wmc:tall": (900, 3000),  # 900 / 0.46 = 1956 px along the screen
            "met:unknown": (600, 800),  # the Met's thumbnail, no size said
        }
        for n, (key, (w, h)) in enumerate(works.items()):
            source, _, sid = key.partition(":")
            lib.upsert(
                Item(
                    id=key,
                    source=source,
                    source_id=sid,
                    title=f"Dzieło {n}",
                    artist=f"A {n}",
                    width=w,
                    height=h,
                )
            )
            lib.set_favorite("owner", key, True)
        asked: list[str] = []
        got = gallery.next_works(
            lib,
            "owner",
            10,
            lambda i, n: [],
            day=DAY,
            sizes=svc.images.shown_size,
            measure=lambda items: asked.extend(i.id for i in items),
        )
        assert {i.id for i in got} == {"wmc:high", "wmc:tall"}
        assert asked == ["met:unknown"]


def test_screen_height_reads_the_cut_work() -> None:
    from frame_server.library import Item
    from frame_server.library.models import Cut

    item = Item(id="wmc:1", source="wmc", source_id="1")
    assert gallery.screen_height(item, (4000, 1000)) == 1000
    assert gallery.screen_height(item, (1320, 4000)) == 2868
    # The work is the middle half of the photograph (a frame around it).
    quad = [(0.25, 0.25), (0.75, 0.25), (0.75, 0.75), (0.25, 0.75)]
    cut = item.model_copy(update={"cut": Cut(work=quad, aspect=1.0)})
    assert gallery.screen_height(cut, (3000, 3000)) == 1500


def test_the_measurer_fetches_each_work_once_in_the_background() -> None:
    import threading

    from frame_server.library import Item

    done = threading.Event()
    fetched: list[str] = []

    def fetch(item: Item) -> None:
        fetched.append(item.id)
        if item.id == "met:2":
            done.set()

    one = Item(id="met:1", source="met", source_id="1")
    two = Item(id="met:2", source="met", source_id="2")
    measure = gallery.Measurer(fetch)
    measure.ask([one, one, two])
    assert done.wait(5)
    assert fetched == ["met:1", "met:2"]


def test_the_pools_shares() -> None:
    """Mateusz 2026-12-01: hearts 5%; artists 10%, look-alikes of the works
    looked at long 30%, good works 20%; look-alikes of hearts 35%."""
    w = gallery.WEIGHTS
    total = sum(w.values())
    shares = {k: round(v / total, 3) for k, v in w.items()}
    assert shares == {"near": 0.35, "watched": 0.3, "artist": 0.1, "heart": 0.05, "good": 0.2}


def test_a_look_is_scored_against_the_persons_pace() -> None:
    usual = 4000.0

    def score(**kw) -> int:
        return gallery_looks.score(gallery_looks.Look(id="x", **kw), usual)

    assert score(ms=3000) == 0
    assert score(ms=9000) == 1
    assert score(ms=17000) == 2
    assert score(ms=3000, whole=True) == 2
    assert score(ms=3000, card=True) == 3
    assert score(ms=59000, whole=True, card=True, back=True) == 5
    assert score(ms=1000) == -1  # a single quick pass
    assert score(ms=300, fast=True) == 0  # a quick run: no look at all
    assert score(ms=1000, picked=True) == 1


def test_the_pace_is_the_persons_own_median() -> None:
    def kept(ms: int, fast: bool = False) -> gallery_looks.Kept:
        return gallery_looks.Kept(id="x", ms=ms, score=0, at=0.0, fast=fast)

    assert gallery_looks.pace([kept(9000)] * 5) == gallery_looks.PACE_GUESS_MS
    many = [kept(3000)] * 30 + [kept(100, fast=True)] * 30
    assert gallery_looks.pace(many) == 3000


def _wait_kept(lib, works: list[str]) -> None:
    for _ in range(200):
        with gallery._near_lock:
            found = gallery._kept_near(lib)
            if all(w in found.found for w in works) and not found.asking:
                return
        time.sleep(0.02)
    raise AssertionError(f"look-alikes of {works} not kept")


def test_works_looked_at_long_bring_their_look_alikes(tmp_path: Path, monkeypatch) -> None:
    app = _app(tmp_path)
    svc = app.state.service
    with TestClient(app) as client:
        lib = svc.library
        watched = _works(svc, "Ala Malarka", 1)[0]
        alike = []
        for name in ("Ola Rytowniczka", "Ela Inna", "Iza Rzeźbiarka"):
            alike += _works(svc, name, 2)
        _works(svc, "Ewa Graficzka", 20)
        near = {watched: alike}
        looked = client.post(
            "/api/gallery/looks", json=[{"id": watched, "ms": 5000, "whole": True}], headers=OWNER
        )
        assert looked.status_code == 204, looked.text
        [k] = gallery_looks.kept(lib, "owner")
        assert (k.id, k.score) == (watched, 2)
        # Its look-alikes are looked for behind the first batch…
        gallery.next_works(lib, "owner", 2, lambda i, n: near.get(i, []), day=DAY)
        _wait_kept(lib, [watched])
        # … and come from the next one, as "watched".
        monkeypatch.setattr(
            gallery, "WEIGHTS", {k: (1.0 if k == "watched" else 0.0) for k in gallery.WEIGHTS}
        )
        got = gallery.next_works(lib, "owner", 3, lambda i, n: near.get(i, []), day=DAY)
        ids = [i.id for i in got]
        assert ids and set(ids) <= set(alike)
        came = gallery_looks.given_from(lib, "owner")
        assert all(came[i] == "watched" for i in ids)
        # A later look notes the pool its work came from.
        gallery_looks.note(lib, "owner", [gallery_looks.Look(id=ids[0], ms=100)])
        assert gallery_looks.kept(lib, "owner")[-1].pool == "watched"


def test_the_alike_ask_gives_look_alikes_not_like_two_passes(tmp_path: Path) -> None:
    """Card B: two like a work held whole come a few works further on; what
    looks like two works passed over quickly does not come."""
    app = _app(tmp_path)
    svc = app.state.service
    with TestClient(app) as client:
        lib = svc.library
        held = _works(svc, "Ala Malarka", 1)[0]
        dull = _works(svc, "Ola Rytowniczka", 1)[0]
        good = _works(svc, "Ela Inna", 1)[0]
        passes = _works(svc, "Iza Rzeźbiarka", 2)
        near = {held: [dull, good], passes[0]: [dull], passes[1]: [dull]}
        gallery_looks.note(lib, "owner", [gallery_looks.Look(id=p, ms=200) for p in passes])
        assert [k.score for k in gallery_looks.kept(lib, "owner")] == [-1, -1]
        gallery.next_works(lib, "owner", 1, lambda i, n: near.get(i, []), day=DAY)
        _wait_kept(lib, passes)
        got = gallery.next_works(lib, "owner", 2, lambda i, n: near.get(i, []), day=DAY, like=held)
        assert [i.id for i in got] == [good]
        assert good in lib.get_state(gallery.seen_key("owner"), [])
        # The endpoint answers (SigLIP is off here: nothing like it).
        answer = client.get("/api/gallery/alike", params={"id": held}, headers=OWNER)
        assert answer.status_code == 200, answer.text
        assert answer.json() == []


def test_the_owner_sees_how_each_pools_works_were_looked_at(tmp_path: Path) -> None:
    app = _app(tmp_path)
    svc = app.state.service
    with TestClient(app) as client:
        lib = svc.library
        lib.keep_state(gallery_looks.from_key("owner"), [["a", "watched"], ["b", "good"]])
        looks = [{"id": "a", "ms": 20000, "card": True}, {"id": "b", "ms": 300}]
        assert client.post("/api/gallery/looks", json=looks, headers=OWNER).status_code == 204
        too_many = [{"id": "a", "ms": 1}] * (gallery_looks.SENT_MOST + 1)
        assert client.post("/api/gallery/looks", json=too_many, headers=OWNER).status_code == 422
        summary = client.get("/api/gallery/looks/summary", headers=OWNER).json()
        by = {row["pool"]: row for row in summary}
        assert by["watched"]["held_whole"] == 1.0 and by["good"]["passed"] == 1.0


def test_the_hints_are_the_owners_switch_and_everyone_reads_it(tmp_path: Path) -> None:
    app = _app(tmp_path)
    with TestClient(app) as client:
        assert client.get("/api/gallery/hints", headers=OWNER).json() == {"on": False}
        put = client.put("/api/gallery/hints", json={"on": True}, headers=OWNER)
        assert put.status_code == 200, put.text
        invite = client.post(
            "/api/users/invites", json={"name": "Paulina", "role": "guest"}, headers=OWNER
        )
        joined = client.post(
            "/api/join", json={"code": invite.json()["code"], "device": "iPhone Pauliny"}
        )
        member = {"Authorization": f"Bearer {joined.json()['token']}"}
        assert client.get("/api/gallery/hints", headers=member).json() == {"on": True}
        no = client.put("/api/gallery/hints", json={"on": False}, headers=member)
        assert no.status_code == 403
    with TestClient(_app(tmp_path)) as client:
        assert client.get("/api/gallery/hints", headers=OWNER).json() == {"on": True}


def test_the_grids_pace_is_the_owners_and_everyone_reads_it(tmp_path: Path) -> None:
    app = _app(tmp_path)
    with TestClient(app) as client:
        assert client.get("/api/gallery/pace", headers=OWNER).json() == {"pace": 2.0}
        put = client.put("/api/gallery/pace", json={"pace": 3.5}, headers=OWNER)
        assert put.status_code == 200, put.text
        # Never quicker than the marks as they were, never past "never".
        assert client.put("/api/gallery/pace", json={"pace": 0.6}, headers=OWNER).status_code == 422
        assert client.put("/api/gallery/pace", json={"pace": 5}, headers=OWNER).status_code == 422
        invite = client.post(
            "/api/users/invites", json={"name": "Paulina", "role": "guest"}, headers=OWNER
        )
        joined = client.post(
            "/api/join", json={"code": invite.json()["code"], "device": "iPhone Pauliny"}
        )
        member = {"Authorization": f"Bearer {joined.json()['token']}"}
        assert client.get("/api/gallery/pace", headers=member).json() == {"pace": 3.5}
        no = client.put("/api/gallery/pace", json={"pace": 1}, headers=member)
        assert no.status_code == 403
    with TestClient(_app(tmp_path)) as client:
        assert client.get("/api/gallery/pace", headers=OWNER).json() == {"pace": 3.5}
