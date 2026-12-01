"""Polish words typed in Szukaj, translated for the museums abroad.

Most museums search their own catalogue in English (Paris Musées in
French), so "gitara" finds nothing there and "guitar" a lot. What the
library already knows is used first: the Polish names of the app's styles
and subjects, and the model's keywords of described works (each Polish tag
beside its English one). Anything else is asked of Haiku once and
remembered; without a key, or with the owner's switch off, only what the
library knows is translated. The app translates on the phone first
(Apple's Translation, Mateusz 2026-11-20: "wdrażamy, bo warto.
Przyspieszy."): what it sends (:meth:`SearchWords.taught`) is remembered as
an answer, and Haiku is asked only of what the phone could not translate.
The Polish museums get the words as typed, or, typed in another language
(a title the app's hint gave in English, "The Storks"), in Polish ("Bociany").
"""

from __future__ import annotations

import logging
import threading
import time
from collections import Counter, OrderedDict
from collections.abc import Callable
from concurrent.futures import Future, ThreadPoolExecutor
from concurrent.futures import TimeoutError as FutureTimeout
from typing import TYPE_CHECKING, Any

from ..library.resting import resting
from ..library.vocabulary import TERMS, fold
from ..library.wording import Wording
from ..night import give_way
from .client import HAIKU, request
from .keywords import KIND as KEYWORDS
from .keywords import MAX_TAGS, _clean

if TYPE_CHECKING:
    from ..library import Library
    from .client import Claude
    from .config import AiConfigStore

log = logging.getLogger(__name__)

KIND = "search_words"
STATE_KEY = "search_words"
#: Answers kept (in the library's state, so a restart asks nothing again).
REMEMBERED = 2000
#: Longer texts are not translated: a pasted title, not words.
MAX_CHARS = 80
#: How often the library's words are gathered again, at most (seconds).
LOCAL_EVERY = 600.0

SYSTEM = """\
You translate what someone typed into the search box of a Polish art app, \
for museums' collection search engines.

The text is usually one or a few Polish words for what a picture shows \
("gitara", "stara kobieta", "zimowy pejzaż", "martwa natura z kwiatami"). \
It may also be an artist's name, a title, words already in English or another \
language, or a word still being typed.

Answer:
- polish: true when the text has Polish words to translate; false when it is \
only a name, already English, another language, or not a word.
- english: the text as an English museum catalogue would word it: plain lower \
case words, nouns in the singular ("guitar", "old woman", "winter landscape", \
"still life with flowers"). Names of people stay as they are; places as \
English writes them ("Wenecja" -> "Venice"). No quotes, no added words, no \
alternatives.
- french: the same for a French catalogue ("guitare", "vieille femme").

- polish_words: when polish is false, the text as a Polish museum catalogue \
would word it, for a title or words in another language ("The Storks" -> \
"Bociany", "The Night Watch" -> "Straż nocna", "guitar" -> "gitara"). A \
painting's title as it is known in Polish. Names of people stay as they are. \
When polish is true, or the text is only a name, repeat the text unchanged.

When polish is false, english and french repeat the text unchanged.
"""

SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "polish": {"type": "boolean"},
        "english": {"type": "string"},
        "french": {"type": "string"},
        "polish_words": {"type": "string"},
    },
    "required": ["polish", "english", "french", "polish_words"],
    "additionalProperties": False,
}


def _key(text: str) -> str:
    return fold(" ".join(text.split()))


def _remembered(text: str, known: dict[str, str]) -> Wording:
    return Wording(text, known.get("en", ""), known.get("fr", ""), known.get("pl", ""))


def _answered(known: dict[str, str] | None) -> bool:
    """Whether a remembered answer still serves: before 1.145.233 words in
    another language were remembered as nothing ({}), without their Polish
    (asked again once)."""
    return known is not None and bool(known)


def _vocabulary() -> dict[str, str]:
    """The Polish names of the app's styles, subjects and techniques, with
    the English word museums are asked ("Wnętrza", "wnętrza" -> "interior")."""
    words: dict[str, str] = {}
    for term in TERMS:
        if not term.query:
            continue
        for name in (term.name, term.name.split(" i ")[0]):
            words.setdefault(fold(name), term.query)
    return words


