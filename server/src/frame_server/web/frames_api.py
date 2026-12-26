"""The further frames (:mod:`frame_server.frames`): the address such a
frame asks for its picture, and what the app sees and sets of them."""

from __future__ import annotations

import asyncio
import logging
from typing import Annotated, Literal

import httpx
from fastapi import APIRouter, Body, Depends, HTTPException, Query, Request, Response
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field, ValidationError
from starlette.concurrency import run_in_threadpool

from ..frames import ExtraFrame, FrameUpdate, FrameView, NewFrame, inked
from ..frames.aims import Found, Wanted
from ..frames.chart import ChartError
from ..frames.extra import HALVES, Settled, shape
from ..frames.models import FrameDrawing, InkSwatch
from ..frames.push import Sender
from ..imaging.layout import Crop, Fit, Orientation, fit_area
from ..library import Item
from ..library.models import Framing
from ..service import FrameService
from ..users import User
from .deps import CurrentUser, require_frame, require_owner, require_token, service
from .library_api import FramingView, FramingWindow, _box, _work

Svc = Annotated[FrameService, Depends(service)]
log = logging.getLogger(__name__)

#: The frame itself asks here, with no token but the one in its address.
#: Not under ``/panel/``: nothing that watches the main frame's requests
#: sees these. No redirects on the way (the firmware does not follow them
#: with its headers) and never an error for a frame that is known: on any
#: failure its firmware puts an error text in the picture's place.
frame_router = APIRouter(tags=["frames"])


@frame_router.get("/op/{name}")
async def frames_picture(name: str, request: Request, svc: Svc) -> Response:
    if not name.endswith(".bmp"):
        raise HTTPException(404)
    answer = await run_in_threadpool(svc.frames.answer, name.removesuffix(".bmp"), request.headers)
    if answer is None:
        raise HTTPException(404)
    if answer.draw and svc.settings.scheduler:
        svc.background(run_in_threadpool(svc.frames.draw, answer.frame_id))
    if answer.status == 304:
        return Response(status_code=304, headers=answer.headers())
    data = await run_in_threadpool(answer.path.read_bytes)
    return Response(content=data, media_type="image/bmp", headers=answer.headers())


#: After a start, and from then on: every frame's next picture drawn where
#: none waits (a work taken out of the library meanwhile, a failed fetch).
DRAW_AFTER = 45.0
DRAW_EVERY = 600.0


async def keep_drawn(svc: FrameService) -> None:
    await asyncio.sleep(DRAW_AFTER)
    await run_in_threadpool(svc.frames.warm_up)
    while True:
        try:
            await run_in_threadpool(svc.frames.draw_all)
        except Exception:
            log.exception("drawing the further frames' pictures failed")
        await asyncio.sleep(DRAW_EVERY)


#: How often the frames that are sent their pictures are gone through: a
#: look at what is kept, unless one is due, on its way or not heard of for
#: a while (``frames/push.py``).
SEND_AFTER = 20.0
SEND_EVERY = 10.0


async def keep_sent(svc: FrameService) -> None:
    sender = Sender(svc.frames, svc.inkjoy)
    await asyncio.sleep(SEND_AFTER)
    while True:
        try:
            await run_in_threadpool(sender.step)
        except Exception:
            log.exception("sending the further frames' pictures failed")
        await asyncio.sleep(SEND_EVERY)


router = APIRouter(prefix="/api/frames", dependencies=[Depends(require_token)], tags=["frames"])
owner = [Depends(require_owner)]
sends = [Depends(require_frame)]


class ShowRequest(BaseModel):
    item_id: str
    #: At the frame's next wake; False: next in its line, at its change.
    now: bool = True


class QueueOrder(BaseModel):
    item_ids: list[str] = Field(max_length=200)


class FitRequest(BaseModel):
    item_id: str
    #: None: as the frame's settings say.
    fit: Literal["fit", "fill", "description"] | None = None


class ChartRequest(BaseModel):
    on: bool = True


