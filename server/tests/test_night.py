"""The night queue: heavy work at night, one task at a time, waiting while
the app is in use (night.py)."""

from __future__ import annotations

import os
import threading
import time
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

import pytest
from test_pools import _wait, museums  # noqa: F401  (fixture)

from frame_server import night
from frame_server.night import CATALOGUE_FOR, DONE_KEY, LEFT_KEY, Night, NightQueue, NightTask

WARSAW = ZoneInfo("Europe/Warsaw")


def _at(hour: int, minute: int = 0, day: int = 3) -> datetime:
    return datetime(2026, 11, day, hour, minute, tzinfo=WARSAW)


def _queue(service, tasks=(), now=None) -> NightQueue:
    return NightQueue(service, list(tasks), now=now)


def test_the_night_begins_at_midnight_in_the_frames_time(service) -> None:
    # Mateusz 2026-12-09: „Zaczyna noc o północy i niech trwa do 7:00”.
    queue = _queue(service)
    assert queue.last_night(_at(23, 0)) == date(2026, 11, 3)
    assert queue.last_night(_at(0, 30)) == date(2026, 11, 3)
    assert queue.until_next(_at(23, 30)) == 30 * 60
    assert queue.until_next(_at(2, 0)) == 22 * 3600
    assert queue.left(_at(2, 0)) == 5 * 3600
    assert queue.left(_at(7, 0)) == 0
    assert queue.left(_at(12, 0)) == 0


def test_a_missed_night_is_made_up(service) -> None:
    queue = _queue(service)
    assert queue.missed(_at(12, 0))  # never worked
    service.library.set_state(DONE_KEY, "2026-11-03")
    assert not queue.missed(_at(12, 0))
    assert not queue.missed(_at(23, 0))  # tonight not begun yet
    assert queue.missed(_at(2, 0, day=4))


def test_tasks_run_in_order_and_the_night_is_done(service, monkeypatch) -> None:
    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    done: list[str] = []
    tasks = [NightTask(n, lambda _night, n=n: done.append(n)) for n in ("a", "b")]
    tasks.insert(1, NightTask("broken", lambda _night: 1 / 0))
    queue = _queue(service, tasks)
    ran = queue.work(date(2026, 11, 3), 60)
    assert done == ["a", "b"]  # a task failing does not stop the others
    assert set(ran.took) == {"a", "broken", "b"}
    assert service.library.get_state(DONE_KEY) == "2026-11-03"


def test_the_night_waits_while_the_app_is_in_use(service, monkeypatch) -> None:
    monkeypatch.setattr(night, "QUIET_LOOK", 0.01)
    night.used()
    done: list[str] = []
    queue = _queue(service, [NightTask("a", lambda _night: done.append("a"))])
    queue.work(date(2026, 11, 3), 0.1)
    assert done == []  # used just now: left for the next night
    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    service.player._changes = 1  # a picture going to the frame
    assert service.player.busy
    assert not Night(threading.Event(), time.monotonic() + 0.1, lambda: True).quiet()


def test_by_day_only_the_originals_are_trimmed(service) -> None:
    images = service.images
    images.thumbs.mkdir(parents=True, exist_ok=True)
    browsed = [images.thumbs / f"browsed-{n}.jpg" for n in range(3)]
    for n, path in enumerate(browsed):
        path.write_bytes(b"x")
        os.utime(path, (n, n))
    called: list[str] = []
    service.player.drop_spare_copies = lambda: called.append("spare") or 0
    service.player.trim_cache(whole=False)
    assert called == [] and all(p.is_file() for p in browsed)
    service.player.trim_cache()
    assert called == ["spare"]


def test_a_full_catalogue_takes_nothing_in_at_night_either(museums, monkeypatch) -> None:  # noqa: F811
    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    service = museums
    player = service.player
    player.at_night = True
    _wait(player.grow_catalogue())  # still filling up: by day too
    service.settings.catalogue_mb = 1
    service.images.thumbs_size = lambda: 2 * 1024 * 1024  # full
    assert player.grow_catalogue() is None
    stop = threading.Event()
    assert player.grow_at_night(Night(stop, time.monotonic() + 30)) == 0
    # Not counted again by day: the night measures it.
    service.images.thumbs_size = lambda: 0
    assert player.grow_catalogue() is None


def test_the_nga_index_is_rebuilt_at_night_before_a_search_would(tmp_path, monkeypatch) -> None:
    from frame_server.library import nga

    built: list[str] = []

    def build(path, http) -> int:
        path.write_text("index")
        built.append(path.name)
        return 1

    monkeypatch.setattr(nga, "build", build)
    # A build another test's thread left failing (offline) waits an hour.
    monkeypatch.setattr(nga.INDEX, "failed_at", 0.0)
    monkeypatch.setattr(nga.INDEX, "building", False)
    path = tmp_path / "nga" / "collection.sqlite"
    assert not nga.refresh_at_night(tmp_path)  # never searched: left to a search
    path.parent.mkdir()
    path.write_text("old")
    assert not nga.refresh_at_night(tmp_path)  # fresh
    old = time.time() - nga.NIGHT_REFRESH_SECONDS - 60
    os.utime(path, (old, old))
    assert nga.refresh_at_night(tmp_path)
    assert built == ["collection.sqlite"]


