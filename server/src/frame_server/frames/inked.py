"""A picture dithered whole to a frame's own inks.

The EM32DX dithers the picture itself and gets only its mat in pure inks
(:mod:`frame_server.imaging.pipeline`). An OpenPaper shows a file of ink
codes pixel for pixel, and what its own firmware makes of a photograph is
a plain Floyd-Steinberg against the inks' nominal colours: so the whole
canvas is brought into the panel's range and gamut and dithered here,
against the inks as they were measured on that very frame, and written in
the inks' codes (dither against *perceived*, write *device*).

What the panel shows of such a file is its inks mixing as light, the
plain fields of its chart for their colours: two photographs of a
picture on his OpenPaper L with a colour chart laid on it (2026-12-20,
docs/EXPERIMENTS.md P4) came within a few hundredths of what was aimed
at, part for part. What looked wrong was the aim (Mateusz 2026-12-20
23:01 UTC: "Obraz po kalibracji. Nie wygląda dobrze."; 23:12: "Nadal
wygląda to źle."), and twice. First every colour was aimed at between
the file's black and white, on a panel whose black is a tenth of its
white: so the picture's own darkest and lightest parts are the panel's
black and white (:func:`span`). Then the inks were taken as beside the
panel's own paper, as if the eye took that paper for white (2026-12-21
16:06 UTC, of 1.145.627: "Jest lepiej. Ale na oko - nadal nie jest
dobrze."): it does not, the panel hangs in a room and in a mat, its
paper is a cool grey there, and his photographs of the frame in its
mat with the colour chart (two of the three could be read by it) had
every light and middle part 0.01 to 0.02 of OKLab towards green and
the sand of his picture a cold white. So a
colour is aimed at as a colour chart would measure it, a grey between
the paper's tone and the black's is a grey, and a light colour gives
some of its lightness up for its colour (:func:`imaging.tone.map_to_inks`,
:func:`imaging.gamut.within`).

And a third time (2026-12-21 21:35 UTC, of 1.145.628: "Obraz na ramce
nadal zbyt żółto-zielony. Na Samsung wygląda niebo lepiej."; 21:36: the
whole picture, not its sky alone): his photograph with the colour chart
had the panel showing what was aimed at again, and the picture's own
colours within 0.01 of OKLab wherever the inks can mix them. So what
looks right is not to be had from a measure, and is no longer guessed
at: there are several manners (:data:`MANNERS`), a frame shows a work
in four of them side by side (:func:`trial`) and the one he says looks
right is kept with the frame (``ExtraFrame.manner``). The one frames are
drawn in until he chose (:data:`MANNER`) is the main frame's own look,
found by his eye on it (docs/EXPERIMENTS.md E14): light parts to the
bare paper and muted, a grey of the tone black and white ink mix to.
"""

from __future__ import annotations

import io
from collections.abc import Sequence
from dataclasses import dataclass, fields, replace

import cv2
import numpy as np
from PIL import Image
from pydantic import BaseModel, ConfigDict, Field

from ..imaging.bands import by_rows
from ..imaging.color import FloatArray, linear_to_oklab, linear_to_u8, oklab_to_linear, u8_to_linear
from ..imaging.dither import Kernel, coverage, covered, habit
from ..imaging.filters import sharpen
from ..imaging.layout import Fit, Plan, load_image
from ..imaging.mat import is_dark, paint_mat
from ..imaging.palette import Palette
from ..imaging.pipeline import (
    DitherSettings,
    LayoutSettings,
    RenderSettings,
    Source,
    _compose_one,
    _dither,
    _marks,
)
from ..imaging.tone import Moved, ToneSettings, map_to_inks
from ..imaging.tone import opened as opened_tones
from . import bmp
from .kinds import Kind


class InkLook(BaseModel):
    """How a frame's pictures are tuned by eye, on top of its style's
    preset: 0 leaves the preset as it is."""

    model_config = ConfigDict(validate_assignment=True)

    lightness: float = Field(0.0, ge=-1, le=1, description=">0 lighter midtones")
    contrast: float = Field(0.0, ge=-1, le=1)
    saturation: float = Field(0.0, ge=-1, le=1)
    #: What a deeper contrast takes of the darkest parts given back
    #: (``ToneSettings.toe``; Mateusz 2026-12-22 19:02 UTC, of a sheet
    #: with more contrast: "za ciemno w cieniach"), and the middle tones
    #: left where they are: by the preset's ``shadows`` the sky of the
    #: next sheet went grey with them.
    shadows: float = Field(0.0, ge=-1, le=1, description=">0 lifts the darkest parts")


def both(found: InkLook, look: InkLook) -> InkLook:
    """``look`` over ``found``: the app's sliders over the look found by
    eye on the frame's sheets (``ExtraFrame.grade``)."""
    return InkLook(
        **{
            name: min(max(getattr(found, name) + getattr(look, name), -1.0), 1.0)
            for name in InkLook.model_fields
        }
    )


