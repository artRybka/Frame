"""„Namaluj” (``frame_server.painting``): a photo from the phone or an
iCloud album painted after a work of the catalogue by Google's model, a
version of the photo switched in "Wersje" (Mateusz 2026-12-15)."""

from __future__ import annotations

from typing import Annotated

import httpx
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from starlette.concurrency import run_in_threadpool

from .. import local
from ..ai import AiUnavailable
from ..library.hosts import urgent_call
from ..library.models import Item, ItemSummary
from ..painting import USD, NotPainted, paintable
from ..service import FrameService
from .deps import CurrentUser, require_token, service
from .library_api import _work

router = APIRouter(prefix="/api", dependencies=[Depends(require_token)], tags=["paint"])
Svc = Annotated[FrameService, Depends(service)]


class PaintStyles(BaseModel):
    """The sheet's suggestions: works like the photo (``alike``) and of
    other manners (``other``, named in ``manners``); whether it can paint
    (Google's key), about what one painting costs and what is left of the
    image model's day; ``paints_left``: photos this person may still
    have painted today (None: the owner, no limit)."""

    enabled: bool
    usd: float
    left: float
    paints_left: int | None = None
    alike: list[ItemSummary]
    other: list[ItemSummary]
    manners: list[str]
    #: Where each of ``other`` is looked at closer on its tile (x, y).
    focus: list[tuple[float, float]] = []


class PaintAsk(BaseModel):
    """The work to paint after (its id)."""

    after: str


class PaintShown(BaseModel):
    """The version to show: a painting's address, "" the photo."""

    url: str = ""


async def _photo(svc: FrameService, item_id: str) -> Item:
    item = await _work(svc, item_id)
    if not paintable(item):
        raise HTTPException(422, "not_photo: only a photo from the phone or iCloud is painted")
    return item


@router.get("/library/items/{item_id:item}/paint/styles", response_model=PaintStyles)
async def paint_styles(item_id: str, svc: Svc, user: CurrentUser) -> PaintStyles:
    """What the "Namaluj" sheet offers for the photo."""
    item = await _photo(svc, item_id)
    found = await run_in_threadpool(svc.paintings.styles, item)
    return PaintStyles(
        enabled=svc.paintings.enabled(),
        usd=USD,
        left=round(max(svc.painter.budget_left(), 0.0), 2),
        alike=[ItemSummary.of(w) for w in found.alike],
        other=[ItemSummary.of(w) for w in found.other],
        manners=found.manners,
        focus=found.focus,
        paints_left=svc.users.paint_left(user, local.today()),
    )


@router.post("/library/items/{item_id:item}/paint", response_model=Item)
async def paint(item_id: str, ask: PaintAsk, svc: Svc, user: CurrentUser) -> Item:
    """The photo painted after the work ``after`` and shown so (some 20 s).
    429 past this person's photos a day (Konfiguracja → Domownicy), 409
    without Google's key or past the image model's day's limit, 422
    for what is not painted ("not_photo", "refused": Google will not paint
    after this work, "failed"), 502 when a picture cannot be had."""
    today = local.today()
    if svc.users.paint_left(user, today) == 0:
        stored = svc.users.user(user.id) or user
        limit = stored.paints_a_day()
        raise HTTPException(
            429, f"Na dziś to już {limit} {_photos(limit)} w „Namaluj”. Kolejne jutro."
        )
    item = await _photo(svc, item_id)
    work = await _work(svc, ask.after)
    try:
        painted = await run_in_threadpool(urgent_call(svc.paintings.paint), item, work)
    except NotPainted as err:
        raise HTTPException(422, f"{err.code}: {err}") from err
    except AiUnavailable as err:
        raise HTTPException(409, str(err)) from err
    except (httpx.HTTPError, OSError) as err:
        raise HTTPException(502, f"picture unavailable: {err}") from err
    svc.users.painted(user, today)
    return painted


def _photos(n: int) -> str:
    """ "zdjęcie", "zdjęcia", "zdjęć" after ``n``."""
    if n == 1:
        return "zdjęcie"
    if n % 10 in (2, 3, 4) and n % 100 not in (12, 13, 14):
        return "zdjęcia"
    return "zdjęć"


@router.put("/library/items/{item_id:item}/paint/shown", response_model=Item)
async def paint_shown(item_id: str, shown: PaintShown, svc: Svc) -> Item:
    """ "Wersje": one of the photo's paintings shown, or the photo ("")."""
    item = await _photo(svc, item_id)
    try:
        return await run_in_threadpool(svc.paintings.show, item, shown.url)
    except KeyError as err:
        raise HTTPException(404, "no such painting") from err
    except OSError as err:
        raise HTTPException(502, f"picture unavailable: {err}") from err


@router.post("/library/items/{item_id:item}/paint/drop", response_model=Item)
async def paint_drop(item_id: str, shown: PaintShown, svc: Svc) -> Item:
    """A painting of the photo deleted (the photo shown, when it was)."""
    item = await _photo(svc, item_id)
    try:
        return await run_in_threadpool(svc.paintings.drop, item, shown.url)
    except KeyError as err:
        raise HTTPException(404, "no such painting") from err
    except OSError as err:
        raise HTTPException(502, f"picture unavailable: {err}") from err
