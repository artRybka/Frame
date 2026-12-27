"""What is kept of a further frame: its settings, its line and what it
said when it last asked."""

from __future__ import annotations

from datetime import time
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

from ..imaging.pipeline import RenderSettings
from ..library import ItemSummary
from .inked import MANNERS, InkLook, Tint

Mat = Literal["white", "cream", "grey", "black", "picture", "picture_dark"]


def _hhmm(text: str) -> time:
    try:
        hour, minute = text.split(":")
        return time(int(hour), int(minute))
    except ValueError as err:
        raise ValueError(f"not a time of day (HH:MM): {text!r}") from err


class Show(BaseModel):
    """How one kind of picture (works of art, photographs) is framed."""

    model_config = ConfigDict(validate_assignment=True)

    #: ``auto``: over the whole frame when little of the work is cut off,
    #: else in a passe-partout.
    #: ``description``: the whole work and its text, with no close-ups.
    fit: Literal["fill", "fit", "description", "auto"] = "fit"
    mat: Mat = "white"
    margin: float = Field(0.05, ge=0, le=0.3, description="share of the short side")
    label: bool = False


class ExtraFrame(BaseModel):
    """A further frame and how it plays."""

    model_config = ConfigDict(validate_assignment=True)

    id: str
    #: The secret in the address the frame asks for its picture.
    token: str
    kind: str = "openpaper-l"
    name: str = Field(max_length=40)
    created_at: str = ""
    #: The playlist it plays; None: Propozycje dnia as they are kept for
    #: the main frame (in an order of its own).
    playlist_id: int | None = None
    change_times: list[str] = Field(default_factory=lambda: ["07:00"], min_length=1, max_length=12)
    change_every_days: int = Field(1, ge=1, le=7)
    #: It also wakes every so many hours on the clock, to show what was
    #: sent from the app (0: only at its changes; each wake costs battery).
    check_every_hours: Literal[0, 1, 2, 3, 4, 6, 12] = 0
    shuffle: bool = True
    avoid_repeat_days: int = Field(14, ge=0, le=365)
    #: Hung upright (the panel's own way) or lying (a quarter turned).
    upright: bool = False
    #: The picture turned half a turn more: for a frame that shows it
    #: upside down (its firmware turns the picture by how it hangs, and
    #: a frame lying the other way than the maker's page means is not
    #: turned right).
    flipped: bool = False
    art: Show = Field(default_factory=Show)
    photo: Show = Field(default_factory=lambda: Show(fit="fill"))
    #: The button on its back (and a shake, where the frame wakes by one)
    #: shows the next work.
    button_next: bool = True
    look: InkLook = Field(default_factory=InkLook)
    #: The look found by his eye on the frame's sheets, with its manner
    #: and its tint: under the app's sliders (``look``, ``inked.both``),
    #: which start from it and go back to it.
    grade: InkLook = Field(default_factory=InkLook)
    #: The manner its pictures are drawn in (``inked.MANNERS``; "": the
    #: one frames are drawn in where none was chosen), his by what he saw
    #: on the frame itself (``ExtraFrames.show_trial``).
    manner: str = ""
    #: Its colours moved by eye, every picture's the same (``inked.Tint``):
    #: his by the field he chose on a trial of nine.
    tint: Tint = Field(default_factory=Tint)
    #: A frame its maker's cloud sends pictures to (``Kind.pushed``): which
    #: of the account's it is, and whether its pictures are dithered here
    #: ("": by the cloud, from the picture in its own colours).
    device_id: str = ""
    dots: bool = False
    #: What the frame looks like on the wall, as the app draws it round its
    #: pictures ("": not chosen, as frames of its kind do). Nothing here
    #: goes by it.
    moulding: Literal["", "white", "wood", "black"] = ""
    #: No longer gone by (the inks are their plain fields', always:
    #: ``Calibration.palette``): what an app before 1.145.627 sends and
    #: frames kept before it have.
    inks_mixed: bool = False

    @field_validator("change_times")
    @classmethod
    def _sorted_times(cls, value: list[str]) -> list[str]:
        return sorted({_hhmm(t).strftime("%H:%M") for t in value})

    @field_validator("name", mode="before")
    @classmethod
    def _trimmed(cls, value: Any) -> Any:
        return value.strip() if isinstance(value, str) else value

    @field_validator("manner")
    @classmethod
    def _known(cls, value: str) -> str:
        if value and value not in MANNERS:
            raise ValueError(f"no such manner: {value!r} (there are {sorted(MANNERS)})")
        return value


