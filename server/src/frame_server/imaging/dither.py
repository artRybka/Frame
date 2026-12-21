"""Error-diffusion dithering onto an arbitrary small palette.

Error is accumulated in linear light (inks mix like light on the paper);
the nearest ink is picked either in OKLab (perceptual, default) or in
linear RGB. Kernels are the classic ones; serpentine scanning and error
clamping keep "worms" and colour bleeding in check.
"""

from __future__ import annotations

from enum import StrEnum
from functools import lru_cache

import numba
import numpy as np

from .color import OKLAB_M1, OKLAB_M2, FloatArray, linear_to_oklab


class Kernel(StrEnum):
    FLOYD_STEINBERG = "floyd-steinberg"
    ATKINSON = "atkinson"
    JARVIS = "jarvis"
    STUCKI = "stucki"
    BURKES = "burkes"
    SIERRA = "sierra"
    SIERRA_LITE = "sierra-lite"


# (dy, dx, weight) relative to the current pixel, for left-to-right scanning.
_KERNELS: dict[Kernel, tuple[list[tuple[int, int, float]], float]] = {
    Kernel.FLOYD_STEINBERG: ([(0, 1, 7), (1, -1, 3), (1, 0, 5), (1, 1, 1)], 16),
    # Atkinson diffuses only 6/8 of the error: crisper, more contrast, loses
    # some shadow/highlight detail. Good for illustrations.
    Kernel.ATKINSON: (
        [(0, 1, 1), (0, 2, 1), (1, -1, 1), (1, 0, 1), (1, 1, 1), (2, 0, 1)],
        8,
    ),
    Kernel.JARVIS: (
        [
            (0, 1, 7), (0, 2, 5),
            (1, -2, 3), (1, -1, 5), (1, 0, 7), (1, 1, 5), (1, 2, 3),
            (2, -2, 1), (2, -1, 3), (2, 0, 5), (2, 1, 3), (2, 2, 1),
        ],
        48,
    ),
    Kernel.STUCKI: (
        [
            (0, 1, 8), (0, 2, 4),
            (1, -2, 2), (1, -1, 4), (1, 0, 8), (1, 1, 4), (1, 2, 2),
            (2, -2, 1), (2, -1, 2), (2, 0, 4), (2, 1, 2), (2, 2, 1),
        ],
        42,
    ),
    Kernel.BURKES: (
        [(0, 1, 8), (0, 2, 4), (1, -2, 2), (1, -1, 4), (1, 0, 8), (1, 1, 4), (1, 2, 2)],
        32,
    ),
    Kernel.SIERRA: (
        [
            (0, 1, 5), (0, 2, 3),
            (1, -2, 2), (1, -1, 4), (1, 0, 5), (1, 1, 4), (1, 2, 2),
            (2, -1, 2), (2, 0, 3), (2, 1, 2),
        ],
        32,
    ),
    Kernel.SIERRA_LITE: ([(0, 1, 2), (1, -1, 1), (1, 0, 1)], 4),
}  # fmt: skip


def kernel_arrays(kernel: Kernel) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    taps, divisor = _KERNELS[Kernel(kernel)]
    dy = np.array([t[0] for t in taps], dtype=np.int64)
    dx = np.array([t[1] for t in taps], dtype=np.int64)
    w = np.array([t[2] / divisor for t in taps], dtype=np.float32)
    return dy, dx, w


@numba.njit(cache=True, inline="always")
def _oklab(r: float, g: float, b: float, m1: np.ndarray, m2: np.ndarray) -> tuple:
    r, g, b = max(r, 0.0), max(g, 0.0), max(b, 0.0)
    l_ = (m1[0, 0] * r + m1[0, 1] * g + m1[0, 2] * b) ** (1 / 3)
    m_ = (m1[1, 0] * r + m1[1, 1] * g + m1[1, 2] * b) ** (1 / 3)
    s_ = (m1[2, 0] * r + m1[2, 1] * g + m1[2, 2] * b) ** (1 / 3)
    return (
        m2[0, 0] * l_ + m2[0, 1] * m_ + m2[0, 2] * s_,
        m2[1, 0] * l_ + m2[1, 1] * m_ + m2[1, 2] * s_,
        m2[2, 0] * l_ + m2[2, 1] * m_ + m2[2, 2] * s_,
    )


