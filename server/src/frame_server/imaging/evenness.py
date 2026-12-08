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
#: The phone's lamp (:func:`by_lamp`): the longest side the pair's two
#: photographs are laid on each other and on the photograph at, and the
#: fewest marks that must hold a laying.
LAMP_SIDE = 1024
LAMP_MARKS = 40
#: So much of the work's size within its corners is left out: a frame's
#: bar, the shade at a canvas's edge.
LAMP_IN = 0.03
#: The lamp tells nothing where it adds less than this to the room's
#: light over the work (the middle of all places): his still life of
#: 2026-12-06 stood in daylight, the flash added 0.18 and what it said
#: was noise; his cows had 1.2 and 1.5, his bridge 2.3, his tram 9.6…
LAMP_LEAST = 0.8
#: …and a place counts only where it adds this much (a black the lamp
#: hardly lights, the lamp's own shadow).
LAMP_HERE = 0.25
#: The fewest such places.
LAMP_FEW = 400
#: The most the places may be off the field (the middle error, log of
#: light): paint that shines back at the lamp and a print's reflections
#: are off it (his cows 0.09–0.10, his bridge 0.11, his tram's thick
#: paint 0.16), what is no work in a room's light is further.
LAMP_LEFT = 0.2
#: The lamp is no surer than this: light it says differs less across the
#: work is left as it is (it was 0.05 off his cows' mount in the middle
#: and 0.16 at a corner).
LAMP_WORTH = 1.3
#: The plane found from the work's corners must be one a lens of this
#: length sees: its two sides' lengths within this of each other (log).
LAMP_SHAPE = 0.25
#: How light a colour is (linear light).
#: A wall's word and the lamp's further apart than this many times
#: somewhere on the work: one of them is wrong (:func:`chosen`).
APART_MOST = 1.3

#: A wall's word is held against the same wall read from a ring begun so
#: much of the work's size further out (:func:`twice`): sure where the
#: two leave the work no further apart than :data:`RING_SURE` times, and
#: the further ring's where they are more than :data:`RING_DOUBT` apart.
#: The shadow a canvas casts lies nearest it: his bridge of 2026-12-06
#: read 3.5 times by the nearer ring and 1.9 by the further (1.8 apart;
#: its flash said 2.15), where his other walls were 1.01 to 1.15 apart.
RING_OUT = 0.03
RING_SURE = 1.1
RING_DOUBT = 1.25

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
    #: Told by the phone's lamp (:func:`by_lamp`), not by wall or border.
    lamp: bool = False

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
            lamp=bool(data.get("lamp", False)),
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
    return _found(_linear(_small(picture, SIDE)), work, surround, chart, top=TOP, border=True)


def by_light(
    light: NDArray[np.float32],
    work: Quad,
    surround: Quad | None = None,
    chart: Quad | None = None,
) -> Field | None:
    """:func:`find` of the wall alone in the photograph's light as it was
    before a picture was made of it (H × W × 3, the true light a chart
    set, ``rawchart``'s matrix times the sensor's, nothing cut off at 1).

    A picture shows no light past its white, and its white is the
    chart's: a wall lit more than the chart is past it, and such places
    tell nothing (:data:`TOP`). His Girl with a Pearl of 2026-12-08 lay
    on a blue table with a lamp's light from the left, 2.2 times the
    chart's left of the canvas: the wall's blue was past the picture's
    white there, a third of the ring told nothing, and no field went
    through the rest; the scan stayed as it was lit, 1.2 to 1.4 times too
    light (Mateusz 17:01 UTC, of that scan and one in an even light four
    minutes before: "Sprawdź dlaczego efekt różni się kolorystycznie";
    17:23: "Spróbuj zadziałać w obydwu sytuacjach"). In the light itself
    the same wall is 0.063 off a field of 2.7 times, and the work evened
    by it within a tenth of his scans in an even light. A mount is not
    looked for here: under glass the room lies on it in the first
    photograph, and it is read in the scan made of the three."""
    small = np.asarray(_small(np.asarray(light, np.float32), SIDE), np.float64)
    return _found(small, work, surround, chart, top=math.inf, border=False)


def _found(
    light: Floats,
    work: Quad,
    surround: Quad | None,
    chart: Quad | None,
    top: float,
    border: bool,
) -> Field | None:
    """:func:`find` in ``light`` (linear, no longer than :data:`SIDE`):
    what is as light as ``top`` or more tells nothing; a plain border of
    the work's own is looked for where ``border`` says."""
    rows, columns = light.shape[:2]
    seen = light @ np.array(LUMA)

    size_ = np.array([columns, rows], np.float64)
    quad = np.array(work, np.float64)
    charted = np.array(chart, np.float64) if chart is not None else None
    usable = (seen > DARK) & (light.max(axis=2) < top) & (light.min(axis=2) > 0)

    told = _by_border(light, seen, usable, quad * size_) if border else None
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


