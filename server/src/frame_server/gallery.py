"""Galeria: works one after another on the whole screen, the app's first tab
(Mateusz 2026-11-23: "Kolejność losowa, ale podyktowana polubieniami i
podobieństwem do polubionych").

Each person's own: their hearts (a guest's too, for their own Galeria), the
works that look like the hearted ones (``Looks.neighbours``, kept for each
hearted work: :func:`_look_alikes`), the hearted artists' other works, and
a few of the catalogue's good works for something new; a hearted work comes
as a heart only, never as one of the other three. A person with no hearts
yet starts from their Propozycje dnia and what the household likes. The
works given out lately are remembered for each person, so the next batch
brings others.
"""

from __future__ import annotations

import contextlib
import logging
import math
import os
import queue
import random
import threading
import time
import weakref
from collections.abc import Callable, Iterable
from dataclasses import dataclass, field
from datetime import date

from pydantic import BaseModel, Field

from . import gallery_looks, local
from .imaging.cut import cut_size
from .library.images import OWN_SOURCES
from .library.models import Item, ItemKind, PlaylistRules
from .library.repo import Library, behind
from .library.verdict import Place, against
from .night import give_way

#: ``gallery_seen:<user id>``: the works last given out, the newest last.
SEEN_KEY = "gallery_seen"
#: How many works given out are not given again.
SEEN_MOST = 400
#: Hearted works whose look-alikes are asked for in one batch.
SEEDS = 6
#: Look-alikes asked for each of them.
NEAR = 12
#: How likely each kind of work is drawn, in hundredths: a look-alike of a
#: hearted work, of a work looked at long (``gallery_looks``), a hearted
#: artist's other work, a hearted work again, a good work (Mateusz
#: 2026-12-01: "Serca - ogranicz do 5%"; "artyści zmniejsz na 10%, a
#: dzięki temu zwiększ podobne do oglądanych do 30% i dobre z katalogu do
#: 20%"). A pool with nothing in it leaves its share to the others.
WEIGHTS = {"near": 35.0, "watched": 30.0, "artist": 10.0, "heart": 5.0, "good": 20.0}
#: How many look-alikes of a work looked at long are asked for at once,
#: to come a few works further on (``/api/gallery/alike``).
ALIKE = 2
#: The catalogue's good works kept for a person for the day.
GOOD_POOL = 240
#: How long they are given out as kept after the catalogue changed, before
#: they are worked out again (in the background: Galeria does not wait).
GOOD_FOR = 15 * 60.0
#: Those of another day (the first ask after midnight, or kept from before
#: a restart) are worked out anew at once; after a failure, this much later.
GOOD_AGAIN = 60.0
#: Hearted artists whose other works are asked for in one batch.
ARTISTS = 8
#: Works of one artist in a batch at most (a run of one artist's works
#: is no gallery).
SAME_ARTIST = 2

#: Galeria gives only works whose picture is at least this many pixels
#: high on the phone's screen (Mateusz 2026-11-29, after looking at the
#: same work at 2000, 1800, 1600, 1400 and 1200 px: "1200 px"): an iPhone
#: Pro Max's 2868 px enlarge it 2.4 times at most.
LEAST_HEIGHT = 1200
#: Width / height of the phone's screen (an iPhone Pro Max, 1320 × 2868):
#: a work fills it, so a work wider than this is as high as the screen and
#: a narrower one as wide.
SCREEN = 1320 / 2868
#: Works of unknown size whose originals are downloaded to be measured
#: for one batch at most.
MEASURE_MOST = 24

#: ``gallery_near``: the look-alikes last found of each hearted work,
#: ``{work: [when (the clock's seconds), [ids]]}``.
NEAR_KEY = "gallery_near"
#: How long a work's look-alikes are given out as kept before they are
#: looked for again (in the background: Galeria does not wait).
NEAR_FOR = 3 * 3600.0
#: The same when none were found: the work's numbers may be on their way.
NEAR_NONE_FOR = 600.0
#: Hearted works not asked yet whose look-alikes are looked for behind
#: each batch, so that the next batches find them kept.
NEAR_AHEAD = 12
#: Works whose look-alikes are kept at most (the longest kept go first).
NEAR_KEPT = 2000
#: How nice the thread looking for them behind a batch is.
NICE = 10

