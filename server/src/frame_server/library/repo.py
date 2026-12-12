"""SQLite-backed library: items, playlists, key-value state, display history.

Items and playlists are stored as JSON documents. The library is small
(hundreds to a few thousand pictures), so filtering happens in memory on a
cached copy; SQLite gives durability and atomic writes.
"""

from __future__ import annotations

import json
import logging
import random
import re
import sqlite3
import threading
import time
import weakref
from collections import Counter, OrderedDict, deque
from collections.abc import Callable, Collection, Iterable, Iterator, Mapping
from contextlib import contextmanager, nullcontext
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from functools import lru_cache
from pathlib import Path
from typing import Any, Literal, NamedTuple

from .. import local
from .artists import IDS_STATE, PEOPLE_STATE, known_names, learn, made_by
from .colors import has_colours
from .countries import learn_people
from .duplicates import Works, better, dedupe, regroups
from .good import good_first, worth
from .images import said_side
from .models import (
    MINE,
    MINE_FAVORITES,
    MINE_NEW,
    MINE_PLAYLISTS,
    SWATCH,
    AlbumSync,
    ColorSwatch,
    Item,
    ItemKind,
    Note,
    PlaceCount,
    Playlist,
    PlaylistKind,
    PlaylistRules,
    PlaylistSort,
    PlaylistSummary,
    shared_fields,
)
from .phrases import fold as phrase_fold
from .phrases import has_phrase, parsed, quote
from .places import Places, known_places, learn_places
from .resting import resting
from .search_index import SearchIndex, folded_fields, folded_text
from .term_index import TermIndex
from .verdict import COPIES, Place, Why, against, whys
from .viewer import OWNER_ID, STORE, asking, viewer_id
from .vocabulary import matches_terms, searched_kinds

#: Item fields that tell copies of a work apart or choose between them.
#: What ``library.twins`` learnt from an item's picture.
TWINS_FIELDS = (
    "copy_of",
    "detail_of",
    "scene_of",
    "twins_seen",
    "twins_large",
    "picture_hash",
    # What the gatekeeper saw in the same picture (ai.gatekeeper).
    "seen_as",
)

log = logging.getLogger(__name__)

#: Copies deleted as needless (``Player.drop_spare_copies``), each with the
#: copy kept of its work (library state): a museum's answer bringing one
#: again is that copy, not a new work. Until 1.145.103 the playlist's fill
#: took them in anew, the pictures had to find them again, and the copies
#: came and went ("Vincent van Gogh · słoneczniki", Mateusz 2026-11-13).
DROPPED_KEY = "dropped_copies"
#: The newest kept at most.
DROPPED_MAX = 20_000

#: Seconds the places of the catalogue's works are kept while nothing changes.
PLACES_KEPT = 600.0
#: Seconds they are kept whatever the library does meanwhile.
PLACES_FRESH = 90.0
#: Seconds between rebuilds of the suggestions' artists while the library
#: changes (their counts are always the search's own, asked afresh).
TERM_INDEX_EVERY = 60.0
#: Seconds in all that one such rebuild stands back for the app's questions
#: (``Library._rebuild_term_index``): typing that goes on and on does not
#: keep the new artists and titles out for good.
TERM_INDEX_PATIENCE = 30.0
#: The Polish titles (``ai.pl_text`` notes, kind :data:`PL_TEXT`) are read
#: again after this many seconds: titles written meanwhile come in then.
POLISH_TITLES_FRESH = 300.0
PL_TEXT = "pl_text"
#: Share of the search index's entries changed since it was made at which
#: it is made anew in the background.
SEARCH_DEAD_SHARE = 0.3
#: Searches whose whole answer is kept for their next pages (while the
#: library stays as it is).
QUERIES_KEPT = 16
#: The works' last changes remembered with the versions they made
#: (``Library.lists_told``: which of them came between a list kept and the
#: same list asked again).
CHANGES_KEPT = 4096
#: A list's order is remembered for its next pages this long after its
#: last page was asked for, and no longer than :data:`ORDER_AT_MOST` after
#: it was made (``Library.query`` with ``paged``), in seconds.
ORDER_KEPT = 60.0
ORDER_AT_MOST = 300.0
#: Szukaj's "Słowa" (``PlaylistRules.seen``): words that find this many
#: works by their texts alone get no works only by how they look; theirs
#: are put in the order of how near they look (Mateusz 2026-11-19).
SEEN_PLENTY = 60


@dataclass
class ListsTold:
    """What became of the lists asked for since the start
    (``Library.query``). Every change of a work drops the lists kept: which
    changes those are on his NAS, and how many lists were worked out a
    second time for them, says what a memory of lists is to outlive (the
    audit of 2026-11-30, A4). Counted only, nothing goes by it."""

    #: Answered with a list kept; a next page from its first page's order.
    kept: int = 0
    next_pages: int = 0
    #: Worked out, not asked before (or pushed out by others since).
    new: int = 0
    new_seconds: float = 0.0
    #: Worked out again: asked before, the library another since.
    again: int = 0
    again_seconds: float = 0.0
    #: Only how many (never kept), and among given works (never kept).
    counted: int = 0
    counted_seconds: float = 0.0
    among: int = 0
    among_seconds: float = 0.0
    #: The lists worked out again by what had changed meanwhile, every kind
    #: of change once for a list; and those one kind alone came between.
    since: Counter[str] = field(default_factory=Counter)
    alone: Counter[str] = field(default_factory=Counter)
    #: The seconds of working out by the order asked for.
    seconds_by_sort: dict[str, float] = field(default_factory=dict)


def _differs(old: Item, new: Item, what: str = "", among: Iterable[str] | None = None) -> str:
    """The fields ``new`` differs from ``old`` in (of ``among``, where only
    those can), as one name for ``Library.lists_told``."""
    names = type(new).model_fields if among is None else sorted(among)
    fields = "+".join(k for k in names if getattr(old, k, None) != getattr(new, k, None))
    return f"{what}: {fields or 'as it was'}" if what else fields


class _Counted(NamedTuple):
    """A smart playlist's count and cover as worked out (a search through
    the whole catalogue, a second or more on a NAS)."""

    #: The playlist as it was then (its rules, its limit...).
    key: str
    #: The library then: items, playlists, hearts (:meth:`Library._stamp`).
    stamp: tuple[int, int, int]
    total: int
    cover: list[str]
    colors: list[ColorSwatch]


def _cover(items: list[Item]) -> tuple[list[str], list[ColorSwatch]]:
    """A playlist's cover: its four best works (:func:`.good.worth`; until
    1.145.23 by the e-paper score), and their colours."""
    best = sort_items(items, "suitability")[:4]
    return [i.id for i in best], cover_colors(best)


def _personal(playlist: Playlist) -> bool:
    """Made of someone's hearts or playlists: counted afresh once those
    change, not shown as they were."""
    return playlist.rules.favorites_only or any(t in MINE for t in playlist.rules.terms)


def of_hearts(playlist: Playlist) -> bool:
    """Made of its owner's hearts (Ulubione, or ``mine:favorites``): its
    "added" is when a work was liked."""
    return playlist.rules.favorites_only or MINE_FAVORITES in playlist.rules.terms


#: Items written in one hold of the library's lock by
#: :meth:`Library.update_many`: about 1 ms each on a NAS.
PORTION = 200
#: Seconds the lock is let go for between two portions: a thread that waits
#: for it takes it then (without a pause the writer has it again first).
PORTION_PAUSE = 0.005
#: A regrouping of the works this slow is logged as such: the library
#: waits for it.
SLOW_WORKS = 1.0
#: Groupings made outside the lock before one is made holding it, when
#: changes that regroup keep coming meanwhile.
WORKS_ATTEMPTS = 3


def _apply(works: Works, changes: list[tuple[Item | None, Item | None]]) -> bool:
    """The changes made while ``works`` was made, applied to it; False when
    it has to be made again (a write was rolled back meanwhile, or a change
    has to do with too many works: ``Works.regroup``)."""
    for old, new in changes:
        if new is None:
            if old is None:
                return False
            if not works.remove(old.id) and not works.regroup(old.id, None):
                return False
        elif old is None:
            works.add(new)
        elif (regroups(old, new) or not works.replace(new)) and not works.regroup(new.id, new):
            return False
    return True


#: The playlist "Historia przesłanych" (see ``Player.remember_sent``); one
#: for each person (the owner's under the key from before, ``sent_key``).
SENT_KEY = "sent_photos_playlist"
#: Each person's order of the cards in Playlisty (playlist ids), under
#: ``playlist_order:<user id>``; set by moving a card in the app.
ORDER_KEY = "playlist_order"
#: In that order, the card "Kolekcja prywatna" (the owner's own works), which
#: is not a playlist but is moved among them (Mateusz 2026-11-22).
OWN_WORKS_CARD = -1
#: Works hidden before each person had their own moved to the owner's.
HIDDEN_MOVED_KEY = "hidden_moved"
#: What was learnt of the museums (:class:`.places.Places`).
PLACES_STATE = "places"
#: Smart playlists' counts and covers as last worked out, kept over a
#: restart (:meth:`Library.restore_counts`): Playlisty right after an
#: update waited 46–100 s for the search index being made (2026-11-14).
COUNTS_STATE = "playlist_counts"


def sent_key(user_id: str) -> str:
    return SENT_KEY if user_id == OWNER_ID else f"{SENT_KEY}:{user_id}"


#: "good": as the server proposes (:func:`.good.good_first`, ``seed`` the
#: day). "suitability" is what the app calls the best first: a search's by
#: relevance, anything else by :func:`.good.worth` (once the e-paper score).
SortKey = Literal[
    "recent", "title", "artist", "year", "random", "suitability", "shown", "relevance", "good"
]

SCHEMA = """
CREATE TABLE IF NOT EXISTS items (id TEXT PRIMARY KEY, data TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS playlists (id INTEGER PRIMARY KEY AUTOINCREMENT, data TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    item_id TEXT NOT NULL,
    shown_at TEXT NOT NULL,
    reason TEXT NOT NULL DEFAULT ''
);
CREATE TABLE IF NOT EXISTS ai_notes (
    item_id TEXT NOT NULL,
    kind TEXT NOT NULL,
    model TEXT NOT NULL,
    prompt_version TEXT NOT NULL,
    source_hash TEXT NOT NULL,
    data TEXT NOT NULL,
    created_at TEXT NOT NULL,
    PRIMARY KEY (item_id, kind)
);
CREATE INDEX IF NOT EXISTS ai_notes_kind ON ai_notes (kind);
CREATE TABLE IF NOT EXISTS favorites (
    user_id TEXT NOT NULL,
    item_id TEXT NOT NULL,
    added_at TEXT NOT NULL,
    PRIMARY KEY (user_id, item_id)
);
CREATE TABLE IF NOT EXISTS hidden_works (
    user_id TEXT NOT NULL,
    item_id TEXT NOT NULL,
    hidden_at TEXT NOT NULL,
    PRIMARY KEY (user_id, item_id)
);
"""


_NOTE_COLUMNS = "item_id, kind, model, prompt_version, source_hash, data, created_at"
#: In a read's changes (``Library._notes_reading``): every note of the kind
#: was forgotten meanwhile (no item has this id).
_ALL_NOTES = "\0all"


def _note(row: tuple[Any, ...]) -> Note:
    item_id, kind, model, version, source_hash, data, created_at = row
    return Note(
        item_id=item_id,
        kind=kind,
        model=model,
        prompt_version=version,
        source_hash=source_hash,
        data=json.loads(data),
        created_at=created_at,
    )


def now_iso() -> str:
    return datetime.now(UTC).isoformat(timespec="seconds")


def _fold(values: Iterable[str]) -> set[str]:
    return {v.casefold() for v in values if v}


class _NotNow(Exception):
    """Words for how works look that cannot be asked now (no key, Google
    away): no answer is kept for them."""


class Abandoned(Exception):
    """The asker let the question go while the catalogue was looked through
    for it (:func:`asked_by`): there is no answer."""


#: What this thread's asker says of the question it works on.
_asker = threading.local()
#: A search by "Słowa" answered with the words alone (Google's numbers of
#: the words not here in time): its answer is not kept.
_short = threading.local()
#: Works looked at between two looks at whether the asker is still there.
_ASKER_LOOK = 1024


@contextmanager
def asked_by(gone: Callable[[], bool]) -> Iterator[None]:
    """While it holds, a look through the catalogue on this thread stops
    with :class:`Abandoned` once ``gone()`` says its asker has let it go.

    A letter typed in Szukaj asks how many works its words find; the next
    letter makes that answer worthless, but the count went on to its end,
    a second and more of the whole catalogue for one letter, and the
    letters after it waited their turn behind it (the audit of
    2026-11-14)."""
    before = getattr(_asker, "gone", None)
    _asker.gone = gone
    try:
        yield
    finally:
        _asker.gone = before


@contextmanager
def behind(rests: Callable[[], None]) -> Iterator[None]:
    """While it holds, a look through the catalogue on this thread calls
    ``rests`` every :data:`_ASKER_LOOK` works: work nobody waits for
    (``night.give_way``) stands back for the app's questions in the middle
    of a list too, not only between two lists.

    Beside one thread at work in Python a question of the app's takes two
    and a half times its time, beside three nearly seven times (Szukaj's
    "pejzaż" among 261 000 works: 0.6 s alone, 1.6 s and 4.2 s; 11–14 s
    on the NAS, 2026-12-01), and one list of the whole catalogue is
    seconds of such work there. Not for work somebody waits for: it
    would stand back for its own asker."""
    before = getattr(_asker, "rests", None)
    _asker.rests = rests
    try:
        yield
    finally:
        _asker.rests = before


def _patient(rests: Callable[[], None] | None, longest: float) -> Callable[[], None] | None:
    """``rests`` for work behind the app that is to be done all the same:
    once it has rested ``longest`` seconds in all it rests no more. None
    when there is nothing to rest by."""
    if rests is None:
        return None
    left = longest

    def rest() -> None:
        nonlocal left
        if left > 0:
            started = time.monotonic()
            rests()
            left -= time.monotonic() - started

    return rest


def _still_asked() -> None:
    """Stops what this thread works on (:class:`Abandoned`) when its asker
    has let the question go."""
    gone = getattr(_asker, "gone", None)
    if gone is not None and gone():
        raise Abandoned


def _searches(rules: PlaylistRules) -> bool:
    """Rules that look for works (not just "the favourites" or "everything")."""
    return bool(
        rules.query.strip()
        or rules.title.strip()
        or rules.look.strip()
        or rules.like.strip()
        or rules.artists
        or rules.styles
        or rules.subjects
        or any(t not in MINE for t in rules.terms)
        or rules.colors
        or rules.year_from is not None
        or rules.year_to is not None
    )


def _filters_only(rules: PlaylistRules) -> bool:
    """Rules that look for works by Szukaj's choices alone (a technique, a
    period, a colour, a museum), with no words, title, look, likeness or
    artist to put the works in order by."""
    return _searches(rules) and not (
        rules.query.strip()
        or rules.title.strip()
        or rules.look.strip()
        or rules.like.strip()
        or rules.artists
    )


def _is_mine(item: Item, mine: list[str], listed: Collection[str], liked: bool) -> bool:
    """``item`` is one of the person's works ``mine`` asks for (either)."""
    return (MINE_FAVORITES in mine and liked) or (MINE_PLAYLISTS in mine and item.id in listed)


