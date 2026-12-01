"""One work under other titles, and details of works, told by their pictures.

Copies of a work are grouped by their titles (``duplicates``), but the
sources name one painting in their own languages: Vermeer's "Lekcja muzyki"
on Commons, "The music lesson" on WikiArt, "Die Malkunst" on Europeana for
"The Art of Painting"; and Commons keeps details of works as files of their
own, under the work's title ("Alegoria malarstwa", a strip of the painting)
or another (a search for Vermeer showed 71 works in 134 pictures, 23 of
them details; Mateusz 2026-11-09).

So the pictures of each artist's works are laid over each other, the way
``sharper`` tells a copy (``likeness``: ORB keypoints of the thumbnails
under one mapping). Two pictures of one work become one work in the
catalogue (``Item.copy_of``: the copies of a work all name one of them).
A picture that is only part of another, while that other is surely the
whole (a museum's own picture, or one that another copy shows whole), is a
detail (``Item.detail_of``), left out like any copy (``verdict.COPIES``).
A picture of a work with more around it (a frame) is no detail: when it is
not clear which of two is the whole, they are only copies.

Each picture is looked at once (``Item.twins_seen``), against the works of
its artist (one person by ``artists.known_names``, else the surname; the
first one named for "attributed to X / after Y"), at night and for the
artists of a search right after it.

A detail far smaller than its work is lost in a thumbnail: a head of "The
Night Watch" on Commons is 1/200 of the painting, 40 px of its thumbnail
(15 such heads, a shield, a drummer and a hand in Szukaj, Mateusz
2026-11-09). So a picture nothing was found for is also laid over the large
picture of each surely whole work of its artist whose titles share a word
with its own ("The Nightwatch Jan Brughman", "The Night Watch"), in windows
at up to three sizes (``large_keypoints``); a picture whose pairs were not
all laid over for want of time or downloads is tried again next round
(``Item.twins_large``). The other way round, a large photograph with a
work whole inside it and much around (its frame, the museum's wall) is a
photograph of the work (``Item.scene_of``), left out like a detail.

One scan under two makers' names ("Johannes Vermeer van Delft", a
misattribution) never meets in one artist's works: each picture's hash
(``picture_hash``) is laid against every other's, and two that close whose
thumbnails lie over each other whole are copies; two museums' own works
never become one, not even through a third picture.

What the pictures cannot settle is kept for the judge (``suspects``): two
pictures that lie over each other without a rule for how (not one picture
whole, a part of a work not surely whole, a frame), and two hashes that
close whose pictures do not lie over each other whole (one scan in two
colours, a print after a painting). A model judges them at night
(``ai.twins_judge.NightJudge``), and :meth:`Twins.apply` writes what it
found.
"""

from __future__ import annotations

import logging
import math
import re
import threading
import time
from collections import OrderedDict, defaultdict
from collections.abc import Callable, Iterable, Iterator, Mapping
from concurrent.futures import ThreadPoolExecutor
from concurrent.futures import wait as wait_for
from contextlib import contextmanager
from datetime import UTC, datetime
from functools import lru_cache
from itertools import pairwise
from typing import TYPE_CHECKING, Any

import numpy as np

from ..imaging.layout import load_image
from .artists import known_names
from .duplicates import STOPWORDS, better, surname
from .images import Gone
from .likeness import (
    FEATURES,
    SAME,
    WHOLE_COVER,
    WHOLE_MATCHES,
    WHOLE_TURN,
    Keypoints,
    cover,
    inside,
    keypoints,
    mapping,
    turn,
)
from .models import COLLECTIONS, Item, ItemKind
from .phrases import fold
from .picture_hash import NONE as NO_HASH
from .picture_hash import distances as hash_distances
from .picture_hash import picture_hash
from .picture_hash import words as hash_words
from .tidy_log import TidyLog
from .verdict import Place, against

if TYPE_CHECKING:
    from pathlib import Path

    from PIL import Image

    from .images import ImageCache
    from .repo import Library

log = logging.getLogger(__name__)

#: Bump when the look changes, so every picture is looked at again (3: the
#: pairs the pictures cannot settle are kept for the judge).
VERSION = 3
#: A picture this many times smaller than the part of another it matches
#: (by area) is a detail of it (when that other is surely whole) ...
DETAIL = 1.3
#: ... while two pictures within this of each other are one picture whole.
WHOLE = 1.15
#: Copies of one work cover each other at least this much (intersection
#: over union; a frame or a margin around one of them leaves less) ...
COPY_COVER = 0.5
#: ... and are turned no more than this (degrees).
COPY_TURN = 5.0
#: Years of copies of one work as their sources date them (begun,
#: finished, "ca."): Vermeer's "Young Woman with a Water Pitcher" is 1657
#: at the Met, 1662 on Commons.
YEAR_SLACK = 10
#: Pairs laid over each other for one artist in one round at most: the
#: rest of their new pictures wait for the next.
PAIRS_A_ROUND = 60_000
#: A search's artists are looked at for this long at most (seconds), ...
SEARCH_BUDGET = 120.0
#: ... once the app has had this long to fetch the thumbnails of what it
#: found (seconds; a picture without one is looked at another time).
SEARCH_DELAY = 20.0
#: Thumbnails a round fetches itself for new pictures without one.
THUMBS_A_ROUND = 200
#: At night: this long at most (seconds), a quiet moment between artists.
NIGHT_BUDGET = 2400.0
#: The rank of a work nobody cares about (``cared``).
REST = 2
#: An artist with more works than this is not looked at ("Unknown" under
#: another spelling, a school): too many pairs to tell anything.
MAX_WORKS = 4000
#: Long sides a work's large picture is looked at in for details too small
#: for its thumbnail, ...
LARGE_SIDES = (1600, 3200, 4800)
#: ... in windows of this side, overlapping by half (keypoints spread over
#: the whole picture, not only its busiest part).
WINDOW = 800
#: Keypoints looked for in each window: a detail's part of the picture
#: must hold enough of them (a head of "The Night Watch" is 1/200 of it).
WINDOW_FEATURES = 4 * FEATURES
#: A detail laid over the large picture stays within it, by this much of
#: its sides.
EDGE = 0.04
#: Pairs laid over each other that way in one round at most, ...
LARGE_PAIRS = 300
#: ... and large pictures downloaded for them in one round of all the
#: artists at night (those the frame has shown are here already), or for
#: a search's. A picture whose pairs were not all laid over for want of
#: these or of time is tried again next round (``Item.twins_large``).
LARGE_DOWNLOADS = 120
SEARCH_DOWNLOADS = 40
#: Bump when the look in large pictures changes.
LARGE_VERSION = 1
#: Two pictures' hashes (``picture_hash``) this close (bits of 256) are
#: laid over each other whoever the sources say made them: one scan is
#: 6-37 apart, other works 107 and more (Vermeer, 2026-11-10), ...
HASH_NEAR = 48
#: ... that many pairs a round at most.
HASH_PAIRS = 2000
#: A work's picture smaller than this (long side) says no more than its
#: thumbnail.
LARGE_MIN = 1600
#: The pairs the pictures cannot settle, for the judge (library state):
#: ``"<a>|<b>"`` (ids in order, :func:`pair_key`) -> ``{"why": "fit" |
#: "hash", "at": iso}``, the newest :data:`SUSPECTS_MAX`.
SUSPECTS_KEY = "twins_suspects"
#: Pairs the owner said are not one work, nor a part of the other ("To nie
#: to samo"): never joined again (``pair_key``).
APART_KEY = "twins_apart"
SUSPECTS_MAX = 3000
#: What the judge may write (:meth:`Twins.apply`).
APPLIED = ("same", "b_detail_of_a", "b_photo_of_a", "a_detail_of_b", "a_photo_of_b")
#: A search's works the library does not hold are laid over the held works
#: of their artist before Szukaj shows them (:meth:`Twins.shown`): a work
#: held under one title came again from WikiArt under another (van Gogh's
#: "Terrace of a Cafe on Montmartre", 2026-11-22). For this long at most
#: (seconds), ...
SHOWN_BUDGET = 3.0
#: ... their thumbnails fetched for it at most this many at once (the app
#: asks for them right after, from here), ...
SHOWN_FETCHERS = 8
#: ... each laid over this many works at most: those whose titles share a
#: word with its own first, then those hashed near, then those dated a year
#: apart at most.
SHOWN_PAIRS = 24
#: Keypoints of thumbnails kept for the next search (by id).
SHOWN_KEPT = 4000
#: The held works by artist are made again no more often (seconds).
SHOWN_INDEX_AGE = 120.0
#: A new picture is laid first over the works nearest it by their look
#: (SigLIP's numbers, :mod:`frame_server.seen`), of any artist: at most
#: this many. Every one of the 37 pairs of copies among van Gogh's 981
#: works lay within each other's nearest twelve (the farthest 0.863), so a
#: copy is found in under a second, not after the artist's other works
#: (Mateusz 2026-12-01, card "A+B: naprawa i sito odcisku").
NEAREST = 12
#: ... new pictures laid over them in one round at most.
NEAREST_A_ROUND = 300
#: Two pictures this near by their look that their thumbnails did not make
#: one work go to the judge at once, not at night. Never written by the
#: look alone: versions of one painting are as near (van Gogh's three
#: "Bedrooms" 0.97-0.999, the Sunflowers of twelve and fifteen 0.98),
#: copies from small scans as far as 0.86.
QUICK_NEAR = 0.95
#: Title words too common to tell one work from another.
COMMON_WORDS = STOPWORDS | {
    "portrait",
    "study",
    "studies",
    "landscape",
    "still",
    "painting",
    "picture",
    "detail",
    "details",
    "fragment",
    "untitled",
    "sketch",
    "drawing",
    "young",
    "woman",
    "women",
    "people",
    "children",
    "figure",
    "figures",
    "scene",
    "image",
    "after",
    "their",
    "there",
    "which",
    "under",
    "attributed",
    "przypisywany",
    "wedlug",
    "obraz",
    "portret",
    "kobieta",
    "mezczyzna",
}
#: Where "attributed to X / after Y" stops naming the maker.
_AFTER = re.compile(
    r"\s*(?:/|;|\b(?:after|wedlug|według|wg\.|naar|nach|d'apr[eè]s)\b).*$", re.IGNORECASE
)