def test_birthdays_are_looked_up_at_night(service, monkeypatch) -> None:
    from frame_server.notifications import BIRTHS_BATCH, births_at_night

    artists = [f"Artist {n}" for n in range(BIRTHS_BATCH + 3)]
    births = service.births
    monkeypatch.setattr(service.notifier, "wanted", lambda kind: True)
    asked: list[list[str]] = []
    monkeypatch.setattr(births, "look_up", lambda batch: asked.append(batch) or len(batch))
    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)

    class Counts(dict):
        def most_common(self):
            return list(self.items())

    monkeypatch.setattr(births, "favourites", lambda user=None: Counts.fromkeys(artists, 1))
    kept = births_at_night(service, Night(threading.Event(), time.monotonic() + 30))
    assert kept == len(artists)
    assert [len(b) for b in asked] == [BIRTHS_BATCH, 3]


def test_a_picture_shown_leaves_the_catalogue_as_it_was(service) -> None:
    from frame_server.library import Item, ItemKind

    library = service.library
    work = library.upsert(Item(id="cma:1", source="cma", source_id="1", kind=ItemKind.ARTWORK))
    stamp = library.catalogue_stamp()
    library.update(work.id, last_shown_at="2026-11-02T10:00:00+00:00")
    assert library.catalogue_stamp() == stamp
    library.update(work.id, excluded=True)  # "Ukryj dzieło"
    assert library.catalogue_stamp() != stamp


async def test_teraz_does_not_go_through_the_playlist_at_every_look(service, monkeypatch) -> None:
    from datetime import UTC, datetime

    from test_player import _add

    from frame_server.library import Playlist, PlaylistRules

    works = [_add(service, n, (40 * n, 40, 200), "Ala") for n in range(1, 5)]
    lately = datetime.now(UTC).isoformat(timespec="seconds")
    for item in works[:3]:
        service.library.update(item.id, favorite=True, last_shown_at=lately)
    playlist = service.library.save_playlist(
        Playlist(name="Ulubione", rules=PlaylistRules(favorites_only=True))
    )
    player = service.player
    player.at_night = True
    settings = player.settings
    settings.playlist_id = playlist.id
    player.save_settings(settings)
    await player.next()
    player.upcoming(8)
    looked: list[int] = []
    real = player.candidates
    monkeypatch.setattr(player, "candidates", lambda s=None: looked.append(1) or real(s))
    player.upcoming(8)
    player.upcoming(8)
    assert looked == []  # nothing changed: the line as it is
    service.library.update(works[3].id, favorite=True)  # a heart: looked at once
    assert player.upcoming(8)[0].id == works[3].id
    assert looked


def test_discover_keeps_its_cards_and_rows_while_the_catalogue_stays(museums, monkeypatch) -> None:  # noqa: F811
    from frame_server.library import Item, ItemKind
    from frame_server.web import discover_api

    service = museums
    library = service.library
    discover_api._cards = (0.0, {})
    discover_api._rows.clear()
    discover_api._theme_rows.clear()
    cards = discover_api.work_out_cards(service)
    discover_api.suggestion_rows(service)  # the museums' row of the day comes in
    rows = discover_api.suggestion_rows(service)
    # Older than CARDS_TTL (not 0.0: a machine started a moment ago counts
    # its time from there).
    old = time.monotonic() - 2 * discover_api.CARDS_TTL
    discover_api._cards = (old, cards)
    assert not discover_api._cards_stale(service, old)
    assert discover_api.suggestion_rows(service) is rows
    work = library.upsert(Item(id="cma:9", source="cma", source_id="9", kind=ItemKind.ARTWORK))
    assert discover_api._cards_stale(service, old)
    assert discover_api.suggestion_rows(service) is not rows
    assert discover_api.work_out_cards(service) is not cards
    # Hearts alone: worked out again only once the cards are old enough.
    library.update(work.id, favorite=True)
    stamp = discover_api._cards[0]
    assert not discover_api._cards_stale(service, stamp)
    assert discover_api._cards_stale(service, stamp - discover_api.CARDS_TTL)


def test_the_frames_next_pictures_get_sharper_copies_at_night(service, monkeypatch) -> None:
    from concurrent.futures import Future

    from test_player import _add

    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    works = [_add(service, n, (40 * n, 40, 200), "Ala") for n in range(1, 4)]
    known = {works[0].id}
    monkeypatch.setattr(
        service.sharper, "status", lambda item: "fine" if item.id in known else None
    )
    looked: list[str] = []

    def soon(item):
        looked.append(item.id)
        done: Future[str] = Future()
        done.set_result("fine")
        return done

    monkeypatch.setattr(service.sharper, "soon", soon)
    (task,) = [t for t in night.tasks(service) if t.name == "sharper"]
    assert task.run(Night(threading.Event(), time.monotonic() + 30)) == 2
    assert set(looked) == {works[1].id, works[2].id}


