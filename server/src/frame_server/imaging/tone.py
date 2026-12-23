"""Tone and gamut mapping from a display-referred image onto the panel.

The panel's white is a light grey and its inks are dark and muted, so a
source image has to be squeezed into a much smaller colour volume before
dithering. All curves operate on OKLab lightness L in [0, 1]; chroma is
handled separately so hue is preserved.
"""

from __future__ import annotations

from typing import Literal

import numpy as np
from pydantic import BaseModel, ConfigDict, Field

from .color import FloatArray, linear_to_oklab, oklab_to_linear
from .gamut import GIVEN, compress_chroma, within
from .palette import Palette


class ToneSettings(BaseModel):
    model_config = ConfigDict(validate_assignment=True)

    exposure: float = Field(0.0, ge=-3, le=3, description="EV stops applied in linear light")
    gamma: float = Field(1.0, gt=0.2, le=3, description=">1 brightens midtones")
    shadows: float = Field(0.0, ge=-1, le=1, description=">0 lifts shadow detail")
    highlights: float = Field(0.0, ge=-1, le=1, description=">0 recovers highlight detail")
    toe: float = Field(
        0.0, ge=-1, le=1, description=">0 lifts the darkest parts alone, the middle tones stay"
    )
    opened: float = Field(
        1.0,
        ge=1.0,
        le=3.0,
        description="the dark tones' own gamma: >1 opens them, the light ones stay",
    )
    shoulder: float = Field(
        0.0, ge=-1, le=1, description=">0 lifts the lightest parts alone, the middle tones stay"
    )
    contrast: float = Field(1.0, gt=0.2, le=3, description="S-curve strength, 1 = neutral")
    saturation: float = Field(1.0, ge=0, le=3)
    compress_range: bool = Field(
        True, description="Map black..white onto the panel's real black..white"
    )
    gamut_knee: float = Field(
        0.75,
        ge=0.0,
        le=1.0,
        description="Fraction of the panel gamut boundary where chroma roll-off starts; 1 = clip",
    )
    # Passthrough only (the panel dithers): corrections for its own colour mapping.
    white_point: float = Field(
        1.0, ge=0.5, le=1.0, description="Source lightness that becomes paper white"
    )
    highlight_chroma: float = Field(
        1.0,
        ge=0.0,
        le=2.0,
        description="Chroma factor in the light parts; <1 keeps the panel from"
        " dotting them with blue and green",
    )
    tint: float = Field(0.0, ge=-0.05, le=0.05, description="OKLab a shift: >0 magenta, <0 green")
    temperature: float = Field(0.0, ge=-0.05, le=0.05, description="OKLab b shift: >0 warmer")
    tint_region: Literal["all", "highlights", "neutral"] = Field(
        "all", description="Where tint and temperature apply"
    )


# Light parts for highlight_chroma and tint_region="highlights": a ramp in OKLab L.
HIGHLIGHT_RAMP = (0.55, 0.9)
# tint_region="neutral": full shift on greys, fading out by this chroma.
NEUTRAL_CHROMA = 0.06


def _bump(x: FloatArray, peak: float) -> FloatArray:
    """Smooth bump that is 0 at x=0 and x=1, with maximum 1 at ``peak``."""
    if peak < 0.5:  # L (1-L)^2, peak at 1/3
        return (27 / 4) * x * (1 - x) ** 2
    return (27 / 4) * x**2 * (1 - x)  # peak at 2/3


def _toe(x: FloatArray) -> FloatArray:
    """A bump of the darkest tones alone: 0 at x=0, 1 at a seventh, a
    twelfth of that by the middle tones (``shadows``' own bump is still
    three quarters there: lifting a picture's shadows by it took the blue
    out of its sky, Mateusz's fifth sheet of 2026-12-22)."""
    return (7**7 / 6**6) * x * (1 - x) ** 6


def _s_curve(x: FloatArray, strength: float) -> FloatArray:
    lo = 0.5 * (2 * x) ** strength
    hi = 1 - 0.5 * (2 * (1 - x)) ** strength
    return np.where(x < 0.5, lo, hi)


#: The tone ``ToneSettings.opened`` ends at: the dark tones alone are
#: opened, less and less up to it, and the middle tones stay where they
#: were. Given way over most of the scale it lifted them too, and a
#: colour lifted is a colour ``muted`` (Mateusz 2026-12-23 21:57 UTC, of
#: a still life so opened: "homar stracił na czerwieni. Jest za blady i
#: płaski", "trochę brakuje kontrastu?").
OPENED = 0.5


