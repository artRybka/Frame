"""The InkJoy frame: his account at its maker's cloud, and a further
frame's pictures sent through it at their hours and followed until shown."""

from __future__ import annotations

import io
import json
import re
from datetime import UTC, datetime, timedelta

import httpx
import numpy as np
import pytest
from conftest import jpeg_bytes
from fastapi.testclient import TestClient
from PIL import Image

from frame_server.frames import FrameUpdate, NewFrame
from frame_server.frames.inkjoy import BASE, Busy, Cloud, Refused, Unreachable
from frame_server.frames.push import Sender
from frame_server.library import ItemKind

NOON = datetime(2026, 12, 24, 11, 0, tzinfo=UTC)  # 12:00 in Warsaw
SEVEN = datetime(2026, 12, 25, 6, 0, tzinfo=UTC)
GOOD = ("ala@example.com", "tajne-haslo")


class FakeCloud:
    """InkJoy's cloud with one 13.3" frame on one account."""

    def __init__(self) -> None:
        self.tokens = 0
        self.logins = 0
        self.asked: list[str] = []
        self.sent: list[bytes] = []
        self.forms: list[bytes] = []
        self.status = "ONLINE"
        self.orientation = 0
        self.battery = 83
        self.play = {"status": "PROCESSING"}
        self.refuse: dict | None = None  # the next publish's answer
        self.down = False
        self.lose = False  # the next publish is taken, its answer lost

    def client(self) -> httpx.Client:
        return httpx.Client(base_url=BASE, transport=httpx.MockTransport(self._answer))

    def _answer(self, request: httpx.Request) -> httpx.Response:
        path = request.url.path
        self.asked.append(path)
        if self.down:
            raise httpx.ConnectError("down")
        if path == "/api/v1/auth/login":
            self.logins += 1
            said = json.loads(request.content)
            if (said["email"], said["password"]) != GOOD:
                return self._said(None, 10003, "wrong password")
            self.tokens += 1
            return self._said({"uid": "u", "token": f"t{self.tokens}", "expireAt": 0})
        if request.headers.get("authorization") != f"Bearer t{self.tokens}":
            return self._said(None, 10002, "token invalid")
        if path == "/api/v1/devices":
            return self._said(
                [
                    {
                        "deviceId": "d1",
                        "deviceName": "Salon",
                        "resolution": {"width": 1200, "height": 1600},
                        "status": self.status,
                        "orientation": self.orientation,
                        "currentStatus": {
                            "battery": self.battery,
                            "charge": 0,
                            "wifiRssi": -60,
                            "version": "1.4.2",
                        },
                    }
                ]
            )
        if path == "/api/v1/devices/d1/publish":
            if self.refuse is not None:
                refuse, self.refuse = self.refuse, None
                return httpx.Response(200, json=refuse)
            body = request.content
            start = body.index(b"\x89PNG")
            self.sent.append(body[start : body.index(b"IEND", start) + 8])
            self.forms.append(body)
            if self.lose:
                self.lose = False
                raise httpx.ReadTimeout("lost")
            return self._said(9_000_000_000_000 + len(self.sent))
        if path == "/api/v1/devices/d1/publish/history/list":
            sent = [
                {"msgId": str(9_000_000_000_000 + n), "sourceType": "MANUAL"}
                for n in range(len(self.sent), 0, -1)
            ]
            return self._said({"list": sent})
        if re.fullmatch(r"/api/v1/devices/playCheck/d1/\d+", path):
            return self._said(self.play)
        return httpx.Response(404)

    @staticmethod
    def _said(data: object, code: int = 0, msg: str = "success") -> httpx.Response:
        return httpx.Response(200, json={"code": code, "msg": msg, "data": data})

    def picture(self) -> np.ndarray:
        return np.asarray(Image.open(io.BytesIO(self.sent[-1])).convert("RGB"))


@pytest.fixture
def cloud(service) -> FakeCloud:
    fake = FakeCloud()
    service.inkjoy = Cloud(service.library, fake.client)
    service.inkjoy.sign_in(*GOOD)
    return fake


@pytest.fixture
def works(service):
    colours = [(200, 40, 40), (40, 160, 60), (40, 60, 200)]
    return [
        service.importer.add_upload(
            jpeg_bytes(c, (640, 480)), kind=ItemKind.ARTWORK, title=f"Work {n}", artist="Ala"
        )
        for n, c in enumerate(colours)
    ]