class TrialRequest(BaseModel):
    on: bool = True
    #: What each field of the sheet is drawn as, in their order on it: a
    #: manner's name (``inked.MANNERS``), or one with a tint of its own
    #: ("mid:0.012,-0.01", ``inked.spec``). Up to four: each under its
    #: manner's letter; more, or any with a tint: three by three, numbered.
    #: None: ``inked.TRIAL``.
    manners: list[str] | None = Field(None, min_length=1, max_length=inked.TRIAL_MOST)
    #: Further works on the sheet, a row each under the one the frame
    #: shows; the manners (up to three then) side by side in every row.
    items: list[str] = Field(default_factory=list, max_length=inked.TRIAL_WORKS - 1)


class InksRequest(BaseModel):
    #: The scan of the chart; None: the newest of his works that shows it.
    item_id: str | None = None
    #: The scan the phone just made from the frame's page: the token of
    #: the photograph that waits (``POST /api/own/photos`` with
    #: ``finished``). It is read and never becomes a work of his.
    token: str | None = None
    #: Whether the phone read a colour chart beside the frame in it.
    charted: bool | None = None


class InksRead(BaseModel):
    frame: FrameView
    inks: list[InkSwatch]
    #: Always false since the chart has no mixed fields (an app before
    #: 1.145.627 reads it); how far an ink's own fields lie apart at most.
    fitted: bool
    off: float
    warnings: list[str]


def _frame(svc: FrameService, frame_id: str) -> ExtraFrame:
    frame = svc.frames.get(frame_id)
    if frame is None:
        raise HTTPException(404, "nie ma takiej ramki")
    return frame


def _draw(svc: FrameService, frame_id: str) -> None:
    """Its next picture drawn behind the answer."""
    if svc.settings.scheduler:
        svc.background(run_in_threadpool(svc.frames.draw, frame_id))


def _for(user: User, view: FrameView) -> FrameView:
    """The frame's address (and the secret in it) is the owner's alone."""
    if user.is_owner:
        return view
    return view.model_copy(update={"url": "", "frame": view.frame.model_copy(update={"token": ""})})


async def _view(svc: FrameService, frame_id: str, user: User) -> FrameView:
    return _for(user, await run_in_threadpool(svc.frames.view, _frame(svc, frame_id)))


@router.get("", response_model=list[FrameView])
async def list_frames(svc: Svc, user: CurrentUser) -> list[FrameView]:
    def views() -> list[FrameView]:
        return [_for(user, svc.frames.view(frame)) for frame in svc.frames.all()]

    return await run_in_threadpool(views)


@router.post("", response_model=FrameView, dependencies=owner)
async def add_frame(new: NewFrame, svc: Svc, user: CurrentUser) -> FrameView:
    try:
        frame = await run_in_threadpool(svc.frames.add, new)
    except ValueError as err:
        raise HTTPException(422, str(err)) from err
    _draw(svc, frame.id)
    return await _view(svc, frame.id, user)


# Where works that fill a frame are cut about, found by the phone as Galeria
# finds it (``frames/aims.py``). Before the addresses with a frame's id.


@router.get("/aims", response_model=list[Wanted], dependencies=sends)
async def wanted_aims(svc: Svc, item: str | None = None) -> list[Wanted]:
    """The works the frames show soon that no phone looked at yet, or
    ``item`` alone where it needs a look before it is sent to a frame."""
    return await run_in_threadpool(svc.frames.wanted, item)


@router.post("/aims", status_code=204, dependencies=sends)
async def keep_aims(found: Annotated[list[Found], Body(max_length=100)], svc: Svc) -> None:
    for frame_id in await run_in_threadpool(svc.frames.aim, found):
        _draw(svc, frame_id)


@router.get("/{frame_id}", response_model=FrameView)
async def get_frame(frame_id: str, svc: Svc, user: CurrentUser) -> FrameView:
    return await _view(svc, frame_id, user)


