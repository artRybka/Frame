"""What the frame shows and when: playlist rotation, history, holds."""

from __future__ import annotations

import asyncio
import contextlib
import contextvars
import logging
import random
import threading
import time
from collections import Counter
from collections.abc import Awaitable, Callable, Iterable, Iterator
from concurrent import futures
from concurrent.futures import Future, ThreadPoolExecutor
from datetime import UTC, date, datetime, timedelta
from functools import partial
from pathlib import Path
from typing import TYPE_CHECKING, Any

import httpx
from PIL import Image
from pydantic import BaseModel, Field, PrivateAttr
from starlette.concurrency import run_in_threadpool

from . import local
from .device import MdcError
from .imaging import PRESETS, RenderSettings
from .imaging.grids import MAX_PHOTOS, MIN_PHOTOS
from .imaging.layout import Fit
from .imaging.text import TextBlock
from .kept import kept_ids
from .library import (
    AlbumOrder,
    Item,
    ItemKind,
    Job,
    Note,
    Playlist,
    PlaylistKind,
    PlaylistRules,
    artist_gaps,
    day_picks,
)
from .library.artists import is_artist
from .library.colors import (
    SCORE_VERSION,
    VARNISH_NOTE,
    analyse,
    saw_blue,
    tint_spread,
    tint_strength,
    with_blue,
)
from .library.contour import CONTOUR_VERSION, contour
from .library.draw_plan import YIELDS_KEY, Limits, Share, Yields, shares
from .library.hosts import ASKED_NOW, as_asked, purpose
from .library.icloud import only_copy
from .library.images import Unavailable
from .library.models import Contour
from .library.museums import Kind
from .library.nationality import bio_nationality, life_years, note_nationality, note_years, noun
from .library.photo_text import photo_line, photo_title
from .library.repo import matches, sent_key
from .library.search import fill as fill_by_search
from .library.search import fill_card
from .library.style import AUTO, auto_preset, toned_only
from .library.themes import (
    COVER_MIN,
    SEARCHABLE,
    other_art_searches,
    theme_of_the_day,
    thin_other_art,
    thin_searches,
)
from .library.verdict import COPIES, Why, copy_whys
from .library.viewer import OWNER_ID
from .library.vocabulary import (
    DECORATIVE,
    HIGHLIGHT,
    MANUSCRIPTS,
    OBJECT_CATEGORIES,
    PHOTOGRAPHY,
    SCULPTURE,
    object_category,
    other_art,
    stated_type,
)
from .night import give_way, paced
from .progress import Stage
from .schedule import FrameSettings, Presentation, in_quiet_hours, next_change

if TYPE_CHECKING:
    from .ai import PolishText
    from .night import Night
    from .service import FrameService

log = logging.getLogger(__name__)

SETTINGS_KEY = "settings"
STATE_KEY = "player"
HISTORY_MAX = 50
PREVIEW_BOARD_SECONDS = 300.0  # a previewed Multi board keeps its photos this long
PREVIEW_BOARDS_KEPT = 64
#: Said in the app (the send bar, a card) when no panel is set up yet.
PANEL_NOT_SET = "Ramka nie jest jeszcze ustawiona: podaj jej adres w Połączeniu z ekranem."
#: Next pictures whose originals are downloaded ahead of their turn.
PREFETCH = 8  # as many as "Następne" shows in the app
#: When no picture can be shown (offline, nothing cached), try again after this.
RETRY_AFTER = timedelta(minutes=15)
#: How long a change waits for a work's Polish texts (a translation takes a
#: few seconds, a note from the picture up to half a minute) before it shows
#: the English ones; the next picture's are asked for while it waits its turn.
POLISH_SHOW_SECONDS = 25.0
POLISH_AHEAD_SECONDS = 180.0
#: Works picked by the server for the default rotation (ids, oldest first).
SUGGESTIONS_KEY = "suggestions"
#: Whose Propozycje dnia the frame plays: who last put them on it.
SUGGESTIONS_USER_KEY = "suggestions_user"
#: The works with a study and the works of the day (``study.STATE_KEY``,
#: ``daily.HISTORY_KEY``): the catalogue never deletes them.
STUDY_KEY = "study_items"
DAILY_KEY = "daily_history"
#: Set once the catalogue's manuscripts are gone.
#: Set once the catalogue has been cleared of what it leaves out now.
SET_ASIDE_KEY = "set_aside_dropped"
#: Bump when ``verdict.COPIES`` leave out more, so the catalogue is cleaned again
#: (1: photographs and manuscripts, 2: reproductions and B&W copies,
#: 3: Girona's photo archive, 4: stamps and Athens' Philatelic Postal Museum,
#: 5: black-and-white photographs from Foto Marburg and KIK-IRPA,
#: 6: details by their titles, Openverse's copies of museums' works,
#: 7: details in file names, photographs described in French,
#: 8: state archives' records, letters and poems,
#: 9: natural history collections' photographs of plants).
SET_ASIDE_VERSION = 9
#: What a version leaves out anew: a catalogue cleaned by the one before
#: loses only works with these reasons, not those the owner may still bring
#: back (what the gatekeeper set aside, "Przywróć").
SET_ASIDE_NEW: dict[int, frozenset[Why]] = {
    8: frozenset({Why.RECORDS, Why.DOCUMENT}),
    9: frozenset({Why.NATURE}),
}
#: Version of the colour analysis the library's pictures carry (the key is
#: of the e-paper score it once went with).
SCORE_KEY = "suitability_version"
#: How far ``Player.rescore`` has come: the version it works on, the id of
#: the last picture looked at (they go in the order of their ids) and how
#: many are analysed. A restart goes on from there: the analysis takes
#: hours on the NAS, and the server is updated several times a day.
SCORE_AT_KEY = "suitability_progress"
#: So many pictures are analysed between two writes (some ten minutes on
#: the NAS: what a restart loses at most; each write makes the next list
#: asked for work out its order again).
RESCORE_PORTION = 5000
#: ... resting this long at most before a picture while the app is answered.
RESCORE_REST = 1.0
#: Version of the contours the library's pictures carry (``Player.contours``).
CONTOUR_KEY = "contour_version"
#: The Commons files with a tile set as works ("Pod lupą" in Odkrywaj), and
#: how long they are kept before they are read again.
TILE_WORKS_KEY = "tile_set_works"
TILE_WORKS_FOR = 30 * 86400.0
#: The playlist the photos sent once gather in, newest first.
SENT_NAME = "Historia przesłanych"
#: A rotation with fewer pictures not shown lately asks museums for more,
#: up to ``POOL_SIZE``; Suggestions remember at most ``POOL_MAX`` works.
POOL_LOW = 8
POOL_SIZE = 24
POOL_MAX = 80
#: Smart playlists set to grow by themselves ("Doszukuj w tle", Mateusz
#: 2026-11-22: "taka lista rośnie sama, doszukując sobie dzieła") while the
#: frame plays something else: each asked of the museums for up to
#: ``GROW_SIZE`` works at most every ``GROW_EVERY``; one the museums had
#: nothing more for rests ``GROW_REST``. What each got last, by id.
GROW_SIZE = 24
GROW_EVERY = timedelta(hours=12)
GROW_REST = timedelta(days=7)
GROWN_KEY = "grown_playlists"
#: Artists of the owner's taste asked for when topping up Suggestions.
TASTE_ARTISTS = 6
#: Artists asked for in Szukaj, the latest this many: each search counts as
#: a work kept, at most this much for one artist.
SEARCHED_ARTISTS_KEY = "searched_artists"
SEARCHED_ARTISTS_KEPT = 30
SEARCHED_ARTIST_MAX = 3
#: The catalogue grows by this many works at a time, at most every
#: ``CATALOGUE_EVERY`` (gently for the museums' APIs).
CATALOGUE_BATCH = 300
CATALOGUE_EVERY = timedelta(hours=1)
#: Kinds of the museums' most important works it takes in too.
CATALOGUE_HIGHLIGHTS: tuple[Kind, ...] = ("painting", "print")
#: Highlights the catalogue keeps at least (for "Arcydzieła muzeów"),
#: topped up at most every ``CATALOGUE_HIGHLIGHT_EVERY``.
CATALOGUE_HIGHLIGHT_MIN = 40
CATALOGUE_HIGHLIGHT_EVERY = timedelta(days=1)
#: When the catalogue's highlights were last topped up.
HIGHLIGHTS_KEY = "catalogue_highlights"
#: "Sztuki inne": the share of the catalogue's works each technique keeps,
#: so that Szukaj has some at once (Mateusz 2026-11-06: 6 % in all, 5:4:3:3).
OTHER_ART_SHARES = {PHOTOGRAPHY: 0.02, MANUSCRIPTS: 0.016, SCULPTURE: 0.012, DECORATIVE: 0.012}
#: A technique is cut back to its share only once it holds this many times
#: as much: the share is what the server fills up to. When the catalogue
#: learned that 868 of its "pictures" were objects and books (2026-11-11),
#: a cut to the share would have deleted 863 works in a night, 277 of them
#: manuscripts, sculptures and crafts taken in as such.
OTHER_ART_OVER = 1.5
#: Works of one technique taken in at a time.
OTHER_ART_BATCH = 40
#: Thin cards of "Sztuki inne" filled a night, the thinnest first; each
#: looks at :data:`THIN_DRAWS` museum works at most. A round for all of them
#: by day, with every turnover, brought the Library of Congress's and the
#: Met's bot walls down on the home address (2026-11-07). A full catalogue
#: takes nothing in any more (Mateusz 2026-11-07).
THIN_CARDS_A_NIGHT = 2
THIN_DRAWS = 60
#: How long the room each technique has is trusted (seconds), for searches.
OTHER_ART_ROOM_FOR = 600.0
#: At night a catalogue still filling up takes in at most this many batches.
NIGHT_BATCHES = 15
#: A batch told that its time is over (``Job.over``) is waited for this
#: long, seconds: it ends between two works.
BATCH_ENDS_IN = 120.0
#: A batch asked for by day is of this many works at least: its shares
#: (``draw_plan.Shared``) are of whole works.
BATCH_LEAST = 50
#: The night's new works go through their way this many at a time
#: (``Way.through``; Mateusz 2026-12-01: „po 10”).
GROUP = 10
#: A work's way after it is taken in takes about this long, seconds, until
#: measured (a cut 3 to 5, its facts a moment); and what is kept besides
#: for the last group of a run, seconds.
WAY_FOR = 6.0
GROUP_SPARE = 15.0
#: Groups taken in that wait for their way, at most, while the next is
#: drawn (Mateusz 2026-12-04: the next ten drawn while the ten before go
#: through their way, „Wszystkie 3 ok”): the draws wait when the ways fall
#: this far behind.
WAYS_WAITING = 2
# A picture that waited for the panel and was shown this close before a
# change takes that change's place (``postpone``): as long as the economy
# mode's early change (``panel_app.CHANGE_EARLY_DEEP``).
POSTPONE_PAST = timedelta(minutes=15)


def _log_failure(task: asyncio.Task[object]) -> None:
    if not task.cancelled() and task.exception() is not None:
        log.error("background task failed", exc_info=task.exception())


def utcnow() -> datetime:
    return datetime.now(UTC)


def searched_key(user: str) -> str:
    """Each person's searches (the owner's under the key from before)."""
    return SEARCHED_ARTISTS_KEY if user == OWNER_ID else f"{SEARCHED_ARTISTS_KEY}:{user}"


def museums_fill(playlist: Playlist) -> bool:
    """Whether museums can bring works for ``playlist``: a smart one of
    artworks, not of the owner's hearts or own works."""
    rules = playlist.rules
    return (
        playlist.kind == PlaylistKind.SMART
        and not rules.favorites_only
        and not rules.asks_mine()
        and (not rules.kinds or ItemKind.ARTWORK in rules.kinds)
    )


class Hold(BaseModel):
    """Keep the current picture: until a moment, or until unpinned."""

    until: str | None = None
    forever: bool = False

    def active(self, now: datetime) -> bool:
        return self.forever or (self.until is not None and datetime.fromisoformat(self.until) > now)