def _keyword_pairs(
    notes: dict[str, Any], rests: Callable[[], None] | None = None
) -> dict[str, str]:
    """Each Polish keyword of the described works with its English one
    (the model writes them in the same order), the commonest if several.

    The pairs are counted as written first and each one folded once: two
    million pairs of 200 000 works are some tens of thousands of different
    ones, and with every one of them folded three times a gathering took
    7.3 s where it takes 1.5 (half a minute on the NAS, beside the search
    that asked for it: the first by a word after a start 15.7 s,
    2026-12-01). ``rests``: called now and then by a gathering nobody waits
    for (``library.resting``)."""
    written: dict[tuple[str, str], int] = {}
    for note in resting(notes.values(), rests):
        pl = _clean(note.data.get("tags_pl"), MAX_TAGS)
        en = _clean(note.data.get("tags_en"), MAX_TAGS)
        if len(pl) != len(en):  # one list lost a word: the pairs would slip
            continue
        for pair in zip(pl, en, strict=True):
            written[pair] = written.get(pair, 0) + 1
    # In the order they were first met: of two English words as common, the
    # one met first stays the answer.
    votes: dict[str, Counter[str]] = {}
    for (polish, english), times in written.items():
        word = fold(polish)
        if word != fold(english):
            votes.setdefault(word, Counter())[english] += times
    return {word: counts.most_common(1)[0][0] for word, counts in votes.items()}


#: The app's own words, before the library's keywords are first gathered.
_VOCABULARY = _vocabulary()


