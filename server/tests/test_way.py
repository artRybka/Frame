"""A work's way (way.py): which of its steps a work has behind it, what
waits for each step, and the works someone just kept taken through theirs
at once (Mateusz 2026-11-30)."""

from __future__ import annotations

import time
from typing import Any

import pytest
from fastapi.testclient import TestClient
from test_ai import FakeAnthropic, fake  # noqa: F401  (fixture)
from test_crops import _work

from frame_server import night
from frame_server.night import NightQueue
from frame_server.service import FrameService

SAME = {"title": "Bociany", "artist": "Józef Chełmoński", "medium": "olej, płótno"}


def _steps(way: dict[str, Any]) -> dict[str, str]:
    return {s["key"]: s["state"] for s in way["steps"]}


def test_a_work_is_told_where_it_stands(service: FrameService) -> None:
    item = _work(service, "mnw:1", pooled=True, **SAME)
    way = service.way.of(item)
    steps = _steps(way)
    # Nobody looked at its picture for copies yet: that is where it stands.
    assert way["at"] == "copies" and steps["copies"] == "waits"
    assert steps["picture"] == "waits"
    # A museum's own work with its technique: the gatekeeper and the facts
    # have nothing to ask.
    assert steps["selection"] == "none" and steps["facts"] == "none"
    assert way["left_out"] is None


def test_a_copy_and_what_was_set_aside_go_no_further(service: FrameService) -> None:
    _work(service, "mnw:1", pooled=True, **SAME)
    copy = _work(service, "wmc:2", pooled=True, **SAME)
    stamp = _work(service, "wmc:3", pooled=True, title="Znaczek", seen_as="stamp")
    assert service.way.of(copy)["left_out"]["why"] == "copy"
    assert service.way.of(stamp)["left_out"]["why"] == "set_aside"
    for item in (copy, stamp):
        steps = _steps(service.way.of(item))
        assert steps["picture"] == steps["facts"] == steps["texts"] == "none"
    # What he kept is his: it goes on.
    kept = service.library.update("wmc:2", favorite=True)
    assert kept is not None and service.way.of(kept)["left_out"] is None


def test_each_step_is_told_what_waits_for_it(service: FrameService) -> None:
    _work(service, "mnw:1", pooled=True, **SAME)
    _work(service, "wmc:2", pooled=True, **SAME)
    _work(service, "wmc:4", pooled=True, title="Pejzaż", artist="Jan Stanisławski")
    counted = service.way.count()
    assert counted["works"] == 3 and counted["left_out"] == {"copy": 1}
    steps = counted["steps"]
    assert steps["copies"]["waiting"] == 3
    # The cut is the phone's (Mateusz 2026-12-01: „Zrezygnujemy z
    # kadrowania przez serwer”): told apart, nothing the night has before it.
    assert steps["picture"]["waiting"] == 0 and steps["picture"]["asked"] == ["picture"]
    assert steps["picture"]["parts"] == {"picture": 2}  # not the needless copy
    assert steps["facts"]["parts"] == {"medium": 1, "holder": 1}  # Commons names neither
    assert steps["selection"]["waiting"] == 1
    # The app gets them with the night's tasks, once counted.
    queue = NightQueue(service, night.tasks(service))
    service.way.recount()
    by_key = {s["key"]: s for s in queue.view()["stages"]}
    assert by_key["picture"]["waiting"] == 0
    assert by_key["picture"]["parts"] == [
        {"key": "picture", "label": "Kadr (na telefonie)", "waiting": 2}
    ]
    assert {p["key"] for p in by_key["facts"]["parts"]} == {"medium", "holder"}
    assert by_key["intake"]["waiting"] is None


