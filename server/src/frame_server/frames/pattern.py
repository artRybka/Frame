"""A test pattern for a frame's look: the colour chart's patches and
ramps of the colours a look goes wrong in, to be drawn as a work is and
looked at beside its own colours (Mateusz 2026-12-22 22:49 UTC, of a
look found on two works that made a third's brick orange: "A może pokaż
jeszcze pasy gradientów. Albo inny obraz testowy, wzór który pozwoli na
ocenę. Wskazanie słabych punktów."). He has the chart itself (a Calibrite
Passport) to hold beside the frame."""

from __future__ import annotations

import io

import numpy as np
from PIL import Image

from ..imaging.colorchecker import REFERENCE

#: The ramps under the patches, each from black through its colour to
#: white: a grey, the chart's red, a brick, its orange, a lit skin, its
#: yellow, its green, a sky and its blue.
RAMPS: tuple[tuple[int, int, int], ...] = (
    (122, 122, 121),
    (175, 54, 60),
    (150, 84, 62),
    (214, 126, 44),
    (224, 172, 138),
    (231, 199, 31),
    (70, 148, 73),
    (120, 160, 205),
    (56, 61, 150),
)
#: A light warm colour from none of its colour to all of it, and a middle
#: one: where a turn of the warm colours shows.
SWELLS: tuple[tuple[tuple[int, int, int], tuple[int, int, int]], ...] = (
    ((206, 206, 206), (244, 180, 104)),
    ((132, 132, 132), (178, 96, 66)),
)
#: How much of the picture's height the patches and the ramps have; the
#: rest, at its foot, is a plain grey (a trial's field lays its own
#: greys over the foot).
PATCHES, RAMPED = 0.46, 0.40
#: The dark line between the chart's patches, over a patch's width.
LINE = 0.06


def picture(size: tuple[int, int] = (1200, 1600)) -> Image.Image:
    """The pattern, ``size`` wide and high."""
    w, h = size
    out = np.full((h, w, 3), 122, np.uint8)
    top = round(h * PATCHES)
    out[:top] = 52
    line = max(2, round(w / 6 * LINE))
    for k, colour in enumerate(REFERENCE.astype(np.uint8)):
        row, col = divmod(k, 6)
        y0, y1 = top * row // 4 + line, top * (row + 1) // 4
        x0, x1 = w * col // 6 + line // 2, w * (col + 1) // 6 - line // 2
        out[y0:y1, x0:x1] = colour
    strips = len(RAMPS) + len(SWELLS)
    foot = top + round(h * RAMPED)
    t = np.linspace(0.0, 1.0, w)[:, None]
    for k in range(strips):
        y0, y1 = top + (foot - top) * k // strips, top + (foot - top) * (k + 1) // strips
        if k < len(RAMPS):
            colour = np.array(RAMPS[k], np.float64)
            ramp = np.where(t < 0.5, colour * (t * 2), colour + (255.0 - colour) * (t * 2 - 1))
        else:
            plain, full = (np.array(c, np.float64) for c in SWELLS[k - len(RAMPS)])
            ramp = plain + (full - plain) * t
        out[y0:y1] = np.round(ramp).astype(np.uint8)[None]
    return Image.fromarray(out)


#: The colours :func:`lights` thins out towards white, a row each: a
#: grey, a red, a skin, a yellow, a green, a sky, a blue and a violet.
TINTED: tuple[tuple[int, int, int], ...] = (
    (122, 122, 121),
    (175, 54, 60),
    (224, 172, 138),
    (231, 199, 31),
    (70, 148, 73),
    (120, 160, 205),
    (56, 61, 150),
    (94, 60, 108),
)
#: How much of its colour each field of a row has, the first none.
THIN = (0.0, 0.03, 0.06, 0.1, 0.15, 0.22, 0.32, 0.45)


def lights(size: tuple[int, int] = (1200, 1600)) -> Image.Image:
    """The lightest tones alone: each of :data:`TINTED` from white to
    nearly half of itself in plain fields, on white. Where the bare
    paper ends and a pale colour begins is told here, field by field
    (Mateusz 2026-12-22 23:50 UTC, of the chart's white patch: "na bieli
    są kropki? Chyba powinno być czysto")."""
    w, h = size
    out = np.full((h, w, 3), 255, np.uint8)
    gap = max(2, round(w * 0.01))
    foot = round(h * (PATCHES + RAMPED))  # a trial's field lays its greys over the rest
    for row, colour in enumerate(TINTED):
        y0, y1 = foot * row // len(TINTED) + gap, foot * (row + 1) // len(TINTED) - gap
        for col, share in enumerate(THIN):
            x0, x1 = w * col // len(THIN) + gap, w * (col + 1) // len(THIN) - gap
            mixed = 255.0 + (np.array(colour, np.float64) - 255.0) * share
            out[y0:y1, x0:x1] = np.round(mixed).astype(np.uint8)
    return Image.fromarray(out)


#: The plain greys of :func:`greys`, black to white.
STEPS = 11


def greys(size: tuple[int, int] = (1200, 1600)) -> Image.Image:
    """Greys alone: :data:`STEPS` plain ones from black to white and,
    under them, the same way without a step. A cast shows in a grey
    before it shows in a picture."""
    w, h = size
    out = np.full((h, w, 3), 122, np.uint8)
    foot = round(h * (PATCHES + RAMPED))
    half = foot * 3 // 5
    for k in range(STEPS):
        out[:half, w * k // STEPS : w * (k + 1) // STEPS] = round(255 * k / (STEPS - 1))
    out[half:foot] = np.round(np.linspace(0.0, 255.0, w)).astype(np.uint8)[None, :, None]
    return Image.fromarray(out)


#: The patterns by name, for a sheet's row (``scripts/frame_series.py``).
KINDS = {"chart": picture, "lights": lights, "greys": greys}


def png(size: tuple[int, int] = (1200, 1600), kind: str = "chart") -> bytes:
    held = io.BytesIO()
    KINDS[kind](size).save(held, "PNG")
    return held.getvalue()
