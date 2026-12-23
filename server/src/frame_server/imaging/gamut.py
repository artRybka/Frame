"""Gamut of a dithered ink palette and mapping of colours into it.

Dithering mixes inks linearly in light, so the colours the panel can show
are the convex hull of the perceived ink colours in linear RGB. Asking the
ditherer for a colour outside that hull only produces noise (it chases an
error it can never pay back), so out-of-gamut colours are first pulled in
along constant OKLab lightness and hue.
"""

from __future__ import annotations

import itertools
from functools import lru_cache

import numpy as np

from .color import FloatArray, linear_to_oklab, oklab_to_linear
from .palette import Palette

_EPS = 1e-6

#: Where in a palette's range, from its black (0) to its white (1), a
#: light colour its inks cannot mix is drawn down to (:func:`within`).
MIDDLE = 0.55
#: How much of that way down a light colour is let for its colour's
#: sake: 0 keeps its lightness and gives its colour up, 1 goes all the
#: way to the middle.
GIVEN = 0.5


def hull_planes(points: FloatArray) -> tuple[FloatArray, FloatArray]:
    """Facet planes (normals, offsets) of the convex hull of a few 3-D points.

    Brute force over point triples; fine for a handful of inks. A point x is
    inside when ``normals @ x <= offsets`` for every plane.
    """
    pts = np.asarray(points, dtype=np.float64)
    normals, offsets = [], []
    for i, j, k in itertools.combinations(range(len(pts)), 3):
        n = np.cross(pts[j] - pts[i], pts[k] - pts[i])
        norm = np.linalg.norm(n)
        if norm < _EPS:
            continue
        n /= norm
        d = n @ pts[i]
        side = pts @ n - d
        if np.all(side <= _EPS):
            normals.append(n)
            offsets.append(d)
        elif np.all(side >= -_EPS):
            normals.append(-n)
            offsets.append(-d)
    return np.array(normals, dtype=np.float32), np.array(offsets, dtype=np.float32)


def inside(
    linear: FloatArray, planes: tuple[FloatArray, FloatArray], tol: float = 1e-4
) -> np.ndarray:
    normals, offsets = planes
    return np.all(linear @ normals.T <= offsets + tol, axis=-1)


@lru_cache(maxsize=16)
def chroma_limit_lut(palette: Palette, n_light: int = 64, n_hue: int = 96) -> tuple:
    """Max reachable OKLab chroma on an (L, hue) grid, by bisection."""
    planes = hull_planes(palette.perceived_linear())
    lab = palette.perceived_oklab()
    lo_l, hi_l = float(lab[:, 0].min()), float(lab[:, 0].max())
    light = np.linspace(lo_l, hi_l, n_light, dtype=np.float32)
    hue = np.linspace(0.0, 2 * np.pi, n_hue, endpoint=False, dtype=np.float32)
    ll, hh = np.meshgrid(light, hue, indexing="ij")
    lo = np.zeros_like(ll)
    if len(planes[0]) < 4:
        # Fewer than four non-coplanar inks (e.g. black + white): no volume,
        # treat the palette as achromatic.
        return light, lo
    hi = np.full_like(ll, 0.4)
    for _ in range(24):
        mid = (lo + hi) / 2
        probe = np.stack([ll, mid * np.cos(hh), mid * np.sin(hh)], axis=-1)
        ok = inside(oklab_to_linear(probe), planes)
        lo = np.where(ok, mid, lo)
        hi = np.where(ok, hi, mid)
    return light, lo.astype(np.float32)


def max_chroma(palette: Palette, light: FloatArray, hue: FloatArray) -> FloatArray:
    """Bilinear lookup of the gamut boundary chroma for each (L, hue)."""
    grid_l, lut = chroma_limit_lut(palette)
    n_light, n_hue = lut.shape
    lf = np.clip((light - grid_l[0]) / (grid_l[-1] - grid_l[0]), 0, 1) * (n_light - 1)
    hf = (np.mod(hue, 2 * np.pi) / (2 * np.pi)) * n_hue
    l0 = np.minimum(np.floor(lf).astype(int), n_light - 2)
    h0 = np.floor(hf).astype(int) % n_hue
    h1 = (h0 + 1) % n_hue
    tl, th = lf - l0, hf - np.floor(hf)
    top = lut[l0, h0] * (1 - th) + lut[l0, h1] * th
    bottom = lut[l0 + 1, h0] * (1 - th) + lut[l0 + 1, h1] * th
    return (top * (1 - tl) + bottom * tl).astype(np.float32)