# Where the tuning by eye starts: the tones that came out best in the
# simulation of 2026-12-20 against the maker's measurements of the panel
# (lighter midtones, as for the EM32DX; a little more colour, the dither
# against measured inks mutes it). To be looked at on the frame itself.
PRESETS: dict[str, RenderSettings] = {
    "photo": RenderSettings(
        tone=ToneSettings(gamma=1.05, contrast=1.05, saturation=1.1),
        sharpen=0.6,
    ),
    "painting": RenderSettings(
        layout=LayoutSettings(fit=Fit.FIT, margin=0.05),
        tone=ToneSettings(gamma=1.1, highlights=-0.15, saturation=1.05),
        sharpen=0.4,
    ),
    "graphic": RenderSettings(
        layout=LayoutSettings(fit=Fit.FIT, margin=0.04),
        tone=ToneSettings(gamma=1.1, highlights=-0.15, contrast=1.1, saturation=1.1),
        sharpen=0.8,
    ),
    # Drawings, etchings, black and white photographs: of black and white
    # ink alone, or every grey is strewn with red, green and blue dots.
    "bw": RenderSettings(
        layout=LayoutSettings(fit=Fit.FIT, margin=0.05),
        tone=ToneSettings(saturation=0.0, contrast=1.1),
        sharpen=0.9,
        inks=["black", "white"],
    ),
}


def tuned(tone: ToneSettings, look: InkLook) -> ToneSettings:
    """``tone`` with the frame's own tuning."""
    return tone.model_copy(
        update={
            "gamma": min(max(tone.gamma * 1.5**look.lightness, 0.25), 3.0),
            "contrast": min(max(tone.contrast * 1.5**look.contrast, 0.25), 3.0),
            "saturation": min(tone.saturation * 1.6**look.saturation, 3.0),
            "toe": min(max(tone.toe + look.shadows, -1.0), 1.0),
        }
    )


#: How pictures are drawn here: raised with every change of it, and what
#: a frame shows or has waiting drawn an earlier way is drawn again
#: (``FrameState.way``). 5: the manners between "paper" and "pure" (the
#: way "paper" is drawn did not change: it is raised for the trial of
#: them, :data:`TRIAL_FIRST`).
WAY = 5


@dataclass(frozen=True)
class Manner:
    """One way of bringing a picture's colours to a frame's inks."""

    #: A grey is the black and the white ink alone, with whatever tone
    #: their mixes have (as a panel that dithers itself has them); False:
    #: a grey as a colour chart beside the panel would measure it.
    plain: bool
    #: How much of its lightness a light colour gives up for its colour
    #: (``gamut.within``).
    given: float = 0.0
    #: The chroma (OKLab) a light colour gives all of that at, one of
    #: half as much nothing; 0: every light colour alike.
    coloured: float = 0.0
    #: How much of the way to where its hue is strongest a light colour
    #: of much chroma is drawn, and the chroma a colour no longer takes
    #: the grey's own tone at (``gamut.within``); 0: neither.
    strong: float = 0.0
    tinged: float = 0.0
    #: The chroma a cool colour (a sky) gives all of that at, where
    #: another than ``coloured`` (``gamut.within``); 0: as every colour.
    cool: float = 0.0
    #: How far a light cool colour (a pale sky, a cloud's shade) is
    #: turned towards blue, by so much of its own colour: off the green
    #: ink's dots (``tone.map_to_inks``).
    blue: float = 0.0
    #: How far a dark colour is drawn lighter for its colour, a dark
    #: grey staying as dark as it was, and the chroma a colour is no
    #: longer ``muted`` at (``tone.map_to_inks``'s ``deep`` and
    #: ``spared``).
    deep: float = 0.0
    spared: float = 0.0
    #: How much of the lightness a colour gives up for its colour is
    #: what the place about it gives (``gamut.within``'s ``drawn``): a
    #: light warm wall keeps its colour and its drawing.
    drawn: float = 0.0
    #: How far a dark picture's dark tones are opened (:func:`opening`):
    #: 1 brings its darkest tenth to :data:`OPEN_TO`.
    opened: float = 0.0
    #: How much of its colour a colour drawn lighter than it is loses
    #: (the panel's black is a dark grey, and a dark colour is lifted
    #: with it): 1 keeps it as saturated as it was, its chroma for its
    #: lightness (``tone.map_to_inks``); 0 keeps its chroma.
    muted: float = 0.0
    #: The lightness of a file that is the bare paper at the least (a
    #: picture's own lightest part where that is darker), and how much of
    #: their colour its light parts keep (``ToneSettings``).
    white_point: float = 1.0
    highlight_chroma: float = 1.0
    #: The lightest parts under the bare paper lifted, the middle tones
    #: left (``ToneSettings.shoulder``, over the preset's own): a
    #: cloud's shade (Mateusz 2026-12-22 23:50 UTC: "zbyt ciemne").
    lights: float = 0.0
    #: Over the preset's own.
    saturation: float = 1.0
    contrast: float = 1.0
    #: How far the dither is from the nearest ink with its error carried
    #: on (0: finer, of every ink, a green and a red dot in a grey) to
    #: the fewest inks that mix to each place's colour (1:
    #: ``dither.coverage``, nothing in a grey but black and white,
    #: coarser). Between the two the shares of both are mixed
    #: (``dither.habit``).
    fewest: float = 0.0
    #: The same for what is a grey or nearly one, where more than
    #: ``fewest``: a grey of black and white alone while a colour is
    #: dithered finer (Mateusz 2026-12-23, of the finer dither: "lekko
    #: wpada w zieleń. Szczególnie widać to na paskach szarości", and
    #: of the grey steps at 0.5: the dark ones "ciepła/brązowa"; the
    #: usual dither mixes a grey of green, red and blue dots too, which
    #: measure a grey and do not look one).
    grey: float = 0.0

    def toned(self, tone: ToneSettings) -> ToneSettings:
        return tone.model_copy(
            update={
                "white_point": self.white_point,
                "highlight_chroma": self.highlight_chroma,
                "shoulder": min(max(tone.shoulder + self.lights, -1.0), 1.0),
                "saturation": min(tone.saturation * self.saturation, 3.0),
                "contrast": min(tone.contrast * self.contrast, 3.0),
            }
        )


