"""A frame's inks as they look, read from a photograph of its chart.

The frame shows the chart (:func:`draw`): every ink as a field of its own,
every pair of inks as a one-pixel chequerboard, two greys of black and
white, and a marker in each corner. He scans the frame with a colour chart
beside it, as he scans a work of his own, so the photograph's colours are
the true ones. The markers say where the fields lie in it (:func:`read`),
whatever was cut round the frame.

The dither takes a mix of inks for the mean of their colours in linear
light. On the panel a mix is a little off that (the dots' edges; the maker
found some 6 ΔE on this panel): so the inks' colours the dither goes by are
those that tell all the fields best, the plain ones and the mixed
(:func:`fitted`), not the plain fields' alone.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from itertools import combinations

import cv2
import numpy as np
from PIL import Image

from ..imaging import brightness
from ..imaging.color import linear_to_u8, u8_to_linear
from ..imaging.palette import RGB, Palette, PaletteColor
from .inked import Inked

#: The markers' dictionary and their ids, clockwise from the top left.
_DICTIONARY = cv2.aruco.DICT_4X4_50
MARKERS = (10, 11, 12, 13)
#: Shares of the canvas's short side: a marker's side, its distance from
#: the canvas's edges, the room between fields.
MARKER = 0.13
INSET = 0.035
GAP = 0.012
GRID = 5  # fields a side
#: The middle of a field that is read (its edges lie against others).
READ = 0.5
#: The reference white's level (as :data:`imaging.palette.SPECTRA6`): a
#: photograph's exposure is not the panel's lightness.
WHITE_LEVEL = 190
#: A field's unevenness (its light's deviation over its mean) from which it
#: is told of, and from which the photograph is no reading at all.
UNEVEN = 0.15
#: How far the plain inks may lie from what the fields together say before
#: the plain ones are gone by (linear light): a reading that far off is a
#: reflection or a shadow on the mixes, not the panel.
FIT_MOST = 0.08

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
    """One field of the chart: its inks' shares and where it lies."""

    shares: dict[str, float]
    box: tuple[int, int, int, int]  # x0, y0, x1, y1 on the canvas


def _mixes(palette: Palette) -> list[dict[str, float]]:
    names = palette.names
    plain: list[dict[str, float]] = [{name: 1.0} for name in names]
    pairs: list[dict[str, float]] = [{a: 0.5, b: 0.5} for a, b in combinations(names, 2)]
    greys: list[dict[str, float]] = [
        {"black": 0.25, "white": 0.75},
        {"black": 0.75, "white": 0.25},
    ]
    # The paper twice more, far from its own field: how even the light is.
    paper: list[dict[str, float]] = [{"white": 1.0}, {"white": 1.0}]
    return [*plain, *pairs, *greys, *paper][: GRID * GRID]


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
    for i, shares in enumerate(_mixes(palette)):
        col, row = i % GRID, i // GRID
        fx, fy = round(x0 + col * cw), round(y0 + row * ch)
        out.append(Field(shares, (fx, fy, round(fx + cw - gap), round(fy + ch - gap))))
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


def _pattern(shares: dict[str, float], palette: Palette, w: int, h: int) -> np.ndarray:
    yy, xx = np.mgrid[0:h, 0:w]
    inks = [palette.index(name) for name in shares]
    if len(inks) == 1:
        return np.full((h, w), inks[0], dtype=np.uint8)
    (a, share_a), (b, _) = ((palette.index(n), s) for n, s in shares.items())
    if abs(share_a - 0.5) < 1e-6:
        first = (xx + yy) % 2 == 0
    else:  # a quarter: one pixel in each two by two
        quarter = (xx % 2 == 0) & (yy % 2 == 0)
        first = quarter if share_a < 0.5 else ~quarter
    return np.where(first, a, b).astype(np.uint8)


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
        indices[y0:y1, x0:x1] = _pattern(each.shares, palette, x1 - x0, y1 - y0)
    return Inked(indices=indices, palette=palette, original=palette.device_u8()[indices])


# -- reading ---------------------------------------------------------------


@dataclass
class Reading:
    """What a photograph of the chart told."""

    #: The inks as their plain fields show them.
    palette: Palette
    #: The inks as they tell every field best (the mixed ones too); None
    #: where the mixed fields lie too far from the plain ones to go by.
    mixed: Palette | None
    #: The plain fields alone, as photographed (white at the reference level).
    plain: dict[str, RGB]
    #: How far the fields lie from the fitted inks' mixes (linear light, RMS).
    off: float
    #: Whether the mixed fields were gone by (else the plain ones alone).
    fitted: bool
    warnings: list[str] = field(default_factory=list)