#: Museum searches a work remembers it was found by (``Item.found_for``),
#: the latest kept.
FOUND_KEEP = 24


def found_together(had: list[str], found: list[str]) -> list[str]:
    """The searches of ``had`` and then ``found``, each once, the latest
    :data:`FOUND_KEEP`."""
    keys = list(dict.fromkeys(k for k in [*had, *found] if k))
    return keys[-FOUND_KEEP:]


def search_fits(item: Item, rules: PlaylistRules) -> bool:
    """Whether a work the museums' search found for ``rules`` fits them in
    what that search doesn't decide itself: the artists (museums find
    whatever names them: Guillaumin's self-portrait for Van Gogh, Mateusz
    2026-11-07), periods (with their places), tags and two techniques at
    once. Szukaj shows what passes, and the catalogue counts it in
    (:func:`matches`, ``Item.found_for``)."""
    if rules.artists and not made_by(item.artist, rules.artists):
        return False
    if item.source == "openverse" and item.classification == "illustration":
        return False  # found before searches left them out (Openverse.search)
    return matches_terms(item, rules.terms, searched_kinds(rules.terms))


#: Days of "Nowe w katalogu" a page is looked for in, the next when the
#: page is not among them: the last days first, a year at most (then the
#: whole list).
NEWEST_DAYS = (3, 14, 60, 365)


def matches(
    item: Item,
    rules: PlaylistRules,
    listed: Collection[str] = (),
    favorites: Collection[str] | None = None,
    key: str | None = None,
    said: list[list[str]] | None = None,
    titled: list[list[str]] | None = None,
    titled_ids: Collection[str] = (),
) -> bool:
    """Whether ``item`` fits ``rules``; ``titled``: the title asked in its
    forms (:func:`titled_as`, as typed when not given); ``listed`` are the works on the
    person's playlists, for ``mine:playlists``, ``favorites`` their hearts
    (None: anyone's, the stored ``Item.favorite``). A work the museums'
    search for ``rules`` found (``key``: :meth:`PlaylistRules.search_key`,
    worked out when not given) fits as that search judged it: Szukaj and a
    smart playlist of the same choices hold the same works (Mateusz,
    2026-11-07), when it has the words asked (``said``: :func:`said_as`,
    the words as typed when not given; Mateusz 2026-11-09)."""
    liked = item.favorite if favorites is None else item.id in favorites
    if item.excluded or item.id in rules.exclude_ids:
        return False
    # Photographs, sculpture, crafts and manuscripts are found only when
    # asked for, even those the owner kept: Monet's bust is no Monet.
    # Stamps never: Athens 2004's coins are no still life. Nor Foto
    # Marburg's black-and-white prints on a catalogue card. Nor pages of
    # text and printed matter (Mateusz 2026-11-09).
    # (``Place.FOUND``, as of a work he kept: those the server took in are
    # left out before they come here.)
    if _searches(rules) and against(item, Place.FOUND, rules.terms, kept=True):
        return False
    if rules.favorites_only and not liked:
        return False
    mine = [t for t in rules.terms if t in MINE]
    if mine and not _is_mine(item, mine, listed, liked):
        return False
    if rules.kept_only and item.pooled and not item.favorite:
        return False
    if rules.kinds and item.kind not in rules.kinds:
        return False
    if rules.sources and item.source not in rules.sources:
        return False
    if item.source in rules.exclude_sources:
        return False
    if rules.places or rules.exclude_places:
        places = known_places()
        held_at = item.held_at
        if rules.places and held_at not in {places.canon(p) for p in rules.places}:
            return False
        if held_at and held_at in {places.canon(p) for p in rules.exclude_places}:
            return False
    if rules.title.strip() and item.id not in titled_ids:
        titled = titled_as(rules.title) if titled is None else titled
        if not has_title(item, titled) and not (rules.artists and shows_title(item, titled)):
            return False
    if item.found_for:
        key = rules.search_key() if key is None else key
        if key and key in item.found_for:
            if not search_fits(item, rules):
                return False
            if not rules.query.strip():
                return True
            return says(item, said_as(rules.query) if said is None else said)
    if rules.artists and not made_by(item.artist, rules.artists):
        return False
    if rules.styles and not _fold(item.styles) & _fold(rules.styles):
        return False
    if rules.subjects and not _fold(item.subjects) & _fold(rules.subjects):
        return False
    if rules.colors and not has_colours(item.color_tags, rules.colors, item.color_shares):
        return False
    if rules.terms and not matches_terms(item, rules.terms):
        return False
    if rules.year_from is not None and (item.year is None or item.year < rules.year_from):
        return False
    if rules.year_to is not None and (item.year is None or item.year > rules.year_to):
        return False
    # ``min_suitability`` of older playlists is no longer a rule (Mateusz,
    # 2026-10-31: the e-paper threshold left out important works).
    if not rules.query:
        return True
    # Each word as typed or as the museums were asked it (``said``).
    return has_words(item, rules.query) if said is None else says(item, said)


@lru_cache(maxsize=256)
def word_start(token: str) -> re.Pattern[str]:
    """A folded text's word starting with ``token`` (folded too)."""
    return re.compile(r"(?<!\w)" + re.escape(phrase_fold(token)))


def has_words(item: Item, query: str) -> bool:
    """Whether ``item`` has every token of ``query`` (:mod:`.phrases`): a
    word starting so anywhere in its texts (case and accents aside: "zolw"
    finds "żółw", "art" no longer Stuttgart), a phrase as a phrase."""
    folded = folded_text(item)
    for token, wanted in parsed(query):
        if " " in token:
            if not has_phrase(wanted, folded, folded=True):
                return False
        elif not word_start(token).search(folded):
            return False
    return True


#: Where a search's words are found, the best first (:func:`relevance`).
_FIELDS = 4


def _check(token: str, wanted: tuple[str, ...]) -> Callable[[str], bool]:
    """Whether a folded text has ``token`` as :func:`has_words` looks for it."""
    if " " in token:
        return lambda text: has_phrase(wanted, text, folded=True)
    pattern = word_start(token)
    return lambda text: pattern.search(text) is not None


def _fits_first(ranked: tuple[Any, ...]) -> tuple[Any, ...]:
    """Of :func:`relevance`'s rank, by the artists asked, where the words
    are, tagged (the "good" sort's first fields)."""
    return ranked[0], ranked[3], ranked[4]


@lru_cache(maxsize=256)
def whole_word(token: str) -> re.Pattern[str]:
    """A folded text's word that is ``token`` (folded too), not one only
    starting so ("szał", not "szalu" or "Szalewska")."""
    return re.compile(r"(?<!\w)" + re.escape(phrase_fold(token)) + r"(?!\w)")


def _bare(text: str) -> str:
    """Folded words without punctuation: "„Szał”." is "szal"."""
    return " ".join(re.sub(r"[^\w\s]", " ", text).split())


def relevance(rules: PlaylistRules) -> Callable[[Item], tuple[Any, ...]]:
    """How well each work fits a search, for "Trafność": first those by the
    artists asked for (the museums' search also finds what only names
    them), then the works titled just as typed, those with the typed words
    whole before those with words only starting so, and of each those whose
    artist has the words, their title, their keywords and subjects, the rest
    of their texts; highlights first among equals, then by artist and year
    (Mateusz 2026-11-09: Vermeer's works first, not works that mention him;
    2026-11-18: "Szał" found Szalewska's birds and ladies in shawls before
    Podkowiński's "Szał")."""
    tokens = parsed(rules.query)
    asked = [(token, wanted) for token, wanted in tokens if wanted]
    checks = [_check(token, wanted) for token, wanted in asked]
    wholes = [None if " " in token else whole_word(token).search for token, _wanted in asked]
    titled = _bare(" ".join(phrase_fold(token) for token, _wanted in asked))
    terms = [t for t in rules.terms if t not in MINE]

    def rank(item: Item) -> tuple[Any, ...]:
        by_them = not rules.artists or made_by(item.artist, rules.artists)
        where = 0
        partly = False
        just_titled = False
        if checks:
            fields = (*folded_fields(item), folded_text(item))
            just_titled = bool(titled) and _bare(fields[1]) == titled
            for check, whole in zip(checks, wholes, strict=True):
                at = next((n for n, text in enumerate(fields) if check(text)), _FIELDS)
                where = max(where, at)
                if where == _FIELDS:
                    break
                if whole is not None and not any(whole(text) for text in fields):
                    partly = True
        tagged = all(t in item.terms for t in terms)
        return (
            not by_them,
            not just_titled,
            partly,
            where,
            not tagged,
            not item.highlight,
            item.artist.casefold(),
            item.year is None,
            item.year or 0,
            item.title.casefold(),
            item.id,
        )

    return rank


def _says(form: str, folded: str) -> bool:
    if " " in form.strip():
        return has_phrase(form, folded, folded=True)
    return word_start(form.strip()).search(folded) is not None


def says(item: Item, said: list[list[str]]) -> bool:
    """Whether ``item`` has each token of a search in one of its forms (as
    typed or translated, :class:`.importer.Asked`): a word at a word's
    start, a phrase as a phrase. A museum finds what it likes for a word
    (Getty's ter Borch and Yale's three sheep for "vermeer"); what has none
    of the words asked is no answer (Mateusz 2026-11-09)."""
    if not said:
        return True
    return says_in(folded_text(item), said)


def titled_as(
    title: str, wording: Callable[[str], tuple[str, ...]] | None = None
) -> list[list[str]]:
    """A title asked (``PlaylistRules.title``) as one phrase, in its forms:
    as typed and as the museums were asked it ("gwiaździsta noc", "starry
    night")."""
    return said_as(quote([" ".join(title.split())]), wording)


def has_title(item: Item, titled: list[list[str]]) -> bool:
    """Whether the work's title has the title asked in one of its forms."""
    return says_in(folded_fields(item)[1], titled)


def shows_title(item: Item, titled: list[list[str]]) -> bool:
    """Whether one of the work's keywords (what Haiku saw on it) is the
    title asked, whole, in one of its forms. Taken for an artist's works
    only (:func:`matches`): his "Bathers" are his bathers in any language
    ("Baigneuses", "Badende"), which the title alone missed (Mateusz
    2026-11-20, Cézanne's "Baigneuses" of about 1870); a title asked
    without an artist stays a title (a famous work, not every picture of
    storks)."""
    forms = {_bare(phrase_fold(form)) for forms in titled for form in forms if form.strip()}
    if len(titled) != 1 or not forms:
        return False
    return any(_bare(phrase_fold(word)) in forms for word in item.keywords)


def says_in(folded: str, said: list[list[str]]) -> bool:
    """Whether the folded text has each token of a search in one of its
    forms (:func:`says`)."""
    return all(any(_says(form, folded) for form in forms if form.strip()) for forms in said)


def said_as(query: str, wording: Callable[[str], tuple[str, ...]] | None = None) -> list[list[str]]:
    """Each token of ``query`` with its forms: as typed and, with
    ``wording``, as the museums were asked it in their languages."""
    out: list[list[str]] = []
    for token, wanted in parsed(query):
        if not wanted:
            continue
        forms = [token, *(wording(token) if wording is not None else ())]
        out.append(list(dict.fromkeys(f for f in forms if f.strip())))
    return out


def _shown_more(item: Item, other: Item) -> bool:
    """Whether ``item`` stands better for its place than ``other``: a
    favourite, then the one shown more, then a highlight."""
    return (item.favorite, item.show_count, item.highlight) > (
        other.favorite,
        other.show_count,
        other.highlight,
    )


def _settled(item: Item) -> tuple[str, str]:
    """What tells apart works a sort finds alike: the title, then the id.
    Without it they kept the order the search index had them in, and a
    work changed in passing (its technique or museum looked up as its card
    opened) went to the end of its kind there: a playlist sorted by artist
    and year had it jump elsewhere and its neighbours move up (Mateusz
    2026-11-12, de Chirico's ~200 works, many of one year)."""
    return item.title.casefold(), item.id


def sort_items(items: list[Item], sort: SortKey, seed: int = 0) -> list[Item]:
    """``items`` in the ``sort`` asked for, the same every time for the same
    works, however they came (:func:`_settled` decides between equals);
    "suitability" keeps equals as given (a manual playlist's cover)."""
    if sort == "title":
        return sorted(items, key=lambda i: (i.title.casefold(), i.id))
    if sort == "artist":
        return sorted(items, key=lambda i: (i.artist.casefold(), i.year or 0, *_settled(i)))
    if sort == "year":
        return sorted(items, key=lambda i: (i.year is None, i.year or 0, *_settled(i)))
    if sort == "suitability":
        # Equals as given: a manual playlist's cover in its own order.
        return sorted(items, key=lambda i: -worth(i))
    if sort == "shown":
        # The latest first; of those never shown, the same each time.
        ordered = sorted(items, key=lambda i: i.id)
        return sorted(ordered, key=lambda i: i.last_shown_at or "", reverse=True)
    if sort == "random":
        shuffled = sorted(items, key=lambda i: i.id)
        random.Random(seed).shuffle(shuffled)
        return shuffled
    ordered = sorted(items, key=lambda i: i.id)
    return sorted(ordered, key=lambda i: i.added_at, reverse=True)


def ordered(
    items: list[Item],
    order: PlaylistSort,
    long_side: Callable[[Item], int | None] = said_side,
    added: list[str] | None = None,
    liked_at: Mapping[str, str] | None = None,
) -> list[Item]:
    """A playlist's ``items`` in ``order`` (Mateusz 2026-11-12: "Do playlist
    dodaj opcję ich sortowania"). ``added``: a manual playlist's ids in the
    order they were added, its "when added"; a smart one's is the work's
    joining the library, or for one made of hearts (Ulubione) when the work
    was liked, ``liked_at`` (Mateusz 2026-11-16: new hearts went nowhere
    near the top). A work whose key is not known (no artist, no year,
    no size) goes last whichever way; equals by title, then id
    (:func:`_settled`).

    - artist: A to Z (reversed Z to A), each one's works the oldest first;
    - year: the oldest first;
    - added: the latest first;
    - format: the tallest first (portrait, square, landscape);
    - quality: the largest picture first."""
    settled = sorted(items, key=_settled)
    at = {item_id: n for n, item_id in enumerate(added or [])}

    def value(item: Item) -> Any:
        match order.key:
            case "artist":
                return item.artist.strip().casefold() or None
            case "year":
                return item.year
            case "added":
                if added is not None:
                    return at.get(item.id)
                if liked_at is not None and item.id in liked_at:
                    # Hearts moved over from before there were people share
                    # one time: those by their joining the library.
                    return (liked_at[item.id], item.added_at)
                return (item.added_at, "") if item.added_at else None
            case "format":
                return item.height / item.width if item.width and item.height else None
            case _:
                return long_side(item) or None

    if order.key == "artist":
        settled.sort(key=lambda i: (i.year is None, i.year or 0))
    # The natural direction: these the most first.
    most_first = order.key in ("added", "format", "quality")
    known = [(v, i) for i in settled if (v := value(i)) is not None]
    unknown = [i for i in settled if value(i) is None]
    known.sort(key=lambda pair: pair[0], reverse=most_first != order.reverse)
    return [i for _, i in known] + unknown


def cover_colors(items: list[Item]) -> list[ColorSwatch]:
    """The main (heaviest, not accent) colour of each cover work."""
    found: list[ColorSwatch] = []
    for item in items:
        main = [c for c in item.colors if not c.accent]
        if main:
            found.append(max(main, key=lambda c: c.weight))
    return found