#: The ways a work may be laid out on the frame by itself (``Item.fit``):
#: a work in a passe-partout, over the whole frame or with its description;
#: a photo in a passe-partout or over the whole frame (a board of several
#: is the settings' to choose, ``PHOTO_FITS``).
ART_FITS = (Fit.FIT, Fit.FILL, Fit.DESCRIPTION)
PHOTO_ITEM_FITS = (Fit.FIT, Fit.FILL)


def item_fits(item: Item) -> tuple[Fit, ...]:
    return PHOTO_ITEM_FITS if item.kind == ItemKind.PHOTO or item.look is not None else ART_FITS


class PlayerState(BaseModel):
    current_item_id: str | None = None
    current_group: list[str] = Field(default_factory=list)  # MULTI: the other photos shown
    queue: list[str] = Field(default_factory=list)
    #: Added from the app ("Dodaj do kolejki"): shown before ``queue``.
    requested: list[str] = Field(default_factory=list)
    history: list[str] = Field(default_factory=list)
    hold: Hold | None = None
    last_change_at: str | None = None
    #: Who made that change: ``schedule`` or ``app`` (see ``origin_of``).
    last_change_origin: str | None = None
    next_change_at: str | None = None
    last_error: str | None = None
    #: Works sent from the app by someone who sees their cleaning otherwise
    #: than the owner (``Item.cleaned_by``): whether the frame shows them
    #: cleaned, as that person sees them (Mateusz 2026-11-19: "tego kto
    #: wrzuca dane dzieło na ramkę"). Only while on the frame or waiting
    #: in ``requested``; the rotation goes by the owner's.
    cleaned_as: dict[str, bool] = Field(default_factory=dict)
    #: The state as it was written when this one was read (its JSON), for
    #: ``Player._save_state``: what was written since is not written over.
    _read: str | None = PrivateAttr(default=None)


def _line(mine: list[str], base: list[str], theirs: list[str]) -> list[str]:
    """A line of works (the rotation, the owner's picks) changed here
    (``mine``) and by someone else meanwhile (``theirs``), both from
    ``base``: mine, with what they did to theirs done to it. What they took
    out is out, what they put in is in where they put it, and the one they
    sent to the back ("Pomiń") is at the back. A line either of the two
    emptied stays empty: it is to be drawn again."""
    if mine == base:
        return list(theirs)
    if theirs == base:
        return mine
    if not mine or not theirs:
        return []
    was, have = set(base), set(mine)
    gone = was - set(theirs)
    line = [i for i in mine if i not in gone]
    for at, item_id in enumerate(theirs):
        if item_id not in was and item_id not in have:
            line.insert(min(at, len(line)), item_id)
    last = theirs[-1]
    if last in was and base[-1] != last and last in line:
        line.remove(last)
        line.append(last)
    return line


def merged(mine: PlayerState, base: PlayerState, theirs: PlayerState) -> None:
    """``mine`` made the state it would be had its changes been made to
    ``theirs`` (what was written since ``mine`` was read as ``base``):
    what ``mine`` did not change is theirs, what it changed stays, and the
    two lines of works are put together (:func:`_line`)."""
    lines = ("queue", "requested")
    for name in PlayerState.model_fields:
        if name not in lines and getattr(mine, name) == getattr(base, name):
            setattr(mine, name, getattr(theirs, name))
    for name in lines:
        setattr(mine, name, _line(getattr(mine, name), getattr(base, name), getattr(theirs, name)))
    # A work they asked for next is not also waiting its turn in the rotation.
    asked = set(mine.requested)
    if asked.intersection(mine.queue):
        mine.queue = [i for i in mine.queue if i not in asked]


# Pictures the owner sends from the app (not the schedule, the end of a
# timed hold, nor the button on the frame, which is up already): each is one
# more wake for the battery.
SENT_FROM_APP = frozenset({"app", "manual", "playlist", "previous"})


def origin_of(reason: str) -> str:
    """Who changed the picture, for the app: the schedule (a timed change,
    also the end of a timed hold) or the owner from the app (everything else:
    "Pokaż na ramce", a playlist presented, back, next)."""
    return "schedule" if reason == "schedule" else "app"


def hold_from(spec: str | int | None) -> Hold | None:
    """``"next"``/None: until the next scheduled change; ``"forever"``;
    or a number of minutes."""
    if spec in (None, "", "next"):
        return None
    if spec == "forever":
        return Hold(forever=True)
    minutes = int(spec)
    return Hold(until=(utcnow() + timedelta(minutes=minutes)).isoformat(timespec="seconds"))


def caption_for(item: Item, polish: PolishText | None = None, dated: bool = True) -> str:
    """ "Artist — Title, date"; the label on the frame goes without the date
    (``dated=False``, Mateusz 2026-11-08)."""
    if item.kind == ItemKind.PHOTO:
        return " · ".join(p for p in (photo_title(item), photo_line(item)) if p)
    parts = [item.artist, polish.title if polish else item.title]
    text = " — ".join(p for p in parts if p)
    date = ((polish.date if polish else "") or item.date_text) if dated else ""
    return f"{text}, {date}" if date else text


def text_block_for(item: Item, polish: PolishText | None = None) -> TextBlock:
    """What the DESCRIPTION mode prints on the mat; with ``polish``, in Polish."""
    if item.kind == ItemKind.PHOTO:
        info = item.photo
        who = info.contributor if info and info.contributor else ""
        return TextBlock(title=photo_title(item), meta=[m for m in (photo_line(item), who) if m])
    # The author alone, then date · medium; a work the museum gives no date
    # for (not even "ca. 1660") shows its author's life years instead.
    life = life_years(item.artist_bio) if item.artist_bio else ""
    # The author's nationality after the name, before the date (Mateusz
    # 2026-12-21: "po nazwisku, a przed datą podawaj narodowość").
    if polish is not None:
        when = polish.date or item.date_text or note_years(polish.artist_note) or life
        who = note_nationality(polish.artist_note)
        if not who and item.artist_bio:
            who = noun(bio_nationality(item.artist_bio)) or ""
        detail = " · ".join(p for p in (who, when, polish.medium or item.medium) if p)
        return TextBlock(
            title=polish.title, meta=[m for m in (item.artist, detail) if m], body=polish.frame
        )
    who = bio_nationality(item.artist_bio) if item.artist_bio else ""
    detail = " · ".join(p for p in (who, item.date_text or life, item.medium) if p)
    body = item.description or ", ".join(p for p in (item.museum, item.credit) if p)
    return TextBlock(title=item.title, meta=[m for m in (item.artist, detail) if m], body=body)


async def _settled(future: Future[Note | None], seconds: float, item_id: str) -> bool:
    """Whether the Polish texts asked for came within ``seconds``."""
    try:
        await asyncio.wait_for(asyncio.shield(asyncio.wrap_future(future)), seconds)
    except TimeoutError:
        log.info("Polish texts of %s not ready after %.0f s", item_id, seconds)
        return False
    except Exception as err:  # the model is unavailable: English it is
        log.info("Polish texts of %s failed: %s", item_id, err)
        return False
    return True


def _when_taken(item: Item) -> str:
    return (item.photo.taken_at if item.photo else None) or item.date_text or item.added_at


def _when_shared(item: Item) -> str:
    return (item.photo.shared_at if item.photo else None) or item.added_at


def album_order(items: list[Item], order: AlbumOrder) -> list[Item]:
    """An album's photos in the order its playlist shows them."""
    if order == AlbumOrder.RANDOM:
        return random.sample(items, len(items))
    if order == AlbumOrder.ADDED:
        return sorted(items, key=_when_shared, reverse=True)
    return sorted(items, key=_when_taken, reverse=order == AlbumOrder.NEWEST)


