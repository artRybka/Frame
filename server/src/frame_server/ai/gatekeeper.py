"""The catalogue's gatekeeper: what a picture from a source that gathers
pictures really is (Mateusz 2026-11-10, "K1").

Commons, Europeana, Openverse and WikiArt carry anything their providers
call art: stamps as still lifes, typed proclamations as posters, old
black-and-white photographs of paintings, photographs of a gallery's wall.
The rules in :mod:`..library.vocabulary` leave out what their words give
away, each written after one was found. What no word gives away the
picture does: at night Haiku looks at the works such sources brought into
the catalogue and says what each one is; a work it would leave out goes to
the critic (Haiku again, looking for evidence that it is an artwork shown
whole), and only what the critic confirms is set aside (``Item.seen_as``).
The museums' own works are asked one question alone (Mateusz 2026-11-14,
"Wszędzie (jak Strażnik)"): whether the photograph is a bound object seen
from outside or an empty page, a sketchbook's or album's closed cover, a
binding, a spine, a blank sheet (the National Museums in Kraków and Warsaw
photograph a whole sketchbook, a Chinese printed book, an album by its
cover). Only works whose words name such an object (:func:`bound`), or
that look like one already set aside (``alike``: Szukanie wyglądem's
numbers), are asked: a cover designed by an artist is a work, so the words
alone never decide. What was set aside is listed for the owner, who can
bring any of it back (it is then never asked again).
Diagrams, plans, maps and infographics were asked about from version 2
(Mateusz 2026-11-14, a plan of the room of 20 July 1944 from Openverse:
"Na pewno nie chce takich obrazków"); a work asked by version 1 is asked
that question alone (:data:`ADDED`), a museum's never.
The back of a painting (Mateusz 2026-12-01: the Lucan portrait of
Leonardo on Commons, a photograph of the bare panel, and in its "Podobne
do" icons, wings of the Legnica polyptych and canvases on their stretchers
from the back) is asked of every source's works from version 3, but only
of those that may be one (:func:`backed`, ``backs``: the works SigLIP puts
nearest words for a back, and those that look like a back set aside): the
words alone never decide, a painted reverse ("reverso" at the Thyssen, a
wing's outer side) is a work.
"""

from __future__ import annotations

import re
from collections.abc import Callable, Collection
from typing import TYPE_CHECKING, Any
from urllib.parse import unquote

from ..library.models import COLLECTIONS, ItemKind
from ..library.verdict import Place, against
from ..library.vocabulary import is_design
from .client import image_block, request
from .critic_night import REST, CriticNight
from .daily import _object, _str

if TYPE_CHECKING:
    from ..library import Item

KIND = "gatekeeper"
SWITCH = "gatekeeper"