class NewFrame(BaseModel):
    name: str = Field(min_length=1, max_length=40)
    kind: str = "openpaper-l"
    upright: bool = False
    flipped: bool = False
    playlist_id: int | None = None
    #: The frame on its maker's account (``Kind.pushed``).
    device_id: str = Field("", max_length=80)


class FrameUpdate(BaseModel):
    """What the app changes of a frame: only what is given."""

    name: str | None = Field(None, min_length=1, max_length=40)
    playlist_id: int | None = None
    #: ``playlist_id`` None is "leave it": this says "Propozycje dnia".
    suggestions: bool = False
    change_times: list[str] | None = None
    change_every_days: int | None = None
    check_every_hours: int | None = None
    shuffle: bool | None = None
    avoid_repeat_days: int | None = None
    upright: bool | None = None
    flipped: bool | None = None
    art: Show | None = None
    photo: Show | None = None
    button_next: bool | None = None
    look: InkLook | None = None
    grade: InkLook | None = None
    manner: str | None = None
    tint: Tint | None = None
    dots: bool | None = None
    inks_mixed: bool | None = None
    moulding: Literal["", "white", "wood", "black"] | None = None


class Drawn(BaseModel):
    """A picture drawn for a frame: the one it shows, or the one waiting."""

    #: None: no work (a notice, the inks' chart).
    item_id: str | None = None
    #: "trial": a work in several manners side by side (``manners``, in
    #: the order of the letters on it).
    what: Literal["work", "notice", "chart", "trial"] = "work"
    manners: list[str] = Field(default_factory=list)
    #: A trial's sheet drawn away from the server and handed to it
    #: (``ExtraFrames.give``): nothing here can draw it again.
    given: bool = False
    title: str = ""
    etag: str
    drawn_at: str
    #: Shown at the frame's next call whatever the hour (sent from the app,
    #: drawn again after a change of how it is framed).
    now: bool = False
    #: Added from the app, not the frame's own rotation ("W kolejce").
    asked: bool = False
    #: When the frame first took it.
    taken_at: str | None = None


class Seen(BaseModel):
    """What a frame said of itself when it last asked."""

    at: str
    #: 200: it took a picture; 304: it had the current one.
    status: int = 200
    battery_mv: int | None = None
    usb: bool | None = None
    charging: bool | None = None
    firmware: str | None = None
    display: str | None = None
    wakeup: str | None = None  # timer | button | motion | reset
    rssi: int | None = None
    orientation: int | None = None
    #: Of a frame its maker's cloud speaks for: its batteries, 0-100, and
    #: ONLINE, OFFLINE, SLEEPING or SHUTDOWN (``at``: when last online).
    battery: int | None = None
    link: str | None = None


class Sending(BaseModel):
    """A picture on its way to a frame through its maker's cloud."""

    etag: str
    #: The number the cloud follows it by; None: to be sent (again).
    number: str | None = None
    at: str | None = None
    tries: int = 0
    #: The number of the picture sent last before this one.
    former: str | None = None
    #: When it was sent with no answer: the cloud may have taken it.
    lost_at: str | None = None
    #: Said to have failed once, and to be asked again before it is sent anew.
    doubted: bool = False
    #: Not tried again before this.
    after: str | None = None


