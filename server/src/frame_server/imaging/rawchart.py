"""A colour chart read in the light the camera's sensor took, before the
phone made a picture of it (Mateusz 2026-12-05 09:08 UTC: "Przeliczenie
barw - zróbmy też na telefonie. Nie ma sensu pchać tego na serwer.
Musimy przepisać szukanie karty i korektę koloru na telefon.").

Read in the phone's finished photograph (:mod:`.colorchecker`), a chart
says too little. His forest of 2026-12-05 08:41 UTC: the phone wrote the
chart's orange, orange-yellow, yellow and red at the top of red and the
bottom of blue (251–254 and 1–2 of 255), so the way back knew nothing of
warm colours, and the matrix it found from the rest took the frame's
light wood to pink (blue 54 → 75) and the ochres to grey ("Wydaje mi się
że efekt nie jest idealny"). The same chart in the same light, from the
DNG he took (IMG_2156, Apple ProRAW: the sensor's light, unbent and
nowhere at its top), put back with one 3 × 3 matrix: its patches 0.011 off
their colours in OKLab on average (0.028 at the most), the warm ones
within 2° of their hue.

So the phone, where it has the sensor's light, reads the chart there:

- :func:`find` looks for it in a small picture made of that light (the
  same detector as :mod:`.colorchecker`), reads each patch's light in the
  light itself, and finds the matrix that takes the 24 patches nearest
  their colours (light for light: the exposure is in it);
- :func:`true` puts a photograph's light so, as the patches truly are;
  how light the work is then shown is his choice for each scan
  (:mod:`.brightness`).

The phone does this (``core/scan``, ``scan_raw.cpp``): this is what it is
held to (``tools/raw.py``). The server never has the sensor's light."""

from __future__ import annotations

import math
from dataclasses import asdict, dataclass
from typing import Any

import cv2
import numba
import numpy as np
from numpy.typing import NDArray

from .color import linear_to_oklab
from .colorchecker import _REFERENCE, CANDIDATES, SEEN_SIDE

Floats = NDArray[np.float64]

#: The picture the chart is looked for in: its light so many times what
#: makes this share of its pixels (by their brightest channel) reach
#: 1. A wall beside the work is the photograph's light; the chart is no
#: lighter than the wall in the same light.
SEEN_SHARE = 99.5
SEEN_TOP = 0.9
#: A patch with any channel above this share of the photograph's own
#: brightest light (where the sensor stops) tells nothing of its colour.
CLIPPED = 0.98
#: The most the patches may be off their colours once put back (mean
#: OKLab distance): his chart in the sensor's light came to 0.011, what
#: the detector mistakes for a chart to 0.1 and more.
LEFT_MOST = 0.025
#: A patch this many times further off than the middle one after the
#: first fit (a glint on it, a finger) is left out of the second.
OUTLIER = 3.0
#: The fewest patches the matrix is made of.
PATCHES_LEAST = 16
#: Rows of a photograph put right at a time.
STRIP = 256
#: How light a colour is (linear light).
LUMA = np.array([0.2126, 0.7152, 0.0722])
#: Each patch counts in the fit as one over the root of how light it is
#: (no darker than this): in plain light a chart's black weighed a
#: twentieth of its white and was left 8 levels light (Mateusz
#: 2026-12-05 16:24 UTC: "Na nim czerń także jest szara").
WEIGHED_LEAST = 0.02


