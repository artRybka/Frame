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
    assert steps["picture"]["waiting"] == 2  # not the needless copy
    assert steps["facts"]["parts"] == {"medium": 1, "holder": 1}  # Commons names neither
    assert steps["selection"]["waiting"] == 1
    # The app gets them with the night's tasks, once counted.
    queue = NightQueue(service, night.tasks(service))
    service.way.recount()
    by_key = {s["key"]: s for s in queue.view()["stages"]}
    assert by_key["picture"]["waiting"] == 2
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


def test_a_step_is_started_by_its_key_and_new_works_by_their_number(
    service: FrameService, monkeypatch: pytest.MonkeyPatch
) -> None:
    queue = NightQueue(service, night.tasks(service))
    assert queue.stage_tasks("picture") == ["sharper", "printed", "crops", "kept originals"]
    with pytest.raises(ValueError):
        queue.stage_tasks("nothing")
    asked: list[bool] = []
    monkeypatch.setattr(
        service.player, "grow_catalogue", lambda night=False: asked.append(night) or None
    )
    # About 700 works: three batches of 300 at most (none comes here: full).
    few = night.Night(queue._stop, time.monotonic() + 60, asked=True, works=700)
    assert service.player.grow_at_night(few) == 0 and asked == [True]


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