def candidate(item: Item) -> bool:
    """A picture of a work that may be a copy or a detail of another."""
    return (
        item.kind == ItemKind.ARTWORK
        and not item.part_of
        and item.look is None
        and not item.detail_of
        and not against(item, Place.COMPARED)
    )


#: A maker's town after their name ("Johannes Vermeer van Delft"), and
#: what museums add in brackets ("(Dutch, Delft 1632–1675 Delft)").
_TOWN = re.compile(r"\s+(?:van|von|de|da|di|del|of)\s+[A-Z][\w'-]+\s*$")
_BRACKETS = re.compile(r"\s*[(\[].*?[)\]]\s*")


def artist_key(artist: str) -> str:
    """Who made it, so that only one artist's works are laid over each
    other: their person in the catalogue, else their surname; "" for nobody.

    A name with a town after it is the person without the town, when the
    catalogue knows no one by the whole of it: "Johannes Vermeer van Delft"
    (Europeana's "Die Malkunst") was "Delft", apart from every other
    Vermeer (Mateusz 2026-11-10); so is one with the museum's remarks in
    brackets ("Johannes Vermeer (Dutch, Delft 1632–1675 Delft)"). One word
    left is no name ("Rembrandt van Rijn" stays whole)."""
    first = _AFTER.sub("", artist).strip()
    if first and surname(first):
        artist = first
    known = known_names()
    person = known.person(artist)
    bare = _BRACKETS.sub(" ", artist.split("\n")[0]).strip()
    short = _TOWN.sub("", bare).strip()
    if short == bare or len(short.split()) < 2:
        short = bare
    # The whole name's own person, unless Wikidata says who the name
    # without its brackets or town is.
    if person is None or person not in known.items:
        for name in dict.fromkeys((bare, short)):
            other = known.person(name)
            if other is not None and (person is None or other in known.items):
                return f"person:{other}"
    if person is not None:
        return f"person:{person}"
    name = surname(short)
    return f"surname:{name}" if name else ""


@lru_cache(maxsize=1 << 16)
def title_words(title: str) -> frozenset[str]:
    """The words of a title that may name its work (folded, five letters or
    more, not :data:`COMMON_WORDS`), and each two next to each other joined
    ("Night Watch" for Commons' "Nightwatch")."""
    found = re.findall(r"[^\W\d_]+", fold(title.split("\n")[0]))
    kept = {w for w in found if len(w) >= 5 and w not in COMMON_WORDS}
    kept.update(
        a + b
        for a, b in pairwise(found)
        if len(a + b) >= 8 and a not in COMMON_WORDS and b not in COMMON_WORDS
    )
    return frozenset(kept)


def _apart(a: Item, b: Item) -> bool:
    """Pairs never looked at: two museums' own works (a museum's work is
    not in another), years too far apart unless their titles share a word
    (a copy dated when it was made, or when its work was cut down)."""
    if a.source in COLLECTIONS and b.source in COLLECTIONS:
        return True
    if a.year is None or b.year is None or abs(a.year - b.year) <= YEAR_SLACK:
        return False
    return not title_words(a.title) & title_words(b.title)


class Fit:
    """How two pictures lie over each other: ``area`` is how many times
    the first's whole is the part of the second it covers (above 1: the
    second is a part of the first); ``inside`` whether the smaller one's
    frame lies within the larger picture."""

    __slots__ = ("area", "cover", "inside", "matches", "turn")

    def __init__(
        self, matches: int, area: float, cover: float, turn: float, inside: bool = False
    ) -> None:
        self.matches = matches
        self.area = area
        self.cover = cover
        self.turn = turn
        self.inside = inside

    @property
    def whole(self) -> bool:
        return 1 / WHOLE <= self.area <= WHOLE

    @property
    def same(self) -> bool:
        """One picture in place of the other: many matches, the frames
        covering each other, hardly turned (``likeness.Likeness.whole``)."""
        return (
            self.matches >= WHOLE_MATCHES
            and self.whole
            and self.cover >= WHOLE_COVER
            and self.turn <= WHOLE_TURN
        )


class _Round:
    """What one look may still spend: large pictures to download and
    thumbnails to fetch."""

    def __init__(self, downloads: int, thumbs: int) -> None:
        self.downloads = downloads
        self.thumbs = thumbs
        #: Pictures no source has a thumbnail of: nothing to look at.
        self.gone: set[str] = set()
        #: Where the round's time went, by step: seconds and how many times
        #: (pictures, pairs, downloads), for the log.
        self.spent: dict[str, float] = defaultdict(float)
        self.counted: dict[str, int] = defaultdict(int)

    @contextmanager
    def timed(self, step: str, count: int = 1) -> Iterator[None]:
        began = time.perf_counter()
        try:
            yield
        finally:
            self.spent[step] += time.perf_counter() - began
            self.counted[step] += count

    def told(self) -> str:
        """ "keypoints 310.2 s (5210), pairs 88.0 s (41200)": the slowest first."""
        steps = sorted(self.spent.items(), key=lambda kv: -kv[1])
        return ", ".join(f"{step} {took:.1f} s ({self.counted[step]})" for step, took in steps)


