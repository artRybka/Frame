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

Only how light each colour is moves (its light along its own line, as a
grey of it would), never its hue or how much of it there is: lightening
each channel by itself took a quarter of the saturation out of the scans
until 2026-12-05. The phone draws the same (``core/scan``,
``scan_raw.cpp`` ``frame_scan_bright_pixels``)."""

from __future__ import annotations

from typing import Any

import numpy as np
from numpy.typing import NDArray
from PIL import Image

from .rawchart import LUMA, within

#: The chart's six greys (sRGB, white first) as they are…
CHART_GREYS = (243.0, 200.0, 160.0, 122.0, 85.0, 52.0)
#: …and as his phone writes them (the middle of four scans, 2026-12-05).
PHONE_GREYS = (247.0, 228.0, 198.0, 155.0, 107.0, 48.0)
#: Where he has not moved it: half way (H on his plate of 2026-12-05,
#: recommended once three quarters was too light).
DEFAULT = 0.5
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
    where the phone does, straight between them in sRGB, nothing at
    nothing and white at white."""
    at = max(0.0, min(1.0, bright))
    true_ = np.array(CHART_GREYS[::-1])
    phone = np.array(PHONE_GREYS[::-1])
    there = true_ + (phone - true_) * at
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
    """``img`` (RGB, true colours) as light as ``bright`` has it."""
    pixels = np.asarray(img.convert("RGB"))
    out = np.empty_like(pixels)
    for row in range(0, pixels.shape[0], STRIP):
        light = _linear(pixels[row : row + STRIP]).astype(np.float32)
        out[row : row + STRIP] = np.round(_code(lit(light, bright))).astype(np.uint8)
    return Image.fromarray(out)


__all__ = ["DEFAULT", "PHONE_GREYS", "CHART_GREYS", "apply", "curve", "lit"]
