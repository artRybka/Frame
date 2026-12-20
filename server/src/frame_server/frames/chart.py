"""A frame's inks as they look, read from a photograph of its chart.

The frame shows the chart (:func:`draw`): every ink as plain fields in
several places, the paper in each corner and in the middle, and a marker
in each corner of the canvas. He photographs the frame with a colour chart
beside it, so the photograph's colours are the true ones. The markers say
where the fields lie in it (:func:`read`), whatever is about the frame.

The chart of 1.145.624 to 626 had every pair of inks as a chequer of
single dots too, and the inks that told those best were his to go by:
through a phone's camera such a chequer is not what a dither's mixes look
like (black with white came out at half their mean and bluish, the inks
fitted to it had a violet black), while two photographs of a picture on
his frame bore out the plain inks mixing as light (docs/EXPERIMENTS.md
P4). So the fields are the plain inks' alone (Mateusz 2026-12-20 23:30
UTC: "jeżeli nie będziemy korzystali z pól mieszanych, to może warto je
usunąć z tablicy próbnej i powiększyć (albo powielić dla uśrednienia gdy
światło nie jest jednolite na zdjęciu testowym)"): each ink four times,
its fields in pairs across the chart's middle, so a light that leans
across the chart leaves their mean where it was; the paper's five fields
say how the light leans, and it is taken out first.
"""

from __future__ import annotations

from dataclasses import dataclass, field

import cv2
import numpy as np
from PIL import Image

from ..imaging import brightness
from ..imaging.color import linear_to_u8, u8_to_linear
from ..imaging.palette import RGB, Palette, PaletteColor
from .inked import Inked

#: The markers' dictionary and their ids, clockwise from the top left.
_DICTIONARY = cv2.aruco.DICT_4X4_50
MARKERS = (14, 15, 16, 17)
#: The markers of the chart with mixed fields (1.145.624 to 626): a
#: photograph of that one is told of, not read as this one.
OLD_MARKERS = (10, 11, 12, 13)
#: Shares of the canvas's short side: a marker's side, its distance from
#: the canvas's edges, the room between fields.
MARKER = 0.13
INSET = 0.035
GAP = 0.012
GRID = 5  # fields a side
#: The fields other than the paper's (row, column), each with the one
#: across the chart's middle from it: an ink has its fields in such
#: pairs, the first ink the first pair and the sixth, and so on, and no
#: two fields of one ink lie side by side.
_PAIRS = ((0, 1), (0, 2), (0, 3), (1, 0), (1, 3), (2, 1), (1, 4), (1, 1), (1, 2), (2, 0))
#: The middle of a field that is read (its edges lie against others).
READ = 0.5
#: The reference white's level (as :data:`imaging.palette.SPECTRA6`): a
#: photograph's exposure is not the panel's lightness.
WHITE_LEVEL = 190
#: A field's unevenness (its light's deviation over its mean) from which it
#: is told of, and from which the photograph is no reading at all.
UNEVEN = 0.15
#: How much lighter the light may be at one end of the chart than at the
#: other before he is told (it is taken out either way), and how far the
#: paper's fields may then still lie apart, or an ink's own (over the
#: paper's light): a reflection or a shadow on one of them.
LEANS = 1.12
APART = 0.06

INK_NAMES = {
    "black": "czarnej",
    "white": "białej",
    "yellow": "żółtej",
    "red": "czerwonej",
    "blue": "niebieskiej",
    "green": "zielonej",
}


class ChartError(ValueError):
    """The photograph is not one of the chart, or cannot be read."""


@dataclass(frozen=True)
class Field:
    """One field of the chart: its ink and where it lies."""

    ink: str
    box: tuple[int, int, int, int]  # x0, y0, x1, y1 on the canvas


def _inks(palette: Palette) -> list[list[str]]:
    """Which ink each field shows, row by row."""
    white = palette.names[palette.white_index()]
    others = [name for name in palette.names if name != white]
    rows = [[white] * GRID for _ in range(GRID)]
    for i, (row, col) in enumerate(_PAIRS):
        ink = others[i % len(others)] if others else white
        rows[row][col] = rows[GRID - 1 - row][GRID - 1 - col] = ink
    return rows


def _area(canvas: tuple[int, int]) -> tuple[int, int, int, int]:
    """Where the fields go: between the markers, which stand at the ends
    of the canvas's long side."""
    w, h = canvas
    short = min(w, h)
    band = round(short * (INSET + MARKER + INSET))
    edge = round(short * INSET)
    if w >= h:
        return band, edge, w - band, h - edge
    return edge, band, w - edge, h - band