def opened(x: FloatArray, gamma: float) -> FloatArray:
    """Tones with the dark ones under :data:`OPENED` opened by their own
    ``gamma``."""
    return x + (x ** (1.0 / gamma) - x) * np.clip(1.0 - x / OPENED, 0.0, 1.0) ** 2


def tone_curve(lightness: FloatArray, s: ToneSettings) -> FloatArray:
    x = np.clip(lightness, 0.0, 1.0)
    if s.gamma != 1.0:
        x = x ** (1.0 / s.gamma)
    if s.opened != 1.0:
        x = opened(x, s.opened)
    if s.shadows:
        x = x + 0.25 * s.shadows * _bump(x, 1 / 3)
    if s.highlights:
        x = x - 0.25 * s.highlights * _bump(x, 2 / 3)
    if s.toe:
        x = x + 0.25 * s.toe * _toe(x)
    if s.shoulder:
        x = x + 0.25 * s.shoulder * _toe(1.0 - x)
    x = np.clip(x, 0.0, 1.0)
    if s.contrast != 1.0:
        x = _s_curve(x, s.contrast)
    return x.astype(np.float32)


def map_to_panel(linear: FloatArray, palette: Palette, s: ToneSettings) -> FloatArray:
    """Source linear RGB (white = 1) -> target linear RGB in perceived panel space."""
    rgb = linear * np.float32(2.0**s.exposure) if s.exposure else linear
    lab = linear_to_oklab(np.clip(rgb, 0.0, None))
    light = tone_curve(lab[..., 0], s)

    if s.compress_range:
        lo, hi = palette.neutral_range()
        light = lo + (hi - lo) * light

    mapped = np.stack([light, lab[..., 1] * s.saturation, lab[..., 2] * s.saturation], axis=-1)
    mapped = compress_chroma(mapped, palette, s.gamut_knee)
    out = oklab_to_linear(mapped)
    return np.clip(out, 0.0, 1.0).astype(np.float32)


#: A further frame's tint fades out between these lightnesses of the
#: picture as toned (0 its darkest, 1 the bare paper).
TINT_BARE = (0.9, 1.0)
#: Its dark tones' tint gives way to the middle tones' between these, the
#: middle tones' to the light tones' over :data:`HIGHLIGHT_RAMP`.
TINT_DARK = (0.0, 0.4)
#: The warm colours turned towards yellow (``map_to_inks``'s ``warm``):
#: the hue (OKLab, degrees) they are turned most at, an orange between
#: the red ink's and the yellow's, and how far either side of it
#: anything is turned at all (a magenta and a green are not).
WARM_AT, WARM_WIDE = 55.0, 60.0
#: And how light (as the picture is toned) a colour is to be turned: not
#: at all under the first, wholly from the second. A light orange is a
#: few yellow and red dots in the paper; a brick is red ink with little
#: paper between, and turned as far it was an orange wall (Mateusz
#: 2026-12-22 22:49 UTC, of his Little Street: "Jest zdecydowanie zbyt
#: pomarańczowo na cegle.").
WARM_LIGHT = (0.45, 0.75)
#: The light cool colours turned towards blue (``map_to_inks``'s
#: ``blue``): the hue they are turned most at, a pale sky's and a
#: cloud's shade, between the green ink's side and the blue ink's, how
#: far either side of it, and how light a colour is to be turned (a
#: foliage's green and a deep water's are as they were).
BLUE_AT, BLUE_WIDE = 220.0, 50.0
BLUE_LIGHT = (0.5, 0.8)
#: A dark colour drawn lighter for its colour (``map_to_inks``'s
#: ``deep``): how dark it is to be (the panel's scale as toned), how
#: much chroma makes it a colour and not a dark grey, and the level it
#: is lifted towards. Next to the black ink there is nothing but that
#: ink's own violet: a dark green is a green only where green ink has
#: room beside the black.
DEEP_LIGHT = (0.0, 0.4)
DEEP_COLOUR = (0.008, 0.03)
DEEP_TO = 0.4

#: A tint: so much of OKLab's a and b for the dark, the middle and the
#: light tones.
Moved = tuple[tuple[float, float], tuple[float, float], tuple[float, float]]