@router.patch("/{frame_id}", response_model=FrameView, dependencies=owner)
async def update_frame(
    frame_id: str, update: FrameUpdate, svc: Svc, user: CurrentUser
) -> FrameView:
    _frame(svc, frame_id)
    if update.playlist_id is not None and svc.library.playlist(update.playlist_id) is None:
        raise HTTPException(404, "nie ma takiej playlisty")
    try:
        await run_in_threadpool(svc.frames.update, frame_id, update)
    except ValueError as err:
        raise HTTPException(422, str(err)) from err
    _draw(svc, frame_id)
    return await _view(svc, frame_id, user)


@router.delete("/{frame_id}", status_code=204, dependencies=owner)
async def remove_frame(frame_id: str, svc: Svc) -> None:
    if not await run_in_threadpool(svc.frames.remove, frame_id):
        raise HTTPException(404, "nie ma takiej ramki")


@router.post("/{frame_id}/show", response_model=FrameView, dependencies=sends)
async def show_on_frame(frame_id: str, body: ShowRequest, svc: Svc, user: CurrentUser) -> FrameView:
    _frame(svc, frame_id)
    if svc.library.get(body.item_id) is None:
        raise HTTPException(404, "nie ma takiego dzieła")
    await run_in_threadpool(svc.frames.show, frame_id, body.item_id, body.now)
    _draw(svc, frame_id)
    return await _view(svc, frame_id, user)


@router.post("/{frame_id}/unqueue", response_model=FrameView, dependencies=sends)
async def unqueue_on_frame(
    frame_id: str, body: ShowRequest, svc: Svc, user: CurrentUser
) -> FrameView:
    _frame(svc, frame_id)
    await run_in_threadpool(svc.frames.unqueue, frame_id, body.item_id)
    _draw(svc, frame_id)
    return await _view(svc, frame_id, user)


@router.put("/{frame_id}/queue", response_model=FrameView, dependencies=sends)
async def arrange_on_frame(
    frame_id: str, order: QueueOrder, svc: Svc, user: CurrentUser
) -> FrameView:
    """The works of its line in the order moved to with a finger."""
    _frame(svc, frame_id)
    await run_in_threadpool(svc.frames.arrange, frame_id, order.item_ids)
    _draw(svc, frame_id)
    return await _view(svc, frame_id, user)


@router.put("/{frame_id}/fit", response_model=FrameView, dependencies=sends)
async def fit_on_frame(frame_id: str, body: FitRequest, svc: Svc, user: CurrentUser) -> FrameView:
    """A work's own way on this frame: over the whole of it or in a
    passe-partout."""
    _frame(svc, frame_id)
    if svc.library.get(body.item_id) is None:
        raise HTTPException(404, "nie ma takiego dzieła")
    await run_in_threadpool(svc.frames.set_fit, frame_id, body.item_id, body.fit)
    _draw(svc, frame_id)
    return await _view(svc, frame_id, user)


@router.post("/{frame_id}/next", response_model=FrameView, dependencies=sends)
async def next_on_frame(frame_id: str, svc: Svc, user: CurrentUser) -> FrameView:
    """The next work of its line at the frame's next wake."""
    _frame(svc, frame_id)
    await run_in_threadpool(svc.frames.skip, frame_id)
    _draw(svc, frame_id)
    return await _view(svc, frame_id, user)


@router.get("/{frame_id}/picture")
async def frame_picture(
    frame_id: str,
    svc: Svc,
    which: Literal["current", "next"] = "current",
    look: Literal["inks", "own"] = "inks",
    width: Annotated[int | None, Query(ge=64, le=1600)] = None,
) -> Response:
    """What the frame shows (``next``: what waits for it): about as its
    inks show it, or (``own``) the framed picture in its own colours."""
    _frame(svc, frame_id)
    data = await run_in_threadpool(svc.frames.picture, frame_id, which, look == "inks", width)
    if data is None:
        raise HTTPException(404, "nie ma jeszcze obrazu")
    return Response(content=data, media_type="image/jpeg", headers={"Cache-Control": "no-cache"})