def _seen(light: NDArray[Any]) -> NDArray[np.uint8]:
    """Linear light (one number a place) as a grey picture marks are
    found in: its middle light at a fifth, the photograph's curve."""
    grey = np.asarray(light, np.float64)
    middle = float(np.median(grey))
    grey = np.clip(grey * (0.2 / middle if middle > 0 else 1.0), 0, 1)
    coded = np.where(grey <= 0.0031308, grey * 12.92, 1.055 * grey ** (1 / 2.4) - 0.055)
    return np.rint(255 * coded).astype(np.uint8)


def _laid(theirs: NDArray[np.uint8], ours: NDArray[np.uint8]) -> Floats | None:
    """How ``theirs`` (a grey picture) lies on ``ours``: the 3 × 3 that
    takes a place of the first to the second, None where too few marks
    hold it."""
    sift = cv2.SIFT_create(8000, contrastThreshold=0.02)  # type: ignore[attr-defined]
    k1, d1 = sift.detectAndCompute(theirs, None)
    k2, d2 = sift.detectAndCompute(ours, None)
    if d1 is None or d2 is None or len(k1) < LAMP_MARKS or len(k2) < LAMP_MARKS:
        return None
    pairs = cv2.BFMatcher(cv2.NORM_L2).knnMatch(d1, d2, k=2)
    good = [p[0] for p in pairs if len(p) == 2 and p[0].distance < 0.8 * p[1].distance]
    if len(good) < LAMP_MARKS:
        return None
    src = np.array([k1[m.queryIdx].pt for m in good], np.float32)
    dst = np.array([k2[m.trainIdx].pt for m in good], np.float32)
    found, held = cv2.findHomography(src, dst, cv2.USAC_MAGSAC, 2.0)
    if found is None or held is None or int(held.sum()) < LAMP_MARKS:
        return None
    return np.asarray(found, np.float64)


def _small(picture: NDArray[Any], side: int) -> NDArray[Any]:
    rows, columns = picture.shape[:2]
    scale = min(1.0, side / max(rows, columns))
    if scale >= 1:
        return picture
    size = (max(1, round(columns * scale)), max(1, round(rows * scale)))
    return cv2.resize(picture, size, interpolation=cv2.INTER_AREA)