def map_to_inks(
    linear: FloatArray,
    palette: Palette,
    s: ToneSettings,
    span: tuple[float, float] = (0.0, 1.0),
    given: float = GIVEN,
    plain: bool = False,
    moved: Moved | None = None,
    coloured: float = 0.0,
    warm: float = 0.0,
    strong: float = 0.0,
    tinged: float = 0.0,
    muted: float = 0.0,
    cool: float = 0.0,
    blue: float = 0.0,
    deep: float = 0.0,
    spared: float = 0.0,
    about: FloatArray | None = None,
    drawn: float = 0.0,
) -> FloatArray:
    """Source linear RGB -> what a panel dithered whole to ``palette``'s
    measured inks is to show of it, in linear RGB as a colour chart beside
    the panel would measure it. ``span``: the source's OKLab lightnesses
    that become the panel's black and its white, the white never from
    above ``s.white_point``; the light parts keep ``s.highlight_chroma``
    of their colour (both as :func:`grade_for_panel` has them for a
    panel that dithers itself). ``given``, ``plain`` and ``coloured``:
    how a colour is brought to what the inks can mix
    (:func:`gamut.within`).
    ``moved`` moves every colour by so much of OKLab's a and b (towards
    magenta, towards yellow), found by eye on the frame itself: one
    shift for the dark tones, one for the middle and one for the light
    (as the picture is toned, :data:`TINT_DARK`, :data:`HIGHLIGHT_RAMP`),
    less and less of it over the lightest parts (:data:`TINT_BARE`): the
    bare paper stays bare, a warmer white would be yellow dots in it.
    ``warm``: the light reds, oranges and skin turned towards yellow by
    so much of their own colour (:data:`WARM_AT`, :data:`WARM_LIGHT`),
    also found by eye: a few
    yellow dots in the paper show less than the red ones among them, and
    a light orange came out a pale pink. A grey, a sky and a green are
    as they were. ``muted``: how much of its colour a colour drawn
    lighter than it is loses, 1 keeping its chroma for its lightness (a
    panel's black is a dark grey: a dark brick lifted with it and as
    coloured as it was looked a brighter colour, Mateusz 2026-12-22
    23:07 UTC: "Powinna być bardziej stonowana"). ``strong`` and
    ``tinged`` and ``cool`` as :func:`gamut.within` has them. ``blue``:
    the light cool colours turned towards blue by so much of their own
    colour (:data:`BLUE_AT`, :data:`BLUE_LIGHT`): a pale sky and a
    cloud's shade lie between the green ink and the blue, and the green
    ink's dots in them look green (Mateusz 2026-12-23, of a landscape's
    clouds: "cienie na chmurach są zielonkawe"; 15:10 UTC, of a tint
    towards magenta: "nadal zostało trochę zieleni w cieniach chmur").
    ``deep``: how far a dark colour is drawn lighter for its colour and
    kept from ``muted`` (:data:`DEEP_LIGHT`, :data:`DEEP_COLOUR`,
    :data:`DEEP_TO`; a dark grey stays as dark as it was), and
    ``spared``: the chroma a colour is no longer ``muted`` at, one of
    half as much wholly (Mateusz 2026-12-23 16:42 UTC, of a portrait
    and a landscape whole in what his sheets had settled on: "trochę za
    mało zieleni w tle (za ciemne tło) i kubrak za mało czerwony?", "za
    ciemno w cieniach": a dark green background was the black ink's
    violet, a meadow's shadows black, and a red jacket had lost half
    its red with the brick it was muted for). ``about``: the same
    picture blurred, and ``drawn``: how much of the lightness a colour
    gives up is what the place about it gives (:func:`gamut.within`)."""
    lo, hi = palette.neutral_range()

    def toned(linear: FloatArray) -> FloatArray:
        return _toned(linear, s, span, (lo, hi), moved, warm, muted, blue, deep, spared)

    near = toned(about) if about is not None and drawn > 0 else None
    out = oklab_to_linear(
        within(
            toned(linear),
            palette,
            s.gamut_knee,
            given,
            plain,
            coloured,
            strong,
            tinged,
            cool,
            near,
            drawn,
        )
    )
    return np.clip(out, 0.0, 1.0).astype(np.float32)


