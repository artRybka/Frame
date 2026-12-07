"""How light a work whose colours a chart set is shown, his choice at
each scan (Mateusz 2026-12-05 09:08 UTC: "Ustawienie jasności - daj
wybór przy każdym skanie").

A chart puts the work's colours as its patches truly are, light for
light (:mod:`.rawchart`): a measurement, darker and flatter on a screen
than the work looks in the room. The phone makes its greys lighter and
its black deeper (:data:`PHONE_GREYS`: the middle of his four scans of
2026-12-05 morning). Shown his forest at three quarters of the way from
the chart's greys to the phone's (09:05 UTC: "Chyba podbicie jasności w F
jest za duże"), he chose to choose: ``bright`` 0 is the chart's light, 1
the phone's, :data:`DEFAULT` where he has not moved it.

Below the chart's light the slider goes on to deeper dark tones (Mateusz
2026-12-07 21:03 UTC, of a dark portrait at 0: "wyszedł zdecydowanie zbyt
blady"): every step of his scan was as it should be, and the chart's
dark greys were shown as they are, 121, 84 and 50 of 255, where each of
his phone's photographs of the same work had them at 102, 58 and 16; a
work whose every tone lies between 3 and 20 % of the light is then a
grey one on a screen. Its reflections were not it: every photograph of
that scan put on its own chart's scale has the hat at 6 % of the light,
but the two from the right, under a blue sheen, at 9. ``bright`` −1 is
:data:`DEEP_GREYS`: the dark greys where the phone has them, the light
ones and the colours where the chart put them (shown the black alone
made deeper, he asked for the other dark tones too: 21:19 UTC, "powinno
chyba też dotknąć innych, ciemnych tonów").

Only how light each colour is moves (its light along its own line, as a
grey of it would), never its hue or how much of it there is: lightening
each channel by itself took a quarter of the saturation out of the scans
until 2026-12-05. The phone draws the same (``core/scan``,
``scan_raw.cpp`` ``frame_scan_bright_pixels``)."""

from __future__ import annotations

import math
from typing import Any

import numba
import numpy as np
from numpy.typing import NDArray
from PIL import Image

from .rawchart import LUMA, within

#: The chart's six greys (sRGB, white first) as they are: how light
#: :data:`.rawchart.REFERENCE_LAB` has them…
CHART_GREYS = (241.1, 201.9, 162.7, 120.8, 83.8, 49.7)
#: …and as his phone writes them (the middle of four scans, 2026-12-05).
PHONE_GREYS = (247.0, 228.0, 198.0, 155.0, 107.0, 48.0)
#: …and with its dark half as his phone's photographs have it (its three
#: darkest greys in the photographs of his man in a hat, 2026-12-07: 102
#: and 106, 58 and 55, 16 and 8), the light half where the chart has it.
DEEP_GREYS = (241.1, 201.9, 157.0, 104.0, 57.0, 15.0)
#: Where he has not moved it: a third of the way to the deeper dark tones
#: (Mateusz 2026-12-07 21:29 UTC, of the whole way beside his man in a
#: hat: "E to za mocno. 1/3 z tego wzmocnienia."). It was the chart's own
#: light from 2026-12-06 ("Zwykle takie ustawienie powoduje że dzieło
#: wychodzi za blade, za jasne", 11:47 UTC, of half way to the phone's, H
#: on his plate of 2026-12-05; asked, he chose the chart's light over a
#: quarter of the way, 12:12 UTC).
DEFAULT = -0.33
#: Rows of a photograph put right at a time.
STRIP = 256


def _linear(code: NDArray[Any]) -> NDArray[np.float64]:
    c = np.asarray(code, np.float64) / 255
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def _code(light: NDArray[Any]) -> NDArray[np.float64]:
    x = np.clip(np.asarray(light, np.float64), 0.0, 1.0)
    return 255 * np.where(x <= 0.0031308, x * 12.92, 1.055 * x ** (1 / 2.4) - 0.055)