@router.get("/{frame_id}/tile/{item_id:item}")
async def frame_tile(
    frame_id: str,
    item_id: str,
    svc: Svc,
    width: Annotated[int, Query(ge=64, le=800)] = 400,
) -> Response:
    """A work of the frame's line as it is to lie on it: over the whole
    tile, cut as the frame cuts it, or in its passe-partout. The app adds
    the work's stamp (``FrameView.tiles``) to the address."""
    frame = _frame(svc, frame_id)
    item = await _work(svc, item_id)
    try:
        data = await run_in_threadpool(svc.frames.tile, frame, item, width)
    except (httpx.HTTPError, OSError) as err:
        raise HTTPException(502, f"image unavailable: {err}") from err
    headers = {"Cache-Control": "private, max-age=604800"}
    return Response(content=data, media_type="image/jpeg", headers=headers)


@router.post("/{frame_id}/chart", response_model=FrameView, dependencies=owner)
async def frame_chart(frame_id: str, body: ChartRequest, svc: Svc, user: CurrentUser) -> FrameView:
    """The inks' chart on the frame at its next wake (``on`` False: back
    to the work it showed)."""
    _frame(svc, frame_id)
    await run_in_threadpool(svc.frames.show_chart, frame_id, body.on)
    _draw(svc, frame_id)
    return await _view(svc, frame_id, user)


@router.post("/{frame_id}/trial", response_model=FrameView, dependencies=owner)
async def frame_trial(frame_id: str, body: TrialRequest, svc: Svc, user: CurrentUser) -> FrameView:
    """The work the frame shows in several manners side by side, at its
    next wake: which looks right is said on the frame itself, and kept
    with ``manner`` and ``tint`` in the frame's settings (``on`` False:
    back to the work)."""
    _frame(svc, frame_id)
    for text in body.manners or []:
        try:
            inked.spec(text)
        except ValueError as err:
            raise HTTPException(422, f"nie ma takiego sposobu: {text} ({err})") from None
    missing = [item_id for item_id in body.items if svc.library.get(item_id) is None]
    if missing:
        raise HTTPException(404, f"nie ma takiego dzieła: {', '.join(missing)}")
    done = await run_in_threadpool(
        svc.frames.show_trial, frame_id, body.manners, body.on, body.items
    )
    if not done:
        raise HTTPException(409, "ramka nie pokazuje teraz dzieła")
    _draw(svc, frame_id)
    return await _view(svc, frame_id, user)


@router.post("/{frame_id}/halves", response_model=FrameView, dependencies=owner)
async def frame_halves(frame_id: str, body: ChartRequest, svc: Svc, user: CurrentUser) -> FrameView:
    """The work a frame shows by halves, the left one dithered by its
    maker's cloud and the right one here, to see whose looks better (kept
    with ``dots``; ``on`` False: back to the work)."""
    frame = _frame(svc, frame_id)
    if not svc.frames.kind(frame).pushed:
        raise HTTPException(409, "tę ramkę zawsze rysuje serwer")
    done = await run_in_threadpool(svc.frames.show_trial, frame_id, [HALVES], body.on)
    if not done:
        raise HTTPException(409, "ramka nie pokazuje teraz dzieła")
    _draw(svc, frame_id)
    return await _view(svc, frame_id, user)


#: The longest a handed-in sheet may be: no panel's file is (the L's is
#: under a megabyte).
GIVEN_MOST = 8 * 1024 * 1024


@router.post("/{frame_id}/given", response_model=FrameView, dependencies=owner)
async def frame_given(frame_id: str, request: Request, svc: Svc, user: CurrentUser) -> FrameView:
    """A trial's sheet drawn away from the server (``frames/given.py``,
    ``scripts/frame_sheet.py``) on the frame at its next wake: the body is
    the panel's own file. Its button brings the work back, as after a
    trial drawn here."""
    _frame(svc, frame_id)
    data = await request.body()
    if len(data) > GIVEN_MOST:
        raise HTTPException(413, "za duży plik")
    try:
        await run_in_threadpool(svc.frames.give, frame_id, data)
    except ValueError as err:
        raise HTTPException(422, f"to nie jest plik tej ramki: {err}") from None
    return await _view(svc, frame_id, user)