def _add(service, **more):
    frame = service.frames.add(
        NewFrame(name="Salon", kind="inkjoy-13", device_id="d1", **({"upright": True} | more))
    )
    service.frames.draw(frame.id)
    return frame


def _shown(service, cloud, sender, frame, at: datetime) -> datetime:
    """Its first work sent and shown; the time after it."""
    sender.step(at)
    cloud.play = {"status": "SUCCESS", "displayStatus": "END"}
    sender.step(at + timedelta(seconds=30))
    assert service.frames.view(frame).taken_at is not None
    return at + timedelta(seconds=30)


# -- the account ----------------------------------------------------------------


def test_the_account_is_kept_only_when_it_is_let_in(service) -> None:
    fake = FakeCloud()
    service.inkjoy = Cloud(service.library, fake.client)
    with pytest.raises(Refused):
        service.inkjoy.sign_in("ala@example.com", "inne")
    assert service.inkjoy.email is None
    fake.down = True
    with pytest.raises(Unreachable):
        service.inkjoy.sign_in(*GOOD)
    assert service.inkjoy.email is None


def test_a_token_taken_away_is_asked_for_once_more(service, cloud) -> None:
    assert [d.id for d in service.inkjoy.devices()] == ["d1"]
    cloud.tokens += 1  # somebody else signed in
    assert [d.id for d in service.inkjoy.devices()] == ["d1"]
    assert cloud.logins == 2


def test_a_password_no_longer_good_is_not_tried_again_and_again(service, cloud) -> None:
    service.library.set_state("inkjoy_account", {"email": GOOD[0], "password": "stare"})
    service.inkjoy = Cloud(service.library, cloud.client)
    before = cloud.logins
    for _ in range(3):
        with pytest.raises(Refused):
            service.inkjoy.devices()
    assert cloud.logins == before + 1
    service.inkjoy.sign_in(*GOOD)
    assert service.inkjoy.devices()


def test_the_app_never_gets_the_password_back(service, cloud) -> None:
    from frame_server.web import create_app

    app = create_app(service.settings)
    app.state.service.inkjoy = Cloud(app.state.service.library, cloud.client)
    with TestClient(app) as client:
        good = {"email": GOOD[0], "password": GOOD[1]}
        said = client.put("/api/inkjoy/account", json=good)
        assert said.json() == {"email": GOOD[0], "refused": False}
        assert client.get("/api/inkjoy/account").json() == said.json()
        bad = client.put("/api/inkjoy/account", json=good | {"password": "inne"})
        assert bad.status_code == 400 and "inne" not in bad.text
        (found,) = client.get("/api/inkjoy/devices").json()
        assert found["kind"] == "inkjoy-13" and found["frame_id"] is None
        assert found["upright"] and not found["flipped"]
        new = {"name": "Salon", "kind": "inkjoy-13", "upright": True, "device_id": "d1"}
        made = client.post("/api/frames", json=new).json()
        assert made["pushed"] and made["url"] == ""
        assert client.post("/api/frames", json=new).status_code == 422
        (found,) = client.get("/api/inkjoy/devices").json()
        assert found["frame_id"] == made["frame"]["id"]
        assert client.delete("/api/inkjoy/account").json()["email"] is None
        assert client.get("/api/inkjoy/devices").status_code == 400


# -- its pictures -----------------------------------------------------------------


def test_a_frame_is_one_of_the_accounts_and_added_once(service, cloud) -> None:
    with pytest.raises(ValueError):
        service.frames.add(NewFrame(name="Salon", kind="inkjoy-13"))
    frame = _add(service)
    with pytest.raises(ValueError):
        _add(service)
    view = service.frames.view(frame)
    assert view.pushed and view.url == ""
    assert service.frames.answer(frame.token, {}) is None  # it asks for nothing


