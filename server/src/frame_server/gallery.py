"""Galeria: works one after another on the whole screen, the app's first tab
(Mateusz 2026-11-23: "Kolejność losowa, ale podyktowana polubieniami i
podobieństwem do polubionych").

Each person's own: their hearts (a guest's too, for their own Galeria), the
works that look like the hearted ones (``Looks.neighbours``), the hearted
artists' other works, and a few of the catalogue's good works for
something new; a hearted work comes as a heart only, never as one of the
other three. A person with no hearts yet starts from their Propozycje
dnia and what the household likes. The works given out lately are
remembered for each person, so the next batch brings others.
"""

from __future__ import annotations

import logging
import queue
import random
import threading
from collections.abc import Callable, Iterable
from datetime import date

from pydantic import BaseModel, Field

from .imaging.cut import cut_size
from .library.images import OWN_SOURCES
from .library.models import Item, ItemKind, PlaylistRules
from .library.repo import Library
from .library.verdict import Place, against

#: ``gallery_seen:<user id>``: the works last given out, the newest last.
SEEN_KEY = "gallery_seen"
#: How many works given out are not given again.
SEEN_MOST = 400
#: Hearted works whose look-alikes are asked for in one batch.
SEEDS = 6
#: Look-alikes asked for each of them.
NEAR = 12
#: How likely each kind of work is drawn: a look-alike of a hearted work,
#: a hearted artist's other work, a hearted work again, a good work.
WEIGHTS = {"near": 4.0, "artist": 2.0, "heart": 1.0, "good": 1.0}
#: The catalogue's good works kept for a person for the day.
GOOD_POOL = 240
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

#: The owner's joke in Galeria, kept for the whole household.
JOKE_KEY = "gallery_joke"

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


_good: dict[tuple[str, str, int, int], list[str]] = {}
_good_lock = threading.Lock()


def seen_key(user: str) -> str:
    return f"{SEEN_KEY}:{user}"


def _good_works(library: Library, user: str, day: date) -> list[str]:
    """The catalogue's good works in the day's order (one query of the
    whole catalogue, kept for the day)."""
    key = (user, day.isoformat(), id(library), library.catalogue_version)
    with _good_lock:
        found = _good.get(key)
        if found is None:
            _, items = library.query(
                PlaylistRules(kinds=[ItemKind.ARTWORK]),
                sort="good",
                seed=day.toordinal(),
                limit=GOOD_POOL,
                user=user,
                proposing=True,
            )
            found = [i.id for i in items]
            for old in [k for k in _good if k[1:] != key[1:]]:
                del _good[old]
            _good[key] = found
        return list(found)  # the caller draws from it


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
) -> list[Item]:
    """The next ``count`` works of ``user``'s Galeria, remembered as given
    out. ``starters``: the works to start from without hearts (their
    Propozycje dnia). ``sizes``: how large each work's picture is; with it
    only works high enough for the whole screen come (:func:`tall_enough`),
    and those of unknown size are handed to ``measure`` (at most
    :data:`MEASURE_MOST`) to come once they are known."""
    day = day or date.today()
    rng = rng or random.Random()
    seen_list: list[str] = list(library.get_state(seen_key(user), []))
    seen = set(seen_list)
    shut = library.hidden().ids | library.hidden(user).ids | library.spare_copies()
    hearts = [i for i in library.favorites(user) if library.get(i) is not None]
    household = sorted(library.household_likes())

    pools: dict[str, list[str]] = {k: [] for k in WEIGHTS}
    if hearts:
        pools["heart"] = list(hearts)
        for seed in rng.sample(hearts, min(SEEDS, len(hearts))):
            pools["near"].extend(neighbours(seed, NEAR))
        artists = sorted({it.artist for i in hearts if (it := library.get(i)) and it.artist})
        some = rng.sample(artists, min(ARTISTS, len(artists)))
        pools["artist"] = _artists_works(library, some, user, day)
    else:
        pools["heart"] = starters() + household
        for seed in rng.sample(household, min(SEEDS, len(household))):
            pools["near"].extend(neighbours(seed, NEAR))
    pools["good"] = _good_works(library, user, day)
    # A hearted work comes from the hearts' own pool only: what is drawn as
    # like one, as its artist's or as a good work is one he has not given a
    # heart yet (Mateusz 2026-11-25: other sunflowers he likes too came as
    # like the sunflowers he likes; "Wyłącz").
    liked = set(hearts)
    for name in ("near", "artist", "good"):
        pools[name] = [i for i in pools[name] if i not in liked]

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
    if len(out) < count and len(seen_list) > 0:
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
    if unknown and measure is not None:
        measure(unknown)
    return out
