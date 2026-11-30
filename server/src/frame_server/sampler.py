"""What the server's threads are doing, sampled for a while: the lines they
were found in most often (``GET /api/debug/profile``). Made to find where a
slow answer spends its time on the NAS, where no profiler can be attached
(2026-11-30: ``GET /api/ai`` took 12 s there and 0.1 s on a copy)."""

from __future__ import annotations

import sys
import threading
import time
from collections import Counter
from typing import Any

#: Longest sampling asked of it, in seconds.
LONGEST = 60.0


def sample(seconds: float, every: float = 0.01, top: int = 40) -> dict[str, Any]:
    """Every ``every`` seconds for ``seconds``, the stack of each thread but
    this one: the lines most often on top ("own") and anywhere in a stack
    ("within"), with how many samples; and the threads by how busy."""
    seconds = min(max(seconds, 0.1), LONGEST)
    me = threading.get_ident()
    names = {t.ident: t.name for t in threading.enumerate()}
    own: Counter[str] = Counter()
    within: Counter[str] = Counter()
    stacks: Counter[str] = Counter()
    threads: Counter[str] = Counter()
    samples = 0
    ends = time.monotonic() + seconds
    while time.monotonic() < ends:
        samples += 1
        for ident, frame in sys._current_frames().items():
            if ident == me:
                continue
            lines: list[str] = []
            f: Any = frame
            while f is not None:
                code = f.f_code
                lines.append(f"{_short(code.co_filename)}:{f.f_lineno} {code.co_name}")
                f = f.f_back
            if _idle(lines[0]):
                continue
            threads[names.get(ident) or str(ident)] += 1
            own[lines[0]] += 1
            within.update(set(lines))
            stacks[" < ".join(lines[:8])] += 1
        time.sleep(every)
    return {
        "seconds": seconds,
        "samples": samples,
        "threads": threads.most_common(top),
        "own": own.most_common(top),
        "within": within.most_common(top),
        "stacks": stacks.most_common(min(top, 15)),
    }


def _short(path: str) -> str:
    for mark in ("/frame_server/", "/site-packages/", "/lib/python"):
        at = path.find(mark)
        if at >= 0:
            return path[at + 1 :]
    return path


def _idle(top: str) -> bool:
    """A thread waiting (a lock, a queue, a socket, a sleep): not work."""
    return any(
        word in top
        for word in (" wait", " select", " sleep", " accept", " recv", " _worker", " get", " poll")
    )
