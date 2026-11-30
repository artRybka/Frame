"""How much memory the server takes, and how much the machine has left.

The catalogue lives in memory (about 2.2 GB for 117 thousand works, the
audit of 2026-11-14). On a NAS with little memory the system moves part of
it to the disk (swap), and then everything is many times slower with
nothing in the log to say why: this reading says it
(``GET /api/debug/memory``, the owner's). Linux only; elsewhere the
numbers are missing.
"""

from __future__ import annotations

import contextlib
import gc
import logging
import queue
import threading
import time
from collections.abc import Callable, Iterator
from pathlib import Path

log = logging.getLogger(__name__)

_PROCESS = {"VmRSS": "resident", "VmHWM": "resident_peak", "VmSwap": "swapped"}
_MACHINE = {
    "MemTotal": "total",
    "MemAvailable": "available",
    "SwapTotal": "swap_total",
    "SwapFree": "swap_free",
}
#: The container's own limit and use (cgroup v2), when it has one.
_CONTAINER = {"memory.max": "limit", "memory.current": "used", "memory.swap.current": "swapped"}


def _kb_lines(path: Path, names: dict[str, str]) -> dict[str, int]:
    """``Name:   123 kB`` lines of ``path`` as megabytes, under our names."""
    found: dict[str, int] = {}
    try:
        text = path.read_text()
    except OSError:
        return found
    for line in text.splitlines():
        name, _, rest = line.partition(":")
        parts = rest.split()
        if name in names and parts and parts[0].isdigit():
            found[names[name]] = int(parts[0]) // 1024
    return found


def reading(proc: Path = Path("/proc"), cgroup: Path = Path("/sys/fs/cgroup")) -> dict[str, object]:
    """The process's memory, the machine's and the container's, in MB."""
    container: dict[str, int] = {}
    for file, name in _CONTAINER.items():
        try:
            text = (cgroup / file).read_text().strip()
        except OSError:
            continue
        if text.isdigit():  # "max": no limit
            container[name] = int(text) // (1024 * 1024)
    return {
        "process_mb": _kb_lines(proc / "self" / "status", _PROCESS),
        "machine_mb": _kb_lines(proc / "meminfo", _MACHINE),
        "container_mb": container,
    }


# -- finding where it goes (2026-11-21) ----------------------------------------------------

#: How often :class:`MemoryLog` hands free memory back and writes its line.
LOG_EVERY = 600.0


def trim() -> bool:
    """glibc's free memory handed back to the system (``malloc_trim``);
    False where there is no glibc. A day after 1.145.295 the server held
    8.3 GB with 3.4 GB of it in swap, untouched (2026-11-21): freed but
    kept, or still held? A trim that frees gigabytes says the first."""
    import ctypes
    import ctypes.util

    name = ctypes.util.find_library("c")
    if not name:
        return False
    try:
        libc = ctypes.CDLL(name)
        trim_fn = libc.malloc_trim
    except (OSError, AttributeError):
        return False
    trim_fn.argtypes = [ctypes.c_size_t]
    trim_fn.restype = ctypes.c_int
    trim_fn(0)
    return True


def census(top: int = 30) -> list[dict[str, object]]:
    """Python's objects by type, the most numerous first, with their own
    sizes (not what they hold). Goes through every object: seconds with the
    catalogue in memory, the owner's question only."""
    import sys

    counts: dict[str, list[int]] = {}
    with _all_in_reach():
        for obj in gc.get_objects():
            name = type(obj).__qualname__
            entry = counts.get(name)
            if entry is None:
                entry = counts[name] = [0, 0]
            entry[0] += 1
            with contextlib.suppress(TypeError):
                entry[1] += sys.getsizeof(obj)
    ranked = sorted(counts.items(), key=lambda kv: kv[1][1], reverse=True)[:top]
    return [
        {"type": name, "count": n, "mb": round(size / 1048576, 1)} for name, (n, size) in ranked
    ]


# -- the collector's pauses (2026-11-30) ---------------------------------------------------
#
# Python's collector of cycles stops every thread while it looks through the
# objects it tracks, and now and then it looks through all of them. With the
# catalogue in memory that is 5.8 million objects that never go: 2.6 to
# 3.8 s of nothing answered each time (261 000 works, measured on a copy of
# his catalogue; the NAS's log of 2026-11-23…30 has the event loop standing
# for 5 s and more with nothing running on it). What is in memory once the
# server has started stays there, so it is set aside (``gc.freeze``): the
# collector looks through what came since and no more, 0.02 to 0.3 s in the
# same work. Objects set aside are still freed when nothing holds them (the
# indexes made anew ten times over left the process as large as it was);
# only a cycle of them is not found until all are looked through again
# (:func:`settle` with ``whole``), which the server does once a night, and
# says in the log how many it freed.
#
# Only in the server itself (:func:`settling`): a test's objects are its own.