@dataclass(frozen=True)
class RawChart:
    """A chart found in the sensor's light and the way to true colours
    it gives."""

    #: Its four corners on the photograph (0–1 across and down).
    corners: list[tuple[float, float]]
    #: The sensor's light → true light: ``light @ matrix[:, :3].T +
    #: matrix[:, 3]``. The fourth column takes off the light the lens
    #: spreads over the whole picture (a veil: his train of 2026-12-05 had
    #: the chart's black at 60 of 255, not 52, and every dark of the work
    #: as much lighter). A chart kept before it had none.
    matrix: list[list[float]]
    #: How far its patches are off their colours once put back (mean
    #: OKLab distance over those that counted), and how many counted.
    left: float
    used: int

    def to_json(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_json(cls, data: dict[str, Any]) -> RawChart:
        return cls(
            corners=[(float(x), float(y)) for x, y in data["corners"]],
            matrix=[[float(v) for v in [*row, 0.0][:4]] for row in data["matrix"]],
            left=float(data["left"]),
            used=int(data["used"]),
        )


def seen(light: NDArray[Any]) -> tuple[NDArray[np.uint8], NDArray[np.float32]]:
    """The small picture the chart is looked for in (uint8 RGB, sRGB) and
    the light it is made of, as small (float32): ``light`` (H × W × 3,
    the sensor's, any scale) no longer than :data:`SEEN_SIDE`."""
    h, w = light.shape[:2]
    scale = min(1.0, SEEN_SIDE / max(h, w))
    small = np.asarray(light, np.float32)
    if scale < 1:
        size = (round(w * scale), round(h * scale))
        small = cv2.resize(small, size, interpolation=cv2.INTER_AREA)
    top = float(np.percentile(small.max(axis=2), SEEN_SHARE))
    lit = np.clip(small * (SEEN_TOP / max(top, 1e-12)), 0.0, 1.0)
    coded = np.where(lit <= 0.0031308, lit * 12.92, 1.055 * np.power(lit, 1 / 2.4) - 0.055)
    return np.round(coded * 255).astype(np.uint8), small


def find(light: NDArray[Any]) -> RawChart | None:
    """The ColorChecker Classic in ``light`` (the sensor's, H × W × 3), or
    None: none there, or none whose patches can be put back."""
    picture, small = seen(light)
    detector = cv2.mcc.CCheckerDetector.create()
    detector.setColorChartType(cv2.mcc.MCC24)
    try:
        if not detector.process(np.ascontiguousarray(picture[:, :, ::-1]), CANDIDATES):
            return None
        named = detector.getListColorChecker()
    except cv2.error:
        return None
    top = float(small.max())
    best: RawChart | None = None
    for one in named:
        cells = np.asarray(one.getColorCharts(), np.float64).reshape(-1, 4, 2)
        patches = patches_of(small, cells)
        if patches is None:
            continue
        box = np.asarray(one.getBox(), np.float64).reshape(4, 2) / [small.shape[1], small.shape[0]]
        # The detector does not always know which way up the chart is.
        for measured in (patches, patches[::-1]):
            fitted = fit(measured, top)
            if fitted is None:
                continue
            matrix, left, used = fitted
            if left <= LEFT_MOST and (best is None or left < best.left):
                best = RawChart(
                    corners=[(round(float(x), 5), round(float(y), 5)) for x, y in box],
                    matrix=[[round(float(v), 8) for v in row] for row in matrix],
                    left=round(left, 4),
                    used=used,
                )
    return best


def patches_of(small: NDArray[Any], cells: Floats) -> Floats | None:
    """The 24 patches' light (24 × 3): the middle value of each patch's
    cell, so that a speck or a glint on it does not count."""
    if len(cells) != 24:
        return None
    h, w = small.shape[:2]
    found = np.empty((24, 3))
    for n, cell in enumerate(cells):
        x0, y0 = np.floor(cell.min(0)).astype(int)
        x1, y1 = np.ceil(cell.max(0)).astype(int) + 1
        x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, w), min(y1, h)
        if x1 - x0 < 3 or y1 - y0 < 3:
            return None
        inside = np.zeros((y1 - y0, x1 - x0), np.uint8)
        cv2.fillConvexPoly(inside, np.round(cell - [x0, y0]).astype(np.int32), 1)
        pixels = np.asarray(small[y0:y1, x0:x1], np.float64)[inside > 0]
        if len(pixels) < 9:
            return None
        found[n] = np.median(pixels, axis=0)
    return found


def off(light: Floats) -> Floats:
    """How far each patch's ``light`` (true light) is from its colour."""
    there = linear_to_oklab(np.clip(light, 0.0, 1.0)).astype(np.float64)
    true_ = linear_to_oklab(_REFERENCE).astype(np.float64)
    return np.asarray(np.linalg.norm(there - true_, axis=1))