def _toned(
    linear: FloatArray,
    s: ToneSettings,
    span: tuple[float, float],
    panel: tuple[float, float],
    moved: Moved | None,
    warm: float,
    muted: float,
    blue: float,
    deep: float,
    spared: float,
) -> FloatArray:
    """A picture toned for a panel dithered whole, in OKLab, before it
    is brought to what the inks can mix (:func:`map_to_inks`)."""
    lo, hi = panel
    rgb = linear * np.float32(2.0**s.exposure) if s.exposure else linear
    lab = linear_to_oklab(np.clip(rgb, 0.0, None))
    top = min(span[1], s.white_point)
    lightness = (lab[..., 0] - np.float32(span[0])) / np.float32(max(top - span[0], 1e-3))
    light = tone_curve(lightness, s)
    a, b = lab[..., 1] * s.saturation, lab[..., 2] * s.saturation
    chroma = np.hypot(a, b)
    lifted: FloatArray | float = 0.0
    if deep:
        lifted = (
            np.float32(deep)
            * (1.0 - _smoothstep(*DEEP_LIGHT, light))
            * _smoothstep(*DEEP_COLOUR, chroma)
        )
    if muted:
        drawn = np.float32(lo) + np.float32(hi - lo) * light
        kept = np.clip(lab[..., 0] / np.maximum(drawn, 1e-3), 0.0, 1.0) ** np.float32(muted)
        kept = 1.0 - (1.0 - kept) * (1.0 - lifted)
        if spared:
            kept = kept + (1.0 - kept) * _smoothstep(spared / 2, spared, chroma)
        a, b = a * kept, b * kept
    if deep:
        light = (light + lifted * np.maximum(np.float32(DEEP_TO) - light, 0.0)).astype(np.float32)
    if s.highlight_chroma != 1.0:
        factor = 1.0 + (s.highlight_chroma - 1.0) * _smoothstep(*HIGHLIGHT_RAMP, light)
        a, b = a * factor, b * factor
    if warm:
        off = (np.degrees(np.arctan2(b, a)) - WARM_AT) / WARM_WIDE
        turned = np.cos(np.pi / 2 * np.clip(off, -1, 1)) ** 2 * _smoothstep(*WARM_LIGHT, light)
        b = b + np.float32(warm) * np.hypot(a, b) * turned
    if blue:
        off = (np.degrees(np.arctan2(b, a)) % 360.0 - BLUE_AT) / BLUE_WIDE
        turned = np.cos(np.pi / 2 * np.clip(off, -1, 1)) ** 2 * _smoothstep(*BLUE_LIGHT, light)
        a = a + np.float32(blue) * np.hypot(a, b) * turned
    if moved is not None and any(v for pair in moved for v in pair):
        dark = 1.0 - _smoothstep(*TINT_DARK, light)
        lit = _smoothstep(*HIGHLIGHT_RAMP, light)
        parts = (dark, 1.0 - dark - lit, lit)
        bare = 1.0 - _smoothstep(*TINT_BARE, light)
        a = (
            a
            + sum(np.float32(pair[0]) * part for pair, part in zip(moved, parts, strict=True))
            * bare
        )
        b = (
            b
            + sum(np.float32(pair[1]) * part for pair, part in zip(moved, parts, strict=True))
            * bare
        )
    return np.stack([lo + (hi - lo) * light, a, b], axis=-1).astype(np.float32)


def _smoothstep(lo: float, hi: float, x: FloatArray) -> FloatArray:
    t = np.clip((x - lo) / (hi - lo), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def grade_for_panel(linear: FloatArray, s: ToneSettings) -> FloatArray:
    """Passthrough: adjust the picture, leave range, gamut and dithering to the panel.

    Tuned by eye on the EM32DX (docs/EXPERIMENTS.md, E14): its own mapping
    turns light, slightly coloured areas into blue and green dots, and greys
    lean green, so light parts are pulled to paper white and muted, and greys
    can be nudged the other way.
    """
    rgb = linear * np.float32(2.0**s.exposure) if s.exposure else linear
    lab = linear_to_oklab(np.clip(rgb, 0.0, None))
    light = tone_curve(np.clip(lab[..., 0] / s.white_point, 0.0, 1.0), s)
    a, b = lab[..., 1] * s.saturation, lab[..., 2] * s.saturation
    highlight = _smoothstep(*HIGHLIGHT_RAMP, light)
    if s.highlight_chroma != 1.0:
        factor = 1.0 + (s.highlight_chroma - 1.0) * highlight
        a, b = a * factor, b * factor
    if s.tint or s.temperature:
        if s.tint_region == "highlights":
            weight = highlight
        elif s.tint_region == "neutral":
            weight = np.clip(1.0 - np.hypot(a, b) / NEUTRAL_CHROMA, 0.0, 1.0)
        else:
            weight = np.ones_like(light)
        a, b = a + s.tint * weight, b + s.temperature * weight
    out = oklab_to_linear(np.stack([light, a, b], axis=-1))
    return np.clip(out, 0.0, 1.0).astype(np.float32)