def fields(canvas: tuple[int, int], palette: Palette) -> list[Field]:
    x0, y0, x1, y1 = _area(canvas)
    gap = round(min(canvas) * GAP)
    cw, ch = (x1 - x0 + gap) / GRID, (y1 - y0 + gap) / GRID
    out = []
    for row, inks in enumerate(_inks(palette)):
        for col, ink in enumerate(inks):
            fx, fy = round(x0 + col * cw), round(y0 + row * ch)
            out.append(Field(ink, (fx, fy, round(fx + cw - gap), round(fy + ch - gap))))
    return out


def _marker_boxes(canvas: tuple[int, int]) -> list[tuple[int, int, int]]:
    """(x, y, side) of the four markers, clockwise from the top left."""
    w, h = canvas
    short = min(w, h)
    side, edge = round(short * MARKER), round(short * INSET)
    return [
        (edge, edge, side),
        (w - edge - side, edge, side),
        (w - edge - side, h - edge - side, side),
        (edge, h - edge - side, side),
    ]


def draw(canvas: tuple[int, int], palette: Palette) -> Inked:
    """The chart for a frame of ``canvas``, in pure inks."""
    w, h = canvas
    white, black = palette.white_index(), palette.black_index()
    indices = np.full((h, w), white, dtype=np.uint8)
    dictionary = cv2.aruco.getPredefinedDictionary(_DICTIONARY)
    for marker, (x, y, side) in zip(MARKERS, _marker_boxes(canvas), strict=True):
        bits = cv2.aruco.generateImageMarker(dictionary, marker, side)
        indices[y : y + side, x : x + side] = np.where(bits < 128, black, white)
    for each in fields(canvas, palette):
        x0, y0, x1, y1 = each.box
        # A black line round each field: the paper's own is found too.
        indices[y0 - 2 : y1 + 2, x0 - 2 : x1 + 2] = black
        indices[y0:y1, x0:x1] = palette.index(each.ink)
    return Inked(indices=indices, palette=palette, original=palette.device_u8()[indices])


# -- reading ---------------------------------------------------------------


@dataclass
class Reading:
    """What a photograph of the chart told."""

    #: The inks as their fields show them (white at the reference level).
    palette: Palette
    #: The same, by name.
    plain: dict[str, RGB]
    #: How far an ink's own fields lie apart at most, the light across the
    #: chart taken out (over the paper's light).
    off: float
    warnings: list[str] = field(default_factory=list)


def _found(photo: np.ndarray, markers: tuple[int, ...] = MARKERS) -> dict[int, np.ndarray]:
    grey = cv2.cvtColor(photo, cv2.COLOR_RGB2GRAY)
    detector = cv2.aruco.ArucoDetector(
        cv2.aruco.getPredefinedDictionary(_DICTIONARY), cv2.aruco.DetectorParameters()
    )
    found: dict[int, np.ndarray] = {}
    for scale in (1.0, 0.5, 0.25):  # large photographs: the markers are found smaller
        small = (
            grey
            if scale == 1.0
            else cv2.resize(grey, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
        )
        corners, ids, _ = detector.detectMarkers(small)
        if ids is None:
            continue
        for quad, marker in zip(corners, ids.flatten(), strict=True):
            if int(marker) in markers and int(marker) not in found:
                found[int(marker)] = quad.reshape(4, 2) / scale
        if len(found) == len(markers):
            break
    return found


def has_chart(photo: Image.Image) -> bool:
    """Whether ``photo`` shows the chart (three of its markers at least),
    this one or the one before it (which :func:`read` then tells of)."""
    return len(_found(np.asarray(photo.convert("RGB")), MARKERS + OLD_MARKERS)) >= 3


def _upright(canvas: tuple[int, int], found: dict[int, np.ndarray]) -> np.ndarray:
    """The way from the canvas to the photograph, by the markers' corners."""
    src, dst = [], []
    for marker, (x, y, side) in zip(MARKERS, _marker_boxes(canvas), strict=True):
        if marker not in found:
            continue
        # ArUco's corners: clockwise from the marker's own top left.
        src += [(x, y), (x + side, y), (x + side, y + side), (x, y + side)]
        dst += [tuple(point) for point in found[marker]]
    way, _ = cv2.findHomography(np.array(src, np.float32), np.array(dst, np.float32))
    if way is None:
        raise ChartError("Nie udało się ustalić położenia planszy na zdjęciu.")
    return np.asarray(way, dtype=np.float64)


def _level(lin: np.ndarray) -> np.ndarray:
    return np.asarray(lin @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32))


