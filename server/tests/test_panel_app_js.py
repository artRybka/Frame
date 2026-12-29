"""The panel's app (app.js) on a made-up panel: when it sets its alarms."""

import json
import shutil
import subprocess
from pathlib import Path

import pytest

from frame_server.panel_app import APP_DIR

NODE = shutil.which("node")
STUB = Path(__file__).parent / "panel_app_stub.js"
DAY = 24 * 3600 * 1000

pytestmark = pytest.mark.skipif(NODE is None, reason="needs node")


def _run(answers: list[dict[str, object]]) -> list[list[object]]:
    done = subprocess.run(
        [str(NODE), str(STUB), str(APP_DIR / "app.js"), json.dumps(answers)],
        capture_output=True,
        text=True,
        timeout=60,
        check=True,
    )
    return json.loads(done.stdout)


def _alarms(log: list[list[object]]) -> list[tuple[int, int]]:
    """When each was set, and for when."""
    return [(int(str(at)), int(str(for_))) for at, what, for_ in log if what == "alarm"]


def test_a_sleep_after_a_long_stay_sets_its_alarm_again() -> None:
    # 2026-12-28: set at 21:01, up until 21:11, "already set": nothing rang.
    stay: dict[str, object] = {"action": "stay", "wait_s": 20, "code": ""}
    first = {**stay, "wake_ms": DAY, "park_ms": DAY // 2}
    sleep = {"action": "sleep", "standby": "OFF", "code": "", "wake_ms": DAY}
    log = _run([first, *[stay] * 30, sleep])
    slept = next(int(str(at)) for at, what, *_ in log if what == "sleep")
    assert slept > 10 * 60_000
    alarms = _alarms(log)
    assert [for_ for _, for_ in alarms] == [DAY, DAY + 5000]
    assert alarms[0][0] < 60_000  # at once, should it go down meanwhile
    assert slept - alarms[1][0] < 10_000  # and once more as it goes to sleep
    said = [r for _, what, r in log if what == "report" and isinstance(r, dict)]
    report = next(r for r in said if r["event"] == "sleep")
    assert report["alarm"]["ok"] and report["alarm"]["value"] != "already set"
    assert report["held"] is True


def test_every_alarm_of_a_sleep_is_set_again() -> None:
    checks = [DAY // 2, DAY]
    log = _run(
        [
            {
                "action": "sleep",
                "standby": "OFF",
                "code": "",
                "wake_ms": DAY // 4,
                "wakes_ms": checks,
            }
        ]
    )
    set_for = [for_ for _, for_ in _alarms(log)]
    assert set_for[:3] == [DAY // 4, *checks]
    assert set_for[-3:] == [DAY // 4 + 5000, *[c + 5000 for c in checks]]