def test_works_in_an_archives_faded_slide_are_looked_at_at_night(service, monkeypatch) -> None:
    """Foto Marburg's colour slides in the library (Mateusz 2026-11-09):
    each looked at for another copy, not only the frame's next pictures;
    its black-and-white prints and those known already are not."""
    from concurrent.futures import Future

    from frame_server.library import Item, ItemKind
    from frame_server.library.models import SharperCopy

    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    monkeypatch.setattr(service.player, "upcoming", lambda n: [])
    marburg = "German Documentation Center for Art History - Marburg Picture Index"

    def slide(n: int, **kw) -> Item:
        return service.library.upsert(
            Item(
                id=f"europeana:199~fmc{n}",
                kind=ItemKind.ARTWORK,
                source="europeana",
                source_id=f"199~fmc{n}",
                title=f"Olive Grove {n}",
                artist="Vincent van Gogh",
                classification="paintings (visual works)",
                credit=marburg,
                **kw,
            )
        )

    faded = slide(1, tint_spread=0.05)
    slide(2, tint_spread=0.001)  # a black-and-white print: a copy anyway
    slide(
        3,
        tint_spread=0.05,
        sharper=SharperCopy(item_id="wmc:3", url="u", source="wmc", width=9, height=9),
    )
    slide(4, tint_spread=0.05)
    known = {"europeana:199~fmc4"}
    monkeypatch.setattr(
        service.sharper, "status", lambda item: "none" if item.id in known else None
    )
    looked: list[str] = []

    def soon(item):
        looked.append(item.id)
        done: Future[str] = Future()
        done.set_result("found")
        return done

    monkeypatch.setattr(service.sharper, "soon", soon)
    (task,) = [t for t in night.tasks(service) if t.name == "sharper"]
    assert task.run(Night(threading.Event(), time.monotonic() + 30)) == 1
    assert looked == [faded.id]


def _until(check, seconds: float = 5.0) -> None:
    deadline = time.monotonic() + seconds
    while not check() and time.monotonic() < deadline:
        time.sleep(0.01)


def test_tasks_asked_for_run_by_day_while_the_app_is_in_use(service, monkeypatch) -> None:
    night.used()  # the app open: a night's run would wait
    done: list[str] = []
    gate = threading.Event()

    def slow(_night) -> int:
        gate.wait(5)
        done.append("slow")
        return 3

    tasks = [
        NightTask("a", lambda _night: done.append("a"), "Pierwsze"),
        NightTask("slow", slow, "Wolne"),
        NightTask("c", lambda _night: done.append("c")),
    ]
    queue = _queue(service, tasks)
    run = queue.start(["c", "slow"])
    assert run is not None and run.tasks == ["slow", "c"]  # in the night's order
    _until(lambda: queue.current is not None and queue.current.current == "slow")
    assert queue.start() is None  # one run at a time
    view = queue.view()
    assert view["running"]["current"] == "slow" and view["running"]["asked"] is True
    assert [t["label"] for t in view["tasks"]] == ["Pierwsze", "Wolne", "c"]
    gate.set()
    _until(lambda: queue.current is None)
    assert done == ["slow", "c"]
    view = queue.view()
    assert view["running"] is None
    last = {t["name"]: t["last"] for t in view["tasks"]}
    assert last["a"] is None
    assert last["slow"]["count"] == 3 and last["slow"]["asked"] is True
    assert last["c"]["count"] is None and last["c"]["nothing"] is False
    assert last["slow"]["failed"] is False
    assert service.library.get_state(DONE_KEY) is None  # by day: not the night


def test_a_run_asked_for_can_be_stopped_and_names_are_checked(service) -> None:
    started = threading.Event()

    def waits(night_: Night) -> None:
        started.set()
        while night_.quiet():
            night_.sleep(0.01)

    done: list[str] = []
    queue = _queue(service, [NightTask("w", waits), NightTask("b", lambda _n: done.append("b"))])
    try:
        queue.start(["nope"])
    except ValueError as err:
        assert "nope" in str(err)
    else:
        raise AssertionError("an unknown task started")
    assert queue.start() is not None
    assert started.wait(5)
    assert queue.cancel()
    _until(lambda: queue.current is None)
    assert done == []  # stopped before the next task
    assert not queue.cancel()


def test_the_night_api(tmp_path, monkeypatch) -> None:
    from fastapi.testclient import TestClient

    from frame_server.config import Settings
    from frame_server.web import create_app

    app = create_app(
        Settings(data_dir=tmp_path, seed_library=False, scheduler=False, public_host="127.0.0.1")
    )
    with TestClient(app) as client:
        assert client.get("/api/night").status_code == 503  # no night queue
        service = app.state.service
        done: list[str] = []
        service.night = NightQueue(service, [NightTask("a", lambda _n: done.append("a"), "A")])
        view = client.get("/api/night").json()
        assert view["tasks"][0]["name"] == "a" and view["night_start"] == "00:00"
        assert client.post("/api/night/run", json={"tasks": ["x"]}).status_code == 404
        assert client.post("/api/night/run", json={}).status_code == 200
        _until(lambda: service.night.current is None and done)
        assert done == ["a"]
        assert client.get("/api/night").json()["tasks"][0]["last"]["asked"] is True
        # For as long as he chose ("Uruchom cały ciąg teraz"), ten minutes
        # at least.
        assert view["lengths"][1] == {"seconds": 3600, "works": 240}
        assert client.post("/api/night/run", json={"seconds": 60}).status_code == 422
        _until(lambda: not service.night._running.locked())
        ran = client.post("/api/night/run", json={"seconds": 1800})
        assert ran.status_code == 200
        _until(lambda: service.night.current is None and len(done) == 2)
        assert done == ["a", "a"]
        assert client.post("/api/night/stop").status_code == 200