def unlit(light: np.ndarray, bright: float) -> np.ndarray:
    """``light`` (linear, … × 3) as it was before a scan's brightness made
    it ``bright`` (:func:`..imaging.brightness.lit`, undone): a scan shown
    with deeper dark tones is no measurement of the inks' black."""
    table = brightness.curve(bright).astype(np.float64)
    table = np.maximum.accumulate(table)
    seen = np.clip(light @ brightness.LUMA.astype(np.float64), 0.0, 1.0)
    was = np.interp(seen, table, np.linspace(0.0, 1.0, len(table)))
    gain = np.where(seen > 1e-6, was / np.maximum(seen, 1e-6), 1.0)
    return np.asarray(np.clip(light * gain[..., None], 0.0, 1.0), dtype=np.float32)


def measure(
    photo: Image.Image, canvas: tuple[int, int], palette: Palette, bright: float | None = None
) -> tuple[list[Field], np.ndarray, np.ndarray]:
    """The chart's fields, each one's colour in the photograph (linear
    light) and its unevenness. ``bright``: how light the scan was made
    (:mod:`..imaging.brightness`), taken back out first."""
    rgb = np.asarray(photo.convert("RGB"))
    found = _found(rgb)
    if len(found) < 3:
        if len(_found(rgb, OLD_MARKERS)) >= 3:
            raise ChartError(
                "To plansza barw starszego wzoru. Pokaż planszę na ramce jeszcze raz "
                "i zeskanuj nową."
            )
        raise ChartError("Na zdjęciu nie widać planszy kalibracyjnej (znaczników w rogach ramki).")
    way = _upright(canvas, found)
    w, h = canvas
    # The photograph laid on the canvas, a pixel a pixel.
    flat = cv2.warpPerspective(rgb, way, (w, h), flags=cv2.INTER_AREA | cv2.WARP_INVERSE_MAP)
    lin = u8_to_linear(flat)
    if bright is not None and abs(bright) > 0.005:
        lin = unlit(lin.astype(np.float64), bright)
    all_fields = fields(canvas, palette)
    colours = np.zeros((len(all_fields), 3), dtype=np.float64)
    spread = np.zeros(len(all_fields), dtype=np.float64)
    for i, each in enumerate(all_fields):
        x0, y0, x1, y1 = each.box
        dx, dy = (x1 - x0) * (1 - READ) / 2, (y1 - y0) * (1 - READ) / 2
        part = lin[round(y0 + dy) : round(y1 - dy), round(x0 + dx) : round(x1 - dx)]
        coarse = cv2.resize(part, (6, 6), interpolation=cv2.INTER_AREA)
        level = _level(coarse)
        colours[i] = part.reshape(-1, 3).mean(axis=0)
        spread[i] = float(level.std() / max(float(level.mean()), 1e-4))
    return all_fields, colours, spread


def _leaning(
    all_fields: list[Field], level: np.ndarray, white: str, canvas: tuple[int, int]
) -> tuple[np.ndarray, float]:
    """The light at each field over the light in the chart's middle, by a
    plane through the paper's fields, and how far those fields then still
    lie from it at most."""
    w, h = canvas
    where = np.array(
        [
            [1.0, (f.box[0] + f.box[2]) / 2 / w - 0.5, (f.box[1] + f.box[3]) / 2 / h - 0.5]
            for f in all_fields
        ]
    )
    paper = np.array([f.ink == white for f in all_fields])
    if paper.sum() < 3:
        return np.ones(len(all_fields)), 0.0
    plane, *_ = np.linalg.lstsq(where[paper], level[paper], rcond=None)
    light = where @ plane
    middle = float(plane[0])
    if middle <= 1e-4 or float(light.min()) < 0.3 * middle:
        return np.ones(len(all_fields)), 0.0  # no light to go by: left as it is
    left = float(np.abs(level[paper] / light[paper] - 1.0).max())
    return light / middle, left


def _middle(values: np.ndarray) -> np.ndarray:
    """The mean of an ink's fields without its lightest and its darkest
    where there are four or more: a reflection on one is not the ink."""
    if len(values) < 4:
        return np.asarray(values.mean(axis=0))
    order = np.argsort(_level(values))
    return np.asarray(values[order[1:-1]].mean(axis=0))


def _rgb(lin: np.ndarray) -> RGB:
    r, g, b = (int(v) for v in linear_to_u8(np.asarray(lin, dtype=np.float32)))
    return r, g, b