#: What a picture can be set aside as, most telling first, with the name
#: the app shows. (``Item.seen_as`` keeps the key.)
SEEN_AS = {
    "postal": "Znaczek, banknot albo koperta",
    "diagram": "Schemat, plan, mapa albo infografika",
    "text": "Strona z tekstem albo dokument",
    "room": "Zdjęcie sali albo ściany z dziełem",
    "grey_copy": "Czarno-białe zdjęcie obrazu",
    "not_art": "Nie dzieło sztuki albo pusty obraz",
    "blank": "Okładka, oprawa albo pusta karta",
    "back": "Tył obrazu, deski albo blejtramu",
}
#: What a museum's own work can be set aside as: nothing else is asked of it.
#: (A museum's old map or plan is a print or a drawing: it stays.)
MUSEUM_SEEN_AS = ("blank", "back")
#: The questions each version of the gatekeeper added: a work asked by an
#: earlier version is asked only those added since.
ADDED = {2: ("diagram",), 3: ("back",)}
#: Questions asked only of the works that may be such (:meth:`Gatekeeper.candidates`):
#: a work asked nothing else is asked them only then.
NARROW = ("back",)
#: The judge's question for each, as a yes or no.
QUESTIONS = {
    "postal": "a postage stamp, a banknote, a coin, an envelope or the back of a postcard",
    "diagram": (
        "a diagram, plan, map, chart or infographic made to explain or inform: a floor plan, site "
        "plan, map, route or metro map, graph, table, family tree, scientific or technical "
        "diagram, or a symbol, pictogram, flag or coat of arms drawn for reference; usually flat, "
        "with labels, numbers, a legend or a key. An old map, view or plan engraved, drawn or "
        "painted as a work of art does not count"
    ),
    "text": (
        "mostly text: a page of a book, newspaper or magazine, a document, a letter, a title "
        "page, a catalogue card, a notice or poster made only of words"
    ),
    "room": (
        "a photograph of a room, a wall, an exhibition or a stand in which the artwork takes up "
        "less than about half the picture (a picture frame alone around the artwork does not count)"
    ),
    "grey_copy": (
        "a black-and-white or one-colour photograph of a painting that was made in colour (a "
        "drawing, print, grisaille or photograph made as art in black and white does not count)"
    ),
    "not_art": (
        "no artwork at all: a blank, damaged, unreadable or placeholder image, or an ordinary "
        "snapshot of people, a street or a building"
    ),
    # Tried on 248 works of the catalogue (2026-11-14): of 32 claims the
    # critic confirmed 20, every one a closed cover or an empty sheet; the
    # covers designed by artists (Wyspiański, Mucha) were never claimed.
    "blank": (
        "a book, album, sketchbook, portfolio or folder seen from outside or left empty: its "
        "closed cover, binding, box or spine, or an empty or almost empty page, sheet or board, "
        "with no drawing, painting, print or decoration made as art to look at. A cover or title "
        "page designed by an artist, with a picture or ornament made as art, does not count; nor "
        "does an open page with a picture or text on it"
    ),
    "back": (
        "the back of a painting, panel, icon, altarpiece wing or framed work: bare, worn or "
        "stained wood, battens, a cradle or the back of a canvas on its stretcher, perhaps with "
        "labels, stamps, seals, numbers or inscriptions, and no painted or drawn picture made to "
        "be looked at. A reverse painted as a picture or with ornament (saints, a scene, "
        "marbling, a coat of arms) does not count; nor does a sheet with a sketch on it"
    ),
}

_GATHERED_INTRO = """You check pictures entering the catalogue of a home art frame. The frame \
shows artworks: paintings, drawings, prints, watercolours, posters, miniatures, photographs and \
objects made as art, each shown whole by itself. Some sources also carry pictures that are not \
such an artwork. You get one picture and what its source says about it."""
_MUSEUM_INTRO = """You check pictures in the catalogue of a home art frame. The frame shows \
artworks, each shown whole by itself. Museums sometimes photograph a whole bound object \
instead of its contents, or the back of a work instead of its front. You get one picture and \
what its museum says about it."""


def prompt(keys: tuple[str, ...], museum: bool = False) -> tuple[str, dict[str, Any]]:
    """The judge's system prompt and answer schema asking ``keys``."""
    answer = (
        "answer each question with true or false" if len(keys) > 1 else "answer with true or false"
    )
    system = (
        (_MUSEUM_INTRO if museum else _GATHERED_INTRO)
        + f"""

First write "why": in at most 25 words, what the picture actually shows. Then {answer}, \
judging by the picture; titles and types from the source are often wrong. Answer true only \
when it is plainly so; when in doubt, false.

"""
        + "\n".join(f'- "{key}": is the picture {QUESTIONS[key]}?' for key in keys)
        + '\n\nThen "confidence" from 0 to 1 in your answers. Last, "why_pl": your "why" '
        "in plain Polish, for the frame's owner."
    )
    schema = _object(
        why=_str(),
        **{key: {"type": "boolean"} for key in keys},
        confidence={"type": "number"},
        why_pl=_str(),
    )
    return system, schema