def by_lamp(
    room: NDArray[np.float32],
    lit: NDArray[np.float32],
    scale: float,
    picture: NDArray[np.uint8],
    work: Quad,
    focal: float,
    chart: Quad | None = None,
) -> Field | None:
    """How the room's light goes across ``picture``, told by the phone's
    lamp where no wall and no border tells it (Mateusz 2026-12-06 09:58
    UTC: "Zastanów się jak możemy wyrównywać światło dla dzieł które nie
    wiszą na jednolitej ścianie"; 10:02: "Spróbujmy 2").

    ``room`` and ``lit`` are the scan's pair: the work from one place
    without the lamp and with it (the sensor's linear light, one number a
    place, each 0–1 of its own photograph: its green, which a ProRAW
    keeps as the sensor had it while red and blue are stored in each
    photograph's own white balance), ``scale`` what ``lit`` is multiplied by to be
    at ``room``'s exposure (their times and gains, and what each DNG says
    of its own numbers). The lamp only adds light, so ``lit·scale − room``
    is the work in the lamp's light alone, and the room's picture over it
    is the room's light over the lamp's, whatever is painted there. The
    lamp's light on a plane is known: it falls with the square of the way
    to a place and with the slant it meets it at (the flash of his phone
    is even within its lens's view: on his cows' mount and his bridge's
    wall of 2026-12-06 that alone told it to 6–9 %, and how the room's
    light leans across the whole work to 5–6 % of what the mount said,
    0.16 at a corner, where nothing done left 16 %; its torch has a
    narrow beam and was 34 % off). It tells a plane of light, never a
    bend. The work's own plane is known by its corners in ``picture``
    (``work``), seen in the pair by where the pair lies on the photograph,
    with a lens whose length is ``focal`` of its picture's diagonal.

    None where the two cannot be laid on each other or on the photograph,
    where the lamp is weak beside the room (:data:`LAMP_LEAST`), where
    what it says is no smooth light (:data:`LAMP_LEFT`), or light that
    differs less than the lamp is sure of (:data:`LAMP_WORTH`)."""
    if room.shape != lit.shape or room.ndim != 2 or scale <= 0 or focal <= 0:
        return None
    bare = _small(np.asarray(room, np.float32), LAMP_SIDE)
    lamp = _small(np.asarray(lit, np.float32), LAMP_SIDE)
    rows, columns = bare.shape[:2]
    front = _small(picture, LAMP_SIDE)
    prow, pcolumn = front.shape[:2]
    seen = _seen(bare)
    on_room = _laid(_seen(lamp), seen)
    on_picture = _laid(seen, np.asarray(cv2.cvtColor(front, cv2.COLOR_RGB2GRAY), np.uint8))
    if on_room is None or on_picture is None:
        return None

    # The work in the pair's picture, and the plane it lies in.
    quad = np.array(work, np.float64)
    corners = quad * np.array([pcolumn, prow], np.float64)
    back = np.linalg.inv(on_picture)
    there = cv2.perspectiveTransform(corners[None], back)[0]
    across = (np.linalg.norm(corners[1] - corners[0]) + np.linalg.norm(corners[2] - corners[3])) / 2
    down = (np.linalg.norm(corners[3] - corners[0]) + np.linalg.norm(corners[2] - corners[1])) / 2
    if across <= 0 or down <= 0:
        return None
    shape = down / across
    plane = cv2.getPerspectiveTransform(
        np.array([[0, 0], [1, 0], [1, shape], [0, shape]], np.float32), there.astype(np.float32)
    )
    length = focal * math.hypot(columns, rows)
    lens = np.array([[length, 0, columns / 2], [0, length, rows / 2], [0, 0, 1]])
    posed = np.linalg.inv(lens) @ plane
    first, second = float(np.linalg.norm(posed[:, 0])), float(np.linalg.norm(posed[:, 1]))
    if min(first, second) <= 0 or abs(math.log(first / second)) > LAMP_SHAPE:
        return None
    each = 2 / (first + second)
    normal = np.cross(posed[:, 0], posed[:, 1])
    normal /= np.linalg.norm(normal)
    origin = posed[:, 2] * each

    # The lamp's picture on the room's, both as small as the wall is looked at.
    over = cv2.warpPerspective(
        lamp, on_room, (columns, rows), flags=cv2.INTER_LINEAR, borderValue=-1.0
    )
    whole = ((over >= 0) & (over < TOP) & (bare < TOP)).astype(np.float32)
    small = min(1.0, SIDE / max(rows, columns))
    size = (max(1, round(columns * small)), max(1, round(rows * small)))
    a = cv2.resize(bare, size, interpolation=cv2.INTER_AREA).astype(np.float64)
    b = cv2.resize(over, size, interpolation=cv2.INTER_AREA).astype(np.float64) * scale
    sure = cv2.resize(whole, size, interpolation=cv2.INTER_AREA) > 0.999
    alone = b - a
    inner = _grown(there, -LAMP_IN) * small
    within = _inside(inner, a.shape) & sure & (a > 0)
    if int(within.sum()) < LAMP_FEW:
        return None
    if float(np.median(alone[within] / a[within])) < LAMP_LEAST:
        return None
    within &= alone > LAMP_HERE * a
    if int(within.sum()) < LAMP_FEW:
        return None
    ys, xs = np.nonzero(within)

    # Each place's way from the lens and the slant the lamp meets it at.
    places = np.stack([(xs + 0.5) / small, (ys + 0.5) / small, np.ones(len(xs))])
    rays = np.linalg.inv(lens) @ places
    rays /= np.linalg.norm(rays, axis=0)
    slant = np.abs(normal @ rays)
    way = (normal @ origin) / (normal @ rays)
    if (slant <= 0).any() or (way <= 0).any():
        return None
    told = np.log(a[ys, xs]) - np.log(alone[ys, xs]) + np.log(slant) - 2 * np.log(way)

    # Where each lies in the photograph.
    at_picture = cv2.perspectiveTransform(places[:2].T[None], on_picture)[0]
    x = at_picture[:, 0] / pcolumn - 0.5
    y = at_picture[:, 1] / prow - 0.5
    # A plane and no more: the lamp is not sure enough to tell a bend
    # (with one, it was 0.08 off his cows' mount and a quarter at a
    # corner; as a plane 0.05 and 0.16).
    plane_, _, left = _fitted(np.stack([np.ones_like(x), x, y], axis=1), told)
    if left > LAMP_LEFT:
        return None
    field = np.array([*plane_, 0.0, 0.0, 0.0])

    middle = quad.mean(axis=0)
    at = _within(quad, np.array(chart, np.float64).mean(axis=0)) if chart is not None else middle
    spots = np.vstack([quad, middle[None], (quad + np.roll(quad, -1, axis=0)) / 2])
    logs = _poly(field, spots[:, 0] - 0.5, spots[:, 1] - 0.5)
    spread = float(np.exp(logs.max() - logs.min()))
    if spread > SPREAD_MOST or spread < LAMP_WORTH:
        return None
    return Field(
        light=[round(float(v), 6) for v in field],
        red=[0.0, 0.0, 0.0],
        blue=[0.0, 0.0, 0.0],
        at=(round(float(at[0]), 5), round(float(at[1]), 5)),
        left=round(left, 4),
        sides=0,
        spread=round(spread, 3),
        lamp=True,
    )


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