@router.get(
    "/{frame_id}/drawing/{item_id:item}/original", dependencies=owner, response_class=FileResponse
)
async def frame_drawing_original(frame_id: str, item_id: str, svc: Svc) -> FileResponse:
    """The picture the frame's drawing of the work is made from."""
    _frame(svc, frame_id)
    item = await _work(svc, item_id)
    path = await run_in_threadpool(svc.frames.original, item)
    return FileResponse(path, headers={"Cache-Control": "no-store"})


@router.get("/{frame_id}/drawing/{item_id:item}", response_model=FrameDrawing, dependencies=owner)
async def frame_drawing(frame_id: str, item_id: str, svc: Svc) -> FrameDrawing:
    """How the work is drawn for the frame, for a sheet of it drawn away
    from the server (``POST …/given``)."""
    frame = _frame(svc, frame_id)
    item = await _work(svc, item_id)
    return await run_in_threadpool(svc.frames.drawing, frame, item)


@router.post("/{frame_id}/inks", response_model=InksRead, dependencies=owner)
async def read_frame_inks(
    frame_id: str, body: InksRequest, svc: Svc, user: CurrentUser
) -> InksRead:
    """The frame's inks read from a scan of its chart and kept (409
    while its look is kept: ``ExtraFrames.settled``)."""
    _frame(svc, frame_id)
    try:
        reading = await run_in_threadpool(
            svc.frames.read_inks, frame_id, body.item_id, body.token, body.charted
        )
    except ChartError as err:
        raise HTTPException(422, str(err)) from err
    except Settled as err:
        raise HTTPException(409, str(err)) from err
    _draw(svc, frame_id)
    return InksRead(
        frame=await _view(svc, frame_id, user),
        inks=[InkSwatch(name=c.name, rgb=c.perceived) for c in reading.palette.colors],
        fitted=False,
        off=reading.off,
        warnings=reading.warnings,
    )


@router.delete("/{frame_id}/inks", response_model=FrameView, dependencies=owner)
async def forget_frame_inks(frame_id: str, svc: Svc, user: CurrentUser) -> FrameView:
    """Back to the inks as the frame's maker measured them."""
    _frame(svc, frame_id)
    try:
        await run_in_threadpool(svc.frames.forget_inks, frame_id)
    except Settled as err:
        raise HTTPException(409, str(err)) from err
    _draw(svc, frame_id)
    return await _view(svc, frame_id, user)


# -- a work's cut for the frame's own shape -----------------------------------
#
# The main frame's ``/api/library/items/{id}/framing`` for a canvas of
# another shape (Mateusz 2026-12-20 17:42 UTC: "Brakuje mi opcji kadrowania
# pod te proporcje ramki."): the same answer, so the app's crop screen is
# the same one. The cuts are kept with the work by the canvas's shape
# (``frames.extra.shape``), beside the main frame's and never in their
# place.


class CutUpdate(BaseModel):
    #: The part shown (over the whole frame) or the part and the window's
    #: shape (in a passe-partout), as the frame shows the work now.
    crops: list[Crop]


def _tried(framing: str | None) -> Framing | None:
    """The cuts the app tries before they are kept (Framing JSON)."""
    if not framing:
        return None
    try:
        return Framing.model_validate_json(framing)
    except ValidationError as err:
        raise HTTPException(422, f"invalid framing: {err}") from err


