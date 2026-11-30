from __future__ import annotations

import threading
import time

from frame_server import sampler


def _busy(until: float) -> None:
    n = 0
    while time.monotonic() < until:
        n += 1


def test_the_busy_thread_is_found() -> None:
    worker = threading.Thread(target=_busy, args=(time.monotonic() + 1.0,), name="busy-one")
    worker.start()
    found = sampler.sample(0.4, every=0.005)
    worker.join()
    assert found["samples"] > 10
    assert "busy-one" in dict(found["threads"])
    assert any("_busy" in line for line, _ in found["within"])