def compress_chroma(lab: FloatArray, palette: Palette, knee: float) -> FloatArray:
    """Soft-compress chroma into the gamut at constant lightness and hue.

    Chroma below ``knee`` x boundary is untouched; above it is rolled off so
    the boundary is approached asymptotically. ``knee >= 1`` clips hard.
    """
    light, a, b = lab[..., 0], lab[..., 1], lab[..., 2]
    chroma = np.hypot(a, b)
    hue = np.arctan2(b, a)
    limit = np.maximum(max_chroma(palette, light, hue), 1e-5)
    ratio = chroma / limit
    if knee >= 1:
        new_ratio = np.minimum(ratio, 1.0)
    else:
        span = 1.0 - knee
        new_ratio = np.where(ratio <= knee, ratio, knee + span * np.tanh((ratio - knee) / span))
    scale = np.where(chroma > 1e-6, new_ratio * limit / np.maximum(chroma, 1e-6), 0.0)
    return np.stack([light, a * scale, b * scale], axis=-1).astype(np.float32)


@lru_cache(maxsize=32)
def greys(
    palette: Palette, n_light: int = 64, plain: bool = False
) -> tuple[FloatArray, FloatArray]:
    """(lightnesses, (a, b) at each): from the palette's black to its
    white, what its inks can mix nearest to a grey.

    Neither end of a panel is a grey (a Spectra 6's paper is a cool one,
    its black leans to violet), and a grey itself is to be mixed only
    between the two: the lightest and the darkest parts of a picture have
    to take the paper's and the black's own tone, everything between them
    is a grey as a colour chart would measure it.

    ``plain``: the black and the white ink alone, whatever tone their
    mixes have between the two (no dot of another ink in a grey)."""
    inks = palette.perceived_linear()
    planes = hull_planes(inks)
    lo, hi = palette.neutral_range()
    light = np.linspace(lo, hi, n_light, dtype=np.float32)
    # Black to white straight: where no grid point is among the mixes
    # (the ends, a palette with no volume), and never further from a grey.
    share = np.linspace(0.0, 1.0, 257, dtype=np.float32)[:, None]
    black, white = inks[palette.black_index()], inks[palette.white_index()]
    line = linear_to_oklab((black + (white - black) * share).astype(np.float32))
    out = np.stack([np.interp(light, line[:, 0], line[:, k]) for k in (1, 2)], axis=-1).astype(
        np.float32
    )
    if plain or len(planes[0]) < 4:
        return light, out
    step = np.linspace(-0.06, 0.06, 241, dtype=np.float32)
    a, b = np.meshgrid(step, step, indexing="ij")
    chroma = np.hypot(a, b)
    for i, at in enumerate(light):
        ok = inside(oklab_to_linear(np.stack([np.full_like(a, at), a, b], axis=-1)), planes)
        if ok.any():
            k = int(np.argmin(np.where(ok, chroma, np.inf)))
            if chroma.flat[k] < np.hypot(*out[i]):
                out[i] = (a.flat[k], b.flat[k])
    return light, out


#: The chroma (OKLab) from which a light colour the inks cannot mix is
#: itself drawn down towards where its hue is strong, and the chroma it
#: is drawn all of ``strong`` of the way at (:func:`within`): a lit
#: face has less than the first, the colour chart's orange more than
#: the second.
STRONG = (0.05, 0.125)
#: The hue (OKLab, degrees) about which a light colour is cool, and how
#: far either side of it anything is (:func:`within`'s ``cool``): the
#: blue ink's, a sky's; a red, an orange and a yellow are not.
COOL_AT, COOL_WIDE = 250.0, 90.0