def _found(photo: np.ndarray) -> dict[int, np.ndarray]:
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
            if int(marker) in MARKERS and int(marker) not in found:
                found[int(marker)] = quad.reshape(4, 2) / scale
        if len(found) == len(MARKERS):
            break
    return found


def has_chart(photo: Image.Image) -> bool:
    """Whether ``photo`` shows the chart (three of its markers at least)."""
    return len(_found(np.asarray(photo.convert("RGB")))) >= 3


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
        # In squares larger than the dots: a mix's chequer is not unevenness.
        coarse = cv2.resize(part, (6, 6), interpolation=cv2.INTER_AREA)
        level = _level(coarse)
        colours[i] = part.reshape(-1, 3).mean(axis=0)
        spread[i] = float(level.std() / max(float(level.mean()), 1e-4))
    return all_fields, colours, spread


def fitted(all_fields: list[Field], colours: np.ndarray, names: list[str]) -> np.ndarray:
    """The inks' colours (linear light) that tell every field best as the
    mean of its inks, least squares."""
    design = np.zeros((len(all_fields), len(names)), dtype=np.float64)
    for i, each in enumerate(all_fields):
        for name, share in each.shares.items():
            design[i, names.index(name)] = share
    inks, *_ = np.linalg.lstsq(design, colours, rcond=None)
    return np.clip(inks, 0.0, 1.0)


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
    plain = {
        next(iter(f.shares)): colours[i]
        for i, f in enumerate(all_fields[: len(names)])
        if len(f.shares) == 1
    }
    white = plain["white"]
    if float(_level(white)) < 0.02:
        raise ChartError("Zdjęcie planszy jest zbyt ciemne.")
    reference = float(u8_to_linear(np.array([WHITE_LEVEL], dtype=np.uint8))[0])
    gain = reference / float(_level(white))
    colours = colours * gain
    plain = {ink: value * gain for ink, value in plain.items()}

    warnings: list[str] = []
    odd = _odd(plain)
    if len(odd) >= 2:
        raise ChartError(
            "Barwy pól nie zgadzają się z planszą: zeskanuj ramkę jeszcze raz, "
            "bez odblasków i w równym świetle."
        )
    warnings += [f"Pole {INK_NAMES.get(ink, ink)} farby wygląda nietypowo." for ink in odd]
    uneven = [i for i, s in enumerate(spread) if s > UNEVEN]
    if len(uneven) > len(all_fields) // 3:
        raise ChartError(
            "Plansza jest nierówno oświetlona albo ma odblaski: zeskanuj ją jeszcze raz."
        )
    if uneven:
        warnings.append(
            f"{len(uneven)} z {len(all_fields)} pól jest nierówno oświetlonych "
            "(odblask albo cień?)."
        )
    # The paper's three fields: the light across the chart.
    papers = [
        float(_level(colours[i])) for i, f in enumerate(all_fields) if f.shares == {"white": 1.0}
    ]
    if max(papers) / max(min(papers), 1e-4) > 1.12:
        warnings.append("Światło na planszy nie było równe (różnica ponad 12 %).")

    keep = [i for i in range(len(all_fields)) if i not in uneven]
    inks = fitted([all_fields[i] for i in keep], colours[keep], names)
    rest = np.array(
        [sum(s * inks[names.index(n)] for n, s in f.shares.items()) for f in all_fields]
    )
    off = float(np.sqrt(np.mean((rest[keep] - colours[keep]) ** 2)))
    plain_inks = np.clip(np.array([plain[n] for n in names]), 0.0, 1.0)
    # The plain fields are the measurement; the inks that tell the mixed
    # fields best are a second reading of them, his to compare on the frame
    # (a chequer of single dots is not quite the dither's scatter).
    use_fit = float(np.abs(inks - plain_inks).max()) <= FIT_MOST
    if not use_fit:
        warnings.append("Pola mieszane odbiegają od czystych: przyjęto same czyste farby.")

    def made(values: np.ndarray, source: str) -> Palette:
        return Palette(
            name=name,
            source=source,
            colors=tuple(
                PaletteColor(c.name, c.device, _rgb(values[i]))
                for i, c in enumerate(palette.colors)
            ),
        )

    return Reading(
        palette=made(plain_inks, "the frame's chart, scanned: its plain fields"),
        mixed=made(inks, "the frame's chart, scanned: all its fields") if use_fit else None,
        plain={ink: _rgb(np.clip(value, 0.0, 1.0)) for ink, value in plain.items()},
        off=round(off, 4),
        fitted=use_fit,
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
