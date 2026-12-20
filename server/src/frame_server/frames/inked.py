"""A picture dithered whole to a frame's own inks.

The EM32DX dithers the picture itself and gets only its mat in pure inks
(:mod:`frame_server.imaging.pipeline`). An OpenPaper shows a file of ink
codes pixel for pixel, and what its own firmware makes of a photograph is
a plain Floyd-Steinberg against the inks' nominal colours: so the whole
canvas is brought into the panel's range and gamut and dithered here,
against the inks as they were measured on that very frame, and written in
the inks' codes (dither against *perceived*, write *device*).
"""

from __future__ import annotations

import io
from dataclasses import dataclass

import numpy as np
from PIL import Image
from pydantic import BaseModel, ConfigDict, Field

from ..imaging.bands import by_rows
from ..imaging.color import linear_to_u8, u8_to_linear
from ..imaging.filters import sharpen
from ..imaging.layout import Fit, load_image
from ..imaging.mat import is_dark, paint_mat
from ..imaging.palette import Palette
from ..imaging.pipeline import (
    LayoutSettings,
    RenderSettings,
    Source,
    _compose_one,
    _dither,
    _marks,
)
from ..imaging.tone import ToneSettings, map_to_panel
from . import bmp
from .kinds import Kind


class InkLook(BaseModel):
    """How a frame's pictures are tuned by eye, on top of its style's
    preset: 0 leaves the preset as it is."""

    model_config = ConfigDict(validate_assignment=True)

    lightness: float = Field(0.0, ge=-1, le=1, description=">0 lighter midtones")
    contrast: float = Field(0.0, ge=-1, le=1)
    saturation: float = Field(0.0, ge=-1, le=1)


# Where the tuning by eye starts: the tones that came out best in the
# simulation of 2026-12-20 against the maker's measurements of the panel
# (lighter midtones, as for the EM32DX; a little more colour, the dither
# against measured inks mutes it). To be looked at on the frame itself.
PRESETS: dict[str, RenderSettings] = {
    "photo": RenderSettings(
        tone=ToneSettings(gamma=1.05, contrast=1.05, saturation=1.1),
        sharpen=0.6,
    ),
    "painting": RenderSettings(
        layout=LayoutSettings(fit=Fit.FIT, margin=0.05),
        tone=ToneSettings(gamma=1.1, highlights=-0.15, saturation=1.05),
        sharpen=0.4,
    ),
    "graphic": RenderSettings(
        layout=LayoutSettings(fit=Fit.FIT, margin=0.04),
        tone=ToneSettings(gamma=1.1, highlights=-0.15, contrast=1.1, saturation=1.1),
        sharpen=0.8,
    ),
    # Drawings, etchings, black and white photographs: of black and white
    # ink alone, or every grey is strewn with red, green and blue dots.
    "bw": RenderSettings(
        layout=LayoutSettings(fit=Fit.FIT, margin=0.05),
        tone=ToneSettings(saturation=0.0, contrast=1.1),
        sharpen=0.9,
        inks=["black", "white"],
    ),
}


def tuned(tone: ToneSettings, look: InkLook) -> ToneSettings:
    """``tone`` with the frame's own tuning."""
    return tone.model_copy(
        update={
            "gamma": min(max(tone.gamma * 1.5**look.lightness, 0.25), 3.0),
            "contrast": min(max(tone.contrast * 1.5**look.contrast, 0.25), 3.0),
            "saturation": min(tone.saturation * 1.6**look.saturation, 3.0),
        }
    )


@dataclass
class Inked:
    #: The canvas as it is looked at: indices into ``palette``.
    indices: np.ndarray
    palette: Palette
    #: The framed picture in its own colours (the app's view of it).
    original: np.ndarray

    def panel(self, kind: Kind, flipped: bool = False) -> np.ndarray:
        """The canvas as the panel's controller reads it. A canvas lying
        across the panel is turned a quarter to the left, the way the
        maker's own page turns a landscape picture; ``flipped``: the frame
        hangs the other way up."""
        out = self.indices
        if (out.shape[1], out.shape[0]) != kind.native:
            out = np.rot90(out, k=1)
        if (out.shape[1], out.shape[0]) != kind.native:
            raise ValueError(f"a canvas of {self.indices.shape} is not this panel's")
        if flipped:
            out = np.rot90(out, k=2)
        return np.ascontiguousarray(out)

    def file(self, kind: Kind, flipped: bool = False) -> bytes:
        return bmp.encode(self.panel(kind, flipped), self.palette)

    def original_jpeg(self, quality: int = 88) -> bytes:
        out = io.BytesIO()
        Image.fromarray(self.original).save(out, "JPEG", quality=quality)
        return out.getvalue()

    def simulated(self) -> Image.Image:
        """About how the panel shows it: the measured inks, with the
        panel's white as the screen's (the eye takes the paper for white)."""
        return simulated(self.indices, self.palette)