def test_the_first_work_is_sent_and_followed_until_shown(service, cloud, works) -> None:
    frame = _add(service)
    sender = Sender(service.frames, service.inkjoy)
    sender.step(NOON)
    assert len(cloud.sent) == 1
    assert b"Europe/Warsaw" in cloud.forms[0]
    view = service.frames.view(frame, NOON)
    assert view.sending and view.taken_at is None
    assert view.battery_level == 83 and not view.battery_low and not view.missed
    # Taken, not yet said to be on the panel.
    cloud.play = {"status": "SUCCESS", "displayStatus": "START"}
    sender.step(NOON + timedelta(seconds=20))
    assert service.frames.view(frame).taken_at is None
    cloud.play = {"status": "SUCCESS", "displayStatus": "END"}
    sender.step(NOON + timedelta(seconds=40))
    view = service.frames.view(frame)
    assert view.taken_at is not None and not view.sending
    assert len(cloud.sent) == 1
    # The next one waits, drawn, for its hour: to the minute.
    sender.step(SEVEN - timedelta(seconds=20))
    assert len(cloud.sent) == 1
    sender.step(SEVEN)
    assert len(cloud.sent) == 2


def test_at_rest_the_cloud_is_hardly_asked(service, cloud, works) -> None:
    frame = _add(service)
    sender = Sender(service.frames, service.inkjoy)
    at = _shown(service, cloud, sender, frame, NOON)
    cloud.asked.clear()
    for n in range(1, 361):  # an hour, every ten seconds
        sender.step(at + timedelta(seconds=10 * n))
    assert len(cloud.asked) <= 7


def test_the_cloud_gets_the_works_own_colours_or_our_dots(service, cloud, works) -> None:
    frame = _add(service)
    sender = Sender(service.frames, service.inkjoy)
    _shown(service, cloud, sender, frame, NOON)
    inks = {tuple(c) for c in service.frames.palette(frame).device_u8().tolist()}

    def only_inks(picture: np.ndarray) -> bool:
        return {tuple(c) for c in np.unique(picture.reshape(-1, 3), axis=0).tolist()} <= inks

    plain = cloud.picture()
    assert plain.shape == (1600, 1200, 3) and not only_inks(plain)
    service.frames.show_trial(frame.id, ["halves"])
    service.frames.draw(frame.id)
    sender.step(NOON + timedelta(minutes=5))
    halves = cloud.picture()
    assert (halves[:, :600] == plain[:, :600]).all()
    assert only_inks(halves[:, 600:])
    assert service.frames.view(frame).current_what == "trial"
    # Back to the work, now in our dots.
    service.frames.update(frame.id, FrameUpdate(dots=True))
    service.frames.show_trial(frame.id, on=False)
    service.frames.draw(frame.id)
    sender.step(NOON + timedelta(minutes=10))
    assert only_inks(cloud.picture())
    assert (cloud.picture()[:, 600:] == halves[:, 600:]).all()
    assert service.frames.view(frame).current_what == "work"


def test_a_look_that_is_not_ours_to_draw_sends_nothing(service, cloud, works) -> None:
    from frame_server.frames.inked import InkLook

    frame = _add(service)
    sender = Sender(service.frames, service.inkjoy)
    at = _shown(service, cloud, sender, frame, NOON)
    service.frames.update(frame.id, FrameUpdate(look=InkLook(contrast=0.5)))
    service.frames.draw(frame.id)
    sender.step(at + timedelta(minutes=1))
    assert len(cloud.sent) == 1


def test_a_lying_frame_gets_the_panels_own_way_round(service, cloud, works) -> None:
    frame = _add(service, upright=False)
    Sender(service.frames, service.inkjoy).step(NOON)
    lying = cloud.picture()
    assert lying.shape == (1600, 1200, 3)
    looked_at = np.asarray(
        Image.open(io.BytesIO(service.frames.picture(frame.id, inks=False))).convert("RGB")
    )
    turned = np.rot90(looked_at, k=1).astype(int)
    assert np.abs(turned - lying).mean() < 3


def test_a_frame_away_gets_its_work_when_it_is_back(service, cloud, works) -> None:
    frame = _add(service)
    sender = Sender(service.frames, service.inkjoy)
    at = _shown(service, cloud, sender, frame, NOON)
    cloud.status = "OFFLINE"
    for hour in range(20 * 3):  # past two of its hours
        sender.step(at + timedelta(hours=hour))
    assert len(cloud.sent) == 1
    view = service.frames.view(frame, at + timedelta(hours=59))
    assert view.missed and view.seen.link == "OFFLINE"
    due = view.current.id
    cloud.status = "ONLINE"
    back = at + timedelta(hours=60)
    sender.step(back)
    assert len(cloud.sent) == 2
    sender.step(back + timedelta(seconds=30))
    after = service.frames.view(frame, back + timedelta(seconds=40))
    assert after.current.id == due and after.taken_at and not after.missed
    sender.step(back + timedelta(minutes=2))
    assert len(cloud.sent) == 2  # the line did not run on


