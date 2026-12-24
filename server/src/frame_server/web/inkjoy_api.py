"""His InkJoy account (Ramka → trybik → Konfiguracja → Kolejne ramki) and
the frames on it. The owner's only; the password is never sent back."""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field, SecretStr
from starlette.concurrency import run_in_threadpool

from ..frames.inkjoy import Busy, InkjoyError, Refused
from ..frames.kinds import KINDS
from ..service import FrameService
from .deps import require_owner, service

router = APIRouter(prefix="/api/inkjoy", dependencies=[Depends(require_owner)], tags=["frames"])
Svc = Annotated[FrameService, Depends(service)]


class AccountView(BaseModel):
    email: str | None
    #: The kept password is no longer accepted: to be entered again.
    refused: bool = False


class AccountUpdate(BaseModel):
    email: str = Field(min_length=3, max_length=200)
    password: SecretStr = Field(min_length=1, max_length=200)


class DeviceView(BaseModel):
    id: str
    name: str
    #: The kind of further frame it is; None: of a size not known here.
    kind: str | None
    width: int
    height: int
    status: str
    battery: int | None
    #: How it hangs, as set in InkJoy's own app.
    upright: bool
    flipped: bool
    #: The further frame it is already.
    frame_id: str | None


def _view(svc: FrameService) -> AccountView:
    return AccountView(email=svc.inkjoy.email, refused=svc.inkjoy.refused)


def _failed(err: InkjoyError) -> HTTPException:
    code = 400 if isinstance(err, Refused) else 429 if isinstance(err, Busy) else 502
    return HTTPException(code, str(err))


@router.get("/account", response_model=AccountView)
def get_account(svc: Svc) -> AccountView:
    return _view(svc)


@router.put("/account", response_model=AccountView)
async def put_account(update: AccountUpdate, svc: Svc) -> AccountView:
    """The account checked by a login, then kept."""
    try:
        await run_in_threadpool(
            svc.inkjoy.sign_in, update.email.strip(), update.password.get_secret_value()
        )
    except InkjoyError as err:
        raise _failed(err) from err
    return _view(svc)


@router.delete("/account", response_model=AccountView)
def delete_account(svc: Svc) -> AccountView:
    svc.inkjoy.sign_out()
    return _view(svc)


@router.get("/devices", response_model=list[DeviceView])
async def get_devices(svc: Svc) -> list[DeviceView]:
    try:
        devices = await run_in_threadpool(svc.inkjoy.devices)
    except InkjoyError as err:
        raise _failed(err) from err
    kinds = {frozenset(kind.native): kind.id for kind in KINDS.values() if kind.pushed}
    added = {frame.device_id: frame.id for frame in svc.frames.all() if frame.device_id}
    return [
        DeviceView(
            id=device.id,
            name=device.name,
            kind=kinds.get(frozenset((device.width, device.height))),
            width=device.width,
            height=device.height,
            status=device.status,
            battery=device.battery,
            upright=device.orientation in (0, 180),
            # The panel's own way is upright; lying, a picture is turned a
            # quarter to the left for it, which is right for 270.
            flipped=device.orientation in (90, 180),
            frame_id=added.get(device.id),
        )
        for device in devices
    ]