@numba.njit(cache=True)
def _diffuse(
    img: np.ndarray,
    pal_lin: np.ndarray,
    pal_match: np.ndarray,
    match_oklab: bool,
    dy: np.ndarray,
    dx: np.ndarray,
    w: np.ndarray,
    serpentine: bool,
    clamp_lo: float,
    clamp_hi: float,
    m1: np.ndarray,
    m2: np.ndarray,
    only: np.ndarray,
) -> np.ndarray:
    h, wd, _ = img.shape
    out = np.zeros((h, wd), dtype=np.uint8)
    buf = img.copy()
    n = pal_lin.shape[0]
    for y in range(h):
        reverse = serpentine and (y % 2 == 1)
        for i in range(wd):
            x = wd - 1 - i if reverse else i
            if not only[y, x]:
                continue
            r = min(max(buf[y, x, 0], clamp_lo), clamp_hi)
            g = min(max(buf[y, x, 1], clamp_lo), clamp_hi)
            b = min(max(buf[y, x, 2], clamp_lo), clamp_hi)
            if match_oklab:
                c0, c1, c2 = _oklab(r, g, b, m1, m2)
            else:
                c0, c1, c2 = r, g, b
            best = 0
            best_d = 1e30
            for k in range(n):
                d0 = c0 - pal_match[k, 0]
                d1 = c1 - pal_match[k, 1]
                d2 = c2 - pal_match[k, 2]
                d = d0 * d0 + d1 * d1 + d2 * d2
                if d < best_d:
                    best_d = d
                    best = k
            out[y, x] = best
            er = r - pal_lin[best, 0]
            eg = g - pal_lin[best, 1]
            eb = b - pal_lin[best, 2]
            for t in range(dy.shape[0]):
                yy = y + dy[t]
                xx = x - dx[t] if reverse else x + dx[t]
                if yy < h and 0 <= xx < wd and only[yy, xx]:
                    buf[yy, xx, 0] += er * w[t]
                    buf[yy, xx, 1] += eg * w[t]
                    buf[yy, xx, 2] += eb * w[t]
    return out


def error_diffusion(
    linear: FloatArray,
    pal_linear: FloatArray,
    kernel: Kernel = Kernel.FLOYD_STEINBERG,
    *,
    serpentine: bool = True,
    match_oklab: bool = True,
    error_clamp: float = 0.25,
    only: np.ndarray | None = None,
) -> np.ndarray:
    """Dither a linear-RGB image (H, W, 3) to palette indices (H, W) uint8.

    ``error_clamp`` bounds how far an accumulated pixel may stray outside
    [0, 1] (in linear units) before it is matched; small values reduce
    smearing from out-of-gamut colours, large values preserve average colour.
    ``only`` (H, W bool) dithers just those pixels, as if the rest were not
    there: no error flows into or out of them, and they are left at 0.
    """
    dy, dx, w = kernel_arrays(kernel)
    pal_lin = np.ascontiguousarray(pal_linear, dtype=np.float32)
    if match_oklab:
        pal_match = np.ascontiguousarray(linear_to_oklab(pal_lin), dtype=np.float32)
    else:
        pal_match = pal_lin
    return _diffuse(
        np.ascontiguousarray(linear, dtype=np.float32),
        pal_lin,
        pal_match,
        match_oklab,
        dy,
        dx,
        w,
        serpentine,
        -error_clamp,
        1.0 + error_clamp,
        OKLAB_M1,
        OKLAB_M2,
        np.ones(linear.shape[:2], dtype=np.bool_) if only is None else only,
    )


def nearest(linear: FloatArray, pal_linear: FloatArray, *, match_oklab: bool = True) -> np.ndarray:
    """No dithering: each pixel snaps to its nearest ink (posterised look)."""
    if match_oklab:
        a, p = linear_to_oklab(linear), linear_to_oklab(pal_linear)
    else:
        a, p = linear, pal_linear
    best = np.zeros(a.shape[:2], dtype=np.uint8)
    best_d = np.full(a.shape[:2], np.inf, dtype=np.float32)
    for k, color in enumerate(p):
        d = ((a - color) ** 2).sum(axis=-1)
        closer = d < best_d
        best[closer], best_d[closer] = k, d[closer]
    return best