def read(
    photo: Image.Image,
    canvas: tuple[int, int],
    palette: Palette,
    name: str,
    bright: float | None = None,
) -> Reading:
    """``palette``'s inks as ``photo`` of the chart on a frame of ``canvas``
    shows them. The photograph's exposure is taken out (the paper at the
    reference level), its colour kept: it is to be a scan in a colour
    chart's colours, ``bright`` how light that scan was made (taken back
    out: None or 0, as the chart measured it)."""
    all_fields, colours, spread = measure(photo, canvas, palette, bright)
    names = palette.names
    white_ink = names[palette.white_index()]
    paper = [i for i, f in enumerate(all_fields) if f.ink == white_ink]
    if float(_level(colours[paper]).max()) < 0.02:
        raise ChartError("Zdjęcie planszy jest zbyt ciemne.")
    uneven = [i for i, s in enumerate(spread) if s > UNEVEN]
    if len(uneven) > len(all_fields) // 3:
        raise ChartError(
            "Plansza jest nierówno oświetlona albo ma odblaski: zeskanuj ją jeszcze raz."
        )
    warnings: list[str] = []
    if uneven:
        warnings.append(
            f"{len(uneven)} z {len(all_fields)} pól jest nierówno oświetlonych "
            "(odblask albo cień?)."
        )
    # The light across the chart, by the paper's fields: taken out.
    leaning, left = _leaning(all_fields, _level(colours), white_ink, canvas)
    colours = colours / leaning[:, None]
    if float(leaning.max() / leaning.min()) > LEANS:
        warnings.append(
            "Światło na planszy nie było równe "
            f"(różnica {round((float(leaning.max() / leaning.min()) - 1) * 100)} %): "
            "wyrównałem je według białych pól."
        )
    if left > APART:
        warnings.append("Białe pola różnią się między sobą (odblask albo cień na którymś?).")

    seen: dict[str, np.ndarray] = {}
    apart: dict[str, float] = {}
    for ink in names:
        own = [i for i, f in enumerate(all_fields) if f.ink == ink]
        even = [i for i in own if i not in uneven] or own
        if not even:
            raise ChartError(f"Na planszy nie ma pola {INK_NAMES.get(ink, ink)} farby.")
        seen[ink] = _middle(colours[even])
        apart[ink] = float(np.ptp(_level(colours[even])))
    white = seen[white_ink]
    if float(_level(white)) < 0.02:
        raise ChartError("Zdjęcie planszy jest zbyt ciemne.")
    reference = float(u8_to_linear(np.array([WHITE_LEVEL], dtype=np.uint8))[0])
    gain = reference / float(_level(white))
    plain = {ink: value * gain for ink, value in seen.items()}

    odd = _odd(plain)
    if len(odd) >= 2:
        raise ChartError(
            "Barwy pól nie zgadzają się z planszą: zeskanuj ramkę jeszcze raz, "
            "bez odblasków i w równym świetle."
        )
    warnings += [f"Pole {INK_NAMES.get(ink, ink)} farby wygląda nietypowo." for ink in odd]
    off = {ink: value / float(_level(white)) for ink, value in apart.items()}
    warnings += [
        f"Pola {INK_NAMES.get(ink, ink)} farby różnią się między sobą "
        "(odblask albo cień?): wziąłem środkowe."
        for ink, value in off.items()
        if value > APART and ink != white_ink
    ]
    inks = np.clip(np.array([plain[n] for n in names]), 0.0, 1.0)
    return Reading(
        palette=Palette(
            name=name,
            source="the frame's chart, photographed: its fields",
            colors=tuple(
                PaletteColor(c.name, c.device, _rgb(inks[i])) for i, c in enumerate(palette.colors)
            ),
        ),
        plain={ink: _rgb(np.clip(value, 0.0, 1.0)) for ink, value in plain.items()},
        off=round(max(off.values()), 4),
        warnings=warnings,
    )


# What each coloured ink must look like, whatever the light: its strongest
# channels. A photograph of something else does not pass.
_DOMINANT = {"red": (0,), "green": (1,), "blue": (2,), "yellow": (0, 1)}


def _odd(plain: dict[str, np.ndarray]) -> list[str]:
    level = {ink: float(_level(value)) for ink, value in plain.items()}
    odd = []
    for ink, channels in _DOMINANT.items():
        if ink not in plain:
            continue
        value = plain[ink]
        others = [c for c in range(3) if c not in channels]
        if not all(value[c] > value[o] for c in channels for o in others):
            odd.append(ink)
    if "black" in level and level["black"] > 0.35 * level["white"]:
        odd.append("black")
    return odd
