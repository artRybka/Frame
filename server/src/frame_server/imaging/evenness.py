"""The room's light taken out of a photograph of a work: what falls on
the work unevenly, told by the wall around it (Mateusz 2026-12-05 16:40
UTC: "Przeanalizuj jeszcze proszę całą procedurę skanowania… zaproponuj
możliwe ulepszenia dotyczące jakości finalnego skanu"; 17:21, shown the
trial on his forest: "Próba którą pokazałeś wygląda super").

A colour chart sets a photograph's colours and light for the place where
it stands. His forest of 2026-12-05 hung on a white wall under light from
the upper left: the wall was 0.87 light there and 0.32 at the lower
right, 2.7 times over the work, and the chart stood in the lightest
place, so the work's lower half came out a stop too dark. His train had
a quarter less light at its foot than at the chart, and a bluer one.

A wall is one colour all over: what it shows around the work is the
light alone. So:

- :func:`find` takes the photograph's surroundings in a ring about the
  work (beyond its frame's shadow, :data:`RING_NEAR`, no further than
  :data:`RING_FAR`), keeps what is of the ring's own colour (:data:`TINT`),
  and lays a smooth field through how light that is (a polynomial in the
  log of light, :func:`_terms`, fitted so that what is no wall counts
  little), and a plane through its colour;
- nothing is found where the ring does not hold the work (fewer than two
  of its sides: nothing says how the light goes across it), where the
  wall is no even surface (:data:`LEFT_MOST`), or where the light would
  have to be changed beyond belief (:data:`SPREAD_MOST`);
- :func:`apply` divides the photograph's light by the field, as it is at
  the chart where there is one (the chart's light is the light the
  colours were set in) and at the work's middle where there is none.

The light that rakes the paint's own ridges stays: that is the work's
surface, not the room. The phone does this (``core/scan``,
``scan_even.cpp``, held by ``tools/even.py``), after the three
photographs are made one and before he sets how light the work is."""

from __future__ import annotations

import math
from dataclasses import asdict, dataclass
from typing import Any

import cv2
import numba
import numpy as np
from numpy.typing import NDArray

from .cut import Quad

Floats = NDArray[np.float64]

#: The longest side of the picture the wall is looked at in.
SIDE = 384
#: The ring about the work (about its frame, where one was found): from
#: so much of the work's size beyond it, past the shadow a frame or a
#: canvas's own depth casts on the wall (his watermelon of 2026-12-05, a
#: canvas with no frame, stood in a shadow a twentieth of its width
#: wide), to so much.
RING_NEAR = 0.035
RING_FAR = 0.45
#: About a colour chart so much of its size is no wall either: the chart
#: found is the 24 patches, and his Passport has a second leaf of patches
#: beside them, in a black case, on a side not known.
CHART_ABOUT = 0.75
#: A place of the ring is wall where its colour (the logs of red and blue
#: over green) is within this of the ring's middle colour…
TINT = 0.1
#: …and its light above this (nothing can be told of a black wall) and
#: under the photograph's top.
DARK = 0.02
TOP = 0.97
#: The fewest such places for a side of the work to have a wall, and the
#: fewest sides.
SIDE_FEW = 48
SIDES_LEAST = 2
#: Rounds of the fit, and from how many middle errors a place counts less.
ROUNDS = 8
ODD = 1.5
#: The middle error is never taken for less than this (log of light).
ERROR_LEAST = 0.01
#: The most the wall may be off the field (the middle error, log of
#: light: his white wall was 0.035 off), and the most the light may
#: differ across the work: beyond these it is no even wall, or no light
#: of a room.
LEFT_MOST = 0.07
SPREAD_MOST = 4.0
#: Light that differs less than this across the work is even: nothing to do.
SPREAD_LEAST = 1.06
#: A place is never made more than this many times lighter or darker.
GAIN_MOST = 4.0
#: The light's colour is not taken to change by more than this across or
#: down the whole photograph (the logs of red and blue over green): a
#: lamp and a window together do less (his train: 0.07), and a door's
#: brown thrown on the wall beside it is no light on the work.
TINT_MOST = 0.15
#: The work's own plain border (a passe-partout, a sheet's bare margin):
#: a band within the work's corners, from so much of its size in (past
#: the shade a deep frame throws on a mount) to so much.
BORDER_NEAR = 0.012
BORDER_FAR = 0.05
#: Where that band is no plain border it is looked for further in, so
#: much at a time and so many times: his cows of 2026-12-06 lay in light
#: from a window beside them, their deep frame's shade lay further on the
#: mount than the band's start and the mount was 0.033 off its field;
#: and corners set on a frame have its bar before the mount.
BORDER_STEP = 0.01
BORDER_STEPS = 5
#: It is one where on each of the four sides so much of the band is of
#: the band's middle colour and no darker than this (a dark mount tells
#: of the glass before it, not of the light)…
BORDER_SHARE = 0.7
BORDER_LIGHT = 0.12
#: …but for so many of the four: he cut one scan of his cows of
#: 2026-12-06 close above their top row, and the band there lay on the
#: prints; the three other sides tell the light as well…
BORDER_MISSING = 1
#: …and where it is no more than this off the field (the middle error,
#: log of light): paint is never so plain. (0.03 until 2026-12-06: a
#: mount under glass keeps a little of the room's reflections after the
#: three photographs are made one, and his cows' was 0.035 off.)
BORDER_LEFT = 0.045
#: How light a colour is (linear light).
LUMA = (0.2126, 0.7152, 0.0722)