SYSTEM, SCHEMA = prompt(tuple(SEEN_AS))
#: The question of a museum's own work.
MUSEUM_SYSTEM, MUSEUM_SCHEMA = prompt(MUSEUM_SEEN_AS, museum=True)

CRITIC = """You check a claim about one catalogue picture before a home art frame acts on it. \
If the claim is accepted, the picture is left out of the frame's catalogue: a wrong claim \
hides an artwork the owner wanted to see.

Look for evidence against the claim: that the picture is an artwork shown whole by itself, \
fit to hang on the frame. A real painting, drawing, print, poster with an image, illuminated \
page, photograph made as art or a work in its own frame is an artwork. Titles and types from \
the source are often wrong: judge by the picture.

Faint sketches on a page still count as a drawing.

"confirm" only when the claim is plainly true; otherwise "reject". Answer with "why" in at \
most 20 words first, then "verdict" and "confidence" from 0 to 1."""

CRITIC_SCHEMA = _object(
    why=_str(),
    verdict={"type": "string", "enum": ["confirm", "reject"]},
    confidence={"type": "number"},
)


def facts(item: Item) -> str:
    lines = [
        f"Title: {item.title or '(none)'}",
        f"Maker: {item.artist or '?'}",
        f"Date: {item.date_text or item.year or '?'}",
        f"Source: {item.source}",
    ]
    if item.classification:
        lines.append(f"Type: {item.classification}")
    if item.medium:
        lines.append(f"Medium: {item.medium}")
    if item.credit or item.museum:
        lines.append(f"Provider: {item.credit or item.museum}")
    return "\n".join(lines)


#: A museum's words for a bound or many-leaved object, or its back: a
#: sketchbook, album, album amicorum, portfolio, book, volume, binding,
#: cover. Most such works are a page or a cover designed by an artist; the
#: picture decides (some 5 700 of the 117 000 works of 2026-11-13).
_BOUND = re.compile(
    r"\b(sketch ?books?|skizzenb[üu]ch\w*|schetsboek\w*|szkicownik\w*|carnets?|notebooks?|"
    r"notatni\w*|zeszyt\w*|scrapbooks?|albums?|albumy?|albumu|sztambuch\w*|stammb[üu]ch\w*|"
    r"album amicorum|portfolios?|tek[aię]|books?|ksi[ąę]\w*|volumes?|vols?\.|tom\s+[ivx\d]+|"
    r"bound|bindings?|bookbindings?|oprawa|opraw\w*|covers?|okładk\w*|spines?|grzbiet\w*|"
    r"endpapers?|wyklejk\w*|boards|wzornik\w*|pattern ?books?|verso|odwrocie|"
    r"informacje ogólne)\b",
    re.IGNORECASE,
)
#: A museum's number for many leaves at once ("MNK III-r.a-18649/1-12"): the
#: whole object, photographed by its cover.
_LEAVES = re.compile(r"/\s*\d+\s*-\s*\d+\b")


def bound(item: Item) -> bool:
    """A museum's work its words say may be a bound object or a sheet's
    back: asked whether its photograph is only a cover or an empty page."""
    words = f"{item.title}\n{item.classification}\n{item.medium}"
    return bool(_BOUND.search(words) or _LEAVES.search(item.credit or ""))


def _open(item: Item) -> bool:
    """A work the gatekeeper may look at: none it set aside, the owner's
    own pictures, a detail, one the image model drew again for the owner
    (``SharperCopy.restored``: his, kept as he wanted it)."""
    return (
        item.kind == ItemKind.ARTWORK
        and not item.excluded
        and not item.seen_as
        and not item.part_of
        and item.look is None
        and not (item.sharper is not None and item.sharper.restored)
        and bool(item.thumb_url)
        and not against(item, Place.TIDIED)
    )


def asked_by_rules(item: Item) -> bool:
    """A work the gatekeeper looks at: a picture of a gathering source the
    rules let into the catalogue, or a museum's whose words name a bound
    object (:func:`bound`)."""
    if not _open(item):
        return False
    return item.source not in COLLECTIONS or bound(item)


