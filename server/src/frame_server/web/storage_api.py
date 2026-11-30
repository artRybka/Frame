"""How much disk the library takes and its limits for the catalogue and the
originals, set in the app (Ramka → trybik → Konfiguracja)."""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, Depends
from starlette.concurrency import run_in_threadpool

from ..service import FrameService
from ..storage import CatalogueCounts, StorageUpdate, StorageView
from .deps import require_owner, service

router = APIRouter(prefix="/api/library", dependencies=[Depends(require_owner)], tags=["library"])
Svc = Annotated[FrameService, Depends(service)]


@router.get("/storage", response_model=StorageView)
async def get_storage(svc: Svc) -> StorageView:
    return await run_in_threadpool(svc.storage.view)


@router.get("/catalogue", response_model=CatalogueCounts)
async def get_catalogue(svc: Svc) -> CatalogueCounts:
    """How many works the server has gathered, and how many of them in
    large pictures: the last count at once, counted again beside when it
    is over a minute old."""
    return await run_in_threadpool(svc.storage.counts_at_once)


@router.put("/storage", response_model=StorageView)
async def put_storage(update: StorageUpdate, svc: Svc) -> StorageView:
    _after_change(svc, svc.storage.save(update))
    return await run_in_threadpool(svc.storage.view)


@router.delete("/storage", response_model=StorageView)
async def reset_storage(svc: Svc) -> StorageView:
    """Back to the limits in frame.env or the add-on options."""
    _after_change(svc, svc.storage.reset())
    return await run_in_threadpool(svc.storage.view)


def _after_change(svc: FrameService, lower: bool) -> None:
    """A lower limit trims the library now, in the background (thousands of
    files on a slow disk); a higher one lets the catalogue grow now. Either
    way the catalogue is measured again: full, it takes nothing in."""
    svc.player.limit_changed()
    if lower:
        svc.background(run_in_threadpool(svc.player.trim_cache))
    elif svc.settings.scheduler:  # it measures the thumbnails first: off the event loop
        svc.background(run_in_threadpool(svc.player.grow_catalogue))