# -- the tidying first, within budgets (docs/RULES.md, stage 1) ---------------------


def test_a_task_takes_its_budget_of_the_night_at_most(service, monkeypatch) -> None:
    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    seen: dict[str, float] = {}

    def look(name: str):
        return lambda n: seen.__setitem__(name, n.deadline - time.monotonic())

    tasks = [
        NightTask("short", look("short"), budget=30.0),
        NightTask("free", look("free")),
        NightTask("long", look("long"), budget=9000.0),
    ]
    _queue(service, tasks).work(date(2026, 11, 3), 600)
    assert 25 < seen["short"] <= 30
    assert 590 < seen["free"] <= 600
    assert 590 < seen["long"] <= 600  # never past the night's own end


def test_the_draws_say_how_many_works_they_brought(service, monkeypatch) -> None:
    # 2026-12-01: "9" beside the step was nine batches, not nine works.
    player = service.player

    def grew(_night: Night) -> int:
        player.night_took = 412
        return 2

    monkeypatch.setattr(player, "grow_at_night", grew)
    task = {t.name: t for t in night.tasks(service)}["catalogue"]
    told = night._outcome(task.run(Night(threading.Event(), time.monotonic() + 30)))
    assert told == {"count": 412, "nothing": False, "summary": "412 nowych dzieł"}
    monkeypatch.setattr(player, "grow_at_night", lambda _night: 0)  # a full catalogue
    told = night._outcome(task.run(Night(threading.Event(), time.monotonic() + 30)))
    assert told == {"count": 0, "nothing": True}


def test_the_catalogue_takes_new_works_in_for_its_part_of_the_night(service) -> None:
    by_name = {t.name: t for t in night.tasks(service)}
    assert by_name["catalogue"].budget == CATALOGUE_FOR == 220 * 60
    # The batch under way is finished, no other begun: the night it is given
    # is over when its budget is.
    over = Night(threading.Event(), time.monotonic() + 3600).within(0.0)
    assert not over.open() and not over.quiet()
    assert service.player.grow_at_night(over) == 0


def test_new_works_go_through_their_way_ten_at_a_time(service, monkeypatch) -> None:
    # Mateusz 2026-12-01: „czy kroki nie powinny iść dzieło po dziele?… po
    # 10”. And a run of an hour by day (14:38 UTC): its second batch began
    # two minutes before the draws' part ended and went on for forty;
    # nothing after it had its turn.
    from frame_server import player as player_module
    from frame_server.library.importer import Job

    player = service.player
    monkeypatch.setattr(player_module, "GROUP_SPARE", 0.0)
    monkeypatch.setattr(Night, "sleep", lambda self, seconds: not self.stop.wait(0.02))
    player._way_pace = 0.0
    went: list[list[str]] = []
    monkeypatch.setattr(
        service.way, "through", lambda ids, quiet: went.append(list(ids)) or {"picture": len(ids)}
    )
    along: list[int] = []
    monkeypatch.setattr(service.way, "asked_along", lambda came, night: along.append(len(came)))
    jobs: list[Job] = []
    comes = [45]

    def grow(night: bool = False, each=None, count: int = 0) -> Job:
        job = Job(id="j", description="catalogue")
        job.each, job.group = each, player_module.GROUP
        jobs.append(job)

        def work() -> None:
            while not job.over.is_set() and len(job.item_ids) < comes[0]:
                job.item_ids.append(f"w{len(job.item_ids)}")
                job.hand()
                time.sleep(0.002)
            job.hand(whole=True)
            job.finished = True

        threading.Thread(target=work, daemon=True).start()
        return job

    monkeypatch.setattr(player, "grow_catalogue", grow)
    whole = Night(threading.Event(), time.monotonic() + 60, asked=True, works=45)
    assert player.grow_at_night(whole) == 1
    # Ten are taken in and go through their way before the next ten.
    assert [len(group) for group in went] == [10, 10, 10, 10, 5]
    assert [w for group in went for w in group] == jobs[0].item_ids
    # After each ten, what is paid for is asked about them.
    assert along == [10, 10, 10, 10, 5]
    assert player.night_took == 45
    assert night.pace(service.library) < night.WORK_FOR  # the pace is measured
    service.library.set_state(night.PACE_KEY, None)
    # Its time over: no more are drawn, and what came in has its way
    # behind it; no other batch is begun.
    went.clear()
    comes[0] = 5000
    short = Night(threading.Event(), time.monotonic() + 0.3, asked=True)
    began = time.monotonic()
    assert player.grow_at_night(short) == 1
    assert time.monotonic() - began < 5 and jobs[1].over.is_set()
    assert 0 < player.night_took < 5000
    assert [w for group in went for w in group] == jobs[1].item_ids
    assert len(jobs) == 2
    # Stopped by him ("Zatrzymaj"): the batch is told too, and not waited for.
    stop = threading.Event()
    threading.Timer(0.2, stop.set).start()
    began = time.monotonic()
    assert player.grow_at_night(Night(stop, time.monotonic() + 60, asked=True)) == 1
    assert time.monotonic() - began < 5 and jobs[2].over.is_set()