class Twins:
    """Finds copies and details among each artist's works. Safe to share
    between threads: one round at a time."""

    def __init__(self, library: Library, images: ImageCache) -> None:
        self.library = library
        self.images = images
        self._lock = threading.Lock()
        self._asked: set[str] = set()
        self._asked_lock = threading.Lock()
        self.clock: Callable[[], float] = time.monotonic
        #: Seconds a search's look waits for the app to fetch its thumbnails.
        self.search_delay = SEARCH_DELAY
        self._round = _Round(0, 0)
        #: The works cared about, by id: 0 kept, 1 shown (``cared.Cared``);
        #: the night looks at them first (Mateusz 2026-11-11).
        self.cared: Callable[[], Mapping[str, int]] = dict
        #: What was changed, for the owner to look over (``tidy_log``).
        self.log = TidyLog(library)
        #: Szukaj's look (:meth:`shown`): the held works by artist, when
        #: made, and the keypoints and hashes of thumbnails by id.
        self._held: tuple[float, int, dict[str, list[Item]]] | None = None
        self._held_lock = threading.Lock()
        self._points: OrderedDict[str, Keypoints | None] = OrderedDict()
        self._hashed: OrderedDict[str, str] = OrderedDict()
        self._kept_lock = threading.Lock()
        #: The works nearest a work by their look, nearest first, with their
        #: nearness (``Seen.like``); none without SigLIP.
        self.near: Callable[[Item, int], list[tuple[str, float]]] = lambda item, count: []
        #: Pairs very near by their look the pictures left open, judged now
        #: (``ai.twins_judge.NightJudge.now``); called outside the lock.
        self.judge_now: Callable[[list[str]], Any] = lambda keys: None

    # -- when ------------------------------------------------------------------

    def after_search(self, items: Iterable[Item]) -> None:
        """The artists of a search's works looked at in the background, those
        with pictures not looked at yet."""
        due = [
            i
            for i in items
            if (i.twins_seen < VERSION or i.twins_large < LARGE_VERSION or not i.picture_hash)
            and candidate(i)
            and artist_key(i.artist)
        ]
        keys = {artist_key(i.artist) for i in due}
        with self._asked_lock:
            keys -= self._asked
            if not keys:
                return
            self._asked |= keys
        # Their thumbnails here already (works Szukaj showed and took in):
        # looked at now, not after the wait for the app. Two copies taken
        # in were two tiles for two minutes (Mateusz 2026-11-22).
        here = all(self.images.thumb_path(i).is_file() for i in due)
        threading.Thread(
            target=self._search_round, args=(keys, not here), name="twins", daemon=True
        ).start()

    def _search_round(self, keys: set[str], wait: bool = True) -> None:
        try:
            if wait and self.search_delay > 0:
                time.sleep(self.search_delay)
            self.look(keys, budget=SEARCH_BUDGET, downloads=SEARCH_DOWNLOADS)
        except Exception:
            log.exception("twins: a search's artists")
        finally:
            with self._asked_lock:
                self._asked -= keys

    def at_night(self, quiet: Callable[[], bool] = lambda: True) -> int:
        return self.look(None, budget=NIGHT_BUDGET, quiet=quiet)

    # -- Szukaj ------------------------------------------------------------------

    def shown(self, results: list[Item]) -> dict[str, str]:
        """Of a search's ``results`` the library does not hold, those whose
        pictures are one with a held work's (the id of the copy the
        catalogue shows of it) or with another result's (that result's id,
        the better copy). Szukaj leaves them out (``RemoteItem.twin``).

        Titles in other languages never meet ("Gartenlokal auf dem
        Montmartre", "Terrace of a Cafe on Montmartre"), and the nightly
        look (:meth:`look`) sees only works held; so the thumbnails are
        laid over each other here, for :data:`SHOWN_BUDGET` at most, over
        the held works of the artist likeliest to be the same (Mateusz
        2026-11-22)."""
        fresh = [
            r
            for r in results
            if candidate(r) and artist_key(r.artist) and self.library.get(r.id) is None
        ]
        if not fresh:
            return {}
        until = self.clock() + SHOWN_BUDGET
        self._fetch_thumbs(fresh, until)
        here = [r for r in fresh if self.images.thumb_path(r).is_file()]
        if not here:
            return {}
        held = self._held_by_artist()
        kept_apart = self.apart()
        found: dict[str, str] = {}
        for at, item in enumerate(here):
            if self.clock() > until:
                break
            mine = self._points_of(item)
            if mine is None:
                continue
            key = artist_key(item.artist)
            others = [o for o in here[:at] if o.id not in found and artist_key(o.artist) == key]
            answers = {o.id for o in others}
            likely = self._likely(item, held.get(key, []))
            for other in others + likely:
                if self.clock() > until:
                    break
                is_held = other.id not in answers
                if is_held:  # as it is now (copies named since)
                    other = self.library.get(other.id) or other
                if pair_key(item.id, other.id) in kept_apart or _apart(item, other):
                    continue
                theirs = self._points_of(other)
                fit = _fit(mine, theirs) if theirs is not None else None
                if fit is None or not fit.same:
                    continue
                if is_held:
                    if self.library.get(other.id) is None:
                        continue  # gone since the works were listed
                    shown = self.library.twin(other) or other
                    found[item.id] = shown.id
                elif better(item, other):
                    found[other.id] = item.id
                    found.update({k: item.id for k, v in found.items() if v == other.id})
                else:
                    found[item.id] = other.id
                break
        if found:
            log.info(
                "twins: %d of a search's %d works are copies of others", len(found), len(fresh)
            )
        return found

    def _fetch_thumbs(self, items: list[Item], until: float) -> None:
        """The thumbnails of ``items`` not here fetched together, until
        ``until`` at most (those late come for the app all the same)."""
        missing = [i for i in items if not self.images.thumb_path(i).is_file()]
        if not missing:
            return
        pool = ThreadPoolExecutor(max_workers=SHOWN_FETCHERS, thread_name_prefix="twins-shown")
        try:
            jobs = [pool.submit(self.images.ensure_thumb, i, True) for i in missing]
            wait_for(jobs, timeout=max(0.0, until - self.clock()))
        finally:
            pool.shutdown(wait=False, cancel_futures=True)

    def _held_by_artist(self) -> dict[str, list[Item]]:
        """The held works that may be copies, by artist. Once the catalogue
        changed and :data:`SHOWN_INDEX_AGE` has passed they are made again
        in the background (a pass over every work), the last ones serving
        meanwhile; made here only the first time."""
        kept = self._held
        if kept is None:
            with self._held_lock:
                if self._held is None:
                    self._held = self._make_held()
                return self._held[2]
        stale = (
            kept[1] != self.library.catalogue_version and self.clock() - kept[0] >= SHOWN_INDEX_AGE
        )
        if stale and self._held_lock.acquire(blocking=False):

            def remake() -> None:
                try:
                    self._held = self._make_held()
                except Exception:
                    log.exception("twins: the held works by artist")
                finally:
                    self._held_lock.release()

            threading.Thread(target=remake, name="twins-held", daemon=True).start()
        return kept[2]

    def _make_held(self) -> tuple[float, int, dict[str, list[Item]]]:
        made, version = self.clock(), self.library.catalogue_version
        by_artist: dict[str, list[Item]] = defaultdict(list)
        keys: dict[str, str] = {}  # one name looked up once
        for item in self.library.all_items():
            if not candidate(item):
                continue
            key = keys.get(item.artist)
            if key is None:
                key = keys[item.artist] = artist_key(item.artist)
            if key:
                by_artist[key].append(item)
        return made, version, dict(by_artist)

    def _likely(self, item: Item, works: list[Item]) -> list[Item]:
        """Of an artist's held ``works``, those likeliest to be ``item``'s,
        :data:`SHOWN_PAIRS` at most: titles sharing a word, then hashes
        near, then dated a year apart at most."""
        words = title_words(item.title)
        mine = self._hash_of(item)
        rows = hash_words([mine]) if mine != NO_HASH else None
        ranked: list[tuple[int, Item]] = []
        for work in works:
            if words & title_words(work.title):
                ranked.append((0, work))
            elif (
                rows is not None
                and work.picture_hash
                and work.picture_hash != NO_HASH
                and hash_distances(rows[0], hash_words([work.picture_hash]))[0] <= HASH_NEAR
            ):
                ranked.append((1, work))
            elif abs((item.year or -99) - (work.year or 99)) <= 1:
                ranked.append((2, work))
        ranked.sort(key=lambda rw: rw[0])
        return [w for _, w in ranked[:SHOWN_PAIRS]]

    def _hash_of(self, item: Item) -> str:
        if item.picture_hash:
            return item.picture_hash
        with self._kept_lock:
            if item.id in self._hashed:
                return self._hashed[item.id]
        path = self.images.thumb_path(item)
        value = picture_hash(path) if path.is_file() else NO_HASH
        with self._kept_lock:
            self._hashed[item.id] = value
            while len(self._hashed) > SHOWN_KEPT:
                self._hashed.popitem(last=False)
        return value

    def _points_of(self, item: Item) -> Keypoints | None:
        """``item``'s thumbnail's keypoints, kept for the next search; None
        when it is not here or has too few."""
        path = self.images.thumb_path(item)
        try:
            at = f"{item.id}@{path.stat().st_mtime_ns}"  # a new thumbnail: anew
        except OSError:
            return None
        with self._kept_lock:
            if at in self._points:
                self._points.move_to_end(at)
                return self._points[at]
        try:
            found = keypoints(path)
        except Exception:  # a broken file: no opinion
            found = None
        with self._kept_lock:
            self._points[at] = found
            while len(self._points) > SHOWN_KEPT:
                self._points.popitem(last=False)
        return found

    # -- looking ---------------------------------------------------------------

    def look(
        self,
        keys: set[str] | None = None,
        budget: float = NIGHT_BUDGET,
        quiet: Callable[[], bool] = lambda: True,
        downloads: int = LARGE_DOWNLOADS,
    ) -> int:
        """Looks at the pictures not looked at yet of the artists ``keys``
        (None: all, the fewest new pictures first) for ``budget`` seconds;
        returns how many pictures were looked at."""
        quick: list[str] = []
        try:
            return self._look(keys, budget, quiet, downloads, quick)
        finally:
            if quick:
                try:
                    self.judge_now(quick)
                except Exception:
                    log.exception("twins: the pairs near by look, judged now")

    def _look(
        self,
        keys: set[str] | None,
        budget: float,
        quiet: Callable[[], bool],
        downloads: int,
        quick: list[str],
    ) -> int:
        with self._lock:
            started = self.clock()
            self._round = _Round(downloads, THUMBS_A_ROUND)
            # The night's round: Favourites, playlists and Discover first.
            cared: Mapping[str, int] = self.cared() if keys is None else {}
            with self._round.timed("candidates"):
                everyone, by_artist = self._candidates(keys)
            mine = None if keys is None else {i.id for w in by_artist.values() for i in w}
            # The works nearest each new picture by look first, then hashes,
            # a quarter of the time at most: across artists.
            joined, close = self._nearest(everyone, mine, started + budget / 4, quiet, cared)
            quick.extend(close)
            if joined:
                with self._round.timed("candidates"):
                    everyone, by_artist = self._candidates(keys)
            hashed, by_hash = self._hashes(everyone, mine, started + budget / 4, quiet, cared)
            joined += by_hash
            if by_hash:  # copies named anew: the works as they are now
                with self._round.timed("candidates"):
                    everyone, by_artist = self._candidates(keys)
            due = [
                (key, works)
                for key, works in by_artist.items()
                if len(works) <= MAX_WORKS and any(_due(i) for i in works)
            ]
            due.sort(
                key=lambda kw: (
                    min((cared.get(i.id, REST) for i in kw[1] if _due(i)), default=REST),
                    sum(i.twins_seen < VERSION for i in kw[1]),
                    kw[0],
                )
            )
            seen = copies = details = 0
            for _key, works in due:
                if self.clock() - started > budget or not quiet():
                    break
                done = self._artist(works, started + budget)
                seen += done[0]
                copies += done[1]
                details += done[2]
            copies += joined
            if seen or joined:
                log.info(
                    "twins: %d pictures of %d artists looked at in %.0f s: %d copies, "
                    "%d details or framed photographs; %d hashed",
                    seen,
                    len(due),
                    self.clock() - started,
                    copies,
                    details,
                    hashed,
                )
                # Where the time went (the steps overlap nowhere; what is
                # left is the waiting for locks and the sorting).
                log.info("twins: time: %s", self._round.told())
            return seen

    def _candidates(self, keys: set[str] | None) -> tuple[list[Item], dict[str, list[Item]]]:
        """Every picture that may be a copy, and those of the artists
        ``keys`` (None: all) by artist."""
        by_artist: dict[str, list[Item]] = defaultdict(list)
        everyone: list[Item] = []
        for item in self.library.query(include_excluded=True)[1]:
            if not candidate(item):
                continue
            everyone.append(item)
            key = artist_key(item.artist)
            if key and (keys is None or key in keys):
                by_artist[key].append(item)
        return everyone, by_artist

    def _thumb(self, item: Item) -> Path | None:
        """``item``'s thumbnail, fetched while the round may (a search's
        works are looked at before the app has asked for all of theirs);
        None when it is not here (yet)."""
        path = self.images.thumb_path(item)
        if path.is_file():
            return path
        if self._round.thumbs <= 0:
            return None
        self._round.thumbs -= 1
        try:
            with self._round.timed("thumbnails"):
                return self.images.ensure_thumb(item)
        except Gone:
            self._round.gone.add(item.id)
            return None
        except Exception as err:  # resting, refused: not now
            log.info("twins: thumbnail of %s: %s", item.id, err)
            return None

    def _artist(self, works: list[Item], until: float) -> tuple[int, int, int]:
        """One artist's new pictures laid over all their works'; how many
        were looked at, how many copies and details were found.

        First the pictures whose thumbnails are here, written at once: a
        thumbnail or a large picture to download waits while the app is in
        use (``hosts.wait_calm``), and until 1.145.99 the copies found
        meanwhile waited with them, so "Twelve Sunflowers in a Vase" and
        "Sunflowers / Vase with Twelve Sunflowers", one picture under two
        titles, stayed two works of a playlist while it was looked at
        (Mateusz 2026-11-13). Then the thumbnails to fetch, and the large
        pictures."""
        new = [i for i in works if i.twins_seen < VERSION]
        new_ids = {i.id for i in new}
        with self._round.timed("grouping"):
            grouped = self.library.works()
        points: dict[str, Keypoints | None] = {}
        #: Pictures whose thumbnail is not here: looked at another time.
        missing: set[str] = set()

        def of(item: Item, fetch: bool = True) -> Keypoints | None:
            """``item``'s keypoints; a new picture's thumbnail fetched when
            ``fetch`` (without, it is not here yet: None, asked again)."""
            if item.id not in points:
                path = self.images.thumb_path(item)
                if not path.is_file() and item.id in new_ids:
                    if not fetch:
                        return None
                    path = self._thumb(item) or path
                if not path.is_file():
                    missing.add(item.id)
                    points[item.id] = None
                    return None
                try:
                    with self._round.timed("keypoints"):
                        points[item.id] = keypoints(path)
                except Exception as err:  # a broken file: no opinion
                    log.info("twins: keypoints of %s: %s", item.id, err)
                    points[item.id] = None
            return points[item.id]

        pairs = 0

        def lay(items: list[Item], fetch: bool) -> tuple[dict[tuple[str, str], Fit], list[Item]]:
            """``items`` laid over the artist's works: the fits found and the
            pictures looked at (those not here yet without ``fetch`` are
            left for the next call)."""
            nonlocal pairs
            fits: dict[tuple[str, str], Fit] = {}
            looked: list[Item] = []
            done: set[str] = set()
            for item in items:
                if self.clock() > until or pairs >= PAIRS_A_ROUND:
                    break
                mine = of(item, fetch)
                if item.id not in points:
                    continue  # its thumbnail is fetched in the next call
                if item.id in missing:
                    if item.id in self._round.gone:
                        looked.append(item)  # nothing to look at, ever
                    continue  # its own thumbnail not here: not looked at yet
                for other in works:
                    if other.id == item.id or other.id in done or _apart(item, other):
                        continue
                    at = grouped.group_index(item.id)
                    if at is not None and at == grouped.group_index(other.id):
                        continue  # one work already
                    theirs = of(other, fetch) if mine is not None else None
                    if mine is None or theirs is None:
                        continue
                    pairs += 1
                    with self._round.timed("pairs"):
                        fit = _fit(mine, theirs)
                    if fit is not None:
                        fits[(item.id, other.id)] = fit
                done.add(item.id)
                looked.append(item)
            return fits, looked

        # The pictures here: what they show is written before any download.
        fits, looked = lay(new, fetch=False)
        copies = details = 0
        if looked:
            with self._round.timed("writes"):
                copies, details = self._write(works, looked, fits)
            works = [self.library.get(i.id) or i for i in works]
            with self._round.timed("grouping"):
                grouped = self.library.works()
        # Then those whose thumbnails are fetched first, and the large pictures.
        first = {i.id for i in looked}
        later_fits, later = lay([i for i in new if i.id not in first], fetch=True)
        more = more_details = 0
        if later:
            # Written before any large picture is downloaded: those wait
            # while the app is in use (``hosts.wait_calm``), and six copies
            # of van Gogh's flowers fetched for a search stayed six works
            # of his playlist while a round waited for them (2026-12-01).
            with self._round.timed("writes"):
                more, more_details = self._write(works, later, later_fits)
            works = [self.library.get(i.id) or i for i in works]
            with self._round.timed("grouping"):
                grouped = self.library.works()
        fits.update(later_fits)
        looked += later
        large, scenes, large_done = self._large_details(works, looked, fits, grouped, until, of)
        if large or scenes or large_done:
            with self._round.timed("writes"):
                _, found = self._write(works, [], {}, large, scenes, large_done)
            more_details += found
        return len(looked), copies + more, details + more_details

    def _large_details(
        self,
        works: list[Item],
        looked: list[Item],
        fits: dict[tuple[str, str], Fit],
        grouped: Any,
        until: float,
        of: Callable[[Item], Keypoints | None],
    ) -> tuple[dict[str, str], dict[str, str], set[str]]:
        """Details too small for the thumbnails: the pictures that lie over
        nothing, laid over the large pictures of the artist's surely whole
        works whose titles share a word with theirs; and the other way
        round, those works' thumbnails over a large photograph (the painting
        on the museum's wall). Returns detail -> work, photograph -> work,
        and the pictures done with (none of their pairs left for lack of a
        download or of time: those are tried again next time)."""
        looked_ids = {i.id for i in looked}
        paired = {i for pair in fits for i in pair}
        sure = {i.id for i in works if _surely_whole(i)}
        sure.update(i for (a, b), fit in fits.items() if fit.whole for i in (a, b))
        roots = {i.copy_of for i in works if i.copy_of}
        waiting = [
            i
            for i in works
            if i.twins_large < LARGE_VERSION and (i.twins_seen >= VERSION or i.id in looked_ids)
        ]
        done = {
            i.id
            for i in waiting
            if i.id in paired
            or i.source in COLLECTIONS
            or i.copy_of
            or i.id in roots
            or i.id in sure
            or not title_words(i.title)
        }
        if not sure:
            return {}, {}, {i.id for i in waiting}
        words: dict[int | str, frozenset[str]] = {}

        def work_words(item: Item) -> frozenset[str]:
            at = grouped.group_index(item.id)
            key: int | str = item.id if at is None else at
            if key not in words:
                copies = [item] if at is None else grouped.groups[at]
                words[key] = frozenset().union(*(title_words(c.title) for c in copies))
            return words[key]

        pairs: list[tuple[int, Item, Item]] = []
        for small in waiting:
            if small.id in done:
                continue
            mine = title_words(small.title)
            at = grouped.group_index(small.id)
            for big in works:
                if big.id not in sure or big.id == small.id:
                    continue
                if at is not None and at == grouped.group_index(big.id):
                    continue
                shared = len(mine & work_words(big))
                if shared:
                    pairs.append((shared, small, big))
        pairs.sort(key=lambda p: (-p[0], p[1].id, p[2].id))
        large: dict[str, list[Keypoints]] = {}
        later: set[str] = set()  # a pair of theirs not laid over: next time

        def sets_of(item: Item) -> list[Keypoints] | None:
            """The item's large picture's keypoints (none when it can't be
            had); None when it can't be downloaded in this round."""
            if item.id not in large:
                with self._round.timed("large pictures"):
                    img, downloaded, refused = self._large_picture(item, self._round.downloads > 0)
                self._round.downloads -= downloaded
                if refused:
                    return None
                with self._round.timed("large keypoints"):
                    large[item.id] = large_keypoints(img) if img is not None else []
            return large[item.id]

        found: dict[str, str] = {}
        scenes: dict[str, str] = {}
        for at, (_shared, small, big) in enumerate(pairs):
            if small.id in found or small.id in scenes:
                continue
            if at >= LARGE_PAIRS or self.clock() > until:
                later.add(small.id)
                continue
            mine_points = of(small)
            if mine_points is None:
                continue
            sets = sets_of(big)
            if sets is None:
                later.add(small.id)
                continue
            with self._round.timed("large pairs"):
                within = any(lies_within(mine_points, s) for s in sets)
            if within:
                log.info("twins: %s is a detail of %s (large picture)", small.id, big.id)
                found[small.id] = big.id
                continue
            # The work on a large photograph of its room or frame.
            if max(small.width or 0, small.height or 0) < LARGE_MIN:
                continue
            theirs = of(big)
            if theirs is None:
                continue
            around = sets_of(small)
            if around is None:
                later.add(small.id)
                continue
            with self._round.timed("large pairs"):
                within = any(lies_within(theirs, s) for s in around)
            if within:
                log.info("twins: %s is a photograph of %s (large picture)", small.id, big.id)
                scenes[small.id] = big.id
        done.update(i.id for i in waiting if i.id not in later)
        return found, scenes, done

    def _large_picture(
        self, item: Item, may_download: bool
    ) -> tuple[Image.Image | None, int, bool]:
        """``item``'s picture as the frame has it, else downloaded when
        ``may_download`` (and kept as its original while there is room:
        Mateusz 2026-11-11, a pity to lose them); whether it was, and
        whether it was not for lack of ``may_download`` (then it is wanted
        another time)."""
        path = self.images.image_path(item)
        try:
            if path.is_file():
                return load_image(path), 0, False
            if not may_download:
                return None, 0, True
            return self.images.looked_at(item), 1, False
        except Exception as err:  # gone, refused, broken: no opinion
            log.info("twins: large picture of %s: %s", item.id, err)
            return None, int(may_download), False

    def _write(
        self,
        works: list[Item],
        looked: list[Item],
        fits: dict[tuple[str, str], Fit],
        large: dict[str, str] | None = None,
        large_scenes: dict[str, str] | None = None,
        large_done: set[str] | None = None,
        by: str = "pictures",
        said: dict[str, str] | None = None,
    ) -> tuple[int, int]:
        """``by``: how it was settled, for the owner's list (``tidy_log``);
        ``said``: what the judge and its critic said."""
        by_id = {i.id: i for i in works}
        apart_pairs = self.apart()
        fits = {ab: f for ab, f in fits.items() if pair_key(*ab) not in apart_pairs}
        whole_twin: set[str] = set()
        for (a, b), fit in fits.items():
            if fit.whole:
                whole_twin.update((a, b))

        def sure(item_id: str) -> bool:
            item = by_id[item_id]
            return item.source in COLLECTIONS or item_id in whole_twin or bool(item.copy_of)

        # Details: the smaller of two, when the larger is surely whole; and
        # photographs of a work with its frame or wall around it: the larger
        # of two, when the smaller is surely the whole work and lies within
        # it, too far from covering it for a copy with a margin.
        detail_of: dict[str, str] = {}
        scene_of: dict[str, str] = {}
        for (a, b), fit in fits.items():
            if fit.whole:
                continue
            big, small = (a, b) if fit.area > 1 else (b, a)
            area = fit.area if fit.area > 1 else 1 / fit.area
            if area < DETAIL:
                continue
            if sure(big) and by_id[small].source not in COLLECTIONS:
                detail_of.setdefault(small, big)
            elif (
                sure(small)
                and by_id[big].source not in COLLECTIONS
                and fit.inside
                and fit.cover < COPY_COVER
            ):
                scene_of.setdefault(big, small)
        for small, big in (large or {}).items():
            detail_of.setdefault(small, big)
        for photo, work in (large_scenes or {}).items():
            scene_of.setdefault(photo, work)
        for photo in scene_of:
            detail_of.pop(photo, None)
        apart = set(detail_of) | set(scene_of)
        # Copies: everything else that lies over each other, together.
        parent: dict[str, str] = {}

        def find(x: str) -> str:
            parent.setdefault(x, x)
            while parent[x] != x:
                parent[x] = parent[parent[x]]
                x = parent[x]
            return x

        def join(x: str, y: str) -> None:
            rx, ry = find(x), find(y)
            if rx != ry:
                parent[max(rx, ry)] = min(rx, ry)

        for item in works:
            if item.copy_of:
                join(f"copy:{item.id}", f"copy:{item.copy_of}")
        kept_apart = [
            (x, y)
            for x, _, y in (key.partition("|") for key in apart_pairs)
            if x in by_id and y in by_id
        ]

        def may_join(x: str, y: str) -> bool:
            """Not when it would make a pair the owner kept apart one work."""
            ends = {find(f"copy:{x}"), find(f"copy:{y}")}
            return not any({find(f"copy:{p}"), find(f"copy:{q}")} == ends for p, q in kept_apart)

        found = 0
        for (a, b), fit in fits.items():
            if a in apart or b in apart:
                continue
            if fit.cover >= COPY_COVER and fit.turn <= COPY_TURN and may_join(a, b):
                join(f"copy:{a}", f"copy:{b}")
                found += 1
        # What the pictures matched without a rule for how: for the judge.
        self._suspect(
            [
                (a, b)
                for (a, b) in fits
                if a not in apart
                and b not in apart
                and find(f"copy:{a}") != find(f"copy:{b}")
                and not (by_id[a].source in COLLECTIONS and by_id[b].source in COLLECTIONS)
            ],
            "fit",
        )
        members: dict[str, list[Item]] = defaultdict(list)
        for item in works:
            if item.id not in apart:
                members[find(f"copy:{item.id}")].append(item)
        changes: dict[str, dict[str, Any]] = {}
        for group in members.values():
            if len(group) < 2:
                continue
            # The copy they all name: the one most of them name already.
            named = [i.copy_of for i in group if i.copy_of]
            root = max(set(named), key=named.count) if named else min(i.id for i in group)
            for item in group:
                want = "" if item.id == root else root
                if item.copy_of != want:
                    changes.setdefault(item.id, {})["copy_of"] = want
        for small, big in detail_of.items():
            changes.setdefault(small, {})["detail_of"] = big
        for photo, work in scene_of.items():
            changes.setdefault(photo, {})["scene_of"] = work
        for item in looked:
            changes.setdefault(item.id, {})["twins_seen"] = VERSION
        for item_id in large_done or ():
            changes.setdefault(item_id, {})["twins_large"] = LARGE_VERSION
        with self.library.batch():
            for item_id, fields in changes.items():
                self.library.update(item_id, **fields)
        self._log_changes(by_id, changes, by, said or {})
        return found, len(detail_of) + len(scene_of)

    def _log_changes(
        self,
        before: dict[str, Item],
        changes: dict[str, dict[str, Any]],
        by: str,
        said: dict[str, str],
    ) -> None:
        """The new copies, details and photographs on the owner's list: a
        picture joining a work (not one moved from one copy to another as
        the group's best copy changes)."""
        entries: list[dict[str, Any]] = []
        for item_id, fields in changes.items():
            old = before.get(item_id)
            if old is None:
                continue
            for field, relation in (
                ("copy_of", "copy"),
                ("detail_of", "detail"),
                ("scene_of", "scene"),
            ):
                new = fields.get(field)
                if not new or new == getattr(old, field):
                    continue
                if field == "copy_of" and old.copy_of:
                    continue  # a copy already, now named after another copy
                entries.append({"a": item_id, "b": new, "relation": relation, "by": by, **said})
        self.log.add(entries)

    # -- across artists ----------------------------------------------------------

    def _nearest(
        self,
        everyone: list[Item],
        mine: set[str] | None,
        until: float,
        quiet: Callable[[], bool],
        cared: Mapping[str, int] | None = None,
    ) -> tuple[int, list[str]]:
        """Each new picture (of ``mine``, None: all) laid over the works
        nearest it by look (:attr:`near`, :data:`NEAREST`), whoever the
        sources say made them: what lies over it is written as the pictures
        tell (two of one artist as :meth:`_artist` would, of two as
        :meth:`_hashes`: one picture whole). The pictures are not marked
        looked at: their artist's works and the large pictures still come.
        How many copies were found, and the pairs :data:`QUICK_NEAR` by
        look the pictures left open (for :attr:`judge_now`)."""
        new = [i for i in everyone if i.twins_seen < VERSION and (mine is None or i.id in mine)]
        if not new:
            return 0, []
        if cared:
            new.sort(key=lambda i: cared.get(i.id, REST))
        by_id = {i.id: i for i in everyone}
        kept_apart = self.apart()
        with self._round.timed("grouping"):
            grouped = self.library.works()
        fits: dict[tuple[str, str], Fit] = {}
        close: list[tuple[str, str]] = []
        for item in new[:NEAREST_A_ROUND]:
            if self.clock() > until or not quiet():
                break
            if not self.images.thumb_path(item).is_file():
                continue  # a thumbnail to fetch may wait: its artist's round
            with self._round.timed("keypoints"):
                mine_points = self._points_of(item)
            try:
                with self._round.timed("look"):
                    near = self.near(item, NEAREST)
            except Exception as err:  # no numbers to be had now: the old way
                log.info("twins: works near %s by look: %s", item.id, err)
                continue
            at = grouped.group_index(item.id)
            for other_id, score in near[:NEAREST]:
                other = by_id.get(other_id)
                if other is None or other_id == item.id:
                    continue
                if at is not None and at == grouped.group_index(other_id):
                    continue  # one work already
                if pair_key(item.id, other_id) in kept_apart or _apart(item, other):
                    continue
                with self._round.timed("keypoints"):
                    theirs = self._points_of(other)
                fit = None
                if mine_points is not None and theirs is not None:
                    with self._round.timed("pairs"):
                        fit = _fit(mine_points, theirs)
                one_artist = artist_key(item.artist) == artist_key(other.artist) != ""
                if fit is not None and (one_artist or fit.same):
                    fits[(item.id, other_id)] = fit
                if score >= QUICK_NEAR:
                    close.append((item.id, other_id))  # unless one work by now
        joined = 0
        for (a, b), fit in fits.items():
            ia, ib = self.library.get(a) or by_id[a], self.library.get(b) or by_id[b]
            family = {i.id: i for i in self._copies(ia, grouped) + self._copies(ib, grouped)}
            if sum(i.source in COLLECTIONS for i in family.values()) > 1:
                continue  # two museums' own works are never one
            with self._round.timed("writes"):
                found, details = self._write(list(family.values()), [], {(a, b): fit}, by="look")
            if found or details:
                log.info("twins: %s and %s are one work (look)", a, b)
            joined += found
            with self._round.timed("grouping"):
                grouped = self.library.works()
        quick: list[tuple[str, str]] = []
        for a, b in close:
            at = grouped.group_index(a)
            if at is not None and at == grouped.group_index(b):
                continue
            now_a, now_b = self.library.get(a), self.library.get(b)
            if now_a is None or now_b is None:
                continue
            if now_a.detail_of or now_b.detail_of or now_a.scene_of or now_b.scene_of:
                continue
            quick.append((a, b))
        self._suspect(quick, "look")
        return joined, [pair_key(a, b) for a, b in quick]

    def _hashes(
        self,
        everyone: list[Item],
        mine: set[str] | None,
        until: float,
        quiet: Callable[[], bool],
        cared: Mapping[str, int] | None = None,
    ) -> tuple[int, int]:
        """Each picture's hash worked out once (those of ``mine``, None:
        all), and laid against every other hash: two pictures this close
        whose thumbnails lie over each other as one are copies of one work,
        whoever the sources say made them. How many were hashed and how
        many copies found."""
        fresh: list[Item] = []
        hashes: dict[str, str] = {}
        for item in everyone:
            if item.picture_hash and item.picture_hash != NO_HASH:
                hashes[item.id] = item.picture_hash
            elif not item.picture_hash and (mine is None or item.id in mine):
                fresh.append(item)
        cared = cared or {}
        if cared:  # the works cared about hashed first, and their pairs
            fresh.sort(key=lambda i: cared.get(i.id, REST))
        written: dict[str, str] = {}
        for item in fresh:
            if self.clock() > until or not quiet():
                break
            path = self.images.thumb_path(item)
            if not path.is_file():
                continue  # hashed once it is here
            with self._round.timed("hashes"):
                written[item.id] = picture_hash(path)
        if not written:
            return 0, 0
        by_id = {i.id: i for i in everyone}
        known = [i for i in hashes if i not in written]
        new = [i for i, h in written.items() if h != NO_HASH]
        order = known + new
        rows = hash_words([hashes.get(i) or written[i] for i in order])
        with self._round.timed("grouping"):
            grouped = self.library.works()
        close: list[tuple[str, str]] = []
        for at in range(len(known), len(order)):
            with self._round.timed("hash distances"):
                near = np.flatnonzero(hash_distances(rows[at], rows[:at]) <= HASH_NEAR)
            a = order[at]
            for index in near:
                b = order[int(index)]
                ia, ib = by_id[a], by_id[b]
                if ia.source in COLLECTIONS and ib.source in COLLECTIONS:
                    continue  # two museums' own works
                g = grouped.group_index(a)
                if g is not None and g == grouped.group_index(b):
                    continue
                close.append((a, b))
        kept_apart = self.apart()
        close = [ab for ab in close if pair_key(*ab) not in kept_apart]
        if cared:
            close.sort(key=lambda ab: min(cared.get(ab[0], REST), cared.get(ab[1], REST)))
        joined = 0
        unsure: list[tuple[str, str]] = []
        for a, b in close[:HASH_PAIRS]:
            ia, ib = by_id[a], by_id[b]
            pa, pb = self.images.thumb_path(ia), self.images.thumb_path(ib)
            if not (pa.is_file() and pb.is_file()):
                continue
            try:
                with self._round.timed("keypoints", 2):
                    ka, kb = keypoints(pa), keypoints(pb)
            except Exception:  # a broken file: no opinion
                continue
            with self._round.timed("pairs"):
                fit = _fit(ka, kb) if ka is not None and kb is not None else None
            if fit is None or not fit.same:
                unsure.append((a, b))  # that close, yet not one picture whole
                continue
            family = {i.id: i for i in self._copies(ia, grouped) + self._copies(ib, grouped)}
            museums = [i for i in family.values() if i.source in COLLECTIONS]
            if len(museums) > 1:
                continue  # two museums' own works are never one
            log.info("twins: %s and %s are one picture (hash)", a, b)
            with self._round.timed("writes"):
                found, _ = self._write(list(family.values()), [], {(a, b): fit}, by="hash")
            joined += found
            with self._round.timed("grouping"):
                grouped = self.library.works()
        self._suspect(unsure, "hash")
        with self.library.batch():
            for item_id, value in written.items():
                self.library.update(item_id, picture_hash=value)
        return len(written), joined

    # -- the judge's pairs -------------------------------------------------------

    def _suspect(self, pairs: list[tuple[str, str]], why: str) -> None:
        """``pairs`` kept for the judge (the newest :data:`SUSPECTS_MAX`)."""
        kept_apart = self.apart()
        pairs = [(a, b) for a, b in pairs if pair_key(a, b) not in kept_apart]
        if not pairs:
            return
        kept = self.suspects()
        at = datetime.now(UTC).isoformat(timespec="seconds")
        for a, b in pairs:
            key = pair_key(a, b)
            kept.pop(key, None)  # anew: the newest last
            kept[key] = {"why": why, "at": at}
        if len(kept) > SUSPECTS_MAX:
            kept = dict(list(kept.items())[-SUSPECTS_MAX:])
        self.library.set_state(SUSPECTS_KEY, kept)
        log.info("twins: %d pairs left to the judge (%s)", len(pairs), why)

    def suspects(self) -> dict[str, dict[str, Any]]:
        """The pairs the pictures could not settle, the oldest first."""
        return dict(self.library.get_state(SUSPECTS_KEY, {}) or {})

    def drop_suspects(self, keys: Iterable[str]) -> None:
        """Judged (or gone): not asked about again."""
        with self._lock:
            kept = self.suspects()
            for key in keys:
                kept.pop(key, None)
            self.library.set_state(SUSPECTS_KEY, kept)

    def apply(
        self, a_id: str, b_id: str, relation: str, said: dict[str, str] | None = None
    ) -> bool:
        """What the judge found about ``a`` and ``b`` written as the pictures
        would have (one of :data:`APPLIED`): copies of one work, or one a part
        or a photograph of the other. A museum's own work is never set aside,
        and two museums' works never become one. Whether it was written."""
        if relation not in APPLIED or pair_key(a_id, b_id) in self.apart():
            return False
        if relation.startswith("a_"):  # "a_detail_of_b": b is the whole
            a_id, b_id = b_id, a_id
            relation = "b_" + relation[2:-1] + "a"
        with self._lock:
            a, b = self.library.get(a_id), self.library.get(b_id)
            if a is None or b is None:
                return False
            if relation == "same":
                grouped = self.library.works()
                family = {i.id: i for i in self._copies(a, grouped) + self._copies(b, grouped)}
                if sum(i.source in COLLECTIONS for i in family.values()) > 1:
                    return False  # two museums' own works are never one
                one = Fit(WHOLE_MATCHES, 1.0, 1.0, 0.0)
                self._write(list(family.values()), [], {(a.id, b.id): one}, by="judge", said=said)
                return True
            if b.source in COLLECTIONS:
                return False  # a museum's own work is no detail or photograph
            field = "detail_of" if relation == "b_detail_of_a" else "scene_of"
            whole = a.copy_of or a.id
            self.library.update(b.id, **{field: whole})
            self.log.add(
                [
                    {
                        "a": b.id,
                        "b": whole,
                        "relation": "detail" if field == "detail_of" else "scene",
                        "by": "judge",
                        **(said or {}),
                    }
                ]
            )
            return True

    # -- one Wikidata item -------------------------------------------------------

    def join_work(self, qid: str, item_ids: Iterable[str]) -> int:
        """The pictures ``item_ids``, each naming the Wikidata item ``qid`` as
        its work (``Item.work_qid``), made copies of one work, however unlike
        they look: three Commons files of van Gogh's stolen "Poppy Flowers"
        (a faded gallery photograph, a small news cutting, a shop's painted
        copy) matched no keypoints and the judge called two of them
        different (Mateusz 2026-11-23). A detail or a photograph of the work
        on a wall names the same item: the pictures' own finding of one
        (looked at first) keeps it out, as do the owner's "To nie to samo"
        and two museums' own works. How many pictures joined a work."""
        with self._lock:
            grouped = self.library.works()
            items = [
                i
                for item_id in dict.fromkeys(item_ids)
                if (i := self.library.get(item_id)) is not None
                and candidate(i)
                and not i.scene_of
                and i.twins_seen >= VERSION
            ]
            # One picture of each work they are now: those already one are
            # not joined again.
            firsts: dict[object, Item] = {}
            for item in items:
                at = grouped.group_index(item.id)
                firsts.setdefault(item.id if at is None else at, item)
            if len(firsts) < 2:
                return 0
            ones = list(firsts.values())
            family = {i.id: i for one in ones for i in self._copies(one, grouped)}
            if sum(i.source in COLLECTIONS for i in family.values()) > 1:
                log.info("twins: %s names two museums' works, not joined", qid)
                return 0
            same = Fit(WHOLE_MATCHES, 1.0, 1.0, 0.0)
            fits = {(ones[0].id, other.id): same for other in ones[1:]}
            found, _ = self._write(
                list(family.values()), [], fits, by="wikidata", said={"why": f"Wikidata {qid}"}
            )
        if found:
            log.info("twins: %d pictures of %s joined as one work (Wikidata)", found + 1, qid)
        return found

    # -- the owner's word ----------------------------------------------------------

    def apart(self) -> set[str]:
        """The pairs the owner kept apart (``pair_key``)."""
        return set(self.library.get_state(APART_KEY, []) or [])

    def separate(self, a_id: str, b_id: str) -> bool:
        """ "To nie to samo": ``a`` is not a copy, a detail or a photograph
        of ``b`` (nor ``b`` of ``a``), for good. Whether either was found."""
        with self._lock:
            a, b = self.library.get(a_id), self.library.get(b_id)
            if a is None or b is None:
                return False
            changes: dict[str, dict[str, str]] = {}
            for one, other in ((a, b), (b, a)):
                whole = {other.id, other.copy_of} - {""}
                for field in ("copy_of", "detail_of", "scene_of"):
                    if getattr(one, field) and getattr(one, field) in whole:
                        changes.setdefault(one.id, {})[field] = ""
            kept = self.apart() | {pair_key(a_id, b_id)}
            self.library.set_state(APART_KEY, sorted(kept))
            with self.library.batch():
                for item_id, fields in changes.items():
                    self.library.update(item_id, **fields)
        self.drop_suspects([pair_key(a_id, b_id)])
        self.log.drop(a_id, b_id)
        log.info("twins: %s and %s kept apart by the owner", a_id, b_id)
        return True

    def _copies(self, item: Item, grouped: Any) -> list[Item]:
        """``item`` and the copies of its work its pictures were found to be
        (``Item.copy_of``), as the library has them now."""
        item = self.library.get(item.id) or item
        root = item.copy_of or item.id
        at = grouped.group_index(item.id)
        found = {item.id: item}
        for other in [] if at is None else grouped.groups[at]:
            other = self.library.get(other.id) or other
            if (other.copy_of or other.id) == root:
                found[other.id] = other
        return list(found.values())