def fit(measured: Floats, top: float) -> tuple[Floats, float, int] | None:
    """The matrix (3 × 4: three colours and the veil, :class:`RawChart`)
    that takes ``measured`` (the patches' light in the chart's order)
    nearest the chart's light (:data:`WEIGHED_LEAST`), how far off they
    are then and how many it is made of; None when the greys do not darken in step
    (no chart, or the other way up) or too few patches say anything. A
    patch at the sensor's top (``top``: its brightest light) is left out,
    and so is one far off the others after the first fit."""
    greys = measured[18:24].mean(axis=1)
    if not (np.diff(greys) < 0).all() or greys[-1] <= 0:
        return None
    told = (measured < CLIPPED * top).all(axis=1) & (measured > 0).any(axis=1)
    kept = told.copy()
    matrix = np.hstack([np.eye(3), np.zeros((3, 1))])
    given = np.hstack([measured, np.ones((24, 1))])
    weight = 1 / np.sqrt(np.maximum(_REFERENCE @ LUMA, WEIGHED_LEAST))
    for _ in range(2):
        if kept.sum() < PATCHES_LEAST:
            return None
        w = weight[kept, None]
        solved, *_ = np.linalg.lstsq(given[kept] * w, _REFERENCE[kept] * w, rcond=None)
        matrix = solved.T
        far = off(given @ matrix.T)
        again = told & (far <= max(OUTLIER * float(np.median(far[told])), LEFT_MOST))
        if (again == kept).all():
            break
        kept = again
    far = off(given @ matrix.T)
    return matrix, float(far[kept].mean()), int(kept.sum())


def true(light: NDArray[Any], chart: RawChart) -> NDArray[np.float32]:
    """``light`` (the sensor's, H × W × 3) as true light, strip by strip:
    what the matrix makes of it, a colour past what can be shown brought
    towards a grey as light as itself (:func:`within`)."""
    matrix = np.array(chart.matrix, np.float32)
    if matrix.shape[1] == 3:
        matrix = np.hstack([matrix, np.zeros((3, 1), np.float32)])
    out = np.empty(light.shape, np.float32)
    for row in range(0, light.shape[0], STRIP):
        part = np.asarray(light[row : row + STRIP], np.float32)
        out[row : row + STRIP] = within(cv2.transform(part, matrix))
    return out


def within(light: NDArray[Any]) -> NDArray[np.float32]:
    """``light`` with each colour that has a channel past 1 or below 0
    taken towards the grey as light as it (no lighter than 1) just as far
    as it takes to show it: the hue stays, the saturation goes first."""
    light = np.asarray(light, np.float32)
    seen_ = np.clip(light @ LUMA.astype(np.float32), 0.0, 1.0)[..., None]
    most = light.max(axis=-1, keepdims=True)
    least = light.min(axis=-1, keepdims=True)
    over = np.where(most > 1, (most - 1) / np.maximum(most - seen_, 1e-6), 0.0)
    under = np.where(least < 0, -least / np.maximum(seen_ - least, 1e-6), 0.0)
    towards = np.clip(np.maximum(over, under), 0.0, 1.0)
    return np.clip(light + towards * (seen_ - light), 0.0, 1.0).astype(np.float32)


#: The side photographs of a scan come from the phone's camera as it
#: makes pictures (ARKit's frames: no sensor's light is to be had there),
#: and are to be in the first's colours. The first was taken as the
#: sensor's light and as the phone's picture at once: what the phone made
#: of each colour there and what the chart says it is are a table
#: (:func:`learn`), which the side ones are put through (:func:`through`).
#: Cells along each channel's 8 bits…
CELLS = 17
#: …the pictures learnt from no longer than this…
LEARNT_SIDE = 1024
#: …and a cell with this many of their pixels is as much the cell's own
#: as the whole picture's way (:func:`learn`).
HELD = 24.0


def _linear8(values: NDArray[Any]) -> NDArray[np.float64]:
    c = np.asarray(values, np.float64) / 255
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def _coded(light: NDArray[Any]) -> NDArray[np.float64]:
    x = np.clip(np.asarray(light, np.float64), 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * x ** (1 / 2.4) - 0.055) * 255