#: How far a colour may be from the place about it and still give of
#: its lightness what that place gives (``within``'s ``about``): in its
#: colour (OKLab's a and b) and in its lightness, wholly up to the first
#: of each, not at all from the second. A wall's lighter and darker
#: strokes are of one colour; an orange stroke in a shawl is not of the
#: red about it and keeps its own orange (tried with one distance for
#: both: the shawl's strokes paled), and a cloud beside a tree is not of
#: the tree's place.
ABOUT, ABOUT_LIGHT = (0.015, 0.04), (0.08, 0.16)


def _step(lo: float, hi: float, x: FloatArray) -> FloatArray:
    t = np.clip((x - lo) / (hi - lo), 0.0, 1.0)
    return (t * t * (3 - 2 * t)).astype(np.float32)


#: How much of its hue's most chroma a lightness is to have to be where
#: that hue is strong (:func:`tips`).
TIP = 0.85


@lru_cache(maxsize=16)
def reach(palette: Palette, n_light: int = 64, n_hue: int = 96) -> tuple[FloatArray, FloatArray]:
    """(lightnesses, chroma at each and each hue): the most chroma
    (OKLab, about the true grey) ``palette``'s inks can mix of a hue at
    a lightness, looked for from the palette's own grey there
    (:func:`greys`) outwards. :func:`chroma_limit_lut` looks from the
    true grey, which a Spectra 6's inks cannot mix above the yellow
    ink's lightness: it has none of the light yellows."""
    light, ab = greys(palette, n_light)
    planes = hull_planes(palette.perceived_linear())
    hue = np.linspace(0.0, 2 * np.pi, n_hue, endpoint=False, dtype=np.float32)
    ll, hh = np.meshgrid(light, hue, indexing="ij")
    a0, b0 = ab[:, 0][:, None], ab[:, 1][:, None]
    lo = np.zeros_like(ll)
    hi = np.full_like(ll, 0.4)
    for _ in range(20):
        mid = (lo + hi) / 2
        probe = np.stack([ll, a0 + mid * np.cos(hh), b0 + mid * np.sin(hh)], axis=-1)
        ok = inside(oklab_to_linear(probe), planes)
        lo = np.where(ok, mid, lo)
        hi = np.where(ok, hi, mid)
    return light, np.hypot(a0 + lo * np.cos(hh), b0 + lo * np.sin(hh)).astype(np.float32)


@lru_cache(maxsize=16)
def tips(palette: Palette) -> FloatArray:
    """The lightness (OKLab) each hue is strong at among what
    ``palette``'s inks can mix, on :func:`reach`'s hues: the lightest
    that still has :data:`TIP` of the hue's most chroma (a yellow just
    under the yellow ink, an orange far below the paper), evened over
    the hues beside it (a table's own steps are not to show in a
    picture)."""
    light, most = reach(palette)
    enough = most >= TIP * most.max(0, keepdims=True)
    best = np.where(enough, light[:, None], -np.inf).max(0)
    return ((np.roll(best, 1) + 2 * best + np.roll(best, -1)) / 4).astype(np.float32)


def _between(table: FloatArray, hue: FloatArray) -> tuple[np.ndarray, np.ndarray, FloatArray]:
    n = table.shape[-1]
    at = np.mod(hue, 2 * np.pi) / (2 * np.pi) * n
    low = np.floor(at).astype(int) % n
    return low, (low + 1) % n, (at - np.floor(at)).astype(np.float32)


def tip(palette: Palette, hue: FloatArray) -> FloatArray:
    """:func:`tips` at each ``hue`` (radians), read between the table's."""
    table = tips(palette)
    low, high, part = _between(table, hue)
    return (table[low] * (1 - part) + table[high] * part).astype(np.float32)