def test_the_next_ten_are_drawn_while_the_ten_before_go_their_way(service, monkeypatch) -> None:
    # Mateusz 2026-12-04 („Wszystkie 3 ok”): the draws wait for no way but
    # when the ways fall WAYS_WAITING groups behind.
    from frame_server import player as player_module
    from frame_server.library.importer import Job

    player = service.player
    monkeypatch.setattr(player_module, "GROUP_SPARE", 0.0)
    monkeypatch.setattr(Night, "sleep", lambda self, seconds: not self.stop.wait(0.02))
    player._way_pace = 0.0
    drawn_while: list[int] = []
    went: list[list[str]] = []
    jobs: list[Job] = []

    def through(ids, quiet):
        time.sleep(0.2)
        drawn_while.append(len(jobs[0].item_ids))
        went.append(list(ids))
        return {}

    monkeypatch.setattr(service.way, "through", through)
    monkeypatch.setattr(service.way, "asked_along", lambda came, night: None)
    most = [0]

    def grow(night: bool = False, each=None, count: int = 0) -> Job:
        job = Job(id="j", description="catalogue")
        job.each, job.group = each, player_module.GROUP
        jobs.append(job)

        def work() -> None:
            while not job.over.is_set() and len(job.item_ids) < 60:
                job.item_ids.append(f"w{len(job.item_ids)}")
                job.hand()
                waiting = len(job.item_ids) // 10 - len(went)
                most[0] = max(most[0], waiting)
                time.sleep(0.002)
            job.hand(whole=True)
            job.finished = True

        threading.Thread(target=work, daemon=True).start()
        return job

    monkeypatch.setattr(player, "grow_catalogue", grow)
    whole = Night(threading.Event(), time.monotonic() + 60, asked=True, works=60)
    assert player.grow_at_night(whole) == 1
    # More were drawn while the first ten went their way, in order still.
    assert drawn_while[0] > 10
    assert [w for group in went for w in group] == jobs[0].item_ids
    # The way under way and those waiting, never more.
    assert most[0] <= player_module.WAYS_WAITING + 2
    assert player.night_took == 60


def test_a_job_hands_its_works_over_in_groups(museums) -> None:  # noqa: F811
    from dataclasses import asdict

    from frame_server.library.importer import Job

    job = Job(id="j", description="catalogue")
    got: list[list[str]] = []
    job.each, job.group = got.append, 3
    for n in range(7):
        job.item_ids.append(str(n))
        job.hand()
    assert got == [["0", "1", "2"], ["3", "4", "5"]]
    job.hand(whole=True)
    job.hand(whole=True)
    assert got[2:] == [["6"]]
    # A better copy that took the place of one handed over goes its own way.
    job.item_ids[1] = "1b"
    job.hand(whole=True)
    assert got[3:] == [["1b"]]
    assert "each" not in asdict(job) and "over" not in asdict(job)  # the app is sent its fields
    # The night's draws: every work taken in is handed over, the last few too.
    service = museums
    got.clear()
    done = service.player.grow_catalogue(night=True, each=got.append)
    _wait(done)
    assert done.item_ids and set(done.item_ids) <= {w for group in got for w in group}
    assert all(len(group) <= max(10, len(done.item_ids) % 10 + 20) for group in got)


def test_what_is_worked_out_from_the_catalogue_has_its_time_kept(service, monkeypatch) -> None:
    # 2026-11-27 and 2026-11-30: one task took the whole night, and the
    # morning had no new Propozycje dnia.
    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    seen: dict[str, float] = {}

    def look(name: str):
        return lambda n: seen.__setitem__(name, n.deadline - time.monotonic())

    kept = night.KEPT_FOR
    listed = [
        NightTask("early", look("early"), stage=night.PICTURE),
        NightTask("cards", look("cards"), stage=night.DISCOVER),
        NightTask("index", look("index")),
    ]
    queue = _queue(service, listed)
    queue.work(date(2026, 11, 3), kept + 600)
    assert 590 < seen["early"] <= 600  # the rest of the night is not its own
    assert kept + 590 < seen["cards"] <= kept + 600
    assert kept + 590 < seen["index"] <= kept + 600
    # A night with only the kept time left: the steps before wait, what is
    # worked out from the catalogue runs.
    seen.clear()
    queue.work(date(2026, 11, 4), kept - 60)
    assert "early" not in seen and "cards" in seen and "index" in seen
    assert service.library.get_state(night.LEFT_KEY) == ["early"]
    # The texts are ordered in the kept time too: an order sent in seconds
    # was left on 2026-12-01, the steps before it having taken theirs.
    seen.clear()
    queue = _queue(
        service, [*listed[:1], NightTask("texts", look("texts"), stage=night.TEXTS), *listed[1:]]
    )
    queue.work(date(2026, 11, 5), kept - 60)
    assert "early" not in seen and "texts" in seen and "cards" in seen
    assert service.library.get_state(night.LEFT_KEY) == ["early"]
    queue = _queue(service, listed)
    # A run he asks for by day keeps nothing back.
    seen.clear()
    monkeypatch.setattr(night, "ASKED_FOR", timedelta(seconds=kept - 60))
    run = queue.start(["early"])
    assert run is not None
    deadline = time.monotonic() + 10
    while queue.current is not None and time.monotonic() < deadline:
        time.sleep(0.02)
    assert "early" in seen


