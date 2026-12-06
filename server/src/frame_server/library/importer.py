"""Adding pictures to the library: museum works, uploads, background jobs."""

from __future__ import annotations

import logging
import math
import random
import secrets
import sqlite3
import threading
import time
from collections import OrderedDict
from collections.abc import Callable, Iterable, Iterator, Mapping, Sequence
from concurrent.futures import Future, ThreadPoolExecutor
from concurrent.futures import wait as wait_for
from dataclasses import dataclass, field, replace
from functools import partial
from itertools import chain, zip_longest
from typing import Any, cast

import httpx
from PIL import Image
from pydantic import ValidationError

from ..imaging.palette import Palette
from . import artist_gaps, wikidata_draws
from .colors import VARNISH_NOTE, analyse, has_colours, saw_blue, tint_spread, with_blue
from .commons import OWN_SOURCES
from .contour import contour
from .dates import text_year
from .draw_plan import Limits, Share, Shared, Yields, fits
from .duplicates import better, dedupe
from .fragments import Fragments, split_part
from .hosts import SHOWN, Resting, as_asked, asking_for, deferrable
from .images import ImageCache
from .lifespan import LifeDates
from .models import Item, ItemKind, Look, PhotoInfo, PlaylistRules
from .museums import (
    MUSEUMS,
    Access,
    Discovery,
    Kind,
    Museum,
    WikimediaCommons,
    _reference,
    asked_by,
    available,
    by_artist,
    client,
    institution,
    museum,
    reachable,
    walled_off,
)
from .pages import reading, search_pages
from .phrases import quote, tokens
from .records import records
from .repo import Library, matches, now_iso
from .verdict import Place, against
from .vocabulary import (
    HIGHLIGHT,
    PICTURE_TYPED_SOURCES,
    TECHNIQUE_KINDS,
    asked_artists,
    asked_topics,
    fold,
    is_grey_copy,
    may_be_grey_copy,
    museum_kind,
    museum_queries,
    object_category,
    stated_type,
    type_tells,
    years,
)
from .wording import Wording

log = logging.getLogger(__name__)

#: Pseudo source: every museum at once.
ALL = "all"
#: Museums asked for works by the artists the owner likes (those on offer).
TASTE_SOURCES = (
    *("aic", "cma", "met", "rijks", "europeana", "smk"),
    *("nga", "mnw", "mnk", "yale", "si", "wellcome", "courtauld", "louvre", "getty"),
    "wikiart",
)
#: Museums that draw random paintings for variety (those on offer). Paris
#: Musées searches titles only, so it is not asked for artists. The Wellcome
#: Collection's paintings are often about medicine (operations, diseases),
#: so it is asked for artists and themes but not for random paintings.
DRAW_SOURCES = (*(s for s in TASTE_SOURCES if s not in ("wellcome", "wikiart")), "paris")
#: Seconds a museum may take over a page of the catalogue's draws (30 for
#: everything else): Paris Musées and the CMA took the whole 30 at 19 of
#: their pages on the night of 2026-12-03, ten minutes of a batch of 107
#: (Mateusz 2026-12-04: „Nie czekać na wolne muzea”, „Wszystkie 3 ok”).
#: Such a wait counts against the museum (``hosts.drawing``): three in a
#: row and it rests, its turns going to the others.
DRAW_WAIT = 15.0
#: Museums that can be asked for their most important works.
HIGHLIGHT_SOURCES = ("met", "cma", "mnw", "mnk")
#: What an older reading of the Rijksmuseum's records kept for a type or a
#: maker its record names by one value, not a list (read right since
#: 2026-11-10; the works taken in before kept the word).
MISREAD = "@language"
#: The museums whose kept works are read again (:meth:`Importer.read_again`)
#: when their reading (``pages.READINGS``) changes, and the library's state
#: that says with which reading each was.
READ_AGAIN = ("rijks", "europeana", "wikiart")
#: Of these, the ones read every night: works keep coming whose record was
#: never read (WikiArt's searches name no medium; its record does, and says
#: which of its "paintings" are drawings, Mateusz 2026-11-22).
READ_ALWAYS = ("wikiart",)
READ_AGAIN_KEY = "read_again"
#: How long a search waits for typed words to be translated (seconds); an
#: answer that comes later serves the next search.
TRANSLATE_SECONDS = 5.0
#: Museum works seen in search results, kept in memory so that opening one
#: needs no second request.
REMOTE_MEMO = 5000
#: Works searches showed, kept on disk (in library/records.py's store) for
#: a card whose museum does not answer: as long as this many days.
SEEN = "seen"
SEEN_DAYS = 365.0
#: Works' own records (a card's, asked of the museum once) kept on disk for
#: good, as a work the owner keeps is (Mateusz 2026-11-13: "gdy mamy na
#: dysku, to po co ich pytamy?"). A search's rows are shorter (WikiArt's
#: name no technique nor the museum it hangs in), so they are not this.
CARDS = "card"
#: Sources whose paintings often come as black-and-white copies (album
#: plates, old photographs): their results' thumbnails are looked at before
#: they are shown. How many verdicts are remembered.
GREY_PRONE = ("wmc", "europeana")
SPREAD_MEMO = 20_000
#: Works a search showed, waiting to join the catalogue; more are left out.
SEARCHED_QUEUE = 400
#: Works a search showed that were taken or left out, not looked at again.
SEARCHED_MEMO = 5_000
#: Works a search brought but did not show (another colour, other years,
#: another artist) whose thumbnail is here already, waiting to join the
#: catalogue after the shown ones; more are left out ...
SPARE_QUEUE = 400
#: ... and this many are taken at a time, so works shown meanwhile go first.
SPARE_BATCH = 24
#: Those whose thumbnail is not here wait last, their thumbnails fetched as
#: the museums' limits allow (Mateusz 2026-11-13: "skoro pobieramy już
#: opis, to może warto już przy okazji zabrać także miniaturę?"); more are
#: left out.
FAR_QUEUE = 400
#: Both queues, kept over a restart (an update took the works shown before
#: it had taken them in, 2026-11-13), written at most this often (seconds)
#: as they grow, and after each batch taken.
SEARCHED_STATE_KEY = "searched_queue"
SEARCHED_SAVE_EVERY = 10.0
#: Museum searches answered lately, kept for the same page asked again (a
#: set of Odkrywaj opened once more): how many and how long. The Met asks
#: for each of a page's 24 works on its own, so a page takes it seconds.
SEARCH_MEMO = 300
SEARCH_SECONDS = 3 * 3600.0
#: The kind a page of copies is kept under (:meth:`Importer.search`).
COPIES = "copies"
#: Ids of works found as copies alone (``Museum.photographed``), the newest.
PHOTOGRAPHED_KEPT = 5000
#: How long a search's answer waits for the shapes of works whose museum
#: gives no size (Europeana, the Met, the Rijksmuseum...), measured on their
#: thumbnails; those not measured by then come as landscape and are known
#: the next time.
ASPECT_SECONDS = 2.5


def language_of(key: str) -> str:
    """The language museum ``key`` searches in."""
    found = MUSEUMS.get(key)
    return found.language if found is not None else "en"


def quotes_of(key: str) -> bool:
    """Whether museum ``key``'s search keeps to a quoted phrase."""
    found = MUSEUMS.get(key)
    return found.phrases if found is not None else False


@dataclass(frozen=True)
class Asked:
    """Words typed in Szukaj as the museums are asked them: each museum's
    text (its language; phrases quoted where its search keeps to them) and,
    for each token, its forms a work found must have one of (as typed and
    translated: "nocna straż", "night watch", "ronde de nuit"; Mateusz
    2026-11-09: a museum's answer without the words is no answer)."""

    texts: dict[str, str]
    said: list[list[str]]


def span(rules: PlaylistRules) -> tuple[int | None, int | None]:
    """The years to ask museums for ``rules``: their own range within their
    periods'. Most museums' date filters know no years before Christ, so
    such a start is left open and such an end is year 1; what comes back is
    checked against the exact years anyway."""
    start, end = years(rules.terms)
    if rules.year_from is not None:
        start = rules.year_from if start is None else max(start, rules.year_from)
    if rules.year_to is not None:
        end = rules.year_to if end is None else min(end, rules.year_to)
    if start is not None and start < 1:
        start = None
    if end is not None and end < 1:
        end = 1
    return start, end


def fill_queries(rules: PlaylistRules) -> list[str]:
    """What Discover's search asks the museums for ``rules``, one text per
    artist: the words, the artist and the first style or subject."""
    words = rules.query.strip()
    texts = [
        " ".join(w for w in (words, artist, *asked_topics(rules.artists, artist, rules.terms)) if w)
        for artist in asked_artists(rules.artists, rules.terms) or [""]
    ]
    return [t for t in dict.fromkeys(texts) if t]