def apart(one: Field, other: Field, work: Quad) -> float:
    """How many times apart, at most, the work would come out by the two
    fields: at its corners, the middles of its sides and its middle, each
    field from where ``one`` leaves the light as it is."""
    quad = np.array(work, np.float64)
    places = np.vstack(
        [
            quad,
            quad.mean(axis=0)[None],
            (quad + np.roll(quad, -1, axis=0)) / 2,
            np.array(one.at)[None],
        ]
    )
    logs = [
        _poly(np.array(field.light), places[:, 0] - 0.5, places[:, 1] - 0.5)
        for field in (one, other)
    ]
    off = (logs[0][:-1] - logs[0][-1]) - (logs[1][:-1] - logs[1][-1])
    return float(np.exp(np.abs(off).max()))


def settled(told: Field | None, further: Field | None, work: Quad) -> tuple[Field | None, bool]:
    """What a wall's word comes to, held against the same wall read from
    further out, and whether it is sure (:func:`twice`). A border's word
    and no word are as they are, and neither is sure: under glass the
    room lies on a mount in the scan's first photograph."""
    if told is None or told.border:
        return told, False
    if further is None or further.border:
        return told, False
    off = apart(told, further, work)
    if off > RING_DOUBT:
        return further, False
    return told, off <= RING_SURE


def twice(
    picture: NDArray[np.uint8],
    work: Quad,
    surround: Quad | None = None,
    chart: Quad | None = None,
) -> tuple[Field | None, bool]:
    """:func:`find`, a wall's word held against the same wall read from a
    ring begun :data:`RING_OUT` further out: the light, and whether the
    wall tells it surely. A sure wall needs no second witness: the scan
    whose first photograph has one takes no pair with the phone's flash
    (Mateusz 2026-12-06 20:26 UTC: "Wolę szybszy skan gdy błysk nie jest
    potrzebny")."""
    told = find(picture, work, surround, chart)
    if told is None or told.border:
        return told, False
    outer = _grown(np.array(surround if surround is not None else work, np.float64), RING_OUT)
    further = find(picture, work, [(float(x), float(y)) for x, y in outer], chart)
    return settled(told, further, work)


def twice_by_light(
    light: NDArray[np.float32],
    work: Quad,
    surround: Quad | None = None,
    chart: Quad | None = None,
) -> tuple[Field | None, bool]:
    """:func:`twice` of :func:`by_light`."""
    told = by_light(light, work, surround, chart)
    if told is None:
        return None, False
    outer = _grown(np.array(surround if surround is not None else work, np.float64), RING_OUT)
    further = by_light(light, work, [(float(x), float(y)) for x, y in outer], chart)
    return settled(told, further, work)


def chosen(told: Field | None, lamp: Field | None, work: Quad) -> Field | None:
    """The light to go by where the wall or the border told ``told`` and
    the phone's lamp ``lamp`` of the same ``work`` (either may be None).

    The lamp is for where nothing else tells the light. Where a wall
    tells it too, the lamp is a second witness: the two were 1.1 to 1.25
    times apart on his cows and his tram of 2026-12-06, and 1.4 on his
    bridge, whose wall said 3.3 times where its lamp said 2.15 (the
    wall's fit has two answers there, by how much of the shadow under the
    canvas its ring takes in: 3.3–3.5 and 1.9). Further apart than
    :data:`APART_MOST` one of them is wrong, and the one that changes the
    scan less is gone by. A border's word is not doubted: the lamp bore
    it out to a hundredth on his cows."""
    if told is None:
        return lamp
    if lamp is None or told.border:
        return told
    if apart(told, lamp, work) > APART_MOST and lamp.spread < told.spread:
        return lamp
    return told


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
