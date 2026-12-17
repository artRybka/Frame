"""A museum's collection kept at home, read page after page a few hours a
night and taken up again the next night where it stopped: the Rijksmuseum's
over OAI-PMH (library/rijks_index.py), Paris Musées' over its GraphQL API
(library/paris_index.py) and the Yale Center for British Art's over
OAI-PMH (library/ycba_index.py; Mateusz 2026-12-05: „A może zróbmy to
porządnie”, „Yale - a tu nie możemy zrobić takiego spisu?”).

Until the first reading is whole the museum is asked as before; then its
works are searched at home (:class:`.dumps.DumpIndex`), the index being
the dumps' (:data:`.dumps.SCHEMA`). Every :attr:`PagedIndex.refresh`
seconds what changed since is read again (``since``: the source's own
``from``, or the whole list again where it has none).
"""

from __future__ import annotations

import json
import logging
import os
import sqlite3
import threading
import time
import zlib
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import httpx

from .dumps import NAMES, SCHEMA, DumpIndex, Entry

log = logging.getLogger(__name__)

STATE = """
CREATE TABLE IF NOT EXISTS state (key TEXT PRIMARY KEY, value TEXT);
"""
#: A reading whose place is lost (the source forgot its token) or that
#: failed is not tried again for this long.
FAILED_REST = 3600.0
#: A source that rests a short while (less than what is left of the
#: night's reading) is waited for, at most this many times a night.
RESTS_WAITED = 3
#: The wait after a page that failed (a timeout, a 5xx) while the source
#: does not rest yet (s).
FAILED_WAIT = 120.0


class AnswerError(ValueError):
    """An API's own error said in an answer that came (a 200): waited for
    as a failed page is, not the end of the reading."""


@dataclass
class Page:
    """One answer of the source: records kept, ids taken back, and where
    the next page is ("" after the last)."""

    records: list[dict[str, Any]] = field(default_factory=list)
    #: Ids the museum took back (deleted, or no longer in the set).
    gone: list[str] = field(default_factory=list)
    #: The next page's token; "" after the last.
    token: str = ""
    #: When the source answered (the next reading's ``since``).
    answered: str = ""
    #: How many records the whole list holds.
    size: int | None = None


class PlaceLost(Exception):
    """The source no longer knows the reading's token: it starts again."""


#: The pages from ``token`` (else from the start, changed ``since`` when
#: given), one request each.
Pages = Callable[[httpx.Client, str, str], Iterator[Page]]


