"""The camera's outline of a work brought to the work's own edges in the
photograph taken (Mateusz 2026-12-08 08:00 UTC, of the corners "Kadr"
starts with where the model found no work: "Czy na ekranie kadru możemy
jakoś poprawić kadrowanie dzieła? Teraz to chyba ogólny prostokąt
złapany przed pierwszym zdjęciem?").

It was: what the camera followed in its running picture before the first
photograph (Vision's rectangle, `OwnShots.outline`) is a rectangle of a
small picture some seconds old, 1 to 10 % of the work's side off its
edges in his scans of 2026-12-05 to 07. The photograph itself says where
the edges are. So each side of the outline is moved, within
:data:`REACH` of the work's shorter side and no more aslant than
:data:`LEAN` of that, to the straight line the light changes most across
all along it (:func:`_side`: the mean over :data:`PARTS` parts of the
side of each part's own mean step, so that one strong stretch of
something else, a shadow's end or a signature, does not carry a side),
a line near where the camera had it before one further off
(:data:`NEAR`). A work's four edges are one kind of edge: where the
picture is lighter outside all round, or darker all round, nearly as
surely as anything is found (:data:`ONE`), the four sides go by that
kind alone, and a frame's inner edge is not taken on one side and its
outer on the next. The corners are where the four lines meet.

A side with no such line stays where the camera had it
(:data:`SURE`), and corners that would go far (:data:`FAR`) are no
answer. Whether the four corners are a work's the merge can go by is
the caller's to ask (`PhoneScan.valid`).

The phone does this (`OwnOutlineDock`, held by ``tests/test_outline.py``
with a made-up picture gone through by both): the server makes nothing
of his scans. Everything here is written so that it can be said again
number for number: no library's blur, gradient or rounding."""

from __future__ import annotations

import math

import numpy as np
from numpy.typing import NDArray
from PIL import Image

Grey = NDArray[np.float64]

# The long side of the grey picture the edges are looked for in.
LONG = 1280
# How far a side may move, of the outline's shortest side, and the
# least (pixels); an outline with a shorter side than :data:`LEAST` is
# left alone.
REACH = 0.10
REACH_LEAST = 4
LEAST = 8.0
# How much further one end of a side may move than the other, of the reach.
LEAN = 1.0
# The part of a side the edge is looked for along: its corners are
# another edge's, a frame's mitre, a shadow.
ALONG = (0.08, 0.92)
# The places along a side, and the parts their steps are averaged in.
PLACES = 160
PARTS = 8
# What a line at the reach's end loses to one where the camera had it.
NEAR = 0.35
# The four sides go by one kind of edge where that kind finds so much of
# what any kind does.
ONE = 0.8
# A side moves only to a line whose step is so many times the mean step
# of all the band it was looked for in: of his scans' sides that were
# true edges the weakest was 1.6 times, of those that were none 0.5 and
# 0.8.
SURE = 1.2
# No corner goes further than so many times the reach: two sides that
# meet that far off are no work's corner.
FAR = 2.0


def grey(rgb: NDArray[np.uint8]) -> Grey:
    """A photograph (sRGB, upright) as the grey picture :func:`docked`
    looks in, its long side :data:`LONG`. The phone draws its own."""
    picture = Image.fromarray(rgb).convert("L")
    scale = LONG / max(picture.size)
    size = (max(round(picture.size[0] * scale), 3), max(round(picture.size[1] * scale), 3))
    return np.asarray(picture.resize(size, Image.Resampling.LANCZOS), dtype=np.float64)


def _soft(picture: Grey) -> Grey:
    """The picture a little soft: 1 4 6 4 1 over 16 across and down, its
    border's pixels said again beyond it."""
    out = picture
    for axis in (1, 0):
        size = out.shape[axis]
        at = np.arange(size)
        total = np.zeros_like(out)
        for step, weight in ((-2, 1.0), (-1, 4.0), (0, 6.0), (1, 4.0), (2, 1.0)):
            total = total + weight * np.take(out, np.clip(at + step, 0, size - 1), axis=axis)
        out = total / 16.0
    return out


def _at(picture: Grey, x: Grey, y: Grey) -> Grey:
    """The picture at places between its pixels (a pixel's middle is its
    number and a half), the border's pixels beyond it."""
    rows, columns = picture.shape
    x = np.clip(x - 0.5, 0.0, columns - 1.0)
    y = np.clip(y - 0.5, 0.0, rows - 1.0)
    x0 = np.floor(x).astype(np.int64)
    y0 = np.floor(y).astype(np.int64)
    x1 = np.minimum(x0 + 1, columns - 1)
    y1 = np.minimum(y0 + 1, rows - 1)
    fx = x - x0
    fy = y - y0
    top = picture[y0, x0] * (1.0 - fx) + picture[y0, x1] * fx
    bottom = picture[y1, x0] * (1.0 - fx) + picture[y1, x1] * fx
    return np.asarray(top * (1.0 - fy) + bottom * fy, dtype=np.float64)


