"""„Namaluj” (Mateusz 2026-12-15): a photo from the phone's roll or an
iCloud album painted by Google's model after a work of the catalogue.

The photo stays what it is: the painting is a version of it, as "Korekta
barw" is one of a work (variant A, 16:57 UTC), shown in its place with the
palette's mark and kept among the owner's copies
(:meth:`Sharper.bring`, ``SharperCopy.painted``); "Wersje" on the card
switches between the photo and every painting of it (``Item.paintings``).
The photo as it came is kept among the owner's copies before it is first
painted (``Item.painted_photo``): one sent from the phone has no other.

Always "swobodnie", with no choice (16:56 UTC). Until 19.12, two questions: The text
model (``gemini.TEXT``) first wrote how the work is
made, never what it shows (``BRIEF``, kept per work, a fraction of a
cent); Nano Banana 2.1 then painted the photo with the photo, the work and
those words, at 2K in the photo's shape (about 0.06 USD,
some 20 s). Tried on 15.12: 7 of 7 painted, far nearer the work's manner
than the photo and the work alone; a Vermeer once added people, hence the
rule against it. On 16.12 ("Sam efekt - musimy jeszcze popracować …
Poćwicz na kilku portretach i zdjęciach") 8 portraits and a beach at
sunset, painted twice: a close detail of the work went with it
(``detail``), and words that a face stays the person's and is made as
the rest, that it is a real work and no digital illustration, and that the
photo's light stays (a sunset had become a day). No painting at night,
in batches (16:57 UTC). Its cost is the image model's, under its day's
limit (``gemini_daily_limit_usd``). His own four photos the same evening:
flat manners (a Lautrec poster) made a caricature of him, bald and
cartoon-like, hence the words on proportions. 17.12 ("»Namaluj« nie może
odbiegać tak bardzo od zdjęcia"): his kayak by Hokusai had gained a dog
and lost its colours. The prompt asks the same picture now, traced
(layout, what is there, the colours of things, the light), with only the
making changed; tried on five photos by NB 2.1 and NB 3, the latter
staying a filtered photograph.

19.12 ("Jest bardzo maszynowo. Brakuje planu, pomysłu i zamysłu … Tak
jakby malował go malarz. Widząc i czując."): the photo is no longer traced.
A painter's plan comes first (``PLAN``): the artist's own way of painting in words
written by hand (``CARDS``; the text model's ``BRIEF`` for an
artist without one), thought by Claude (Opus, some 0.05–0.10 USD; 19.12
14:55 UTC: "Myślenie w Claude a nie Gemini"; tried by Gemini 3.1 Pro),
three ideas for the picture and the strongest
chosen, told to the owner in Polish (``Painting.idea``, under "Wersje"),
and the image model's words; the picture may be recomposed, its clutter
left out, its place simplified, but nothing is added and the people stay
themselves ("Odejmowanie jest ok", "postacie muszą być podobniejsze"):
the plan finds their heads and each goes to the image model as a close-up
of its own (``faces``). Nano Banana 2.1, one version ("Google 2.1. Bez
2 wersji."). Tried on 19 of his photos with 15 artists, 2–3 rounds.

Taken back the same evening (1.145.622 "wygląda jak Ai i to takich niskich
lotów"; 18:32 UTC: "zacznij od początku … Każdy Model obrazu ma dostać:
zdjęcie, dzieło i prompt mówiący o namalowaniu tego co na zdjęciu w sposób
w jaki namalowane jest dzieło"): no plan, no cards, no faces, no brief.
The image model gets the photo, the work and one sentence (:data:`PROMPT`),
in the photo's shape. Tried blind on five of his photos by Ideogram 4.6,
Nano Banana 2.1 and Seedream 5.5; he chose Nano Banana 2.1 ("Chyba B"),
the plans' cropping gone ("Zostawmy więcej z oryginału zdjęcia").

The sheet's suggestions (:meth:`Paintings.styles`): nine styles, always
the same, each by one work (:data:`MANNERS`; 16.12 22:42 UTC), in place of
the photo's look-alikes and three other styles a day (15.12–16.12).
"""

from __future__ import annotations

import io
import logging
import math
import threading
from dataclasses import dataclass, field
from datetime import UTC, datetime

from PIL import Image