@dataclass(frozen=True)
class Field:
    """How the room's light goes across a photograph."""

    #: The log of light at (x, y), each from -0.5 to 0.5 across and down
    #: the photograph: ``light[0] + light[1]·x + light[2]·y + light[3]·x²
    #: + light[4]·x·y + light[5]·y²`` (what the wall could not tell is 0).
    light: list[float]
    #: The logs of red and of blue over green there: planes.
    red: list[float]
    blue: list[float]
    #: Where the light is as the colours were set in (the chart's middle,
    #: else the work's): nothing changes there.
    at: tuple[float, float]
    #: How far the wall is off the field (the middle error, log of
    #: light), how many of the work's sides had a wall, and how many
    #: times the light differs across the work.
    left: float
    sides: int
    spread: float
    #: Told by the work's own plain border (a passe-partout), not by the
    #: wall about it.
    border: bool = False

    def to_json(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_json(cls, data: dict[str, Any]) -> Field:
        return cls(
            light=[float(v) for v in data["light"]],
            red=[float(v) for v in data["red"]],
            blue=[float(v) for v in data["blue"]],
            at=(float(data["at"][0]), float(data["at"][1])),
            left=float(data["left"]),
            sides=int(data["sides"]),
            spread=float(data["spread"]),
            border=bool(data.get("border", False)),
        )


def _linear(code: NDArray[Any]) -> Floats:
    c = np.asarray(code, np.float64) / 255
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def _grown(quad: Floats, by: float) -> Floats:
    """``quad`` (4 × 2) with each corner so much of its size further from
    its middle."""
    middle = quad.mean(axis=0)
    return middle + (quad - middle) * (1 + 2 * by)


def _inside(quad: Floats, shape: tuple[int, int]) -> NDArray[np.bool_]:
    mask = np.zeros(shape, np.uint8)
    cv2.fillConvexPoly(mask, np.round(quad).astype(np.int32), 1)
    return mask > 0


def _terms(left: bool, right: bool, above: bool, below: bool) -> tuple[int, ...] | None:
    """Which of the field's six terms (1, x, y, x², x·y, y²) the wall can
    tell, by the sides of the work it shows on: all of them with a wall on
    three sides; a bend only along the two walls where they face each
    other; a plane where they meet at a corner; nothing with less."""
    count = int(left) + int(right) + int(above) + int(below)
    if count < SIDES_LEAST:
        return None
    if count >= 3:
        return (0, 1, 2, 3, 4, 5)
    if left and right:
        return (0, 1, 2, 5)
    if above and below:
        return (0, 1, 2, 3)
    return (0, 1, 2)


def _fitted(given: Floats, wanted: Floats) -> tuple[Floats, Floats, float]:
    """``wanted`` as ``given @ answer``, with what is far off counting
    less each round: the answer, what each place counted, and the middle
    error."""
    weight = np.ones(len(wanted))
    answer = np.zeros(given.shape[1])
    error = ERROR_LEAST
    for _ in range(ROUNDS):
        answer, *_ = np.linalg.lstsq(given * weight[:, None], wanted * weight, rcond=None)
        off = np.abs(wanted - given @ answer)
        error = max(1.4826 * float(np.median(off)), ERROR_LEAST)
        weight = 1 / np.maximum(1.0, off / (ODD * error))
    return answer, weight, error


def find(
    picture: NDArray[np.uint8],
    work: Quad,
    surround: Quad | None = None,
    chart: Quad | None = None,
) -> Field | None:
    """How the room's light goes across ``picture`` (uint8 RGB, sRGB),
    told by the wall about ``work`` (its corners 0–1 across and down, from
    the top left round by the right; ``surround``: its frame's, where one
    was found; ``chart``: a colour chart's); None where no wall tells."""
    h, w = picture.shape[:2]
    scale = min(1.0, SIDE / max(h, w))
    small: NDArray[Any] = picture
    if scale < 1:
        size = (max(1, round(w * scale)), max(1, round(h * scale)))
        small = cv2.resize(picture, size, interpolation=cv2.INTER_AREA)
    rows, columns = small.shape[:2]
    light = _linear(small)
    seen = light @ np.array(LUMA)

    size_ = np.array([columns, rows], np.float64)
    quad = np.array(work, np.float64)
    charted = np.array(chart, np.float64) if chart is not None else None
    usable = (seen > DARK) & (light.max(axis=2) < TOP) & (light.min(axis=2) > 0)

    told = _by_border(light, seen, usable, quad * size_)
    border = told is not None
    if told is None:
        outer = np.array(surround if surround is not None else work, np.float64) * size_
        told = _by_wall(light, usable, outer, charted * size_ if charted is not None else None)
    if told is None:
        return None
    field, red_plane, blue_plane, left, sides = told

    middle = quad.mean(axis=0)
    at = middle
    if charted is not None:
        at = charted.mean(axis=0)
        if border:
            at = _within(quad, at)
    places = np.vstack([quad, middle[None], (quad + np.roll(quad, -1, axis=0)) / 2])
    logs = _poly(field, places[:, 0] - 0.5, places[:, 1] - 0.5)
    spread = float(np.exp(logs.max() - logs.min()))
    if spread > SPREAD_MOST:
        return None
    return Field(
        light=[round(float(v), 6) for v in field],
        red=[round(float(v), 6) for v in red_plane],
        blue=[round(float(v), 6) for v in blue_plane],
        at=(round(float(at[0]), 5), round(float(at[1]), 5)),
        left=round(left, 4),
        sides=sides,
        spread=round(spread, 3),
        border=border,
    )


Told = tuple[Floats, Floats, Floats, float, int]


def _told(
    light: Floats, ys: NDArray[Any], xs: NDArray[Any], terms: tuple[int, ...], most: float
) -> tuple[Floats, Floats, Floats, float] | None:
    """The field through the light at the places given (rows and columns
    of ``light``), with the ``terms`` they can tell, and the planes of its
    colour; None where they are more than ``most`` off it."""
    rows, columns = light.shape[:2]
    there = light[ys, xs]
    red = np.log(there[:, 0] / there[:, 1])
    blue = np.log(there[:, 2] / there[:, 1])
    x = (xs + 0.5) / columns - 0.5
    y = (ys + 0.5) / rows - 0.5
    all_ = np.stack([np.ones_like(x), x, y, x * x, x * y, y * y], axis=1)
    answer, weight, left = _fitted(all_[:, terms], np.log(there @ np.array(LUMA)))
    if left > most:
        return None
    field = np.zeros(6)
    field[list(terms)] = answer
    plane = all_[:, :3] * weight[:, None]
    red_plane, *_ = np.linalg.lstsq(plane, red * weight, rcond=None)
    blue_plane, *_ = np.linalg.lstsq(plane, blue * weight, rcond=None)
    red_plane[1:] = np.clip(red_plane[1:], -TINT_MOST, TINT_MOST)
    blue_plane[1:] = np.clip(blue_plane[1:], -TINT_MOST, TINT_MOST)
    return field, red_plane, blue_plane, left


def _own(light: Floats, ys: NDArray[Any], xs: NDArray[Any]) -> tuple[NDArray[Any], NDArray[Any]]:
    """Those of the places given that are of their middle colour."""
    there = light[ys, xs]
    red = np.log(there[:, 0] / there[:, 1])
    blue = np.log(there[:, 2] / there[:, 1])
    own = (np.abs(red - np.median(red)) < TINT) & (np.abs(blue - np.median(blue)) < TINT)
    return ys[own], xs[own]


def _by_wall(
    light: Floats, usable: NDArray[np.bool_], outer: Floats, chart: Floats | None
) -> Told | None:
    """The field by the wall about ``outer`` (the work's corners or its
    frame's, in places of ``light``), a chart's place left out."""
    rows, columns = light.shape[:2]
    ring = _inside(_grown(outer, RING_FAR), (rows, columns)) & ~_inside(
        _grown(outer, RING_NEAR), (rows, columns)
    )
    if chart is not None:
        ring &= ~_inside(_grown(chart, CHART_ABOUT), (rows, columns))
    ring &= usable
    if int(ring.sum()) < 4 * SIDE_FEW:
        return None
    ys, xs = _own(light, *np.nonzero(ring))

    # Which sides of the work the wall shows on.
    x0, y0 = outer.min(axis=0)
    x1, y1 = outer.max(axis=0)
    beside = (ys >= y0) & (ys <= y1)
    over = (xs >= x0) & (xs <= x1)
    shown = (
        int((beside & (xs < x0)).sum()) >= SIDE_FEW,
        int((beside & (xs > x1)).sum()) >= SIDE_FEW,
        int((over & (ys < y0)).sum()) >= SIDE_FEW,
        int((over & (ys > y1)).sum()) >= SIDE_FEW,
    )
    terms = _terms(*shown)
    if terms is None:
        return None
    told = _told(light, ys, xs, terms, LEFT_MOST)
    return (*told, sum(shown)) if told is not None else None


def _by_border(light: Floats, seen: Floats, usable: NDArray[np.bool_], work: Floats) -> Told | None:
    """The field by the work's own plain border: a passe-partout, or the
    bare margin of a sheet (``work``: its corners in places of ``light``).

    His cows of 2026-12-05 hang behind glass in a deep black frame on a
    dark grey wall. The wall beside such a frame lies in its shade and
    said the light fell three times across the work; the white mount
    within said 1.75 times, and the mount is where the work is: evened by
    the wall, the mount came out darker on the lit side than on the
    other. A mount is of one colour as a wall is, lies in the work's own
    plane and under its glass: where a work has one it is the better
    gauge. None where the band inside the work's edge is no plain light
    surface on at least three of its four sides (a painting: the wall
    tells)."""
    for step in range(BORDER_STEPS):
        told = _by_band(light, seen, usable, work, step * BORDER_STEP)
        if told is not None:
            return told
    return None


def _by_band(
    light: Floats, seen: Floats, usable: NDArray[np.bool_], work: Floats, deeper: float
) -> Told | None:
    """:func:`_by_border` of the band ``deeper`` in than the first."""
    rows, columns = light.shape[:2]
    inner = _grown(work, -(BORDER_FAR + deeper))
    band = _inside(_grown(work, -(BORDER_NEAR + deeper)), (rows, columns)) & ~_inside(
        inner, (rows, columns)
    )
    ys, xs = np.nonzero(band)
    if len(ys) < 4 * SIDE_FEW:
        return None
    x0, y0 = inner.min(axis=0)
    x1, y1 = inner.max(axis=0)
    sides = (xs < x0, xs > x1, ys < y0, ys > y1)
    good = usable[ys, xs] & (seen[ys, xs] >= BORDER_LIGHT)
    if not good.any():
        return None
    there = light[ys[good], xs[good]]
    red = np.log(there[:, 0] / there[:, 1])
    blue = np.log(there[:, 2] / there[:, 1])
    own = np.zeros(len(ys), bool)
    own[good] = (np.abs(red - np.median(red)) < TINT) & (np.abs(blue - np.median(blue)) < TINT)
    kept = np.ones(len(ys), bool)
    missing = 0
    for side in sides:
        count = int((own & side).sum())
        if count < SIDE_FEW or count < BORDER_SHARE * int(side.sum()):
            # No plain border on this side: it tells nothing.
            missing += 1
            kept &= ~side
    if missing > BORDER_MISSING:
        return None
    own &= kept
    told = _told(light, ys[own], xs[own], (0, 1, 2, 3, 4, 5), BORDER_LEFT)
    return (*told, 4 - missing) if told is not None else None


def _within(quad: Floats, place: Floats) -> Floats:
    """``place`` where it lies within ``quad`` (4 × 2, convex), else where
    the way to it from the quad's middle leaves the quad: a field told by
    the work's border says nothing of the wall beyond it."""
    middle = quad.mean(axis=0)
    way = place - middle
    reach = 1.0
    for k in range(4):
        a, b = quad[k], quad[(k + 1) % 4]
        edge = b - a
        across = way[0] * edge[1] - way[1] * edge[0]
        if abs(across) < 1e-12:
            continue
        t = ((a[0] - middle[0]) * edge[1] - (a[1] - middle[1]) * edge[0]) / across
        if 0 < t < reach:
            reach = t
    return middle + way * reach


def _poly(c: NDArray[Any], x: NDArray[Any], y: NDArray[Any]) -> NDArray[Any]:
    return c[0] + c[1] * x + c[2] * y + c[3] * x * x + c[4] * x * y + c[5] * y * y


def uneven(field: Field | None) -> bool:
    """Whether there is anything to take out: a field, and light that
    differs across the work by more than :data:`SPREAD_LEAST`."""
    return field is not None and field.spread >= SPREAD_LEAST


def apply(picture: NDArray[np.uint8], field: Field) -> NDArray[np.uint8]:
    """``picture`` (uint8 RGB, sRGB, the whole photograph the field was
    found in, at any size) in even light: each place's light times what
    the field is at :attr:`Field.at` over what it is there (no more than
    :data:`GAIN_MOST` either way), a colour past what can be shown brought
    towards its grey (:func:`.rawchart.within`)."""
    pixels = np.ascontiguousarray(picture)
    out = np.empty_like(pixels)
    rows, columns = pixels.shape[:2]
    x = (np.arange(columns) + 0.5) / columns - 0.5
    y = (np.arange(rows) + 0.5) / rows - 0.5
    ax, ay = field.at[0] - 0.5, field.at[1] - 0.5
    # The colour's planes, a column's share times a row's.
    across = np.stack([np.exp(-(c[1] * (x - ax))) for c in (field.red, field.blue)])
    down = np.stack([np.exp(-(c[2] * (y - ay))) for c in (field.red, field.blue)])
    _even_pixels(
        pixels,
        out,
        np.array(field.light, np.float64),
        x,
        y,
        ax,
        ay,
        across,
        down,
        float(np.log(GAIN_MOST)),
        np.array(LUMA, np.float32),
        _linear(np.arange(256)).astype(np.float32),
    )
    return out


@numba.njit(cache=True, nogil=True)
def _even_pixels(
    pixels: NDArray[np.uint8],
    out: NDArray[np.uint8],
    c: NDArray[np.float64],
    xs: NDArray[np.float64],
    ys: NDArray[np.float64],
    ax: float,
    ay: float,
    across: NDArray[np.float64],
    down: NDArray[np.float64],
    most_: float,
    luma: NDArray[np.float32],
    eight: NDArray[np.float32],
) -> None:  # pragma: no cover - compiled
    rows, columns = pixels.shape[0], pixels.shape[1]
    there = c[0] + c[1] * ax + c[2] * ay + c[3] * ax * ax + c[4] * ax * ay + c[5] * ay * ay
    for row in range(rows):
        y = ys[row]
        for column in range(columns):
            x = xs[column]
            here = c[0] + c[1] * x + c[2] * y + c[3] * x * x + c[4] * x * y + c[5] * y * y
            even = math.exp(min(max(there - here, -most_), most_))
            r = np.float32(
                eight[pixels[row, column, 0]] * np.float32(even * across[0, column] * down[0, row])
            )
            g = np.float32(eight[pixels[row, column, 1]] * np.float32(even))
            b = np.float32(
                eight[pixels[row, column, 2]] * np.float32(even * across[1, column] * down[1, row])
            )
            # ``within``: a colour past what can be shown towards its grey.
            grey = min(
                max(r * luma[0] + g * luma[1] + b * luma[2], np.float32(0.0)), np.float32(1.0)
            )
            high = max(r, g, b)
            over = (high - 1) / max(high - grey, 1e-6) if high > 1 else 0.0
            towards = min(max(over, 0.0), 1.0)
            for k, light in ((0, r), (1, g), (2, b)):
                v = min(max(float(light + towards * (grey - light)), 0.0), 1.0)
                coded = v * 12.92 if v <= 0.0031308 else 1.055 * v ** (1 / 2.4) - 0.055
                out[row, column, k] = np.uint8(np.rint(255 * coded))


__all__ = ["Field", "apply", "find", "uneven"]
