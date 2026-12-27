"""Now playing, rotation control, frame settings and device status."""

from __future__ import annotations

import time
from typing import Annotated, Any, Literal

from fastapi import APIRouter, Depends, HTTPException
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel

from .. import build_version
from ..ai import PolishText
from ..library import Item, ItemSummary, PlaylistSummary
from ..player import Hold, hold_from, origin_of
from ..progress import DisplayProgress
from ..schedule import FrameSettings
from ..service import FrameService
from ..status import DeviceStatus
from ..store import ContentInfo, preview_url
from ..users import User
from .deps import CurrentUser, require_frame, require_token, service
from .playlists_api import summary

router = APIRouter(prefix="/api", dependencies=[Depends(require_token)], tags=["player"])
Svc = Annotated[FrameService, Depends(service)]
STARTED = time.monotonic()


class NowShowing(BaseModel):
    title: str
    description: str
    source: str
    created: str
    preview_url: str
    item: Item | None
    #: The work's Polish title and texts, when they are on and written.
    polish: PolishText | None = None


class Delivery(BaseModel):
    """Whether ``current`` is on the panel. ``shown``: it downloaded it;
    ``sending``: on its way; ``waiting``: the panel is asleep or did not
    answer, the picture goes out when it wakes; ``failed``: sent, but never
    downloaded; ``unknown``: no panel, or no download seen yet."""

    state: Literal["shown", "sending", "waiting", "failed", "unknown"]
    #: What the panel shows instead, when not ``current``.
    on_frame: NowShowing | None = None
    shown_at: str | None = None
    failed_at: str | None = None
    failure: str | None = None  # "timeout" or "error"
    message: str = ""
    #: ``waiting`` in deep sleep (Wi-Fi off): HH:MM of the panel's alarm,
    #: and the moment (ISO) it rings.
    asleep_until: str | None = None
    asleep_until_at: str | None = None
    #: Economy mode: a wake (ISO) the panel did not show up for.
    missed_wake_at: str | None = None
    #: ``waiting`` with the Wi-Fi off (economy, quiet hours): only the alarm
    #: or the button wakes it. False: asleep with the Wi-Fi on (online).
    deep_sleep: bool = False
    #: ``waiting`` with the Wi-Fi gone off by itself (unplugged, the panel
    #: sleeps at once without it): the button wakes it.
    wifi_lost: bool = False
    #: ``waiting`` for good: the panel does not run the app and the server
    #: cannot build it (no Samsung certificates).
    no_app: bool = False


class ShownMark(BaseModel):
    """When a picture in the history went on the frame, and who put it there."""

    at: str
    origin: str  # schedule | app


class PlayerView(BaseModel):
    playlist: PlaylistSummary | None
    current: NowShowing | None
    upcoming: list[ItemSummary]
    #: Those of ``upcoming`` added from the app ("Dodaj do kolejki").
    queued: list[str]
    history: list[ItemSummary]
    #: By item id, for those of ``history`` the server has a record of.
    history_marks: dict[str, ShownMark] = {}
    hold: Hold | None
    last_change_at: str | None
    last_change_origin: str | None = None
    next_change_at: str | None
    busy: bool
    last_error: str | None
    progress: DisplayProgress
    delivery: Delivery


class HoldRequest(BaseModel):
    hold: str | int | None = "forever"


class ServerStatus(BaseModel):
    version: str
    uptime_s: int
    library_count: int
    playlists: int
    jobs_running: int
    palette: str


class StatusView(BaseModel):
    device: DeviceStatus
    server: ServerStatus


def _now_showing(svc: FrameService, content: ContentInfo) -> NowShowing:
    item_id = content.extra.get("item_id") if content.extra else None
    item = svc.library.get(str(item_id)) if item_id else None
    return NowShowing(
        title=content.title,
        description=content.description,
        source=content.source,
        created=content.created,
        preview_url=preview_url(content.file_id),
        item=item,
        polish=svc.pl_text.text(item) if item else None,
    )