from .ai.gemini import MODEL, NotDrawn, Painter
from .imaging.layout import load_image
from .library import Item, ItemKind
from .library.images import ImageCache
from .library.models import Painting, PlaylistRules
from .library.repo import Library
from .sharper import Sharper

log = logging.getLogger(__name__)

#: The spending's kind for both questions (Konfiguracja's costs).
KIND = "paint"
#: Photos that can be painted: the phone's roll and iCloud albums.
SOURCES = ("upload", "icloud")
#: The long side the photo and the work are sent in.
SENT = 1536
#: The size painted (Google's words).
SIZE = "2K"
#: The shapes Google paints in (width:height).
ASPECTS = ("1:1", "2:3", "3:2", "3:4", "4:3", "4:5", "5:4", "9:16", "16:9", "21:9")
#: About what one painting costs.
USD = 0.06
#: All the image model is told (19.12 18:32 UTC), with the photo and the work.
#: 18:42: "w pocałunku one nie wyglądają jak zdjęcie. A u nas - tak.": the
#: faces and hands are said to be painted as the work's are.
PROMPT = (
    "Paint what is in image 1 (a photograph) in exactly the way image 2 is painted: {who}. "
    "A real painting on canvas: the faces and hands are painted with the same brush, paint "
    "and simplification as the faces in image 2, recognisably the same people but not "
    "photographic."
)


@dataclass(frozen=True)
class Manner:
    """One of the sheet's nine styles: its Polish name, its artist and the
    work that shows it best, by words of its title in the museums' tongues
    (another of the artist's works where the catalogue has not that one,
    of the technique in ``made`` where one is given)."""

    name: str
    artist: str
    titles: tuple[str, ...]
    made: tuple[str, ...] = ()
    #: Where its tile is looked at closer, as fractions of the square
    #: thumbnail (16.12: "Wszystkie ikony znacznie powiększony kadr").
    focus: tuple[float, float] = (0.5, 0.5)


#: A painting in oil, as the museums write it.
OIL = ("oil", "olej")

#: The nine styles, always the same and in this order (Mateusz 2026-12-16
#: 22:42 UTC: "Zamiast propozycji pasuje do zdjęcia i inne style pokaż 9
#: stałych propozycji odmiennych i charakterystycznych"; the nine of his
#: sketch chosen 22:48, each tried on his own portrait).
MANNERS: tuple[Manner, ...] = (
    Manner("Światłocień", "Rembrandt", ("self-portrait", "autoportret"), OIL, (0.5, 0.3)),
    Manner(
        "Impresjonizm",
        "Claude Monet",
        ("cliff walk", "spacer po klifie", "promenade sur la falaise", "pourville"),
        OIL,
    ),
    Manner("Gęsty pędzel", "Vincent van Gogh", ("self-portrait", "autoportret"), OIL, (0.5, 0.4)),
    Manner("Puentylizm", "Georges Seurat", ("grande jatte",), OIL, (0.5, 0.6)),
    # The painted Scream, not its lithograph (16.12: his tile was black and white).
    Manner(
        "Ekspresjonizm",
        "Edvard Munch",
        ("scream", "krzyk", "skrik"),
        ("tempera", "oil", "olej", "pastel", "crayon", "kredk"),
        (0.5, 0.55),
    ),
    Manner("Złoto i ornament", "Gustav Klimt", ("kiss", "pocałunek", "kuss"), (), (0.55, 0.3)),
    Manner(
        "Drzeworyt japoński",
        "Katsushika Hokusai",
        ("great wave", "wielka fala", "kanagawa"),
        ("woodblock", "woodcut", "drzeworyt"),
        (0.35, 0.35),
    ),
    Manner(
        "Plakat",
        "Henri de Toulouse-Lautrec",
        ("divan japonais",),
        ("lithograph", "poster", "litograf", "plakat"),
        (0.55, 0.3),
    ),
    Manner(
        "Rycina",
        "Albrecht Dürer",
        ("adam and eve", "adam i ewa", "adam und eva"),
        ("engraving", "miedzioryt", "rycina"),
        (0.5, 0.4),
    ),
)


class NotPainted(Exception):
    """The photo cannot be painted (``code``: "not_photo", "no_picture",
    "refused" when Google will not paint after the work, "failed")."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code


@dataclass
class Styles:
    """The sheet's suggestions: works like the photo, works of other
    manners and those manners' names."""

    alike: list[Item]
    other: list[Item]
    manners: list[str]
    focus: list[tuple[float, float]] = field(default_factory=list)