#: The owner's joke in Galeria, kept for the whole household.
JOKE_KEY = "gallery_joke"
#: Galeria's gesture hints, on or off for the whole household.
HINTS_KEY = "gallery_hints"
#: How long a quick run of swipes brings Galeria's grid, for the household.
PACE_KEY = "gallery_pace"
#: ``gallery_good:<user id>``: the good works last worked out for them.
GOOD_KEY = "gallery_good"

Neighbours = Callable[[str, int], list[str]]
#: The size of the picture a work is shown from, None when not known
#: (``ImageCache.shown_size``).
Sizes = Callable[[Item], tuple[int, int] | None]

log = logging.getLogger(__name__)


def screen_height(item: Item, size: tuple[int, int]) -> int:
    """How many of the picture's pixels lie along the phone's screen's
    height when the work fills it: its height, or its width over
    :data:`SCREEN` for a work narrower than the screen; of the work cut
    out of the photograph when it is cut."""
    if (quad := item.cut_shown()) is not None:
        size = cut_size(quad, size)
    width, height = size
    return round(min(height, width / SCREEN))


def tall_enough(item: Item, sizes: Sizes) -> bool | None:
    """Whether ``item``'s picture is high enough for Galeria's whole screen
    (:data:`LEAST_HEIGHT`); None when its size is not known yet. The
    owner's own works always are: his photographs of them are his."""
    if item.source in OWN_SOURCES:
        return True
    size = sizes(item)
    if size is None or min(size) <= 0:
        return None
    return screen_height(item, size) >= LEAST_HEIGHT


class Measurer:
    """Downloads, one by one in the background, the originals of works
    whose size no one knows yet (the Met, the Rijksmuseum, the MNK…: their
    sources say none), so that Galeria knows next time whether they are
    high enough; the picture is the one the phone would ask for anyway."""

    def __init__(self, fetch: Callable[[Item], object]) -> None:
        self._fetch = fetch
        self._queue: queue.Queue[Item] = queue.Queue()
        self._waiting: set[str] = set()
        self._lock = threading.Lock()
        self._thread: threading.Thread | None = None

    def ask(self, items: Iterable[Item]) -> None:
        with self._lock:
            for item in items:
                if item.id not in self._waiting:
                    self._waiting.add(item.id)
                    self._queue.put(item)
            if self._thread is None and self._waiting:
                self._thread = threading.Thread(
                    target=self._run, name="gallery-measure", daemon=True
                )
                self._thread.start()

    def waiting(self) -> int:
        with self._lock:
            return len(self._waiting)

    def _run(self) -> None:
        while True:
            try:
                item = self._queue.get(timeout=60)
            except queue.Empty:
                with self._lock:
                    if self._queue.empty():
                        self._thread = None
                        return
                continue
            try:
                self._fetch(item)
            except Exception as err:  # a picture that fails is left out
                log.debug("Galeria could not measure %s: %s", item.id, err)
            finally:
                with self._lock:
                    self._waiting.discard(item.id)


class Joke(BaseModel):
    """The owner's little joke (Mateusz 2026-11-28): after ``after`` works
    looked at in Galeria, on the whole screen or in the grid, the app plays
    its film on the whole screen as if it were a work, for everyone and the
    owner too. Nobody can leave it before it ends."""

    on: bool = False
    after: int = Field(30, ge=3, le=500)


def joke(library: Library) -> Joke:
    kept = library.get_state(JOKE_KEY, None)
    try:
        return Joke.model_validate(kept) if isinstance(kept, dict) else Joke()
    except ValueError:
        return Joke()


def set_joke(library: Library, new: Joke) -> Joke:
    library.set_state(JOKE_KEY, new.model_dump())
    return new


class Hints(BaseModel):
    """Galeria's gesture hints (Mateusz 2026-12-07 22:27 UTC: "Wdrażajmy.
    Ale włączenie przez ustawienia właściciela"): a small bubble, one at a
    time, for a gesture not used yet on that phone. The owner turns them on
    for everyone; off until he does."""

    on: bool = False