def pair_key(a: str, b: str) -> str:
    """A pair as the judge's lists keep it: the ids in order."""
    return f"{a}|{b}" if a <= b else f"{b}|{a}"


def _due(item: Item) -> bool:
    """Still to be looked at: its thumbnail or the large pictures."""
    return item.twins_seen < VERSION or item.twins_large < LARGE_VERSION


def _surely_whole(item: Item) -> bool:
    """A large picture of a work whole: a museum's own, or one that is one
    of several copies of a work (``Item.copy_of``) or has a sharper copy."""
    if item.kind != ItemKind.ARTWORK or item.part_of or item.detail_of:
        return False
    if item.sharper is None and 0 < max(item.width or 0, item.height or 0) < LARGE_MIN:
        return False
    return item.source in COLLECTIONS or bool(item.copy_of) or item.sharper is not None


def large_keypoints(img: Image.Image) -> list[Keypoints]:
    """Keypoints of a large picture at :data:`LARGE_SIDES` (no larger than
    it is), found in overlapping windows of :data:`WINDOW` and kept in the
    picture's coordinates at that size; none for a picture no larger than
    a window."""
    try:
        import cv2
    except ImportError:  # pragma: no cover - a dependency, but optional here
        return []
    from PIL import Image as PILImage

    grey = img.convert("L")
    longest = max(grey.size)
    if longest <= WINDOW:
        return []
    orb = cv2.ORB_create(nfeatures=WINDOW_FEATURES)  # type: ignore[attr-defined]
    found: list[Keypoints] = []
    for side in sorted({min(s, longest) for s in LARGE_SIDES}):
        scale = side / longest
        size = (max(1, round(grey.width * scale)), max(1, round(grey.height * scale)))
        pixels = np.asarray(grey.resize(size, PILImage.Resampling.LANCZOS))
        points: list[Any] = []
        descriptors: list[Any] = []
        lefts, tops = _starts(size[0]), _starts(size[1])
        for row, top in enumerate(tops):
            for column, left in enumerate(lefts):
                window = pixels[top : top + WINDOW, left : left + WINDOW]
                spots, described = orb.detectAndCompute(np.ascontiguousarray(window), None)
                if described is None:
                    continue
                for spot, row_bits in zip(spots, described, strict=True):
                    x, y = spot.pt[0] + left, spot.pt[1] + top
                    # Each point once, from the window it is nearest the
                    # middle of: twice over, it would be its own rival in
                    # the matching (Lowe's ratio test).
                    if _nearest(x, lefts) == column and _nearest(y, tops) == row:
                        points.append((x, y))
                        descriptors.append(row_bits)
        if len(points) >= SAME:
            found.append(Keypoints(np.array(points, dtype=np.float32), np.array(descriptors), size))
    return found