def _summary(svc: FrameService, item: Item) -> ItemSummary:
    """For "Teraz": with the work's Polish title, once it has one."""
    summary = ItemSummary.of(item)
    if (text := svc.pl_text.text(item)) is not None:
        summary.title_pl = text.title
    return summary


def _delivery(svc: FrameService, content: ContentInfo | None) -> Delivery:
    record = svc.store.delivery()
    shown = record.shown
    if content is None or not svc.device_configured:
        return Delivery(state="unknown")
    if shown is not None and shown.file_id == content.file_id:
        return Delivery(state="shown", shown_at=record.shown_at)
    if not svc.app.active and svc.app.package() is None:
        # No app to start: nothing reaches the frame until the certificates do.
        on_frame = _now_showing(svc, shown) if shown is not None else None
        return Delivery(state="waiting", on_frame=on_frame, no_app=True)
    if shown is None:
        return Delivery(state="unknown")
    on_frame = _now_showing(svc, shown)
    common: dict[str, Any] = {"on_frame": on_frame, "shown_at": record.shown_at}
    if svc.player.busy or svc.progress.active:
        return Delivery(state="sending", **common)
    if svc.power.state.pending_push:
        until = svc.app.wakes_at()
        tz = svc.player.settings.tz()
        return Delivery(
            state="waiting",
            asleep_until=until.astimezone(tz).strftime("%H:%M") if until else None,
            asleep_until_at=until.isoformat(timespec="seconds") if until else None,
            missed_wake_at=svc.app.state.missed_wake,
            deep_sleep=svc.app.deep_asleep(),
            wifi_lost=svc.app.deep_asleep() and svc.app.state.wifi_lost,
            **common,
        )
    failed = record.failed_file_id == content.file_id
    return Delivery(
        state="failed",
        failed_at=record.failed_at if failed else None,
        failure=record.failure if failed else None,
        message=record.message if failed else "",
        **common,
    )


def _player_view(svc: FrameService) -> PlayerView:
    player = svc.player
    state, settings = player.state, player.settings
    content = svc.store.current()
    current = _now_showing(svc, content) if content is not None else None
    playlist = None
    if settings.playlist_id is not None:
        found = svc.library.playlist(settings.playlist_id)
        playlist = summary(svc, found) if found else None
    history = [i for i in (svc.library.get(i) for i in reversed(state.history[-12:])) if i]
    shown = svc.library.last_shown([i.id for i in history])
    return PlayerView(
        playlist=playlist,
        current=current,
        upcoming=[_summary(svc, i) for i in player.upcoming(8)],
        queued=state.requested,
        history=[_summary(svc, i) for i in history],
        history_marks={
            i: ShownMark(at=at, origin=origin_of(reason))
            for i, (at, reason) in shown.items()
            if reason
        },
        hold=state.hold,
        last_change_at=state.last_change_at,
        last_change_origin=state.last_change_origin,
        next_change_at=state.next_change_at,
        busy=player.busy,
        last_error=state.last_error,
        progress=svc.progress.view(),
        delivery=_delivery(svc, content),
    )


@router.get("/player", response_model=PlayerView)
def player(svc: Svc) -> PlayerView:
    return _player_view(svc)


@router.post("/player/next", status_code=202, dependencies=[Depends(require_frame)])
async def next_picture(svc: Svc) -> dict[str, Any]:
    svc.player.set_hold(None)
    svc.background(svc.player.next("manual"))
    return {"accepted": True}


@router.post("/player/previous", status_code=202, dependencies=[Depends(require_frame)])
async def previous_picture(svc: Svc) -> dict[str, Any]:
    svc.player.set_hold(None)
    svc.background(svc.player.previous())
    return {"accepted": True}


@router.delete(
    "/player/queue/{item_id:item}", response_model=PlayerView, dependencies=[Depends(require_frame)]
)
async def dequeue(item_id: str, svc: Svc) -> PlayerView:
    """Take a work out of "Następne": a pick, or one of the rotation."""
    svc.player.dequeue(item_id)
    svc.background(svc.player.render_ahead())
    # Read in a thread, as "Teraz" asks for it (``player``): the works'
    # Polish titles and the playlist's count wait for the library's locks.
    return await run_in_threadpool(_player_view, svc)