def simulated(indices: np.ndarray, palette: Palette) -> Image.Image:
    white = palette.perceived_linear()[palette.white_index()]
    inks = np.clip(palette.perceived_linear() / np.maximum(white, 1e-3), 0.0, 1.0)
    return Image.fromarray(linear_to_u8(inks.astype(np.float32))[indices])


def render(
    source: Source,
    settings: RenderSettings,
    canvas: tuple[int, int],
    palette: Palette,
) -> Inked:
    """``source`` framed on ``canvas`` as ``settings`` say and dithered to
    ``palette``'s inks, lettering and the mat's crease in pure ink."""
    s = settings
    linear, plan = _compose_one(load_image(source), s, canvas=canvas)
    pal = palette.subset(s.inks)
    original = linear.copy()
    paint_mat(original, plan, palette.nominal(), s.layout.mat)
    linear = sharpen(linear, s.sharpen)
    target = by_rows(lambda part: map_to_panel(part, pal, s.tone), linear)
    board = paint_mat(target, plan, pal, s.layout.mat)
    dark_board = board is not None and is_dark(board, pal)
    indices = _dither(target, pal, s.dither)
    original_u8 = by_rows(linear_to_u8, original)
    for index, where in _marks(plan, s, pal, dark_board):
        indices[where] = index
        original_u8[where] = pal.device_u8()[index]
    return Inked(indices=indices, palette=pal, original=original_u8)


def framed(
    source: Source,
    settings: RenderSettings,
    canvas: tuple[int, int],
    palette: Palette,
) -> np.ndarray:
    """``source`` framed on ``canvas`` in its own colours alone, as
    :attr:`Inked.original` has it, with nothing brought into the panel's
    range and nothing dithered: for the app to try a cut on."""
    s = settings
    linear, plan = _compose_one(load_image(source), s, canvas=canvas)
    pal = palette.subset(s.inks)
    nominal = palette.nominal()
    board = paint_mat(linear, plan, nominal, s.layout.mat)
    dark_board = board is not None and is_dark(board, nominal)
    out = by_rows(linear_to_u8, linear)
    for index, where in _marks(plan, s, pal, dark_board):
        out[where] = pal.device_u8()[index]
    return np.asarray(out)


def notice(lines: list[str], canvas: tuple[int, int], palette: Palette) -> Inked:
    """White paper with a few lines of black lettering in its middle: what
    a frame shows until its first picture is drawn."""
    from PIL import ImageDraw, ImageFont

    w, h = canvas
    img = Image.new("L", (w, h), 255)
    draw = ImageDraw.Draw(img)
    draw.fontmode = "1"  # no grey edges: black ink or white
    size = max(18, round(min(w, h) * 0.035))
    font = ImageFont.load_default(size=size)
    y = h // 2 - round(len(lines) * size * 0.8)
    for line in lines:
        width = draw.textlength(line, font=font)
        draw.text(((w - width) / 2, y), line, fill=0, font=font)
        y += round(size * 1.6)
    dark = np.asarray(img) < 128
    indices = np.full((h, w), palette.white_index(), dtype=np.uint8)
    indices[dark] = palette.black_index()
    original = palette.device_u8()[indices]
    return Inked(indices=indices, palette=palette, original=original)


def warm_up() -> None:
    """The dither compiled before a frame first asks (numba, once a start)."""
    from .kinds import OPENPAPER_L

    pal = OPENPAPER_L.palette
    flat = u8_to_linear(np.full((8, 8, 3), 128, dtype=np.uint8))
    _dither(flat, pal, RenderSettings().dither)
