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
those words, at 2K in the photo's shape (about 0.06 USD,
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

19.12 ("Jest bardzo maszynowo. Brakuje planu, pomysłu i zamysłu … Tak
jakby malował go malarz. Widząc i czując."): the photo is no longer traced.
A painter's plan comes first (:data:`PLAN`): the artist's own way of painting in words
written by hand (:data:`CARDS`; the text model's :data:`BRIEF` for an
artist without one), thought by Claude (Opus, some 0.05–0.10 USD; 19.12
14:55 UTC: "Myślenie w Claude a nie Gemini"; tried by Gemini 3.1 Pro),
three ideas for the picture and the strongest
chosen, told to the owner in Polish (``Painting.idea``, under "Wersje"),
and the image model's words; the picture may be recomposed, its clutter
left out, its place simplified, but nothing is added and the people stay
themselves ("Odejmowanie jest ok", "postacie muszą być podobniejsze"):
the plan finds their heads and each goes to the image model as a close-up
of its own (:func:`faces`). The manner is image 2's own, the card only
the artist's in general (16:48: his van Gogh by the Tarascon road came
out a swirling pastiche of the 1887 card). Nano Banana 2.1, one version ("Google 2.1. Bez
2 wersji."). Tried on 19 of his photos with 15 artists, 2–3 rounds.

The sheet's suggestions (:meth:`Paintings.styles`): nine styles, always
the same, each by one work (:data:`MANNERS`; 16.12 22:42 UTC), in place of
the photo's look-alikes and three other styles a day (15.12–16.12).
"""

from __future__ import annotations

import io
import logging
import math
import threading
from base64 import standard_b64encode
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Any

from PIL import Image

from .ai.client import OPUS, AiUnavailable, Claude, request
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
#: About what one painting costs, the plan with it (19.12).
USD = 0.15
#: The model that thinks the painting out, and how hard.
PLANNER = OPUS
PLAN_EFFORT = "medium"
PLAN_TOKENS = 12000
#: The most faces sent as close-ups, and the margin round each head.
FACES = 4
FACE_MARGIN = 0.25
FACE_SIDE = 768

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

PLAN = """You are a painter, a great one: {who}. A client has brought you a photograph \
(image 1) and asks you for a painting of it in your own manner. Image 2 is one of your \
works, image 3 a close detail of its surface. What you know of your manner in general:
{card}

But this picture is to be painted as image 2 is painted, the very work the client chose: \
first study images 2 and 3 hard and tell yourself exactly how THIS work is made (its \
drawing, how much is flat and how much is in strokes, the size and kind of its marks, its \
palette, its light, how finished it is). Where image 2 differs from the notes above, image 2 \
wins; never fall back on a famous cliche of your manner that image 2 does not show.

Do not trace the photograph and do not filter it; the photograph is only your sitter and \
your motif, as a sketch made on the spot would be. Make the strongest picture you can, the \
kind that hangs beside your works in a museum. You are free to: change the format and \
framing, crop hard or widen, simplify or leave out clutter (bags, bottles, logos, wires, \
cars, signs, background objects), move or enlarge things, simplify the background into your \
own kind of space, change the light and the time of day, set the people in your own kind of \
pose, change the colours of things to your palette. The place stays the place it is (a \
station stays a station, a forest a forest): never move it to another, recognisable place. \
Paint the faces and hands in your manner (your marks and your colour), never as a \
photograph; likeness through the essentials: the shape of the head, the features, age, \
hair, beard, glasses, the expression, how the people hold each other.

Never add anything that is not in the photograph: no new people, animals, boats, buildings, \
objects or figures (leaving things out is fine). Keep: every person who is clearly in the \
photograph is in the painting, large enough to be known, and recognisably themselves: their \
own face shape, nose, eyes, mouth, age, skin and hair, drawn from image 1 (a friend must \
know them at once; never a generic face from image 2); what makes the photograph that \
photograph stays its heart (e.g. the striped beach chair round two people, the boat on the \
river, the embrace): you change how it is painted, not what it is of. Image 2 is only a \
sample of your hand: take nothing of its subject (no trees, fields, roads, sky, buildings, \
shadows, figures or objects of image 2: the setting is the photograph's, simplified); \
clothes keep their own colours, only tuned to your palette; do not repeat its \
composition, poses, figures or motifs (if it is your \
famous picture, the new one must be a different picture, as your other works were). No \
text, letters, signature, frame or border.

First look hard at the people: for each, note what makes them themselves (head and face \
shape, eyes, nose, mouth, brows, age, hair, beard, glasses, build, expression); these notes \
go into the prompt so the painter keeps the likeness even when the pose, the framing or the \
setting change. Then think of three different ideas for the picture (what it is about, how \
it is composed: e.g. a close double portrait, a scene in your own kind of space, a symbolic \
composition) and choose the strongest, the one most your own and most moving; a portrait \
may be recomposed (closer, another pose that fits them) as long as the people are \
unmistakably themselves.

Answer in JSON:
{{"faces": [[ymin, xmin, ymax, xmax], ...] (the box of each person's head in image 1, \
0-1000, with hair, one per person who is clearly there),
 "people": "<the likeness notes, English>",
 "ideas": ["<idea 1>", "<idea 2>", "<idea 3>"],
 "idea": "<2-3 sentences in Polish, first person, for the owner of the photograph: what \
you are painting and why>",
 "aspect": "<one of {aspects}>",
 "prompt": "<instruction for the image model, English, 220-360 words, starting \
with the exact manner of image 2 as you studied it, including the \
likeness notes for each person, concrete and visual: describe the finished painting part by \
part: format and composition, each person (where, how big, pose, how the face is painted), \
what the background becomes, palette with paint names, light, marks and surface. Say image \
1 shows the people and the motif only, images 2 and 3 the manner only. End with: a real \
physical artwork in this medium, photographed flat, not a digital illustration or photo \
filter, no text, no frame.>"}}"""

#: The plan's shape (Claude's structured answer).
PLAN_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "faces": {"type": "array", "items": {"type": "array", "items": {"type": "number"}}},
        "people": {"type": "string"},
        "ideas": {"type": "array", "items": {"type": "string"}},
        "idea": {"type": "string"},
        "aspect": {"type": "string", "enum": list(ASPECTS)},
        "prompt": {"type": "string"},
    },
    "required": ["faces", "people", "ideas", "idea", "aspect", "prompt"],
    "additionalProperties": False,
}
SYSTEM = (
    "You are a great painter thinking out a new picture from a client's photograph, in "
    "your own manner. You answer only in the JSON asked for."
)

#: Said after the plan's words when the faces go with them (:func:`faces`).
FACES_NOTE = (
    " Images 4 to {last} are close-ups of the faces in image 1: each person must be "
    "unmistakably the same person, with exactly these features and proportions (face shape, "
    "eyes, nose, mouth, brows, age, hair, beard, glasses), translated into the painter's "
    "manner, not copied as a photograph."
)
#: Said after the plan's words always.
NOTHING_ADDED = " Do not add any person, animal or object that is not in image 1."

#: How each artist painted, written by hand (19.12: the text model's brief
#: of one work said too little), by words of the artist's name as the
#: catalogue writes it. An artist not here is told by :data:`BRIEF`.
CARDS: dict[tuple[str, ...], str] = {
    ("klimt",): (
        "Golden period (1905-1909). Faces and hands: the only modelled parts, but painted, "
        "never photographic: smooth matt oil, pale porcelain skin with soft pinks and a faint "
        "green in the shadows, eyelids lowered or a calm gaze, hair as a dark flat mass with a "
        "few curls. Bodies and clothes: flattened and fused into one ornamental mantle that "
        "hides the body's volume: men in black, white and gold rectangles, women in circles, "
        "spirals and small flowers in red, violet, blue and green. Ground: raised gold and "
        "silver leaf with a dusting of tiny gold flecks; often a flowering meadow at the foot, "
        "a halo-like gold aura round the figures. Space is flat, like an icon or a mosaic; no "
        "perspective, no landscape depth, no photographic light. Square or near-square format, "
        "figures large, close together, tender. Invent the composition from the people's own "
        "pose in the photograph; never repeat The Kiss (no kneeling couple, no cliff, no kiss) "
        "unless the photograph shows that."
    ),
    ("toulouse-lautrec", "lautrec"): (
        "Colour lithograph posters and his oils on cardboard. Drawing first: a quick, nervous "
        "brush line in dark olive, Prussian blue or black, thick and thin, catching a pose and "
        "a character in a few strokes; faces in a handful of sharp lines, slightly caricatural "
        "but kind, a big flat hat or hair mass. Colour: 3 to 5 flat inks (mustard yellow, olive "
        "green, vermilion, black, a pale pink) laid in big shapes that do not fill the drawing "
        "exactly; crachis (fine spattered dots) for half-tones; much bare cream paper or brown "
        "card left showing. Composition: bold diagonals, figures cut by the edge, strong "
        "silhouettes, a big empty or flat area, Japanese-print economy; background reduced to "
        "a few lines. Loose, quick, alive, unfinished at the edges."
    ),
    ("seurat",): (
        "Pointillism. The whole surface, faces included, built of small separate round-ish "
        "dabs of pure unmixed colour, all of one size (about 1/150 of the picture's width), "
        "placed side by side so they mix in the eye: greens with orange and yellow where the "
        "sun falls, violet and ultramarine in the shade, complementary dots at every edge. "
        "Forms simplified to calm geometric silhouettes, almost frozen, in profile or front "
        "view; long horizontal cast shadows; a still, timeless Sunday afternoon light. A thin "
        "border of darker dots may frame the picture. Never add the Grande Jatte's own figures "
        "(ladies with parasols, top hats, monkeys, sailing boats) unless the photograph has "
        "them. Matte, chalky surface, no outlines, no blending."
    ),
    # His van Gogh is "The Painter on the Road to Tarascon" (19.12): the
    # card of the 1887 self-portraits ("never empty, dashes or swirls")
    # made every van Gogh an AI pastiche of Starry Night.
    ("van gogh", "gogh"): (
        "Arles, 1888. A real painter's canvas, not a pastiche of The Starry Night: no "
        "swirls, no spiral sky, no strokes filling every area. Drawing naive and a little "
        "awkward, figures stiff and simple, faces made of a few blunt patches of colour (an "
        "ochre plane, a red mouth, a green shadow), not polished likenesses. Big flat areas: a "
        "sky in one even turquoise or pale green-blue scrubbed thin so the canvas weave shows; "
        "ground in flat bands. Thick dabs only where they matter: short separate dashes and "
        "dots on the ground and the leaves; a few dark blue contour lines here and there, "
        "broken, never round every shape. Strong summer light, hard shadows as flat blue-black "
        "shapes. Palette limited and earthy round a few pure notes: chrome yellow, ochre, "
        "viridian, turquoise, red-brown, Prussian blue. Small canvas, painted quickly on the "
        "spot, unfinished in places."
    ),
    ("monet",): (
        "Impressionist plein-air oil of the 1880s. Light and air are the subject: a "
        "high-keyed palette (lead white, cobalt, cerulean, viridian, chrome yellow, rose "
        "madder), no black, coloured shadows (violet, blue). Quick broken strokes, short commas "
        "and dabs, wet into wet, different for water, foliage, sky; forms dissolve at the "
        "edges; reflections broken into horizontal strokes. Composition free and casual, often "
        "a high horizon or a sweeping diagonal, things simplified to masses of colour. Visible "
        "canvas between strokes, lively unfinished touch."
    ),
    ("rembrandt",): (
        "Late portraits. Deep warm brown-black ground; one light from the upper left falling "
        "on the face and hands, everything else sinking into shadow (chiaroscuro). Face built "
        "in thick, rough, crusty impasto of ochres, lead white and vermilion, scraped and "
        "dragged, with soft glazed shadows; eyes moist and searching; hands summary. Clothes "
        "almost lost in the dark, a few loose strokes. Background bare, earth colours only "
        "(umber, ochre, bone black). Psychological, quiet; three-quarter length or bust, "
        "figure close to us."
    ),
    ("munch",): (
        "Expressionism of the 1890s (The Scream). Emotion bends everything: long undulating "
        "bands of colour sweep through the sky, the water, the ground and even the figures, "
        "lines converge with a strong, dizzy perspective. Colour symbolic and strong: blood "
        "orange and red skies, cobalt and ultramarine, sickly greens, black. Thin, scrubbed "
        "tempera and oil on raw cardboard showing through, crayon lines, unfinished patches. "
        "Figures simplified, a lonely, anxious mood, faces still the sitters'."
    ),
    ("hokusai",): (
        "Ukiyo-e colour woodblock print (1830s). Crisp black keyblock outlines of even weight; "
        "flat areas of colour from separate blocks: Prussian blue in two or three tints, pale "
        "indigo, buff, a touch of pink; bokashi gradations in sky and water; the wood grain and "
        "paper fibre visible. Water drawn as stylised lines, curling claws of foam, patterned "
        "ripples; trees and clouds simplified to emblematic shapes. Composition bold and "
        "asymmetrical, strong diagonals and cut-off forms, a big empty sky. People drawn in a "
        "few lines."
    ),
    ("dürer", "durer"): (
        "Copper engraving (1500s). Only black lines on white paper: all tone made by hatching "
        "and cross-hatching, swelling and tapering lines following the form, dots and flicks in "
        "the lightest parts; no colour. Precise, dense, sculptural drawing of every texture "
        "(hair, fur, bark, cloth folds), a dark, densely hatched background making the figures "
        "stand out; plate mark and paper visible. Serious, monumental, Northern Renaissance."
    ),
    ("cassatt",): (
        "1890s oil. Intimate, close, everyday tenderness: people pressed together, seen from "
        "slightly above, cropped close like a Japanese print or a snapshot. Flesh modelled "
        "softly with warm pinks and cool greys, the faces most finished; clothes, patterned "
        "fabrics and background left in loose, quick, visible strokes, sometimes almost "
        "sketchy. Strong flat patterns (stripes, florals) against the soft bodies. Light even "
        "and daylit, no dramatic shadow. Unsentimental, observed, calm. No outlines."
    ),
    ("hopper",): (
        "Oil, 1920s-1950s. Stillness and solitude in modern places: stations, corridors, "
        "offices, diners. Simplified architecture in big flat planes, long straight edges, "
        "raking light that lays hard geometric shapes of sun and shadow across walls and "
        "floors. Figures quiet, simplified, a little stiff, never caricatured. Smooth matte "
        "paint with only a little brush texture; muted greens, ochres, rusty reds, cool "
        "blue-greys, one warm light. Empty space is part of the subject. Leave out clutter, "
        "signage text and crowds."
    ),
    ("modigliani",): (
        "Oil, 1915-1919. Portraits: the figure fills the canvas, elongated neck and face, long "
        "oval head, small mouth, simple almond eyes (sometimes without pupils), long nose, "
        "sloping shoulders. Calm frontal or three-quarter pose, hands resting. Warm terracotta "
        "and ochre flesh painted in thin, scumbled layers with a dark contour line; background "
        "in flat dull blues, browns or reds, a door or wall at most. Elongate, but the sitter "
        "must stay recognisable: keep their hair, glasses, beard, clothes colours."
    ),
    ("cézanne", "cezanne"): (
        "1880s oil. Nature built from patches of colour: parallel, diagonal, constructive "
        "brushstrokes laid side by side, each a small flat plane. Trees, ground and rocks as "
        "solid simplified volumes, blue contours that break and repeat. Palette of ochres, "
        "greens, slate blues, warm earth; light everywhere, no deep black. Space slightly "
        "tilted and compressed, forms made firm and geometric. Figures simple, solid, calm."
    ),
    ("gauguin",): (
        "Tahiti, 1890s oil. Flat areas of saturated, unnatural colour (pink ground, violet "
        "shadow, orange, deep green, ultramarine) bounded by dark flowing contours "
        "(cloisonnism). Figures heavy, still, monumental, simplified faces that stay the "
        "sitters'. Little modelling, no linear perspective, decorative rhythms of leaves and "
        "ground. Matte, dry paint on coarse canvas."
    ),
    ("renoir",): (
        "1880s oil. Light filtering through leaves onto people: feathery, soft, quick "
        "brushstrokes, everything glowing and slightly blurred, warm pinks and creamy whites, "
        "blue-green shade, no black. Faces soft and luminous, cheeks flushed, still the "
        "sitter. Joyful, warm, intimate."
    ),
}


def card(work: Item) -> str | None:
    """How the artist of ``work`` painted, from :data:`CARDS`; None for
    an artist without a card."""
    artist = (work.artist or "").lower()
    if not artist:
        return None
    return next((said for names, said in CARDS.items() if any(n in artist for n in names)), None)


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


@dataclass(frozen=True)
class Plan:
    """The painter's plan (:data:`PLAN`): the image model's words, the
    picture's shape, the idea told to the owner, the heads in the photo
    (fractions: left, top, right, bottom) and what it cost."""

    prompt: str
    aspect: str
    idea: str
    heads: list[tuple[float, float, float, float]]
    usd: float


def plan_of(raw: dict[str, Any] | None, usd: float, fallback: str) -> Plan:
    """The plan in the planner's answer ``raw``; ``fallback`` the shape
    where it names none of :data:`ASPECTS`. Raises ValueError for an
    answer that is no plan."""
    if not raw:
        raise ValueError("no plan")
    prompt = str(raw.get("prompt") or "").strip()
    if not prompt:
        raise ValueError("the plan has no prompt")
    shape = str(raw.get("aspect") or "").strip()
    heads: list[tuple[float, float, float, float]] = []
    for box in raw.get("faces") or []:
        try:
            top, left, bottom, right = (min(max(float(v) / 1000, 0.0), 1.0) for v in box)
        except (TypeError, ValueError):
            continue
        if right > left and bottom > top:
            heads.append((left, top, right, bottom))
    return Plan(
        prompt=prompt,
        aspect=shape if shape in ASPECTS else fallback,
        idea=str(raw.get("idea") or "").strip(),
        heads=heads[:FACES],
        usd=usd,
    )


def _block(img: Image.Image) -> dict[str, Any]:
    out = io.BytesIO()
    img.convert("RGB").save(out, "JPEG", quality=90)
    data = standard_b64encode(out.getvalue()).decode("ascii")
    return {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": data}}


def faces(photo: Image.Image, heads: list[tuple[float, float, float, float]]) -> list[Image.Image]:
    """Each head of ``heads`` cut from ``photo`` with a margin round it, for
    the image model to keep the people themselves (19.12: "dla portretów
    postacie muszą być podobniejsze"; tried: clearly nearer)."""
    img = photo.convert("RGB")
    w, h = img.size
    out: list[Image.Image] = []
    for left, top, right, bottom in heads:
        mx, my = (right - left) * FACE_MARGIN, (bottom - top) * FACE_MARGIN
        box = (
            max(0, int((left - mx) * w)),
            max(0, int((top - my) * h)),
            min(w, int((right + mx) * w)),
            min(h, int((bottom + my) * h)),
        )
        if box[2] - box[0] < 8 or box[3] - box[1] < 8:
            continue
        face = img.crop(box)
        face.thumbnail((FACE_SIDE, FACE_SIDE), Image.Resampling.LANCZOS)
        out.append(face)
    return out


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
        claude: Claude | None = None,
        ahead: bool = False,
    ) -> None:
        #: Who thinks the painting out (:meth:`plan`).
        self.claude = claude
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
        """Whether there are Google's key to paint with and Anthropic's to
        think with."""
        return (
            self.painter.enabled() and self.claude is not None and bool(self.claude.config.api_key)
        )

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

    def plan(self, work: Item, manner: str, sent: list[Image.Image], shape: str) -> Plan:
        """The painter's plan for the photo and ``work`` (``sent``: the
        photo, the work and its detail), thought by Claude, asked once more
        when its answer is no plan. Raises :class:`AiUnavailable` (no
        Anthropic key, its month's limit) and :class:`NotDrawn`."""
        if self.claude is None:
            raise AiUnavailable("no Anthropic API key")
        words = PLAN.format(who=who(work), card=manner, aspects=", ".join(ASPECTS))
        params = request(
            model=PLANNER,
            system=SYSTEM,
            content=[{"type": "text", "text": words}, *(_block(p) for p in sent)],
            schema=PLAN_SCHEMA,
            max_tokens=PLAN_TOKENS,
            effort=PLAN_EFFORT,
        )
        spent = 0.0
        for attempt in range(2):
            answer = self.claude.ask(KIND, params)
            spent += answer.cost_usd
            if answer.refused:
                raise NotDrawn("Claude would not plan this painting", "refusal")
            try:
                plan = plan_of(answer.data, round(spent, 4), shape)
            except ValueError as err:
                log.info("Namaluj: plan for %s unread: %s", work.id, err)
                if attempt:
                    raise NotDrawn(f"the plan could not be read: {err}") from err
                continue
            log.info("Namaluj plan after %s (%.4f USD): %s", work.id, spent, plan.idea[:160])
            return plan
        raise NotDrawn("the plan could not be read")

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
        if self.claude is not None:
            self.claude.check_budget()
        with self._lock(item.id):
            # The manner (a card, else told once per work) while the
            # pictures are read.
            written = card(work)
            with ThreadPoolExecutor(1) as pool:
                told = pool.submit(self.brief, work) if written is None else None
                photo = self.photo(item)
                reference = load_image(self.images.ensure_image(work, urgent=True))
                manner = told.result() if told is not None else written or ""
            sent = [_sent(photo), _sent(reference), detail(reference)]
            try:
                plan = self.plan(work, manner, sent, aspect(*photo.size))
                heads = faces(photo, plan.heads)
                prompt = plan.prompt
                if heads:
                    prompt += FACES_NOTE.format(last=3 + len(heads))
                img, usd = self.painter.paint(
                    KIND,
                    prompt + NOTHING_ADDED,
                    [*sent, *heads],
                    SIZE,
                    aspect=plan.aspect,
                )
            except NotDrawn as err:
                # Google's own word (``image_recitation``, a safety one):
                # it will not paint this photo after this work.
                code = "refused" if err.code else "failed"
                log.info("Namaluj %s after %s not painted: %s %s", item.id, work.id, err.code, err)
                raise NotPainted(code, str(err)) from err
            usd = round(usd + plan.usd, 4)
            shape = plan.aspect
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
                idea=plan.idea,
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
        new = [w for w in works if w.id not in self._readying and card(w) is None]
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
