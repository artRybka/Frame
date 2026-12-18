"""„Namaluj” (Mateusz 2026-12-15): a photo from the phone's roll or an
iCloud album painted by Google's model after a work of the catalogue.

The photo stays what it is: the painting is a version of it, as "Korekta
barw" is one of a work (variant A, 16:57 UTC), shown in its place with the
palette's mark and kept among the owner's copies
(:meth:`Sharper.bring`, ``SharperCopy.painted``); "Wersje" on the card
switches between the photo and every painting of it (``Item.paintings``).
The photo as it came is kept among the owner's copies before it is first
painted (``Item.painted_photo``): one sent from the phone has no other.

Always "swobodnie", with no choice (16:56 UTC): two questions. The text
model (:data:`~frame_server.ai.gemini.TEXT`) first writes how the work is
made, never what it shows (:data:`BRIEF`, kept per work, a fraction of a
cent); Nano Banana 2.1 then paints the photo with the photo, the work and
those words (:data:`PROMPT`), at 2K in the photo's shape (about 0.06 USD,
some 20 s). Tried on 15.12: 7 of 7 painted, far nearer the work's manner
than the photo and the work alone; a Vermeer once added people, hence the
rule against it. On 16.12 ("Sam efekt - musimy jeszcze popracować …
Poćwicz na kilku portretach i zdjęciach") 8 portraits and a beach at
sunset, painted twice: a close detail of the work went with it
(:func:`detail`), and words that a face stays the person's and is made as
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

The sheet's suggestions (:meth:`Paintings.styles`): nine styles, always
the same, each by one work (:data:`MANNERS`; 16.12 22:42 UTC), in place of
the photo's look-alikes and three other styles a day (15.12–16.12).
"""

from __future__ import annotations

import io
import logging
import math
import threading
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from datetime import UTC, datetime

from PIL import Image

from .ai.client import AiUnavailable
from .ai.gemini import MODEL, TEXT, NotDrawn, Painter
from .imaging.layout import load_image
from .library import Item, ItemKind
from .library.images import ImageCache
from .library.models import Note, Painting, PlaylistRules
from .library.repo import Library
from .sharper import Sharper

log = logging.getLogger(__name__)

#: The spending's kind for both questions (Konfiguracja's costs).
KIND = "paint"
#: The note a work's manner is kept in (``Note.kind``) and its version: a
#: new wording of :data:`BRIEF` asks every work again.
BRIEF_KIND = "paint_brief"
BRIEF_VERSION = "1"
#: Photos that can be painted: the phone's roll and iCloud albums.
SOURCES = ("upload", "icloud")
#: The long side the photo and the work are sent in.
SENT = 1536
#: The size painted (Google's words).
SIZE = "2K"
#: The shapes Google paints in (width:height).
ASPECTS = ("1:1", "2:3", "3:2", "3:4", "4:3", "4:5", "5:4", "9:16", "16:9", "21:9")
#: About what one painting costs, for the sheet's button (15.12: 0.058).
USD = 0.06

BRIEF = (
    "This is {who}. Write a style brief a painter could follow to repaint a completely "
    "different photograph so that it looks made by the same hand. Describe only the "
    "visual manner, never the subject. Cover in short phrases: medium and support (and "
    "how the support shows); mark-making (stroke size relative to the picture, shape, "
    "direction, thickness, blending or not); drawing and edges (outlines? lost and found "
    "edges?); palette (name the actual dominant hues and the accent colours) and colour "
    "harmony; value structure and how light and shadow are painted; how much detail is "
    "simplified; surface texture and finish (varnish, craquelure, paper grain). At most "
    "110 words, one paragraph, no title, no names of works."
)

