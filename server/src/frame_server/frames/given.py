"""A trial's sheet drawn away from the server and handed to it.

Which look is right on a further frame is found by his eye, a sheet at a
time (``inked.trial``). Drawn on the server, every new kind of sheet was a
release of it and an update of his (Mateusz 2026-12-22 16:50 UTC: "Po co
wydajemy serwer co chwilę? Ograj to tak, żeby mac sam wysyłał obraz."). So
a sheet is drawn wherever this code is at hand, his Mac with a branch
checked out (``scripts/frame_sheet.py``): the server says how each work is
drawn for the frame (``GET /api/frames/{id}/drawing/{item}``: the
settings, the frame's inks as seen) and gives the picture it would draw
from, the sheet is made of them here as the server would make it, and the
panel's file goes back (``POST /api/frames/{id}/given``,
``ExtraFrames.give``). The server shows it and knows nothing of how it
was drawn.
"""

from __future__ import annotations

from collections.abc import Sequence

from ..imaging.layout import Crop, Fit
from ..imaging.palette import Palette
from . import inked
from .kinds import KINDS
from .models import ExtraFrame, FrameDrawing

#: A work to draw: its picture's bytes and how the server draws it.
Work = tuple[bytes, FrameDrawing]


def sheet(
    frame: ExtraFrame, works: Sequence[Work], hows: Sequence[str], titled: str = ""
) -> inked.Inked:
    """``works`` in the ways ``hows`` (``inked.spec``), as
    ``ExtraFrames.render`` draws a trial of them for ``frame``: the first
    work alone in up to nine ways, or a row a work and the ways side by
    side. One work in one way is that work whole, as the frame would
    show it kept that way. ``titled``: which sheet of a series it is,
    written at its head (``inked.trial``)."""
    (source, first), *further = works
    canvas, palette = first.canvas, Palette.from_json(first.palette)
    whole = inked.both(frame.grade, frame.look)
    if len(works) == 1 and len(hows) == 1:
        name, tint, look = inked.spec(hows[0])
        settings = first.settings.model_copy(deep=True)
        settings.tone = inked.tuned(settings.tone, look if look is not None else whole)
        return inked.render(
            source, settings, canvas, palette, name, tint if tint is not None else frame.tint
        )
    return inked.trial(
        source,
        first.settings,
        canvas,
        palette,
        tuple(hows),
        frame.tint,
        whole,
        further=[(picture, drawing.settings) for picture, drawing in further],
        titled=titled,
    )


def whole(drawing: FrameDrawing) -> FrameDrawing:
    """``drawing`` for a picture of the canvas's own shape shown whole: a
    work's cut, its mat and its caption are not that picture's."""
    settings = drawing.settings.model_copy(deep=True)
    settings.layout.crop = settings.layout.fit_crop = settings.layout.picture_crop = None
    settings.layout.fit = Fit.FILL
    settings.layout.margin = 0.0
    settings.caption = settings.text = None
    return drawing.model_copy(update={"settings": settings})


def detail(drawing: FrameDrawing, x: float, y: float, zoom: float) -> FrameDrawing:
    """``drawing`` for a part of the picture filling its field: about
    ``x`` and ``y`` of it, ``zoom`` times nearer. On a sheet's field of
    half the panel's size a part twice nearer is as large as the whole
    work filling the panel has it: its dots and its grain as they will
    be (Mateusz 2026-12-22 16:30 UTC: "Tak małe obrazki jak teraz
    utrudniają ocenę")."""
    made = whole(drawing)
    made.settings.layout.crop = Crop(x=x, y=y, zoom=zoom)
    return made


def file(made: inked.Inked, drawing: FrameDrawing) -> bytes:
    """The panel's file of ``made``, as ``POST …/given`` takes it."""
    return made.file(KINDS[drawing.kind], drawing.flipped)
