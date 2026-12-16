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
cartoon-like, hence the words on proportions.

The sheet's suggestions (:meth:`Paintings.styles`): three works that look
like the photo (``PlaylistRules.like``, by style) and three of other,
characteristic manners (:data:`MANNERS`; 16:56 UTC: "Zamiast ulubionych
pokazuj 3 różne, charakterystyczne style"), other ones each day.
"""

from __future__ import annotations

import io
import logging
import math
import random
import threading
from dataclasses import dataclass
from datetime import UTC, datetime

from PIL import Image

from . import local
from .ai.gemini import MODEL, TEXT, NotDrawn, Painter
from .imaging.layout import load_image
from .library import Item, ItemKind
from .library.images import ImageCache
from .library.models import Note, Painting, PlaylistRules
from .library.repo import Library
from .looks import Looks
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
    "Image 1 is a photograph. Image 2 is the style reference: {who}. Image 3 is a close "
    "detail of image 2 at full size, to show its marks and surface.\n"
    "Repaint the photograph as a new, original work by the same hand, in exactly the "
    "manner of image 2.\n"
    "The manner to apply: {brief}\n"
    "How to translate the photograph:\n"
    "- The result must look like a real, physical work made with this artist's own "
    "materials and tools, photographed flat: never a digital illustration, vector art, a "
    "cartoon, or a filter laid over a photograph.\n"
    "- Every surface is built from this artist's own marks, at the size they have in image "
    "3 relative to the whole picture. Nothing photographic may remain: no lens blur or "
    "bokeh, no sensor noise, no smooth digital gradients, no fine photographic texture.\n"
    "- Faces and people: each person stays recognisably themselves (the same face shape, "
    "eyes, nose, mouth, expression, age, skin tone and hair), as this artist would have "
    "painted them from life, with the head, features and hair in the photograph's own "
    "proportions (no caricature, nothing enlarged or made cuter); and a face is made in "
    "exactly the same technique as the rest, "
    "never smoother, sharper or more photographic than it.\n"
    "- Keep the photograph's light: its time of day, where the light comes from and its "
    "mood (a sunset stays a sunset). Paint that light with the reference's palette, colour "
    "harmony and way of modelling light and shadow.\n"
    "- Keep the photograph's composition, framing, horizon, subjects and poses; simplify "
    "small details exactly as this artist would.\n"
    "- Do not add or remove any people, animals or objects: exactly what the photograph "
    "shows, no more and no less.\n"
    "- Images 2 and 3 are only a guide to style: copy none of their objects, figures, faces "
    "or motifs.\n"
    "- Show the work as freshly made: no ageing, no craquelure, no yellowed varnish, no "
    "damage.\n"
    "- The result is the work's surface alone, edge to edge: no frame, wall, border, text, "
    "seal or signature."
)


@dataclass(frozen=True)
class Manner:
    """A characteristic manner the sheet offers beside the photo's
    look-alikes: its Polish name, the artists whose works show it best and,
    where the manner is a technique, words one of which the work's
    technique must have (a Turner in oil is no watercolour)."""

    name: str
    artists: tuple[str, ...]
    made: tuple[str, ...] = ()


#: A painting in oil, as the museums write it.
OIL = ("oil", "olej")
#: The manners offered, one of each family a day (:meth:`Paintings.styles`;
#: Mateusz 2026-12-16 18:25 UTC: "inne style - brakuje zróżnicowania"): the
#: brush and its colour, line and flat colour, light and dark. Three of one
#: family looked alike (a Hiroshige, a pastel portrait and a Turner of
#: 16.12 all soft and muted); one of each never does.
FAMILIES: tuple[tuple[Manner, ...], ...] = (
    (
        Manner("Impresjonizm", ("Monet", "Sisley", "Pissarro"), OIL),
        Manner("Van Gogh", ("van Gogh",), OIL),
        Manner("Puentylizm", ("Seurat", "Signac", "Cross", "Rysselberghe"), OIL),
        Manner("Fowizm", ("Matisse", "Derain", "Vlaminck"), OIL),
        Manner("Ekspresjonizm", ("Munch", "Kirchner", "Marc", "Nolde"), OIL),
    ),
    (
        Manner(
            "Drzeworyt japoński",
            ("Hokusai", "Hiroshige", "Utamaro"),
            ("woodblock", "woodcut", "drzeworyt"),
        ),
        Manner(
            "Plakat",
            ("Toulouse-Lautrec", "Mucha", "Chéret"),
            ("lithograph", "poster", "litograf", "plakat"),
        ),
        Manner("Złoto Klimta", ("Klimt",), (*OIL, "gold", "złot")),
        Manner("Abstrakcja", ("Kandinsky", "Malevich", "Mondrian", "Delaunay", "Klee")),
        Manner("Gauguin", ("Gauguin",), OIL),
    ),
    (
        Manner("Światłocień", ("Rembrandt", "Caravaggio", "La Tour"), OIL),
        Manner(
            "Akwarela", ("Turner", "Homer", "Sargent"), ("watercolor", "watercolour", "akwarel")
        ),
        Manner("Holenderskie wnętrze", ("Vermeer", "de Hooch"), OIL),
        Manner(
            "Rysunek",
            ("Dürer", "Leonardo", "Rembrandt"),
            ("pen", "chalk", "drawing", "rysun", "piórk", "kred"),
        ),
        Manner("Romantyzm", ("Friedrich", "Turner", "Delacroix"), OIL),
    ),
)
MANNERS = tuple(m for family in FAMILIES for m in family)
#: How many look-alikes and manners the sheet shows.
OFFERED = 3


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
        self, library: Library, images: ImageCache, sharper: Sharper, painter: Painter
    ) -> None:
        self.library = library
        self.images = images
        self.sharper = sharper
        self.painter = painter
        #: Numbers of a photo for its look-alikes (``Looks.photo``), set by
        #: the service.
        self.looks: Looks | None = None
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
            photo = self.photo(item)
            manner = self.brief(work)
            reference = load_image(self.images.ensure_image(work, urgent=True))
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

    def styles(self, item: Item, seed: int | None = None) -> Styles:
        """Three works that look like the photo, by style, and three of
        other manners (:data:`MANNERS`), other ones each day (``seed``: the
        day's by default). A look-alike that cannot be had now (no numbers
        for the photo, Google's key) is left out."""
        alike: list[Item] = []
        try:
            # A photo has no numbers of its own in the catalogue's index:
            # they are made of its picture, as "Szukaj zdjęciem" does.
            like = item.id
            if self.looks is not None:
                picture = self.photo(item)
                like = self.looks.photo(_jpeg(picture), picture)
            _, found = self.library.query(
                PlaylistRules(like=like, like_by="style", kinds=[ItemKind.ARTWORK]),
                sort="relevance",
                limit=OFFERED * 6,
            )
        except Exception as err:  # the sheet goes on with the manners alone
            log.info("works like %s for Namaluj: %s", item.id, err)
            found = []
        artists: set[str] = set()
        for work in found:
            if work.id == item.id or work.kind != ItemKind.ARTWORK:
                continue
            if work.artist and work.artist in artists:
                continue
            artists.add(work.artist)
            alike.append(work)
            if len(alike) == OFFERED:
                break
        day = seed if seed is not None else local.today().toordinal()
        draw = random.Random(day)
        other: list[Item] = []
        names: list[str] = []
        taken = {w.id for w in alike}
        for family in FAMILIES:
            manners = list(family)
            draw.shuffle(manners)
            for manner in manners:
                pick = self._characteristic(manner, day, taken)
                if pick is None:
                    continue
                taken.add(pick.id)
                other.append(pick)
                names.append(manner.name)
                break
        return Styles(alike=alike, other=other, manners=names)

    def _characteristic(self, manner: Manner, day: int, taken: set[str]) -> Item | None:
        """A work of ``manner`` that shows it: by its artists, of its
        technique where it has one, the day's among the best."""
        _, works = self.library.query(
            PlaylistRules(artists=list(manner.artists), kinds=[ItemKind.ARTWORK]),
            sort="good",
            seed=day,
            limit=40,
            proposing=True,
        )
        for work in works:
            if work.id in taken:
                continue
            made = work.medium.lower()
            if manner.made and not any(word in made for word in manner.made):
                continue
            return work
        return None