@dataclass
class Job:
    id: str
    description: str
    total: int = 0
    done: int = 0
    failed: int = 0
    #: Drawn but left out, e.g. too weak on e-paper.
    skipped: int = 0
    finished: bool = False
    error: str = ""
    item_ids: list[str] = field(default_factory=list)

    def __post_init__(self) -> None:
        #: Set to have it end with the works it has (a batch of the night's
        #: draws whose time is over, 2026-12-01: a batch begun two minutes
        #: before its step's end went on for forty); its parts share it.
        #: No field: the app is sent a job's fields.
        self.over: threading.Event = threading.Event()
        #: Told of the works taken in, :attr:`group` at a time, before more
        #: are drawn (Mateusz 2026-12-01: „czy kroki nie powinny iść dzieło
        #: po dziele?… po 10”): a group goes through the rest of its way
        #: while the museums are left alone.
        self.each: Callable[[list[str]], None] | None = None
        self.group = 0
        self._handed: set[str] = set()
        #: Of :attr:`skipped`, those left out only once their picture came
        #: (black-and-white copies of paintings); the rest cost no picture.
        self.grey = 0

    def part(self, description: str) -> Job:
        """A part of this job with its own count, told to end with it."""
        part = Job(id=self.id, description=description)
        part.over = self.over
        return part

    def hand(self, whole: bool = False) -> None:
        """The works taken in since the last time, told to :attr:`each`
        once there are :attr:`group` of them (``whole``: however few)."""
        if self.each is None:
            return
        # By id, not by place: a better copy takes a worse one's place in
        # the list (``Importer._take_from``), and has its own way to go.
        fresh = [i for i in self.item_ids if i not in self._handed]
        if not fresh or (len(fresh) < self.group and not whole):
            return
        self._handed.update(fresh)
        try:
            self.each(fresh)
        except Exception:
            log.exception("job %s: a group's way", self.description)


def _untold(item: Item) -> bool:
    """``item`` is worth reading again from its museum (:meth:`Importer.
    read_again`): Europeana's only for a maker kept as the provider's id
    ("250_person", Michael Ancher's at SMK; reading 7; the Thyssen's
    "MTB-PE-394", Jongkind's, reading 8), for none (the Rijksmuseum's
    painters given as agents only) or for a museum ("Statens Museum for
    Kunst", reading 9)."""
    if item.source == "europeana":
        return not item.artist.strip() or _reference(item.artist) or institution(item.artist)
    if item.source in READ_ALWAYS:
        return not item.medium.strip()
    return MISREAD in (item.artist, item.classification) or not type_tells(item)


def _read_anew(item: Item, fresh: Item | None) -> dict[str, str]:
    """What of the kept ``item`` changes to its museum's record as read
    today (``fresh``; None: the museum no longer shows the work): its type,
    where the record says one, and a misread word in any case. A maker
    read right stays as kept (with its "possibly")."""
    fixes: dict[str, str] = {}
    if item.source in READ_ALWAYS:
        # Its medium alone: its type is the same for every work.
        medium = fresh.medium if fresh is not None else ""
        return {"medium": medium} if medium and medium != item.medium else {}
    told = fresh.classification if fresh is not None else ""
    if told != item.classification and (told or item.classification == MISREAD):
        fixes["classification"] = told
    if item.artist == MISREAD or _reference(item.artist) or institution(item.artist):
        fixes["artist"] = fresh.artist if fresh is not None else ""
    elif not item.artist.strip() and fresh is not None and fresh.artist:
        fixes["artist"] = fresh.artist
    if item.source == "europeana":
        fixes.pop("classification", None)  # read again for the maker only
    return fixes


#: Works in a row a dated draw lets by outside its years before it gives
#: up: a museum that does not filter by years walks its pages otherwise.
DATED_MISSES = 48


def _dated(stream: Iterator[Item], spec: Discovery) -> Iterator[Item]:
    """``stream``'s works made in ``spec``'s years (museums' dates are
    coarse; some ignore them); stops after :data:`DATED_MISSES` misses."""
    if spec.year_from is None and spec.year_to is None:
        yield from stream
        return
    misses = 0
    for item in stream:
        if spec.fits(item):
            misses = 0
            yield item
            continue
        misses += 1
        if misses >= DATED_MISSES:
            return


def _first(stream: Iterator[Item], told: Callable[[], None]) -> Iterator[Item]:
    """``stream``, ``told`` once it is first asked for a work: an artist the
    batch's time ran out before is not noted as asked (``artist_gaps.mark``)."""
    told()
    yield from stream


def _made_by(stream: Iterator[Item], creator: artist_gaps.Creator) -> Iterator[Item]:
    """``stream``'s works whose artist's name holds ``creator``'s surname:
    a museum's search for a name brings works after him and of him too."""
    surnames = {n.split()[-1] for n in creator.names() if n.split()}
    for item in stream:
        words = set(fold(item.artist or "").replace(",", " ").split())
        if surnames & words:
            yield item


def dated(item: Item) -> Item:
    """``item`` with the year its date in words gives ("1st century A.D.",
    Getty, V&A, Yale), when its source's reader left none: as an imported
    work gets it, so that a set of a period (Epoki) keeps it."""
    if item.year is not None or item.source in OWN_SOURCES or not item.date_text:
        return item
    year = text_year(item.date_text)
    return item if year is None else item.model_copy(update={"year": year})


def _told(err: Exception) -> int:
    """How loud a museum's failure is in the log: one left alone for a
    while (its wall, its errors, its spent quota) is refused here with
    nothing sent, at every search, and its rest has a line of its own
    already (Paris Musées' spent quota: 169 warnings in eight days,
    2026-11-23…30)."""
    return logging.INFO if isinstance(err, Resting) else logging.WARNING