def test_the_whole_way_run_by_day_gives_each_step_its_part_of_the_time(service) -> None:
    # Mateusz 2026-12-01: „wskazując czas na jaki chcę puścić kolejkę prac
    # i na tej podstawie dobrać ilość dzieł”. Until then the draws, which
    # may take two hours, took the whole of such a run.
    assert [night.works_in(s) for s in night.LENGTHS] == [110, 240, 490, 980]
    # At the pace the server measured in its last batches (2026-12-01: a
    # batch by day went on for forty minutes, not fourteen).
    night.paced(service.library, 4500.0, 300)
    assert night.pace(service.library) == 13.0
    assert night.works_in(3600, night.pace(service.library)) == 200
    night.paced(service.library, 900.0, 4)  # too few works to tell
    assert night.pace(service.library) == 13.0
    service.library.set_state(night.PACE_KEY, None)
    for seconds in night.LENGTHS:
        ends = night.ends_in(seconds)
        assert ends[night.INTAKE] < ends[night.COPIES] < ends[night.PICTURE] < ends[night.FACTS]
        assert seconds - ends[night.FACTS] >= night.LAST_FOR  # the texts, Odkrywaj
    seen: dict[str, tuple[float, int | None]] = {}

    def look(name: str):
        def run(n: Night) -> None:
            seen[name] = (n.deadline - time.monotonic(), n.works)

        return run

    listed = [
        NightTask("draws", look("draws"), stage=night.INTAKE, budget=7200.0),
        NightTask("copies", look("copies"), stage=night.COPIES),
        NightTask("cut", look("cut"), stage=night.PICTURE, budget=60.0),
        NightTask("texts", look("texts"), stage=night.TEXTS),
        NightTask("cards", look("cards"), stage=night.DISCOVER),
    ]
    queue = _queue(service, listed)
    assert queue.view()["lengths"][0] == {"seconds": 1800, "works": 110}
    assert queue.start(seconds=3600) is not None
    _until(lambda: queue.current is None and not queue._running.locked())
    ends = night.ends_in(3600)
    assert ends[night.INTAKE] - 5 < seen["draws"][0] <= ends[night.INTAKE]
    assert seen["draws"][1] is None  # the time bounds the draws, no count
    assert ends[night.COPIES] - 5 < seen["copies"][0] <= ends[night.COPIES]
    assert seen["cut"][0] <= 60  # its own limit still holds
    assert 3595 < seen["texts"][0] <= 3600 and 3595 < seen["cards"][0] <= 3600
    # An older app names no length: two hours, shared out the same way.
    seen.clear()
    assert queue.start() is not None
    _until(lambda: queue.current is None and not queue._running.locked())
    assert seen["draws"][1] is None
    assert seen["draws"][0] <= night.ends_in(7200)[night.INTAKE]
    # One step, or chosen tasks: the whole time is theirs, the works his.
    seen.clear()
    assert queue.start(["draws"], works=700, seconds=1800) is not None
    _until(lambda: queue.current is None and not queue._running.locked())
    assert 1795 < seen["draws"][0] <= 1800 and seen["draws"][1] == 700


def test_a_step_whose_time_is_over_is_not_begun(service, monkeypatch) -> None:
    done: list[str] = []
    monkeypatch.setattr(night, "ends_in", lambda seconds: {night.INTAKE: 0.0, night.FACTS: seconds})
    listed = [
        NightTask("draws", lambda n: done.append("draws"), stage=night.INTAKE),
        NightTask("facts", lambda n: done.append("facts"), stage=night.FACTS),
        NightTask("cards", lambda n: done.append("cards"), stage=night.DISCOVER),
    ]
    queue = _queue(service, listed)
    assert queue.start(seconds=1800) is not None
    _until(lambda: queue.current is None and not queue._running.locked())
    assert done == ["facts", "cards"]


def test_the_app_is_told_the_steps_of_a_works_way(service) -> None:
    view = NightQueue(service, night.tasks(service)).view()
    assert [s["label"] for s in view["stages"]] == [
        "Nowe dzieła",
        "Kopie i detale",
        "Selekcja",
        "Obraz",
        "Fakty",
        "Opisy",
        "Odkrywaj i ramka",
    ]
    assert all(s["tasks"] for s in view["stages"])
    by_name = {t["name"]: t for t in view["tasks"]}
    assert by_name["sharper"]["stage"] == "picture" and "crops" not in by_name
    assert by_name["rijks"]["stage"] is None


def test_no_works_are_drawn_by_day_where_there_is_a_night(service, monkeypatch) -> None:
    # Mateusz 2026-11-30: new works only at night (or when he asks).
    calls: list[str] = []
    player = service.player
    monkeypatch.setattr(player, "grow_catalogue", lambda *a, **k: calls.append("grow"))
    monkeypatch.setattr(player, "top_up", lambda: calls.append("top up"))
    monkeypatch.setattr(player, "grow_playlists", lambda: calls.append("playlists"))
    player.at_night = True
    player.hourly()
    assert calls == ["top up", "playlists"]
    player.at_night = False  # no night queue (a test, a server without one)
    player.hourly()
    assert calls[2:] == ["grow", "top up", "playlists"]