def learn(picture: NDArray[np.uint8], true_: NDArray[np.uint8]) -> NDArray[np.float32]:
    """The way from the phone's ``picture`` (uint8 RGB) to ``true_`` (the
    same photograph in the chart's colours, uint8 RGB, the same size), as
    a table of :data:`CELLS`³ true lights (linear): the one 3 × 4 way of
    the whole picture, and in each cell what the picture's pixels nearest
    it are off that way, on average, held towards nothing where they are
    few (:data:`HELD`)."""
    h, w = picture.shape[:2]
    step = max(1, int(np.ceil(max(h, w) / LEARNT_SIDE)))
    seen = picture[::step, ::step].reshape(-1, 3)
    wanted = _linear8(true_[::step, ::step].reshape(-1, 3))
    # The whole picture's way: true light from the picture's light and one.
    given = np.hstack([_linear8(seen), np.ones((len(seen), 1))])
    whole, *_ = np.linalg.lstsq(given, wanted, rcond=None)
    # What each pixel is off that way, kept in the cell nearest it.
    off_ = wanted - given @ whole
    at = np.round(seen.astype(np.float64) * (CELLS - 1) / 255).astype(np.int64)
    cell = (at[:, 0] * CELLS + at[:, 1]) * CELLS + at[:, 2]
    count = np.bincount(cell, minlength=CELLS**3).astype(np.float64)
    sums = np.stack(
        [np.bincount(cell, weights=off_[:, c], minlength=CELLS**3) for c in range(3)], axis=1
    )
    grid = np.arange(CELLS) * 255 / (CELLS - 1)
    r, g, b = np.meshgrid(grid, grid, grid, indexing="ij")
    centres = np.stack([r.ravel(), g.ravel(), b.ravel()], axis=1)
    way = np.hstack([_linear8(centres), np.ones((CELLS**3, 1))]) @ whole
    share = 1 / (count + HELD)
    table = np.clip(way + sums * share[:, None], 0.0, 1.0)
    return table.reshape(CELLS, CELLS, CELLS, 3).astype(np.float32)


def through(picture: NDArray[np.uint8], table: NDArray[np.float32]) -> NDArray[np.uint8]:
    """``picture`` (uint8 RGB) put through ``table`` (:func:`learn`),
    between its cells straight in each of the three ways (compiled: a
    side photograph took the NAS 9 s in numpy, 2026-12-05)."""
    out = np.empty_like(picture)
    _through(
        np.ascontiguousarray(picture), out, np.ascontiguousarray(table.reshape(-1, 3), np.float64)
    )
    return out


@numba.njit(cache=True, nogil=True)
def _through(
    picture: NDArray[np.uint8], out: NDArray[np.uint8], flat: NDArray[np.float64]
) -> None:  # pragma: no cover - compiled
    cells = CELLS
    top = cells - 2
    for y in range(picture.shape[0]):
        for x in range(picture.shape[1]):
            ar = picture[y, x, 0] * (cells - 1) / 255
            ag = picture[y, x, 1] * (cells - 1) / 255
            ab = picture[y, x, 2] * (cells - 1) / 255
            lr = min(math.floor(ar), top)
            lg = min(math.floor(ag), top)
            lb = min(math.floor(ab), top)
            ar -= lr
            ag -= lg
            ab -= lb
            r = g = b = 0.0
            for dr in range(2):
                wr = ar if dr else 1 - ar
                for dg in range(2):
                    wg = ag if dg else 1 - ag
                    for db in range(2):
                        weight = wr * wg * (ab if db else 1 - ab)
                        index = ((lr + dr) * cells + lg + dg) * cells + lb + db
                        r += weight * flat[index, 0]
                        g += weight * flat[index, 1]
                        b += weight * flat[index, 2]
            for c, light in ((0, r), (1, g), (2, b)):
                v = min(max(light, 0.0), 1.0)
                code = v * 12.92 if v <= 0.0031308 else 1.055 * v ** (1 / 2.4) - 0.055
                out[y, x, c] = np.uint8(np.rint(code * 255))


__all__ = ["RawChart", "find", "fit", "learn", "seen", "through", "true", "within"]