def reached(palette: Palette, light: FloatArray, hue: FloatArray) -> FloatArray:
    """:func:`reach` at each (lightness, hue), read between the table's."""
    grid, most = reach(palette)
    n = len(grid)
    lf = np.clip((light - grid[0]) / (grid[-1] - grid[0]), 0, 1) * (n - 1)
    l0 = np.minimum(np.floor(lf).astype(int), n - 2)
    tl = (lf - l0).astype(np.float32)
    low, high, part = _between(most, hue)
    under = most[l0, low] * (1 - part) + most[l0, high] * part
    over = most[l0 + 1, low] * (1 - part) + most[l0 + 1, high] * part
    return (under * (1 - tl) + over * tl).astype(np.float32)


def within(
    lab: FloatArray,
    palette: Palette,
    knee: float,
    given: float = GIVEN,
    plain: bool = False,
    coloured: float = 0.0,
    strong: float = 0.0,
    tinged: float = 0.0,
    cool: float = 0.0,
    about: FloatArray | None = None,
    drawn: float = 0.0,
) -> FloatArray:
    """OKLab colours brought to what ``palette``'s inks can mix, the
    colours as they are measured and not as beside the panel's paper.

    A grey is the panel's own nearest to one at its lightness
    (:func:`greys`), so white is the bare paper and black the black ink.
    A colour the inks cannot mix goes towards that grey; a light one
    towards a grey a little darker (``given`` of the way to the range's
    :data:`MIDDLE`), giving up some of its lightness to keep its colour:
    the paper is the lightest there is and a cool grey, and a warm light
    colour drawn at its own lightness is that paper with a few dots.
    ``coloured``: only a colour of so much chroma gives all of that, one
    of half as much nothing (a lit face keeps its colour and its
    drawing, a cloud stays the bare paper). ``cool``: the chroma a cool
    colour gives all of it at (:data:`COOL_AT`), where that is another
    than ``coloured``: the paper is itself a pale blue, a light blue of
    little colour was the paper with a few dots long before a light red
    was, and with one number for both the red went on as a pale mauve
    where the blue had ended (Mateusz 2026-12-22 23:35 UTC: "Chyba
    błękit kończy się za wcześnie"; 23:50, of both at the blue's:
    "gradient czerwony chyba za daleko sięga?"). ``knee`` as in
    :func:`compress_chroma`.

    ``strong``: a light colour goes down towards where its own hue is
    strongest (:func:`tips`: a yellow is strongest nearly as light as
    the paper, an orange far below it) and not to the range's middle,
    and one of much colour that the inks cannot mix at its lightness
    (:data:`STRONG`) is itself drawn so
    much of the way down there: the chart's orange is an orange of red
    and yellow ink, not the paper with some of both. ``tinged``: a colour
    of so much chroma no longer takes the grey's own tone at its
    lightness, one of half as much all of it (the black ink's violet in
    a brick made it a red, the paper's cyan in a light yellow called for
    green ink).

    ``about``: the colours of the place about each one (the picture
    blurred), and ``drawn``: how much of what a colour gives of its
    lightness is what the place about it would give, where the two are
    alike (:data:`ABOUT`). A light warm wall drawn darker for its colour
    had every tone of it at one lightness, and its drawing was gone
    (Mateusz 2026-12-23 20:55 UTC, of a boulevard in the sun: "trochę
    detali, rysunku ginie w jasnych partiach"); drawn as light as it is
    it kept its drawing and was pale (23:10 UTC: "na chuście brakuje
    pomarańczu. Podobnie na karcie. Za blado.", "mniejsza spójność i
    niskie nasycenie?"). Lowered by what its place gives, the wall is
    as dark and as coloured as it was and its lighter and darker
    strokes are as far apart as in the picture.
    """
    light, ab = greys(palette, plain=plain)
    lo, hi = float(light[0]), float(light[-1])

    def grey(at: FloatArray) -> FloatArray:
        return np.stack([np.interp(at, light, ab[:, k]) for k in (0, 1)], axis=-1).astype(
            np.float32
        )

    at = np.clip(lab[..., 0], lo, hi)
    planes = hull_planes(palette.perceived_linear())
    if len(planes[0]) < 4:  # no volume: black, white and what is between
        return np.concatenate([at[..., None], grey(at)], axis=-1).astype(np.float32)
    chroma = np.hypot(lab[..., 1], lab[..., 2]).astype(np.float32)

    def given_up(of: FloatArray) -> tuple[FloatArray | float, FloatArray | float]:
        """What a colour gives of its lightness: for being of much
        colour (``strong``), and then for the way to its grey."""
        was = np.clip(of[..., 0], lo, hi)
        much_colour = np.hypot(of[..., 1], of[..., 2]).astype(np.float32)
        middle: FloatArray | float = lo + MIDDLE * (hi - lo)
        first: FloatArray | float = 0.0
        if strong > 0:
            hue = np.arctan2(of[..., 2], of[..., 1])
            middle = tip(palette, hue)
            limit = np.maximum(reached(palette, was, hue), 1e-4)
            # Only one the inks cannot mix as light as it is.
            past = _step(1.0, 1.5, (much_colour / limit).astype(np.float32))
            much = np.float32(strong) * _step(*STRONG, much_colour) * past
            first = np.where(was > middle, much * (was - middle), 0.0).astype(np.float32)
        lower = was - first
        gives: FloatArray | float = given
        if coloured > 0:
            from_: FloatArray | float = coloured
            if cool > 0:
                off = np.degrees(np.arctan2(of[..., 2], of[..., 1])) - COOL_AT
                off = (off + 180.0) % 360.0 - 180.0
                is_cool = np.cos(np.pi / 2 * np.clip(off / COOL_WIDE, -1, 1)) ** 2
                from_ = (coloured + (cool - coloured) * is_cool).astype(np.float32)
            t = np.clip((much_colour - from_ / 2) / (from_ / 2), 0.0, 1.0)
            gives = (given * t * t * (3 - 2 * t)).astype(np.float32)
        then = np.where(lower > middle, gives * (lower - middle), 0.0).astype(np.float32)
        return first, then

    first, then = given_up(lab)
    if about is not None and drawn > 0:
        apart = np.hypot(lab[..., 1] - about[..., 1], lab[..., 2] - about[..., 2])
        alike = (1.0 - _step(*ABOUT, apart.astype(np.float32))) * (
            1.0 - _step(*ABOUT_LIGHT, np.abs(lab[..., 0] - about[..., 0]).astype(np.float32))
        )
        by = (np.float32(drawn) * alike).astype(np.float32)
        its_first, its_then = given_up(about)
        first = np.asarray(first + by * (its_first - first), dtype=np.float32)
        then = np.asarray(then + by * (its_then - then), dtype=np.float32)
    at = np.clip(at - first, lo, hi).astype(np.float32)
    own = grey(at)
    if tinged > 0:
        own = own * (1.0 - _step(tinged / 2, tinged, chroma))[..., None]
    want = np.stack([at, lab[..., 1] + own[..., 0], lab[..., 2] + own[..., 1]], axis=-1)
    down = np.clip(at - then, lo, hi).astype(np.float32)
    centre = np.concatenate([down[..., None], grey(down)], axis=-1)
    way = want - centre
    # How far along the way from the grey the inks reach, looked for a
    # little past the colour itself (the knee starts before the edge).
    far = 1.0 / knee if 0.0 < knee < 1.0 else 1.0
    near = np.zeros(at.shape, dtype=np.float32)
    beyond = np.full(at.shape, far, dtype=np.float32)
    for _ in range(16):
        mid = (near + beyond) / 2
        ok = inside(oklab_to_linear(centre + way * mid[..., None]), planes)
        near = np.where(ok, mid, near)
        beyond = np.where(ok, beyond, mid)
    edge = np.maximum(near, 1e-4)
    ratio = 1.0 / edge
    if knee >= 1 or knee <= 0:
        new_ratio = np.minimum(ratio, 1.0)
    else:
        rest = 1.0 - knee
        new_ratio = np.where(ratio <= knee, ratio, knee + rest * np.tanh((ratio - knee) / rest))
    return (centre + way * (new_ratio * edge)[..., None]).astype(np.float32)