def coverage(linear: FloatArray, inks: FloatArray, black: int, white: int) -> FloatArray:
    """(h, w, n): how much of each of ``inks`` (linear RGB, as measured)
    a place of ``linear`` is to be covered with, the fewest inks that mix
    to its colour: black, white and the two coloured inks its hue lies
    between. A grey on the way from the black ink to the white is those
    two alone, and no colour is mixed of two that cancel each other (a
    red dot beside a green one for a grey): what an error diffusion that
    takes the nearest ink does all over a picture where an ink is dull
    and of a middle lightness, as a Spectra 6's green is.

    Inks mix as light, so the shares are the colour's own in the
    tetrahedron of the four (barycentric, in linear RGB). A colour is to
    be brought within the inks first (``gamut.within``): of one they
    cannot mix the shares that would be negative are left out, which is
    near it only just outside them. Fewer than two coloured inks: black
    and white alone, by how light it is."""
    inks = np.asarray(inks, dtype=np.float64)
    n = len(inks)
    k, w = inks[black], inks[white]
    axis = w - k
    out = np.zeros((*linear.shape[:2], n), dtype=np.float32)
    rel = linear.astype(np.float64) - k
    coloured = [i for i in range(n) if i not in (black, white)]
    if len(coloured) < 2:
        share = np.clip(rel @ axis / max(float(axis @ axis), 1e-9), 0.0, 1.0)
        out[..., white] = share
        out[..., black] = 1.0 - share
        return out
    # The coloured inks in the order of their hues about the black-white axis.
    unit = axis / max(float(np.linalg.norm(axis)), 1e-9)
    off = [inks[i] - k - ((inks[i] - k) @ unit) * unit for i in coloured]
    e1 = off[0] / max(float(np.linalg.norm(off[0])), 1e-9)
    e2 = np.cross(unit, e1)
    order = [coloured[j] for j in np.argsort([np.arctan2(p @ e2, p @ e1) for p in off])]
    best = np.full(linear.shape[:2], -np.inf)
    for a, b in zip(order, order[1:] + order[:1], strict=True):
        edges = np.stack([axis, inks[a] - k, inks[b] - k], axis=1)
        if abs(np.linalg.det(edges)) < 1e-12:
            continue
        x = rel @ np.linalg.inv(edges).T  # shares of white, a, b
        shares = np.concatenate([1.0 - x.sum(-1, keepdims=True), x], axis=-1)
        least = shares.min(-1)
        better = least > best
        best = np.where(better, least, best)
        shares = np.clip(shares, 0.0, None)
        shares /= np.maximum(shares.sum(-1, keepdims=True), 1e-9)
        for column, ink in enumerate((black, white, a, b)):
            out[..., ink] = np.where(better, shares[..., column], out[..., ink])
        for ink in range(n):
            if ink not in (black, white, a, b):
                out[..., ink] = np.where(better, 0.0, out[..., ink])
    return out


@numba.njit(cache=True)
def _cover(shares: np.ndarray, serpentine: bool) -> np.ndarray:  # pragma: no cover - numba
    h, w, n = shares.shape
    out = np.empty((h, w), dtype=np.uint8)
    here = np.zeros((w + 2, n), dtype=np.float32)
    below = np.zeros((w + 2, n), dtype=np.float32)
    for y in range(h):
        forward = (y % 2 == 0) or not serpentine
        step = 1 if forward else -1
        for i in range(w):
            x = i if forward else w - 1 - i
            pick = 0
            most = -1e9
            for ink in range(n):
                v = shares[y, x, ink] + here[x + 1, ink]
                if v > most:
                    most = v
                    pick = ink
            out[y, x] = pick
            for ink in range(n):
                e = shares[y, x, ink] + here[x + 1, ink]
                if ink == pick:
                    e -= 1.0
                here[x + 1 + step, ink] += e * 0.4375
                below[x + 1 - step, ink] += e * 0.1875
                below[x + 1, ink] += e * 0.3125
                below[x + 1 + step, ink] += e * 0.0625
        for x in range(w + 2):
            for ink in range(n):
                here[x, ink] = below[x, ink]
                below[x, ink] = 0.0
    return out


