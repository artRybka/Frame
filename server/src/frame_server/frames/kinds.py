"""The kinds of further frames: what each one's panel is."""

from __future__ import annotations

from dataclasses import dataclass

from ..imaging.palette import Palette, PaletteColor


@dataclass(frozen=True)
class Kind:
    id: str
    name: str
    #: The panel as its controller reads it (width, height): the OpenPaper L
    #: is upright there, two controllers of 600 × 1600 side by side.
    native: tuple[int, int]
    #: ``X-OpenPaper-Display`` of its firmware.
    display: str
    pixel_pitch_mm: float
    #: The inks as its maker measured them, until the frame's own are read
    #: from a scan of its chart (:mod:`frame_server.frames.chart`).
    palette: Palette
    #: It asks for nothing: its pictures are sent to it through its maker's
    #: cloud (:mod:`frame_server.frames.push`).
    pushed: bool = False

    @property
    def short_mm(self) -> float:
        """The panel's short side in millimetres."""
        return round(min(self.native) * self.pixel_pitch_mm, 1)

    def canvas(self, upright: bool) -> tuple[int, int]:
        """Width and height as the frame is looked at."""
        w, h = self.native
        tall = (min(w, h), max(w, h))
        return tall if upright else (tall[1], tall[0])


#: The firmware's codes of the inks in a 4-bit BMP it shows as it comes
#: (``epaper_display.cpp``; 4 is not an ink).
INK_CODES = {"black": 0, "blue": 1, "green": 2, "red": 3, "yellow": 5, "white": 6}

#: The DKE 13.3" Spectra 6 (EL133UF3) as paperlesspaper measured it
#: (their ``epdoptimize`` notes; their own converter goes by another
#: panel's numbers). Its yellow is as light as its white.
_DKE_13 = Palette(
    name="openpaper-l",
    source="paperlesspaper's measurements of the DKE 13.3 inch Spectra 6",
    colors=(
        PaletteColor("black", (0, 0, 0), (33, 42, 57)),
        PaletteColor("white", (255, 255, 255), (192, 192, 197)),
        PaletteColor("yellow", (255, 255, 0), (207, 191, 33)),
        PaletteColor("red", (255, 0, 0), (163, 33, 44)),
        PaletteColor("blue", (0, 0, 255), (7, 87, 173)),
        PaletteColor("green", (0, 255, 0), (78, 107, 88)),
    ),
)

OPENPAPER_L = Kind(
    id="openpaper-l",
    name="OpenPaper L",
    native=(1200, 1600),
    display="epd13",
    pixel_pitch_mm=0.169,
    palette=_DKE_13,
)

#: The InkJoy Muse 13.3" (Mateusz 2026-12-24: "Mam jeszcze ramkę InkJoy",
#: "13,3”"): the same size and inks (S133E6), reached only through InkJoy's
#: cloud. Its inks are the other 13.3" panel's until its own are measured.
INKJOY_13 = Kind(
    id="inkjoy-13",
    name="InkJoy Muse 13,3″",
    native=(1200, 1600),
    display="S133E6",
    pixel_pitch_mm=0.169,
    palette=_DKE_13,
    pushed=True,
)

KINDS: dict[str, Kind] = {kind.id: kind for kind in (OPENPAPER_L, INKJOY_13)}