#: A collection that stopped every thread this long is written in the log.
PAUSE_LOGGED = 0.5
#: A settling as long as this has its own line in the log.
SETTLE_LOGGED = 0.1
#: All of it is looked through again (cycles among what was set aside) no
#: more often than this.
WHOLE_EVERY = 20 * 3600.0

_settling = False
#: One settling, or one census, at a time.
_settle_lock = threading.Lock()
_whole_at = 0.0
#: Pauses to write: the collector's callback writes nothing itself (it runs
#: wherever a collection began, also inside the logging's own code).
_pauses: queue.SimpleQueue[tuple[float, int, int] | None] = queue.SimpleQueue()
_began = 0.0


def settling(on: bool = True) -> None:
    """From now on :func:`settle` does its work, and the collector's long
    pauses are written in the log. The server's own start switches it on."""
    global _settling, _whole_at
    if on == _settling:
        return
    _settling = on
    if on:
        _whole_at = time.monotonic()
        gc.callbacks.append(_watch)
        threading.Thread(target=_tell, name="memory-pauses", daemon=True).start()
    else:
        with contextlib.suppress(ValueError):
            gc.callbacks.remove(_watch)
        _pauses.put(None)
        gc.unfreeze()


def _watch(phase: str, info: dict[str, int]) -> None:
    """The collector's callback: how long each collection took. One runs at
    a time, so one start is enough to remember."""
    global _began
    if phase == "start":
        _began = time.perf_counter()
        return
    took = time.perf_counter() - _began
    if took >= PAUSE_LOGGED:
        _pauses.put((took, info.get("generation", -1), info.get("collected", 0)))


def _tell() -> None:
    while (pause := _pauses.get()) is not None:
        took, generation, collected = pause
        log.warning(
            "memory: the collector stopped every thread for %.1f s "
            "(generation %d, %d objects freed)",
            took,
            generation,
            collected,
        )


@contextlib.contextmanager
def uncollected(why: str) -> Iterator[None]:
    """No collections meanwhile: for the catalogue's first read, which
    makes millions of objects that all stay. The collector looked through
    what was read so far again and again, 7.5 s of the 20.6 s 261 000
    works took to read; the read leaves 36 objects in cycles behind.

    What is there at the end is set aside as it is (:func:`settle` with no
    look) before the collector is let on again: let on first, its next
    look, a small one, went through everything just read (1.2 s)."""
    if not _settling or not gc.isenabled():
        yield
        return
    gc.disable()
    try:
        yield
    finally:
        settle(why, look=False)
        gc.enable()


def settle(why: str, whole: bool = False, look: bool = True) -> float | None:
    """What is in memory now is counted as staying: the collector does not
    look through it again. First it looks once through what came since the
    last time (``look`` False: not even that, after a read known to leave
    no cycles). ``whole``: through everything, what was set aside before
    too (as long as one of the old pauses: for the night). Returns how
    long every thread stood, None where nothing is settled (a test)."""
    global _whole_at
    if not _settling:
        return None
    with _settle_lock:
        started = time.perf_counter()
        if whole:
            gc.unfreeze()
            _whole_at = time.monotonic()
        freed = gc.collect() if look or whole else 0
        gc.freeze()
        took = time.perf_counter() - started
    # Every ten minutes with nothing to tell: not a line each time.
    log.log(
        logging.INFO if whole or freed or took >= SETTLE_LOGGED else logging.DEBUG,
        "memory: settled after %s in %.2f s (%d objects freed%s)",
        why,
        took,
        freed,
        ", all looked through" if whole else "",
    )
    return took


def whole_due() -> bool:
    """Whether it is time to look through everything again (:data:`WHOLE_EVERY`)."""
    return _settling and time.monotonic() - _whole_at >= WHOLE_EVERY


@contextlib.contextmanager
def _all_in_reach() -> Iterator[None]:
    """Every object where ``gc.get_objects`` finds it, for a census: those
    set aside are not among them otherwise. With the collector off
    meanwhile: back among the others, they would all be looked through."""
    if not _settling:
        yield
        return
    with _settle_lock:
        was = gc.isenabled()
        gc.disable()
        gc.unfreeze()
        try:
            yield
        finally:
            gc.freeze()
            if was:
                gc.enable()