def test_the_look_for_printed_screens_takes_half_an_hour_of_a_night(service) -> None:
    # It took the whole night twice (2026-11-27, 2026-11-30) and sixteen
    # tasks after it never began.
    by_name = {t.name: t for t in night.tasks(service)}
    assert by_name["printed"].budget == night.PRINTED_FOR == 30 * 60
    over = Night(threading.Event(), time.monotonic() + 3600).within(0.0)
    assert service.sharper.printed_at_night(over.quiet) == (0, 0)


def test_the_tidying_the_night_did_not_get_to_goes_first_the_next(service, monkeypatch) -> None:
    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    done: list[str] = []
    stop = threading.Event()

    def task(name: str, group: str = "duplicates", ends: bool = False) -> NightTask:
        def run(n: Night) -> None:
            done.append(name)
            if ends:  # the night is over after this one
                n.stop.set()

        return NightTask(name, run, group=group)

    ends = task("twins", ends=True)
    tasks = [task("tidy", "catalogue"), ends, task("gatekeeper"), task("judge"), task("rijks", "")]
    queue = _queue(service, tasks)
    monkeypatch.setattr(queue, "_stop", stop)
    queue.work(date(2026, 11, 3), 600)
    assert done == ["tidy", "twins"]
    assert service.library.get_state(LEFT_KEY) == ["gatekeeper", "judge", "rijks"]

    # The next night: the two that waited take the first places of the four.
    done.clear()
    tasks[1] = task("twins")
    queue = _queue(service, tasks)
    assert [t.name for t in queue.in_turn()] == ["tidy", "gatekeeper", "judge", "twins", "rijks"]
    queue.work(date(2026, 11, 4), 600)
    assert done == ["tidy", "gatekeeper", "judge", "twins", "rijks"]
    assert service.library.get_state(LEFT_KEY) == []
    assert [t.name for t in queue.in_turn()] == [t.name for t in tasks]


def test_batches_are_ordered_before_the_tidying_and_only_at_night(service, monkeypatch) -> None:
    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    done: list[str] = []

    def task(name: str, group: str, ahead: bool = False) -> NightTask:
        return NightTask(
            name,
            lambda _n: done.append(name),
            group=group,
            ahead=(lambda: done.append(f"{name} ordered")) if ahead else None,
        )

    tasks = [
        task("tidy", "catalogue"),
        task("twins", "duplicates"),
        task("gatekeeper", "duplicates", ahead=True),
        NightTask(
            "broken", lambda _n: done.append("broken"), group="duplicates", ahead=lambda: 1 / 0
        ),
        task("judge", "duplicates", ahead=True),
    ]
    queue = _queue(service, tasks)
    queue.work(date(2026, 11, 3), 600)
    assert done == [
        "tidy",
        "gatekeeper ordered",
        "judge ordered",
        "twins",
        "gatekeeper",
        "broken",
        "judge",
    ]
    # By day, asked for: each task orders its own.
    done.clear()
    run = queue.start(["twins", "judge"])
    assert run is not None
    _until(lambda: queue.current is None)
    assert done == ["twins", "judge"]


def test_a_task_asked_for_now_does_not_wait_for_the_app(service) -> None:
    from frame_server.library import hosts

    seen: list[tuple[str, bool]] = []

    def task(night) -> None:
        seen.append((hosts.purpose(), hosts.deferrable()))

    queue = _queue(service, [NightTask("probe", task, "Próba")])
    run = queue.start(["probe"])
    assert run is not None
    deadline = time.monotonic() + 10
    while "probe" not in run.done and time.monotonic() < deadline:
        time.sleep(0.02)
    assert seen == [(hosts.ASKED_NOW, False)]


# -- what is no step of a work's way, and the work by day -----------------------------------


def test_what_is_no_step_of_the_way_stands_with_a_step(service) -> None:
    """Mateusz 2026-11-30: „czy sekcje „obok ciągu” da się może wpleść w
    nasze 7 kroków?”. Every task is a step's own or is listed with one;
    the step run now starts its own only."""
    queue = NightQueue(service, night.tasks(service))
    view = queue.view()
    own = [name for s in view["stages"] for name in s["tasks"]]
    beside = [name for s in view["stages"] for name in s["beside"]]
    assert len(set(own + beside)) == len(own + beside)
    assert set(own + beside) == {t["name"] for t in view["tasks"]}
    with_step = {s["key"]: s["beside"] for s in view["stages"]}
    assert {"nga", "met", "rijks"} <= set(with_step["intake"])
    assert with_step["picture"] == ["tidy", "tile sets"]
    assert with_step["facts"] == ["places"]
    assert with_step["discover"] == ["leftover"]
    assert "tidy" not in queue.stage_tasks("picture")
    assert "rijks" not in queue.stage_tasks("intake")
    # no step of the way in the night's order: as an older app shows it
    by_name = {t["name"]: t for t in view["tasks"]}
    assert by_name["tidy"]["stage"] is None and by_name["leftover"]["stage"] is None
    assert "audit" not in by_name  # gone, Mateusz 2026-11-30