def test_failures_are_said_and_tried_again_later(service, cloud, works) -> None:
    frame = _add(service)
    sender = Sender(service.frames, service.inkjoy)
    cloud.refuse = {
        "code": 10011,
        "msg": "operation too frequent, please try again in 600 seconds",
        "data": None,
    }
    sender.step(NOON)
    assert service.frames.view(frame).last_error
    sender.step(NOON + timedelta(minutes=9))
    assert cloud.sent == []
    sender.step(NOON + timedelta(minutes=11))
    assert len(cloud.sent) == 1 and service.frames.view(frame).last_error is None
    # Never shown: sent once more, and a check that fails sends nothing anew.
    at = NOON + timedelta(minutes=12)
    cloud.play = {"status": "FAILED"}
    sender.step(at)
    assert service.frames.view(frame).sending
    cloud.down = True
    sender.step(at + timedelta(minutes=1))
    cloud.down = False
    sender.step(at + timedelta(minutes=3))
    assert len(cloud.sent) == 1
    # Said to have failed: asked once more before it is sent a second time.
    sender.step(at + timedelta(minutes=8))
    assert len(cloud.sent) == 1 and service.frames.view(frame).last_error
    sender.step(at + timedelta(minutes=30))
    sender.step(at + timedelta(minutes=120))
    assert len(cloud.sent) == 2


def test_a_late_yes_after_a_failure_sends_nothing_anew(service, cloud, works) -> None:
    frame = _add(service)
    sender = Sender(service.frames, service.inkjoy)
    sender.step(NOON)
    cloud.play = {"status": "FAILED"}
    sender.step(NOON + timedelta(minutes=5))
    cloud.play = {"status": "SUCCESS", "displayStatus": "END"}
    sender.step(NOON + timedelta(minutes=30))
    view = service.frames.view(frame)
    assert view.taken_at and view.last_error is None and len(cloud.sent) == 1


def test_a_frame_asleep_is_sent_its_work_once_and_waited_for(service, cloud, works) -> None:
    frame = _add(service)
    sender = Sender(service.frames, service.inkjoy)
    cloud.status = "SLEEPING"
    sender.step(NOON)
    assert len(cloud.sent) == 1
    cloud.play = {"status": "FAILED"}
    for n in range(1, 60):  # five hours of its sleep
        sender.step(NOON + timedelta(minutes=5 * n))
    assert len(cloud.sent) == 1
    # Awake, and the cloud did not keep it for the frame: sent again.
    cloud.status = "ONLINE"
    for n in range(60, 66):
        sender.step(NOON + timedelta(minutes=5 * n))
    assert len(cloud.sent) == 2
    assert service.frames.view(frame).sending


def test_a_new_picture_waits_for_the_one_on_its_way(service, cloud, works) -> None:
    frame = _add(service)
    sender = Sender(service.frames, service.inkjoy)
    sender.step(NOON)
    service.frames.show_trial(frame.id, ["halves"])
    service.frames.draw(frame.id)
    sender.step(NOON + timedelta(seconds=20))
    sender.step(NOON + timedelta(seconds=30))
    assert len(cloud.sent) == 1
    cloud.play = {"status": "SUCCESS", "displayStatus": "END"}
    sender.step(NOON + timedelta(seconds=40))
    assert len(cloud.sent) == 2
    assert service.frames.view(frame).current_what == "trial"


def test_a_lost_answer_does_not_send_the_picture_twice(service, cloud, works) -> None:
    frame = _add(service)
    sender = Sender(service.frames, service.inkjoy)
    cloud.lose = True
    sender.step(NOON)
    assert len(cloud.sent) == 1 and service.frames.view(frame).last_error
    cloud.play = {"status": "SUCCESS", "displayStatus": "END"}
    sender.step(NOON + timedelta(minutes=2))
    sender.step(NOON + timedelta(minutes=2, seconds=10))
    assert len(cloud.sent) == 1 and service.frames.view(frame).taken_at


def test_busy_says_how_long(service, cloud) -> None:
    cloud.refuse = {"code": 10011, "msg": "please try again in 42 seconds", "data": None}
    with pytest.raises(Busy) as caught:
        service.inkjoy.publish("d1", b"\x89PNG....IEND....", "Europe/Warsaw")
    assert caught.value.seconds == 42