def museum(item: Item) -> bool:
    """A museum's own work: asked only :data:`MUSEUM_SEEN_AS`."""
    return item.source in COLLECTIONS


#: A source's words for the back of a work, in its title, type or file's
#: name ("Leonardo_da_Vinci_LUCAN_self-portrait_REVERSE.jpg"): such works
#: are asked whether the picture is a back. Most are not (a drawing's
#: "(recto); … (verso)", the Thyssen's painted "reverso").
_BACK = re.compile(
    r"\b(reverse|reverso|revers|verso|retro|r[üu]ckseite\w*|achterkant|baksida|bagside|"
    r"rewers\w*|odwrocie|odwroci[ae]|ty[łl] obrazu|back of|backside|backs?)\b",
    re.IGNORECASE,
)


def backed(item: Item) -> bool:
    """A work whose words say its picture may be the back of a work."""
    name = unquote(item.url.rsplit("/", 1)[-1]) if item.source == "wmc" else ""
    words = f"{item.title}\n{item.classification}\n{name.replace('_', ' ')}"
    return bool(_BACK.search(words))


def keys(item: Item, before: int | None = None) -> tuple[str, ...]:
    """What the judge asks of ``item``: every question of its kind, or
    (``before``: the version that asked it last) those added since."""
    found = MUSEUM_SEEN_AS if museum(item) else tuple(SEEN_AS)
    if before is None:
        return found
    added = {k for v, new in ADDED.items() if v > before for k in new}
    return tuple(k for k in found if k in added)


#: A gathering source's words for a diagram, plan, map or the like: such
#: works are asked first (the picture decides).
_CHART = re.compile(
    r"\b(diagram\w*|schemat\w*|sch[eé]mas?|infogra\w*|charts?|graphs?|wykres\w*|"
    r"floor ?plans?|ground ?plans?|site ?plans?|lageplan\w*|grundriss\w*|plattegrond\w*|"
    r"rzut\w*|plans?|planu|maps?|mapa|mapy|map[eę]|karte|carte|kaart\w*|atlas\w*|"
    r"legend[aes]?|location|locator|blueprints?|stammbaum\w*|family tree|genealog\w*|"
    r"timeline|flowchart|symbols?|pictograms?|piktogram\w*|flags?|coat of arms|blason|"
    r"escut|wappen)\b",
    re.IGNORECASE,
)


def charted(item: Item) -> bool:
    """A gathering source's work its words say may be a diagram, a plan or
    a map."""
    words = f"{item.title}\n{item.classification}\n{' '.join(item.subjects)}"
    return not museum(item) and bool(_CHART.search(words) or is_design(item))


