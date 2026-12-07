"""The sparks a canvas's weave and a paint's ridges throw back at the
camera, taken out of a scan of a work (Mateusz 2026-12-07, of his Girl
with a Pearl: the scan of three "nie wygląda idealnie"; the sparks are
what the merge leaves, each view has its own at nearly the same places).

A spark is small, whitish and brighter than everything about it: a
thread's top or a ridge that mirrors the room's light. So in linear light
what a place has over the brightest thing as long as :data:`LENGTH`
through it in any direction (:func:`_under`: an opening by lines, the
most of their eight ways) is what could be a spark; it is one where that
is much beside what is under it (:data:`LOW`, :data:`REL`) and pale
(:data:`WHITE`), and of it only what a matt thread would show stays
(:data:`KEEP`). A painted light that is longer than :data:`LENGTH` any
way (an eye's glint laid with a brush, a pearl, a collar's white, a line)
is its own surroundings and stays as it is; so does a small dot of a
colour.

It is his to turn on, never done by itself: on a print behind glass the
same step greys small white lettering and would take a drawing's dots
(his sixteen cows of 2026-12-06, tried 2026-12-07), and neither the side
photographs nor the weave told canvas from print surely.

The phone does this (`core/scan/src/scan_glint.cpp`, checked with
`core/scan/tools/glint.py`); the Python here is the truth."""

from __future__ import annotations

import math
from collections.abc import Sequence
from typing import Any

import cv2
import numpy as np
from numpy.typing import NDArray

from .reflections import _linear, _srgb

#: What is brighter than everything this long (pixels) through it, any
#: way, could be a spark: about a millimetre of his Girl with a Pearl
#: (16 pixels a millimetre), a thread's width and a half. The most a
#: spark is taken for; :func:`length` says less for a larger work.
LENGTH = 17
#: …and the least, of a work so large that its threads are a pixel or two.
LENGTH_LEAST = 7
#: The millimetres :data:`LENGTH` stands for where the work's size is known.
SPAN = 1.06
#: The ways a line is laid through a place.
WAYS = 8
#: A spark has this much light (0–1, the mean of the three) over what is
#: under it, and :data:`REL` of that besides: a light paint's own grain
#: is more than a dark one's.
LOW = 0.03
REL = 0.35
#: …and is wholly one from :data:`SOFT` times that.
SOFT = 2.0
#: A spark is the room's light, pale: the least of its three is this much
#: of the most (wholly one from twice that). A dot of a colour is not.
WHITE = 0.25
#: What stays of a spark, as a share of the least that counts as one: a
#: thread's top is lighter than the furrow beside it without its shine too.
KEEP = 0.6
#: A spark's edge goes with it: its place a pixel wider, and softened
#: (a Gaussian of this sigma, :data:`BLUR_WIDE` pixels of it).
BLUR = 0.7
BLUR_WIDE = 7
#: The pixels about the work's box that are read with it (a line reaches
#: half of :data:`LENGTH` twice, the edge four more).
MARGIN = 32

Image = NDArray[Any]
Floats = NDArray[Any]


def length(pixels: float, millimetres: float | None) -> int:
    """How long (pixels, odd) a line is for a work whose longer side is
    ``pixels`` in the photograph and ``millimetres`` on the wall (the
    LiDAR's; None where nobody measured: :data:`LENGTH`)."""
    if millimetres is None or millimetres <= 0 or pixels <= 0:
        return LENGTH
    told = int(SPAN * pixels / millimetres / 2 + 0.5) * 2 + 1
    return max(LENGTH_LEAST, min(LENGTH, told))


def _lines(length: int) -> list[NDArray[np.uint8]]:
    """A line ``length`` long through the middle, each of :data:`WAYS`."""
    out = []
    middle = (length - 1) / 2
    for k in range(WAYS):
        angle = math.pi * k / WAYS
        dx, dy = math.cos(angle) * middle, math.sin(angle) * middle
        kernel = np.zeros((length, length), np.uint8)
        cv2.line(
            kernel,
            (round(middle - dx), round(middle - dy)),
            (round(middle + dx), round(middle + dy)),
            1,
            1,
        )
        out.append(kernel)
    return out


def _step(x: Floats) -> Floats:
    x = np.clip(x, 0, 1)
    return x * x * (3 - 2 * x)


def _under(light: Floats, length: int) -> Floats:
    """What is under a spark: each colour's brightest thing that is
    ``length`` long through the place, any way."""
    base = np.empty_like(light)
    for c in range(3):
        channel = np.ascontiguousarray(light[..., c])
        most: Floats | None = None
        for kernel in _lines(length):
            opened = cv2.morphologyEx(channel, cv2.MORPH_OPEN, kernel)
            most = opened if most is None else np.maximum(most, opened)
        base[..., c] = most
    return base


def taken(light: Floats, length: int = LENGTH) -> Floats:
    """The sparks' light in ``light`` (float32, rows × columns × 3,
    linear, 0–1): what goes off it."""
    third = np.float32(3)
    base = _under(light, length)
    over = light - base
    much = (over[..., 0] + over[..., 1] + over[..., 2]) / third
    under = (base[..., 0] + base[..., 1] + base[..., 2]) / third
    least = np.float32(LOW) + np.float32(REL) * under
    spark = _step((much - least) / (least * np.float32(SOFT - 1)))
    pale = over.min(axis=2) / np.maximum(over.max(axis=2), np.float32(1e-6))
    spark = spark * _step((pale - np.float32(WHITE)) / np.float32(WHITE))
    spark = cv2.dilate(spark, np.ones((3, 3), np.uint8))
    spark = np.clip(cv2.GaussianBlur(spark, (BLUR_WIDE, BLUR_WIDE), BLUR), 0, 1)
    stays = np.minimum(np.float32(1), np.float32(KEEP) * least / np.maximum(much, np.float32(1e-6)))
    return over * ((np.float32(1) - stays) * spark)[..., None]


def box(
    rows: int, columns: int, work: Sequence[Sequence[float]] | None
) -> tuple[int, int, int, int]:
    """The rows and columns (from, to; from, to) the work's corners (x
    and y, 0–1 across and down; None the whole photograph) lie within."""
    if work is None:
        return 0, rows, 0, columns
    xs = [min(1.0, max(0.0, float(p[0]))) for p in work]
    ys = [min(1.0, max(0.0, float(p[1]))) for p in work]
    return int(min(ys) * rows), int(max(ys) * rows), int(min(xs) * columns), int(max(xs) * columns)


def apply(
    picture: NDArray[np.uint8], work: Sequence[Sequence[float]] | None = None, length: int = LENGTH
) -> NDArray[np.uint8]:
    """``picture`` (uint8 RGB, sRGB, the whole photograph) without the
    sparks within ``work``'s corners. A place with no spark is as it was,
    to the level."""
    out = np.array(picture, copy=True)
    rows, columns = out.shape[:2]
    top, bottom, left, right = box(rows, columns, work)
    if bottom - top < length or right - left < length:
        return out
    # Read with what is about it, so that the work's edge has its surroundings.
    t, b = max(0, top - MARGIN), min(rows, bottom + MARGIN)
    le, r = max(0, left - MARGIN), min(columns, right + MARGIN)
    light = _linear(out[t:b, le:r])
    off = taken(light, length)
    touched = off.max(axis=2) > 0
    made = _srgb(light - off)
    part = out[t:b, le:r]
    inside = np.zeros(touched.shape, bool)
    inside[top - t : bottom - t, left - le : right - le] = True
    part[touched & inside] = made[touched & inside]
    return out