class MemoryLog:
    """A line in the log every :data:`LOG_EVERY` seconds: the process's
    memory, the machine's and what ``parts`` say (works, indexes, the
    model), so a day's log shows when it grew and beside what.

    ``quiet``: whether nobody is waiting for the server now (the night):
    the time to look through everything in memory again (:func:`settle`)."""

    def __init__(
        self,
        parts: Callable[[], dict[str, object]],
        every: float = LOG_EVERY,
        quiet: Callable[[], bool] | None = None,
    ) -> None:
        self.parts = parts
        self.every = every
        self.quiet = quiet
        self._stop = threading.Event()

    def start(self) -> None:
        threading.Thread(target=self._run, name="memory-log", daemon=True).start()

    def stop(self) -> None:
        self._stop.set()

    def line(self) -> str:
        now = reading()
        process = now["process_mb"]
        machine = now["machine_mb"]
        assert isinstance(process, dict) and isinstance(machine, dict)
        try:
            parts = self.parts()
        except Exception as err:  # a part read mid-change: the numbers still
            parts = {"parts": f"unread ({err})"}
        said = " ".join(f"{k}={v}" for k, v in parts.items())
        return (
            f"memory: resident {process.get('resident', '?')} MB "
            f"(peak {process.get('resident_peak', '?')}), "
            f"swapped {process.get('swapped', '?')} MB, "
            f"machine available {machine.get('available', '?')} MB; {said}"
        )

    def round(self) -> str:
        """Free memory handed back (:func:`trim`), then the line, with what
        the trim gave. Right after a start of 1.145.296 a trim took the
        process from 5.85 to 4.98 GB in 0.24 s (2026-11-21): glibc kept what
        the start's work had freed, and kept more as the day's big passing
        arrays (SigLIP's teaching, pictures decoded) came and went."""
        # What came to stay since the last round is set aside first (a
        # part made anew, a kind of notes first read): see settle().
        whole = whole_due() and (self.quiet is None or self._quiet())
        settle("ten minutes" if not whole else "a day", whole=whole)
        before = _resident()
        trimmed = trim()
        line = self.line()
        after = _resident()
        if trimmed and before is not None and after is not None:
            line += f" trimmed={before - after}MB"
        if _settling:
            line += f" set_aside={gc.get_freeze_count()}"
        return line

    def _quiet(self) -> bool:
        assert self.quiet is not None
        try:
            return self.quiet()
        except Exception:  # the settings read mid-change: next round
            return False

    def _run(self) -> None:
        while not self._stop.wait(self.every):
            log.info("%s", self.round())


def _resident() -> int | None:
    process = reading()["process_mb"]
    assert isinstance(process, dict)
    value = process.get("resident")
    return value if isinstance(value, int) else None


#: The longest an allocation trace runs (:class:`Trace`).
TRACE_MOST = 3600.0


class Trace:
    """Where memory is taken, between two moments: Python's tracemalloc
    from :meth:`begin` (numpy's arrays included, which the census cannot
    see) until :meth:`report`, the places that took most since then.
    Things go a little slower while it runs, so it stops itself after
    :data:`TRACE_MOST`. In two hours after a start of 1.145.298 the process
    grew from 5.2 to 8.0 GB while Python's objects stayed at 1.3 GB and a
    trim gave back 0.9 GB (2026-11-21)."""

    def __init__(self) -> None:
        self._first: object = None
        self._began = 0.0
        self._lock = threading.Lock()
        self._timer: threading.Timer | None = None

    def begin(self, frames: int = 8, most: float = TRACE_MOST) -> None:
        import time
        import tracemalloc

        with self._lock:
            if not tracemalloc.is_tracing():
                tracemalloc.start(frames)
            self._first = tracemalloc.take_snapshot()
            self._began = time.monotonic()
            if self._timer is not None:
                self._timer.cancel()
            self._timer = threading.Timer(most, self.end)
            self._timer.daemon = True
            self._timer.start()

    def end(self) -> None:
        import tracemalloc

        with self._lock:
            self._first = None
            if self._timer is not None:
                self._timer.cancel()
                self._timer = None
            tracemalloc.stop()

    def report(self, top: int = 25) -> dict[str, object]:
        """The places whose memory grew most since :meth:`begin`, by their
        call chain's last frames (``running`` False: no trace)."""
        import time
        import tracemalloc

        with self._lock:
            first = self._first
            if first is None or not tracemalloc.is_tracing():
                return {"running": False}
            now = tracemalloc.take_snapshot()
            minutes = (time.monotonic() - self._began) / 60
        assert isinstance(first, tracemalloc.Snapshot)
        grown = now.compare_to(first, "traceback")
        traced, peak = tracemalloc.get_traced_memory()
        return {
            "running": True,
            "minutes": round(minutes, 1),
            "traced_mb": traced >> 20,
            "peak_mb": peak >> 20,
            "grown": [
                {
                    "mb": round(stat.size_diff / 1048576, 1),
                    "count": stat.count_diff,
                    "at": [
                        f"{f.filename.rsplit('site-packages/', 1)[-1]}:{f.lineno}"
                        for f in stat.traceback
                    ][-6:],
                }
                for stat in grown[:top]
            ],
        }