def _cut_view(svc: FrameService, frame: ExtraFrame, item: Item, automatic: bool) -> FramingView:
    try:
        # An empty cut: as if none of this frame's own were kept.
        plan, size, settings = svc.frames.framing(frame, item, Framing() if automatic else None)
    except (httpx.HTTPError, OSError) as err:
        raise HTTPException(502, f"image unavailable: {err}") from err
    own = item.framing.get(shape(plan.canvas)) or Framing()
    custom = not automatic and {
        Fit.FILL: own.fill is not None,
        Fit.FIT: own.fit is not None,
        Fit.DESCRIPTION: own.picture is not None,
    }.get(plan.fit, False)
    area = None
    if plan.fit == Fit.FIT:
        area = _box(
            fit_area(plan.canvas, settings.layout.margin, bool(settings.caption)), plan.canvas
        )
    windows = [
        FramingWindow(
            role=w.role,
            aspect=round(w.aspect, 4),
            crop=w.crop,
            custom=custom,
            rect=_box(w.rect, plan.canvas),
            area=area if w.role == "picture" else None,
        )
        for w in plan.windows
        if w.crop is not None
    ]
    return FramingView(
        orientation=Orientation.PORTRAIT if frame.upright else Orientation.LANDSCAPE,
        fit=plan.fit,
        width=size[0],
        height=size[1],
        windows=windows,
    )


@router.get("/{frame_id}/framing/{item_id:item}/preview")
async def frame_cut_preview(
    frame_id: str,
    item_id: str,
    svc: Svc,
    framing: str | None = None,
    width: Annotated[int | None, Query(ge=64, le=1600)] = None,
) -> Response:
    """The work framed as this frame shows it, in its own colours: what
    the app lays the cut's windows over. ``framing`` (Framing JSON): cuts
    to try in place of the kept ones."""
    frame = _frame(svc, frame_id)
    item = await _work(svc, item_id)
    tried = _tried(framing)
    try:
        data = await run_in_threadpool(svc.frames.framed, frame, item, tried, width)
    except (httpx.HTTPError, OSError) as err:
        raise HTTPException(502, f"image unavailable: {err}") from err
    return Response(content=data, media_type="image/jpeg", headers={"Cache-Control": "no-cache"})


@router.get("/{frame_id}/framing/{item_id:item}", response_model=FramingView)
async def frame_cut(frame_id: str, item_id: str, svc: Svc, automatic: bool = False) -> FramingView:
    """How the work is cut on this frame, and what can be adjusted. With
    ``automatic`` the cut it has without one of this frame's own (nothing
    is changed: the app offers it before the user sends it)."""
    frame = _frame(svc, frame_id)
    item = await _work(svc, item_id)
    return await run_in_threadpool(_cut_view, svc, frame, item, automatic)


@router.put("/{frame_id}/framing/{item_id:item}", response_model=FramingView, dependencies=sends)
async def keep_frame_cut(frame_id: str, item_id: str, update: CutUpdate, svc: Svc) -> FramingView:
    """The work's cut for this frame's shape kept; what the frame shows
    or has waiting of it is drawn again for its next wake."""
    if len(update.crops) != 1:
        raise HTTPException(422, "one crop for a further frame")
    return await _cut(svc, frame_id, item_id, update.crops[0])


@router.delete("/{frame_id}/framing/{item_id:item}", response_model=FramingView, dependencies=sends)
async def forget_frame_cut(frame_id: str, item_id: str, svc: Svc) -> FramingView:
    """Back to the cut the work has without one of this frame's own."""
    return await _cut(svc, frame_id, item_id, None)


async def _cut(svc: FrameService, frame_id: str, item_id: str, crop: Crop | None) -> FramingView:
    frame = _frame(svc, frame_id)
    item = await _work(svc, item_id, save=True)
    try:
        item = await run_in_threadpool(svc.frames.cut, frame, item, crop)
    except ValueError as err:
        raise HTTPException(422, str(err)) from err
    except (httpx.HTTPError, OSError) as err:
        raise HTTPException(502, f"image unavailable: {err}") from err
    for other in svc.frames.all():
        _draw(svc, other.id)
    return await run_in_threadpool(_cut_view, svc, frame, item, False)