def test_a_work_just_kept_goes_through_its_steps_at_once(
    service: FrameService,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _work(service, "mnw:1", pooled=True, **SAME)
    took: list[str] = []
    monkeypatch.setattr(service.twins, "look", lambda keys: took.append("twins") or 0)
    monkeypatch.setattr(
        service.phone_crops, "look_here", lambda item: took.append("crop") or "whole"
    )
    assert service.way.now("mnw:1") == ["copies", "picture"]
    assert took == ["twins", "crop"]
    # A heart starts it, in the background.
    done: list[str] = []
    monkeypatch.setattr(service.way, "now", lambda item_id: done.append(item_id) or [])
    service.way.soon(["mnw:1"])
    deadline = time.monotonic() + 5
    while not done and time.monotonic() < deadline:
        time.sleep(0.02)
    assert done == ["mnw:1"]


def test_a_group_of_new_works_goes_through_its_way(
    service: FrameService,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    # Mateusz 2026-12-01: „czy kroki nie powinny iść dzieło po dziele?… po 10”.
    from concurrent.futures import Future

    _work(service, "mnw:1", pooled=True, **SAME)
    _work(service, "mnw:2", pooled=True, **{**SAME, "title": "Orka", "medium": ""})
    _work(service, "mnw:3", pooled=True, **{**SAME, "title": "Babie lato"}, detail_of="mnw:1")
    took: list[tuple[str, Any]] = []

    def look(keys: set[str], budget: float, quiet: Any, downloads: int) -> int:
        took.append(("copies", (len(keys), downloads)))
        return 0

    def fact(part: str) -> Any:
        def soon(item: Any) -> Future[str]:
            took.append((part, item.id))
            done: Future[str] = Future()
            done.set_result("")
            return done

        return soon

    monkeypatch.setattr(service.twins, "look", look)
    monkeypatch.setattr(
        service.phone_crops, "look_here", lambda item: took.append(("picture", item.id)) or "whole"
    )
    monkeypatch.setattr(service.media, "soon", fact("medium"))
    monkeypatch.setattr(service.holders, "soon", fact("holder"))
    # The copies of their artist looked for once for the group, then each
    # work's picture and facts; a detail goes no further, a work gone none.
    went = service.way.through(["mnw:1", "mnw:2", "mnw:3", "gone:9"])
    assert went == {"copies": 2, "picture": 2, "medium": 1}
    assert took == [
        ("copies", (1, 2)),
        ("picture", "mnw:1"),
        ("picture", "mnw:2"),
        ("medium", "mnw:2"),
    ]
    # Its time over: nothing is begun.
    took.clear()
    assert service.way.through(["mnw:1", "mnw:2"], lambda: False) == {} and not took


def test_a_step_is_started_by_its_key_and_new_works_by_their_number(
    service: FrameService, monkeypatch: pytest.MonkeyPatch
) -> None:
    queue = NightQueue(service, night.tasks(service))
    assert queue.stage_tasks("picture") == ["sharper", "printed", "kept originals"]
    with pytest.raises(ValueError):
        queue.stage_tasks("nothing")
    asked: list[tuple[bool, int]] = []
    monkeypatch.setattr(
        service.player,
        "grow_catalogue",
        lambda night=False, each=None, count=0: asked.append((night, count)) or None,
    )
    # About 700 works: batches of 300 at most (none comes here: full); about
    # 100: one batch of 100, and never fewer than a batch's shares need.
    few = night.Night(queue._stop, time.monotonic() + 60, asked=True, works=700)
    assert service.player.grow_at_night(few) == 0 and asked == [(True, 300)]
    for works, count in ((100, 100), (20, 50)):
        asked.clear()
        some = night.Night(queue._stop, time.monotonic() + 60, asked=True, works=works)
        assert service.player.grow_at_night(some) == 0 and asked == [(True, count)]


def test_the_owner_sees_a_works_way_on_its_card(tmp_path) -> None:
    from frame_server.config import Settings
    from frame_server.web import create_app

    app = create_app(
        Settings(data_dir=tmp_path, seed_library=False, scheduler=False, public_host="127.0.0.1")
    )
    with TestClient(app) as client:
        svc = app.state.service
        _work(svc, "mnw:1", pooled=True, **SAME)
        way = client.get("/api/library/items/mnw:1/way").json()
        assert way["at"] == "copies" and way["of"] >= 2
        assert client.get("/api/library/items/mnw:404/way").status_code == 404
        svc.night = NightQueue(svc, night.tasks(svc))
        assert client.post("/api/night/run", json={"stage": "nothing"}).status_code == 404


def test_what_is_paid_for_is_asked_along_only_in_a_run_with_its_task(
    service: FrameService,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    # Mateusz 2026-12-01: „batch przecież też możemy puszczać co 10 dzieł”.
    import threading

    from frame_server.night import Night

    asked: list[tuple[str, frozenset[str]]] = []
    behind = {"gatekeeper": True, "judge": False}

    def along(name: str) -> Any:
        return lambda only, night: asked.append((name, only)) or behind[name]

    monkeypatch.setattr(service.gatekeeper, "along", along("gatekeeper"))
    monkeypatch.setattr(service.twins_judge, "along", along("judge"))

    def run(*names: str, idle: bool = False) -> Night:
        return Night(threading.Event(), time.monotonic() + 60, names=frozenset(names), idle=idle)

    # "Nowe dzieła" alone, by day: nothing is paid for.
    service.way.asked_along(["mnw:1"], run("catalogue"))
    assert not asked
    # The whole way: the gatekeeper before the judge.
    whole = run("catalogue", "gatekeeper", "twins judge")
    service.way.asked_along(["mnw:1", "mnw:2"], whole)
    assert asked == [("gatekeeper", {"mnw:1", "mnw:2"}), ("judge", {"mnw:1", "mnw:2"})]
    # The next ten: the judge's batch was under way, so it is asked about
    # those that came since its last, the gatekeeper about the new ones.
    asked.clear()
    service.way.asked_along(["mnw:3"], whole)
    assert asked == [("gatekeeper", {"mnw:3"}), ("judge", {"mnw:1", "mnw:2", "mnw:3"})]
    # Another run begins with its own works.
    asked.clear()
    service.way.asked_along(["mnw:4"], run("twins judge"))
    assert asked == [("judge", {"mnw:4"})]
    # A go in the background by day asks nothing along its way.
    asked.clear()
    service.way.asked_along(["mnw:1"], run("catalogue", "gatekeeper", idle=True))
    assert not asked


def test_new_works_keywords_wait_for_the_gatekeepers_answer(
    service: FrameService,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    # Mateusz 2026-12-01: „Słowa kluczowe róbmy w ramach pytań wysyłanych co 10”.
    import threading

    from frame_server.night import Night

    sent: list[tuple[str, list[str]]] = []
    behind = [False]
    still_open: set[str] = set()
    monkeypatch.setattr(
        service.leftover,
        "texts_along",
        lambda kind, ids: sent.append((kind, list(ids))) or len(ids),
    )
    monkeypatch.setattr(service.gatekeeper, "along", lambda only, night: behind[0])
    monkeypatch.setattr(service.gatekeeper, "open_for", lambda: set(still_open))
    monkeypatch.setattr(service.twins_judge, "open_for", set)

    def run(*names: str) -> Night:
        return Night(threading.Event(), time.monotonic() + 60, names=frozenset(names))

    whole = run("catalogue", "gatekeeper", "language model")
    # The gatekeeper's batch is under way: the group waits its turn there,
    # and no keywords are paid for what it may set aside.
    service.way.asked_along(["a", "b"], whole)
    assert not sent
    # Asked about them now: its question about "a" is on its way, the
    # others are none of its works.
    behind[0] = True
    still_open.add("a")
    service.way.asked_along(["c"], whole)
    assert sent == [("keywords", ["b", "c"])]
    # The texts' own turn, after the gatekeeper's answer: the last ones.
    still_open.clear()
    assert service.way.texts_left() == 1 and sent[-1] == ("keywords", ["a"])
    assert service.way.texts_left() == 0
    # A run without the texts' task orders none.
    sent.clear()
    service.way.asked_along(["d"], run("catalogue", "gatekeeper"))
    assert not sent and service.way.texts_left() == 0