def hints(library: Library) -> Hints:
    kept = library.get_state(HINTS_KEY, None)
    try:
        return Hints.model_validate(kept) if isinstance(kept, dict) else Hints()
    except ValueError:
        return Hints()


def set_hints(library: Library, new: Hints) -> Hints:
    library.set_state(HINTS_KEY, new.model_dump())
    return new


class Pace(BaseModel):
    """How quickly each work of a run of swipes has to go by for Galeria's
    grid, the owner's for every phone in the house (Mateusz 2026-12-14
    07:06 UTC: "Chcę ustawiać tempo dla wszystkich domowników jako
    właściciel"; 07:08: "mi chodziło o czas w jakim są oglądane"): the
    seconds of the app's three marks over ``pace``, their works as they
    are. 1 is the marks as they were (the least: "Minimum to stan
    aktualny", 01:16), from 4.25 the grid never comes by swiping."""

    pace: float = Field(default=2.0, ge=1.0, le=4.5)


def pace(library: Library) -> Pace:
    kept = library.get_state(PACE_KEY, None)
    try:
        return Pace.model_validate(kept) if isinstance(kept, dict) else Pace()
    except ValueError:
        return Pace()


def set_pace(library: Library, new: Pace) -> Pace:
    library.set_state(PACE_KEY, new.model_dump())
    return new


@dataclass
class _Good:
    """A person's good works of a day: the catalogue they were worked out
    of, when, and whether newer ones are being worked out now."""

    day: str
    catalogue: int
    ids: list[str]
    made: float
    making: bool = False


_good: weakref.WeakKeyDictionary[Library, dict[str, _Good]] = weakref.WeakKeyDictionary()
_good_lock = threading.Lock()
#: One person's first ones worked out at a time: who asks meanwhile takes them.
_good_first = threading.Lock()


def seen_key(user: str) -> str:
    return f"{SEEN_KEY}:{user}"


def good_key(user: str) -> str:
    return f"{GOOD_KEY}:{user}"


def _good_works(library: Library, user: str, day: date) -> list[str]:
    """The catalogue's good works in the day's order: one query of the
    whole catalogue, kept for the day.

    They were worked out again whenever a work joined the catalogue (a
    search's, the night's, all day long): 405 of Galeria's answers in eight
    days took 2 s and more on the NAS, 5.5 s the usual one and 21 s every
    tenth, each holding the next behind it (the log of 2026-11-23…30;
    4.7 s of the 261 000 works in the cloud). Now the kept
    ones are given out as they are, and once the catalogue has changed and
    they are :data:`GOOD_FOR` old (or of another day) newer ones are worked
    out in the background and take their place. What has gone or been
    hidden since is left out as each work is drawn (``next_works``); a work
    that joined comes with the next ones worked out. The last ones are
    kept over a restart too: Galeria does not wait for them while the
    server starts."""
    with _good_lock:
        kept = _kept_good(library, user)
        if kept is not None:
            _renew(library, user, day, kept)
            return list(kept.ids)  # the caller draws from it
    with _good_first:
        with _good_lock:
            kept = _kept_good(library, user)
        if kept is None:  # else worked out meanwhile, by who asked first
            kept = _work_out(library, user, day)
        return list(kept.ids)


def _kept_good(library: Library, user: str) -> _Good | None:
    """``user``'s good works as kept: in memory, or from before a restart
    (of no catalogue this server knows, so newer ones are worked out at
    once). With ``_good_lock`` held."""
    mine = _good.setdefault(library, {})
    kept = mine.get(user)
    if kept is None:
        before = library.get_state(good_key(user), None)
        ids = before.get("ids") if isinstance(before, dict) else None
        if isinstance(ids, list) and ids:
            kept = mine[user] = _Good("", -1, [str(i) for i in ids], -math.inf)
    return kept