class QueueOrder(BaseModel):
    item_ids: list[str]


@router.put("/player/queue", response_model=PlayerView, dependencies=[Depends(require_frame)])
async def arrange(order: QueueOrder, svc: Svc) -> PlayerView:
    """The pictures of "Następne" in the order moved to with a finger."""
    svc.player.arrange(order.item_ids)
    svc.background(svc.player.render_ahead())
    return await run_in_threadpool(_player_view, svc)


@router.post(
    "/player/skip/{item_id:item}", response_model=PlayerView, dependencies=[Depends(require_frame)]
)
async def skip(item_id: str, svc: Svc) -> PlayerView:
    """The picture waiting in the queue ("Pomiń") is not shown this round."""
    svc.player.skip(item_id)
    svc.background(svc.player.render_ahead())
    return await run_in_threadpool(_player_view, svc)


@router.post("/player/hold", response_model=PlayerView, dependencies=[Depends(require_frame)])
def hold(request: HoldRequest, svc: Svc) -> PlayerView:
    svc.player.set_hold(hold_from(request.hold))
    return _player_view(svc)


@router.delete("/player/hold", response_model=PlayerView, dependencies=[Depends(require_frame)])
def release(svc: Svc) -> PlayerView:
    svc.player.set_hold(None)
    return _player_view(svc)


@router.get("/settings", response_model=FrameSettings)
def get_settings(svc: Svc) -> FrameSettings:
    return svc.player.settings


@router.put("/settings", response_model=FrameSettings, dependencies=[Depends(require_frame)])
async def put_settings(settings: FrameSettings, svc: Svc, user: CurrentUser) -> FrameSettings:
    player = svc.player
    old = player.settings
    if not user.is_owner:
        _member_may(svc, user, old, settings)
    if "moulding" not in settings.model_fields_set:
        # An app before it sends all the settings but this one.
        settings.moulding = old.moulding
    saved = player.save_settings(settings)
    svc.power.publish_status()  # a mode the sleeping frame takes on later
    if player.needs_restyle(old, saved):
        # The screen was turned: the picture on it is redrawn to match.
        svc.background(player.restyle())
    elif player.presentation_changed(old, saved):
        # The picture on the frame stays; the next one is drawn the new way.
        svc.background(player.render_ahead())
    return saved


#: Settings of Konfiguracja and the frame's name: the owner's (Mateusz,
#: 2026-10-31); a member changes the schedule, presentation and screen.
OWNER_SETTINGS = frozenset(
    {"name", "private_use", "sources_off", "timezone", "status_poll_minutes"}
)


def _member_may(svc: FrameService, user: User, old: FrameSettings, new: FrameSettings) -> None:
    changed = {k for k in OWNER_SETTINGS if getattr(old, k) != getattr(new, k)}
    if changed:
        raise HTTPException(403, f"tylko właściciel zmienia: {', '.join(sorted(changed))}")
    if new.playlist_id is not None and new.playlist_id != old.playlist_id:
        playlist = svc.library.playlist(new.playlist_id)
        if playlist is None or not playlist.visible_to(user.id):
            raise HTTPException(404, f"no playlist {new.playlist_id}")


@router.get("/status", response_model=StatusView)
async def status(svc: Svc, user: CurrentUser, refresh: bool = False) -> StatusView:
    if refresh:
        await svc.status.refresh()
    svc.power.publish_status()  # whether the app is silent changes with the clock
    device = svc.status.status
    # The playlists are read from the disk: in a thread, as the library's
    # connection may be busy for seconds (the event loop, and with it every
    # answer of the server, stood 33 s on it after a start, 2026-11-13).
    playlists = await run_in_threadpool(lambda: len(svc.library.playlists(user.id)))
    return StatusView(
        device=device,
        server=ServerStatus(
            version=build_version(),
            uptime_s=int(time.monotonic() - STARTED),
            library_count=svc.library.count(),
            playlists=playlists,
            jobs_running=sum(not j.finished for j in svc.importer.jobs.values()),
            palette=svc.palette.name,
        ),
    )