class Player:
    def __init__(self, service: FrameService) -> None:
        self.service = service
        self.library = service.library
        self._lock = asyncio.Lock()
        self._trimming = threading.Lock()  # after a change and after a new limit at once
        #: The catalogue turns over and the cache is tidied at night
        #: (:mod:`frame_server.night`); set when the server runs its background.
        self.at_night = False
        #: Works the night's draws brought in, as last run (`grow_at_night`).
        self.night_took = 0
        #: Seconds a new work's way after it is taken in took lately.
        self._way_pace = WAY_FOR
        #: The catalogue was full when last measured: by day (with the
        #: night queue) the files are not counted again until the night.
        self._full = False
        #: When the room of "Sztuki inne" was counted (monotonic), and it.
        self._other_art_room: tuple[float, dict[str, int]] = (0.0, {})
        self._counting_room = threading.Lock()
        #: What the line was last checked for new works with (by day).
        self._caught_up_from: tuple[object, ...] = ()
        self._changes = 0  # under way: from the download of the original to the push
        #: A change made early (:meth:`next_early`): the one after it counts
        #: from the time this one was due, not from now.
        self._due_at: datetime | None = None
        #: The photos of lately previewed Multi boards (:meth:`preview_board`).
        self._preview_boards: dict[tuple[object, ...], tuple[float, list[str]]] = {}
        #: Propozycje dnia being made (:meth:`day_picks`), one at a time.
        self._picking = threading.Lock()
        #: One write of the state at a time (:meth:`_save_state`).
        self._state_lock = threading.Lock()

    @property
    def busy(self) -> bool:
        """A change is under way, the original's download included: the app
        follows it from the start, "Teraz" catches up once it is done."""
        return self._changes > 0

    @contextlib.contextmanager
    def _working(self) -> Iterator[None]:
        self._changes += 1
        try:
            yield
        finally:
            self._changes -= 1

    # -- persisted settings and state --------------------------------------

    @property
    def settings(self) -> FrameSettings:
        return FrameSettings.model_validate(self.library.get_state(SETTINGS_KEY, {}))

    def save_settings(self, settings: FrameSettings) -> FrameSettings:
        old = self.settings
        self.library.set_state(SETTINGS_KEY, settings.model_dump(mode="json"))
        if (old.playlist_id, old.shuffle) != (settings.playlist_id, settings.shuffle):
            self.reset_queue()
        self.reschedule()
        return settings

    @property
    def state(self) -> PlayerState:
        """The state as it is written now: a copy of the caller's own, to
        change and hand to :meth:`_save_state`."""
        text = self.library.state_text(STATE_KEY)
        state = PlayerState() if text is None else PlayerState.model_validate_json(text)
        state._read = text
        return state

    def _save_state(self, state: PlayerState) -> None:
        """Writes ``state`` as read with :attr:`state` and changed since.

        The state is read, changed and written in more than twenty places,
        by the schedule, by "Teraz" (in a thread) and by the app's buttons,
        and between the read and the write of a change of picture lie the
        download of the original, the drawing and the push to the frame:
        seconds, sometimes minutes. Whatever was written meanwhile was
        written over, a work put in the queue or a hold taken off gone
        without a trace (the audit of 2026-11-30, B1). Now what was written
        since the read is kept (:func:`merged`) and ``state`` becomes what
        is written. Kept, not written through (``Library.keep_state``): a
        busy database held this write, and with it the event loop, for as
        long as it was busy."""
        with self._state_lock:
            now = self.library.state_text(STATE_KEY)
            if now != state._read:
                base = PlayerState.model_validate_json(state._read) if state._read else None
                theirs = PlayerState.model_validate_json(now) if now else PlayerState()
                merged(state, base or PlayerState(), theirs)
            self.library.keep_state(STATE_KEY, state.model_dump(mode="json"))
            state._read = self.library.state_text(STATE_KEY)

    def reset_queue(self) -> None:
        """Forget the order of the next pictures; it is drawn again."""
        state = self.state
        state.queue = []
        self._save_state(state)

    def playlist_changed(self, playlist_id: int) -> None:
        """The playlist's pictures or their order changed (e.g. new photos in
        an album): if the frame plays it, the next ones are drawn again."""
        if self.settings.playlist_id == playlist_id:
            self.reset_queue()

    def has(self, item_id: str) -> bool | None:
        """Whether the playlist the frame plays has the work among its works
        now: what :meth:`item_changed` goes by, for a caller on the event
        loop to ask in a thread first. A smart playlist's works are a query
        of the whole catalogue, seconds on the NAS, and every answer of the
        server waited for a heart (22 changes of a work of 2 s and more in
        the log of 2026-11-23…30). None where a change of one work moves
        nothing (Suggestions, or a queue drawn at the next change)."""
        playlist = self.playlist()
        if playlist is None or not self.state.queue:
            return None
        return any(i.id == item_id for i in self.library.playlist_items(playlist))

    def item_changed(self, item_id: str, member: bool | None = None) -> None:
        """A work was liked, unliked, left out or brought back: the queue of
        the playlist the frame plays follows, without a redraw. A work that
        joined the playlist comes right after the next picture (already
        drawn ahead), or at the end if shown lately or the playlist keeps an
        album's order; one that left it is dropped. The owner's picks
        (``queue_next``) stay either way. ``member``: :meth:`has`'s answer,
        where the caller asked already."""
        playlist = self.playlist()
        state = self.state
        if playlist is None or not state.queue:
            return  # Suggestions, or drawn from the playlist at the next change
        if member is None:
            member = any(i.id == item_id for i in self.library.playlist_items(playlist))
        if not member:
            self.unqueue(item_id)
            return
        shown = {state.current_item_id, *state.current_group, *state.requested}
        item = self.library.get(item_id)
        if item is None or item_id in state.queue or item_id in shown:
            return
        if playlist.album is not None or not self.fresh([item]):
            state.queue.append(item_id)
        else:
            state.queue.insert(1, item_id)
        self._save_state(state)

    def unqueue(self, item_id: str) -> None:
        """Forget a work already queued, e.g. one taken out of the playlist."""
        state = self.state
        if item_id in state.queue:
            state.queue = [i for i in state.queue if i != item_id]
            self._save_state(state)

    def sent_as_seen(self, item: Item, user: str) -> None:
        """``item`` sent to the frame by ``user``: shown cleaned or not as
        they see it, where that is not the owner's way."""
        state = self.state
        keep = {state.current_item_id, *state.requested}
        mine = {k: v for k, v in state.cleaned_as.items() if k in keep and k != item.id}
        if item.cleaned_differs(user):
            mine[item.id] = item.cleaned_shown(user) is not None
        if mine != state.cleaned_as:
            state.cleaned_as = mine
            self._save_state(state)

    def queue_next(self, item_id: str) -> None:
        """The owner's pick: shown at the next change, before the rest of
        the queue (and before earlier picks), whatever the frame plays."""
        state = self.state
        state.requested = [item_id, *(i for i in state.requested if i != item_id)]
        state.queue = [i for i in state.queue if i != item_id]
        self._save_state(state)

    def remember_sent(self, item: Item, user: str = OWNER_ID) -> None:
        """A photo ``user`` sent once, shown or queued, goes first in their
        own "Historia przesłanych" (Mateusz, 2026-10-31: one for each
        person); the playlist is made when first needed, and again if they
        deleted it."""
        if item.look is None:
            return
        key = sent_key(user)
        playlist_id = self.library.get_state(key, None)
        playlist = self.library.playlist(playlist_id) if playlist_id is not None else None
        if playlist is None or playlist.owner != user:
            playlist = Playlist(name=SENT_NAME, kind=PlaylistKind.MANUAL, owner=user)
        ids = [item.id, *(i for i in playlist.item_ids if i != item.id)]
        saved = self.library.save_playlist(playlist.model_copy(update={"item_ids": ids}))
        self.library.set_state(key, saved.id)

    def dequeue(self, item_id: str) -> None:
        """Taken out of "Następne" ("Usuń z kolejki"): a pick added with
        ``queue_next`` is taken back, one of the rotation leaves this round
        (it comes again when the rotation is drawn anew). Only picks could
        be taken out before, so a playlist's picture held in "Następne"
        had no "Usuń z kolejki" (Mateusz 2026-12-17)."""
        state = self.state
        if item_id in state.requested or item_id in state.queue:
            state.requested = [i for i in state.requested if i != item_id]
            state.queue = [i for i in state.queue if i != item_id]
            self._save_state(state)

    def arrange(self, item_ids: list[str]) -> None:
        """The pictures of "Następne" in the order the owner moved them to
        with a finger (Mateusz 2026-12-17, as the cards in Playlisty). The
        picks (``requested``) and the rotation (``queue``) are one line
        here: the works named go first, in their order, the rest after them
        as they were. The line stays the same picture for picture, and so it
        is cut again where the last pick now stands: a picture of the
        rotation put before a pick becomes a pick ("W kolejce"), as it was
        set there by hand, and a pick never goes back to the rotation."""
        state = self.state
        line = [*state.requested, *state.queue]
        named = list(dict.fromkeys(i for i in item_ids if i in line))
        if not named:
            return
        order = [*named, *(i for i in line if i not in set(named))]
        asked = set(state.requested)
        cut = max((n + 1 for n, i in enumerate(order) if i in asked), default=0)
        requested, queue = order[:cut], order[cut:]
        if requested == state.requested and queue == state.queue:
            return
        state.requested, state.queue = requested, queue
        self._save_state(state)

    def skip(self, item_id: str) -> None:
        """The owner skips ("Pomiń") a picture waiting its turn: a pick
        added with ``queue_next`` is taken back, one of the rotation goes to
        the end of it, so it comes back only after the rest of the round."""
        state = self.state
        if item_id in state.requested:
            state.requested = [i for i in state.requested if i != item_id]
        elif item_id in state.queue:
            state.queue = [*(i for i in state.queue if i != item_id), item_id]
        else:
            return
        self._save_state(state)

    def reschedule(self) -> None:
        state = self.state
        base = datetime.fromisoformat(state.last_change_at) if state.last_change_at else utcnow()
        state.next_change_at = next_change(base, self.settings).isoformat(timespec="seconds")
        self._save_state(state)

    # -- choosing pictures ---------------------------------------------------

    def candidates(self, settings: FrameSettings | None = None) -> list[Item]:
        settings = settings or self.settings
        playlist = self.playlist(settings)
        if playlist is not None:
            return self.library.playlist_items(playlist)
        # Propozycje dnia, in their order; until the day's are made, those
        # of before (Suggestions with the owner's own works, or the library).
        picked = self._day_ids()
        if picked:
            found = (self.library.get(i) for i in picked)
            return [i for i in found if i is not None and not i.excluded]
        suggested = [i for i in self.suggestions() if not i.excluded]
        own = self.library.query(PlaylistRules(kinds=[ItemKind.OWN]))[1]
        if suggested:
            return suggested + own
        rules = PlaylistRules(kinds=[ItemKind.ARTWORK, ItemKind.OWN])
        return self.library.query(rules, sort="recent")[1]

    def playlist(self, settings: FrameSettings | None = None) -> Playlist | None:
        """The playlist the frame plays; None for Suggestions."""
        settings = settings or self.settings
        if settings.playlist_id is None:
            return None
        return self.library.playlist(settings.playlist_id)

    # -- Propozycje dnia ---------------------------------------------------

    @property
    def suggestions_user(self) -> str:
        """Whose Propozycje dnia the frame plays."""
        return str(self.library.get_state(SUGGESTIONS_USER_KEY, OWNER_ID))

    def play_suggestions(self, user: str) -> None:
        """``user`` put Propozycje dnia on the frame: theirs from now on."""
        if user != self.suggestions_user:
            self.library.set_state(SUGGESTIONS_USER_KEY, user)
            self.reset_queue()

    def day_picks(self, user: str, today: date | None = None) -> day_picks.DayPicks:
        """``user``'s Propozycje dnia for today, made now if they are not
        yet (a query of the catalogue for each card: call off the event
        loop). The frame's line is drawn again when the frame plays them."""
        today = today or local.today()
        found = day_picks.kept(self.library, user)
        if found is not None and found.day == today.isoformat():
            return found
        with self._picking:
            found = day_picks.kept(self.library, user)
            if found is not None and found.day == today.isoformat():
                return found  # made meanwhile
            found = day_picks.work_out(self.library, user, today, private=self.settings.private_use)
        if self.settings.playlist_id is None and user == self.suggestions_user:
            self.reset_queue()
        return found

    def _day_ids(self) -> list[str]:
        """The frame's Propozycje dnia as kept; another day's are made again
        in the background (and the line drawn again then)."""
        user = self.suggestions_user
        found = day_picks.kept(self.library, user)
        stale = found is None or found.day != local.today().isoformat()
        if stale and self.service.settings.scheduler and not self._picking.locked():
            threading.Thread(
                target=self.day_picks, args=(user,), name="day-picks", daemon=True
            ).start()
        return found.ids if found is not None else []

    def suggestions(self) -> list[Item]:
        ids = self.library.get_state(SUGGESTIONS_KEY, [])
        spare = self.library.spare_copies()
        found = (self.library.get(item_id) for item_id in ids if item_id not in spare)
        return [i for i in found if i is not None]

    def fresh(self, items: list[Item], settings: FrameSettings | None = None) -> list[Item]:
        """Those of ``items`` not shown within the no-repeat period."""
        settings = settings or self.settings
        cutoff = (utcnow() - timedelta(days=settings.avoid_repeat_days)).isoformat()
        return [i for i in items if not i.last_shown_at or i.last_shown_at < cutoff]

    def taste(self, user: str | None = None) -> list[str]:
        """Artists ``user`` likes (None: the household together), most liked
        first: favourites count most, then works kept in the library (not
        the ones the server picked) and artists lately searched for."""
        scores: Counter[str] = Counter()
        hearts = self.library.household_likes() if user is None else self.library.favorites(user)
        for item in self.library.query(PlaylistRules(kinds=[ItemKind.ARTWORK]))[1]:
            if is_artist(item.artist) and not other_art(item):
                liked = item.id in hearts
                scores[item.artist] += 3 * liked + (not item.pooled)
        searched: Counter[str] = Counter()
        for key in [searched_key(user)] if user is not None else self._searched_keys():
            searched.update(self.library.get_state(key, []))
        for artist, times in searched.items():
            scores[artist] += min(times, SEARCHED_ARTIST_MAX)
        return [artist for artist, score in scores.most_common(TASTE_ARTISTS) if score > 0]

    def hearted(self, user: str) -> list[str]:
        """Artists of the works ``user`` gave a heart, the most hearts
        first (the cards "Ponieważ lubisz" in Discover, Mateusz 2026-11-07:
        "bazuj tylko na serduszkach")."""
        hearts = self.library.favorites(user)
        scores: Counter[str] = Counter()
        for item in self.library.query(PlaylistRules(kinds=[ItemKind.ARTWORK]))[1]:
            if item.id in hearts and is_artist(item.artist) and not other_art(item):
                scores[item.artist] += 1
        return [artist for artist, _ in scores.most_common()]

    def _refill(self, state: PlayerState, settings: FrameSettings) -> None:
        """The whole rotation: pictures not shown lately first, then those
        shown lately. (Only the first part would leave out most of a
        playlist once a few new works join it.)"""
        items = [i for i in self.candidates(settings) if i.id not in state.requested]
        items = [i for i in items if i.id != state.current_item_id] or items
        fresh = {i.id for i in self.fresh(items, settings)}
        parts = [[i for i in items if i.id in fresh], [i for i in items if i.id not in fresh]]
        playlist = self.playlist(settings)
        # Propozycje dnia keep their fours: never shuffled.
        in_order = playlist is None and bool(self._day_ids())
        for part in parts:
            if playlist is not None and playlist.album is not None:
                part[:] = album_order(part, playlist.album.order)
            elif settings.shuffle and not in_order:
                random.shuffle(part)
        state.queue = [i.id for part in parts for i in part]

    def _catch_up(self, state: PlayerState, settings: FrameSettings) -> bool:
        """Once the queue goes on to pictures shown lately, works found since
        (e.g. by a top-up from museums) come first: the queue is drawn
        again. Returns whether it was."""
        head = self.library.get(state.queue[0]) if state.queue else None
        if head is None or self.fresh([head], settings):
            return False
        queued = {*state.queue, *state.requested, state.current_item_id}
        if all(i.id in queued for i in self.fresh(self.candidates(settings), settings)):
            return False
        self._refill(state, settings)
        return True

    def _may_catch_up(self, settings: FrameSettings) -> bool:
        if not self.at_night:
            return True
        key = (self.library.catalogue_stamp(), self.library.stamp()[1], settings.playlist_id)
        if key == self._caught_up_from:
            return False
        self._caught_up_from = key
        return True

    def catch_up(self) -> bool:
        """The night's task: works new to the rotation (the catalogue
        turned over) come before pictures shown lately."""
        state, settings = self.state, self.settings
        if not self._catch_up(state, settings):
            return False
        self._save_state(state)
        return True

    def _pop_next(
        self, state: PlayerState, settings: FrameSettings, picks: bool = True
    ) -> Item | None:
        while picks and state.requested:
            item = self.library.get(state.requested.pop(0))
            if item is not None:  # asked for: shown even if left out of the rotation
                return item
        spare = self.library.spare_copies() | self.library.hidden().ids
        unavailable = self.service.images.unavailable
        self._catch_up(state, settings)
        for _ in range(2):
            while state.queue:
                item = self.library.get(state.queue.pop(0))
                if item is None or item.excluded or item.id in spare or unavailable(item):
                    continue
                return item
            self._refill(state, settings)
        return None

    def _drop(self, item_id: str) -> None:
        """Out of the line: its original cannot be had."""
        state = self.state
        if item_id in state.queue or item_id in state.requested:
            state.queue = [i for i in state.queue if i != item_id]
            state.requested = [i for i in state.requested if i != item_id]
            self._save_state(state)

    def upcoming(self, limit: int = 8) -> list[Item]:
        """The next pictures. Works new to the rotation are let in when
        they can have come: with the night queue, after works joined the
        catalogue, someone's hearts or a playlist changed, not at every
        look at Teraz (which went through the whole playlist each time
        once it went round), and not while the server's start is still
        making what a playlist's list waits for (Teraz waited 48 s for the
        search index after an update, 2026-11-14): the line as it stood
        before the restart, caught up at the next look or change."""
        state, settings = self.state, self.settings
        if not state.queue:
            self._refill(state, settings)
            self._save_state(state)
        elif (
            not self.library.search_coming()
            and self._may_catch_up(settings)
            and self._catch_up(state, settings)
        ):
            self._save_state(state)
        items = (self.library.get(i) for i in [*state.requested, *state.queue][:limit])
        return [i for i in items if i is not None]

    # -- boards of several photos (MULTI) ------------------------------------

    @staticmethod
    def presentation(item: Item, settings: FrameSettings) -> Presentation:
        """How ``item`` is framed: the settings' for photos or for art, or
        the look a photo sent once from the camera roll was given."""
        if item.look is not None:
            look = item.look
            update = {"fit": look.fit, "mat": look.mat, "margin": look.margin}
            pres = settings.photo.model_copy(update=update | {"preset": AUTO, "label": False})
        else:
            pres = settings.photo if item.kind == ItemKind.PHOTO else settings.art
        # Its own way, chosen on its tile in Teraz (``Item.fit``).
        if item.fit is not None and item.fit in item_fits(item) and item.fit != pres.fit:
            pres = pres.model_copy(update={"fit": item.fit})
        return pres

    @classmethod
    def multi(cls, item: Item, settings: FrameSettings) -> bool:
        return item.kind == ItemKind.PHOTO and cls.presentation(item, settings).fit == Fit.MULTI

    def board(
        self,
        item: Item,
        state: PlayerState,
        settings: FrameSettings,
        keep: list[str] | None = None,
        spare: list[Item] | None = None,
    ) -> list[Item]:
        """The photos shown with ``item``: ``item`` alone unless photos are
        shown several to a board. ``keep`` (a redraw) are the ones shown with
        it before; missing photos are taken from the queue (removed from
        it), then from the rest of the playlist, then from ``spare``."""
        if not self.multi(item, settings):
            return [item]
        pres = settings.photo
        kept = [i for i in (self.library.get(x) for x in keep or []) if i and not i.excluded]
        if pres.multi_random:
            count = len(kept) + 1 if kept else random.randint(MIN_PHOTOS, MAX_PHOTOS)
        else:
            count = pres.multi_count
        board = [item, *(i for i in kept if i.id != item.id)][:count]
        taken = {i.id for i in board}
        for item_id in list(state.queue):
            if len(board) >= count:
                break
            other = self.library.get(item_id) if item_id not in taken else None
            if other is not None and other.kind == ItemKind.PHOTO and not other.excluded:
                state.queue.remove(item_id)
                board.append(other)
                taken.add(item_id)
        if len(board) < count:
            rest = [
                i
                for i in self.candidates(settings)
                if i.kind == ItemKind.PHOTO and not i.excluded and i.id not in taken
            ]
            random.shuffle(rest)
            board += rest[: count - len(board)]
            taken |= {i.id for i in board}
        if len(board) < count and spare:
            more = [i for i in spare if i.id not in taken and not i.excluded]
            board += more[: count - len(board)]
        return board

    def preview_board(self, item: Item, settings: FrameSettings) -> list[Item]:
        """The board a preview of ``item`` shows: the one on the frame if
        ``item`` is current, else the photos that would join it next.

        Kept for :data:`PREVIEW_BOARD_SECONDS`: the app asks for one preview
        per grid, margin and mat, and finding the photos went through the
        whole catalogue each time (about 1 s on the NAS, on the server's
        event loop; Mateusz 2026-11-08: "buduje się ekstremalnie długo")."""
        state = self.state
        keep = state.current_group if state.current_item_id == item.id else None
        if not self.multi(item, settings):
            return [item]
        pres = settings.photo
        if pres.multi_random and not keep:
            # A random count, the same each time for one photo: the board the
            # app draws and the preview it then gets must hold the same photos.
            count = random.Random(item.id).randint(MIN_PHOTOS, MAX_PHOTOS)
            photo = pres.model_copy(update={"multi_random": False, "multi_count": count})
            settings = settings.model_copy(update={"photo": photo})
            pres = photo
        key = (
            item.id,
            pres.multi_random,
            pres.multi_count,
            settings.playlist_id,
            state.current_item_id,
            tuple(keep or ()),
            tuple(state.queue[:MAX_PHOTOS]),
        )
        now = time.monotonic()
        kept = self._preview_boards.get(key)
        if kept is not None and now - kept[0] < PREVIEW_BOARD_SECONDS:
            found = [self.library.get(i) for i in kept[1]]
            if all(i is not None for i in found):
                return [i for i in found if i is not None]
        # A playlist of art has no photos to join it: the library's photos
        # and those sent once fill the board, the same ones each time for
        # one photo. Photos are never copies of one another, so a plain look
        # through the items does what a library query did, many times faster.
        listed = [
            i
            for i in self.library.all_items()
            if i.kind == ItemKind.PHOTO and i.look is None and not i.excluded
        ]
        sent = (self.library.get(i) for i in sorted(self.library.sent_photo_ids()))
        spare = sorted([*listed, *(i for i in sent if i is not None)], key=lambda i: i.id)
        random.Random(item.id).shuffle(spare)
        board = self.board(item, state, settings, keep, spare)  # state is a copy: nothing is taken
        if len(self._preview_boards) > PREVIEW_BOARDS_KEPT:
            self._preview_boards.clear()
        self._preview_boards[key] = (now, [i.id for i in board])
        return board

    def chosen_board(
        self, item: Item, ids: list[str], settings: FrameSettings
    ) -> list[Item] | None:
        """A preview's Multi board of the owner's chosen photos (``ids``,
        ``FrameSettings.multi_photos``) as many as the board holds, ``item``
        first; more than chosen: the photos that would join ``item`` fill
        the rest. None when fewer than two of them are left."""
        chosen = [i for i in (self.library.get(x) for x in ids) if i and not i.excluded]
        chosen = [i for i in chosen if i.kind == ItemKind.PHOTO][:MAX_PHOTOS]
        if item.id in {i.id for i in chosen}:
            chosen = [item, *(i for i in chosen if i.id != item.id)]
        if len(chosen) < MIN_PHOTOS:
            return None
        pres = settings.photo
        if pres.multi_random:  # the same count each time for this choice
            count = random.Random(",".join(i.id for i in chosen)).randint(MIN_PHOTOS, MAX_PHOTOS)
        else:
            count = pres.multi_count
        board = chosen[:count]
        if len(board) < count:
            taken = {i.id for i in board}
            more = (i for i in self.preview_board(item, settings) if i.id not in taken)
            board += list(more)[: count - len(board)]
        return board

    # -- showing -------------------------------------------------------------

    def preset_for(self, item: Item, settings: FrameSettings) -> str:
        """The rendering preset ``item`` gets: always chosen by the picture."""
        if item.tint_spread is None:
            # Pictures added before automatic styles: measure the thumbnail once.
            thumb = self.service.images.thumb_path(item)
            if thumb.is_file():
                with Image.open(thumb) as img:
                    spread = tint_spread(img)
                item = self.library.update(item.id, tint_spread=spread) or item
        tint = None
        if toned_only(item):
            # Black and white or sepia: how strong the tint is tells them apart.
            thumb = self.service.images.thumb_path(item)
            if thumb.is_file():
                with Image.open(thumb) as img:
                    tint = tint_strength(img)
        return auto_preset(item, tint)

    def render_settings(self, item: Item, settings: FrameSettings) -> RenderSettings:
        pres = self.presentation(item, settings)
        preset = self.preset_for(item, settings)
        base = PRESETS.get(preset, PRESETS["painting"]).model_copy(deep=True)
        base.layout.fit = pres.fit
        base.layout.mat = pres.mat
        base.layout.margin = pres.margin
        base.layout.orientation = settings.orientation
        base.layout.rotation = settings.rotation
        if not pres.multi_random:
            base.layout.grid = pres.multi_grid
        framing = item.framing.get(settings.orientation.value)
        if framing is not None:
            base.layout.crop = framing.fill
            base.layout.detail = framing.detail
            base.layout.more = list(framing.more)
            base.layout.picture_crop = framing.picture
            base.layout.fit_crop = framing.fit
        polish = self.polish(item, settings)
        if pres.fit == Fit.DESCRIPTION:
            base.text = text_block_for(item, polish)
        base.caption = caption_for(item, polish, dated=False) if pres.label else None
        return base

    # -- Polish texts --------------------------------------------------------

    def _wants_text(self, item: Item, settings: FrameSettings) -> bool:
        pres = self.presentation(item, settings)
        return pres.fit == Fit.DESCRIPTION or pres.label

    def polish(self, item: Item, settings: FrameSettings) -> PolishText | None:
        """The work's Polish texts when they are on and written already."""
        if not self._wants_text(item, settings):
            return None
        return self.service.pl_text.text(item)

    def _ask_polish(self, item: Item, settings: FrameSettings) -> Future[Note | None] | None:
        """Ask for the work's Polish texts first in line, if it has none yet."""
        job = self.service.pl_text
        if not job.enabled() or not job.applies(item) or not self._wants_text(item, settings):
            return None
        future = self.service.ai.need_now(item.id, job.kind)
        return None if future.done() else future

    async def wait_for_polish(self, item: Item, settings: FrameSettings, seconds: float) -> None:
        """Wait up to ``seconds`` for the work's Polish texts; the English ones
        are shown when they take longer (or fail). Never raises."""
        future = self._ask_polish(item, settings)
        if future is not None:
            await _settled(future, seconds, item.id)

    async def show(self, item: Item, reason: str, hold: Hold | None = None) -> None:
        """Render ``item``, publish it and tell the panel. Never raises."""
        async with self._lock:
            state = self.state
            settings = self.settings

            board = self.board(item, state, settings)

            async def work() -> None:
                # Begun at the download.
                self.service.progress.begin(
                    item.title, keep=True, origin=origin_of(reason), item_id=item.id
                )
                await self.wait_for_polish(item, settings, POLISH_SHOW_SECONDS)
                await self._publish(board, settings)
                if state.current_item_id and state.current_item_id != item.id:
                    state.history = [*state.history, state.current_item_id][-HISTORY_MAX:]
                state.current_item_id = item.id
                state.current_group = [i.id for i in board[1:]]
                state.hold = hold
                now = utcnow()
                state.last_change_at = now.isoformat(timespec="seconds")
                state.last_change_origin = origin_of(reason)
                base = max(now, self._due_at) if self._due_at is not None else now
                state.next_change_at = next_change(base, settings).isoformat(timespec="seconds")
                state.last_error = None
                for shown in board:
                    self.library.record_shown(shown.id, reason)
                # Shown now (e.g. sent from the app) while waiting its turn in
                # the rotation: to the back, or the schedule shows it again
                # the same day.
                ids = {shown.id for shown in board}
                if again := [i for i in state.queue if i in ids]:
                    state.queue = [i for i in state.queue if i not in ids] + again
                self._save_state(state)
                if reason in SENT_FROM_APP:
                    self.service.status.note_sent(now)  # a wake on top of the schedule
                await self._push(state)

            await self._guarded(item.id, state, work)

    def needs_restyle(self, old: FrameSettings, new: FrameSettings) -> bool:
        """Whether a settings change must redraw the current picture now.

        Only turning the screen does: the picture would hang sideways.
        A new presentation (framing, mat, style) waits for the next picture
        sent to the frame, so saving it does not wake the panel."""
        if not self.state.current_item_id:
            return False
        return (old.orientation, old.rotation) != (new.orientation, new.rotation)

    def presentation_changed(self, old: FrameSettings, new: FrameSettings) -> bool:
        """Whether pictures are framed differently from now on."""
        return (old.art, old.photo) != (new.art, new.photo)

    async def restyle(self) -> None:
        """Redraw the current picture with the current presentation settings.

        The same picture, framed differently: schedule, hold, history and
        show counts stay as they are. Never raises.
        """
        async with self._lock:
            state = self.state
            item = self.library.get(state.current_item_id) if state.current_item_id else None
            if item is None:
                return
            settings = self.settings
            board = self.board(item, state, settings, keep=state.current_group)

            async def work() -> None:
                # New settings.
                self.service.progress.begin(item.title, origin="app", item_id=item.id)
                await self.wait_for_polish(item, settings, POLISH_SHOW_SECONDS)
                await self._publish(board, settings)
                state.current_group = [i.id for i in board[1:]]
                state.last_error = None
                self._save_state(state)
                await self._push(state)

            await self._guarded(item.id, state, work)
        await self.render_ahead()  # new settings may draw the next one differently too

    def _original(self, shown: Item, urgent: bool) -> Path:
        """The original kept, or the one of the person who sent the work
        and sees its cleaning otherwise (``PlayerState.cleaned_as``)."""
        images = self.service.images
        cleaned = self.state.cleaned_as.get(shown.id)
        reading = shown.cleaned_reading()
        owners = shown.cleaned_shown() is not None
        if shown.id in images.remaking:  # the kept one is being made again
            return images.variant(shown, owners if cleaned is None else cleaned, urgent=urgent)
        if cleaned is not None and reading is not None and cleaned != owners:
            return images.variant(shown, cleaned, urgent=urgent)
        return images.ensure_image(shown, urgent)

    async def _originals(
        self, board: list[Item], settings: FrameSettings, urgent: bool = True
    ) -> bytes | list[bytes]:
        """The picture's original (MULTI: the board's), downloaded if need be;
        ``urgent`` (a change): before the downloads of the background."""
        images = []
        for shown in board:
            path = await run_in_threadpool(self._original, shown, urgent)
            images.append(await run_in_threadpool(path.read_bytes))
        return images if self.multi(board[0], settings) else images[0]

    async def _publish(self, board: list[Item], settings: FrameSettings) -> None:
        """Render the picture (or, MULTI, the board of photos) and publish it."""
        item = board[0]
        extra: dict[str, object] = {"item_id": item.id, "kind": item.kind.value}
        if len(board) > 1:
            extra["item_ids"] = [i.id for i in board]
        await run_in_threadpool(
            self.service.prepare,
            await self._originals(board, settings),
            self.render_settings(item, settings),
            title=photo_title(item) if item.kind == ItemKind.PHOTO else item.title,
            description=caption_for(item),
            source=item.source,
            extra=extra,
            seed=",".join(i.id for i in board),
        )

    async def render_ahead(self) -> None:
        """Draw the next picture while the current one is on the frame, so
        its change only publishes it. Never raises.

        Not for boards of photos: which photos join one is decided when it
        is shown."""
        settings = self.settings
        await self._lists()
        upcoming = self.upcoming(1)
        if not upcoming or self.multi(upcoming[0], settings):
            return
        item = upcoming[0]
        if (future := self._ask_polish(item, settings)) is not None:
            # Drawn again once its Polish texts are there.
            self.service.background(self._render_when_ready(future, item.id))
        try:
            image = await self._originals([item], settings, urgent=False)
            render_settings = self.render_settings(item, settings)
            await run_in_threadpool(self.service.render_content, image, render_settings)
        except Exception as err:  # it is drawn again at its turn
            log.info("rendering %s ahead failed: %s", item.id, err)

    async def _render_when_ready(self, future: Future[Note | None], item_id: str) -> None:
        if await _settled(future, POLISH_AHEAD_SECONDS, item_id):
            await self.render_ahead()

    async def _push(self, state: PlayerState) -> None:
        if not self.service.device_configured:
            raise RuntimeError(PANEL_NOT_SET)
        outcome = await self.service.push_current(wait=120)
        if not outcome.fetched:
            # Waiting for the frame to wake (economy, asleep, away) is no
            # error: the app says when it shows, the failures raise instead.
            log.info("waiting for the frame: %s (%s)", outcome.message, outcome.content_url)

    async def _guarded(
        self, label: str, state: PlayerState, work: Callable[[], Awaitable[None]]
    ) -> None:
        with self._working():
            await self._work_logged(label, state, work)

    async def _work_logged(
        self, label: str, state: PlayerState, work: Callable[[], Awaitable[None]]
    ) -> None:
        try:
            await work()
        except (MdcError, OSError, ValueError, RuntimeError) as err:
            log.warning("showing %s failed: %s", label, err)
            state.last_error = str(err)
            self._save_state(state)
            self.service.progress.finish(Stage.FAILED, str(err))
        except Exception as err:  # keep the scheduler alive whatever happens
            log.exception("showing %s failed", label)
            state.last_error = str(err)
            self._save_state(state)
            self.service.progress.finish(Stage.FAILED, str(err))

    async def next(self, reason: str = "manual", *, picks: bool = True) -> Item | None:
        """The next picture on the frame. ``picks=False`` ("Prezentuj na
        ramce" on a playlist): the rotation's own next one, the owner's
        picks wait for the change after it."""
        with self._working():  # busy from the start: the original may take a while
            await self._lists()
            state, settings = self.state, self.settings
            item = await self._pop_ready(state, settings, picks, origin_of(reason))
            if item is None and state.last_error:
                state.next_change_at = (utcnow() + RETRY_AFTER).isoformat(timespec="seconds")
            self._save_state(state)
            if item is not None:
                await self.show(item, reason)
        if item is not None:
            await self.get_ready()
        return item

    async def _pop_ready(
        self,
        state: PlayerState,
        settings: FrameSettings,
        picks: bool = True,
        origin: str | None = None,
    ) -> Item | None:
        """The next picture whose original is at hand. One that cannot be
        downloaded now (no internet, museum down) goes to the back of the
        queue and the first one already cached takes its turn; the owner's
        pick stays first in line."""
        asked = set(state.requested) if picks else set()
        item = self._pop_next(state, settings, picks)
        if item is None:
            return None
        images = self.service.images
        progress = self.service.progress
        downloading = not images.has_image(item)
        if downloading:
            # The app's bar from the download on.
            progress.begin(item.title, origin=origin, item_id=item.id)
        try:
            await run_in_threadpool(images.ensure_image, item, True)
            return item
        except Unavailable as err:  # never coming: out of the line
            log.warning("%s; dropped from the queue", err)
            state.last_error = f"{item.title or item.id}: oryginał niedostępny"
            if downloading:
                progress.finish(Stage.IDLE)
        except (httpx.HTTPError, OSError, ValueError) as err:
            log.warning("original of %s unavailable: %s", item.id, err)
            state.last_error = f"{item.title or item.id}: {err}"
            if downloading:
                progress.finish(Stage.IDLE)
            if item.id in asked:
                state.requested.insert(0, item.id)
            else:
                state.queue.append(item.id)
        if not state.queue:
            self._refill(state, settings)
        for line in (state.requested, state.queue) if picks else (state.queue,):
            for item_id in line:
                cached = self.library.get(item_id)
                if cached is not None and images.has_image(cached):
                    if line is state.queue and cached.excluded:
                        continue
                    line.remove(item_id)
                    return cached
        return None

    async def _lists(self) -> None:
        """Before the line is looked at on the event loop: the works
        grouped and the search index, which a playlist's list waits for,
        are waited for in a thread. After a start they are being made for
        most of a minute, and with the loop the whole server stood still
        for as long when the frame played a playlist (the first picture
        drawn ahead, a change due at the start)."""
        if not self.library.lists_made():
            await run_in_threadpool(self.library.make_lists)

    async def get_ready(self) -> None:
        """After the next pictures changed: download them, draw the first."""
        await self.prefetch()
        await self.render_ahead()

    async def prefetch(self) -> None:
        """Download the originals of the next pictures now, so that a change
        needs no internet, then trim the cache. Never raises."""
        images = self.service.images
        await self._lists()
        for item in self.upcoming(PREFETCH):
            if images.has_image(item):
                continue
            try:
                await run_in_threadpool(images.ensure_image, item)
            except Unavailable as err:
                log.warning("%s; dropped from the queue", err)
                self._drop(item.id)
            except (httpx.HTTPError, OSError, ValueError) as err:
                log.info("prefetch of %s failed: %s", item.id, err)
        try:
            await run_in_threadpool(self.trim_cache, not self.at_night)
        except OSError as err:
            log.warning("trimming the image cache failed: %s", err)
        await run_in_threadpool(self.top_up)

    # -- pools: works the server picks from museums --------------------------

    def top_up(self) -> Job | None:
        """When the current rotation (Suggestions or a smart playlist) runs
        low on pictures not shown lately, ask museums for more in the
        background. Returns the job, if one was started."""
        settings = self.settings
        importer = self.service.importer
        if any(job.description == "pool" and not job.finished for job in importer.jobs.values()):
            return None
        playlist = self.playlist(settings)
        if playlist is None:
            have = len(self.fresh(self.suggestions(), settings))
            if have >= POOL_LOW:
                return None
            want = POOL_SIZE - have
            picked = self._pick_from_catalogue(want, settings)
            self._add_suggestions([i.id for i in picked])
            if len(picked) >= want:
                return None
            artists = self.taste()
            theme = theme_of_the_day(local.today(), self.library)
            queries = theme.searches()
            queries = random.sample(queries, min(4, len(queries)))

            def suggest(job: Job) -> None:
                importer.collect(
                    want - len(picked),
                    job,
                    artists=artists,
                    queries=queries,
                )
                self._add_suggestions(job.item_ids)

            return importer.start_job("pool", suggest)
        if not museums_fill(playlist):
            return None
        items = self.library.playlist_items(playlist)
        have = len(self.fresh(items, settings))
        if have >= POOL_LOW:
            return None
        return importer.start_job("pool", partial(self._fill, playlist, POOL_SIZE - have))

    def _fill(self, playlist: Playlist, want: int, job: Job) -> None:
        """Up to ``want`` museum works for ``playlist``, into the catalogue:
        what Szukaj finds for the owner's choices, a theme's own searches
        for one made from Odkrywaj."""
        importer = self.service.importer
        rules = playlist.rules.model_copy(update={"kinds": [ItemKind.ARTWORK]})
        if playlist.theme is None:
            fill_by_search(importer, rules, want, job, pooled=True)
        else:
            fill_card(importer, rules, want, job, True)

    def grow_playlists(self) -> Job | None:
        """One smart playlist set to grow (:attr:`Playlist.grows`) that the
        frame does not play (that one tops up as it plays, :meth:`top_up`)
        asked of the museums for more, the one waiting longest first; in the
        background, waiting while the app is in use. A full catalogue takes
        nothing in (Mateusz 2026-11-07), so none grows then."""
        importer = self.service.importer
        if self._full or any(
            job.description == "grow" and not job.finished for job in importer.jobs.values()
        ):
            return None
        playing = self.settings.playlist_id
        grown: dict[str, Any] = self.library.get_state(GROWN_KEY, {})
        now = utcnow()

        def due(playlist: Playlist) -> datetime | None:
            last = grown.get(str(playlist.id))
            if last is None:
                return datetime.min.replace(tzinfo=UTC)
            rest = GROW_EVERY if last.get("found", 0) else GROW_REST
            at = datetime.fromisoformat(last["at"]) + rest
            return at if at <= now else None

        waiting = [
            (at, p)
            for p in self.library.playlists()
            if p.grows and p.id != playing and museums_fill(p) and (at := due(p)) is not None
        ]
        if not waiting:
            return None
        playlist = min(waiting, key=lambda pair: pair[0])[1]

        def grow(job: Job) -> None:
            try:
                self._fill(playlist, GROW_SIZE, job)
            finally:
                kept = self.library.get_state(GROWN_KEY, {})
                ids = {str(p.id) for p in self.library.playlists() if p.grows}
                kept = {k: v for k, v in kept.items() if k in ids}
                kept[str(playlist.id)] = {"at": utcnow().isoformat(), "found": job.done}
                self.library.set_state(GROWN_KEY, kept)
                log.info("playlist %r grew by %d museum works", playlist.name, job.done)

        return importer.start_job("grow", grow)

    def _pick_from_catalogue(self, count: int, settings: FrameSettings) -> list[Item]:
        """Up to ``count`` new Suggestions from the catalogue: half by the
        artists the owner likes, the rest anything. (No e-paper threshold:
        Mateusz, 2026-10-31, it left out Rembrandt and Vermeer.)"""
        taken = {i.id for i in self.suggestions()}
        rules = PlaylistRules(kinds=[ItemKind.ARTWORK])
        pool = [
            i
            for i in self.fresh(self.library.query(rules, proposing=True)[1], settings)
            if i.id not in taken
        ]
        taste = set(self.taste())
        liked = [i for i in pool if i.artist in taste]
        others = [i for i in pool if i.artist not in taste]
        random.shuffle(liked)
        random.shuffle(others)
        picked = liked[: count // 2] + others[: count - min(len(liked), count // 2)]
        picked += [i for i in liked[count // 2 :] if i not in picked][: count - len(picked)]
        return picked[:count]

    def _add_suggestions(self, ids: list[str]) -> None:
        """Remember new Suggestions; beyond ``POOL_MAX`` the works shown
        longest ago go first."""
        known = self.library.get_state(SUGGESTIONS_KEY, [])
        pool = self.suggestions() + [i for i in map(self.library.get, ids) if i is not None]
        pool = list({i.id: i for i in pool}.values())  # once each, in order
        if len(pool) > POOL_MAX:
            shown = sorted(
                (i for i in pool if i.last_shown_at), key=lambda i: i.last_shown_at or ""
            )
            drop = {i.id for i in shown[: len(pool) - POOL_MAX]}
            pool = [i for i in pool if i.id not in drop][-POOL_MAX:]
        log.info("suggestions: %d → %d works", len(known), len(pool))
        self.library.set_state(SUGGESTIONS_KEY, [i.id for i in pool])

    def _protected(self) -> set[str]:
        """Works the catalogue must not lose: kept by the owner, shown,
        about to be shown or picked for Suggestions, and those with a page
        Claude wrote."""
        state = self.state
        protected = {state.current_item_id or "", *state.current_group, *state.queue}
        protected |= set(state.requested)
        protected |= {i for p in self.library.playlists() for i in p.item_ids}
        protected |= set(self.library.get_state(SUGGESTIONS_KEY, []))
        return protected | self._written_about()

    def _written_about(self) -> set[str]:
        """Works with a study or a work of the day's page: deleting one would
        delete its text too, and Claude would be paid to write it again."""
        ids = set(self.library.get_state(STUDY_KEY, []))
        return ids | set(self.library.get_state(DAILY_KEY, {}).values())

    def keep_searched(self, items: Iterable[Item], found: str = "") -> None:
        """Works a search showed join the catalogue in the background (as
        the catalogue's own draws do, so not while tests run the server);
        those of "Sztuki inne" while their technique has room. ``found``:
        the museum search that found them, which they fit from then on.
        Also into a full catalogue (Mateusz 2026-11-13, card: "Tak,
        pokazane zawsze"): the night's trim takes the random draws first."""
        settings = self.service.settings
        if settings.scheduler and settings.catalogue_mb:
            self.service.importer.keep_searched(items, room=self.other_art_room(), found=found)

    def resume_searched(self) -> int:
        """After a start: the works searches showed (and brought) that were
        still waiting to join the catalogue, taken in now; how many."""
        settings = self.service.settings
        if not (settings.scheduler and settings.catalogue_mb):
            return 0
        return self.service.importer.resume_searched(
            room=self.other_art_room(), spare=not self._full
        )

    def keep_spare(self, items: Iterable[Item]) -> None:
        """Works a search brought but did not show join the catalogue too,
        after the shown ones (:meth:`Importer.keep_spare`)."""
        settings = self.service.settings
        if settings.scheduler and settings.catalogue_mb and not self._full:
            self.service.importer.keep_spare(items, room=self.other_art_room())

    def _catalogue_works(self) -> list[Item]:
        """The works the server picked (``pooled``), excluded ones too."""
        return [i for i in self.library.query(include_excluded=True)[1] if i.pooled]

    def other_art_room(self, fresh: bool = False) -> dict[str, int]:
        """How many more works each technique of "Sztuki inne" may have in
        the catalogue (only those with room), as last counted within
        :data:`OTHER_ART_ROOM_FOR` unless ``fresh``."""
        counted, room = self._other_art_room
        if not (fresh or time.monotonic() - counted >= OTHER_ART_ROOM_FOR or counted == 0.0):
            return room
        # Counted once at a time: every museum of a search asks this for its
        # page at once, and each counting the whole catalogue (155 000
        # works) at the same moment held the server up for a minute and a
        # half (2026-11-18, Chełmoński's "Bociany"). Those that come while it
        # is counted take the last count, when there is one.
        if not self._counting_room.acquire(blocking=fresh or counted == 0.0):
            return room
        try:
            counted, room = self._other_art_room
            if not fresh and counted != 0.0 and time.monotonic() - counted < OTHER_ART_ROOM_FOR:
                return room  # counted meanwhile
            works = self._catalogue_works()
            have = Counter(c for i in works if (c := object_category(i)) is not None)
            room = {
                key: wanted - have[key]
                for key, share in OTHER_ART_SHARES.items()
                if (wanted := int(share * len(works))) > have[key]
            }
            self._other_art_room = (time.monotonic(), room)
            return room
        finally:
            self._counting_room.release()

    def _add_other_art(self, job: Job, thin: bool = False) -> None:
        """Top up each technique of "Sztuki inne" towards its share of the
        catalogue, :data:`OTHER_ART_BATCH` works at a time; at night
        (``thin``) first the works of the themes whose cards have too few for
        a cover (:data:`THIN_CARDS_A_NIGHT`), whatever room (their technique
        keeps to its share by :meth:`trim_other_art` the next night, the
        works seen least going first)."""
        thinnest = sorted(thin_other_art(self.library), key=lambda pair: pair[1]) if thin else []
        for found, count in thinnest[:THIN_CARDS_A_NIGHT]:
            category = next(k for k in found.terms if k in OBJECT_CATEGORIES)
            rules = found.rules()
            if job.over.is_set():
                return
            part = job.part(f"other arts: {found.key}")
            self.service.importer.collect_searched(
                category,
                found.searches(),
                COVER_MIN - count,
                part,
                fits=partial(matches, rules=rules),
                most=THIN_DRAWS,
            )
            job.item_ids += part.item_ids
            log.info("catalogue: %d works for %s taken in", len(part.item_ids), found.key)
        searches = other_art_searches()
        for category, missing in self.other_art_room(fresh=True).items():
            if job.over.is_set():
                return
            part = job.part("other arts")  # its own count
            self.service.importer.collect_other_art(
                category, min(missing, OTHER_ART_BATCH), part, queries=searches.get(category, ())
            )
            job.item_ids += part.item_ids
            log.info("catalogue: %d works of %s taken in", len(part.item_ids), category)
        self.other_art_room(fresh=True)

    def trim_other_art(self) -> int:
        """Bring each technique of "Sztuki inne" that grew well over its
        share of the catalogue (:data:`OTHER_ART_OVER`: after the limit was
        lowered, or searches kept many) back to it: the ones seen least
        lately go first, never those the owner kept, liked, framed or put
        in a playlist. Returns how many went."""
        works = self._catalogue_works()
        protected = self._protected()
        images = self.service.images
        gone: list[Item] = []
        for category, share in OTHER_ART_SHARES.items():
            own = [i for i in works if object_category(i) == category]
            over = len(own) - int(share * len(works))
            if len(own) <= OTHER_ART_OVER * share * len(works):
                continue
            spare = [
                i
                for i in own
                if not i.show_count and not i.favorite and not i.framing and i.id not in protected
            ]

            def order(item: Item) -> tuple[bool, float, str]:
                seen = images.used_at(item)
                return seen is not None, seen or 0.0, item.added_at

            spare.sort(key=order)
            gone += spare[:over]
        if gone:
            self._forget(gone)
            self._other_art_room = (0.0, {})
            log.info("catalogue: %d works of Sztuki inne over their share deleted", len(gone))
        return len(gone)

    def searched_for(self, artists: list[str], user: str = OWNER_ID) -> None:
        """Artists ``user`` asked for in Szukaj count towards their
        :meth:`taste`; the same search again (e.g. coming back to it) once."""
        if not artists:
            return
        key = searched_key(user)
        recent: list[str] = self.library.get_state(key, [])
        if recent[-len(artists) :] == artists:
            return
        self.library.set_state(key, (recent + artists)[-SEARCHED_ARTISTS_KEPT:])

    def _searched_keys(self) -> list[str]:
        users = getattr(self.service, "users", None)
        people = [u.id for u in users.users()] if users is not None else [OWNER_ID]
        return [searched_key(u) for u in people]

    def trim_catalogue(self) -> int:
        """Keep the catalogue's thumbnails within ``catalogue_mb``: works the
        server added that nobody kept go, the longest there first; those a
        search of the owner's showed after the random draws (Mateusz
        2026-11-13). Works the owner looked at (their original is here: a
        card, the whole screen, a study) go last, the least recently seen
        first: their originals have a limit of their own, and looking at
        one again is quick."""
        images = self.service.images
        limit = self.service.settings.catalogue_mb * 1024 * 1024
        total = images.thumbs_size()
        if total <= limit:
            return 0
        protected = self._protected()
        spare = [
            i
            for i in self.library.query(include_excluded=True)[1]
            if i.pooled
            and not i.show_count
            and not i.favorite
            and not i.framing
            and i.id not in protected
        ]

        def order(item: Item) -> tuple[bool, bool, float, str]:
            seen = images.used_at(item)
            return seen is not None, bool(item.found_for), seen or 0.0, item.added_at

        spare.sort(key=order)
        gone: list[Item] = []
        for item in spare:
            if total <= limit:
                break
            path = images.thumb_path(item)
            total -= path.stat().st_size if path.is_file() else 0
            gone.append(item)
        # A lowered limit can drop thousands at once: one transaction.
        self._forget(gone)
        return len(gone)

    def _add_highlights(self, job: Job) -> None:
        """Top the catalogue's museum highlights up to ``CATALOGUE_HIGHLIGHT_MIN``."""
        have = self.library.query(PlaylistRules(terms=[HIGHLIGHT]))[0]
        if have >= CATALOGUE_HIGHLIGHT_MIN:
            return
        self.service.importer.collect(
            CATALOGUE_HIGHLIGHT_MIN - have,
            job.part("highlights"),  # its own count
            kinds=(),
            highlights=CATALOGUE_HIGHLIGHTS,
        )

    def grow_catalogue(
        self,
        night: bool = False,
        each: Callable[[list[str]], None] | None = None,
        count: int = CATALOGUE_BATCH,
    ) -> Job | None:
        """Add a batch of museum works to the catalogue while its thumbnails
        take less than ``catalogue_mb``; themes and random draws of every
        kind, so the app can browse widely and filter by colour. A full
        catalogue takes nothing in: no works are drawn to replace others
        (Mateusz 2026-11-07, "gdy katalog jest pełny, nie odciągajmy więcej
        dzieł"); Konfiguracja says so (``StorageView.catalogue_full``). It is
        only trimmed back to the limit. With the night queue
        (:attr:`at_night`) a full catalogue is measured again only at night
        or when the limit changes (:meth:`limit_changed`). ``each`` is told
        of the works taken in, :data:`GROUP` at a time, before more are
        drawn (the night's draws: a group through its way); ``count``: the
        works of the batch."""
        importer = self.service.importer
        limit = self.service.settings.catalogue_mb * 1024 * 1024
        if not limit or any(
            job.description == "catalogue" and not job.finished for job in importer.jobs.values()
        ):
            return None
        if self._full and self.at_night and not night:
            return None
        full = self._full = self.service.images.thumbs_size() >= limit
        if full:
            self.trim_catalogue()  # a lower limit, or a batch past it
            return None
        # "Arcydzieła muzeów" needs the museums' highlights in the catalogue,
        # which works taken in before 0.42 never say they are: asked for on
        # their own, once a day, while the catalogue has too few.
        tried = self.library.get_state(HIGHLIGHTS_KEY, "")
        highlights = (
            night
            or not tried
            or utcnow() - datetime.fromisoformat(tried) >= CATALOGUE_HIGHLIGHT_EVERY
        )
        if highlights:
            self.library.set_state(HIGHLIGHTS_KEY, utcnow().isoformat())
        queries = [search for theme in SEARCHABLE for search in theme.searches()]
        queries = random.sample(queries, min(8, len(queries)))
        if night:  # antiquity's cards need works of their own for a cover
            queries = [*thin_searches(self.library), *queries]

        def grow(job: Job) -> None:
            job.each, job.group = each, GROUP
            if highlights:
                self._add_highlights(job)
            # The kinds and periods of painting by their shares, from the
            # museums that brought new works, artists in bounds (Mateusz
            # 2026-11-29, draw_plan.py).
            items = self.library.all_items()
            rng = random.Random()
            yields = Yields(self.library.get_state(YIELDS_KEY))
            # The artists it has too few works of, by name, in every share
            # (Mateusz 2026-12-02: „dobierajmy korzystając właśnie z tego
            # mechanizmu”), what it has of them kept and added to.
            today = local.today()
            planned = shares(items)
            have = artist_gaps.Have(
                self.library.get_state(artist_gaps.HAVE_KEY), lambda: items, today
            )
            asked = dict(self.library.get_state(artist_gaps.ASKED_KEY) or {})
            gaps = artist_gaps.wanted(have, asked, today, planned, count)
            # Noted as asked once their works are asked for: those the
            # batch's time ran out before are asked for the next time.
            reached: list[tuple[Share, artist_gaps.Creator]] = []
            if gaps:
                by_share: dict[str, list[str]] = {}
                for share, creator in gaps:
                    by_share.setdefault(share.key, []).append(creator.name)
                log.info(
                    "catalogue: artists asked for: %s",
                    "; ".join(f"{k}: {', '.join(n)}" for k, n in by_share.items()),
                )
            limits = Limits(items, rng, also=have.took)
            try:
                tally = importer.collect(
                    count,
                    job,
                    queries=queries,
                    highlights=CATALOGUE_HIGHLIGHTS,
                    rng=rng,
                    shares=planned,
                    yields=yields,
                    limits=limits,
                    gaps=gaps,
                    reached=lambda share, creator: reached.append((share, creator)),
                )
            finally:
                self.library.set_state(artist_gaps.HAVE_KEY, have.kept())
                artist_gaps.mark(asked, reached, today)
                self.library.set_state(artist_gaps.ASKED_KEY, asked)
            yields.learn(tally)
            self.library.set_state(YIELDS_KEY, yields.kept())
            took: Counter[str] = Counter()
            for key, (_, taken) in tally.items():
                took[key.partition("@")[0]] += taken
            log.info(
                "catalogue: batch of %d works, by share %s; %d left out before their "
                "picture, %d black-and-white copies after it, %d pictures not fetched",
                job.done,
                ", ".join(f"{k} {n}" for k, n in sorted(took.items())) or "none",
                job.skipped - job.grey,
                job.grey,
                job.failed,
            )
            self.trim_other_art()
            if not job.over.is_set():
                self._add_other_art(job, thin=night)
            job.hand(whole=True)  # the last few, and the other arts' works

        # A run he asked for by day is not held back while he uses the app,
        # nor slowed: its draws ran in a thread of their own, as the
        # background's, and a batch of fourteen minutes took forty while he
        # looked on (2026-12-01).
        asked = purpose() == ASKED_NOW
        return importer.start_job("catalogue", as_asked(grow) if asked else grow)

    def limit_changed(self) -> None:
        """The catalogue's limit changed: measured again before it is
        trusted to be full."""
        self._full = False

    @property
    def catalogue_full(self) -> bool:
        """The catalogue reached its limit when last measured: works the
        server would add itself (draws, what Szukaj showed) stay out."""
        return self._full

    def grow_at_night(self, night: Night) -> int:
        """The night's task: a catalogue still filling up takes in batches
        while the night lasts; a full one nothing. How many batches.

        The works go on in groups of :data:`GROUP`: ten are taken in, then
        go through their copies, picture and facts (``Way.through``;
        Mateusz 2026-12-01: „czy kroki nie powinny iść dzieło po dziele?…
        po 10”), so that whatever the time, what came in has its way
        behind it. A group's way goes in a thread of its own while the next
        ten are drawn (Mateusz 2026-12-04), one group after another, the
        draws waiting once :data:`WAYS_WAITING` groups wait for theirs; a
        batch ends when the ways of all its groups are gone. No more are
        drawn once the time left is what the waiting groups' ways need; a
        batch under way when the time is over ends with the works it has
        (``Job.over``): begun two minutes before its step's end, one went
        on for forty (2026-12-01), and nothing after it had its turn. After
        each group what is paid for is asked about them, too, without
        waiting (``Way.asked_along``)."""
        batches = 0
        self.night_took = 0
        through = 0  # works of the batch's groups gone through
        lock = threading.Lock()
        room = threading.Semaphore(WAYS_WAITING + 1)
        ways: list[Future[None]] = []
        pool = ThreadPoolExecutor(1, thread_name_prefix="job-catalogue-way")

        def way(ids: list[str]) -> None:
            nonlocal through
            began = time.monotonic()
            try:
                took = self.service.way.through(ids, night.quiet)
                self.service.way.asked_along(ids, night)
            except Exception:
                log.exception("night: a group's way")
                return
            now = time.monotonic()
            with lock:
                self._way_pace = (self._way_pace + (now - began) / len(ids)) / 2
                through += len(ids)
            log.info(
                "night: %d new works through their way in %.0f s: %s",
                len(ids),
                now - began,
                ", ".join(f"{k} {n}" for k, n in took.items()) or "nothing waited",
            )

        def each(ids: list[str]) -> None:
            # Asked for by day (``ASKED_NOW``), its way is too.
            ctx = contextvars.copy_context()
            while not (held := room.acquire(timeout=1.0)) and night.quiet():
                pass

            def run() -> None:
                try:
                    ctx.run(way, ids)
                finally:
                    if held:
                        room.release()

            try:
                ways.append(pool.submit(run))
            except RuntimeError:  # a batch left behind, after the night's end
                run()

        def waiting() -> int:
            return sum(not w.done() for w in ways)

        try:
            while batches < NIGHT_BATCHES and night.quiet():
                count = CATALOGUE_BATCH
                if night.works is not None:  # he asked for about this many, by day
                    left = night.works - self.night_took
                    if left < GROUP:
                        break
                    count = min(CATALOGUE_BATCH, max(left, BATCH_LEAST))
                job = self.grow_catalogue(night=True, each=each, count=count)
                if job is None:
                    break
                batches += 1
                began = time.monotonic()
                told: float | None = None
                kept = 0.0
                while not job.finished:  # in its own thread, gently for the museums
                    stopped = not night.sleep(5.0)
                    # What the waiting groups' ways need is kept for them.
                    kept = self._way_pace * GROUP * (waiting() + 1) + GROUP_SPARE
                    if told is None and (stopped or time.monotonic() >= night.deadline - kept):
                        job.over.set()
                        told = time.monotonic()
                        log.info("night: catalogue's time is over, its batch ends with what it has")
                    # It ends between two works; one held up by its museum is
                    # not waited for longer.
                    if stopped or (
                        told is not None and time.monotonic() - told > kept + BATCH_ENDS_IN
                    ):
                        break
                # The batch's groups through their way before the next.
                futures.wait(list(ways))
                ways.clear()
                took = len(job.item_ids)
                self.night_took += took
                paced(self.library, time.monotonic() - began, through)
                through = 0
                log.info(
                    "night: catalogue took in %d works in %.0f min",
                    took,
                    (time.monotonic() - began) / 60,
                )
                if told is not None:
                    break
        finally:
            pool.shutdown(wait=True)
        return batches

    def _copies_once(self) -> None:
        """Once after an update, a work at a time: the works shown in an art
        archive's slide, then those Commons keeps in a tile set."""
        sharper = self.service.sharper
        sharper.archives_once()
        fragments = self.service.importer.fragments
        if fragments is None:
            return

        sharper.tiled_once(self.tile_set_files)

    def tile_set_files(self) -> list[Item]:
        """The Commons files with a tile set, as works (one request each),
        kept for "Pod lupą" (:data:`TILE_WORKS_KEY`)."""
        fragments = self.service.importer.fragments
        if fragments is None:
            return []
        found = []
        for title in fragments.all_tiled_files():
            try:
                copy = self.service.importer.commons_file(title.removeprefix("File:"))
            except (httpx.HTTPError, ValueError) as err:
                log.info("tile set %s: %s", title, err)
                continue
            if copy is not None:
                found.append(copy)
        if found:
            self.library.set_state(
                TILE_WORKS_KEY,
                {"at": time.time(), "items": [i.model_dump(mode="json") for i in found]},
            )
        return found

    def tile_set_works(self) -> list[Item]:
        """The Commons files with a tile set as works, as last read; [] when
        not read yet."""
        kept = self.library.get_state(TILE_WORKS_KEY) or {}
        found: list[Item] = []
        for data in kept.get("items") or []:
            try:
                found.append(Item.model_validate(data))
            except ValueError:
                continue
        return found

    def tile_sets_at_night(self, night: object = None) -> int:
        """Once a month at night: the files with a tile set read again."""
        kept = self.library.get_state(TILE_WORKS_KEY) or {}
        if time.time() - float(kept.get("at") or 0) < TILE_WORKS_FOR:
            return 0
        return len(self.tile_set_files())

    def _fix_up(self) -> None:
        """After a start: the pictures analysed again and their contours
        (each once per its version), the thumbnails of works shown from
        another source's copy made from it, then the art archives' slides
        and Commons' tile sets looked at (once per their versions too)."""
        self.rescore()
        self.contours()
        self.service.sharper.thumbs_again()
        # Network work, a work at a time: in its own thread.
        threading.Thread(target=self._copies_once, name="archive slides", daemon=True).start()

    def rescore(self) -> int:
        """Once per ``SCORE_VERSION``: analyse the library's pictures again
        from their thumbnails (add-on 0.12: colourful works first; 0.21:
        colour accents). Written :data:`RESCORE_PORTION` pictures at a time
        with how far it has come (:data:`SCORE_AT_KEY`, and a line in the
        log), so a restart goes on where the last one stopped: kept in
        memory until the last picture, every update of the server began the
        hours of it anew (2026-11-14). Rests while the app is answered
        (``night.give_way``); marked done after the last; returns how many
        this run analysed."""
        library = self.library
        if library.get_state(SCORE_KEY, 1) >= SCORE_VERSION:
            return 0
        at = library.get_state(SCORE_AT_KEY) or {}
        if at.get("version") != SCORE_VERSION:
            at = {}
        after, before = str(at.get("after", "")), int(at.get("done", 0))
        images = self.service.images
        items = sorted(library.query(include_excluded=True)[1], key=lambda item: item.id)
        left = [item for item in items if item.id > after]
        if after:
            log.info("rescore: going on after %d pictures, %d works left", before, len(left))
        started = time.monotonic()
        # The blue Haiku saw under a work's varnish stays its accent.
        blue = {i for i, note in library.notes(VARNISH_NOTE).items() if saw_blue(note)}
        analysed: dict[str, dict[str, Any]] = {}
        done = 0

        def write(last: str) -> None:
            # A portion at a time: in one transaction the library's lock was
            # held for all of them and the server answered nobody meanwhile.
            nonlocal analysed, done
            library.update_many(analysed)
            done += len(analysed)
            analysed = {}
            library.set_state(
                SCORE_AT_KEY, {"version": SCORE_VERSION, "after": last, "done": before + done}
            )

        for looked, item in enumerate(left, start=1):
            path = images.thumb_path(item)
            if not item.colors or not path.is_file():
                continue
            give_way(RESCORE_REST)  # the app's questions first
            try:
                with Image.open(path) as img:
                    spread = item.tint_spread
                    if spread is None:
                        spread = tint_spread(img)
                    colors, tags, shares, varnish = analyse(
                        img, spread, item.medium, stated_type(item)
                    )
            except OSError:
                log.warning("rescore: cannot read %s", path)
                continue
            if varnish and item.id in blue:
                tags = with_blue(tags)
            analysed[item.id] = {
                "colors": colors,
                "color_tags": tags,
                "color_shares": shares,
                "tint_spread": spread,
                "varnish_blue": varnish,
            }
            if len(analysed) >= RESCORE_PORTION:
                write(item.id)
                log.info(
                    "rescore: %d pictures analysed again, %d of %d works looked at, %.0f min",
                    before + done,
                    len(items) - len(left) + looked,
                    len(items),
                    (time.monotonic() - started) / 60,
                )
        if left:
            write(left[-1].id)
        library.set_state(SCORE_KEY, SCORE_VERSION)
        library.set_state(SCORE_AT_KEY, None)
        log.info("rescore: %d pictures analysed again", before + done)
        return done

    def contours(self) -> int:
        """Once per ``CONTOUR_VERSION``: the library's pictures' drawn
        contours (``library.contour``) from their thumbnails, on their own
        and not with the whole colour analysis (``rescore``), which takes
        hours on the NAS. A picture that cannot be measured is left without
        one, never stops the others. Returns how many have one."""
        if self.library.get_state(CONTOUR_KEY, 0) >= CONTOUR_VERSION:
            return 0
        images = self.service.images
        found: dict[str, Contour | None] = {}
        for item in self.library.query(include_excluded=True)[1]:
            path = images.thumb_path(item)
            if not item.colors or item.kind == ItemKind.PHOTO or not path.is_file():
                continue
            try:
                with Image.open(path) as img:
                    line = contour(img, item.color_tags)
            except Exception as err:  # one odd thumbnail must not stop the pass
                log.warning("contours: %s left without: %s", item.id, err)
                continue
            if line is not None or item.contour is not None:
                found[item.id] = line
        # A portion at a time, the mark after the last (Library.update_many, 1.145.77).
        self.library.update_many({item_id: {"contour": line} for item_id, line in found.items()})
        self.library.set_state(CONTOUR_KEY, CONTOUR_VERSION)
        drawn = sum(line is not None for line in found.values())
        log.info("contours: %d pictures with a drawn contour", drawn)
        return drawn

    def drop_set_aside(self) -> int:
        """Once per :data:`SET_ASIDE_VERSION`: delete the photographs, copies
        and pages of manuscripts the server put in the catalogue before it
        learnt to leave them out. Works the owner kept, liked, framed or put
        in a playlist stay. Returns how many went."""
        # Version 1 was stored as ``True``.
        done = int(self.library.get_state(SET_ASIDE_KEY, 0))
        if done >= SET_ASIDE_VERSION:
            return 0
        self.library.set_state(SET_ASIDE_KEY, SET_ASIDE_VERSION)
        minded = set(COPIES)
        if done >= SET_ASIDE_VERSION - 1 and SET_ASIDE_VERSION in SET_ASIDE_NEW:
            minded = set(SET_ASIDE_NEW[SET_ASIDE_VERSION])
        state = self.state
        kept = {i for p in self.library.playlists() for i in p.item_ids}
        kept |= {state.current_item_id or "", *state.current_group, *state.requested}
        kept |= self._written_about()
        gone = [
            i
            for i in self.library.query(include_excluded=True)[1]
            if i.pooled
            and minded.intersection(copy_whys(i))  # "Sztuki inne" stay (2026-11-06)
            and not i.favorite
            and not i.framing
            and i.id not in kept
        ]
        self._forget(gone)
        log.info("catalogue: %d photographs, copies and manuscript pages deleted", len(gone))
        return len(gone)

    def drop_spare_copies(self) -> int:
        """Delete the works the server added again from another source
        (``Library.spare_copies``): the copy the owner kept, or the one from
        the most reliable source, stays. Copies the owner liked, framed or
        put in a playlist, and the one on the frame, stay too. Returns how
        many went."""
        spare = self.library.spare_copies()
        if not spare:
            return 0
        state = self.state
        kept = {i for p in self.library.playlists() for i in p.item_ids}
        kept |= {state.current_item_id or "", *state.current_group, *state.requested}
        kept |= self._written_about()
        gone = [
            i
            for i in map(self.library.get, spare - kept)
            if i is not None and not i.favorite and not i.framing
        ]
        # Each with the copy that stays: brought again, it is that one.
        stays = {i.id: best for i in gone if (best := self.library.twin(i)) is not None}
        self.library.dropped({k: v.id for k, v in stays.items()})
        # What the copy gone was known by goes to the one that stays: a
        # classic from Commons (``classics.py``) joined to a museum's copy
        # was no longer one (48 on 2026-11-29).
        for item in gone:
            best = stays.get(item.id)
            if best is None:
                continue
            marks: dict[str, Any] = {}
            if item.highlight and not best.highlight:
                marks["highlight"] = True
            if item.work_qid and item.work_qid != "-" and best.work_qid in (None, "", "-"):
                marks["work_qid"] = item.work_qid
            if marks:
                self.library.update(best.id, **marks)
        self._forget(gone)
        if gone:
            log.info("catalogue: %d copies of works held from another source deleted", len(gone))
        return len(gone)

    def _forget(self, gone: list[Item]) -> None:
        """Delete ``gone`` with their pictures, from the queue and Suggestions."""
        ids = {i.id for i in gone}
        if not ids:
            return
        with self.library.batch():
            for item in gone:
                self.library.delete(item.id)
        for item in gone:
            self.service.images.remove(item)
        state = self.state
        state.queue = [i for i in state.queue if i not in ids]
        state.requested = [i for i in state.requested if i not in ids]
        self._save_state(state)
        suggestions = self.library.get_state(SUGGESTIONS_KEY, [])
        self.library.set_state(SUGGESTIONS_KEY, [i for i in suggestions if i not in ids])

    def trim_cache(self, whole: bool = True) -> int:
        """Delete the least recently used museum originals over the size
        limit (the current picture and the next ones stay); ``whole``: also
        spare copies of works, the catalogue over its limit and thumbnails
        of works browsed but not kept (at night, and when a limit is
        lowered; after each change only without the night queue)."""
        with self._trimming:
            return self._trim_cache(whole)

    def _trim_cache(self, whole: bool) -> int:
        state = self.state
        soon = {state.current_item_id, *state.current_group, *state.requested}
        soon |= set(state.queue[:PREFETCH])
        _, items = self.library.query(include_excluded=True)
        keep = [i for i in items if i.id in soon]
        own = [i for i in items if only_copy(i)]
        kept = kept_ids(self.service)
        last = [i for i in items if i.favorite or i.id in kept]
        limit = self.service.settings.image_cache_mb * 1024 * 1024
        gone = 0
        if whole:
            gone = self.drop_spare_copies() + self.trim_catalogue()
            gone += self.service.images.prune_thumbs(self.library.query(include_excluded=True)[1])
        pruned = self.service.images.prune(limit, keep, own=own, last=last)
        if gone or pruned:
            self.service.storage.forget()
        return pruned

    async def previous(self) -> Item | None:
        state = self.state
        while state.history:
            item = self.library.get(state.history.pop())
            if item is None:
                continue
            if state.current_item_id:
                state.queue.insert(0, state.current_item_id)
            state.current_item_id = None  # show() must not push it to history
            self._save_state(state)
            await self.show(item, "previous")
            return item
        return None

    def set_hold(self, hold: Hold | None) -> PlayerState:
        state = self.state
        state.hold = hold
        self._save_state(state)
        return state

    def postpone(self, now: datetime | None = None) -> None:
        """A picture that waited for the panel to wake stays until the next
        change. It takes the place of a change due within ``POSTPONE_PAST``:
        the wake was for that one (an alarm rings early; 2026-11-16, the
        picture sent in the morning was shown at 20:49 and replaced by the
        21:00 change 11 minutes later)."""
        state = self.state
        after = (now or utcnow()) + POSTPONE_PAST
        state.next_change_at = next_change(after, self.settings).isoformat(timespec="seconds")
        self._save_state(state)

    # -- scheduler -----------------------------------------------------------

    async def tick(self) -> None:
        if self.busy:
            return
        if self.service.power.state.pending_push:
            return  # the waiting picture goes first, when the panel wakes
        state, settings = self.state, self.settings
        now = utcnow()
        if state.hold is not None:
            if state.hold.active(now):
                return
            # A timed hold is over: the rotation takes over now, not at the
            # change that was scheduled before the hold (in quiet hours: at
            # the next change, the panel is asleep).
            state.hold = None
            state.next_change_at = (
                next_change(now, settings) if in_quiet_hours(now, settings) else now
            ).isoformat(timespec="seconds")
            self._save_state(state)
        if state.next_change_at is None:
            self.reschedule()
            return
        if now >= datetime.fromisoformat(state.next_change_at):
            await self.next("schedule")

    async def next_early(self) -> Item | None:
        """The scheduled change now, a little before its time: the panel woke
        for it (its alarm rings early, its clock may run fast). The change
        after it is counted from this one's time."""
        due = self.state.next_change_at
        self._due_at = datetime.fromisoformat(due) if due is not None else None
        try:
            return await self.next("schedule")
        finally:
            self._due_at = None

    def hourly(self) -> None:
        """What the scheduler does every :data:`CATALOGUE_EVERY`: the
        playlists filled up. New works are drawn at night only, where there
        is one (Mateusz 2026-11-30): what comes in then goes through every
        step after it the same night, and what the night worked out stays
        true all day. By day the catalogue grows by what he does (Szukaj,
        playlists, hearts) and by a run he asks for (Zadania)."""
        if not self.at_night:
            self.grow_catalogue()
        self.top_up()
        self.grow_playlists()

    async def run(self, period: float = 30.0) -> None:
        grown: datetime | None = None
        ahead = False
        # A minute or so on a NAS for a large library: alongside, not first.
        rescoring = asyncio.create_task(run_in_threadpool(self._fix_up))
        rescoring.add_done_callback(_log_failure)
        while True:
            try:
                await self._lists()  # a change due now looks at the line
                await self.tick()
                if not ahead:  # after a restart; also loads the ditherer's code
                    ahead = True
                    await self.render_ahead()
                if grown is None or utcnow() - grown >= CATALOGUE_EVERY:
                    grown = utcnow()
                    # Off the event loop: the size of the thumbnails is a
                    # walk over the disk, a top-up queries the whole
                    # catalogue; the frame's questions do not wait for them
                    # (104 s after a start, 2026-11-04).
                    await run_in_threadpool(self.hourly)
            except Exception:
                log.exception("scheduler tick failed")
            await asyncio.sleep(period)