class Store:
    """The file a reading writes to: the works and where the reading is."""

    def __init__(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        fresh = not path.is_file()
        self.db = sqlite3.connect(path, timeout=30)
        if fresh:
            self.db.executescript(SCHEMA)
        self.db.executescript(STATE)
        self.db.commit()

    def get(self, key: str) -> str:
        row = self.db.execute("SELECT value FROM state WHERE key = ?", (key,)).fetchone()
        return str(row[0]) if row else ""

    def set(self, **values: str | None) -> None:
        for key, value in values.items():
            if value is None:
                self.db.execute("DELETE FROM state WHERE key = ?", (key,))
            else:
                self.db.execute("REPLACE INTO state VALUES (?, ?)", (key, value))

    def _drop(self, n: int) -> None:
        self.db.execute("DELETE FROM kinds WHERE n = ?", (n,))
        self.db.execute("DELETE FROM texts WHERE rowid = ?", (n,))

    def put(self, entry: Entry) -> None:
        row = self.db.execute("SELECT n FROM works WHERE id = ?", (entry.id,)).fetchone()
        values = (
            entry.year,
            int(entry.highlight),
            int(entry.private),
            entry.rank,
            zlib.compress(
                json.dumps(entry.record, separators=(",", ":"), ensure_ascii=False).encode()
            ),
        )
        if row:
            n = int(row[0])
            self._drop(n)
            self.db.execute(
                "UPDATE works SET year=?, highlight=?, private=?, rank=?, record=? WHERE n=?",
                (*values, n),
            )
        else:
            cursor = self.db.execute(
                "INSERT INTO works (id, year, highlight, private, rank, record)"
                " VALUES (?,?,?,?,?,?)",
                (entry.id, *values),
            )
            n = int(cursor.lastrowid or 0)
        self.db.executemany(
            "INSERT INTO kinds VALUES (?,?)", [(n, k) for k in dict.fromkeys(entry.kinds) if k]
        )
        self.db.execute(
            f"INSERT INTO texts (rowid, {', '.join(NAMES)}) VALUES (?{', ?' * len(NAMES)})",
            (n, *(entry.texts.get(name, "") or "" for name in NAMES)),
        )

    def remove(self, work: str) -> None:
        row = self.db.execute("SELECT n FROM works WHERE id = ?", (work,)).fetchone()
        if row:
            self._drop(int(row[0]))
            self.db.execute("DELETE FROM works WHERE n = ?", (int(row[0]),))

    def count(self) -> int:
        return int(self.db.execute("SELECT count(*) FROM works").fetchone()[0])

    def commit(self) -> None:
        self.db.commit()

    def close(self) -> None:
        self.db.close()


class PagedIndex:
    """One source's index, read a few hours at a time: ``pages`` gives its
    pages, ``entry`` makes a record the index's entry (None: not one to
    show, and it is taken out)."""

    def __init__(
        self,
        key: str,
        pages: Pages,
        entry: Callable[[dict[str, Any]], Entry | None],
        *,
        night_seconds: float,
        pause: float,
        refresh: float = 60 * 24 * 3600,
    ) -> None:
        self.key = key
        self.pages = pages
        self.entry = entry
        self.night_seconds = night_seconds
        self.pause = pause
        self.refresh = refresh
        self.lock = threading.Lock()
        self.reading = False
        self.failed_at = 0.0
        self.failed_why = ""
        self._open: dict[Path, tuple[float, DumpIndex]] = {}
        #: The data folder last asked about: whether a source stands in for
        #: its museum's walled search (``museums.walled_off``) is asked
        #: without one.
        self.folder: Path | None = None

    def index_path(self, folder: Path) -> Path:
        """The index searched (there once the first reading is whole)."""
        return folder / "dumps" / f"{self.key}.sqlite"

    def reading_path(self, folder: Path) -> Path:
        """The first reading, until it is whole."""
        return folder / "dumps" / f"{self.key}.reading.sqlite"

    def get(self, folder: Path) -> DumpIndex | None:
        """The index under ``folder``; None until the first reading is whole."""
        self.folder = folder
        path = self.index_path(folder)
        if not path.is_file():
            return None
        stamp = path.stat().st_mtime
        with self.lock:
            kept = self._open.get(path)
            if kept is None or kept[0] != stamp:  # written to meanwhile
                try:
                    kept = (stamp, DumpIndex(path))
                except sqlite3.Error as err:
                    log.warning("%s: index not opened: %s", self.key, err)
                    return None
                self._open[path] = kept
            return kept[1]

    def ready(self) -> bool:
        """Whether the last folder asked about has a whole index."""
        return self.folder is not None and self.index_path(self.folder).is_file()

    def due(self, folder: Path, now: float | None = None) -> bool:
        """Whether there is reading to do: the first, unfinished, or the
        changes after :attr:`refresh`."""
        path = self.index_path(folder)
        if not path.is_file():
            return True
        try:
            with sqlite3.connect(f"file:{path}?mode=ro", uri=True) as db:
                rows = dict(db.execute("SELECT key, value FROM state").fetchall())
        except sqlite3.Error:
            return False
        if rows.get("token"):
            return True
        read = rows.get("read_at", "")
        return not read or (now or time.time()) - float(read) >= self.refresh

    def read(
        self,
        folder: Path,
        go: Callable[[], bool],
        pause: Callable[[float], bool],
        seconds: float | None = None,
        http: httpx.Client | None = None,
    ) -> int:
        """Reads pages for ``seconds`` at most (:attr:`night_seconds`), while
        ``go()`` (the night's quiet) lets it, ``pause`` between them; takes
        up the last reading where it stopped. Returns how many pages it
        read."""
        self.folder = folder
        if not self.due(folder):
            return 0
        with self.lock:
            if self.reading or time.time() - self.failed_at < FAILED_REST:
                return 0
            self.reading = True
        try:
            wait = self.night_seconds if seconds is None else seconds
            return self._read(folder, go, pause, wait, http)
        except PlaceLost as err:
            # Its place lost: the reading starts again (what it wrote stays).
            log.warning("%s: %s; the reading starts again", self.key, err)
            store = Store(self._path(folder))
            store.set(token=None)
            store.commit()
            store.close()
            return 0
        except Exception as err:
            log.exception("%s: reading the collection failed", self.key)
            self.failed_at = time.time()
            self.failed_why = f"{type(err).__name__}: {err}"
            return 0
        finally:
            self.reading = False

    def _read(
        self,
        folder: Path,
        go: Callable[[], bool],
        pause: Callable[[float], bool],
        seconds: float,
        http: httpx.Client | None,
    ) -> int:
        from .hosts import Resting
        from .museums import client

        live = self.index_path(folder)
        path = self._path(folder)
        store = Store(path)
        until = time.monotonic() + seconds
        done = 0
        started = time.monotonic()
        try:
            token = store.get("token")
            since = store.get("since") if token else store.get("next_since")
            if not token:
                store.set(since=since, started=None)
            with http or client() as session:
                rests = 0
                while True:
                    try:
                        for page in self.pages(session, since, token):
                            for kept in page.records:
                                found = self.entry(kept)
                                if found is None:
                                    store.remove(str(kept.get("id") or ""))
                                else:
                                    store.put(found)
                            for work in page.gone:
                                store.remove(work)
                            done += 1
                            if not store.get("started"):
                                store.set(started=page.answered)
                            if page.size is not None:
                                store.set(size=str(page.size))
                            store.set(token=page.token or None)
                            store.commit()
                            if not page.token:
                                self._finish(store, path, live)
                                return done
                            if time.monotonic() >= until or not pause(self.pause) or not go():
                                break
                        break
                    except (
                        Resting,
                        httpx.TimeoutException,
                        httpx.HTTPStatusError,
                        AnswerError,
                    ) as err:
                        # AnswerError: an API's own error in a 200 answer
                        # (Paris Musées' "Internal server error", which
                        # ended its reading for an hour, 2026-12-16).
                        # Its quota spent, it rests, or it failed for a while
                        # (Paris Musées' 502 of 2026-12-08 ended a night's
                        # reading at its first request).
                        if isinstance(err, httpx.HTTPStatusError) and (
                            err.response.status_code < 500
                        ):
                            raise
                        log.info("%s: %s", self.key, err)
                        left = 0.0 if isinstance(err, AnswerError) else _rest_left(err)
                        if left == 0 and not isinstance(err, Resting):
                            left = FAILED_WAIT
                        rests += 1
                        if (
                            left is None
                            or not left
                            or rests > RESTS_WAITED
                            or time.monotonic() + left >= until
                            or not pause(left + 1.0)
                            or not go()
                        ):
                            break
                        token = store.get("token")
                        since = store.get("since")
            log.info(
                "%s: %d pages read in %.0f s (%d works), the rest another night",
                self.key,
                done,
                time.monotonic() - started,
                store.count(),
            )
        finally:
            store.close()
        return done

    def _path(self, folder: Path) -> Path:
        """The file a reading writes to: the index, else the first reading."""
        live = self.index_path(folder)
        return live if live.is_file() else self.reading_path(folder)

    def _finish(self, store: Store, path: Path, live: Path) -> None:
        """A reading whole: the next reads what changed since it began."""
        store.set(next_since=store.get("started"), read_at=str(time.time()), token=None)
        store.db.execute("INSERT INTO texts (texts) VALUES ('optimize')")
        store.commit()
        count = store.count()
        log.info("%s: the collection read whole, %d works indexed", self.key, count)
        if path != live:
            store.close()
            os.replace(path, live)
        else:
            os.utime(live)

    def state(self, folder: Path) -> dict[str, Any]:
        """For ``/api/debug/dumps``: whether there is an index, how far the
        reading is, why the last failed."""
        live = self.index_path(folder)
        path = live if live.is_file() else self.reading_path(folder)
        state: dict[str, Any] = {"key": self.key, "index": live.is_file(), "building": self.reading}
        if self.failed_why:
            state["failed"] = self.failed_why
            state["failed_at"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(self.failed_at))
        if path.is_file():
            state["bytes"] = path.stat().st_size
            try:
                with sqlite3.connect(f"file:{path}?mode=ro", uri=True) as db:
                    state["works"] = db.execute("SELECT count(*) FROM works").fetchone()[0]
                    rows = dict(db.execute("SELECT key, value FROM state").fetchall())
            except sqlite3.Error as err:
                state["unreadable"] = str(err)
                return state
            state["reading"] = bool(rows.get("token"))
            state["records"] = rows.get("size")
            if rows.get("read_at"):
                state["built"] = time.strftime(
                    "%Y-%m-%dT%H:%M:%SZ", time.gmtime(float(rows["read_at"]))
                )
        return state

    def read_now(
        self, folder: Path, go: Callable[[], bool], pause: Callable[[float], bool]
    ) -> bool:
        """A reading started now, in the background (the owner's test,
        ``/api/debug/dumps/<key>``); False while one runs."""
        if self.reading:
            return False
        self.failed_at = 0.0
        threading.Thread(
            target=self.read, args=(folder, go, pause), name=f"{self.key}-index", daemon=True
        ).start()
        return True


def _rest_left(err: Exception) -> float | None:
    """Seconds until the host that rests is asked again, when only a rest
    (not a spent quota) stopped a reading: Paris Musées' index came up on
    2026-12-06 one minute before the end of a ten-minute rest, read nothing
    and waited for the next night."""
    from .hosts import OverBudget, guard, part

    if isinstance(err, OverBudget):
        return None

    try:
        url = err.request.url  # type: ignore[attr-defined]
    except (AttributeError, RuntimeError):
        return None
    return max(guard.resting(url.host), guard.resting(part(url)))