PROMPT = (
    "Image 1 is a photograph. Image 2 is a work by {who}; image 3 is a close detail of it, "
    "at full size, showing its marks and surface.\n"
    "Make image 1 look as if this artist had made it, in the technique of images 2 and 3, "
    "while it stays the same picture: someone who knows the photograph must recognise every "
    "part of it at once.\n"
    "The technique to use: {brief}\n"
    "What must stay exactly as in the photograph:\n"
    "- The framing and the layout: every person, animal, object, tree, building, boat, horizon "
    "and edge in the same place, at the same size, in the same shape and pose. Trace the "
    "photograph's drawing; do not recompose, move, enlarge, crop or tidy anything.\n"
    "- What is there: nothing added (no extra people, animals, boats, birds, plants, objects "
    "or patterns) and nothing left out.\n"
    "- The colours of things: a red kayak stays red, green leaves stay green, a person's "
    "clothes and hair keep their colours. Only nudge the colours towards the artist's "
    "palette; never repaint a thing in another colour.\n"
    "- The light: the time of day, where the light comes from, the bright and the dark "
    "areas.\n"
    "- People: each one stays recognisably themselves, in the photograph's proportions, "
    "with no caricature.\n"
    "What changes: only how it is made. Every surface is built from this artist's own marks "
    "(brushstrokes, dots, lines, flat areas or engraved hatching, at the size they have in "
    "image 3 relative to the whole), so that it reads as a real, physical work made with "
    "this artist's materials, photographed flat: not a digital illustration, cartoon or "
    "filter, and nothing photographic left (no lens blur, bokeh or noise).\n"
    "Images 2 and 3 only show the technique: take none of their objects, figures, motifs or "
    "composition. No frame, border, text, seal or signature; no ageing or craquelure."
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


def detail(img: Image.Image) -> Image.Image:
    """A third of the work's shorter side, at full size, about its middle a
    little above (where a portrait's face is): its marks as they are, for
    the model to paint at their size (16.12: Seurat's dots went over a face
    left photographic without it)."""
    work = img.convert("RGB")
    side = max(1, min(work.size) // 3)
    x = work.width // 2 - side // 2
    y = max(0, min(work.height - side, int(work.height * 0.4) - side // 2))
    return _sent(work.crop((x, y, x + side, y + side)))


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
        #: Whether the sheet's opening has the styles' manners told and
        #: their pictures fetched behind it (:meth:`_ready`), so a tap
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

    def brief(self, work: Item) -> str:
        """How ``work`` is made, in the text model's words: kept per work
        (its picture and :data:`BRIEF_VERSION`), asked once."""
        key = work.picture_key()
        note = self.library.note(work.id, BRIEF_KIND)
        if (
            note is not None
            and note.prompt_version == BRIEF_VERSION
            and note.source_hash == key
            and note.data.get("brief")
        ):
            return str(note.data["brief"])
        picture = load_image(self.images.ensure_image(work, urgent=True))
        said, usd = self.painter.describe(KIND, BRIEF.format(who=who(work)), [_sent(picture)])
        if self.library.get(work.id) is not None:
            self.library.save_note(
                Note(
                    item_id=work.id,
                    kind=BRIEF_KIND,
                    model=TEXT,
                    prompt_version=BRIEF_VERSION,
                    source_hash=key,
                    data={"brief": said, "usd": usd},
                )
            )
        log.info("manner of %s for Namaluj (%.4f USD): %s", work.id, usd, said[:120])
        return said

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
            # The manner is told while the pictures are read: the first
            # painting after a work waits for the longer of the two only.
            with ThreadPoolExecutor(1) as pool:
                told = pool.submit(self.brief, work)
                photo = self.photo(item)
                reference = load_image(self.images.ensure_image(work, urgent=True))
                manner = told.result()
            prompt = PROMPT.format(who=who(work), brief=manner)
            shape = aspect(*photo.size)
            try:
                img, usd = self.painter.paint(
                    KIND,
                    prompt,
                    [_sent(photo), _sent(reference), detail(reference)],
                    SIZE,
                    aspect=shape,
                )
            except NotDrawn as err:
                # Google's own word (``image_recitation``, a safety one):
                # it will not paint this photo after this work.
                code = "refused" if err.code else "failed"
                log.info("Namaluj %s after %s not painted: %s %s", item.id, work.id, err.code, err)
                raise NotPainted(code, str(err)) from err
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
        """Each style's manner told and its picture at hand, behind the
        sheet, once per work this run (a kept brief costs nothing)."""
        new = [w for w in works if w.id not in self._readying]
        if not new:
            return
        self._readying.update(w.id for w in new)

        def run() -> None:
            try:
                if not self.painter.enabled():
                    raise AiUnavailable("no key")
                self.painter.check_budget()
            except AiUnavailable:  # no key or no day left: asked at the tap
                self._readying.difference_update(w.id for w in new)
                return
            for work in new:
                try:
                    self.brief(work)
                except Exception as err:  # a later tap asks again
                    self._readying.discard(work.id)
                    log.info("Namaluj: manner of %s not told ahead: %s", work.id, err)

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
