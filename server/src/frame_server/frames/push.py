"""Pictures sent to the frames that do not ask for theirs (``Kind.pushed``).

Such a frame's line, hours and drawing are every further frame's
(:mod:`.extra`); only the last step differs: at its hour the picture is
handed to the maker's cloud, which passes it on, and it counts as shown
once the frame has said so.
"""

from __future__ import annotations

import logging
from datetime import datetime, timedelta
from typing import TYPE_CHECKING

from .extra import _iso, _parse, utcnow
from .inkjoy import Busy, Cloud, Device, InkjoyError
from .models import Drawn, ExtraFrame, FrameState, Seen, Sending

if TYPE_CHECKING:
    from .extra import ExtraFrames

log = logging.getLogger(__name__)

#: How old what is known of the frames may be: at rest, and with a picture
#: to send (or right after a failure to learn it).
LOOK_EVERY = timedelta(minutes=10)
LOOK_TO_SEND = timedelta(minutes=1)
#: With a picture to send to a frame that is away.
LOOK_AWAY = timedelta(minutes=3)
#: A picture the frame took without saying that its panel is done counts as
#: shown after this long; one it never took as failed (the cloud says FAILED
#: after 40 s, and takes it back when the frame answers late).
SETTLED_AFTER = timedelta(minutes=3)
FAILED_AFTER = timedelta(minutes=4)
#: How long after each failure the picture is sent again.
AGAIN = (60, 300, 900, 3600)
#: The cloud not saying for this long how a picture went: sent again.
LOST_AFTER = timedelta(hours=1)


class Sender:
    def __init__(self, frames: ExtraFrames, cloud: Cloud) -> None:
        self.frames = frames
        self.cloud = cloud
        self._devices: dict[str, Device] = {}
        self._looked: datetime | None = None
        self._failed: InkjoyError | None = None

    def step(self, now: datetime | None = None) -> None:
        """Every such frame's picture changed where its hour has come, sent
        and followed. Slow (the cloud, a drawing): never on the event loop."""
        now = now or utcnow()
        for frame in self.frames.all():
            if not self.frames.kind(frame).pushed:
                continue
            try:
                self._step(frame, now)
            except Exception:
                log.exception("frame %s: sending its picture failed", frame.id)

    def _step(self, frame: ExtraFrame, now: datetime) -> None:
        turned = self.frames.turn(frame.id, now)
        if turned is None:
            return
        state, changed = turned
        current = state.current
        waits = current is not None and current.what != "notice" and current.taken_at is None
        self._look(now, self._how_old(frame, waits))
        self._note_device(frame, now)
        if waits:
            assert current is not None
            self._send(frame, state, current, now)
        if changed:
            self.frames.draw(frame.id)  # the next of its line, ahead of its hour

    # -- what the cloud knows of the frames ---------------------------------------

    def _how_old(self, frame: ExtraFrame, waits: bool) -> timedelta:
        if self._failed is not None:
            return LOOK_TO_SEND
        if not waits:
            return LOOK_EVERY
        device = self._devices.get(frame.device_id)
        return LOOK_TO_SEND if device is None or device.online else LOOK_AWAY

    def _look(self, now: datetime, old: timedelta) -> None:
        if self._looked is not None and now - self._looked < old:
            return
        self._looked = now
        try:
            self._devices = {device.id: device for device in self.cloud.devices()}
            self._failed = None
        except InkjoyError as err:
            if self._failed is None or str(self._failed) != str(err):
                log.warning("InkJoy: the frames cannot be looked up: %s", err)
            self._failed = err

    def _note_device(self, frame: ExtraFrame, now: datetime) -> None:
        device = self._devices.get(frame.device_id)
        if self._failed is not None or device is None or self._looked != now:
            return

        def note(state: FrameState) -> None:
            before = state.seen.at if state.seen is not None else None
            state.seen = Seen(
                at=_iso(now) if device.online or before is None else before,
                battery=device.battery,
                charging=device.charging,
                firmware=device.firmware,
                rssi=device.rssi,
                orientation=device.orientation,
                link=device.status,
            )

        self.frames.note(frame.id, note)

    # -- a picture on its way -------------------------------------------------------

    def _send(self, frame: ExtraFrame, state: FrameState, current: Drawn, now: datetime) -> None:
        sending = state.sending
        if sending is None or sending.etag != current.etag:
            sending = Sending(etag=current.etag)
        after = _parse(sending.after)
        if after is not None and now < after:
            return
        if self._failed is not None:
            self._say(frame, str(self._failed))
            return
        try:
            if sending.number is not None:
                self._follow(frame, sending, now)
                return
            device = self._devices.get(frame.device_id)
            if device is None:
                self._say(frame, "Na koncie InkJoy nie ma już tej ramki.")
                return
            if not device.online:
                return  # it gets the picture once it is back
            picture = self.frames.to_send(frame.id, current.etag)
            if picture is None:
                return  # changed meanwhile
            timezone = str(self.frames.service.player.settings.tz())
            number = self.cloud.publish(frame.device_id, picture, timezone)
        except InkjoyError as err:
            # Not told how it went: the picture itself may well be there.
            sent_at = _parse(sending.at)
            asked = sending.number is not None and sent_at is not None
            if asked and sent_at is not None and now - sent_at >= LOST_AFTER:
                asked = False
            wait = err.seconds + 30 if isinstance(err, Busy) else None
            self._later(frame, sending, now, err, wait, sent=asked)
            return
        self._keep(frame, sending.model_copy(update={"number": number, "at": _iso(now)}))
        log.info("frame %s: %s sent to InkJoy", frame.name, current.item_id or current.what)

    def _follow(self, frame: ExtraFrame, sending: Sending, now: datetime) -> None:
        assert sending.number is not None
        played = self.cloud.played(frame.device_id, sending.number)
        age = now - (_parse(sending.at) or now)
        if played.status == "SUCCESS" and (played.shown or age >= SETTLED_AFTER):

            def taken(state: FrameState) -> None:
                if state.current is not None and state.current.etag == sending.etag:
                    state.current.taken_at = _iso(now)
                    state.sending = None
                    state.last_error = None

            self.frames.note(frame.id, taken)
            log.info("frame %s shows its picture", frame.name)
        elif played.status != "SUCCESS" and age >= FAILED_AFTER:
            self._later(
                frame, sending, now, InkjoyError("Ramka nie potwierdziła, że pokazała obraz.")
            )

    def _later(
        self,
        frame: ExtraFrame,
        sending: Sending,
        now: datetime,
        err: InkjoyError,
        seconds: int | None = None,
        sent: bool = False,
    ) -> None:
        """Tried again after a while: the picture sent anew, or (``sent``)
        only asked how it went."""
        wait = seconds or AGAIN[min(sending.tries, len(AGAIN) - 1)]
        self._keep(
            frame,
            sending.model_copy(
                update={
                    "number": sending.number if sent else None,
                    "tries": sending.tries + 1,
                    "after": _iso(now + timedelta(seconds=wait)),
                }
            ),
            str(err),
        )
        log.warning("frame %s: %s Again in %d s.", frame.name, err, wait)

    def _keep(self, frame: ExtraFrame, sending: Sending, error: str | None = None) -> None:
        def note(state: FrameState) -> None:
            if state.current is not None and state.current.etag == sending.etag:
                state.sending = sending
                state.last_error = error

        self.frames.note(frame.id, note)

    def _say(self, frame: ExtraFrame, error: str) -> None:
        if self.frames.state(frame.id).last_error == error:
            return

        def note(state: FrameState) -> None:
            state.last_error = error

        self.frames.note(frame.id, note)
