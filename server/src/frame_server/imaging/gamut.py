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


def within(
    lab: FloatArray,
    palette: Palette,
    knee: float,
    given: float = GIVEN,
    plain: bool = False,
    coloured: float = 0.0,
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
    drawing, a cloud stays the bare paper). ``knee`` as in
    :func:`compress_chroma`.
    """
    light, ab = greys(palette, plain=plain)
    lo, hi = float(light[0]), float(light[-1])

    def grey(at: FloatArray) -> FloatArray:
        return np.stack([np.interp(at, light, ab[:, k]) for k in (0, 1)], axis=-1).astype(
            np.float32
        )

    at = np.clip(lab[..., 0], lo, hi)
    own = grey(at)
    want = np.stack([at, lab[..., 1] + own[..., 0], lab[..., 2] + own[..., 1]], axis=-1)
    planes = hull_planes(palette.perceived_linear())
    if len(planes[0]) < 4:  # no volume: black, white and what is between
        return np.concatenate([at[..., None], own], axis=-1).astype(np.float32)
    middle = lo + MIDDLE * (hi - lo)
    gives: FloatArray | float = given
    if coloured > 0:
        share = np.clip(np.hypot(lab[..., 1], lab[..., 2]) / (coloured / 2) - 1.0, 0.0, 1.0)
        gives = (given * share * share * (3 - 2 * share)).astype(np.float32)
    down = np.where(at > middle, at - gives * (at - middle), at).astype(np.float32)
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