#: The ways a frame's pictures can be drawn, by name. Which of them looks
#: right is not to be told from measures (three were built by them and
#: none looked right to him, see the module's head): they are his to
#: choose between on the frame itself (:func:`trial`), as the main
#: frame's look was chosen on it (docs/EXPERIMENTS.md E14: the light
#: parts to the paper's white and muted).
MANNERS: dict[str, Manner] = {
    # 1.145.628: every colour as measured, light ones darker for their colour.
    "room": Manner(plain=False, given=0.5),
    # As the main frame's pictures are made for its own dither: the light
    # parts go to the bare paper and lose half their colour, a grey is
    # black and white ink.
    "paper": Manner(plain=True, white_point=0.93, highlight_chroma=0.55),
    # The same of the fewest inks: coarser, and nothing in a grey but
    # black and white.
    "pure": Manner(plain=True, white_point=0.93, highlight_chroma=0.55, fewest=1.0),
    # Between "paper" and "pure", a quarter, half and three quarters of
    # the way (Mateusz 2026-12-21 23:08 UTC, of the first trial:
    # "Najlepiej wygląda B. Optymalne byłoby coś pomiędzy B a C").
    "fine": Manner(plain=True, white_point=0.93, highlight_chroma=0.55, fewest=0.25),
    "mid": Manner(plain=True, white_point=0.93, highlight_chroma=0.55, fewest=0.5),
    "crisp": Manner(plain=True, white_point=0.93, highlight_chroma=0.55, fewest=0.75),
    # The same with more colour and contrast.
    "vivid": Manner(
        plain=True, white_point=0.93, highlight_chroma=0.55, saturation=1.3, contrast=1.1
    ),
    # Between the two: light parts keep more of their warmth and pay
    # some lightness for it.
    "warm": Manner(plain=True, given=0.3, white_point=0.93, highlight_chroma=0.7, saturation=1.15),
    # The measured greys with the light parts to the paper.
    "even": Manner(plain=False, white_point=0.93, highlight_chroma=0.55),
    # The lightest: more of the picture is bare paper, its light parts
    # nearly without colour.
    "clean": Manner(plain=True, white_point=0.88, highlight_chroma=0.3, saturation=1.2),
    # "mid" with a light colour that has colour kept: a lit face is
    # drawn of red and yellow dots a little darker, not left the bare
    # paper (Mateusz 2026-12-22 19:24 UTC, of a portrait in "mid":
    # "twarz nadal jest zbyt blada, na dodatek brakuje jej rysunku
    # twarzy. Np. Oczy są mdłe i giną."), and a cloud stays the paper.
    # Of two steps of it he chose the further (21:41 UTC).
    "glow": Manner(
        plain=True, given=0.5, coloured=0.05, white_point=0.93, highlight_chroma=0.85, fewest=0.5
    ),
    # "glow" as he found it right on four series of sheets, two ways side
    # by side (Mateusz 2026-12-23, docs/EXPERIMENTS.md P15, P16): three
    # quarters of the way to the fewest inks (a grey and a brick without
    # green and red dots: "wygrywa zdecydowanie!", then the step back from
    # the whole way for its finer grain), a colour of much chroma drawn
    # down and the lifted darks muted ("cegła nadal zbyt czerwona.
    # Powinna być bardziej stonowana."), the paper's white further up
    # and the lightest parts lifted ("cienie chmur zbyt ciemne"), a pale
    # colour shown sooner, and a pale sky turned a little off the green
    # ink (of twice as much: "robi się fioletowo"). Of whole works in
    # that (16:42 UTC): "trochę za mało zieleni w tle (za ciemne tło) i
    # kubrak za mało czerwony?", "za ciemno w cieniach": a dark colour
    # is drawn a little lighter for its colour (of a further step he
    # kept the nearer) and a strong red is not muted with the brick
    # (17:56: "wygląda świetnie"). Of five dark works whole (20:55): "dół
    # obrazu to prawie ciemna plama", "Nic nie widać": a dark picture's
    # dark tones are opened (of a step further: "Na pewno 1"; the middle
    # tones stay), and of a boulevard in the sun "rysunku ginie w
    # jasnych partiach": a colour gives of its lightness what the place
    # about it gives (23:38, of four sheets: "wyraźnie lepsza",
    # "wygrywa").
    "tuned": Manner(
        plain=True,
        given=0.5,
        coloured=0.03,
        cool=0.02,
        white_point=0.97,
        highlight_chroma=0.85,
        fewest=0.75,
        strong=0.6,
        tinged=0.06,
        muted=2.4,
        lights=0.25,
        blue=0.25,
        deep=0.3,
        spared=0.12,
        opened=1.0,
        drawn=1.0,
    ),
}
#: The one a frame's pictures are drawn in where he chose none.
MANNER = "paper"
#: Each manner's own letter on a trial, by its place here: what he says
#: of a letter is said of one manner, whichever sheet he saw it on. A new
#: manner goes to the end.
LETTERED = (
    "room",
    "paper",
    "pure",
    "warm",
    "fine",
    "mid",
    "crisp",
    "vivid",
    "even",
    "clean",
    "glow",
    "tuned",
)
#: Those a trial shows where none are named: the one he found best on
#: the first trial (A room, B paper, C pure, D warm; 1.145.630) and the
#: steps from it towards "pure".
TRIAL = ("paper", "fine", "mid", "crisp")
#: The way (:data:`WAY`) that came with the manners of :data:`TRIAL`: a
#: frame drawn an earlier way, and with no manner chosen, shows a trial
#: of the work it has before that work drawn again (once, at the update
#: that brings them: he is to say which looks right).
TRIAL_FIRST = 5