class FrameState(BaseModel):
    current: Drawn | None = None
    ahead: Drawn | None = None
    queue: list[str] = Field(default_factory=list)
    #: Added from the app to come next, at the frame's changes.
    requested: list[str] = Field(default_factory=list)
    #: Taken out of the line by hand: not new to the frame, they come again
    #: when its rotation is drawn anew.
    passed: list[str] = Field(default_factory=list)
    #: The works' own ways on this frame ("Tryb wyświetlania"), over its
    #: settings'.
    fits: dict[str, Literal["fit", "fill", "description"]] = Field(default_factory=dict)
    #: Sent from the app to be shown at the frame's next call.
    at_once: str | None = None
    #: The next of the line is to be shown at the frame's next call.
    skip: bool = False
    #: The inks' chart is to be shown at the frame's next call.
    chart: bool = False
    #: The work to come back to after the chart (or a trial).
    before_chart: str | None = None
    #: A trial of these manners is to be shown at the frame's next call
    #: (``inked.trial``), of the work it shows.
    trial: list[str] | None = None
    #: Further works that trial shows too, a row each under the frame's
    #: own (``inked.trial``'s ``further``).
    trial_with: list[str] = Field(default_factory=list)
    #: When each work was last on *this* frame (its own no-repeat period).
    shown: dict[str, str] = Field(default_factory=dict)
    history: list[str] = Field(default_factory=list)
    last_change_at: str | None = None
    next_change_at: str | None = None
    seen: Seen | None = None
    sending: Sending | None = None
    #: The sleep last sent (seconds, as sent) and when.
    slept: int | None = None
    slept_at: str | None = None
    #: How long the frame's second is (its sleep as it turned out over the
    #: sleep sent), learnt from its timer wakes.
    clock: float = 1.0
    #: How many times running the frame was told to come back soon.
    back: int = 0
    last_error: str | None = None
    #: Raised by every change of how the frame's pictures are drawn: a
    #: drawing begun before it is thrown away.
    version: int = 0
    #: The way its pictures were last drawn (``inked.WAY``): what a frame
    #: shows drawn another way is drawn again after an update.
    way: int = 0


class FrameDrawing(BaseModel):
    """How a work is drawn for a frame, for whoever draws a sheet of it
    away from the server (``frames/given.py``)."""

    kind: str
    #: Width and height as the frame is looked at.
    canvas: tuple[int, int]
    flipped: bool
    #: Its inks as seen (``Palette.to_json``).
    palette: dict[str, object]
    #: ``ExtraFrames.settings_for`` without the frame's ``look``: a sheet's
    #: field is tuned by its own or the frame's (``inked.trial``).
    settings: RenderSettings


class InkSwatch(BaseModel):
    name: str
    rgb: tuple[int, int, int]


class FrameView(BaseModel):
    """A frame for the app."""

    frame: ExtraFrame
    kind_name: str
    #: The address to give the frame ("Download URL" on the maker's page).
    url: str
    #: Its pictures are sent to it (``Kind.pushed``): no address, no wakes.
    pushed: bool = False
    #: What it shows is on its way: sent, not yet said to be shown.
    sending: bool = False
    width: int
    height: int
    #: Its panel's short side in millimetres (a board's width is a share
    #: of it).
    short_mm: float | None = None
    current: ItemSummary | None = None
    current_what: str | None = None
    #: Changes with the picture: the app asks for it again.
    picture: str | None = None
    #: When the frame took what it shows; None: it has not yet.
    taken_at: str | None = None
    #: A picture waiting for the frame to wake (sent from the app).
    waiting: ItemSummary | None = None
    waiting_what: str | None = None
    #: Changes with the waiting picture, as ``picture`` does.
    waiting_picture: str | None = None
    upcoming: list[ItemSummary] = Field(default_factory=list)
    #: Of each of ``upcoming``: changes with how it is to lie on the frame
    #: (its tile, ``GET /api/frames/{id}/tile/{item}``, is asked for again).
    tiles: dict[str, str] = Field(default_factory=dict)
    #: Those of ``upcoming`` added from the app.
    queued: list[str] = Field(default_factory=list)
    #: What it showed before, the newest first, and when each was put on it.
    history: list[ItemSummary] = Field(default_factory=list)
    history_at: dict[str, str] = Field(default_factory=dict)
    #: Of the works above: their own ways on this frame, where they have one.
    fits: dict[str, str] = Field(default_factory=dict)
    #: The ways a work can lie on it: the app offers "Opis" only where the
    #: server knows it.
    modes: list[str] = Field(default_factory=lambda: ["fit", "fill", "description"])
    last_change_at: str | None = None
    next_change_at: str | None = None
    #: When the frame is expected to ask next.
    next_wake_at: str | None = None
    seen: Seen | None = None
    #: The frame did not ask when it was to (its batteries, its Wi-Fi).
    missed: bool = False
    battery_low: bool = False
    #: Its batteries' level, 0-100 (a rough measure); None on its cable,
    #: or before it said.
    battery_level: int | None = None
    #: Its inks were read from a scan of its chart, and when.
    calibrated_at: str | None = None
    #: Never true since 1.145.627: an app before it offers the inks by
    #: the chart's mixed fields only where this says they were read.
    inks_mixed_read: bool = False
    inks: list[InkSwatch] = Field(default_factory=list)
    last_error: str | None = None