class Gatekeeper(CriticNight):
    kind = KIND
    switch = SWITCH
    version = max(ADDED)
    #: About 0.007 cent a work through the Batch API (Haiku 5.5, measured
    #: 2026-11-14). 5000 a round since 2026-12-02 (Mateusz: "Podnieś."): it
    #: had stood for weeks on his NAS and 32 252 works waited, a month of
    #: nights at 1000; a run asks about some ten thousand now, in batches of
    #: ``chunk``. Once the backlog is through a night asks only about what
    #: came in, far fewer.
    per_night = 5000
    #: Works set aside as a cover whose look-alikes are asked too, newest.
    ALIKE_SEEDS = 200
    #: Look-alikes asked of each.
    ALIKE_EACH = 40

    def __init__(self, *args: Any, **kwargs: Any) -> None:
        super().__init__(*args, **kwargs)
        #: The ids of the works that look like a work, nearest first (the
        #: numbers of Szukanie wyglądem, ``Looks.near_ids``; Google is not
        #: asked); none without them.
        self.alike: Callable[[str, int], list[str]] = lambda _id, _limit: []
        #: The ids of the works SigLIP puts nearest words, nearest first
        #: (``Looks.described_ids``); none without numbers.
        self.described: Callable[[str, int], list[str]] = lambda _text, _limit: []
        #: The version that last asked each work asked before this one
        #: (:meth:`candidates`): it is asked only what was added since.
        self.before: dict[str, int] = {}
        #: The works that may be the back of a work (:meth:`candidates`):
        #: only they are asked :data:`NARROW`.
        self.may_be_back: set[str] = set()

    def candidates(self, asked: dict[str, Any]) -> list[Item]:
        kept_by_owner = self.kept_by_owner()
        like_cover = self.like_written("blank")
        like_chart = self.like_written("diagram")
        self.before = self.earlier()
        backs = self.backs()
        self.may_be_back = backs | {i.id for i in self.library.all_items() if backed(i)}
        # Not the server's needless copies of a work shown in another: the
        # step before left them out (``night.STAGES``, Mateusz 2026-11-30).
        spare = self.library.spare_copies()
        found = [
            i
            for i in self.library.all_items()
            if i.id not in asked
            and i.id not in kept_by_owner
            and (i.id not in spare or i.favorite)
            and (
                asked_by_rules(i) or ((i.id in like_cover or i.id in self.may_be_back) and _open(i))
            )
            and self.keys(i)
        ]
        # Favourites, playlists and Discover first (Mateusz 2026-11-11), then
        # what the owner keeps or saw, then what may be a diagram, a plan or
        # a map (2026-11-14), then the museums' bound objects (what he saw in
        # Szukaj, 2026-11-14), then the newest of the catalogue.
        found.sort(key=lambda i: i.added_at or "", reverse=True)
        found.sort(key=lambda i: not (museum(i) and (i.id in like_cover or bound(i))))
        # What SigLIP or the look of a back set aside finds before what only
        # the words name (2026-12-01).
        found.sort(key=lambda i: i.id not in backs)
        found.sort(key=lambda i: not (not museum(i) and (i.id in like_chart or charted(i))))
        found.sort(key=lambda i: not (not i.pooled or i.favorite or i.show_count > 0))
        cared = self.cared()
        found.sort(key=lambda i: cared.get(i.id, REST))
        return found

    def among(self, only: Collection[str], asked: dict[str, Any]) -> list[Item]:
        """Of the night's new works ``only``, those to ask about, in their
        order: as :meth:`candidates`, without going through the catalogue.
        What only its look gives away as a back or a cover (SigLIP, the
        look-alikes of what was set aside) is left for the night's own
        round, which asks the whole catalogue."""
        kept_by_owner = self.kept_by_owner()
        self.before = self.earlier()
        items = [i for i in map(self.library.get, only) if i is not None]
        self.may_be_back = {i.id for i in items if backed(i)}
        spare = self.library.spare_copies()
        return [
            i
            for i in items
            if i.id not in asked
            and i.id not in kept_by_owner
            and (i.id not in spare or i.favorite)
            and (asked_by_rules(i) or (i.id in self.may_be_back and _open(i)))
            and self.keys(i)
        ]

    def earlier(self) -> dict[str, int]:
        """The works an earlier version asked, with that version."""
        return {
            k: int(v.get("v") or 1)
            for k, v in (self.state().get("asked") or {}).items()
            if isinstance(v, dict) and v.get("v") != self.version
        }

    def like_written(self, seen_as: str) -> set[str]:
        """The works that look like those set aside as ``seen_as``: a
        museum's bound object its words do not name ("Starannie wydane
        ilustracje…"), a plan its words do not call one."""
        seeds = [w["id"] for w in self.written() if w.get("seen_as") == seen_as]
        found: set[str] = set()
        for seed in seeds[: self.ALIKE_SEEDS]:
            found.update(self.alike(seed, self.ALIKE_EACH))
        return found

    #: Words for a back as SigLIP reads them (English), and how many of the
    #: nearest works each finds are asked.
    BACK_WORDS = (
        "the back of a wooden panel painting, bare wood with battens",
        "the back of a canvas on a wooden stretcher with labels",
    )
    BACK_NEAR = 1500
    #: Backs set aside whose look-alikes are asked too, newest, and how many each.
    BACK_SEEDS = 200

    def backs(self) -> set[str]:
        """The works that look like the back of a work: SigLIP's nearest to
        :data:`BACK_WORDS`, and those that look like a back set aside."""
        found: set[str] = set()
        for text in self.BACK_WORDS:
            found.update(self.described(text, self.BACK_NEAR))
        seeds = [w["id"] for w in self.written() if w.get("seen_as") == "back"]
        for seed in seeds[: self.BACK_SEEDS]:
            found.update(self.alike(seed, self.ALIKE_EACH))
        return found

    def keys(self, item: Item) -> tuple[str, ...]:
        """What the judge asks of ``item`` (:func:`keys`): :data:`NARROW`
        with the rest, or alone of a work that may be such."""
        found = keys(item, self.before.get(item.id))
        if item.id in self.may_be_back or not set(found) <= set(NARROW):
            return found
        return ()

    def kept_by_owner(self) -> set[str]:
        return set(self.state().get("kept") or [])

    def question(self, item: Item) -> dict[str, Any]:
        content = [image_block(self.images, item), {"type": "text", "text": facts(item)}]
        system, schema = prompt(self.keys(item) or keys(item), museum(item))
        return request(
            model=self.judge_model, system=system, content=content, schema=schema, max_tokens=3000
        )

    def claim(self, item: Item, data: dict[str, Any]) -> dict[str, Any] | None:
        for key in MUSEUM_SEEN_AS if museum(item) else SEEN_AS:
            if data.get(key) is True:
                found = {"seen_as": key, "why": str(data.get("why") or "")[:300]}
                why_pl = " ".join(str(data.get("why_pl") or "").split())[:300]
                return {**found, "why_pl": why_pl} if why_pl else found
        return None

    def critic_question(self, item: Item, claim: dict[str, Any]) -> dict[str, Any]:
        key = str(claim.get("seen_as") or "")
        text = f"{facts(item)}\n\nThe claim: the picture is {QUESTIONS.get(key, key)}."
        content = [image_block(self.images, item), {"type": "text", "text": text}]
        return request(
            model=self.critic_model,
            system=CRITIC,
            content=content,
            schema=CRITIC_SCHEMA,
            max_tokens=3000,
        )

    def confirmed(self, item: Item, claim: dict[str, Any], data: dict[str, Any]) -> dict[str, Any]:
        if data.get("verdict") != "confirm" or claim.get("seen_as") not in SEEN_AS:
            return {}
        return {**claim, "critic": str(data.get("why") or "")[:300]}

    def write(self, item: Item, claim: dict[str, Any]) -> bool:
        if item.excluded:
            return False
        if museum(item) and claim["seen_as"] not in MUSEUM_SEEN_AS:
            return False  # a museum's own work only as a cover or an empty page
        return self.library.update(item.id, seen_as=claim["seen_as"]) is not None

    def bring_back_many(self, item_ids: list[str]) -> list[str]:
        """:meth:`bring_back` of many works at once; those brought back."""
        found = [i for i in item_ids if self.library.get(i) is not None]
        for item_id in found:
            self.library.update(item_id, seen_as="")
        self.forget_many(set(found))
        state = self.state()
        state["kept"] = sorted({*(state.get("kept") or []), *found})
        self._save(state)
        return found

    def bring_back(self, item_id: str) -> bool:
        """The owner's "Przywróć": the work in the catalogue again, never
        asked about again."""
        item = self.library.get(item_id)
        if item is None:
            return False
        self.library.update(item_id, seen_as="")
        self.forget_written(item_id)
        state = self.state()
        state["kept"] = sorted({*(state.get("kept") or []), item_id})
        self._save(state)
        return True