def _renew(library: Library, user: str, day: date, kept: _Good) -> None:
    """Newer good works than ``kept`` worked out in the background when it
    is time (with ``_good_lock`` held)."""
    if kept.making:
        return
    today = kept.day == day.isoformat()
    if today and kept.catalogue == library.catalogue_version:
        return
    if time.monotonic() - kept.made < (GOOD_FOR if today else GOOD_AGAIN):
        return
    kept.making = True

    def make() -> None:
        try:
            # Nobody waits for these: a list of the whole catalogue, seconds
            # of the processor on the NAS, stands back for the app's
            # questions as it goes (``repo.behind``).
            with behind(give_way):
                _work_out(library, user, day)
        except Exception:  # the kept ones stay, tried again in a while
            log.exception("Galeria's good works not worked out")
            with _good_lock:
                kept.made = time.monotonic()
                kept.making = False

    threading.Thread(target=make, name="gallery-good", daemon=True).start()


def _work_out(library: Library, user: str, day: date) -> _Good:
    catalogue = library.catalogue_version
    _, items = library.query(
        PlaylistRules(kinds=[ItemKind.ARTWORK]),
        sort="good",
        seed=day.toordinal(),
        limit=GOOD_POOL,
        user=user,
        proposing=True,
    )
    found = _Good(day.isoformat(), catalogue, [i.id for i in items], time.monotonic())
    with _good_lock:
        _good.setdefault(library, {})[user] = found
    library.keep_state(good_key(user), {"day": found.day, "ids": found.ids})
    return found


@dataclass
class _Near:
    """The look-alikes kept of a library's works: each work's with when
    they were found, and the works being looked for behind a batch now."""

    found: dict[str, tuple[float, list[str]]]
    asking: set[str] = field(default_factory=set)


_near: weakref.WeakKeyDictionary[Library, _Near] = weakref.WeakKeyDictionary()
_near_lock = threading.Lock()


def _kept_near(library: Library) -> _Near:
    """The library's look-alikes as kept: in memory, or from before a
    restart. With ``_near_lock`` held."""
    kept = _near.get(library)
    if kept is None:
        found: dict[str, tuple[float, list[str]]] = {}
        before = library.get_state(NEAR_KEY, None)
        for work, pair in before.items() if isinstance(before, dict) else ():
            try:
                when, ids = pair
                found[str(work)] = (float(when), [str(i) for i in ids])
            except (TypeError, ValueError):
                continue  # not as written here: asked anew
        kept = _near[library] = _Near(found)
    return kept


def _keep_near(library: Library) -> None:
    """The look-alikes written down for after a restart (with
    ``_near_lock`` held), the longest kept left out past :data:`NEAR_KEPT`."""
    kept = _kept_near(library)
    if len(kept.found) > NEAR_KEPT:
        newest = sorted(kept.found.items(), key=lambda pair: -pair[1][0])[:NEAR_KEPT]
        kept.found = dict(newest)
    library.keep_state(NEAR_KEY, {work: [when, ids] for work, (when, ids) in kept.found.items()})


def _look_alikes(
    library: Library, seeds: list[str], neighbours: Neighbours, hearts: Iterable[str] = ()
) -> list[str]:
    """The works that look like each of ``seeds``, :data:`NEAR` of each.

    A work's look-alikes are a pass over every work's numbers, and Galeria
    asked six of them for every batch: 8-10 s of its answer on the NAS, all
    of it (2026-12-01; 98% of 2.1 s with 261 000 works in the cloud). They
    are the same until works join the catalogue, so each work's are kept,
    over a restart too, and given out as kept: only a work never asked is
    asked now. Those :data:`NEAR_FOR` old (:data:`NEAR_NONE_FOR` when none
    were found: a work far from every other, one with no numbers yet, the
    looks not answering) are looked for again behind the batch, and with
    them some of ``hearts`` not asked yet (:data:`NEAR_AHEAD`), for the
    next batches; one batch's at a time. What has gone or been hidden since
    is left out as each work is drawn (``next_works``)."""
    now = time.time()
    out: list[str] = []
    with _near_lock:
        kept = _kept_near(library)
        known = {seed: kept.found[seed] for seed in seeds if seed in kept.found}
    for seed in seeds:
        if seed in known:
            out.extend(known[seed][1])
            continue
        ids = list(neighbours(seed, NEAR))
        out.extend(ids)
        with _near_lock:
            kept.found[seed] = (now, ids)
    behind: list[str] = []
    with _near_lock:
        if len(known) < len(seeds):
            _keep_near(library)
        if not kept.asking:
            old = [
                s
                for s, (when, ids) in known.items()
                if abs(now - when) >= (NEAR_FOR if ids else NEAR_NONE_FOR)
            ]
            unasked = [h for h in hearts if h not in kept.found]
            behind = old + random.sample(unasked, min(NEAR_AHEAD, len(unasked)))
            kept.asking.update(behind)
    if behind:
        threading.Thread(
            target=_near_again, args=(library, behind, neighbours), name="gallery-near", daemon=True
        ).start()
    return out