def manner(name: str = "") -> Manner:
    """The manner ``name`` ("": the one frames are drawn in until he
    chose). A sheet's field can change a manner's numbers for itself
    ("glow+strong=0.6+muted=1": a further round needs no new manner);
    ValueError where such a name has no manner or no such number."""
    base, *changes = name.split("+")
    if not changes:
        return MANNERS.get(name) or MANNERS[MANNER]
    if base not in MANNERS:
        raise ValueError(f"no such manner: {base!r} (there are {sorted(MANNERS)})")
    numbers = {f.name for f in fields(Manner) if f.type == "float"}
    made = MANNERS[base]
    for change in changes:
        key, _, value = change.partition("=")
        if key not in numbers:
            raise ValueError(f"a manner has no number {key!r} (it has {sorted(numbers)})")
        made = replace(made, **{key: float(value)})  # type: ignore[arg-type]
    return made


#: How much of a place the coloured inks cover, of the fewest that mix
#: to its colour, where it is a grey to a manner (``Manner.grey``) and
#: where no longer.
GREY_INKS = (0.03, 0.12)


def shared(target: FloatArray, pal: Palette, d: DitherSettings, how: Manner) -> FloatArray:
    """(h, w, n): how much of each ink of ``pal`` a place of ``target``
    is covered with in the manner ``how`` (``Manner.fewest``, ``grey``):
    the fewest inks' shares and the usual dither's own, mixed."""
    inks = pal.perceived_linear()
    black, white = pal.black_index(), pal.white_index()
    shares = coverage(target, inks, black, white)
    fewest: FloatArray | float = how.fewest
    if how.grey > how.fewest:
        inked = 1.0 - shares[..., black] - shares[..., white]
        t = np.clip((inked - GREY_INKS[0]) / (GREY_INKS[1] - GREY_INKS[0]), 0.0, 1.0)
        plain = 1.0 - t * t * (3.0 - 2.0 * t)
        fewest = (how.fewest + (how.grey - how.fewest) * plain)[..., None].astype(np.float32)
    if np.min(fewest) < 1:
        usual = habit(
            target,
            inks,
            Kernel(d.method),
            serpentine=d.serpentine,
            match_oklab=d.match == "oklab",
            error_clamp=d.error_clamp,
        )
        shares = fewest * shares + (1 - fewest) * usual
    return np.asarray(shares, dtype=np.float32)


def letter(name: str) -> str:
    """The letter a trial shows the manner ``name`` under."""
    return "ABCDEFGHIJKLMNOPQRSTUVWXYZ"[LETTERED.index(name)] if name in LETTERED else "?"


#: How far a frame's colours can be moved by eye, in OKLab's a and b.
TINT_MOST = 0.05


class Shift(BaseModel):
    """So much of OKLab's a (more: towards magenta, less green) and b
    (more: warmer)."""

    a: float = Field(0.0, ge=-TINT_MOST, le=TINT_MOST)
    b: float = Field(0.0, ge=-TINT_MOST, le=TINT_MOST)


class Tint(Shift):
    """A frame's colours moved by eye, the same for every picture. Found
    on the frame itself, on a sheet of the work in nine of them
    (:func:`trial`), as the main frame's look was (docs/EXPERIMENTS.md
    E14). ``dark`` and ``light``: the dark and the light tones moved
    another way than the middle ones (None: as they are); of the first
    such sheet, one tint for every tone, he said (2026-12-22 13:58 UTC):
    "Na chmurach trochę za dużo czerwieni. … W czerni drzwi za dużo
    czerwonego." """

    dark: Shift | None = None
    light: Shift | None = None
    #: The reds, oranges and skin turned towards yellow by so much of
    #: their own colour (``tone.map_to_inks``; Mateusz 2026-12-22 21:41
    #: UTC: "Na chuście (kubraku) z przodu i twarzy brakuje trochę
    #: pomarańczu. W pejzażu na ścieżce także.").
    warm: float = Field(0.0, ge=0, le=1)

    def __bool__(self) -> bool:
        return bool(self.warm) or any(v for pair in self.three() for v in pair)

    def three(self) -> Moved:
        """The dark, the middle and the light tones' (a, b)."""
        dark, light = self.dark or self, self.light or self
        return (dark.a, dark.b), (self.a, self.b), (light.a, light.b)