class Hidden:
    """The works hidden in the app (:meth:`Library.hidden`): ``ids`` are the
    hidden items and the library's other copies of their works, ``groups``
    those works in ``works``."""

    def __init__(
        self,
        ids: set[str] | None = None,
        groups: set[int] | None = None,
        works: Works | None = None,
    ) -> None:
        self.ids = ids or set()
        self.groups = groups or set()
        self.works = works

    def __bool__(self) -> bool:
        return bool(self.ids)

    def __contains__(self, item: Item) -> bool:
        """Whether ``item`` (also one found at a museum, not in the library)
        is a hidden work or a copy of one."""
        if item.id in self.ids:
            return True
        if not self.groups or self.works is None:
            return False
        return self.works.group_of(item) in self.groups


class Library:
    def __init__(self, path: Path) -> None:
        self.path = path
        #: The people whose hearts are their own only: the guests
        #: (``Users.guests``, set by the service).
        self.quiet_fans: Callable[[], frozenset[str]] = frozenset
        path.parent.mkdir(parents=True, exist_ok=True)
        #: The items, their grouping and the hearts in memory: held only
        #: while they change or are first read, never for a read of the
        #: disk alone (the event loop asks for hearts).
        self._lock = threading.RLock()
        #: The long side of a work's picture, for a playlist "by quality":
        #: what its source says until the service puts the image cache's
        #: answer here (:meth:`.images.ImageCache.long_side`).
        self.long_side: Callable[[Item], int | None] = said_side
        #: Of the works given, those that look as the words say, nearest
        #: first (``PlaylistRules.look``); None when that cannot be asked
        #: now. The service puts :meth:`.looks.Looks.looking` here.
        self.looking: Callable[[str, list[Item]], list[Item] | None] | None = None
        #: The ids of the works that may look as the words say, the only
        #: ones ``looking`` chooses from; None when that cannot be asked
        #: now. The service puts :meth:`.looks.Looks.near` here.
        self.look_near: Callable[[str], list[str] | None] | None = None
        #: The works nearest what words say, with how near, nearest first
        #: (``PlaylistRules.seen``); None when that cannot be asked now or
        #: Google's numbers of the words are not here in time. The service
        #: puts :meth:`.looks.Looks.scored` here.
        self.look_scores: Callable[[str], list[tuple[str, float]] | None] | None = None
        #: The ids of the works that look like the work of the id given (by
        #: both its subject and its style, or by the one named), one copy of
        #: each, nearest first (``PlaylistRules.like``, ``like_by``); None
        #: when that cannot be asked now. The service puts
        #: :meth:`.looks.Looks.alike` here.
        self.like_near: Callable[[str, str, int, bool], list[str] | None] | None = None
        #: The one connection to the disk (:meth:`_db`). Taken after
        #: ``_lock`` when both are held, never before it.
        self._db_lock = threading.RLock()
        self._items: dict[str, Item] | None = None
        self._works: Works | None = None  # the items grouped by work
        #: One grouping is made at a time, outside ``_lock``: the changes
        #: made meanwhile are kept here and applied to it when it is done.
        self._works_lock = threading.Lock()
        self._works_changes: list[tuple[Item | None, Item | None]] | None = None
        #: What made the grouping go since it was last made, and how many
        #: changes did (for the log: a regrouping holds up the library).
        self._works_dropped_by = "start"
        self._works_drops = 0
        #: How many times the grouping was made anew and the seconds it
        #: took, since the start (:meth:`regrouped`).
        self._works_made = 0
        self._works_seconds = 0.0
        #: ... and how many times a part of them was (``Works.regroup``).
        self._works_parts = 0
        self._works_part_seconds = 0.0
        self._conn: sqlite3.Connection | None = None
        #: The key/value table, read once (:meth:`_kv_rows`).
        self._kv: dict[str, str] | None = None
        #: State kept by :meth:`keep_state` and not yet on disk, by key: read
        #: before the table, written by the thread "state-writer".
        self._pending: dict[str, str] = {}
        self._pending_lock = threading.Lock()
        self._pending_due = threading.Event()
        self._writer: threading.Thread | None = None
        self._depth = 0  # nested _db() blocks share the outermost transaction
        #: Each person's hearts, replaced (never changed in place) so that
        #: they are read without a lock.
        self._favorites: dict[str, frozenset[str]] | None = None
        #: Goes up with every change of an item (for the suggestions' index).
        self._version = 0
        #: ``places()`` as last counted: (library version, when, places).
        self._places_kept: tuple[int, float, list[PlaceCount]] | None = None
        #: Go up with every change of a playlist, and of someone's hearts.
        self._playlists_version = 0
        self._hearts_version = 0
        #: Goes up when an item joins or leaves the catalogue, or is hidden
        #: or shown again (not with every change, e.g. a picture shown).
        self._catalogue_version = 0
        #: Goes up when a language model's note is kept or forgotten.
        self.notes_version = 0
        #: Each kind's notes as read once and kept up to date since: the
        #: language model's sweep asks for them every minute, and reading
        #: them all from the NAS's disk held the library up for seconds.
        self._notes: dict[str, dict[str, Note]] = {}
        self._notes_lock = threading.Lock()
        #: A kind's notes being read on :meth:`_reader`, and what was saved
        #: (a note) or forgotten (None) meanwhile, laid over what was read;
        #: ``_notes_epoch`` goes up when every kept note is dropped (a
        #: rolled back write), and a read begun before is not kept then.
        self._notes_reading: dict[str, list[dict[str, Note | None]]] = {}
        self._notes_epoch = 0
        #: A second connection for the long reads alone (:meth:`notes`):
        #: WAL lets it read while the first writes, so a read of every
        #: note of a kind (seconds on the NAS's disk after a start) no
        #: longer holds ``_db_lock``, and with it the playlists, the state
        #: and the event loop (33 s on 2026-11-13 after 1.145.98 read the
        #: Polish titles at start).
        self._reader_conn: sqlite3.Connection | None = None
        self._reader_lock = threading.Lock()
        #: Smart playlists' counts and covers as last worked out, by id.
        self._counted: dict[int, _Counted] = {}
        #: A smart playlist's count and cover may be shown as last worked
        #: out while the catalogue changed since (the server adding works in
        #: the background): counted afresh when it is opened and at night
        #: (Mateusz, 2026-11-02); set when the server runs its background.
        #: A playlist changed is counted at once, and one of hearts once
        #: they change.
        self.counts_may_lag = False
        #: Set by the server's start, whose thread groups the works and
        #: makes the search index (web/app.py ``after_start``): until it
        #: has, a list asked for waits (:meth:`search_coming`).
        self.made_after_start = False
        #: :data:`DROPPED_KEY` as read once.
        self._dropped: dict[str, str] | None = None
        #: The catalogue's search index (:class:`SearchIndex`), changed with
        #: every item; one is made at a time, outside ``_lock``, with the
        #: changes made meanwhile kept here and applied when it is done.
        self._search: SearchIndex | None = None
        self._search_lock = threading.Lock()
        self._search_changes: list[tuple[str, Item | None]] | None = None
        self._search_building = False
        #: Translations of a search's words known without asking anyone
        #: (``SearchWords.known``): a work a museum found for "nocna straż"
        #: has "night watch" (:func:`said_as`).
        self.wording: Callable[[str], tuple[str, ...]] | None = None
        #: What the library's own work behind the app calls as it goes, to
        #: stand back for the app's questions (``night.give_way``, set by
        #: the service; nothing in a library by itself).
        self.stands_back: Callable[[], None] | None = None
        #: Searches' whole answers, for their next pages (:meth:`query`).
        #: By what was asked: the library's versions it was answered at,
        #: what else it was made with, the works.
        self._queries: OrderedDict[
            tuple[Any, ...], tuple[tuple[int, ...], tuple[Any, ...], list[Item]]
        ] = OrderedDict()
        self._queries_lock = threading.Lock()
        #: What changed the works since the start, by what it was, the last
        #: of those changes with the version each made, and what became of
        #: the lists asked for (:meth:`lists_told`).
        self._changes: Counter[str] = Counter()
        self._changes_lately: deque[tuple[int, str]] = deque(maxlen=CHANGES_KEPT)
        self._lists = ListsTold()
        self._told_since = time.monotonic()
        #: The order of lists someone scrolls, for their next pages though
        #: the library has changed: when made, when last asked, the works.
        self._orders: OrderedDict[tuple[Any, ...], tuple[float, float, list[Item]]] = OrderedDict()
        #: ``hidden()`` as last worked out: (catalogue version, works, it).
        self._hidden_kept: tuple[tuple[int, int], Works, Hidden] | None = None
        #: Each person's ``hidden(user)`` likewise, with their hides' version.
        self._hidden_own: dict[str, tuple[tuple[int, int, int, int], Works, Hidden]] = {}
        #: Each person's hidden works ("Ukryj dzieło", Mateusz 2026-11-20),
        #: id -> when; None until read. Replaced, never changed in place.
        self._hides: dict[str, dict[str, str]] | None = None
        self._hides_version = 0
        #: The items the pictures showed to be details, by the id of the
        #: copy they are a detail of (``Item.detail_of``), as of a version.
        self._details_kept: tuple[int, dict[str, list[str]]] | None = None
        self._term_index: TermIndex | None = None
        #: The works' Polish titles, folded, by id, and when they were read
        #: (:meth:`polish_titles`).
        self._polish_titles: tuple[float, dict[str, tuple[str, str]]] | None = None
        self._polish_titles_lock = threading.Lock()
        self._polish_titles_reading = False
        self._term_index_lock = threading.Lock()
        self._term_index_building = False
        self._term_index_built_at = 0.0
        with self._db() as db:
            db.executescript(SCHEMA)
        self._kv_rows()  # read once here, never on the event loop
        # Museums learnt from Wikidata, for every work's place (models).
        learn_places(Places.from_state(self.get_state(PLACES_STATE)))

    @contextmanager
    def _db(self) -> Iterator[sqlite3.Connection]:
        """The library's one connection, a transaction per outermost block.

        A connection per call made SQLite checkpoint and sync the disk on
        every close: several syncs per write, minutes for a few thousand
        writes on a NAS hard disk. In WAL mode ``synchronous=NORMAL`` stays
        consistent after a power cut and syncs only at checkpoints.

        It holds its own lock, not the library's: a long read of the disk
        (the language model's notes) no longer holds up the hearts, the
        items and with them the event loop (2026-11-09, 20-44 s stalls)."""
        with self._db_lock:
            if self._conn is None:
                conn = sqlite3.connect(self.path, timeout=30, check_same_thread=False)
                conn.execute("PRAGMA journal_mode=WAL")
                conn.execute("PRAGMA synchronous=NORMAL")
                self._conn = conn
                weakref.finalize(self, conn.close)
            conn = self._conn
            if self._depth:
                yield conn
                return
            self._depth += 1
            try:
                with conn:
                    yield conn
            except BaseException:
                self._items = None  # the cache may hold rolled back changes
                self._kv = None
                self._drop_works("a rolled back write")
                self._changed("a rolled back write")
                self._catalogue_version += 1
                self._favorites = None
                self._hearts_version += 1
                with self._notes_lock:
                    self._notes.clear()
                    self._notes_epoch += 1
                raise
            finally:
                self._depth -= 1

    @contextmanager
    def batch(self) -> Iterator[None]:
        """Make the writes inside one transaction (one disk sync for all)."""
        with self._lock, self._db():  # the library's lock first, as upsert takes them
            yield

    def close(self) -> None:
        self.write_kept()
        # The connection's own lock, not the library's: a write in progress
        # on another thread (a download's note, the night's state) holds
        # it, and closing under that write crashed the interpreter (a
        # segmentation fault in SQLite).
        with self._db_lock:
            if self._conn is not None:
                self._conn.close()
                self._conn = None
        with self._reader_lock:
            if self._reader_conn is not None:
                self._reader_conn.close()
                self._reader_conn = None

    # -- items --------------------------------------------------------------

    def _all(self) -> dict[str, Item]:
        items = self._items
        if items is not None:  # read without the lock: never waits for a write
            return items
        with self._lock:
            if self._items is None:
                with self._db() as db:
                    rows = db.execute("SELECT data FROM items").fetchall()
                self._items = {}
                for (data,) in rows:
                    item = Item.model_validate_json(data)
                    shared_fields(item)  # a third of a work's memory
                    self._items[item.id] = item
            return self._items

    def _snapshot(self) -> list[Item]:
        """The items as they are now, safe to go through while another
        thread adds or removes some (iterating the cache itself then fails
        with "dictionary changed size during iteration")."""
        with self._lock:
            return list(self._all().values())

    def _snapshot_by_id(self) -> dict[str, Item]:
        with self._lock:
            return dict(self._all())

    def count(self) -> int:
        return len(self._all())

    def all_items(self) -> list[Item]:
        return self._snapshot()

    @property
    def catalogue_version(self) -> int:
        """Raised whenever an item is added, changed or removed."""
        return self._catalogue_version

    def get(self, item_id: str) -> Item | None:
        return self._all().get(item_id)

    def has(self, item_id: str) -> bool:
        return item_id in self._all()

    def _changed(self, what: str) -> None:
        """An item is another, by ``what`` (added, deleted, the fields
        changed): the lists kept are no more, and what dropped them is
        counted (:meth:`lists_told`)."""
        self._version += 1
        self._changes[what] += 1
        self._changes_lately.append((self._version, what))

    def lists_told(self) -> dict[str, Any]:
        """What changed the works since the start and what became of the
        lists asked for (:class:`ListsTold`), for ``/api/debug/lists``."""
        told = self._lists
        works = self.count()  # the library's lock, never inside the lists' own
        with self._queries_lock:
            return {
                "seconds": round(time.monotonic() - self._told_since),
                "works": works,
                "changes": dict(self._changes.most_common()),
                "lists": {
                    "kept": told.kept,
                    "next_pages": told.next_pages,
                    "new": told.new,
                    "new_seconds": round(told.new_seconds, 1),
                    "again": told.again,
                    "again_seconds": round(told.again_seconds, 1),
                    "counted": told.counted,
                    "counted_seconds": round(told.counted_seconds, 1),
                    "among": told.among,
                    "among_seconds": round(told.among_seconds, 1),
                    "again_since": dict(told.since.most_common()),
                    "again_for_one_alone": dict(told.alone.most_common()),
                    "seconds_by_sort": {
                        k: round(v, 1)
                        for k, v in sorted(told.seconds_by_sort.items(), key=lambda kv: -kv[1])
                    },
                },
            }

    def _since(
        self,
        had: tuple[tuple[int, ...], tuple[Any, ...], list[Item]],
        state: tuple[int, ...],
        made_with: tuple[Any, ...],
    ) -> set[str]:
        """What came between a list kept (``had``) and the library as it is
        (``state``, ``made_with``): the kinds of the works' changes, and
        whatever else a list is made with."""
        was, with_what, _ = had
        lately = list(self._changes_lately)
        between = {what for at, what in lately if was[0] < at <= state[0]}
        if state[0] > was[0] and (not lately or lately[0][0] > was[0] + 1):
            between.add("changes before the last remembered")
        others = ("hearts", "playlists", "hides")
        between.update(n for n, a, b in zip(others, was[1:], state[1:], strict=True) if a != b)
        parts = ("works grouped anew", "names", "places")
        between.update(n for n, a, b in zip(parts, with_what, made_with, strict=True) if a is not b)
        return between

    def upsert(self, item: Item) -> Item:
        with self._lock:
            existing = self._all().get(item.id)
            if existing is not None:
                # Keep user state when an item is re-imported.
                item = item.model_copy(
                    update={
                        "favorite": existing.favorite,
                        "excluded": existing.excluded,
                        "added_at": existing.added_at,
                        "last_shown_at": existing.last_shown_at,
                        "show_count": existing.show_count,
                        "framing": existing.framing,
                        "keywords": existing.keywords,
                        "terms": existing.terms,
                        "found_for": found_together(existing.found_for, item.found_for),
                        "sharper": existing.sharper,
                        # The thumbnail kept stays the one made again.
                        "picture_stamp": existing.picture_stamp,
                        "holder": item.holder or existing.holder,
                        "work_qid": item.work_qid or existing.work_qid,
                        # Looked up where the museum's answer said none
                        # (frame_server.media): kept when it says none again.
                        "medium": item.medium or existing.medium,
                    }
                )
                if item.image_url == existing.image_url:
                    # What the pictures showed (library.twins): the same
                    # picture, whatever the museum says again.
                    item = item.model_copy(update={k: getattr(existing, k) for k in TWINS_FIELDS})
            elif not item.added_at:
                item = item.model_copy(update={"added_at": now_iso()})
            with self._db() as db:
                db.execute(
                    "INSERT OR REPLACE INTO items (id, data) VALUES (?, ?)",
                    (item.id, item.model_dump_json(context=STORE)),
                )
            self._all()[item.id] = item
            self._indexed(item.id, item)
            self._changed("added" if existing is None else _differs(existing, item, "re-import"))
            if existing is None or existing.excluded != item.excluded:
                self._catalogue_version += 1
            if existing is None and item.favorite:  # brought in liked: the asker's heart
                self.set_favorite(viewer_id(), item.id, True)
            self._regroup(existing, item, "re-import")
            return item

    def update(self, item_id: str, **changes: Any) -> Item | None:
        """``favorite``: the heart of whoever is asking (the owner in the
        background), see :meth:`set_favorite`."""
        if "favorite" in changes:
            with self._lock:
                liked = bool(changes.pop("favorite"))
                if self.set_favorite(viewer_id(), item_id, liked) is None:
                    return None
                if not changes:
                    return self.get(item_id)
        return self._update(item_id, **changes)

    def _update(self, item_id: str, **changes: Any) -> Item | None:
        with self._lock:
            item = self.get(item_id)
            if item is None:
                return None
            fields = type(item).model_fields
            if all(k in fields and getattr(item, k) == v for k, v in changes.items()):
                return item  # as it was: no write, nothing to group again
            updated = item.model_copy(update=changes)
            with self._db() as db:
                db.execute(
                    "UPDATE items SET data = ? WHERE id = ?",
                    (updated.model_dump_json(context=STORE), item_id),
                )
            self._all()[item_id] = updated
            self._indexed(item_id, updated)
            self._changed(_differs(item, updated, among=changes))
            if item.excluded != updated.excluded:
                self._catalogue_version += 1
            self._regroup(item, updated, "change")
            return updated

    def update_many(self, changes: Mapping[str, Mapping[str, Any]], portion: int = PORTION) -> int:
        """:meth:`update` for each of many items (id to its changes), a
        portion at a time: the library's lock and the disk are let go
        between portions, so whoever asks for the items meanwhile waits for
        one portion, not for all of them. The new colours of a hundred
        thousand works written in one :meth:`batch` held the event loop,
        and with it the app and the frame, for 107 s on a NAS (2026-11-12).

        Not one transaction: a mark that all of them are written
        (``set_state``) belongs after the call, so a stop half way has them
        written again. Returns how many items changed."""
        ids = list(changes)
        changed = 0
        for start in range(0, len(ids), portion):
            if start:
                time.sleep(PORTION_PAUSE)
            with self.batch():
                for item_id in ids[start : start + portion]:
                    before = self.get(item_id)
                    after = self.update(item_id, **changes[item_id])
                    changed += after is not None and after is not before
        return changed

    def found(self, item_id: str, key: str) -> Item | None:
        """``item_id`` was found by the museums' search ``key``
        (:meth:`PlaylistRules.search_key`): it fits that search from now on."""
        item = self.get(item_id)
        if item is None or not key or key in item.found_for:
            return item
        return self._update(item_id, found_for=found_together(item.found_for, [key]))

    def delete(self, item_id: str) -> bool:
        with self._lock:
            if item_id not in self._all():
                return False
            with self._db() as db:
                db.execute("DELETE FROM items WHERE id = ?", (item_id,))
                db.execute("DELETE FROM ai_notes WHERE item_id = ?", (item_id,))
                db.execute("DELETE FROM favorites WHERE item_id = ?", (item_id,))
            with self._notes_lock:
                for kept in self._notes.values():
                    kept.pop(item_id, None)
                for changes in self._notes_reading.values():
                    for changed in changes:
                        changed[item_id] = None
            removed = self._all().pop(item_id)
            self._indexed(item_id, None)
            self._changed("deleted")
            self._catalogue_version += 1
            if self._favorites is not None:
                self._favorites = {u: h - {item_id} for u, h in self._favorites.items()}
            if self._works is None and self._works_changes is not None:
                self._works_changes.append((removed, None))  # applied when it is made
            elif self._works is None or not (
                # With copies: they alone are grouped anew.
                self._works.remove(item_id) or self._regroup_part(self._works, item_id, None)
            ):
                self._drop_works(f"deletion of {item_id}")
            return True

    # -- hidden works, one set for each person -------------------------------
    #
    # "Ukryj dzieło" hides a work for the person who asks only (Mateusz
    # 2026-11-20: "chciałbym żeby działało dla każdego użytkownika
    # indywidualnie"): their Szukaj, Odkrywaj, lists and "Ukryte" leave it
    # out. The stored ``Item.excluded`` says whether the household hides it
    # (the owner or a member, never a guest, as with hearts): what the frame,
    # the proposals and the night's work go by.

    def _all_hides(self) -> dict[str, dict[str, str]]:
        hides = self._hides
        if hides is not None:
            return hides
        with self._lock:
            if self._hides is None:
                with self._db() as db:
                    rows = db.execute(
                        "SELECT user_id, item_id, hidden_at FROM hidden_works"
                    ).fetchall()
                found: dict[str, dict[str, str]] = {}
                for user_id, item_id, at in rows:
                    found.setdefault(user_id, {})[item_id] = at
                self._hides = found
            return self._hides

    def hides(self, user_id: str) -> dict[str, str]:
        """The works ``user_id`` hid, with when."""
        return self._all_hides().get(user_id, {})

    def hides_work(self, user_id: str, item_id: str) -> bool:
        return item_id in self._all_hides().get(user_id, {})

    def set_hidden(
        self, user_id: str, item_id: str, hidden: bool, at: str | None = None
    ) -> Item | None:
        """``user_id`` hides ``item_id`` (or shows it again); the stored
        ``Item.excluded`` follows the household (a guest's hides left out),
        ``excluded_at`` its last hide."""
        with self._lock:
            if item_id not in self._all():
                return None
            hides = dict(self._all_hides())
            own = dict(hides.get(user_id, {}))
            with self._db() as db:
                if hidden:
                    stamp = at or now_iso()
                    db.execute(
                        "INSERT OR REPLACE INTO hidden_works (user_id, item_id, hidden_at)"
                        " VALUES (?, ?, ?)",
                        (user_id, item_id, stamp),
                    )
                    own[item_id] = stamp
                else:
                    db.execute(
                        "DELETE FROM hidden_works WHERE user_id = ? AND item_id = ?",
                        (user_id, item_id),
                    )
                    own.pop(item_id, None)
            hides[user_id] = own
            self._hides = hides
            self._hides_version += 1
            quiet = self.quiet_fans()
            times = [ids[item_id] for u, ids in hides.items() if u not in quiet and item_id in ids]
            return self._update(
                item_id, excluded=bool(times), excluded_at=max(times) if times else None
            )

    # -- hearts, one set for each person -------------------------------------

    def _hearts(self) -> dict[str, frozenset[str]]:
        """Everyone's hearts. Read without the lock once loaded: each
        person's set is replaced when it changes, never changed in place, so
        the event loop (a tile's heart) never waits for a write."""
        hearts = self._favorites
        if hearts is not None:
            return hearts
        with self._lock:
            if self._favorites is None:
                with self._db() as db:
                    rows = db.execute("SELECT user_id, item_id FROM favorites").fetchall()
                found: dict[str, set[str]] = {}
                for user_id, item_id in rows:
                    found.setdefault(user_id, set()).add(item_id)
                self._favorites = {u: frozenset(ids) for u, ids in found.items()}
            return self._favorites

    def _set_hearts(self, user_id: str, ids: frozenset[str]) -> None:
        """``user_id``'s hearts are now ``ids`` (with ``_lock`` held)."""
        hearts = dict(self._hearts())
        hearts[user_id] = ids
        self._favorites = hearts

    def favorites(self, user_id: str | None = None) -> frozenset[str]:
        """The works ``user_id`` likes (default: whoever is asking)."""
        return self._hearts().get(user_id or viewer_id(), frozenset())

    def likes(self, user_id: str, item_id: str) -> bool:
        return item_id in self._hearts().get(user_id, ())

    def fans(self) -> dict[str, frozenset[str]]:
        """Everyone's hearts, by person."""
        return dict(self._hearts())

    def household_likes(self) -> frozenset[str]:
        """The works anyone of the household likes, a guest's hearts left
        out (Mateusz 2026-11-19: a guest's hearts are not the house's
        taste): what the proposals and the frame go by, where
        ``Item.favorite`` (anyone's) keeps a work in the library."""
        quiet = self.quiet_fans()
        liked: set[str] = set()
        for user, ids in self._hearts().items():
            if user not in quiet:
                liked |= ids
        return frozenset(liked)

    def liked_at(self, user_id: str) -> dict[str, str]:
        """When ``user_id`` liked each work they like: Ulubione's "added"."""
        with self._db() as db:
            rows = db.execute(
                "SELECT item_id, added_at FROM favorites WHERE user_id = ?", (user_id,)
            ).fetchall()
        return {item_id: at for item_id, at in rows}

    def set_favorite(
        self, user_id: str, item_id: str, liked: bool, at: str | None = None
    ) -> Item | None:
        """``user_id``'s heart on ``item_id``; the stored ``Item.favorite``
        says whether anyone likes it (what keeps it in the library). ``at``:
        when it was liked (a heart moved to a better copy keeps its time),
        default now."""
        with self._lock:
            if item_id not in self._all():
                return None
            hearts = self._hearts()
            with self._db() as db:
                if liked:
                    db.execute(
                        "INSERT OR IGNORE INTO favorites (user_id, item_id, added_at)"
                        " VALUES (?, ?, ?)",
                        (user_id, item_id, at or now_iso()),
                    )
                    self._set_hearts(user_id, hearts.get(user_id, frozenset()) | {item_id})
                else:
                    db.execute(
                        "DELETE FROM favorites WHERE user_id = ? AND item_id = ?",
                        (user_id, item_id),
                    )
                    self._set_hearts(user_id, hearts.get(user_id, frozenset()) - {item_id})
                hearts = self._hearts()
                self._hearts_version += 1
                anyone = any(item_id in ids for ids in hearts.values())
                return self._update(item_id, favorite=anyone)

    def hearts_to_best(self) -> list[tuple[str, str, str]]:
        """A heart on a copy of a work of which the library has a better
        one (``duplicates.better``: its picture, then its source) moves to
        that one (Mateusz 2026-11-11: "serce przechodzi na lepszą kopię"):
        Ulubione shows the work in the copy that is liked. Not when the
        person likes the better copy too, framed the one they have, or the
        better one is hidden or not listed. The copy liked before stays in
        the library. Returns (person, from, to)."""
        works = self.works()
        hidden = self.hidden()
        moved: list[tuple[str, str, str]] = []
        for user, ids in sorted(self.fans().items()):
            liked_at: dict[str, str] | None = None
            for item_id in sorted(ids):
                item = self.get(item_id)
                if item is None or item.kind != ItemKind.ARTWORK or item.framing:
                    continue
                first = works.best(item)
                if first is None or first.id == item.id or first.id in ids:
                    continue
                best = self.get(first.id)
                if best is None or not better(best, item):
                    continue
                if best.excluded or best.id in hidden.ids or against(best, Place.LISTED):
                    continue
                if liked_at is None:
                    liked_at = self.liked_at(user)
                # Where it was in Ulubione "Ostatnio dodane".
                self.set_favorite(user, best.id, True, at=liked_at.get(item.id))
                self.set_favorite(user, item.id, False)
                moved.append((user, item.id, best.id))
        if moved:
            log.info("hearts: %d moved to a better copy of the work: %s", len(moved), moved[:20])
        return moved

    def forget_person(self, user_id: str) -> None:
        """A person removed from the server: their hearts go."""
        with self._lock, self._db() as db:
            ids = self._hearts().get(user_id, frozenset())
            self._favorites = {u: h for u, h in self._hearts().items() if u != user_id}
            self._hearts_version += 1
            db.execute("DELETE FROM favorites WHERE user_id = ?", (user_id,))
            self._kv_rows().pop(f"{ORDER_KEY}:{user_id}", None)
            db.execute("DELETE FROM kv WHERE key = ?", (f"{ORDER_KEY}:{user_id}",))
            hearts = self._hearts()
            for item_id in ids:
                if item_id in self._all() and not any(item_id in h for h in hearts.values()):
                    self._update(item_id, favorite=False)

    def _regroup(self, old: Item | None, new: Item, what: str) -> None:
        """Keep the grouping up to date with ``new`` (``old`` before): added
        or swapped in its place when the groups stay as they are, else the
        works it has to do with grouped anew (``Works.regroup``). The whole
        library is grouped again, when next asked for, only where those are
        too many, and after a write was rolled back."""
        works = self._works
        if works is None and self._works_changes is not None:
            self._works_changes.append((old, new))  # applied when it is made
        elif old is None:
            if works is not None:
                works.add(new)
        elif works is None:
            if regroups(old, new):
                self._works_drops += 1
        elif (regroups(old, new) or not works.replace(new)) and not self._regroup_part(
            works, new.id, new
        ):
            fields = sorted(k for k in type(new).model_fields if getattr(old, k) != getattr(new, k))
            self._drop_works(f"{what} of {new.id} ({', '.join(fields)})")

    def _regroup_part(self, works: Works, item_id: str, new: Item | None) -> bool:
        started = time.monotonic()
        done = works.regroup(item_id, new)
        if done:
            self._works_parts += 1
        self._works_part_seconds += time.monotonic() - started
        return done

    def _drop_works(self, why: str) -> None:
        if self._works_changes is not None:
            self._works_changes.append((None, None))  # the one being made is stale
        if self._works is not None:
            self._works = None
            self._works_dropped_by = f"{why}, in {threading.current_thread().name}"
            self._works_drops = 0
        else:
            self._works_drops += 1

    def regrouped(self) -> tuple[int, float]:
        """How many times the works were grouped anew since the start, and
        the seconds that took: whoever asked for them first waited that long
        (the night's log says it for each task)."""
        return self._works_made, self._works_seconds

    def regrouped_in_part(self) -> tuple[int, float]:
        """How many times a change regrouped the works it had to do with
        alone, and the seconds that took (no one waited)."""
        return self._works_parts, self._works_part_seconds

    def works(self) -> Works:
        """The library's items grouped by work: copies of one work from
        several sources together, the best copy first.

        Made outside the library's lock (14 s for 79 000 items on the NAS
        held up every heart, write and with them the event loop): whoever
        asks meanwhile waits for it, the rest of the library does not."""
        works = self._works
        if works is not None:
            return works
        if self._lock._is_owned():  # type: ignore[attr-defined]
            # Asked with the lock held (the term index): waiting for the
            # one being made could wait for this lock, so made right here.
            made = self._works = Works(self._all().values())
            return made
        with self._works_lock:
            for attempt in range(WORKS_ATTEMPTS):
                with self._lock:
                    if self._works is not None:
                        return self._works
                    items = list(self._all().values())
                    last = attempt == WORKS_ATTEMPTS - 1
                    if not last:
                        self._works_changes = []
                started = time.monotonic()
                if last:  # changes kept coming: made with the lock held
                    with self._lock:
                        made = Works(self._all().values())
                        self._works = made
                else:
                    made = Works(items)
                    with self._lock:
                        changes, self._works_changes = self._works_changes or [], None
                        if self._works is not None:  # made meanwhile with the lock held
                            return self._works
                        if not _apply(made, changes):
                            continue
                        self._works = made
                took = time.monotonic() - started
                more = self._works_drops
                self._works_made += 1
                self._works_seconds += took
                log.log(
                    logging.INFO if took >= SLOW_WORKS else logging.DEBUG,
                    "works regrouped in %.1f s (%d items) after %s%s",
                    took,
                    len(items),
                    self._works_dropped_by,
                    f" and {more} more change(s)" if more > 0 else "",
                )
                return made
        raise AssertionError("unreachable")  # pragma: no cover

    # -- the search index ------------------------------------------------------

    def _indexed(self, item_id: str, item: Item | None) -> None:
        """``item_id`` is now ``item`` (None: gone), with ``_lock`` held."""
        index = self._search
        if index is not None:
            if item is None:
                index.remove(item_id)
            else:
                index.add(item)
            if index.dead_share() > SEARCH_DEAD_SHARE:
                self._make_search_later()
        if self._search_changes is not None:
            self._search_changes.append((item_id, item))

    def _make_search(self) -> SearchIndex:
        """A new search index of the library (``_search_lock`` held): made
        outside ``_lock``, then brought up to date with the changes made
        meanwhile."""
        started = time.monotonic()
        with self._lock:
            items = list(self._all().values())
            self._search_changes = []
        index = SearchIndex(items)
        with self._lock:
            changes, self._search_changes = self._search_changes or [], None
            for item_id, item in changes:
                if item is None:
                    index.remove(item_id)
                else:
                    index.add(item)
            self._search = index
        log.info("search index made in %.1f s (%d items)", time.monotonic() - started, len(index))
        return index

    def _make_search_later(self) -> None:
        if self._search_building:
            return
        self._search_building = True

        def make() -> None:
            try:
                with self._search_lock:
                    index = self._search
                    if index is None:
                        self._make_search()
                    elif (share := index.dead_share()) > SEARCH_DEAD_SHARE:
                        log.info("search index: %.0f%% of it is works changed since", share * 100)
                        self._make_search()
                    # else: made meanwhile by a thread that waited for it
                    # (the suggestions' index at start, while a query asked
                    # for one here: 59 s and 29 s more on the NAS, 2026-11-13).
            except Exception:
                log.exception("search index: making it failed")
            finally:
                self._search_building = False

        threading.Thread(target=make, name="search-index", daemon=True).start()

    def search_index(self) -> SearchIndex | None:
        """The catalogue's search index, made now when there is none yet
        (waited for when another thread is making it). None only when
        asked with the library's lock held while it is being made."""
        index = self._search
        if index is not None:
            return index
        # With the library's lock held, the one being made may wait for it.
        if not self._search_lock.acquire(blocking=not self._lock._is_owned()):  # type: ignore[attr-defined]
            return None
        try:
            return self._search or self._make_search()
        finally:
            self._search_lock.release()

    def search_coming(self) -> bool:
        """Whether the server's start is still at the works' grouping and
        the search index: a list asked for now waits for them (most of a
        minute on the NAS), so what can do without one does not ask."""
        return self.made_after_start and self._search is None

    def lists_made(self) -> bool:
        """Whether a list is answered without waiting for the works to be
        grouped or the search index to be made."""
        return self._works is not None and self._search is not None

    def make_lists(self) -> None:
        """What a list needs, made here or waited for while another thread
        makes it: for a thread to do before the event loop asks for a list
        (the loop waiting for them held up every answer)."""
        self.works()
        self.search_index()

    def term_index(self) -> TermIndex:
        """The catalogue as searches see it, for the suggestions while typing.

        Built once; when the library has changed since, it answers on while
        a new one is built in the background (at most every
        :data:`TERM_INDEX_EVERY` seconds), so that typing never waits for
        the catalogue: a count may be a few seconds old."""
        with self._term_index_lock:
            index = self._term_index
            if index is None:
                index = self._term_index = self._build_term_index()
                return index
            stale = index.version != self._version
            due = time.monotonic() - self._term_index_built_at >= TERM_INDEX_EVERY
            if stale and due and not self._term_index_building:
                self._term_index_building = True
                threading.Thread(
                    target=self._rebuild_term_index, args=(True,), name="term-index", daemon=True
                ).start()
            return index

    def _build_term_index(self, rests: Callable[[], None] | None = None) -> TermIndex:
        self.works()  # made first, outside the lock
        search = self.search_index()
        if search is None:  # being made by a thread waiting for this one
            search = SearchIndex(self._snapshot())
        version = self._version
        ids = {name: kept[0] for name, kept in self.get_state(IDS_STATE, {}).items() if kept[0]}
        people = self.get_state(PEOPLE_STATE, {})
        titles = self._titles(rests)
        if rests is not None:
            rests()
        index = TermIndex(
            search,
            search.artists(),
            version,
            lambda rules: self.query(rules, limit=0)[0],
            ids,
            {qid: str(known.get("en") or "") for qid, known in people.items()},
            titles,
        )
        learn(index.names)  # who is who for the searches, too
        learn_people({qid: str(known.get("from") or "") for qid, known in people.items()})
        self._term_index_built_at = time.monotonic()
        return index

    def refresh_names(self) -> None:
        """Who is who among the artists worked out again now (Wikidata
        told more), the suggestions with them."""
        with self._term_index_lock:
            if self._term_index_building:
                return
            self._term_index_building = True
        self._rebuild_term_index()

    def _rebuild_term_index(self, behind_app: bool = False) -> None:
        """The suggestions' index made anew and put in the old one's place,
        with what a first question of it would wait for (``TermIndex.warm``:
        the titles' words, the counts asked lately).

        ``behind_app``: made because someone is typing in Szukaj while the
        catalogue changes (:meth:`term_index`), so right beside their
        suggestions and the search that follows: it stands back for the
        app's questions as it goes (:attr:`stands_back`), for
        :data:`TERM_INDEX_PATIENCE` seconds in all. The old index answers
        meanwhile, with its counts."""
        rests = _patient(self.stands_back, TERM_INDEX_PATIENCE) if behind_app else None
        try:
            with behind(rests) if rests is not None else nullcontext():
                index = self._build_term_index(rests)
                index.warm(self._term_index)
            with self._term_index_lock:
                self._term_index = index
        except Exception:
            log.exception("term index: rebuild failed")
        finally:
            with self._term_index_lock:
                self._term_index_building = False

    def spare_copies(self, skip: Iterable[str] = ()) -> frozenset[str]:
        """Works the server added again from a less reliable source, or of
        which the owner kept another copy; with the copies of the sources
        ``skip`` left out, the next copy of their works is the one shown."""
        return self.works().spare(skip)

    def hidden(self, user: str | None = None) -> Hidden:
        """The works hidden in the app ("Ukryj dzieło"): the hidden items and
        every copy of their works, here or at a museum. ``user``: the works
        that person hid (their Szukaj, lists and cards); None: the
        household's (``Item.excluded``: the frame, proposals, the night)."""
        if user is not None:
            return self._hidden_by(user)
        catalogue = self._catalogue_version
        works = self.works()
        # The groups as they are now: a copy named since (``Works.regroup``)
        # is hidden with its work.
        version = (catalogue, works.regrouped)
        kept = self._hidden_kept
        if kept is not None and kept[0] == version and kept[1] is works:
            return kept[2]
        ids = {i.id for i in self._snapshot() if i.excluded}
        if not ids:
            found = Hidden()
        else:
            groups = {g for i in ids if (g := works.group_index(i)) is not None}
            # A work with a copy someone likes is not hidden by another copy
            # hidden: that copy was in the way (Mateusz 2026-11-09: WikiArt's
            # "The Little Street", hidden on 11-06, took the Rijksmuseum's he
            # liked with it once their pictures showed them to be one work).
            liked = set().union(*self._hearts().values())
            groups = {
                g
                for g in groups
                if not any(
                    not c.excluded and (c.favorite or c.id in liked) for c in works.groups[g]
                )
            }
            ids |= {c.id for g in groups for c in works.groups[g]}
            found = Hidden(ids, groups, works)
        self._hidden_kept = (version, works, found)
        return found

    def _hidden_by(self, user: str) -> Hidden:
        """:meth:`hidden` of the works ``user`` hid."""
        works = self.works()
        version = (self._catalogue_version, works.regrouped, self._hides_version, id(works))
        kept = self._hidden_own.get(user)
        if kept is not None and kept[0] == version and kept[1] is works:
            return kept[2]
        own = self.hides(user)
        ids = {i for i in own if self.get(i) is not None}
        if not ids:
            found = Hidden()
        else:
            groups = {g for i in ids if (g := works.group_index(i)) is not None}
            liked = self.favorites(user)
            groups = {
                g
                for g in groups
                if not any(c.id not in own and c.id in liked for c in works.groups[g])
            }
            ids |= {c.id for g in groups for c in works.groups[g]}
            found = Hidden(ids, groups, works)
        self._hidden_own[user] = (version, works, found)
        return found

    def hidden_items(self, user: str = OWNER_ID) -> list[Item]:
        """The items ``user`` hid in the app, the last hidden first (their
        list "Ukryte" in Playlists)."""
        own = self.hides(user)
        items = [i for i in (self.get(x) for x in own) if i is not None and i.look is None]
        return sorted(items, key=lambda i: own.get(i.id, ""), reverse=True)

    def _details_by_whole(self) -> dict[str, list[str]]:
        kept = self._details_kept
        version = self._version
        if kept is not None and kept[0] == version:
            return kept[1]
        found: dict[str, list[str]] = {}
        for item in self._snapshot():
            if item.detail_of:
                found.setdefault(item.detail_of, []).append(item.id)
        self._details_kept = (version, found)
        return found

    def details(self, item: Item) -> list[Item]:
        """The library's details of ``item``'s work, for its card (Mateusz
        2026-11-11: material worth seeing, left out of the catalogue as
        copies): pictures found inside one of its copies (``Item.detail_of``,
        ``library.twins``), and copies of it whose title says they are a
        detail (``Why.DETAIL``). Not ``item`` itself, no hidden one, none
        that is also another kind of copy (a grey copy, a reproduction), and
        one picture once (``picture_hash``)."""
        works = self.works()
        index = works.group_of(item)
        group = works.groups[index] if index is not None else []
        copies = {item.id, *(i.id for i in group)}
        if item.copy_of:
            copies.add(item.copy_of)
        by_whole = self._details_by_whole()
        candidates: dict[str, Item] = {}
        for copy_id in sorted(copies):
            for detail_id in by_whole.get(copy_id, ()):
                if (detail := self.get(detail_id)) is not None:
                    candidates.setdefault(detail.id, detail)
        for member in group:
            candidates.setdefault(member.id, member)
        hidden = self.hidden()
        found: list[Item] = []
        pictures: set[str] = set()
        for detail in candidates.values():
            if detail.id == item.id or detail.excluded or detail in hidden:
                continue
            reasons = set(whys(detail))
            if Why.DETAIL not in reasons or (reasons & COPIES) - {Why.DETAIL}:
                continue
            picture = detail.picture_hash
            if picture and picture != "-":
                if picture in pictures:
                    continue
                pictures.add(picture)
            found.append(detail)
        return found

    def whole_of(self, item: Item) -> Item | None:
        """The best copy of the work ``item`` is a detail of
        (``Item.detail_of``); None for any other."""
        if not item.detail_of or (whole := self.get(item.detail_of)) is None:
            return None
        return self.twin(whole) or whole

    def twin(self, item: Item) -> Item | None:
        """The library's best copy of ``item``'s work, when that is another
        item; for a copy deleted as needless, the copy kept of it."""
        best = self.works().best(item)
        if best is not None:
            return self.get(best.id) if best.id != item.id else None
        return self.kept_for(item.id) if self.get(item.id) is None else None

    def dropped(self, kept: dict[str, str]) -> None:
        """Copies deleted as needless (``kept``: each id -> the copy kept of
        its work), remembered (:data:`DROPPED_KEY`)."""
        if not kept:
            return
        with self._lock:
            dropped = dict(self._dropped_copies())
            for gone, stays in kept.items():
                dropped.pop(gone, None)
                dropped[gone] = stays
            while len(dropped) > DROPPED_MAX:
                dropped.pop(next(iter(dropped)))
            self._dropped = dropped
            self.set_state(DROPPED_KEY, dropped)

    def kept_for(self, item_id: str) -> Item | None:
        """The copy kept of ``item_id``'s work when it was deleted as a
        needless copy (through copies deleted later too), if still here."""
        dropped = self._dropped_copies()
        seen: set[str] = set()
        at = item_id
        while at in dropped and at not in seen:
            seen.add(at)
            at = dropped[at]
            if (held := self.get(at)) is not None:
                return held
        return None

    def _dropped_copies(self) -> dict[str, str]:
        if self._dropped is None:
            self._dropped = dict(self.get_state(DROPPED_KEY, {}) or {})
        return self._dropped

    def query(
        self,
        rules: PlaylistRules | None = None,
        *,
        sort: SortKey = "recent",
        offset: int = 0,
        limit: int | None = None,
        seed: int = 0,
        include_excluded: bool = False,
        user: str | None = None,
        proposing: bool = False,
        paged: bool = False,
        among: Collection[str] | None = None,
    ) -> tuple[int, list[Item]]:
        """``user``: whose hearts and playlists "Ulubione" and "Moje" mean
        (default: whoever is asking, the owner in the background).
        ``proposing``: the server asks for itself (a card of Discover, the
        work of the day, Propozycje dnia), not the owner for his works: what
        he kept that is no picture for the frame (a detail, a reproduction,
        a stamp) stays out, unless the rules ask for his own ("Ulubione",
        "Moje playlisty").

        The search index narrows the catalogue to the works the rules may
        fit and only those are checked (:func:`matches`); the whole answer
        is kept for the next pages while the library stays as it is.
        ``limit=0``: only how many.

        ``paged``: a list someone scrolls (Szukaj). Its next pages
        (``offset`` > 0) come from the order its last look made, for
        :data:`ORDER_KEPT` seconds after the page before, though the
        library has changed since. While Szukaj is open the museums add
        works without a pause, a heart is a change too, and each next page
        went through the whole catalogue again (2 to 12 s on the NAS, the
        audit of 2026-11-14), in an order that had moved meanwhile: works
        twice, works skipped. The works of a page are as the library holds
        them now; one hidden or gone since is left out. The first page is
        always looked for anew. Not for the owner's own lists ("Ulubione",
        "Moje"), which a heart changes.

        ``among``: only of the works with these ids, as the whole list has
        them when every copy of each work is among them (the best copy
        asked for stands for a work); looked for each time, nothing kept."""
        rules = rules or PlaylistRules()
        user = user or viewer_id()
        if MINE_NEW in rules.terms and sort in ("relevance", "suitability", "good"):
            # "Nowe w katalogu": the latest added first, whatever else is
            # asked with it (Mateusz 2026-12-02).
            sort = "recent"
        elif sort in ("relevance", "suitability") and paged and _filters_only(rules):
            # Szukaj's choices with nothing typed: "Trafność" has nothing to
            # tell its works apart by but the A-Z of their artists, the
            # nameless first (Malarstwo opened with the Met's antique
            # frescoes). They go as Propozycje dnia do, the good ones by many
            # hands first, others each day (Mateusz 2026-11-29: "A").
            sort = "good"
            seed = seed or local.today().toordinal()
        elif sort in ("relevance", "suitability") and _searches(rules):
            sort = "relevance"  # a search's best first ("suitability" is no more)
        elif sort == "relevance":
            sort = "recent"
        if (
            MINE_NEW in rules.terms
            and sort == "recent"
            and among is None
            and limit
            and not include_excluded
        ):
            head = self._newest_page(rules, offset, offset + limit, seed, user, proposing)
            if head is not None:
                return head
        works = self.works()
        mine = rules.favorites_only or any(t in MINE for t in rules.terms)
        if mine:
            proposing = False
        asked = (
            rules.model_dump_json(),
            sort,
            seed if sort in ("random", "good") else 0,
            include_excluded,
            proposing,
            user,
            # Someone asking sees their own hidden works left out, the
            # background the household's (``hidden(user)``).
            asking() is not None,
        )
        state = (
            self._version,
            self._hearts_version,
            self._playlists_version,
            self._hides_version,
        )
        # The list whatever is left out of it by id (works with no picture:
        # one found so while scrolling is no other list).
        order_key = None
        if paged and limit != 0 and not mine and not include_excluded:
            plain = rules.model_copy(update={"exclude_ids": []}) if rules.exclude_ids else rules
            order_key = (plain.model_dump_json(), *asked[1:])
        end = None if limit is None else offset + limit
        told = self._lists
        if among is not None:
            started = time.monotonic()
            try:
                few = self._query(
                    rules, sort, seed, include_excluded, user, limit == 0, proposing, set(among)
                )
            except _NotNow:
                return 0, []
            told.among += 1
            told.among_seconds += time.monotonic() - started
            return len(few), few[offset:end]
        if order_key is not None and offset > 0:
            order = self._order(order_key)
            if order is not None:
                told.next_pages += 1
                return len(order), self._held_now(
                    order[offset:end], rules.exclude_ids, user if asking() is not None else None
                )
        # What else decides the answer, compared as the objects they are.
        made_with = (works, known_names(), known_places())
        with self._queries_lock:
            found = self._queries.get(asked)
            if (
                found is not None
                and found[0] == state
                and all(a is b for a, b in zip(found[1], made_with, strict=True))
            ):
                self._queries.move_to_end(asked)
                items: list[Item] | None = found[2]
                told.kept += 1
            else:
                items = None
        if items is None:
            _short.words_alone = False
            started = time.monotonic()
            try:
                items = self._query(
                    rules, sort, seed, include_excluded, user, limit == 0, proposing
                )
            except _NotNow:
                return 0, []  # asked again next time
            took = time.monotonic() - started
            with self._queries_lock:
                told.seconds_by_sort[sort] = told.seconds_by_sort.get(sort, 0.0) + took
                if limit == 0:
                    told.counted += 1
                    told.counted_seconds += took
                elif found is None:
                    told.new += 1
                    told.new_seconds += took
                else:
                    told.again += 1
                    told.again_seconds += took
                    between = self._since(found, state, made_with)
                    told.since.update(between)
                    if len(between) == 1:
                        told.alone.update(between)
                if limit != 0 and not _short.words_alone:
                    self._queries[asked] = (state, made_with, items)
                    self._queries.move_to_end(asked)
                    while len(self._queries) > QUERIES_KEPT:
                        self._queries.popitem(last=False)
        if order_key is not None:
            now = time.monotonic()
            with self._queries_lock:
                had = self._orders.get(order_key)
                made = had[0] if had is not None and had[2] is items else now
                self._orders[order_key] = (made, now, items)
                self._orders.move_to_end(order_key)
                while len(self._orders) > QUERIES_KEPT:
                    self._orders.popitem(last=False)
        return len(items), items[offset:end]

    def _newest_page(
        self,
        rules: PlaylistRules,
        offset: int,
        end: int,
        seed: int,
        user: str,
        proposing: bool,
    ) -> tuple[int, list[Item]] | None:
        """A page of "Nowe w katalogu" from the last days only, the window
        widened (:data:`NEWEST_DAYS`) until it holds the page (Mateusz
        2026-12-04: "Może trzeba je wczytywać partiami? Na start tylko
        ostatnie dni"): the whole catalogue put through the rules for each
        page took long on the NAS. The head found is the whole list's own
        (:meth:`newest`). The total is how many it may be at most: the head
        and every work that came before the window (the app asks for pages
        until one brings nothing new). None: the window of a year does not
        hold the page, the whole list is made."""
        now = datetime.now(UTC)
        for days in NEWEST_DAYS:
            since = (now - timedelta(days=days)).isoformat(timespec="seconds")
            try:
                head, older = self._newest(rules, since, seed, user, proposing)
            except _NotNow:
                return 0, []
            if len(head) >= end:
                return len(head) + older, head[offset:end]
        return None

    def newest(self, rules: PlaylistRules, since: str) -> list[Item]:
        """What ``rules`` (with "Nowe w katalogu") find of the works that
        came in at ``since`` or later, the latest first: the head of the
        whole list, without going through the whole catalogue."""
        try:
            return self._newest(rules, since, 0, viewer_id(), False)[0]
        except _NotNow:
            return []

    def _newest(
        self, rules: PlaylistRules, since: str, seed: int, user: str, proposing: bool
    ) -> tuple[list[Item], int]:
        """The works ``rules`` find whose copy standing for them came at
        ``since`` or later, the latest first, and how many works came
        before. Every copy of a work that has one new copy is looked at,
        so the copy standing for it is the whole list's (it may be an old
        one, put where it belongs: after ``since``, so cut off here)."""
        grouped = self.works()
        among: set[str] = set()
        older = 0
        for item in self._snapshot():
            if not item.added_at or item.added_at < since:
                older += 1
                continue
            at = grouped.group_index(item.id)
            among.update([c.id for c in grouped.groups[at]] if at is not None else [item.id])
        found = self._query(rules, "recent", seed, False, user, False, proposing, among)
        return [i for i in found if i.added_at >= since], older

    def words_alone(self) -> bool:
        """Whether this thread's last :meth:`query` of "Słowa" answered
        with the words alone (Google's numbers of them not there)."""
        return bool(getattr(_short, "words_alone", False))

    def _seen(
        self,
        rules: PlaylistRules,
        sort: SortKey,
        seed: int,
        include_excluded: bool,
        user: str,
        count_only: bool,
        proposing: bool,
        among: Collection[str] | None,
    ) -> list[Item]:
        """Szukaj's "Słowa" (``PlaylistRules.seen``, Mateusz 2026-11-19):
        the works whose texts have the words, and those that look as the
        words say, in one list. Words that find :data:`SEEN_PLENTY` works
        alone get no works only by how they look; in Szukaj's own order
        ("recent") the works go nearest first, those without numbers last
        as they came. Google's numbers of the words not here in time: the
        words alone, not kept (asked again with the next search)."""
        words = rules.query
        plain = rules.model_copy(update={"seen": False})
        found = self._query(plain, sort, seed, include_excluded, user, count_only, proposing, among)
        near = self.look_scores(words) if self.look_scores is not None else None
        if near is None:
            _short.words_alone = True
            return found
        grouped = self.works()
        score: dict[str, float] = {}
        for item_id, near_by in near:
            at = grouped.group_index(item_id)
            for copy in grouped.groups[at] if at is not None else ():
                score.setdefault(copy.id, near_by)
            score.setdefault(item_id, near_by)
        if len(found) < SEEN_PLENTY and self.looking is not None:
            nearby = set(score) if among is None else set(score) & set(among)
            others = rules.model_copy(update={"query": "", "seen": False})
            candidates = self._query(
                others, "recent", seed, include_excluded, user, False, proposing, among=nearby
            )
            looked = self.looking(words, candidates)
            if looked is None:
                _short.words_alone = True
                return found

            def work(item: Item) -> int | str:
                at = grouped.group_index(item.id)
                return item.id if at is None else at

            have = {work(i) for i in found}
            found = found + [i for i in looked if work(i) not in have]
        if sort != "recent":
            return found
        least = -2.0
        return sorted(found, key=lambda i: -score.get(i.id, least))

    def _order(self, key: tuple[Any, ...]) -> list[Item] | None:
        """The order remembered for a list's next page (``query`` with
        ``paged``), None when there is none or it is too old."""
        now = time.monotonic()
        with self._queries_lock:
            had = self._orders.get(key)
            if had is None:
                return None
            made, used, items = had
            if now - used > ORDER_KEPT or now - made > ORDER_AT_MOST:
                del self._orders[key]
                return None
            self._orders[key] = (made, now, items)
            self._orders.move_to_end(key)
            return items

    def _held_now(
        self, page: list[Item], left_out: Collection[str], user: str | None = None
    ) -> list[Item]:
        """The works of a remembered page as the library holds them now,
        without those hidden (by ``user``: :meth:`hidden`), left out or gone
        since."""
        hidden = self.hidden(user).ids
        out = set(left_out)
        held: list[Item] = []
        for was in page:
            now = self.get(was.id)
            if now is None or now.id in hidden or now.id in out:
                continue
            if user is None and now.excluded:
                continue
            held.append(now)
        return held

    def _query(
        self,
        rules: PlaylistRules,
        sort: SortKey,
        seed: int,
        include_excluded: bool,
        user: str,
        count_only: bool,
        proposing: bool = False,
        among: Collection[str] | None = None,
    ) -> list[Item]:
        if rules.like.strip():
            # The works that look like this one, nearest first, those the
            # other rules find (Mateusz 2026-11-13: "Szukaj podobnych").
            ranked = (
                self.like_near(
                    rules.like.strip(), rules.like_by, rules.like_further, rules.like_colours
                )
                if self.like_near is not None
                else None
            )
            if ranked is None:
                raise _NotNow
            alike = self.works()
            places: dict[int | str, int] = {}
            alike_ids: set[str] = set()
            for step, item_id in enumerate(ranked):
                kin = alike.group_index(item_id)
                places.setdefault(item_id if kin is None else kin, step)
                alike_ids.update([item_id] if kin is None else [c.id for c in alike.groups[kin]])
            if among is not None:
                alike_ids &= set(among)
            unlike = rules.model_copy(
                update={
                    "like": "",
                    "like_by": "",
                    "like_further": 0,
                    "like_colours": False,
                    "look": "",
                }
            )
            found_alike = self._query(
                unlike, "recent", seed, include_excluded, user, False, proposing, among=alike_ids
            )

            def nearness(item: Item) -> int:
                kin = alike.group_index(item.id)
                return places.get(item.id if kin is None else kin, len(places))

            return sorted(found_alike, key=nearness)
        if rules.seen and rules.query.strip() and not rules.look.strip():
            return self._seen(
                rules, sort, seed, include_excluded, user, count_only, proposing, among
            )
        if rules.look.strip():
            # What the other rules find, those that look so, nearest first:
            # only among the works that may (and their copies). The whole
            # catalogue put through the rules for words alone stood the
            # server still for minutes (115 000 works, 2026-11-13).
            closest = self.look_near(rules.look) if self.look_near is not None else None
            if closest is None:
                raise _NotNow
            grouped = self.works()
            nearby: set[str] = set()
            for item_id in closest:
                at = grouped.group_index(item_id)
                nearby.update([c.id for c in grouped.groups[at]] if at is not None else [item_id])
            plain = rules.model_copy(update={"look": ""})
            found = self._query(
                plain, "recent", seed, include_excluded, user, False, proposing, among=nearby
            )
            looked = self.looking(rules.look, found) if self.looking is not None else None
            if looked is None:
                raise _NotNow
            return looked
        # Spare copies of a work stay out, unless a source is asked for.
        spare = (
            frozenset()
            if include_excluded or rules.sources
            else self.spare_copies(rules.exclude_sources)
        )
        listed = self.listed(user) if MINE_PLAYLISTS in rules.terms else set()
        mine = rules.favorites_only or any(t in MINE for t in rules.terms)
        hearts = self.favorites(user) if mine else None
        # The person asking: their own hidden works, not the household's
        # (``hidden``); the background: the household's.
        hider = user if asking() is not None else None
        hidden = Hidden() if include_excluded else self.hidden(hider)
        own_hides = self.hides(hider) if hider is not None else None
        key = rules.search_key()
        # The words as typed and as the museums were asked them (English,
        # French): "uliczka" finds "The Little Street" (Mateusz 2026-11-09).
        said = said_as(rules.query, self.wording) if rules.query.strip() else None
        titled = titled_as(rules.title, self.wording) if rules.title.strip() else None
        # Works whose Polish title has it ("Gwiaździsta noc" of "The Starry Night").
        polish = self.titled_ids(titled) if titled else frozenset()
        # Looked up as a set: a list of 2 000 works with no picture cost
        # every query a second, item after item.
        place = Place.PROPOSED if proposing else Place.LISTED
        left_out = set(rules.exclude_ids)
        if left_out:
            rules = rules.model_copy(update={"exclude_ids": []})

        # Photographs and pages of manuscripts the server picked only when
        # asked for (photographs never).
        def selected(item: Item) -> bool:
            if item.id in spare or item.id in left_out or item.look is not None:
                return False  # photos sent once: never listed
            if item.id in hidden.ids:  # another copy of a hidden work too
                return False
            if not include_excluded and against(item, place, rules.terms):
                return False
            if own_hides is not None and item.excluded != (item.id in own_hides):
                item = item.model_copy(update={"excluded": item.id in own_hides})
            if include_excluded and item.excluded:
                unexcluded = item.model_copy(update={"excluded": False})
                return matches(unexcluded, rules, listed, hearts, key, said, titled, polish)
            return matches(item, rules, listed, hearts, key, said, titled, polish)

        _still_asked()
        # Waited for when it is not made yet (after a start): looking through
        # the whole catalogue beside the thread that makes it took the time
        # of both, for every question asked meanwhile (the index 108 s on
        # the NAS in place of 19, 2026-11-14). None only with the lock held.
        index = self.search_index()
        # A title's words narrow the catalogue as words do (the title is
        # checked by itself after).
        narrowing, narrowed = rules, said
        if titled and not polish:
            words = " ".join(w for w in (rules.query.strip(), quote([rules.title.strip()])) if w)
            narrowing = rules.model_copy(update={"query": words})
            narrowed = [*(said or []), *titled]
        entries = index.candidates(narrowing, hearts, narrowed) if index is not None else None
        pool = list(index.items(entries)) if index is not None and entries is not None else None
        source: Iterable[Item] = self._snapshot() if pool is None else pool
        if among is not None:
            source = [i for i in source if i.id in among]
        gone = getattr(_asker, "gone", None)
        rests = getattr(_asker, "rests", None)
        if gone is None and rests is None:
            items = [i for i in source if selected(i)]
        else:  # an asker who may let go (:func:`asked_by`), work that stands back
            items = []
            for at, i in enumerate(source):
                if at % _ASKER_LOOK == 0:
                    if gone is not None and gone():
                        raise Abandoned
                    if rests is not None:
                        rests()
                if selected(i):
                    items.append(i)
        if said and not include_excluded:
            _still_asked()
            # The words of a work are those of all its copies: Vermeer's
            # "The Little Street" has "uliczka" in the Rijksmuseum's copy's
            # keywords and in the title of one on Commons, while another
            # copy stands for it (Mateusz 2026-11-09).
            plain = rules.model_copy(update={"query": ""})
            works = self.works()
            have = {i.id for i in items}
            if index is None:
                worded: Iterable[Item] = self._snapshot()
            else:
                entries = set().union(*(index.with_words("", [forms]) for forms in said))
                worded = index.items(entries)
            # Works with a copy that has a word: all their copies' words
            # together have them all.
            near = {
                g
                for i in worded
                if (g := works.group_index(i.id)) is not None and len(works.groups[g]) > 1
            }
            groups = [
                g for g in near if says_in(" ".join(folded_text(c) for c in works.groups[g]), said)
            ]
            for g in groups:
                for copy in works.groups[g]:
                    if copy.id in have or copy.id in spare or copy.id in left_out:
                        continue
                    if copy.look is not None or copy.id in hidden.ids:
                        continue
                    if against(copy, place, rules.terms):
                        continue
                    stored = self.get(copy.id)
                    if (
                        stored is not None
                        and own_hides is not None
                        and stored.excluded != (stored.id in own_hides)
                    ):
                        stored = stored.model_copy(update={"excluded": stored.id in own_hides})
                    if stored is not None and matches(
                        stored, plain, listed, hearts, "", None, titled, polish
                    ):
                        items.append(stored)
                        have.add(stored.id)
        if not include_excluded:
            _still_asked()
            # Copies the owner kept of one work: the best of those asked for
            # stands for them.
            items = self.works().once(items, rests)
        if count_only:
            return items
        if sort == "relevance":
            return sorted(items, key=relevance(rules))
        if sort == "good":
            rank = relevance(rules) if _searches(rules) else None
            # How well a work fits what was asked still comes before how
            # good it is: by the artist asked for, where the words are, tagged
            # (not whether the title is just the words, or the words whole:
            # Szukaj's "Trafność" only, 2026-11-18).
            fits = (lambda item: _fits_first(rank(item))) if rank is not None else None
            return good_first(items, seed, rules.model_dump_json(), fits, rests)
        return sort_items(items, sort, seed)

    def save_places(self) -> None:
        """Keep what was learnt of the museums (:mod:`.places`)."""
        self.set_state(PLACES_STATE, known_places().state())
        self._places_kept = None  # their keys and names may have changed

    def places(self) -> list[PlaceCount]:
        """The places of the catalogue's works, the one with most first:
        how many works each has and a work to show for it (the one shown
        most, a favourite first). Kept while the library is the same, for
        ``PLACES_KEPT`` seconds at most (names learnt meanwhile), and
        ``PLACES_FRESH`` seconds whatever comes in: going
        through every work took the Muzeum panel a while (Mateusz
        2026-11-08: "Lista dosyć długo się wczytuje")."""
        kept = self._places_kept
        if kept is not None:
            age = time.monotonic() - kept[1]
            # Works the background adds meanwhile change little of it.
            if age < PLACES_FRESH or (kept[0] == self._version and age < PLACES_KEPT):
                return kept[2]
        version = self._version
        found = self._count_places()
        self._places_kept = (version, time.monotonic(), found)
        return found

    def _count_places(self) -> list[PlaceCount]:
        places = known_places()
        counts: Counter[str] = Counter()
        names: dict[str, Counter[str]] = {}
        best: dict[str, Item] = {}
        hidden = self.hidden()
        for item in self._snapshot():
            if item.excluded or item.look is not None or item in hidden:
                continue
            key = item.held_at
            if not key:
                continue
            counts[key] += 1
            names.setdefault(key, Counter())[item._held_by()] += 1
            if item.source == "europeana" and item.credit:
                places.provides(key, item.credit)  # asked for by that name
            had = best.get(key)
            if had is None or _shown_more(item, had):
                best[key] = item
        out: list[PlaceCount] = []
        for key, count in counts.most_common():
            place = places.place(key)
            out.append(
                PlaceCount(
                    key=key,
                    name=place.name if place else names[key].most_common(1)[0][0],
                    city=place.city if place else "",
                    count=count,
                    item_id=best[key].id,
                    source=place.source if place else "",
                )
            )
        return out

    # -- playlists ----------------------------------------------------------

    def _playlist_of(self, playlist_id: int, data: str) -> Playlist:
        playlist = Playlist.model_validate_json(data).model_copy(update={"id": playlist_id})
        if '"owner"' not in data:
            # From before there were people: the owner's, and shared
            # (Mateusz, 2026-10-31), but "Historia przesłanych".
            mine_only = playlist_id == self.get_state(SENT_KEY, None)
            playlist = playlist.model_copy(update={"owner": OWNER_ID, "shared": not mine_only})
        return playlist

    def playlists(self, user: str | None = None) -> list[Playlist]:
        """All playlists, or those ``user`` sees (theirs and shared ones).
        Never "Kolekcja prywatna" as the frame plays it (:meth:`own_works`):
        only :meth:`playlist` finds that one."""
        with self._db() as db:
            rows = db.execute("SELECT id, data FROM playlists ORDER BY id").fetchall()
        found = [self._playlist_of(pid, data) for pid, data in rows]
        found = [p for p in found if not p.own_works]
        return found if user is None else [p for p in found if p.visible_to(user)]

    def own_works(self) -> Playlist:
        """The owner's own works as a playlist for the frame ("Prezentuj na
        ramce" on "Kolekcja prywatna"), made the first time it is asked."""
        with self._db() as db:
            rows = db.execute("SELECT id, data FROM playlists ORDER BY id").fetchall()
        for pid, data in rows:
            found = self._playlist_of(pid, data)
            if found.own_works:
                return found
        rules = PlaylistRules(kinds=[ItemKind.OWN], sources=["upload"])
        made = Playlist(
            name="Kolekcja prywatna",
            rules=rules,
            owner=OWNER_ID,
            own_works=True,
            sort=PlaylistSort(key="added", reverse=True),
        )
        return self.save_playlist(made)

    def arranged_playlists(self, user: str) -> list[Playlist]:
        """The playlists ``user`` sees, in the order they put the cards in
        Playlisty; their own "Ulubione" first and the rest as made until they
        move one. Ones made or shared since come after the arranged ones."""
        found = self.playlists(user)
        default = sorted(found, key=lambda p: not (p.is_favorites and p.owner == user))
        order = self.get_state(f"{ORDER_KEY}:{user}", None)
        if not order:
            return default
        place = {pid: n for n, pid in enumerate(order)}
        return sorted(default, key=lambda p: place.get(p.id or 0, len(place)))

    def arrange_playlists(self, user: str, ids: list[int]) -> None:
        """Remember ``user``'s order of the cards (ids they don't see dropped;
        ``OWN_WORKS_CARD`` kept)."""
        seen = {p.id for p in self.playlists(user)} | {OWN_WORKS_CARD}
        order = list(dict.fromkeys(i for i in ids if i in seen))
        self.set_state(f"{ORDER_KEY}:{user}", order)

    def playlist_order(self, user: str) -> list[int]:
        """``user``'s order of the cards as they last put them, "Kolekcja
        prywatna" (``OWN_WORKS_CARD``) among them once it was moved."""
        return list(self.get_state(f"{ORDER_KEY}:{user}", None) or [])

    def playlist(self, playlist_id: int) -> Playlist | None:
        with self._db() as db:
            row = db.execute("SELECT data FROM playlists WHERE id = ?", (playlist_id,)).fetchone()
        if row is None:
            return None
        return self._playlist_of(playlist_id, row[0])

    def save_playlist(self, playlist: Playlist) -> Playlist:
        stamp = now_iso()
        playlist = playlist.model_copy(
            update={"updated_at": stamp, "created_at": playlist.created_at or stamp}
        )
        with self._db() as db:
            if playlist.id is None:
                cur = db.execute(
                    "INSERT INTO playlists (data) VALUES (?)",
                    (playlist.model_dump_json(exclude={"id"}),),
                )
                playlist = playlist.model_copy(update={"id": cur.lastrowid})
            else:
                db.execute(
                    "UPDATE playlists SET data = ? WHERE id = ?",
                    (playlist.model_dump_json(exclude={"id"}), playlist.id),
                )
        self._playlists_version += 1
        return playlist

    def delete_playlist(self, playlist_id: int) -> bool:
        with self._db() as db:
            cur = db.execute("DELETE FROM playlists WHERE id = ?", (playlist_id,))
        self._playlists_version += 1
        with self._lock:
            gone = self._counted.pop(playlist_id, None)
        if gone is not None:
            self._keep_counts()
        return cur.rowcount > 0

    def listed(self, user: str | None = None) -> set[str]:
        """The works on ``user``'s own playlists but "Ulubione" (which has
        its own term), smart ones that ask for these themselves left out."""
        user = user or viewer_id()
        ids: set[str] = set()
        for playlist in self.playlists():
            if playlist.owner != user:
                continue
            smart = playlist.kind == PlaylistKind.SMART
            if playlist.is_favorites or (smart and MINE_PLAYLISTS in playlist.rules.terms):
                continue
            ids.update(i.id for i in self.playlist_items(playlist))
        return ids

    def playlist_items(self, playlist: Playlist, sort: SortKey | None = None) -> list[Item]:
        """The playlist's works in its own order (:attr:`Playlist.order`,
        the app's and the frame's), or by ``sort`` when one is asked; an
        album's photos as they are kept (the player orders them)."""
        if playlist.kind != PlaylistKind.SMART:
            all_items = self._snapshot_by_id()
            # Album photos taken out, and hidden works.
            skip = set(playlist.rules.exclude_ids) | self.hidden().ids
            items = dedupe(
                [all_items[i] for i in playlist.item_ids if i in all_items and i not in skip]
            )
            if playlist.kind == PlaylistKind.ALBUM:
                return items
            if sort is not None:
                return sort_items(items, sort)
            # Each work where its first copy was added (:func:`dedupe`): its
            # "when added" to this playlist (Mateusz 2026-11-16: "na
            # playlistach ręcznych liczmy datę dodania do nich").
            added = [i.id for i in items]
            if self.sent_history(playlist):
                added.reverse()  # each one sent goes first
            return ordered(items, self.order_of(playlist), self.long_side, added)
        stamp = self._stamp()
        items = dedupe(self.query(playlist.rules, sort=sort or "recent", user=playlist.owner)[1])
        if sort is None:
            liked_at = self.liked_at(playlist.owner) if of_hearts(playlist) else None
            items = ordered(items, playlist.order, self.long_side, liked_at=liked_at)
        if sort is not None or playlist.sort is None:
            # Works fetched for it last, unless its owner chose an order.
            items = fetched_last(items, playlist)
        self._keep_count(playlist, stamp, items)
        return items

    def playlist_summary(self, playlist: Playlist) -> PlaylistSummary:
        assert playlist.id is not None
        counted = self._counts(playlist)
        return PlaylistSummary(
            id=playlist.id,
            name=playlist.name,
            description=playlist.description,
            kind=playlist.kind,
            rules=playlist.rules,
            item_count=counted.total,
            cover_item_ids=counted.cover,
            cover_colors=counted.colors,
            album=playlist.album,
            album_sync=self.album_sync(playlist.id),
            theme=playlist.theme,
            owner=playlist.owner,
            shared=playlist.shared,
            mine=playlist.owner == viewer_id(),
            limit=playlist.limit,
            grows=playlist.grows,
            own_works=playlist.own_works,
            sort=None if playlist.kind == PlaylistKind.ALBUM else self.order_of(playlist),
        )

    def sent_history(self, playlist: Playlist) -> bool:
        """Whether it is its owner's "Historia przesłanych", which keeps
        each photo sent first (``Player.remember_sent``)."""
        return playlist.id is not None and playlist.id == self.get_state(sent_key(playlist.owner))

    def order_of(self, playlist: Playlist) -> PlaylistSort:
        """:attr:`Playlist.order`, but "Historia przesłanych" is the latest
        sent first until its owner chooses (as it always was shown)."""
        if playlist.sort is None and self.sent_history(playlist):
            return PlaylistSort(key="added")
        return playlist.order

    def _stamp(self) -> tuple[int, int, int]:
        return (self._version, self._playlists_version, self._hearts_version)

    def stamp(self) -> tuple[int, int, int]:
        """Changes with any change of the library: items, playlists, hearts."""
        return self._stamp()

    def catalogue_stamp(self) -> tuple[int, int]:
        """Changes when works join or leave the catalogue (or are hidden),
        and with someone's hearts; not when a work is shown or described:
        what is worked out from the catalogue as a whole stays valid."""
        return (self._catalogue_version, self._hearts_version)

    def _counts(self, playlist: Playlist) -> _Counted:
        """The playlist's count and cover: a smart one's as last worked out
        while nothing changed since; with :attr:`counts_may_lag`, also after
        the catalogue changed (counted afresh when the playlist is opened,
        and every night: :meth:`recount`)."""
        if playlist.kind != PlaylistKind.SMART or playlist.id is None:
            items = self.playlist_items(playlist)
            return _Counted("", self._stamp(), len(items), *_cover(items))
        stamp = self._stamp()
        with self._lock:
            kept = self._counted.get(playlist.id)
        if kept is not None and kept.key == playlist.model_dump_json():
            if kept.stamp == stamp:
                return kept
            if self.counts_may_lag and (not _personal(playlist) or kept.stamp[1:] == stamp[1:]):
                return kept
        self.playlist_items(playlist)  # counts it
        with self._lock:
            return self._counted[playlist.id]

    def _keep_count(
        self, playlist: Playlist, stamp: tuple[int, int, int], items: list[Item]
    ) -> None:
        """A smart playlist's works as just found: its count and cover for
        Playlisty."""
        if playlist.id is None:
            return
        counted = _Counted(playlist.model_dump_json(), stamp, len(items), *_cover(items))
        with self._lock:
            before = self._counted.get(playlist.id)
            self._counted[playlist.id] = counted
        if before is None or before[:1] + before[2:] != counted[:1] + counted[2:]:
            self._keep_counts()

    def _keep_counts(self) -> None:
        """The counts as they are now, for the next start (written by a thread)."""
        with self._lock:
            kept = {
                str(playlist_id): {
                    "key": c.key,
                    "total": c.total,
                    "cover": c.cover,
                    "colors": [SWATCH.dump_python(swatch) for swatch in c.colors],
                }
                for playlist_id, c in self._counted.items()
            }
        self.keep_state(COUNTS_STATE, kept)

    def restore_counts(self) -> int:
        """The smart playlists' counts and covers from before the restart,
        shown as such while :attr:`counts_may_lag` (until each is counted
        afresh, once a minute after the start, :meth:`recount`). One made of
        hearts or playlists stands until those change, as before. How many."""
        try:
            kept = self.get_state(COUNTS_STATE) or {}
            stamp = (-1, self._playlists_version, self._hearts_version)
            restored = {
                int(playlist_id): _Counted(
                    str(c["key"]),
                    stamp,
                    int(c["total"]),
                    [str(i) for i in c["cover"]],
                    [SWATCH.validate_python(swatch) for swatch in c["colors"]],
                )
                for playlist_id, c in kept.items()
            }
        except (ValueError, TypeError, KeyError, AttributeError):
            log.warning("playlists' counts from before the restart not read", exc_info=True)
            return 0
        with self._lock:
            for playlist_id, counted in restored.items():
                self._counted.setdefault(playlist_id, counted)
        return len(restored)

    def recount(self) -> None:
        """Every smart playlist counted afresh where the library changed
        since (the night's task, and once after a start)."""
        for playlist in self.playlists():
            if playlist.kind != PlaylistKind.SMART or playlist.id is None:
                continue
            with self._lock:
                kept = self._counted.get(playlist.id)
            if kept is None or kept.stamp != self._stamp():
                self.playlist_items(playlist)

    def album_sync(self, playlist_id: int) -> AlbumSync | None:
        data = self.get_state(f"album_sync:{playlist_id}")
        return AlbumSync.model_validate(data) if data else None

    def set_album_sync(self, playlist_id: int, sync: AlbumSync | None) -> None:
        key = f"album_sync:{playlist_id}"
        if sync is None:
            self.delete_state(key)
        else:
            self.set_state(key, sync.model_dump(mode="json"))

    # -- key/value state ----------------------------------------------------

    def _kv_rows(self) -> dict[str, str]:
        """The key/value table as kept in memory: read without the library's
        lock, so that the frame's question on the event loop never waits for
        a long write elsewhere (6 s after a start, 2026-11-05)."""
        kv = self._kv
        if kv is None:
            with self._db() as db:
                rows = db.execute("SELECT key, value FROM kv").fetchall()
            kv = self._kv = dict(rows)
        return kv

    def get_state(self, key: str, default: Any = None) -> Any:
        text = self.state_text(key)
        return default if text is None else json.loads(text)

    def state_text(self, key: str) -> str | None:
        """The state under ``key`` as it is written (JSON), None when there
        is none: for a reader that keeps what it made of it and only asks
        whether it changed."""
        text = self._pending.get(key)
        if text is None:
            text = self._kv_rows().get(key)
        return text

    def set_state(self, key: str, value: Any) -> None:
        text = json.dumps(value)
        with self._pending_lock:
            self._pending.pop(key, None)
        with self._db() as db:
            db.execute("INSERT OR REPLACE INTO kv (key, value) VALUES (?, ?)", (key, text))
            self._kv_rows()[key] = text

    def keep_state(self, key: str, value: Any) -> None:
        """:meth:`set_state` for the event loop: read back at once, written to
        disk a moment later by a thread. The frame's question once waited 78 s
        for the library's lock to write when it was last heard from, and with
        it every answer of the server (Szukaj's thumbnails, 2026-11-09)."""
        text = json.dumps(value)
        with self._pending_lock:
            self._pending[key] = text
            if self._writer is None:
                self._writer = threading.Thread(
                    target=self._write_kept_ever, name="state-writer", daemon=True
                )
                self._writer.start()
        self._pending_due.set()

    def _write_kept_ever(self) -> None:
        while True:
            self._pending_due.wait()
            self._pending_due.clear()
            try:
                self.write_kept()
            except Exception:
                log.exception("state: kept state not written, tried again with the next")

    def write_kept(self) -> None:
        """What :meth:`keep_state` kept, written to disk now."""
        if not self._pending:
            return
        with self._db() as db:
            # Taken again with the library's lock held: a set_state since
            # (no longer pending) is not written over with an older value.
            with self._pending_lock:
                pending = dict(self._pending)
            db.executemany("INSERT OR REPLACE INTO kv (key, value) VALUES (?, ?)", pending.items())
            self._kv_rows().update(pending)
        with self._pending_lock:
            for key, text in pending.items():
                if self._pending.get(key) == text:
                    del self._pending[key]

    def delete_state(self, key: str) -> None:
        with self._pending_lock:
            self._pending.pop(key, None)
        with self._db() as db:
            db.execute("DELETE FROM kv WHERE key = ?", (key,))
            self._kv_rows().pop(key, None)

    def sent_photo_ids(self) -> set[str]:
        """Photos sent once that were shown or queued: those in anyone's
        "Historia przesłanych"."""
        ids: set[str] = set()
        with self._db() as db:
            rows = db.execute(
                "SELECT value FROM kv WHERE key = ? OR key LIKE ?", (SENT_KEY, f"{SENT_KEY}:%")
            ).fetchall()
        for (value,) in rows:
            playlist = self.playlist(json.loads(value))
            if playlist is not None:
                ids.update(playlist.item_ids)
        return ids

    # -- notes from a language model (ai) -----------------------------------

    def note(self, item_id: str, kind: str) -> Note | None:
        """One item's note of ``kind``. From the kept notes of that kind
        when they are in memory (:meth:`notes`), without the disk and its
        lock: a card's Polish text asked this on the event loop while a
        batch of writes held the connection, and with it stood every answer
        of the server (seven of the fifteen stalls in the NAS's log of
        2026-11-23…30). Its own copy, the data as a read of the disk gives
        it (what JSON makes of it), so nothing the caller does to it shows
        in the kept one."""
        with self._notes_lock:
            kept = self._notes.get(kind)
            found = kept.get(item_id) if kept is not None else None
        if kept is not None:
            if found is None:
                return None
            data = json.loads(json.dumps(found.data, ensure_ascii=False))
            return found.model_copy(update={"data": data})
        with self._db() as db:
            row = db.execute(
                f"SELECT {_NOTE_COLUMNS} FROM ai_notes WHERE item_id = ? AND kind = ?",
                (item_id, kind),
            ).fetchone()
        return None if row is None else _note(row)

    def polish_titles(self) -> dict[str, tuple[str, str]]:
        """The works' Polish titles (their ``pl_text`` notes), as written
        and folded, by id: read again after :data:`POLISH_TITLES_FRESH`
        seconds, in a thread of its own while the ones read before are
        given (each work's summary asks for them, some on the event loop:
        a read of every note there held the whole server 51 s after a
        start, 2026-11-28). Only the first read is waited for, once."""
        kept = self._polish_titles
        if kept is not None:
            if time.monotonic() - kept[0] >= POLISH_TITLES_FRESH:
                self._polish_titles_later()
            return kept[1]
        with self._polish_titles_lock:
            kept = self._polish_titles
            if kept is not None:
                return kept[1]
            return self._read_polish_titles()

    def _polish_titles_later(self) -> None:
        with self._polish_titles_lock:
            if self._polish_titles_reading:
                return
            self._polish_titles_reading = True

        def read() -> None:
            try:
                self._read_polish_titles()
            except Exception:
                log.exception("library: the Polish titles not read again")
            finally:
                self._polish_titles_reading = False

        threading.Thread(target=read, name="polish-titles", daemon=True).start()

    def _read_polish_titles(self) -> dict[str, tuple[str, str]]:
        titles: dict[str, tuple[str, str]] = {}
        for item_id, note in self.notes(PL_TEXT).items():
            title = " ".join(str(note.data.get("title") or "").split())
            if title:
                titles[item_id] = (title, phrase_fold(title))
        self._polish_titles = (time.monotonic(), titles)
        return titles

    def titled_ids(self, titled: list[list[str]]) -> frozenset[str]:
        """The works whose Polish title has the title asked (:func:`titled_as`)."""
        return frozenset(
            i for i, (_, folded) in self.polish_titles().items() if says_in(folded, titled)
        )

    def _titles(self, rests: Callable[[], None] | None = None) -> list[tuple[str, str, str, str]]:
        """The catalogue's titles for the suggestions (:meth:`TermIndex.titles`):
        each work once, by its title and by its Polish one (of any copy),
        as (folded, as written, artist, the id of the copy that stands for it).
        ``rests``: called as it goes when nobody waits for them."""
        works = self.works()
        hidden = self.hidden()
        shown = [
            i
            for i in resting(self._snapshot(), rests)
            if not i.excluded
            and i.look is None
            and i.kind != ItemKind.PHOTO
            and i not in hidden
            and i.title.strip()
        ]
        polish = self.polish_titles()
        out: list[tuple[str, str, str, str]] = []
        for item in resting(works.once(shown, rests), rests):
            group = works.group_index(item.id)
            copies = works.groups[group] if group is not None else [item]
            out.append((folded_fields(item)[1], item.title, item.artist, item.id))
            written = next((polish[c.id] for c in copies if c.id in polish), None)
            if written is not None and written[1] != out[-1][0]:
                out.append((written[1], written[0], item.artist, item.id))
        return out

    def notes(self, kind: str) -> dict[str, Note]:
        """Every note of one kind, by item (a copy: kept in memory after the
        first read, as :meth:`save_note` and :meth:`delete_notes` change it).

        The first read goes through :meth:`_reader`, without ``_db_lock``:
        notes saved or forgotten meanwhile are laid over what it read."""
        with self._notes_lock:
            kept = self._notes.get(kind)
            if kept is not None:
                return dict(kept)
            changed: dict[str, Note | None] = {}
            self._notes_reading.setdefault(kind, []).append(changed)
            epoch = self._notes_epoch
        try:
            with self._reader() as db:
                rows = db.execute(
                    f"SELECT {_NOTE_COLUMNS} FROM ai_notes WHERE kind = ?", (kind,)
                ).fetchall()
                read = {row[0]: _note(row) for row in rows}
        finally:
            with self._notes_lock:
                reading = self._notes_reading.get(kind, [])
                if changed in reading:
                    reading.remove(changed)
                if not reading:
                    self._notes_reading.pop(kind, None)
        with self._notes_lock:
            if _ALL_NOTES in changed:  # all forgotten meanwhile
                read = {}
            for item_id, note in changed.items():
                if item_id == _ALL_NOTES:
                    continue
                if note is None:
                    read.pop(item_id, None)
                else:
                    read[item_id] = note
            if self._notes_epoch == epoch:
                kept = self._notes.setdefault(kind, read)
                return dict(kept)
            return dict(read)

    @contextmanager
    def _reader(self) -> Iterator[sqlite3.Connection]:
        """The connection for long reads (:meth:`notes`), one at a time,
        each in a transaction of its own (one snapshot of the disk). Inside
        a write of this thread's (:meth:`batch`), the first connection: the
        second would not see what that write has not committed yet."""
        mine = self._db_lock.acquire(blocking=False)  # free, or this thread's
        try:
            inside = mine and self._depth > 0
            if inside or self._conn is None:
                # A write of this thread's, or the tables not made yet.
                with self._db() as db:
                    if inside:
                        yield db
                        return
        finally:
            if mine:
                self._db_lock.release()
        with self._reader_lock:
            if self._reader_conn is None:
                conn = sqlite3.connect(self.path, timeout=30, check_same_thread=False)
                conn.execute("PRAGMA query_only=1")
                self._reader_conn = conn
                weakref.finalize(self, conn.close)
            conn = self._reader_conn
            conn.execute("BEGIN")
            try:
                yield conn
            finally:
                conn.rollback()

    def _note_changed(self, kind: str, item_id: str, note: Note | None) -> None:
        """A note saved (``note``) or forgotten (None) in the kept notes and
        in the reads under way (with ``_notes_lock``)."""
        if (kept := self._notes.get(kind)) is not None:
            if note is None:
                kept.pop(item_id, None)
            else:
                kept[item_id] = note
        for changed in self._notes_reading.get(kind, []):
            changed[item_id] = note

    def save_note(self, note: Note) -> Note:
        if not note.created_at:
            note = note.model_copy(update={"created_at": now_iso()})
        with self._db() as db:
            db.execute(
                f"INSERT OR REPLACE INTO ai_notes ({_NOTE_COLUMNS}) VALUES (?, ?, ?, ?, ?, ?, ?)",
                (
                    note.item_id,
                    note.kind,
                    note.model,
                    note.prompt_version,
                    note.source_hash,
                    json.dumps(note.data, ensure_ascii=False),
                    note.created_at,
                ),
            )
            with self._notes_lock:
                self._note_changed(note.kind, note.item_id, note)
        self.notes_version += 1
        return note

    def delete_notes(self, kind: str, item_id: str | None = None) -> int:
        """Forget notes of one kind (of one item, or all of them)."""
        with self._db() as db:
            if item_id is None:
                cur = db.execute("DELETE FROM ai_notes WHERE kind = ?", (kind,))
            else:
                cur = db.execute(
                    "DELETE FROM ai_notes WHERE kind = ? AND item_id = ?", (kind, item_id)
                )
            with self._notes_lock:
                if item_id is None:
                    self._notes.pop(kind, None)
                    for changed in self._notes_reading.get(kind, []):
                        changed.clear()
                        changed[_ALL_NOTES] = None  # what was read is gone
                else:
                    self._note_changed(kind, item_id, None)
        self.notes_version += 1
        return cur.rowcount

    # -- history ------------------------------------------------------------

    def record_shown(self, item_id: str, reason: str = "") -> None:
        stamp = now_iso()
        with self._db() as db:
            db.execute(
                "INSERT INTO history (item_id, shown_at, reason) VALUES (?, ?, ?)",
                (item_id, stamp, reason),
            )
        item = self.get(item_id)
        if item is not None:
            self.update(item_id, last_shown_at=stamp, show_count=item.show_count + 1)

    def last_shown(self, item_ids: list[str]) -> dict[str, tuple[str, str]]:
        """When each of ``item_ids`` last went on the frame, and why."""
        if not item_ids:
            return {}
        marks = ",".join("?" * len(item_ids))
        with self._db() as db:
            rows = db.execute(
                f"SELECT item_id, shown_at, reason FROM history WHERE id IN "
                f"(SELECT MAX(id) FROM history WHERE item_id IN ({marks}) GROUP BY item_id)",
                item_ids,
            ).fetchall()
        return {i: (s, r) for i, s, r in rows}

    def history(self, limit: int = 50) -> list[dict[str, str]]:
        with self._db() as db:
            rows = db.execute(
                "SELECT item_id, shown_at, reason FROM history ORDER BY id DESC LIMIT ?", (limit,)
            ).fetchall()
        return [{"item_id": i, "shown_at": s, "reason": r} for i, s, r in rows]


#: Works the playlist editor's museum search keeps just before the
#: playlist is saved still count as fetched for it.
FETCHED_BEFORE = timedelta(hours=1)


def fetched_last(items: list[Item], playlist: Playlist) -> list[Item]:
    """A smart playlist's works with those that joined the library since it
    was made (fetched from the museums for it, or found later) at the end,
    each part in the order given (Mateusz 2026-11-09: "dzieła dociągane z
    muzeów dawaj na koniec playlist")."""
    if not playlist.created_at:
        return items
    try:
        made = datetime.fromisoformat(playlist.created_at)
    except ValueError:
        return items
    since = (made - FETCHED_BEFORE).astimezone(UTC).isoformat(timespec="seconds")
    before = [i for i in items if not i.added_at or i.added_at < since]
    if len(before) == len(items):
        return items
    taken = {i.id for i in before}
    return before + [i for i in items if i.id not in taken]