class SearchWords:
    def __init__(self, library: Library, claude: Claude, config: AiConfigStore) -> None:
        self.library = library
        self.claude = claude
        self.config = config
        self._lock = threading.Lock()
        self._asking: dict[str, Future[Wording | None]] = {}
        self._pool = ThreadPoolExecutor(2, thread_name_prefix="search-words")
        self._known: OrderedDict[str, dict[str, str]] = OrderedDict(
            library.get_state(STATE_KEY, {}) or {}
        )
        self._local: dict[str, str] = {}
        self._local_at = -LOCAL_EVERY
        self._local_version = -1
        #: One gathering of the library's words at a time: who comes during
        #: it waits for its words rather than taking none.
        self._gathering = threading.Lock()
        #: A gathering asked for in the background (:meth:`known`).
        self._regather: Future[Any] | None = None

    def wording(self, text: str, wait: float = 5.0) -> Wording:
        """``text`` for each museum's language. The model's answer is waited
        for at most ``wait`` seconds; one that comes later serves the next
        search."""
        text = " ".join(text.split())
        key = _key(text)
        if not key or len(text) > MAX_CHARS or any(c in text for c in '"=&:'):
            return Wording(text)
        with self._lock:
            known = self._known.get(key)
        if known is not None and _answered(known):
            return _remembered(text, known)
        local = self._from_library(key)
        if local:
            return Wording(text, en=local)
        if not self.config.enabled(KIND):
            return Wording(text)
        future = self._ask(text, key)
        try:
            return future.result(timeout=wait) or Wording(text)
        except FutureTimeout:
            log.info("translating %r took longer than %.1f s: as typed for now", text, wait)
            return Wording(text)
        except Exception:
            return Wording(text)

    def now(self, text: str) -> Wording:
        """:meth:`wording` without the model: what is known of ``text`` now
        (remembered, the phone's, the library's own words). Szukaj's
        suggestions answer from the NAS at once, and the phone translates
        what is typed (Mateusz 2026-11-25: "Tłumaczenie - po co Claude
        skoro tłumaczymy na iPhone?"): the model only where the phone gave
        nothing, when the search itself asks (:meth:`wording`)."""
        text = " ".join(text.split())
        key = _key(text)
        if not key or len(text) > MAX_CHARS or any(c in text for c in '"=&:'):
            return Wording(text)
        with self._lock:
            known = self._known.get(key)
        if known is not None and _answered(known):
            return _remembered(text, known)
        local = self._from_library(key)
        if local:
            return Wording(text, en=local)
        return Wording(text)

    def known(self, text: str) -> tuple[str, ...]:
        """The English and French of ``text`` known already (its Polish,
        when typed in another language): remembered answers and the
        library's words as last gathered, nothing asked (the catalogue's
        search asks this for every query)."""
        key = _key(text)
        if not key:
            return ()
        with self._lock:
            known = self._known.get(key)
            local = self._local
            gathered = self._local_at >= 0
        if known is not None:
            return tuple(
                w for w in (known.get("en", ""), known.get("fr", ""), known.get("pl", "")) if w
            )
        if not gathered:
            # Gathered first by a search's translation (:meth:`wording`)
            # until 1.145.103: the counts worked out after a start had
            # "słoneczniki" untranslated, 9 of a playlist's 19 works in
            # Playlisty (Mateusz 2026-11-13).
            local = self._words()
        else:
            self._words_later()
        words = local or _VOCABULARY
        if key in words:
            return (words[key],)
        parts = key.split()
        if len(parts) > 1 and all(p in words for p in parts):
            return (" ".join(words[p] for p in parts),)
        return ()

    def taught(self, text: str, english: str, french: str = "") -> bool:
        """The phone's translation of Polish words (Apple's Translation, on
        the phone): remembered as Haiku's answer would be, so the search
        that follows asks nothing. Kept only when nothing is known of the
        words yet and the phone did translate them: words it gave back as
        they were (a name, English, a word half typed) are left to Haiku,
        which also tells a title's Polish ("The Storks": "Bociany")."""
        text = " ".join(text.split())
        key = _key(text)
        english = " ".join(english.split())
        french = " ".join(french.split())
        if not key or len(text) > MAX_CHARS or any(c in text for c in '"=&:'):
            return False
        if not english or len(english) > 2 * MAX_CHARS or fold(english) == key:
            return False
        if fold(french) == key or len(french) > 2 * MAX_CHARS:
            french = ""
        with self._lock:
            if _answered(self._known.get(key)):
                return False
        if self._from_library(key):
            return False
        found = {"en": english, "by": "phone"}
        if french:
            found["fr"] = french
        self._remember(key, found)
        log.info("search words %r -> %s (the phone)", text, found)
        return True

    # -- what the library knows ---------------------------------------------

    def _from_library(self, key: str) -> str:
        """The English of ``key`` from the library's own words: the whole
        text, or every word of it; "" when something is not known."""
        with self._lock:
            gathered = self._local_at >= 0
            words = self._local
        if gathered:
            # Gathered again behind (some seconds on the NAS, under the
            # lock): a translation or the phone's words never wait for it
            # (POST /api/search/words 4-5 s, 2026-11-25).
            self._words_later()
        else:
            words = self._words()
        if key in words:
            return words[key]
        parts = key.split()
        if len(parts) > 1 and all(p in words for p in parts):
            return " ".join(words[p] for p in parts)
        return ""

    def gather(self) -> None:
        """The library's words gathered now when they never were: by the
        server's start, so that the first search by a word does not wait
        for them (``web.app.after_start``)."""
        self._words()

    def _words(self, rests: Callable[[], None] | None = None) -> dict[str, str]:
        """The library's words, gathered again when they may be stale."""
        with self._gathering:
            return self._library_words(rests)

    def _words_later(self) -> None:
        """The library's words gathered again in the background when they
        may be stale: the catalogue's search never waits for it, and the
        gathering stands back for the app's questions as it goes (it is
        asked for by a search, and went on beside it and the next ones)."""
        with self._lock:
            stale = time.monotonic() - self._local_at >= LOCAL_EVERY
            busy = self._regather is not None and not self._regather.done()
            if not stale or busy or self.library.notes_version == self._local_version:
                return
            self._regather = self._pool.submit(self._words, give_way)

    def _library_words(self, rests: Callable[[], None] | None = None) -> dict[str, str]:
        now = time.monotonic()
        version = self.library.notes_version
        with self._lock:
            fresh = now - self._local_at < LOCAL_EVERY
            if self._local_at >= 0 and (fresh or version == self._local_version):
                return self._local
            self._local_at = now
            self._local_version = version
        try:
            pairs = _keyword_pairs(self.library.notes(KEYWORDS), rests)
        except Exception:
            log.exception("reading the library's keywords failed")
            pairs = {}
        words = {**pairs, **_vocabulary()}
        with self._lock:
            self._local = words
        return words

    # -- the model ----------------------------------------------------------

    def _ask(self, text: str, key: str) -> Future[Wording | None]:
        """The model's answer for ``text``, asked once however many
        museums wait for it."""
        with self._lock:
            known = self._known.get(key)
            if known is not None and _answered(known):  # answered since the caller looked
                done: Future[Wording | None] = Future()
                done.set_result(_remembered(text, known))
                return done
            future = self._asking.get(key)
            if future is None:
                future = self._asking[key] = self._pool.submit(self._translate, text, key)
        return future

    def _translate(self, text: str, key: str) -> Wording | None:
        try:
            return self._answer(text, key)
        except Exception as err:
            log.warning("translating %r failed: %s", text, err)
            return None
        finally:  # after the answer is remembered: no second question
            with self._lock:
                self._asking.pop(key, None)

    def _answer(self, text: str, key: str) -> Wording | None:
        params = request(
            model=HAIKU,
            system=SYSTEM,
            content=[{"type": "text", "text": text}],
            schema=SCHEMA,
            max_tokens=600,
        )
        data = self.claude.ask(KIND, params).data
        if not data:
            return None
        english = " ".join(str(data.get("english") or "").split())
        french = " ".join(str(data.get("french") or "").split())
        polish = " ".join(str(data.get("polish_words") or "").split())
        found = {"en": english, "fr": french} if data.get("polish") else {}
        # The same words back: nothing to translate (names, English).
        if fold(english) == key and fold(french) == key:
            found = {}
        if not data.get("polish") and polish and fold(polish) != key:
            found["pl"] = polish
        # Remembered as answered, also when there is nothing to translate.
        self._remember(key, found or {"pl": ""})
        log.info("search words %r -> %s", text, found or "as typed")
        return _remembered(text, found)

    def _remember(self, key: str, found: dict[str, str]) -> None:
        with self._lock:
            self._known[key] = found
            self._known.move_to_end(key)
            while len(self._known) > REMEMBERED:
                self._known.popitem(last=False)
            saved = dict(self._known)
        self.library.set_state(STATE_KEY, saved)