class Importer:
    def __init__(
        self,
        library: Library,
        cache: ImageCache,
        palette: Palette,
        http: Callable[[], httpx.Client] = client,
        access: Callable[[], Access] = Access,
    ) -> None:
        self.library = library
        self.cache = cache
        self.palette = palette
        self.http = http
        self._access = access
        self.life = LifeDates()
        self.jobs: dict[str, Job] = {}
        self._remote: OrderedDict[str, Item] = OrderedDict()
        self._remote_lock = threading.Lock()
        #: ``tint_spread`` of works looked at in search results, by id.
        self._spreads: OrderedDict[str, float] = OrderedDict()
        #: Colour tags of works looked at in search results, by id.
        self._tags: OrderedDict[str, tuple[list[str], dict[str, float]]] = OrderedDict()
        #: Width / height of works whose source gave no size, from their
        #: thumbnails, by id.
        self._aspects: OrderedDict[str, float] = OrderedDict()
        #: Works a search showed, on their way into the catalogue.
        self._searched: OrderedDict[str, Item] = OrderedDict()
        #: Works a search brought but did not show (:meth:`keep_spare`).
        self._spare: OrderedDict[str, Item] = OrderedDict()
        #: Those of them whose thumbnail is still at the museum.
        self._far: OrderedDict[str, Item] = OrderedDict()
        self._searched_seen: OrderedDict[str, None] = OrderedDict()
        self._searched_lock = threading.Lock()
        self._searching: threading.Thread | None = None
        #: Takes in what searches showed, beside ``_searching`` (works not
        #: shown): it does not wait while the app is in use.
        self._showing: threading.Thread | None = None
        #: The shown works being taken in now (:meth:`take_shown`).
        self._taking: list[Item] = []
        #: Techniques of "Sztuki inne" with room left in the catalogue: works
        #: of them a search showed are kept too.
        self._searched_room: tuple[str, ...] = ()
        self._searched_saved = 0.0
        #: Pages of museum searches (:data:`SEARCH_MEMO`): when asked, how
        #: many in all, the works.
        self._pages: OrderedDict[
            tuple[str, str, int, int, str, bool], tuple[float, int, list[Item]]
        ] = OrderedDict()
        #: Works found as copies of works held alone (``Museum.photographed``):
        #: laid over a work's picture, never taken in as works of their own.
        self.photographed: dict[str, None] = {}
        #: Pages kept on disk that are asked again behind (library/pages.py).
        self._asking: set[tuple[str, str, int, int, str, bool]] = set()
        #: Pages being asked for now, and whether by work that may wait (the
        #: background's): another asking for the same one waits for that
        #: answer instead of asking the museum again, unless it may not wait
        #: and that one may.
        self._inflight: dict[tuple[str, str, int, int, str, bool], tuple[Future[Any], bool]] = {}
        #: Words typed in Szukaj in the museums' languages (the language
        #: model's, set by the service); none: asked as typed.
        self.translate: Callable[[str, float], Wording] | None = None
        #: Words for how works look as searches museums answer
        #: (``ai.look_words.LookWords.searches``), and the works a museum
        #: brought that look so, nearest first (``looks.Looks.judge``).
        self.look_searches: Callable[[str], list[Wording]] | None = None
        self.judge_look: Callable[[str, list[Item]], list[Item]] | None = None
        #: Fragments of works (library/fragments.py), set by the service:
        #: a fragment's id (``<work>~p<n>``) is made from its work's.
        self.fragments: Fragments | None = None
        #: Told of the works each import took into the library (set by the
        #: service: their pictures are laid over the artist's other works,
        #: ``twins``, so that a copy under another title is one work before
        #: the night; Mateusz 2026-11-13, sunflowers twice in a playlist).
        self.taken: Callable[[list[Item]], None] = lambda items: None

    def access(self) -> Access:
        """The owner's current choices, with the shared death-year cache."""
        access = self._access()
        if self.life.europeana_key != access.europeana_key:
            self.life = LifeDates(access.europeana_key)
        return replace(access, life=self.life)

    def sources(self) -> list[str]:
        """Keys of the sources on offer now."""
        return list(available(self.access()))

    def reachable(self) -> list[str]:
        """Sources that may answer, those the owner turned off too (for the
        works of museums chosen in Szukaj)."""
        return reachable(self.access())

    def asked_sources(self, kind: Kind = "any") -> list[str]:
        """The sources on offer that a search for ``kind`` asks: those of one
        kind only (``Museum.only``) just for that kind."""
        return [k for k in self.sources() if MUSEUMS[k].only in (None, kind)]

    def known(self, item_id: str) -> Item | None:
        """A museum work a search showed lately, without asking the museum."""
        with self._remote_lock:
            return self._remote.get(item_id)

    def remember(self, items: Iterable[Item]) -> None:
        new: dict[str, Item] = {}
        with self._remote_lock:
            for item in items:
                if self._remote.get(item.id) != item:
                    new[item.id] = item
                self._remote[item.id] = item
                self._remote.move_to_end(item.id)
            while len(self._remote) > REMOTE_MEMO:
                self._remote.popitem(last=False)
        if new:
            self._keep_seen(new)

    def _keep_seen(self, items: Mapping[str, Item]) -> None:
        """Works a search showed, kept on disk (:data:`SEEN`): a card opened
        later, after a restart or while its museum does not answer, shows
        them as they were seen (WikiArt refused a login and a work's card
        came up empty with a raw 502, 2026-11-13)."""
        self._store(SEEN, items)

    def seen(self, item_id: str) -> Item | None:
        """A museum work as a search showed it lately (:meth:`_keep_seen`)."""
        return self._stored(SEEN, item_id, SEEN_DAYS)

    def remote(self, item_id: str) -> Item | None:
        """A museum work by its id, without adding it to the library: from
        recent search results, else its own record kept on disk (:data:`CARDS`),
        else asked from the museum; when the museum does not answer, as a
        search showed it (:meth:`seen`)."""
        with self._remote_lock:
            if item_id in self._remote:
                return self._remote[item_id]
        if (split := split_part(item_id)) is not None:
            return self._fragment(*split)
        source, _, source_id = item_id.partition(":")
        if source not in self.sources() or not source_id:
            return None
        access = self.access()
        card = self._card_key(item_id, access)
        if (kept := self._stored(CARDS, card, math.inf)) is not None:
            with self._remote_lock:
                self._remote[item_id] = kept
            return kept
        try:
            with self.http() as http:
                item = museum(source, http, access).fetch(source_id)
        except httpx.HTTPError as err:
            kept = self.seen(item_id)
            if kept is None:
                raise
            log.info("%s: %s; shown as a search saw it", item_id, err)
            with self._remote_lock:
                self._remote[item_id] = kept
            return kept
        if item is not None:
            self.remember([item])
            self._store(CARDS, {card: item})
        return item

    @staticmethod
    def _card_key(item_id: str, access: Access) -> str:
        """A work's own record is kept by the reading of its museum (a new
        reading asks again, as for pages) and by "Użytek prywatny" (other
        licences)."""
        source = item_id.partition(":")[0]
        return f"{reading(source)}|{int(access.private_use)}|{item_id}"

    def _store(self, store: str, items: Mapping[str, Item]) -> None:
        folder = self._access().data_dir
        if folder is None:
            return
        try:
            records(folder).put_many(
                store, {key: item.model_dump(mode="json") for key, item in items.items()}
            )
        except (OSError, sqlite3.Error) as err:
            log.warning("works not kept (%s): %s", store, err)

    def _stored(self, store: str, key: str, days: float) -> Item | None:
        folder = self._access().data_dir
        if folder is None:
            return None
        try:
            found, record = records(folder).get(store, key, days=days)
        except (OSError, sqlite3.Error):
            return None
        if not found or not isinstance(record, dict):
            return None
        try:
            return Item.model_validate(record)
        except ValidationError:
            return None

    def read_again(self, quiet: Callable[[], bool] = lambda: True) -> int:
        """The kept works whose museum's type tells the server nothing, or
        that an older reading got wrong (:data:`MISREAD`), read again from
        their museum, once for each of its readings: a work keeps what was
        read the day it came, however the reading is mended since (70 of
        the Rijksmuseum's typed "@language" and twelve "by" it, 28 "design"
        or "grisaille" that the museum also calls a drawing or a painting,
        2026-11-11). Most records are kept at home (library/records.py);
        the others are asked one after another while ``quiet``, and the
        next night goes on where a night stopped. Only the type and a
        misread maker change; of WikiArt's works (:data:`READ_ALWAYS`,
        read every night while they have none) the medium, and their colours
        are measured again. Returns how many works did."""
        read = dict(self.library.get_state(READ_AGAIN_KEY, {}))
        changed = 0
        for source in READ_AGAIN:
            if source not in self.sources() or (
                source not in READ_ALWAYS and read.get(source) == reading(source)
            ):
                continue
            works = [i for i in self.library.all_items() if i.source == source and _untold(i)]
            with self.http() as http:
                asked = museum(source, http, self.access())
                for item in works:
                    if not quiet():
                        return changed
                    try:
                        fresh = asked.fetch(item.source_id)
                    except (httpx.HTTPError, ValueError):
                        log.info("%s could not be read again tonight", item.id)
                        return changed
                    if fixes := _read_anew(item, fresh):
                        kept = self.library.update(item.id, **fixes)
                        changed += 1
                        if "medium" in fixes and kept is not None and kept.colors:
                            # Whether one strong tint is monochrome goes
                            # by whether the work is painted.
                            try:
                                self.measure_again(kept)
                            except (httpx.HTTPError, OSError, ValueError) as err:
                                log.info("%s not measured again: %s", item.id, err)
            read[source] = reading(source)
            self.library.set_state(READ_AGAIN_KEY, read)
        return changed

    def _fragment(self, work_id: str, n: int) -> Item | None:
        """The ``n``-th fragment of the work ``work_id`` (library/fragments.py)."""
        work = self.resolve(work_id) if self.fragments is not None else None
        if work is None or self.fragments is None:
            return None
        item = self.fragments.part(work, n)
        if item is not None:
            self.remember([item])
        return item

    def fragments_of(self, item: Item) -> list[Item]:
        """``item``'s fragments as works of their own, remembered for their
        cards and thumbnails; [] when it has none."""
        if self.fragments is None:
            return []
        found = self.fragments.items(item)
        self.remember(found)
        return found

    def placed_fragments(
        self, item: Item
    ) -> tuple[list[Item], list[tuple[Item, tuple[float, float, float, float]]]]:
        """``item``'s fragments (as :meth:`fragments_of`), and those whose
        place on it is known with that place (left, top, width, height as
        fractions of the whole)."""
        found = self.fragments_of(item)
        if self.fragments is None or not found:
            return found, []
        parts = self.fragments.parts(item)  # kept: no second question
        places = [
            (fragment, (p.x, p.y, p.w, p.h))
            for fragment, p in zip(found, parts, strict=False)
            if p.x is not None and p.y is not None and p.w is not None and p.h is not None
        ]
        return found, places

    def resolve(self, item_id: str) -> Item | None:
        """A library item, or a museum work that is not (yet) in the library."""
        return self.library.get(item_id) or self.remote(item_id)

    def save(self, item_id: str) -> Item | None:
        """The library item, adding the museum work first if it is not there:
        a work is kept once the owner does something with it."""
        existing = self.library.get(item_id)
        if existing is not None:
            if existing.pooled:
                return self.library.update(item_id, pooled=False) or existing
            return existing
        item = self.remote(item_id)
        return self.add(item) if item else None

    def add(self, item: Item) -> Item:
        """Download the thumbnail, analyse colours and store the item."""
        return self.library.upsert(self._analysed(item))

    def measure_again(self, item: Item) -> Item:
        """The stored work's colours, colour tags and tint from its thumbnail
        as it is now (another picture took the place of the one before);
        its size is the work's and stays."""
        with Image.open(self.cache.ensure_thumb(item)) as thumb:
            spread = tint_spread(thumb)
            colors, tags, shares, varnish = analyse(thumb, spread, item.medium, stated_type(item))
            line = contour(thumb, tags)
        if varnish and saw_blue(self.library.note(item.id, VARNISH_NOTE)):
            tags = with_blue(tags)
        changes: dict[str, Any] = {
            "colors": colors,
            "contour": line,
            "color_tags": tags,
            "color_shares": shares,
            "tint_spread": spread,
            "varnish_blue": varnish,
        }
        return self.library.update(item.id, **changes) or item.model_copy(update=changes)

    def _analysed(self, item: Item) -> Item:
        with Image.open(self.cache.ensure_thumb(item)) as thumb:
            spread = tint_spread(thumb)
            colors, tags, shares, varnish = analyse(thumb, spread, item.medium, stated_type(item))
            line = contour(thumb, tags)
            width, height = item.width, item.height
            if not width or not height:
                width, height = thumb.size
        year = item.year
        if year is None and item.source not in OWN_SOURCES:
            # Dates in words the source's reader left without a year.
            year = text_year(item.date_text)
        return item.model_copy(
            update={
                "year": year,
                "colors": colors,
                "contour": line,
                "color_tags": tags,
                "color_shares": shares,
                "tint_spread": spread,
                "varnish_blue": varnish,
                "width": width,
                "height": height,
            }
        )

    def stream(
        self, source: str, query: str, kind: Kind = "any", wait: float | None = None
    ) -> Iterator[Item]:
        """A museum's search results, page after page (of ``kind``, when
        one), through the kept pages (:meth:`search`). Until 1.145.36 the
        catalogue's and the cards' playlists' searches asked the museum
        themselves, every time from its first page: what Szukaj or a set
        had asked an hour before was asked again, and a playlist's every
        topping up walked the same pages (the audit of 2026-11-11: four
        paths to the museums)."""
        size = min(MUSEUMS[source].page_size, 24)
        page = 1
        while True:
            try:
                total, items = self.search(
                    source, query, limit=size, page=page, kind=kind, wait=wait
                )
            except Exception as err:
                err.add_note(source)  # whoever stops asking says which museum
                raise
            yield from items
            if page * size >= total:
                return
            page += 1

    def search(
        self,
        source: str,
        query: str,
        limit: int = 24,
        page: int = 1,
        wait: float | None = None,
        kind: Kind = "any",
        copies: bool = False,
    ) -> tuple[int, list[Item]]:
        """``limit`` works from ``source``; ``wait``: seconds the source may
        take to answer, when not the client's own; ``kind``: what the
        search asks for (Fotografia: photographs); ``copies``: copies of a
        work held, each to be laid over its picture (``Museum.search_copies``;
        those no other search finds are in :attr:`photographed`). A page
        asked lately comes from memory (:data:`SEARCH_SECONDS`), an older
        one from disk while it is asked again behind (library/pages.py)."""
        access = self.access()
        apart = copies and kind == "any" and getattr(MUSEUMS.get(source), "copies_apart", False)
        # Licences differ with private use: its pages are other pages.
        memo = (source, query, limit, page, COPIES if apart else str(kind), access.private_use)
        with self._remote_lock:
            kept = self._pages.get(memo)
            if kept is not None and time.monotonic() - kept[0] < SEARCH_SECONDS:
                return kept[1], list(kept[2])
        # A page of copies is not kept on disk: which of its works are
        # copies alone (:attr:`photographed`) is known only as asked.
        disk = search_pages(access.data_dir) if access.data_dir and not apart else None
        if disk is not None:
            stored = disk.get(disk.key(*memo))
            if stored is not None:
                fresh, total, items = stored
                self.remember(items)
                if fresh:
                    self._memo(memo, total, items)
                else:  # shown now, asked again behind for the next look
                    self._ask_behind(memo)
                return total, list(items)
        return self._ask(memo, wait)

    def _ask(
        self, memo: tuple[str, str, int, int, str, bool], wait: float | None = None
    ) -> tuple[int, list[Item]]:
        """The museum's page of ``memo``, kept in memory and on disk; asked
        once when several want it at the same time (a set's stream, the
        same page asked again behind, the catalogue)."""
        may_wait = deferrable()
        with self._remote_lock:
            other = self._inflight.get(memo)
            # The background's request waits while the app is in use
            # (hosts.HostGuard.wait_calm): what the app waits for never
            # waits behind it, it asks on its own (2026-11-07: the copies'
            # searches stood until the app was left alone).
            if other is not None and (may_wait or not other[1]):
                asking = other[0]
                mine = False
            else:
                entry: tuple[Future[Any], bool] = (Future(), may_wait)
                asking, mine = entry[0], True
                self._inflight[memo] = entry
        if not mine:
            total, items = asking.result()
            return total, list(items)
        try:
            found = self._ask_museum(memo, wait)
        except BaseException as err:
            asking.set_exception(err)
            raise
        finally:
            with self._remote_lock:
                if self._inflight.get(memo) is entry:
                    del self._inflight[memo]
        asking.set_result(found)
        return found[0], list(found[1])

    def _ask_museum(
        self, memo: tuple[str, str, int, int, str, bool], wait: float | None = None
    ) -> tuple[int, list[Item]]:
        source, query, limit, page, kind, _ = memo
        access = self.access()
        with self.http() as http:
            if wait is not None:
                http.timeout = httpx.Timeout(wait)
            found = museum(source, http, access)
            by = asked_by(query)
            if kind == COPIES:
                total, items = found.search_copies(query, limit=limit, page=page)
                with self._remote_lock:
                    for item_id in found.photographed:
                        self.photographed.pop(item_id, None)
                        self.photographed[item_id] = None
                    while len(self.photographed) > PHOTOGRAPHED_KEPT:
                        del self.photographed[next(iter(self.photographed))]
            elif by is not None and kind == "any":
                total, items = found.search_artist(*by, limit=limit, page=page)
            elif kind == "any":
                total, items = found.search(query, limit=limit, page=page)
            else:
                total, items = found.search_kind(query, cast(Kind, kind), limit=limit, page=page)
        items = self.without_grey([dated(i) for i in items if not against(i, Place.MUSEUM)])
        self.remember(items)
        if items:
            self._memo(memo, total, items)
            if access.data_dir and kind != COPIES:
                pages = search_pages(access.data_dir)
                pages.put(pages.key(*memo), total, items)
        return total, items

    def _memo(
        self, memo: tuple[str, str, int, int, str, bool], total: int, items: list[Item]
    ) -> None:
        with self._remote_lock:
            self._pages[memo] = (time.monotonic(), total, list(items))
            self._pages.move_to_end(memo)
            while len(self._pages) > SEARCH_MEMO:
                self._pages.popitem(last=False)

    def _ask_behind(self, memo: tuple[str, str, int, int, str, bool]) -> None:
        """``memo``'s page asked again in the background (once at a time)."""
        with self._remote_lock:
            if memo in self._asking:
                return
            self._asking.add(memo)

        def ask() -> None:
            try:
                self._ask(memo)
            except Exception as err:
                log.info("search page %s not asked again: %s", memo[:2], err)
            finally:
                with self._remote_lock:
                    self._asking.discard(memo)

        threading.Thread(target=ask, name="search-page", daemon=True).start()

    def spread_of(self, item: Item) -> float | None:
        """``item``'s tint spread, from the library, memory or a small
        thumbnail; None when the thumbnail cannot be had."""
        if item.tint_spread is not None:
            return item.tint_spread
        stored = self.library.get(item.id)
        if stored is not None and stored.tint_spread is not None:
            return stored.tint_spread
        with self._remote_lock:
            if item.id in self._spreads:
                return self._spreads[item.id]
        try:
            with self._thumbnail(item) as img:
                spread = tint_spread(img)
                self._remember_aspect(item, img)
        except (httpx.HTTPError, OSError, ValueError) as err:
            log.info("no thumbnail of %s to look at: %s", item.id, err)
            return None
        with self._remote_lock:
            self._spreads[item.id] = spread
            while len(self._spreads) > SPREAD_MEMO:
                self._spreads.popitem(last=False)
        return spread

    def colours_of(self, item: Item) -> tuple[list[str], dict[str, float]] | None:
        """``item``'s colour tags and shares, from the library, memory or a
        small thumbnail; None when the thumbnail cannot be had."""
        if item.color_tags and item.color_shares:
            return item.color_tags, item.color_shares
        stored = self.library.get(item.id)
        if stored is not None and stored.color_tags and stored.color_shares:
            return stored.color_tags, stored.color_shares
        with self._remote_lock:
            if item.id in self._tags:
                return self._tags[item.id]
        try:
            with self._thumbnail(item) as img:
                spread = tint_spread(img)
                _, tags, shares, _ = analyse(img, spread, item.medium, stated_type(item))
                self._remember_aspect(item, img)
        except (httpx.HTTPError, OSError, ValueError) as err:
            log.info("no thumbnail of %s to look at: %s", item.id, err)
            return None
        with self._remote_lock:
            self._tags[item.id] = (tags, shares)
            self._spreads[item.id] = spread
            for memo in (self._tags, self._spreads):
                while len(memo) > SPREAD_MEMO:
                    memo.popitem(last=False)
        return tags, shares

    def _thumbnail(self, item: Item, urgent: bool = False) -> Image.Image:
        """``item``'s thumbnail to look at, downloaded once and kept: the app
        shows the server's copy of it too, so a sample thrown away was asked
        for again a moment later (2026-11-07)."""
        return Image.open(self.cache.ensure_thumb(item, urgent))

    def _remember_aspect(self, item: Item, img: Image.Image) -> None:
        width, height = img.size
        if (item.width and item.height) or not width or not height:
            return
        with self._remote_lock:
            self._aspects[item.id] = width / height
            self._aspects.move_to_end(item.id)
            while len(self._aspects) > SPREAD_MEMO:
                self._aspects.popitem(last=False)

    def known_aspect(self, item: Item) -> float | None:
        """``item``'s width / height without asking anyone: from its source's
        size, the library's copy, a thumbnail looked at before or the one
        kept here; None when none of them knows."""
        if item.width and item.height:
            return item.width / item.height
        stored = self.library.get(item.id)
        if stored is not None and stored.width and stored.height:
            return stored.width / stored.height
        with self._remote_lock:
            if item.id in self._aspects:
                return self._aspects[item.id]
        path = self.cache.thumb_path(item)
        if path.is_file():
            try:
                with Image.open(path) as img:  # the header only
                    self._remember_aspect(item, img)
            except OSError:
                return None
            with self._remote_lock:
                return self._aspects.get(item.id)
        return None

    def aspect_of(self, item: Item) -> float | None:
        """Like :meth:`known_aspect`, measuring a small thumbnail when need
        be; None when it cannot be had."""
        known = self.known_aspect(item)
        if known is not None or not item.thumb_url:
            return known
        try:
            with self._thumbnail(item, urgent=True) as img:
                self._remember_aspect(item, img)
        except (httpx.HTTPError, OSError, ValueError) as err:
            log.info("no thumbnail of %s to measure: %s", item.id, err)
            return None
        with self._remote_lock:
            return self._aspects.get(item.id)

    def measure(self, items: Iterable[Item], seconds: float = ASPECT_SECONDS) -> None:
        """Measure the shapes of ``items`` whose museum gives no size, for
        at most ``seconds``: the app lays out its grid by them, so a work
        shown as landscape would be cropped. Those not measured in time are
        left for later (the next page, the same search again)."""
        unknown = [i for i in items if self.known_aspect(i) is None and i.thumb_url]
        if not unknown:
            return
        pool = ThreadPoolExecutor(min(len(unknown), 8))
        try:
            futures = [pool.submit(as_asked(self.aspect_of), i) for i in unknown]
            wait_for(futures, timeout=seconds)
        finally:
            # The late ones go on into the memo; those not started don't.
            pool.shutdown(wait=False, cancel_futures=True)

    def in_colors(self, items: list[Item], colors: list[str]) -> list[Item]:
        """``items`` that fit ``colors`` (colour, accent or mood tags, as
        :func:`has_colours`), judged from their thumbnails; museums don't
        know colours."""
        if not colors or not items:
            return items
        with ThreadPoolExecutor(min(len(items), 16)) as pool:
            found = list(pool.map(as_asked(self.colours_of), items))
        return [
            i
            for i, colours in zip(items, found, strict=True)
            if colours and colours[0] and has_colours(colours[0], colors, colours[1])
        ]

    def typed_by_picture(self, items: list[Item]) -> list[Item]:
        """``items`` with the colour tags, from their thumbnails, of those
        whose technique their picture decides (``vocabulary.technique_type``:
        WikiArt's works of a search name no medium, and its type calls its
        drawings paintings): one of one tone is a drawing."""
        untold = [
            i
            for i in items
            if i.source in PICTURE_TYPED_SOURCES
            and not i.medium.strip()
            and not i.color_tags
            and i.thumb_url
        ]
        if not untold:
            return items
        with ThreadPoolExecutor(min(len(untold), 16)) as pool:
            seen_all = list(pool.map(as_asked(self.colours_of), untold))
        found = {i.id: seen for i, seen in zip(untold, seen_all, strict=True)}
        # A grey picture is a drawing by its tint alone (``technique_type``),
        # whichever analysis its tags are of.
        spreads = {i.id: self.spread_of(i) for i in untold if found.get(i.id)}
        return [
            i.model_copy(
                update={
                    "color_tags": seen[0],
                    "color_shares": seen[1],
                    "tint_spread": i.tint_spread if i.tint_spread is not None else spreads[i.id],
                }
            )
            if (seen := found.get(i.id))
            else i
            for i in items
        ]

    def without_grey(self, items: list[Item]) -> list[Item]:
        """``items`` without black-and-white copies of paintings and old
        photographs from art photo archives (:func:`is_grey_copy`), for the
        sources that have many (:data:`GREY_PRONE`)."""
        suspects = [
            i for i in items if i.source in GREY_PRONE and i.thumb_url and may_be_grey_copy(i)
        ]
        if not suspects:
            return items
        with ThreadPoolExecutor(min(len(suspects), 8)) as pool:
            found = pool.map(as_asked(self.spread_of), suspects)
            spreads = {i.id: spread for i, spread in zip(suspects, found, strict=True)}
        return [
            i for i in items if i.id not in spreads or not is_grey_copy(i, spread=spreads[i.id])
        ]

    def import_one(self, source: str, source_id: str) -> Item | None:
        return self.save(f"{source}:{source_id}")

    def search_all(
        self,
        query: str | Mapping[str, str],
        limit: int = 8,
        page: int = 1,
        keys: list[str] | None = None,
        kind: Kind = "any",
        copies: bool = False,
    ) -> tuple[int, list[Item], list[str]]:
        """``limit`` results from every museum (or those of ``keys``) at
        once, interleaved; returns (total, items, museums that failed).
        ``query``: one text for all, or each museum's own (:meth:`typed`);
        ``kind``: what the search asks for, when one kind; ``copies``: see
        :meth:`search`."""

        def ask(key: str) -> tuple[int, list[Item]]:
            text = query if isinstance(query, str) else query.get(key, "")
            if copies:
                return self.search(key, text, limit, page, kind=kind, copies=True)
            return self.search(key, text, limit, page, kind=kind)

        return self._from_all(ask, keys)

    def at_home(
        self, query: Mapping[str, str], limit: int = 8
    ) -> tuple[int, list[Item], list[str]]:
        """What the museums whose lists are kept at home have for ``query``
        (each museum's own words, :meth:`typed`), without asking any of
        them: (total, items interleaved, museums asked). Quick enough for
        every letter typed."""
        access = self.access()
        found: list[list[Item]] = []
        asked: list[str] = []
        total = 0
        with self.http() as http:
            for key in self.asked_sources():
                text = query.get(key, "")
                if not text.strip():
                    continue
                try:
                    answer = museum(key, http, access).only_at_home(text, limit)
                except Exception:
                    log.exception("%s: searching at home failed", key)
                    continue
                if answer is None:
                    continue
                asked.append(key)
                total += answer[0]
                found.append([dated(i) for i in answer[1] if not against(i, Place.MUSEUM)])
        mixed = dedupe([i for i in chain.from_iterable(zip_longest(*found)) if i is not None])
        self.remember(mixed)
        return total, mixed, asked

    def wording(self, text: str, wait: float = TRANSLATE_SECONDS) -> Wording:
        """Words someone typed, with their English and French when Polish."""
        if self.translate is None or not text.strip():
            return Wording(text)
        try:
            return self.translate(text, wait)
        except Exception:
            log.exception("translating %r failed", text)
            return Wording(text)

    def asked(
        self, query: str, keys: Iterable[str] | None = None, wait: float = TRANSLATE_SECONDS
    ) -> Asked:
        """Szukaj's tokens (:mod:`.phrases`) as museums of ``keys`` (all on
        offer) are asked them: each translated on its own, all of them
        wanted (Mateusz, 2026-11-09: never "any of them")."""
        wordings = [self.wording(t, wait) for t in tokens(query)]
        texts: dict[str, str] = {}
        for key in keys or self.sources():
            language = language_of(key)
            said = [w.in_language(language) for w in wordings]
            texts[key] = quote(said) if quotes_of(key) else " ".join(said)
        forms = [
            list(dict.fromkeys(f for f in (w.text, w.en, w.fr, w.pl) if f.strip()))
            for w in wordings
        ]
        return Asked(texts, [f for f in forms if f])

    def _from_all(
        self, ask: Callable[[str], tuple[int, list[Item]]], keys: list[str] | None = None
    ) -> tuple[int, list[Item], list[str]]:
        keys = keys or self.asked_sources()
        with ThreadPoolExecutor(len(keys)) as pool:
            futures = {k: pool.submit(as_asked(ask), k) for k in keys}
        found: list[list[Item]] = []
        failed: list[str] = []
        total = 0
        for key, future in futures.items():
            try:
                count, items = future.result()
            except (httpx.HTTPError, ValueError) as err:
                log.log(_told(err), "asking %s failed: %s", key, err)
                failed.append(key)
                continue
            except Exception:
                # One museum's odd answer must not cost the others' works.
                log.exception("asking %s failed", key)
                failed.append(key)
                continue
            total += count
            found.append(items)
        mixed = dedupe(
            [
                i
                for i in chain.from_iterable(zip_longest(*found))
                if i is not None and not against(i, Place.MUSEUM)
            ]
        )
        self.remember(mixed)
        return total, mixed, failed

    def commons_file(self, name: str) -> Item | None:
        """The work in the Commons file ``name`` (a museum work's picture
        on Wikidata), not added to the library."""
        with self.http() as http:
            found = WikimediaCommons(http, access=self.access()).file(name)
        if found is not None:
            self.remember([found])
        return found

    def copy_of(self, item: Item) -> Item | None:
        """The library's copy of ``item``'s work from another source, unless
        ``item`` is a better copy (``duplicates.better``) than one only the
        server added."""
        twin = self.library.twin(item)
        if twin is None or (twin.pooled and better(item, twin)):
            return None
        return twin

    def search_many(self, source: str, query: str, limit: int) -> list[Item]:
        """Up to ``limit`` results, over as many result pages as that takes."""
        with self.http() as http:
            source_museum = museum(source, http, self.access())
            size = min(limit, source_museum.page_size)
            found: list[Item] = []
            page = 1
            while len(found) < limit:
                total, items = source_museum.search(query, limit=size, page=page)
                found += [i for i in items if not against(i, Place.MUSEUM)]
                if page * size >= total:
                    break
                page += 1
        return found[:limit]

    def import_search(
        self, source: str, query: str, limit: int, job: Job | None = None
    ) -> list[Item]:
        if source == ALL:
            keys = self.asked_sources()
            share = -(-limit // len(keys))
            found = []
            for key in keys:
                try:
                    found += self.search_many(key, query, share)
                except (httpx.HTTPError, ValueError) as err:
                    log.warning("search in %s failed: %s", key, err)
        else:
            found = self.search_many(source, query, limit)
        found = dedupe(found)
        if job is not None:
            job.total += len(found)
        added = []
        for item in found:
            try:
                stored = self.library.get(item.id) or self.copy_of(item) or self.add(item)
                added.append(stored)
                if job is not None:
                    job.done += 1
                    job.item_ids.append(stored.id)
            except (httpx.HTTPError, OSError) as err:
                log.warning("import of %s failed: %s", item.id, err)
                if job is not None:
                    job.failed += 1
        return added

    def fill(
        self,
        rules: PlaylistRules,
        count: int,
        job: Job,
        rng: random.Random | None = None,
        pooled: bool = False,
    ) -> None:
        """Add ``count`` museum works that ``rules`` (a smart playlist) would
        pick, from every museum the rules allow."""
        rng = rng or random.Random()
        offered = self.sources()
        # Sources of one kind only when it asks for that kind.
        named = [s for s in rules.sources if s in offered]
        sources = named or self.asked_sources(museum_kind(rules.terms))
        sources = [s for s in sources if s not in rules.exclude_sources]
        # Colours are only known once the thumbnail is in.
        cheap = rules.model_copy(update={"colors": []})
        highlight = HIGHLIGHT in rules.terms
        if highlight:
            sources = [s for s in sources if MUSEUMS[s].highlights] or sources
        with self.http() as http:
            museums = [museum(s, http, self.access()) for s in sources]
            artists = asked_artists(rules.artists, rules.terms)
            if artists or rules.query:
                # Named artists or words: the museums' own search finds them,
                # asked first as Discover's search asks (with the words and a
                # style or subject), then by the artist or words alone. A
                # style's painters (Nowa Rzeczowość) as named artists.
                alone = [a for a in artists if a] or [rules.query]
                queries = list(dict.fromkeys([*fill_queries(rules), *alone]))
                kind = museum_kind(rules.terms)
                streams = [self.stream(k, q, kind) for q in queries for k in sources]
            else:
                texts = [*rules.styles, *rules.subjects, *museum_queries(rules.terms)] or [""]
                year_from, year_to = span(rules)
                kind = museum_kind(rules.terms)
                # Sources that cannot filter (WikiArt) just when named.
                streams = [
                    m.random_draw(
                        Discovery(
                            year_from=year_from,
                            year_to=year_to,
                            style=text,
                            kind=kind,
                            highlight=highlight,
                        ),
                        rng,
                    )
                    for text in texts
                    for m in museums
                    if m.draws or named
                ]
            rng.shuffle(streams)
            self._take(
                streams,
                count,
                job,
                before=lambda item: matches(item, cheap),
                after=lambda item: matches(item, rules),
                pooled=pooled,
                terms=rules.terms,
            )

    def collect(
        self,
        count: int,
        job: Job,
        *,
        artists: Iterable[str] = (),
        queries: Iterable[tuple[str, str]] = (),
        kinds: Iterable[Kind] = ("painting",),
        highlights: Iterable[Kind] = (),
        rng: random.Random | None = None,
        shares: Sequence[Share] = (),
        yields: Yields | None = None,
        limits: Limits | None = None,
        gaps: Sequence[tuple[Share, artist_gaps.Creator]] = (),
        reached: Callable[[Share, artist_gaps.Creator], None] | None = None,
    ) -> dict[str, tuple[int, int]]:
        """Add ``count`` works the server picks (``pooled``), taking turns
        between works by ``artists``, the museum searches ``queries`` (e.g.
        a theme), works of ``kinds`` drawn at random and museums' most
        important works of ``highlights``. With ``shares`` those replace
        ``kinds``: each share's draws, from the museums ``yields`` picks,
        take its part of the batch (``draw_plan.py``); ``limits`` keeps
        artists and works by nobody known in bounds. ``gaps``: the artists
        each share asks for by name (``artist_gaps.wanted``), ``reached``
        told of each once its works are first asked for: a share with
        some takes :data:`artist_gaps.NAMED` of its works from them, the rest
        from its draws. Returns the shares' (drawn, taken) for each
        "share@museum"."""
        rng = rng or random.Random()
        # The shares with artists to ask for take most of their works from
        # them, by name (Mateusz 2026-12-02: the plan, 90 % of a share).
        asking = {share.key for share, _ in gaps}
        named: dict[str, Share] = {}
        if shares and asking:
            split: list[Share] = []
            for share in shares:
                if share.key not in asking:
                    split.append(share)
                    continue
                part = artist_gaps.NAMED
                named[share.key] = replace(share, share=share.share * part, by="names")
                split += [replace(share, share=share.share * (1 - part)), named[share.key]]
            shares = split
        shared = Shared(count, rng) if shares else None
        with self.http() as http, self.http() as quick:
            # The museums are not waited for long (DRAW_WAIT); Wikidata's
            # questions take their time.
            quick.timeout = httpx.Timeout(DRAW_WAIT)

            def source(key: str) -> Museum:
                if key == wikidata_draws.KEY:
                    return wikidata_draws.WikidataDraws(http, access=self.access())
                return museum(key, quick, self.access())

            # Sources needing a key or a download are left out without them.
            offered = set(self.sources())
            taste = [s for s in TASTE_SOURCES if s in offered]
            # A museum behind its bot wall is left out of the draws while it
            # rests: its places through Wikidata took 926 of the 1835 works
            # of the night of 2026-12-01, paying no heed to the periods
            # (Mateusz: "Tylko w Szukaj"); its turns go to the others.
            draw = [s for s in DRAW_SOURCES if s in offered and not walled_off(s)]
            # Paintings of every period and posters through Wikidata, their
            # pictures from Commons (Mateusz 2026-12-01: „Tak, epoki +
            # plakaty”).
            if WikimediaCommons.offered(self.access()):
                draw.append(wikidata_draws.KEY)
            # The 1900s' paintings still in copyright, with "Użytek prywatny"
            # (Mateusz 2026-12-01: WikiArt as a step of its own).
            if "wikiart" in offered and not walled_off("wikiart"):
                draw.append("wikiart")
            streams = [self.stream(s, a, wait=DRAW_WAIT) for a in artists for s in taste]
            # The artists the catalogue lacks, by name (Mateusz 2026-12-02).
            for share, creator in gaps:
                into = named.get(share.key)
                for key, found in self._by_name(http, share, creator, draw, yields, rng):
                    stream = _first(found, partial(reached, share, creator)) if reached else found
                    if shared is not None and into is not None:
                        shared.add(stream, into, key)
                    streams.append(stream)
            streams += [self.stream(s, q, wait=DRAW_WAIT) for s, q in queries if s in offered]
            if shared is None:
                streams += [
                    source(s).random_draw(Discovery(kind=kind), rng) for kind in kinds for s in draw
                ]
            for share in shares:
                if share.by:
                    continue
                spec = Discovery(kind=share.kind, year_from=share.year_from, year_to=share.year_to)
                fit = [s for s in draw if fits(s, share)]
                picked = (yields or Yields(None)).pick(share, fit, rng)
                streams += [
                    shared.add(_dated(source(s).random_draw(spec, rng), spec), share, s)
                    for s in picked
                    if shared is not None
                ]
            streams += [
                source(s).random_draw(Discovery(kind=kind, highlight=True), rng)
                for kind in highlights
                for s in HIGHLIGHT_SOURCES
                if s in offered
            ]
            rng.shuffle(streams)

            def before(item: Item) -> bool:
                return limits is None or limits.before(item)

            self._take(
                streams,
                count,
                job,
                before=before,
                after=lambda item: True,
                pooled=True,
                shared=shared,
                counted=limits.taken if limits is not None else None,
            )
        return shared.tally() if shared is not None else {}

    def _by_name(
        self,
        http: httpx.Client,
        share: Share,
        creator: artist_gaps.Creator,
        draw: Sequence[str],
        yields: Yields | None,
        rng: random.Random,
    ) -> list[tuple[str, Iterator[Item]]]:
        """(source, stream) of the works of ``creator`` for ``share``: from
        Wikidata and Commons, with "Użytek prywatny" a painter of the 1900s
        on WikiArt, and the museums' works of the kind by the artist's
        name (drawings, prints, posters), the museums its draws pick."""
        found: list[tuple[str, Iterator[Item]]] = []
        if wikidata_draws.KEY in draw:
            wdd = wikidata_draws.WikidataDraws(http, access=self.access())
            found.append(("wdd", wdd.by_artist(creator.qid, rng, share.kind)))
        if "wikiart" in draw and fits("wikiart", share):
            works = self.stream("wikiart", creator.name, wait=DRAW_WAIT)
            found.append(("wikiart", _made_by(works, creator)))
        if share.kind != "painting":
            museums = [s for s in draw if s in MUSEUMS and fits(s, share)]
            picked = (yields or Yields(None)).pick(share, museums, rng)
            found.append(("museums", self._in_museums(picked, creator, share.kind)))
        return found

    def _in_museums(
        self, sources: Sequence[str], creator: artist_gaps.Creator, kind: Kind
    ) -> Iterator[Item]:
        """The museums' works of ``kind`` by ``creator``, one museum after
        another; one that stops answering is left for the next."""
        for source in sources:
            try:
                works = self.stream(source, by_artist(creator.name), kind, wait=DRAW_WAIT)
                yield from _made_by(works, creator)
            except Exception as err:
                log.log(_told(err), "%s stopped answering for %s: %s", source, creator.name, err)

    def collect_other_art(
        self,
        category: str,
        count: int,
        job: Job,
        queries: Iterable[tuple[str, str]] = (),
        rng: random.Random | None = None,
    ) -> None:
        """Add ``count`` works (``pooled``) of one technique of "Sztuki inne"
        (one of ``OBJECT_CATEGORIES``), taking turns between the museums'
        most important works of that kind, the searches ``queries`` (of the
        group's themes) and random draws of the kind; only works of that
        technique are taken."""
        rng = rng or random.Random()
        kind = TECHNIQUE_KINDS[category]
        offered = [s for s in self.asked_sources(kind) if MUSEUMS[s].draws and not walled_off(s)]
        with self.http() as http:

            def source(key: str) -> Museum:
                return museum(key, http, self.access())

            streams = [
                source(s).random_draw(Discovery(kind=kind, highlight=True), rng)
                for s in HIGHLIGHT_SOURCES
                if s in offered
            ]
            streams += [self.stream(s, q) for s, q in queries if s in offered]
            streams += [source(s).random_draw(Discovery(kind=kind), rng) for s in offered]
            rng.shuffle(streams)
            self._take(
                streams,
                count,
                job,
                before=lambda item: object_category(item) == category,
                after=lambda item: True,
                pooled=True,
                terms=[category],
            )

    def collect_searched(
        self,
        category: str,
        searches: Iterable[tuple[str, str]],
        count: int,
        job: Job,
        fits: Callable[[Item], bool],
        most: int = 60,
    ) -> None:
        """Add up to ``count`` works (``pooled``) of one technique of "Sztuki
        inne" that a theme's ``searches`` find and that ``fits`` (its rules,
        once analysed: "Pierwsze kolory" wants colour): a card the catalogue
        has too few works of. ``most`` museum works are looked at, at most:
        each costs the museum requests (2026-11-07: the Library of Congress
        and the Met turned the home address away after a morning's
        catalogue round)."""
        offered = self.asked_sources(TECHNIQUE_KINDS[category])
        self._take(
            [self.stream(s, q) for s, q in searches if s in offered],
            count,
            job,
            before=lambda item: object_category(item) == category,
            after=fits,
            pooled=True,
            terms=[category],
            most=most,
        )

    def discover_all(
        self, spec: Discovery, limit: int = 8, page: int = 1, keys: list[str] | None = None
    ) -> tuple[int, list[Item], list[str]]:
        """Like :meth:`search_all`, for works matching ``spec``."""

        def one(key: str) -> tuple[int, list[Item]]:
            with self.http() as http:
                return museum(key, http, self.access()).discover(spec, limit, page)

        return self._from_all(one, keys)

    def _take(
        self,
        streams: list[Iterator[Item]],
        count: int,
        job: Job,
        before: Callable[[Item], bool],
        after: Callable[[Item], bool],
        pooled: bool = False,
        terms: list[str] | None = None,
        most: int | None = None,
        fits: Callable[[Item], bool] | None = None,
        shared: Shared | None = None,
        counted: Callable[[Item], None] | None = None,
    ) -> None:
        """Take turns between ``streams`` until ``count`` new works pass
        ``before`` (on museum data) and ``after`` (once analysed); pages of
        manuscripts, photographs, sculpture and decorative arts only when
        ``terms`` ask for them; ``most``: museum works looked at, at most.
        A work found by a museum search (``Item.found_for``) that the library
        has already, in this or another copy, remembers that search; with
        ``fits`` (a smart playlist's rules) it counts too, when only that
        made it fit. With ``shared`` a stream of a share stops being asked
        once its share has its works (:class:`Shared`); ``counted`` is told
        of every work taken in."""
        job.total = count
        taken: list[Item] = []
        try:
            self._take_from(
                streams,
                count,
                job,
                before,
                after,
                pooled,
                terms,
                most,
                fits,
                taken,
                shared,
                counted,
            )
        finally:
            if taken:
                try:
                    self.taken(taken)
                except Exception:
                    log.exception("telling of the works taken")

    def _take_from(
        self,
        streams: list[Iterator[Item]],
        count: int,
        job: Job,
        before: Callable[[Item], bool],
        after: Callable[[Item], bool],
        pooled: bool,
        terms: list[str] | None,
        most: int | None,
        fits: Callable[[Item], bool] | None,
        taken: list[Item],
        shared: Shared | None = None,
        counted: Callable[[Item], None] | None = None,
    ) -> None:
        """:meth:`_take`'s turns; each work put in the library is added to
        ``taken``."""
        drawn = 0
        most = max(count * 20, 200) if most is None else most
        while streams and job.done < count and drawn < most and not job.over.is_set():
            asked = [s for s in streams if shared is None or shared.open(s)]
            if not asked:
                break  # every share has its works; the rest have none
            # Shares ahead of the batch wait for those behind it.
            if shared is not None and any(shared.behind(s) for s in asked):
                asked = [s for s in asked if not shared.ahead(s)]
            for stream in asked:
                if job.done >= count or job.over.is_set():
                    break
                if shared is not None and not shared.open(stream):
                    continue
                try:
                    item = next(stream)
                except StopIteration:
                    streams.remove(stream)
                    continue
                except Exception as err:
                    who = ", ".join(getattr(err, "__notes__", ())) or "a museum"
                    log.log(_told(err), "%s stopped answering: %s", who, err)
                    streams.remove(stream)
                    continue
                drawn += 1
                if shared is not None:
                    shared.drew(stream)
                if (known := self.library.get(item.id)) is not None:
                    if item.highlight and not known.highlight:  # taken in before 0.42
                        self.library.update(item.id, highlight=True)
                    self._found_again(known, item.found_for, job, fits)
                    continue
                if (twin := self.copy_of(item)) is not None:
                    self._found_again(twin, item.found_for, job, fits)
                    continue
                if not before(item):
                    continue
                if against(item, Place.SOUGHT, terms or []):
                    job.skipped += 1
                    continue
                try:
                    analysed = self._analysed(item)
                except (httpx.HTTPError, OSError) as err:
                    log.warning("import of %s failed: %s", item.id, err)
                    job.failed += 1
                    continue
                # Black-and-white copies of paintings only show once analysed.
                grey = is_grey_copy(analysed)
                if (
                    grey
                    or not after(analysed)
                    or (shared is not None and not shared.keeps(stream, analysed))
                ):
                    self.cache.remove(item)
                    job.skipped += 1
                    job.grey += grey
                    continue
                worse = self.library.twin(analysed)  # pooled, from a less reliable source
                kept = analysed.model_copy(update={"pooled": pooled})
                self.library.upsert(kept)
                taken.append(kept)
                if counted is not None:
                    counted(kept)
                if worse is not None and worse.id in job.item_ids:
                    # A better copy of a work taken already, in its place.
                    job.item_ids[job.item_ids.index(worse.id)] = item.id
                    continue
                job.done += 1
                job.item_ids.append(item.id)
                if shared is not None:
                    shared.took(stream, kept)
                job.hand()  # a group through its way before more are drawn

    def _found_again(
        self, known: Item, found: list[str], job: Job, fits: Callable[[Item], bool] | None
    ) -> None:
        """``known`` (in the library) found again by the museum searches
        ``found``: it fits them from now on (:meth:`Library.found`), and is
        one of ``job``'s works when only that makes it ``fits``."""
        new = [k for k in found if k not in known.found_for]
        if not new:
            return
        was = fits is not None and fits(known)
        now: Item | None = known
        for key in new:
            now = self.library.found(known.id, key)
        if fits is None or was or now is None or now.excluded or now.id in job.item_ids:
            return
        if job.done < (job.total or 0) and fits(now):
            job.done += 1
            job.item_ids.append(now.id)

    def keep_searched(
        self, items: Iterable[Item], room: Iterable[str] = (), found: str = ""
    ) -> None:
        """Works a search showed, into the catalogue (``pooled``) in the
        background, one at a time so the museums aren't hurried: what the
        owner looks for beats a random draw. As with the catalogue's own
        draws, copies and black-and-white copies are left out, however the
        works would do on e-paper, and manuscripts and the like unless
        their technique has ``room`` (of "Sztuki inne") left. ``found``:
        the search that found them (:meth:`PlaylistRules.search_key`), which
        they fit from then on."""
        with self._searched_lock:
            self._searched_room = tuple(room)
            for item in items:
                if item.id in self._searched or item.id in self._searched_seen:
                    continue
                if len(self._searched) >= SEARCHED_QUEUE:
                    break
                if found and found not in item.found_for:
                    item = item.model_copy(update={"found_for": [*item.found_for, found]})
                self._spare.pop(item.id, None)
                self._far.pop(item.id, None)
                self._searched[item.id] = item
            self._start_searched()
        self._save_searched(soon=True)

    def keep_spare(self, items: Iterable[Item], room: Iterable[str] = ()) -> None:
        """Works a search brought but did not show (another colour, other
        years, another artist: :meth:`.search.MuseumSearch.pages`) into the
        catalogue (``pooled``) like :meth:`keep_searched`'s, after them:
        the museum was asked for them already (Mateusz 2026-11-07). Those
        whose thumbnail is here first, as they cost no request; the others
        after them, their thumbnails fetched as the museums allow (Mateusz
        2026-11-13). They remember no search, as they don't fit it."""
        with self._searched_lock:
            self._searched_room = tuple(room)
            for item in items:
                if (
                    item.id in self._searched
                    or item.id in self._spare
                    or item.id in self._far
                    or item.id in self._searched_seen
                ):
                    continue
                here = self.cache.thumb_path(item).is_file()
                queue, most = (self._spare, SPARE_QUEUE) if here else (self._far, FAR_QUEUE)
                if len(queue) < most:
                    queue[item.id] = item
            self._start_searched()
        self._save_searched(soon=True)

    def resume_searched(self, room: Iterable[str] = (), spare: bool = True) -> int:
        """The works waiting to join the catalogue when the server stopped,
        taken in again (those it has meanwhile left out); those a search
        brought but did not show only with ``spare``; how many."""
        kept = self.library.get_state(SEARCHED_STATE_KEY, {}) or {}

        def read(rows: Any) -> list[Item]:
            found = []
            for row in rows if isinstance(rows, list) else []:
                try:
                    item = Item.model_validate(row)
                except ValidationError:
                    continue
                if self.library.get(item.id) is None:
                    found.append(item)
            return found

        searched = read(kept.get("searched"))
        brought = read(kept.get("spare")) if spare else []
        with self._searched_lock:
            self._searched_room = tuple(room)
            for item in searched:
                self._searched.setdefault(item.id, item)
            for item in brought:
                if item.id not in self._searched:
                    here = self.cache.thumb_path(item).is_file()
                    (self._spare if here else self._far).setdefault(item.id, item)
            self._start_searched()
        return len(searched) + len(brought)

    def _save_searched(self, soon: bool = False) -> None:
        """Both queues into the library's state; ``soon``: unless written
        within :data:`SEARCHED_SAVE_EVERY` seconds (the batch taken writes
        them anyway)."""
        with self._searched_lock:
            now = time.monotonic()
            if soon and now - self._searched_saved < SEARCHED_SAVE_EVERY:
                return
            self._searched_saved = now
            kept = {
                "searched": [i.model_dump(mode="json") for i in self._searched.values()],
                "spare": [
                    i.model_dump(mode="json") for i in [*self._spare.values(), *self._far.values()]
                ],
            }
        self.library.set_state(SEARCHED_STATE_KEY, kept)

    def _start_searched(self) -> None:
        """Starts taking works in, unless it is under way (with
        ``_searched_lock`` held): what searches showed in a thread of its
        own, not held back while the app is in use (Mateusz 2026-11-22: "Tak,
        wprowadź tę zmianę"; they came in only minutes after he had stopped
        searching, so the same search again lacked them), the works not
        shown in the background's, which waits."""
        if self._searched and not (self._showing and self._showing.is_alive()):
            self._showing = threading.Thread(
                target=self._take_showed, name="shown-works", daemon=True
            )
            self._showing.start()
        if (self._spare or self._far) and not (self._searching and self._searching.is_alive()):
            self._searching = threading.Thread(
                target=self._take_searched, name="searched", daemon=True
            )
            self._searching.start()

    def _take_showed(self) -> None:
        """What searches showed, into the catalogue, batch after batch, as
        :data:`hosts.SHOWN` (each museum still at its own pace)."""
        while True:
            with self._searched_lock:
                batch = list(self._searched.values())
                self._searched.clear()
                self._taking = batch
                for item in batch:
                    self._searched_seen[item.id] = None
                while len(self._searched_seen) > SEARCHED_MEMO:
                    self._searched_seen.popitem(last=False)
                if not batch:
                    self._showing = None
            if not batch:
                self._save_searched()  # nothing left waiting
                return
            try:
                with asking_for(SHOWN):
                    self._take(
                        [iter(batch)],
                        len(batch),
                        Job(id="shown", description="shown"),
                        before=lambda item: True,
                        after=lambda item: True,
                        pooled=True,
                        terms=list(self._searched_room),
                    )
            except Exception:
                log.exception("keeping the works searches showed failed")
            finally:
                with self._searched_lock:
                    self._taking = []
            self._save_searched()  # the batch taken (or left out) is no longer waiting

    def _take_searched(self) -> None:
        """The works searches brought but did not show, into the catalogue
        in batches, as the background (waiting while the app is in use)."""
        while True:
            with self._searched_lock:
                queue = self._spare or self._far
                count = min(SPARE_BATCH, len(queue))
                batch = [queue.popitem(last=False)[1] for _ in range(count)]
                for item in batch:
                    self._searched_seen[item.id] = None
                while len(self._searched_seen) > SEARCHED_MEMO:
                    self._searched_seen.popitem(last=False)
                if not batch:
                    self._searching = None
            if not batch:
                self._save_searched()  # nothing left waiting
                return
            try:
                self._take(
                    [iter(batch)],
                    len(batch),
                    Job(id="searched", description="searched"),
                    before=lambda item: True,
                    after=lambda item: True,
                    pooled=True,
                    terms=list(self._searched_room),
                )
            except Exception:
                log.exception("keeping searched works failed")
            self._save_searched()  # the batch taken (or left out) is no longer waiting

    def take_shown(
        self,
        key: str,
        job: Job,
        terms: list[str] | None = None,
        fits: Callable[[Item], bool] | None = None,
    ) -> None:
        """The works a search for ``key`` showed that are still on their way
        into the catalogue (:meth:`keep_searched`), taken in now, in
        ``job``, as the owner's: a smart playlist of that search was saved
        (Mateusz 2026-11-17, de Chirico: "po kliknięciu Zapisz nie zostają
        na niej"). The queue's thread is the background's: it waits while
        the app is in use (``HostGuard.wait_calm``), and a batch of works
        not shown, their thumbnails still at the museums, held the shown
        ones behind it for as long as he looked at the playlist."""
        if not key:
            return
        with self._searched_lock:
            waiting = [i for i in self._searched.values() if key in i.found_for]
            for item in waiting:
                del self._searched[item.id]
                self._searched_seen[item.id] = None
            # Those the thread took and may be waiting with: whichever is
            # first takes each, the other finds it in the library.
            ids = {i.id for i in waiting}
            waiting += [i for i in self._taking if key in i.found_for and i.id not in ids]
        if waiting:
            self._save_searched()
        self._take(
            [iter(waiting)],
            len(waiting),
            job,
            before=lambda item: True,
            after=lambda item: True,
            terms=terms,
            fits=fits,
        )

    def add_upload(
        self,
        data: bytes,
        *,
        kind: ItemKind,
        title: str = "",
        artist: str = "",
        description: str = "",
        photo: PhotoInfo | None = None,
        look: Look | None = None,
        ahead: str | None = None,
    ) -> Item:
        """``ahead``: the id of a work whose pictures are made and which is
        measured, but which is not in the catalogue yet
        (:meth:`.OwnWorks.ahead`)."""
        item = Item(
            id=ahead or f"upload:{secrets.token_hex(6)}",
            kind=kind,
            source="upload",
            source_id="",
            title=title,
            artist=artist,
            description=description,
            date_text=(photo.taken_at or "")[:10] if photo else "",
            added_at=now_iso(),
            photo=photo,
            look=look,
        )
        # A work of his own keeps his photograph as large as he took it.
        width, height = self.cache.store(item, data, master=kind == ItemKind.OWN)
        item = item.model_copy(update={"width": width, "height": height})
        return self._analysed(item) if ahead else self.add(item)

    def start_job(self, description: str, work: Callable[[Job], None]) -> Job:
        job = Job(id=secrets.token_hex(4), description=description)
        self.jobs[job.id] = job

        def run() -> None:
            try:
                work(job)
            except Exception as err:
                log.exception("job %s failed", description)
                job.error = str(err)
            finally:
                job.finished = True

        threading.Thread(target=run, name=f"job-{description}", daemon=True).start()
        return job