def curve(bright: float) -> NDArray[np.float32]:
    """How light each of 4096 lights (0–1, linear, evenly) is made at
    ``bright``: through each grey from where the chart has it towards
    where the phone does (above 0) or towards the deeper dark tones'
    (below, :data:`DEEP_GREYS`), straight between them in sRGB, nothing at
    nothing and white at white."""
    at = max(-1.0, min(1.0, bright))
    true_ = np.array(CHART_GREYS[::-1])
    towards = np.array((PHONE_GREYS if at >= 0 else DEEP_GREYS)[::-1])
    there = true_ + (towards - true_) * abs(at)
    code = _code(np.linspace(0.0, 1.0, 4096))
    out = np.interp(
        code, np.concatenate([[0.0], true_, [255.0]]), np.concatenate([[0.0], there, [255.0]])
    )
    return _linear(out).astype(np.float32)


def lit(light: NDArray[Any], bright: float) -> NDArray[np.float32]:
    """``light`` (true light, … × 3) as light as ``bright`` has it."""
    table = curve(bright)
    light = np.asarray(light, np.float32)
    seen = light @ LUMA.astype(np.float32)
    at = np.clip(seen, 0.0, 1.0) * (len(table) - 1)
    low = np.floor(at).astype(np.int32)
    high = np.minimum(low + 1, len(table) - 1)
    wanted = table[low] + (table[high] - table[low]) * (at - low)
    gain = np.where(seen > 1e-6, wanted / np.maximum(seen, 1e-6), 1.0)
    return within(light * gain[..., None])


def apply(img: Image.Image, bright: float) -> Image.Image:
    """``img`` (RGB, true colours) as light as ``bright`` has it: :func:`lit`
    of each pixel, in compiled code (a 48 MP work took the NAS 33 s in
    numpy, Mateusz 2026-12-05 12:47 UTC)."""
    pixels = np.ascontiguousarray(np.asarray(img.convert("RGB")))
    out = np.empty_like(pixels)
    eight = _linear(np.arange(256)).astype(np.float32)
    _lit_pixels(pixels, out, curve(bright), LUMA.astype(np.float32), eight)
    return Image.fromarray(out)


@numba.njit(cache=True, nogil=True)
def _lit_pixels(
    pixels: NDArray[np.uint8],
    out: NDArray[np.uint8],
    table: NDArray[np.float32],
    luma: NDArray[np.float32],
    eight: NDArray[np.float32],
) -> None:  # pragma: no cover - compiled
    rows, columns = pixels.shape[0], pixels.shape[1]
    last = len(table) - 1
    for y in range(rows):
        for x in range(columns):
            r = eight[pixels[y, x, 0]]
            g = eight[pixels[y, x, 1]]
            b = eight[pixels[y, x, 2]]
            seen = r * luma[0] + g * luma[1] + b * luma[2]
            at = min(max(seen, np.float32(0.0)), np.float32(1.0)) * np.float32(last)
            low = math.floor(at)
            high = min(low + 1, last)
            wanted = table[low] + (table[high] - table[low]) * (at - low)
            gain = wanted / max(seen, 1e-6) if seen > 1e-6 else 1.0
            r = np.float32(r * gain)
            g = np.float32(g * gain)
            b = np.float32(b * gain)
            # ``within``: a colour past what can be shown towards its grey.
            grey = min(
                max(r * luma[0] + g * luma[1] + b * luma[2], np.float32(0.0)), np.float32(1.0)
            )
            most = max(r, g, b)
            least = min(r, g, b)
            over = (most - 1) / max(most - grey, 1e-6) if most > 1 else 0.0
            under = -least / max(grey - least, 1e-6) if least < 0 else 0.0
            towards = min(max(max(over, under), 0.0), 1.0)
            for c, light in ((0, r), (1, g), (2, b)):
                v = min(max(float(light + towards * (grey - light)), 0.0), 1.0)
                code = v * 12.92 if v <= 0.0031308 else 1.055 * v ** (1 / 2.4) - 0.055
                out[y, x, c] = np.uint8(np.rint(255 * code))


__all__ = ["CHART_GREYS", "DEEP_GREYS", "DEFAULT", "PHONE_GREYS", "apply", "curve", "lit"]