def _kept_look_alikes(
    library: Library, seeds: list[str], neighbours: Neighbours
) -> dict[str, list[str]]:
    """The kept look-alikes of each of ``seeds``, never waited for: those
    not asked yet are looked for behind the batch (when no other batch's
    are) and count from the next one. For the works looked at long and
    those passed over (``gallery_looks``): Galeria's answer would otherwise
    wait for each of them in turn."""
    with _near_lock:
        kept = _kept_near(library)
        have = {seed: list(kept.found[seed][1]) for seed in seeds if seed in kept.found}
        behind: list[str] = []
        if not kept.asking:
            behind = [seed for seed in seeds if seed not in kept.found]
            kept.asking.update(behind)
    if behind:
        threading.Thread(
            target=_near_again, args=(library, behind, neighbours), name="gallery-near", daemon=True
        ).start()
    return have


def _near_again(library: Library, works: list[str], neighbours: Neighbours) -> None:
    """The look-alikes of ``works`` looked for behind a batch and kept;
    whoever asks Galeria meanwhile goes first."""
    with contextlib.suppress(AttributeError, OSError):
        os.setpriority(os.PRIO_PROCESS, threading.get_native_id(), NICE)
    try:
        for work in works:
            try:
                ids = list(neighbours(work, NEAR))
            except Exception:  # the kept ones stay
                log.exception("Galeria's look-alikes of %s not found", work)
                continue
            with _near_lock:
                found = _kept_near(library).found
                # None now (its numbers are being made anew): those of before.
                found[work] = (time.time(), ids or found.get(work, (0.0, []))[1])
    finally:
        with _near_lock:
            _kept_near(library).asking.difference_update(works)
            _keep_near(library)


def _artists_works(library: Library, artists: list[str], user: str, day: date) -> list[str]:
    if not artists:
        return []
    _, items = library.query(
        PlaylistRules(kinds=[ItemKind.ARTWORK], artists=artists),
        sort="good",
        seed=day.toordinal(),
        limit=GOOD_POOL,
        user=user,
        proposing=True,
    )
    return [i.id for i in items]