def _steps(soft: Grey, a: Grey, b: Grey, reach: int) -> Grey:
    """How the light steps across the side a→b, outward of a work whose
    corners go round as a clock's hands (to the left of a→b): at
    :data:`PLACES` places along it and at every pixel from ``reach``
    inside to ``reach`` outside, ``[2 * reach + 1, PLACES]``."""
    d = b - a
    length = math.sqrt(d[0] * d[0] + d[1] * d[1])
    out = (d[1] / length, -d[0] / length)
    along = ALONG[0] + ((ALONG[1] - ALONG[0]) * np.arange(PLACES)) / (PLACES - 1)
    off = np.arange(-reach - 1, reach + 2, dtype=np.float64)
    x = (a[0] + d[0] * along[None, :]) + out[0] * off[:, None]
    y = (a[1] + d[1] * along[None, :]) + out[1] * off[:, None]
    light = _at(soft, x, y)
    return np.asarray((light[2:] - light[:-2]) / 2.0, dtype=np.float64)


def _side(soft: Grey, a: Grey, b: Grey, reach: int) -> list[tuple[float, int, int, float]]:
    """The best line by the side a→b for each kind of edge (any step,
    lighter outside, darker outside): what it counts for, how far out
    its two ends are (pixels, at the ends of :data:`ALONG`) and how many
    times the band's mean step its own is (:data:`SURE`). Of two lines
    that count the same the first looked at is the one: from inside out,
    its first end before its other. (Summed one after another, as the
    phone does: the two come to the very same numbers.)"""
    steps = _steps(soft, a, b, reach)
    count = 2 * reach + 1
    each = PLACES // PARTS
    most = math.floor(LEAN * reach + 0.5)
    plain = 0.0
    for row in np.abs(steps):
        for value in row:
            plain += float(value)
    plain /= steps.size
    best: list[tuple[float, int, int, float]] = [(-1.0, 0, 0, 0.0)] * 3
    for first in range(count):
        ends = np.arange(max(0, first - most), min(count, first + most + 1))
        kinds = [np.zeros(len(ends)) for _ in range(3)]
        for part in range(PARTS):
            mean = np.zeros(len(ends))
            for place in range(part * each, (part + 1) * each):
                way = place / (PLACES - 1)
                rows = np.floor(first + (ends - first) * way + 0.5).astype(np.int64)
                mean = mean + steps[rows, place]
            mean = mean / each
            kinds[0] = kinds[0] + np.abs(mean)
            kinds[1] = kinds[1] + np.maximum(mean, 0.0)
            kinds[2] = kinds[2] + np.maximum(-mean, 0.0)
        near = 1.0 - (NEAR * (abs(first - reach) + np.abs(ends - reach))) / (2.0 * reach)
        for kind in range(3):
            found = kinds[kind] / PARTS
            counted = found * near
            at = int(np.argmax(counted))
            if counted[at] > best[kind][0]:
                best[kind] = (
                    float(counted[at]),
                    first - reach,
                    int(ends[at]) - reach,
                    float(found[at] / plain) if plain > 0.0 else 0.0,
                )
    return best


def _meet(p0: Grey, p1: Grey, q0: Grey, q1: Grey) -> Grey | None:
    """Where the line through p0 and p1 meets the one through q0 and q1."""
    d1 = p1 - p0
    d2 = q1 - q0
    across = d1[0] * d2[1] - d1[1] * d2[0]
    if abs(across) < 1e-9:
        return None
    s = ((q0[0] - p0[0]) * d2[1] - (q0[1] - p0[1]) * d2[0]) / across
    return np.asarray(p0 + d1 * s, dtype=np.float64)


def docked(picture: Grey, corners: list[list[float]]) -> list[list[float]] | None:
    """The four corners (0–1 across and down the picture, in order round
    the work) with each side brought to the edge by it; nil where they
    are no four corners, or two sides would meet far from where the
    corner was."""
    if len(corners) != 4 or any(len(c) != 2 for c in corners):
        return None
    rows, columns = picture.shape
    size = np.array([float(columns), float(rows)])
    q = [np.array([float(c[0]), float(c[1])]) * size for c in corners]
    sides = []
    for i in range(4):
        d = q[(i + 1) % 4] - q[i]
        sides.append(math.sqrt(d[0] * d[0] + d[1] * d[1]))
    if min(sides) < LEAST:
        return None
    reach = max(REACH_LEAST, math.floor(REACH * min(sides) + 0.5))
    soft = _soft(picture)
    found = [_side(soft, q[i], q[(i + 1) % 4], reach) for i in range(4)]
    totals = [0.0, 0.0, 0.0]
    for side in found:
        for kind in range(3):
            totals[kind] += side[kind][0]
    kind = 0
    if max(totals[1], totals[2]) >= ONE * totals[0]:
        kind = 1 if totals[1] >= totals[2] else 2
    lines: list[tuple[Grey, Grey]] = []
    for i in range(4):
        a, b = q[i], q[(i + 1) % 4]
        d = b - a
        out = np.array([d[1] / sides[i], -d[0] / sides[i]])
        _, first, last, over = found[i][kind]
        if over < SURE:
            first = last = 0
        lines.append((a + d * ALONG[0] + out * first, a + d * ALONG[1] + out * last))
    made: list[list[float]] = []
    for i in range(4):
        met = _meet(*lines[i - 1], *lines[i])
        if met is None:
            return None
        gone = met - q[i]
        if math.sqrt(gone[0] * gone[0] + gone[1] * gone[1]) > FAR * reach:
            return None
        made.append([float(met[0] / size[0]), float(met[1] / size[1])])
    return made