def covered(shares: FloatArray, *, serpentine: bool = True) -> np.ndarray:
    """Ink indices for ``shares`` (:func:`coverage`): each place the ink
    most owed there, what it was not given carried on to its neighbours
    (Floyd-Steinberg's weights, on the shares themselves)."""
    return np.asarray(_cover(np.ascontiguousarray(shares, dtype=np.float32), serpentine))


#: How a dither's habit is measured (:func:`habit`): fields along each
#: side of the colours' cube, a field's side in pixels and the edge of it
#: left out (what flows in from the fields beside it).
HABIT_FIELDS, HABIT_SIDE, HABIT_EDGE = 25, 40, 8


@lru_cache(maxsize=8)
def _habit(
    inks: bytes, kernel: Kernel, serpentine: bool, match_oklab: bool, error_clamp: float
) -> tuple[np.ndarray, float]:
    """(fields x fields x fields x n shares, the cube's side) for
    :func:`habit`: flat fields of every colour of the cube dithered, the
    inks counted in the middle of each."""
    pal = np.frombuffer(inks, dtype=np.float32).reshape(-1, 3)
    n, side, edge = HABIT_FIELDS, HABIT_SIDE, HABIT_EDGE
    top = float(pal.max()) * 1.02
    steps = np.linspace(0.0, top, n, dtype=np.float32)
    table = np.zeros((n, n, n, len(pal)), dtype=np.float32)
    sheet = np.zeros((n * side, n * side, 3), dtype=np.float32)
    sheet[..., 1] = np.repeat(steps, side)[:, None]
    sheet[..., 2] = np.repeat(steps, side)[None, :]
    for red in range(n):
        sheet[..., 0] = steps[red]
        drawn = error_diffusion(
            sheet,
            pal,
            kernel,
            serpentine=serpentine,
            match_oklab=match_oklab,
            error_clamp=error_clamp,
        )
        fields = drawn.reshape(n, side, n, side)[:, edge:, :, edge : side - edge]
        for ink in range(len(pal)):
            table[red, :, :, ink] = (fields == ink).mean(axis=(1, 3))
    return table, top


def habit(
    linear: FloatArray,
    inks: FloatArray,
    kernel: Kernel = Kernel.FLOYD_STEINBERG,
    *,
    serpentine: bool = True,
    match_oklab: bool = True,
    error_clamp: float = 0.25,
) -> FloatArray:
    """(h, w, n): how much of each of ``inks`` :func:`error_diffusion`
    covers a flat field of each place's colour with: the mix it has for
    that colour, as shares (:func:`coverage`'s kind, for :func:`covered`).

    The nearest ink with its error carried on mixes a colour of inks near
    it in lightness, whatever their hue (a Spectra 6's dull green in every
    middle grey, a red dot beside it): finer to look at than the fewest
    inks, less clean, and not quite the colour asked for where that lies
    near the edge of what the inks can mix (a dark warm colour comes out
    cooler: the yellow it would take is never the nearest ink, and the
    error that would call for it is cut off at ``error_clamp``). No rule
    says what that mix is, so it is measured: flat fields of the cube's
    colours dithered once for a set of inks, the inks in each counted,
    and a place's shares read between the fields about its colour. With
    these and :func:`coverage`'s a picture can be drawn anywhere between
    the two (their shares mixed, :func:`covered`)."""
    pal = np.ascontiguousarray(inks, dtype=np.float32)
    table, top = _habit(pal.tobytes(), Kernel(kernel), serpentine, match_oklab, error_clamp)
    n = table.shape[0]
    at = np.clip(np.asarray(linear, dtype=np.float32) / top * (n - 1), 0.0, n - 1 - 1e-4)
    low = at.astype(np.intp)
    part = at - low
    out = np.zeros((*linear.shape[:2], table.shape[-1]), dtype=np.float32)
    for r in (0, 1):
        for g in (0, 1):
            for b in (0, 1):
                weight = (
                    (part[..., 0] if r else 1 - part[..., 0])
                    * (part[..., 1] if g else 1 - part[..., 1])
                    * (part[..., 2] if b else 1 - part[..., 2])
                )
                out += weight[..., None] * table[low[..., 0] + r, low[..., 1] + g, low[..., 2] + b]
    return out
