"""The further frames (:mod:`frame_server.frames`): the address such a
frame asks for its picture, and what the app sees and sets of them."""

from __future__ import annotations

import asyncio
import logging
from typing import Annotated, Literal

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response
from pydantic import BaseModel
from starlette.concurrency import run_in_threadpool

from ..frames import ExtraFrame, FrameUpdate, FrameView, NewFrame
from ..frames.chart import ChartError
from ..frames.models import InkSwatch
from ..service import FrameService
from ..users import User
from .deps import CurrentUser, require_frame, require_owner, require_token, service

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


router = APIRouter(prefix="/api/frames", dependencies=[Depends(require_token)], tags=["frames"])
owner = [Depends(require_owner)]
sends = [Depends(require_frame)]


class ShowRequest(BaseModel):
    item_id: str
    #: At the frame's next wake; False: next in its line, at its change.
    now: bool = True


class ChartRequest(BaseModel):
    on: bool = True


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
    #: Whether the mixed fields were gone by, and how far the fields lie
    #: from the inks' mixes.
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


@router.post("/{frame_id}/chart", response_model=FrameView, dependencies=owner)
async def frame_chart(frame_id: str, body: ChartRequest, svc: Svc, user: CurrentUser) -> FrameView:
    """The inks' chart on the frame at its next wake (``on`` False: back
    to the work it showed)."""
    _frame(svc, frame_id)
    await run_in_threadpool(svc.frames.show_chart, frame_id, body.on)
    _draw(svc, frame_id)
    return await _view(svc, frame_id, user)


@router.post("/{frame_id}/inks", response_model=InksRead, dependencies=owner)
async def read_frame_inks(
    frame_id: str, body: InksRequest, svc: Svc, user: CurrentUser
) -> InksRead:
    """The frame's inks read from a scan of its chart and kept."""
    _frame(svc, frame_id)
    try:
        reading = await run_in_threadpool(
            svc.frames.read_inks, frame_id, body.item_id, body.token, body.charted
        )
    except ChartError as err:
        raise HTTPException(422, str(err)) from err
    _draw(svc, frame_id)
    return InksRead(
        frame=await _view(svc, frame_id, user),
        inks=[InkSwatch(name=c.name, rgb=c.perceived) for c in reading.palette.colors],
        fitted=reading.fitted,
        off=reading.off,
        warnings=reading.warnings,
    )


@router.delete("/{frame_id}/inks", response_model=FrameView, dependencies=owner)
async def forget_frame_inks(frame_id: str, svc: Svc, user: CurrentUser) -> FrameView:
    """Back to the inks as the frame's maker measured them."""
    _frame(svc, frame_id)
    await run_in_threadpool(svc.frames.forget_inks, frame_id)
    _draw(svc, frame_id)
    return await _view(svc, frame_id, user)