def next_works(
    library: Library,
    user: str,
    count: int,
    neighbours: Neighbours,
    starters: Callable[[], list[str]] = list,
    day: date | None = None,
    rng: random.Random | None = None,
    sizes: Sizes | None = None,
    measure: Callable[[list[Item]], None] | None = None,
    like: str | None = None,
) -> list[Item]:
    """The next ``count`` works of ``user``'s Galeria, remembered as given
    out, each with the pool it came from (``gallery_looks``). ``like``: a
    work just looked at long, whose look-alikes alone are asked for (to come
    a few works further on, Mateusz 2026-12-01). ``starters``: the works to
    start from without hearts (their Propozycje dnia). ``sizes``: how large
    each work's picture is; with it only works high enough for the whole
    screen come (:func:`tall_enough`), and those of unknown size are handed
    to ``measure`` (at most :data:`MEASURE_MOST`) to come once they are
    known."""
    day = day or local.today()
    rng = rng or random.Random()
    seen_list: list[str] = list(library.get_state(seen_key(user), []))
    seen = set(seen_list)
    shut = library.hidden().ids | library.hidden(user).ids | library.spare_copies()
    hearts = [i for i in library.favorites(user) if library.get(i) is not None]
    household = sorted(library.household_likes())

    looks = gallery_looks.kept(library, user)
    liked = set(hearts)
    pools: dict[str, list[str]] = {k: [] for k in WEIGHTS}
    if like is not None:
        pools["watched"] = _look_alikes(library, [like], neighbours)
    elif hearts:
        pools["heart"] = list(hearts)
        seeds = rng.sample(hearts, min(SEEDS, len(hearts)))
        pools["near"] = _look_alikes(library, seeds, neighbours, hearts)
        artists = sorted({it.artist for i in hearts if (it := library.get(i)) and it.artist})
        some = rng.sample(artists, min(ARTISTS, len(artists)))
        pools["artist"] = _artists_works(library, some, user, day)
    else:
        pools["heart"] = starters() + household
        seeds = rng.sample(household, min(SEEDS, len(household)))
        pools["near"] = _look_alikes(library, seeds, neighbours, household)
    if like is None:
        watched = gallery_looks.seeds(looks, liked, rng)
        for ids in _kept_look_alikes(library, watched, neighbours).values():
            pools["watched"].extend(ids)
        pools["good"] = _good_works(library, user, day)
    # What looks like two works passed over quickly lately is left out of
    # the look-alikes (Mateusz 2026-12-01).
    passed = gallery_looks.passes(looks)
    unwanted = gallery_looks.like_passes(_kept_look_alikes(library, passed, neighbours))
    unwanted -= liked
    # A hearted work comes from the hearts' own pool only: what is drawn as
    # like one, as its artist's or as a good work is one he has not given a
    # heart yet (Mateusz 2026-11-25: other sunflowers he likes too came as
    # like the sunflowers he likes; "Wyłącz").
    for name in ("near", "watched", "artist", "good"):
        pools[name] = [i for i in pools[name] if i not in liked]
    for name in ("near", "watched"):
        pools[name] = [i for i in pools[name] if i not in unwanted]

    unknown: list[Item] = []
    low: set[str] = set()

    def fits(item_id: str, own: bool) -> Item | None:
        if item_id in seen or item_id in shut or item_id in low:
            return None
        item = library.get(item_id)
        if item is None or item.kind != ItemKind.ARTWORK:
            return None
        if not own and against(item, Place.PROPOSED):
            return None
        if sizes is not None and (high := tall_enough(item, sizes)) is not True:
            low.add(item_id)
            if high is None and len(unknown) < MEASURE_MOST:
                unknown.append(item)
            return None
        return item

    for name in pools:
        rng.shuffle(pools[name])
    out: list[Item] = []
    came: dict[str, str] = {}
    taken: set[str] = set()
    artists_seen: dict[str, int] = {}
    #: Works passed over for their artist, by pool: drawn after all if
    #: the batch is short of other artists.
    skipped: dict[str, list[str]] = {k: [] for k in WEIGHTS}

    def draw(relax: bool) -> bool:
        live = [k for k in WEIGHTS if pools[k]]
        while live:
            name = rng.choices(live, [WEIGHTS[k] for k in live])[0]
            item_id = pools[name].pop()
            if not pools[name]:
                live.remove(name)
            if item_id in taken:
                continue
            item = fits(item_id, own=name == "heart")
            if item is None:
                continue
            if not relax and artists_seen.get(item.artist, 0) >= SAME_ARTIST:
                skipped[name].append(item_id)
                continue
            taken.add(item_id)
            artists_seen[item.artist] = artists_seen.get(item.artist, 0) + 1
            out.append(item)
            came[item_id] = name
            return True
        return False

    while len(out) < count and draw(relax=False):
        pass
    if len(out) < count:
        # Too few artists for two at most each: more of the same then.
        for name, ids in skipped.items():
            pools[name].extend(reversed(ids))
        while len(out) < count and draw(relax=True):
            pass
    if len(out) < count and len(seen_list) > 0 and like is None:
        # Everything was given out lately: start the round again.
        seen.clear()
        seen_list = []
        shown = taken | liked
        pools["good"] = [i for i in _good_works(library, user, day) if i not in shown]
        pools["heart"] = [i for i in hearts if i not in taken]
        rng.shuffle(pools["good"])
        while len(out) < count and draw(relax=True):
            pass
    seen_list = (seen_list + [i.id for i in out])[-SEEN_MOST:]
    library.keep_state(seen_key(user), seen_list)
    gallery_looks.remember_from(library, user, came)
    if unknown and measure is not None:
        measure(unknown)
    return out