def test_the_free_steps_go_on_by_day_while_nobody_uses_the_app(service, monkeypatch) -> None:
    """Mateusz 2026-11-30: „gdy nikt nie korzysta z aplikacji, to serwer
    kadruje w tle? co jeszcze mógłby tak robić?”"""
    done: list[str] = []
    tasks = [
        NightTask("free", lambda _n: done.append("free") or 5, idle=True),
        NightTask("paid", lambda _n: done.append("paid"), paid=True),
        NightTask("empty", lambda _n: done.append("empty") or 0, idle=True),
    ]
    queue = _queue(service, tasks, now=lambda: _at(12, 0))
    night.used()
    assert not queue.idle_due(_at(12, 0))  # the app just asked something
    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    assert queue.idle_due(_at(12, 0))
    assert not queue.idle_due(_at(2, 0))  # the night's own run is on
    assert not queue.idle_due(_at(1, 15))  # and about to begin
    ran = queue.work_idle()
    assert ran is not None and ran.idle
    assert done == ["free", "empty"]
    last = {t["name"]: t["last"] for t in queue.view()["tasks"]}
    # no night's run: told apart, and "asked" for the apps that know two kinds
    assert last["free"]["idle"] is True and last["free"]["asked"] is True
    assert last["free"]["count"] == 5
    assert last["empty"] is None and last["paid"] is None  # nothing done: nothing told
    assert service.library.get_state(DONE_KEY) is None
    assert service.library.get_state(LEFT_KEY) is None
    assert queue.view()["background"] == ["free", "empty"]
    assert not queue.idle_due(_at(12, 30))  # a rest before the next go
    # A go that found nothing to do rests longer.
    rested = queue._idle_from
    queue._idle_from = 0.0
    queue.tasks = [tasks[2]]
    queue.work_idle()
    assert queue._idle_from - rested > night.IDLE_REST


def test_the_background_stops_when_the_app_is_used(service, monkeypatch) -> None:
    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    started = threading.Event()
    done: list[str] = []

    def works(night_: Night) -> int:
        looked = 0
        started.set()
        while night_.quiet():
            looked += 1
            night_.sleep(0.01)
        return looked

    tasks = [
        NightTask("works", works, idle=True),
        NightTask("next", lambda _n: done.append("next") or 1, idle=True),
    ]
    queue = _queue(service, tasks, now=lambda: _at(12, 0))
    thread = threading.Thread(target=queue.work_idle)
    thread.start()
    assert started.wait(5)
    assert queue.view()["running"] is None  # over by the time the app shows it
    night.used()
    thread.join(5)
    assert not thread.is_alive()
    assert done == []  # nothing more is begun
    assert queue.current is None


def test_a_run_asked_for_takes_the_backgrounds_place(service, monkeypatch) -> None:
    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    started = threading.Event()
    done: list[str] = []

    def works(night_: Night) -> int:
        started.set()
        while night_.quiet():
            night_.sleep(0.01)
        return 1

    tasks = [NightTask("works", works, idle=True), NightTask("b", lambda _n: done.append("b"))]
    queue = _queue(service, tasks, now=lambda: _at(12, 0))
    thread = threading.Thread(target=queue.work_idle)
    thread.start()
    assert started.wait(5)
    run = queue.start(["b"])  # not refused: the background gives way
    assert run is not None and run.tasks == ["b"]
    thread.join(5)
    _until(lambda: done == ["b"] and queue.current is None)
    assert done == ["b"]
    assert queue.view()["tasks"][1]["last"]["asked"] is True
    assert queue.view()["tasks"][1]["last"]["idle"] is False


def test_the_museums_indexes_are_read_by_day_alone(service) -> None:
    # Mateusz 2026-12-08: „noc zostawmy na dociąganie nowych dzieł? a spis
    # w dzień?”
    by_name = {t.name: t for t in night.tasks(service)}
    for name in ("paris index", "ycba index"):
        assert by_name[name].idle and not by_name[name].night


def test_the_owner_sets_the_nights_hours_and_its_parts_follow(service, monkeypatch) -> None:
    # Mateusz 2026-12-09: „Dodaj w konfiguracji ustawienie okna (godzin)
    # nocy. Czas na zadania dziel proporcjonalnie.”
    queue = _queue(service)
    queue.set_hours("22:30", "5:30")
    assert queue.length() == 7 * 3600 and queue.share() == 1.0
    assert queue.last_night(_at(23, 0)) == date(2026, 11, 3)
    assert queue.last_night(_at(3, 0)) == date(2026, 11, 2)
    assert queue.left(_at(3, 0)) == 2.5 * 3600
    assert queue.left(_at(12, 0)) == 0
    assert queue.until_next(_at(22, 0)) == 30 * 60
    with pytest.raises(ValueError):
        queue.set_hours("1:00", "2:00")  # an hour is too short
    # Half the night: each task's part is half of what it was.
    queue.set_hours("1:00", "4:30")
    assert queue.share() == 0.5
    assert queue.view()["night_start"] == "01:00"
    assert queue.view()["catalogue_minutes"] == 110
    monkeypatch.setattr(night, "_last_used", time.monotonic() - 3600)
    given: list[float | None] = []

    def run(n: Night) -> None:
        given.append(n.deadline - time.monotonic())

    queue = _queue(service, [NightTask("a", run, budget=1200.0)])
    queue.work(date(2026, 11, 3), 3600)
    assert given and 590 <= given[0] <= 600