def spec(text: str) -> tuple[str, Tint | None, InkLook | None]:
    """What one field of a trial is drawn as: a manner's name, a manner
    with a tint of its own after a colon ("mid:0.012,-0.01": a, b; or
    the dark, the middle and the light tones' apart,
    "mid:0,0/0.012,-0.01/0.006,0", and after a fourth stroke how much
    the warm colours are turned towards yellow, ".../0.3"), and
    after a second colon a look of its own ("mid:0.012,0:-0.4,0.5,0":
    lightness, contrast, saturation as the frame's ``look`` has them,
    and its shadows where a fourth number is; "mid::0,0.5,0" leaves the
    tint the frame's). The manner can have numbers of its own
    ("glow+strong=0.6", :func:`manner`). ValueError where it
    names no manner or the numbers are not as many or out of range."""
    name, _, rest = text.partition(":")
    if name.partition("+")[0] not in MANNERS:
        raise ValueError(f"no such manner: {name!r} (there are {sorted(MANNERS)})")
    manner(name)
    moved, _, tuned_by = rest.partition(":")
    tint = look = None
    if moved:
        pairs = [pair.split(",") for pair in moved.split("/")]
        warm = float(pairs.pop()[0]) if len(pairs) == 4 and len(pairs[3]) == 1 else 0.0
        if len(pairs) not in (1, 3) or any(len(pair) != 2 for pair in pairs):
            raise ValueError(
                "a tint is a and b, or three such for dark/middle/light"
                f" and maybe how much warmer the warm colours are: {moved!r}"
            )
        shifts = [Shift(a=float(a), b=float(b)) for a, b in pairs]
        middle = shifts[len(shifts) // 2]
        tint = Tint(a=middle.a, b=middle.b, warm=warm)
        if len(shifts) == 3:
            tint = Tint(a=middle.a, b=middle.b, dark=shifts[0], light=shifts[2], warm=warm)
    if tuned_by:
        parts = tuned_by.split(",")
        if len(parts) not in (3, 4):
            raise ValueError(
                f"a look is lightness, contrast, saturation and maybe shadows: {tuned_by!r}"
            )
        look = InkLook(
            lightness=float(parts[0]),
            contrast=float(parts[1]),
            saturation=float(parts[2]),
            shadows=float(parts[3]) if len(parts) == 4 else 0.0,
        )
    return name, tint, look


#: The picture's lightness (OKLab) that few of its parts are under and
#: few over, in hundredths of them: its darkest and its lightest.
DARKEST, LIGHTEST = 1.0, 99.0
#: The panel's black is a little under the picture's darkest and its
#: white a little over its lightest: what is drawn there stays drawn.
UNDER, OVER = 0.9, 0.02
#: A picture with nothing dark is not given a black, nor one with nothing
#: light a white: black is at most this light in the picture and white at
#: least this light (a pale watercolour stays pale, a nocturne dark).
BLACK_MOST, WHITE_LEAST = 0.30, 0.80


def span(linear: np.ndarray, picture: np.ndarray | None = None) -> tuple[float, float]:
    """The lightnesses (OKLab) of ``linear`` that become the panel's black
    and its white: the picture's own darkest and lightest parts
    (``picture``: where on the canvas it is, None the whole of it). A
    panel whose black is a tenth of its white has no light to leave
    unused under a picture's darkest part."""
    light = linear_to_oklab(np.ascontiguousarray(linear[::4, ::4]))[..., 0]
    if picture is not None and picture[::4, ::4].any():
        light = light[picture[::4, ::4]]
    darkest, lightest = (float(v) for v in np.percentile(light, [DARKEST, LIGHTEST]))
    return min(UNDER * darkest, BLACK_MOST), max(min(lightest + OVER, 1.0), WHITE_LEAST)


#: A dark picture's dark tones opened (``Manner.opened``): the part of
#: the picture taken for its dark tones (a percentile of its lightness
#: between the ends of :func:`span`), where on the panel's scale they
#: are brought to, how many times lighter at most, and the most they are
#: opened (the dark tones' own gamma, ``ToneSettings.opened``). A
#: panel's black is a dark grey and the step from it to its next tone a
#: coarse one: a picture that is mostly dark had nine tenths of itself
#: in the panel's lowest tenth (Mateusz 2026-12-23 20:55 UTC, of five
#: dark works whole: "dół obrazu to prawie ciemna plama", "tło i ciemne
#: partie … za ciemne. Nic nie widać."), while one whose dark parts are
#: a door and a window has them as deep as the panel goes, as he chose
#: them (15:15 UTC; with them at 0.18 his Little Street was opened a
#: little too, 21:57 UTC: "chyba wolę opcję 1"). A figure against the
#: dark is dark by its painter's will, so never by more than so many
#: times (of a portrait opened all the way: "zdecydowanie 1. 2 jest
#: zbyt jasne, a kubrak blady").
OPEN_AT, OPEN_TO, OPEN_TIMES, OPEN_MOST = 10.0, 0.14, 2.0, 1.9

#: The place about a colour (``Manner.drawn``): the picture blurred by
#: the canvas's longer side over this.
DRAWN_ABOUT = 200.0


def opening(
    linear: np.ndarray, picture: np.ndarray | None, ends: tuple[float, float], top: float, by: float
) -> float:
    """The dark tones' gamma for a picture: more than 1 where its
    darkest tenth lies under :data:`OPEN_TO` of the way from ``ends``'
    black to its white (``top``: the white never from above that), so
    much of the way there as ``by`` says."""
    if by <= 0:
        return 1.0
    light = linear_to_oklab(np.ascontiguousarray(linear[::4, ::4]))[..., 0]
    if picture is not None and picture[::4, ::4].any():
        light = light[picture[::4, ::4]]
    white = min(ends[1], top)
    dark = float(np.percentile(light, OPEN_AT) - ends[0]) / max(white - ends[0], 1e-3)
    dark = min(max(dark, 0.01), 1.0)
    to = min(OPEN_TO, OPEN_TIMES * dark)
    if dark >= to:
        return 1.0
    aim = dark + min(by, 2.0) * (to - dark)
    low, high = 1.0, OPEN_MOST
    for _ in range(24):
        gamma = (low + high) / 2
        if float(opened_tones(np.array([dark], np.float32), gamma)[0]) < aim:
            low = gamma
        else:
            high = gamma
    return float(low)


def as_panel(canvas: np.ndarray, kind: Kind, flipped: bool = False) -> np.ndarray:
    """A canvas (indices, or a picture) turned from the way it is looked at
    to the way the panel's controller reads it."""
    out = canvas
    if (out.shape[1], out.shape[0]) != kind.native:
        out = np.rot90(out, k=1)
    if (out.shape[1], out.shape[0]) != kind.native:
        raise ValueError(f"a canvas of {canvas.shape} is not this panel's")
    if flipped:
        out = np.rot90(out, k=2)
    return np.ascontiguousarray(out)


def png(picture: np.ndarray) -> bytes:
    out = io.BytesIO()
    Image.fromarray(picture).save(out, "PNG")
    return out.getvalue()


@dataclass
class Inked:
    #: The canvas as it is looked at: indices into ``palette``.
    indices: np.ndarray
    palette: Palette
    #: The framed picture in its own colours (the app's view of it).
    original: np.ndarray

    def panel(self, kind: Kind, flipped: bool = False) -> np.ndarray:
        """The canvas as the panel's controller reads it. A canvas lying
        across the panel is turned a quarter to the left, the way the
        maker's own page turns a landscape picture; ``flipped``: the frame
        hangs the other way up."""
        return as_panel(self.indices, kind, flipped)

    def file(self, kind: Kind, flipped: bool = False) -> bytes:
        return bmp.encode(self.panel(kind, flipped), self.palette)

    def sent(self, kind: Kind, flipped: bool = False, dots: bool = False) -> bytes:
        """The picture for a frame whose maker's cloud dithers what it is
        sent (``Kind.pushed``), a PNG the panel's own way round: in its own
        colours, or (``dots``) dithered here, in the inks' pure colours."""
        return png(as_panel(self.dotted() if dots else self.original, kind, flipped))

    def dotted(self) -> np.ndarray:
        """The canvas in the inks' pure colours."""
        return self.palette.device_u8()[self.indices]

    def halves(self, kind: Kind, flipped: bool = False) -> bytes:
        """As :meth:`sent`, the left half in its own colours and the right
        one dithered here: whether the cloud leaves ready dots alone, and
        whose look better, is seen on the frame itself."""
        both = self.original.copy()
        middle = both.shape[1] // 2
        both[:, middle:] = self.dotted()[:, middle:]
        return png(as_panel(both, kind, flipped))

    def original_jpeg(self, quality: int = 88) -> bytes:
        out = io.BytesIO()
        Image.fromarray(self.original).save(out, "JPEG", quality=quality)
        return out.getvalue()

    def simulated(self) -> Image.Image:
        """About how the panel shows it (:func:`simulated`)."""
        return simulated(self.indices, self.palette)


def simulated(indices: np.ndarray, palette: Palette) -> Image.Image:
    """About how a panel of ``palette``'s inks shows ``indices``: the
    inks as they were measured, as light as a screen can show them with
    the paper's own tone kept (the paper is a cool grey beside a white)."""
    inks = palette.perceived_linear()
    inks = np.clip(inks / max(float(inks[palette.white_index()].max()), 1e-3), 0.0, 1.0)
    return Image.fromarray(linear_to_u8(inks.astype(np.float32))[indices])


def _drawn(
    linear: np.ndarray,
    plan: Plan,
    s: RenderSettings,
    palette: Palette,
    how: Manner,
    tint: Tint | None = None,
    greys: bool = False,
    look: InkLook | None = None,
) -> tuple[np.ndarray, np.ndarray]:
    """(ink indices, the framed picture in its own colours) of a canvas
    composed as ``plan`` says. ``greys``: three plain greys in a strip
    along its lower edge, drawn as the picture is (:data:`GREYS`).
    ``look``: a tuning ``s.tone`` does not have yet (:func:`tuned`)."""
    pal = palette.subset(s.inks)
    original = linear.copy()
    paint_mat(original, plan, palette.nominal(), s.layout.mat)
    ends = span(linear, ~plan.mat_mask())
    linear = sharpen(linear, s.sharpen)
    if greys:
        h, w = linear.shape[:2]
        top = h - max(8, round(h * GREY_STRIP))
        for k, level in enumerate(GREYS):
            field = np.float32(ends[0] + (ends[1] - ends[0]) * level)
            grey = oklab_to_linear(np.array([[[field, 0.0, 0.0]]], dtype=np.float32))[0, 0]
            at = slice(k * w // len(GREYS), (k + 1) * w // len(GREYS))
            linear[top:, at] = grey
            original[top:, at] = grey
    tone = how.toned(tuned(s.tone, look) if look is not None else s.tone)
    if how.opened > 0:
        wide = opening(linear, ~plan.mat_mask(), ends, tone.white_point, how.opened)
        tone = tone.model_copy(update={"opened": wide})
    moved = tint.three() if tint is not None else None
    warm = tint.warm if tint is not None else 0.0
    both = linear
    if how.drawn > 0:
        wide = max(linear.shape[:2]) / DRAWN_ABOUT
        both = np.concatenate([linear, cv2.GaussianBlur(linear, (0, 0), wide)], axis=-1)
    target = by_rows(
        lambda part: map_to_inks(
            part[..., :3],
            pal,
            tone,
            ends,
            how.given,
            how.plain,
            moved,
            how.coloured,
            warm,
            how.strong,
            how.tinged,
            how.muted,
            how.cool,
            how.blue,
            how.deep,
            how.spared,
            part[..., 3:] if how.drawn > 0 else None,
            how.drawn,
        ),
        both,
    )
    board = paint_mat(target, plan, pal, s.layout.mat)
    dark_board = board is not None and is_dark(board, pal)
    d = s.dither
    if max(how.fewest, how.grey) > 0 and d.method != "none":
        indices = covered(shared(target, pal, d, how), serpentine=d.serpentine)
    else:
        indices = _dither(target, pal, d)
    original_u8 = by_rows(linear_to_u8, original)
    for index, where in _marks(plan, s, pal, dark_board):
        indices[where] = index
        original_u8[where] = pal.device_u8()[index]
    return indices, np.asarray(original_u8)


def render(
    source: Source,
    settings: RenderSettings,
    canvas: tuple[int, int],
    palette: Palette,
    how: str = "",
    tint: Tint | None = None,
) -> Inked:
    """``source`` framed on ``canvas`` as ``settings`` say and dithered to
    ``palette``'s inks as they were measured, in the manner ``how`` names
    (:data:`MANNERS`) and with the frame's ``tint``, lettering and the
    mat's crease in pure ink."""
    linear, plan = _compose_one(load_image(source), settings, canvas=canvas)
    indices, original = _drawn(linear, plan, settings, palette, manner(how), tint or None)
    return Inked(indices=indices, palette=palette.subset(settings.inks), original=original)


def numbered(hows: Sequence[str]) -> bool:
    """Whether a trial of ``hows`` is the sheet of nine numbered fields
    (more than four, or any with a tint or a look of its own), not the
    four under their manners' letters."""
    return len(hows) > 4 or any(":" in text for text in hows)


#: A trial's letters: the side of the white field each stands in, over
#: the canvas's short side.
LETTER = 0.05
#: A trial of tints has three plain greys under each of its pictures,
#: where a cast shows first: how light they are between the picture's
#: darkest and lightest parts, and the strip's height over the field's.
GREYS = (0.3, 0.55, 0.8)
GREY_STRIP = 0.11
#: A trial has at most so many fields (three by three).
TRIAL_MOST = 9
#: A trial of several works has at most so many of them, a row each,
#: and so many ways side by side in a row.
TRIAL_WORKS, TRIAL_ACROSS = 3, 3


def trial(
    source: Source,
    settings: RenderSettings,
    canvas: tuple[int, int],
    palette: Palette,
    hows: tuple[str, ...] = TRIAL,
    tint: Tint | None = None,
    look: InkLook | None = None,
    further: Sequence[tuple[Source, RenderSettings]] = (),
    titled: str = "",
) -> Inked:
    """``source`` several times on one ``canvas``, each smaller and drawn
    another way (:func:`spec`), for him to say on the frame itself which
    looks right. Up to four: each at half the size, the manner's own
    letter in its corner (:func:`letter`; the first top left, the second
    top right, the others under them). More, or any with a tint or a
    look of its own: three by three at a third of the size, numbered
    from 1 along the rows, three plain greys under each picture.
    ``further``: other works under it, a row each, and the ways (up to
    three) side by side in every row under one number (Mateusz
    2026-12-22 16:30 UTC, of the nine: "Tak małe obrazki jak teraz
    utrudniają ocenę. Może po 2 na raz (w poziomie jeden obok drugiego.
    Na różnych dziełach."). ``tint`` and ``look``: the frame's, for a
    field that names none (the settings come without that look: each
    field is tuned here). The dither's dots are the panel's own in each,
    only the picture is smaller. ``titled``: a few signs in the sheet's
    top right corner, which sheet of a series it is ("3/8")."""
    from PIL import ImageDraw, ImageFont

    works = [(source, settings), *further][:TRIAL_WORKS]
    rows = len(works) > 1
    specs = [spec(text) for text in hows[: TRIAL_ACROSS if rows else TRIAL_MOST]]
    by_number = rows or numbered(hows[:TRIAL_MOST])
    across = len(specs) if rows else 3 if by_number else 2
    down = len(works) if rows else across
    w, h = canvas
    cell = (w // across, h // down)
    indices = np.full((h, w), palette.white_index(), dtype=np.uint8)
    original = np.full((h, w, 3), 255, dtype=np.uint8)
    side = max(24, round(min(w, h) * LETTER))
    font = ImageFont.load_default(size=round(side * 0.8))
    black, white = palette.black_index(), palette.white_index()
    for row, (picture, s) in enumerate(works):
        # A work of fewer inks (a drawing: black and white) is drawn of
        # those and written among the panel's.
        among = np.array([palette.names.index(n) for n in palette.subset(s.inks).names], np.uint8)
        linear, plan = _compose_one(load_image(picture), s, canvas=cell)
        for k, (name, moved, tuned_by) in enumerate(specs):
            part, own = _drawn(
                linear.copy(),
                plan,
                s,
                palette,
                manner(name),
                moved if moved is not None else tint or None,
                greys=by_number,
                look=tuned_by if tuned_by is not None else look,
            )
            at = (k, row) if rows else (k % across, k // across)
            x, y = at[0] * cell[0], at[1] * cell[1]
            indices[y : y + cell[1], x : x + cell[0]] = among[part]
            original[y : y + cell[1], x : x + cell[0]] = own
            field = Image.new("L", (side, side), 255)
            draw = ImageDraw.Draw(field)
            draw.fontmode = "1"  # black ink or white, no grey edge
            sign = str(k + 1) if by_number else letter(name)
            box = draw.textbbox((0, 0), sign, font=font)
            draw.text(
                ((side - box[2] - box[0]) / 2, (side - box[3] - box[1]) / 2),
                sign,
                fill=0,
                font=font,
            )
            dark = np.asarray(field) < 128
            corner = indices[y : y + side, x : x + side]
            corner[...] = np.where(dark, black, white)
            original[y : y + side, x : x + side] = palette.device_u8()[corner]
    # A white line between the fields.
    line = max(2, round(min(w, h) * 0.004))
    for k in range(1, down):
        a, b = k * cell[1] - line // 2, k * cell[1] + line - line // 2
        indices[a:b, :] = white
        original[a:b, :] = 255
    for k in range(1, across):
        a, b = k * cell[0] - line // 2, k * cell[0] + line - line // 2
        indices[:, a:b] = white
        original[:, a:b] = 255
    if titled:
        box = font.getbbox(titled)
        tag = Image.new("L", (int(box[2]) + side // 2, side), 255)
        draw = ImageDraw.Draw(tag)
        draw.fontmode = "1"
        draw.text((side // 4, (side - box[3] - box[1]) / 2), titled, fill=0, font=font)
        x = w - tag.width
        head = indices[:side, x : x + tag.width]
        head[...] = np.where(np.asarray(tag) < 128, black, white)
        original[:side, x : x + tag.width] = palette.device_u8()[head]
    return Inked(indices=indices, palette=palette, original=original)


def framed(
    source: Source,
    settings: RenderSettings,
    canvas: tuple[int, int],
    palette: Palette,
) -> np.ndarray:
    """``source`` framed on ``canvas`` in its own colours alone, as
    :attr:`Inked.original` has it, with nothing brought into the panel's
    range and nothing dithered: for the app to try a cut on."""
    s = settings
    linear, plan = _compose_one(load_image(source), s, canvas=canvas)
    pal = palette.subset(s.inks)
    nominal = palette.nominal()
    board = paint_mat(linear, plan, nominal, s.layout.mat)
    dark_board = board is not None and is_dark(board, nominal)
    out = by_rows(linear_to_u8, linear)
    for index, where in _marks(plan, s, pal, dark_board):
        out[where] = pal.device_u8()[index]
    return np.asarray(out)


def notice(lines: list[str], canvas: tuple[int, int], palette: Palette) -> Inked:
    """White paper with a few lines of black lettering in its middle: what
    a frame shows until its first picture is drawn."""
    from PIL import ImageDraw, ImageFont

    w, h = canvas
    img = Image.new("L", (w, h), 255)
    draw = ImageDraw.Draw(img)
    draw.fontmode = "1"  # no grey edges: black ink or white
    size = max(18, round(min(w, h) * 0.035))
    font = ImageFont.load_default(size=size)
    y = h // 2 - round(len(lines) * size * 0.8)
    for line in lines:
        width = draw.textlength(line, font=font)
        draw.text(((w - width) / 2, y), line, fill=0, font=font)
        y += round(size * 1.6)
    dark = np.asarray(img) < 128
    indices = np.full((h, w), palette.white_index(), dtype=np.uint8)
    indices[dark] = palette.black_index()
    original = palette.device_u8()[indices]
    return Inked(indices=indices, palette=palette, original=original)


def warm_up() -> None:
    """The dither compiled before a frame first asks (numba, once a start)."""
    from .kinds import OPENPAPER_L

    pal = OPENPAPER_L.palette
    flat = u8_to_linear(np.full((8, 8, 3), 128, dtype=np.uint8))
    _dither(flat, pal, RenderSettings().dither)
    covered(coverage(flat, pal.perceived_linear(), pal.black_index(), pal.white_index()))