def _now() -> str:
    return datetime.now(UTC).isoformat(timespec="seconds")


def aspect(width: int, height: int) -> str:
    """The shape of :data:`ASPECTS` nearest ``width`` × ``height``."""
    ratio = math.log(max(width, 1) / max(height, 1))

    def off(a: str) -> float:
        w, h = a.split(":")
        return abs(math.log(int(w) / int(h)) - ratio)

    return min(ASPECTS, key=off)


def who(work: Item) -> str:
    """The work as the model is told of it: its artist, title, date and
    technique, as far as they are known."""
    parts = [p for p in (work.artist, work.title, work.date_text, work.medium) if p]
    return ", ".join(parts) or "a work of art"


def _sent(img: Image.Image) -> Image.Image:
    small = img.convert("RGB")
    small.thumbnail((SENT, SENT), Image.Resampling.LANCZOS)
    return small


def _jpeg(img: Image.Image) -> bytes:
    out = io.BytesIO()
    img.convert("RGB").save(out, "JPEG", quality=95)
    return out.getvalue()


def paintable(item: Item) -> bool:
    """Whether "Namaluj" is offered for ``item``: a photo from the phone
    or an iCloud album."""
    return item.kind == ItemKind.PHOTO and item.source in SOURCES


class Paintings:
    """Paints photos after works and switches their versions."""

    def __init__(
        self,
        library: Library,
        images: ImageCache,
        sharper: Sharper,
        painter: Painter,
        *,
        ahead: bool = False,
    ) -> None:
        #: Whether the sheet's opening has the styles' pictures fetched
        #: behind it (:meth:`_ready`), so a tap
        #: waits only for the painting (Mateusz 2026-12-18: "Ekran »maluje«
        #: po wybraniu też wisi długo bez sensu").
        self.ahead = ahead
        self._readying: set[str] = set()
        self.library = library
        self.images = images
        self.sharper = sharper
        self.painter = painter
        #: Each style's work once found (:meth:`_work`).
        self._found: dict[str, str] = {}
        self._locks: dict[str, threading.Lock] = {}
        self._guard = threading.Lock()

    def enabled(self) -> bool:
        """Whether there is Google's key to paint with."""
        return self.painter.enabled()

    def _lock(self, item_id: str) -> threading.Lock:
        with self._guard:
            return self._locks.setdefault(item_id, threading.Lock())

    # -- painting ---------------------------------------------------------------------

    def photo(self, item: Item) -> Image.Image:
        """The photo as it came: kept among the owner's copies before it is
        first painted (``Item.painted_photo``), read from there after."""
        stored = self.library.get(item.id) or item
        if stored.painted_photo:
            try:
                return self.images.owned_picture(stored.painted_photo)
            except OSError as err:
                log.warning("kept photo of %s missing: %s", item.id, err)
        if stored.sharper is not None and stored.sharper.painted:
            raise NotPainted("no_picture", "the photo as it came is not kept")
        picture = load_image(self.images.ensure_image(stored, urgent=True))
        url, _ = self.images.keep_owned(stored, _jpeg(picture))
        self.library.update(item.id, painted_photo=url)
        return picture

    def paint(self, item: Item, work: Item) -> Item:
        """``item`` (a photo) painted after ``work`` and shown so; the
        photo as kept. Raises :class:`NotPainted`, :class:`AiUnavailable`
        (no key, the day's limit), httpx's and OSError (pictures)."""
        if not paintable(item):
            raise NotPainted("not_photo", f"{item.id} is not a photo from the phone or iCloud")
        self.painter.check_budget()
        with self._lock(item.id):
            photo = self.photo(item)
            reference = load_image(self.images.ensure_image(work, urgent=True))
            shape = aspect(*photo.size)
            try:
                img, usd = self.painter.paint(
                    KIND,
                    PROMPT.format(who=who(work)),
                    [_sent(photo), _sent(reference)],
                    SIZE,
                    aspect=shape,
                )
            except NotDrawn as err:
                # Google's own word (``image_recitation``, a safety one):
                # it will not paint this photo after this work.
                code = "refused" if err.code else "failed"
                log.info("Namaluj %s after %s not painted: %s %s", item.id, work.id, err.code, err)
                raise NotPainted(code, str(err)) from err
            usd = round(usd, 4)
            origin = f"Namalowane według: {work.artist or work.title}"
            updated = self.sharper.bring(item, _jpeg(img), origin, painted=work.id)
            assert updated.sharper is not None
            painting = Painting(
                url=updated.sharper.url,
                after=work.id,
                title=work.title,
                artist=work.artist,
                at=_now(),
                usd=usd,
                width=img.width,
                height=img.height,
            )
            stored = self.library.get(item.id) or updated
            kept = [*stored.paintings, painting]
            updated = self.library.update(item.id, paintings=kept) or updated
        log.info("Namaluj %s after %s (%s, %s): %.4f USD", item.id, work.id, MODEL, shape, usd)
        return updated

    # -- versions ---------------------------------------------------------------------

    def show(self, item: Item, url: str) -> Item:
        """The version ``url`` (one of ``Item.paintings``) shown in place
        of the photo; "" the photo as it came. Raises KeyError for a
        painting the photo does not have."""
        with self._lock(item.id):
            stored = self.library.get(item.id) or item
            shown = stored.sharper.url if stored.sharper is not None else ""
            if url == shown:
                return stored
            if not url:
                return self.sharper.keep_own(stored)
            painting = next((p for p in stored.paintings if p.url == url), None)
            if painting is None:
                raise KeyError(url)
            if not stored.painted_photo:
                self.photo(stored)  # the photo kept before it gives way
            origin = f"Namalowane według: {painting.artist or painting.title}"
            return self.sharper.show_owned(stored, url, origin, painted=painting.after)

    def drop(self, item: Item, url: str) -> Item:
        """The painting ``url`` deleted: the photo shown when it was.
        Raises KeyError for a painting the photo does not have."""
        with self._lock(item.id):
            stored = self.library.get(item.id) or item
            if not any(p.url == url for p in stored.paintings):
                raise KeyError(url)
            if stored.sharper is not None and stored.sharper.url == url:
                stored = self.sharper.keep_own(stored)
            kept = [p for p in stored.paintings if p.url != url]
            stored = self.library.update(item.id, paintings=kept) or stored
            self.images.drop_owned(url)
            return stored

    # -- the sheet's suggestions ------------------------------------------------------

    def styles(self, item: Item) -> Styles:
        """The nine styles' works (:data:`MANNERS`), each where the
        catalogue has one; ``item`` is the photo, which none of them is."""
        works: list[Item] = []
        names: list[str] = []
        focus: list[tuple[float, float]] = []
        for manner in MANNERS:
            work = self._work(manner)
            if work is None or work.id == item.id:
                continue
            works.append(work)
            names.append(manner.name)
            focus.append(manner.focus)
        if self.ahead:
            self._ready(works)
        return Styles(alike=[], other=works, manners=names, focus=focus)

    def _ready(self, works: list[Item]) -> None:
        """Each style's picture at hand, behind the sheet, once per work
        this run."""
        new = [w for w in works if w.id not in self._readying]
        if not new:
            return
        self._readying.update(w.id for w in new)

        def run() -> None:
            for work in new:
                try:
                    self.images.ensure_image(work, urgent=True)
                except Exception as err:  # a later tap asks again
                    self._readying.discard(work.id)
                    log.info("Namaluj: picture of %s not fetched ahead: %s", work.id, err)

        threading.Thread(target=run, name="namaluj ahead", daemon=True).start()

    def _work(self, manner: Manner) -> Item | None:
        """The work that shows ``manner``: its own by title, else the
        artist's best of its technique. Found once and kept while it is in
        the catalogue."""
        kept = self._found.get(manner.name)
        if kept is not None:
            work = self.library.get(kept)
            if work is not None:
                return work
        _, works = self.library.query(
            PlaylistRules(artists=[manner.artist], kinds=[ItemKind.ARTWORK]),
            sort="good",
            limit=400,
        )

        def made(work: Item) -> bool:
            medium = work.medium.lower()
            return not manner.made or any(word in medium for word in manner.made)

        titled = [w for w in works if any(t in w.title.lower() for t in manner.titles)]
        # The technique before the title: a lithograph of the Scream is no
        # Munch in colour.
        pick = next((w for w in titled if made(w)), None)
        pick = pick or next((w for w in works if made(w)), None) or next(iter(titled), None)
        if pick is not None:
            self._found[manner.name] = pick.id
        return pick