def _nearest(at: float, starts: list[int]) -> int:
    """The window whose middle is nearest ``at`` along one side."""
    return min(range(len(starts)), key=lambda i: abs(starts[i] + WINDOW / 2 - at))


def _starts(length: int) -> list[int]:
    """Where the windows along one side start: half a window apart, the
    last one at the edge."""
    if length <= WINDOW:
        return [0]
    starts = list(range(0, length - WINDOW, WINDOW // 2))
    return [*starts, length - WINDOW]


def _laid_within(size: tuple[int, int], found: Any, large: tuple[int, int]) -> bool:
    """A frame of ``size`` laid by ``found`` lies within ``large``'s, by
    :data:`EDGE` of its sides."""
    width, height = size
    corners = np.array([[0, 0, 1], [width, 0, 1], [width, height, 1], [0, height, 1]], float)
    laid = corners @ np.asarray(found, float).T
    lw, lh = large
    return bool(
        laid[:, 0].min() >= -EDGE * lw
        and laid[:, 1].min() >= -EDGE * lh
        and laid[:, 0].max() <= (1 + EDGE) * lw
        and laid[:, 1].max() <= (1 + EDGE) * lh
    )


def lies_within(small: Keypoints, large: Keypoints) -> bool:
    """``small`` is a part of ``large``: one mapping lays many of its
    keypoints over the large picture's, unturned, its frame within the
    large picture's and at most 1/:data:`DETAIL` of it."""
    count, found = mapping(small, large)
    if count < SAME or found is None or turn(found) > COPY_TURN:
        return False
    if inside(small, large, found) > 1 / DETAIL:
        return False
    return _laid_within(small.size, found, large.size)


def _fit(a: Keypoints, b: Keypoints) -> Fit | None:
    """How ``a`` lies over ``b``; None when they are not one picture."""
    count, found = mapping(a, b)
    if count < SAME or found is None:
        return None
    area = inside(a, b, found)
    if not math.isfinite(area) or area <= 0:
        return None
    if area < 1:
        within = _laid_within(a.size, found, b.size)
    else:
        import cv2

        back = cv2.invertAffineTransform(np.asarray(found, float))
        within = _laid_within(b.size, back, a.size)
    return Fit(count, area, cover(a, b, found), turn(found), within)
