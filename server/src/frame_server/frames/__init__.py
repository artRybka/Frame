"""Further frames beside the EM32DX (Mateusz 2026-12-20: "Kupiłem jeszcze
taką ramkę. Rozmiar L (13”) … dodaj opcję dodawania kolejnych takich
ramek").

A paperlesspaper OpenPaper with its maker's offline firmware wakes by
itself, asks one address for its picture and sleeps again
(docs/DEVICE_PROTOCOL.md, "OpenPaper"): such a frame is a line of works of
its own here, drawn ahead and dithered to its own measured inks, and
nothing of the EM32DX's: neither its settings, its line, its state nor
what its works were last shown at.
"""

from __future__ import annotations

from .extra import ExtraFrames
from .kinds import KINDS, Kind
from .models import ExtraFrame, FrameUpdate, FrameView, NewFrame

__all__ = ["KINDS", "ExtraFrame", "ExtraFrames", "FrameUpdate", "FrameView", "Kind", "NewFrame"]
