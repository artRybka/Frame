"""The Frame app on the panel (Samsung "Custom" source): it asks for its
pictures and sets its own alarm (docs/WAKE.md, E16)."""

from __future__ import annotations

import asyncio
import io
import json
import ssl
import threading
import time
import zipfile
from dataclasses import replace
from datetime import UTC, datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

import pytest
import trustme
from fake_panel import FakePanel
from fastapi.testclient import TestClient
from PIL import Image, JpegImagePlugin

from frame_server import panel_app as panel_app_module
from frame_server import status as status_module
from frame_server.config import Settings
from frame_server.device.mdc import (
    CMD_CONTENT_DOWNLOAD,
    CMD_NETWORK_STANDBY,
    CMD_POWER,
    CMD_STATUS,
    SUB_BATTERY,
    BatteryStatus,
)
from frame_server.imaging.pipeline import encode_image
from frame_server.panel_app import AppHello, PanelApp
from frame_server.progress import Stage
from frame_server.schedule import FrameSettings
from frame_server.service import FrameService
from frame_server.status import DeviceStatus, StatusMonitor, wifi_reading
from frame_server.store import PanelRequest
from frame_server.web.player_api import _player_view

WARSAW = ZoneInfo("Europe/Warsaw")
PASSWORD = "secret"


def _p12(name: str, days: int = 365) -> bytes:
    """A self-signed RSA key and certificate as a .p12, like the Samsung ones."""
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import rsa
    from cryptography.hazmat.primitives.serialization import pkcs12
    from cryptography.x509.oid import NameOID

    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    subject = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, name)])
    now = datetime.now(UTC)
    cert = (
        x509.CertificateBuilder()
        .subject_name(subject)
        .issuer_name(subject)
        .public_key(key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - timedelta(days=1))
        .not_valid_after(now + timedelta(days=days))
        .sign(key, hashes.SHA256())
    )
    encryption = serialization.BestAvailableEncryption(PASSWORD.encode())
    return pkcs12.serialize_key_and_certificates(name.encode(), key, cert, None, encryption)


def _at(text: str) -> datetime:
    return datetime.fromisoformat(text).replace(tzinfo=WARSAW)


# Requests made as the panel itself: content.json counts only from its address.
PANEL_CLIENT = ("127.0.0.1", 50000)


def _service(tmp_path: Path, port: int = 1515) -> FrameService:
    settings = Settings(
        data_dir=tmp_path,
        seed_library=False,
        scheduler=False,
        public_host="127.0.0.1",
        device_host="127.0.0.1",
        device_pin="123456",
        device_port=port,
    )
    service = FrameService(settings)
    service.ensure_initial_content()
    return service


def _next_change(service: FrameService, at: datetime) -> None:
    state = service.player.state
    state.next_change_at = at.isoformat(timespec="seconds")
    service.player._save_state(state)


def _no_quiet_hours(service: FrameService) -> None:
    """Quiet hours off for a test that runs on the real clock: from 21:55 the
    start of the default quiet hours at 22:00 is under ``MIN_SLEEP`` away, so
    the app is told to wait instead of to sleep, and from 22:00 it sleeps
    deeply (CI failed so every evening around 22:00 Warsaw time)."""
    settings = service.player.settings
    settings.quiet_start = None
    service.player.save_settings(settings)


def _fetch(service: FrameService) -> None:
    """The app loads the picture it was told about."""
    content = service.store.current()
    assert content is not None
    service.store.log_request(
        PanelRequest(
            time=datetime.now(UTC).isoformat(),
            client="192.0.2.20",
            method="GET",
            path=f"/panel/images/{content.file_name}",
            status=200,
            user_agent="",
            headers={},
        )
    )


# The server points the launcher at the app and starts it ...
INSTALL = [
    (CMD_CONTENT_DOWNLOAD, b"\x82http://127.0.0.1:8099/panel/app"),
    (CMD_CONTENT_DOWNLOAD, b"\x81\x01"),
]
# ... and reads the source first when it starts an app that should run.
START = [(CMD_CONTENT_DOWNLOAD, b"\x81"), *INSTALL]
BATTERY = AppHello(reason="wake", build="1.0.0", battery=80, charging=False)


@pytest.mark.parametrize(("level", "charging"), [(40, True), (94, True), (95, False), (100, False)])
def test_the_app_on_the_charger_charges_until_almost_full(
    tmp_path: Path, level: int, charging: bool
) -> None:
    """The app's ``charging`` only says the charger is in: the bolt while
    the battery fills, the plug once it is (almost) full (2026-10-31)."""
    service = _service(tmp_path)
    service.app.answer(AppHello(reason="poll", build="2.0.0", battery=level, charging=True))
    status = service.status.status
    assert status.power_source == "ac" and status.charging is charging
    service.app.answer(AppHello(reason="wake", build="2.0.0", battery=level, charging=False))
    assert status.power_source == "battery" and status.charging is False


@pytest.mark.parametrize(
    ("raw", "source", "charging"),
    [
        ("73 00 01 01 50 02 02", "ac", True),  # 80 % on the charger
        ("73 00 01 01 64 02 02", "ac", False),  # 100 % on the charger (E1)
        ("73 00 01 01 50 02 00", "battery", False),
    ],
)
def test_the_mdc_read_agrees_with_the_app(raw: str, source: str, charging: bool) -> None:
    """MDC and the app no longer take turns: byte 1 is 00 on the charger,
    and read as "charging" it put the plug in place of the bolt."""
    payload = bytes.fromhex(raw)

    class Mdc:
        async def battery(self) -> BatteryStatus:
            return BatteryStatus(level=payload[4], raw=payload, flags=())

    status = DeviceStatus()
    asyncio.run(StatusMonitor._read_battery(Mdc(), status))  # type: ignore[arg-type]
    assert status.power_source == source and status.charging is charging


def test_online_sleeps_until_the_change_and_deeply_at_night(tmp_path: Path) -> None:
    service = _service(tmp_path)
    service.player.save_settings(
        FrameSettings(change_times=["07:00", "19:00"], quiet_start="22:00")
    )
    _next_change(service, _at("2026-10-28T19:00"))
    app = service.app

    answer = app.answer(BATTERY, now=_at("2026-10-28T12:00"))
    content = service.store.current()
    assert content is not None
    assert answer.action == "sleep"
    # The welcome card is black on white, a dithered picture: the PNG.
    assert answer.image == f"http://127.0.0.1:8099/panel/images/{content.file_name}"
    assert answer.wake_at == _at("2026-10-28T19:00").isoformat()
    assert answer.wake_ms == int(_at("2026-10-28T19:00").timestamp() * 1000)
    assert answer.standby == "ON"  # Wake-on-LAN still reaches it by day
    status = service.status.status
    assert status.panel_app and status.battery_level == 80 and status.power_source == "battery"
    assert status.wakes_at == "19:00"
    assert status.wake_at == _at("2026-10-28T19:00").isoformat()
    assert app.asleep() and not app.deep_asleep()

    # After the evening change: up again when quiet hours start, to turn the
    # Wi-Fi off for the night.
    _next_change(service, _at("2026-10-29T07:00"))
    answer = app.answer(BATTERY, now=_at("2026-10-28T19:01"))
    assert answer.wake_at == _at("2026-10-28T22:00").isoformat()
    answer = app.answer(BATTERY, now=_at("2026-10-28T22:00:05"))
    assert answer.standby == "OFF"
    assert answer.wake_at == _at("2026-10-29T07:00").isoformat()
    assert app.deep_asleep()
    assert service.power.deep_asleep(_at("2026-10-28T23:00"))


def test_economy_wakes_for_checks_with_the_wifi_off(tmp_path: Path) -> None:
    service = _service(tmp_path)
    service.player.save_settings(
        FrameSettings(
            change_times=["07:00", "19:00"],
            power_mode="economy",
            check_every_hours=4,
            quiet_start=None,
        )
    )
    _next_change(service, _at("2026-10-28T19:00"))
    answer = service.app.answer(BATTERY, now=_at("2026-10-28T12:00"))
    assert answer.action == "sleep"
    assert answer.standby == "OFF"
    assert answer.wake_at == _at("2026-10-28T16:00").isoformat()


def test_a_picture_for_the_economy_sleep_waits_without_an_error(tmp_path: Path) -> None:
    """Asleep with the Wi-Fi off in the economy mode, a picture waits for
    the next wake: nothing is sent ("Łączę się z ramką" is skipped), the
    bar says when, and the app gets no error card."""
    service = _service(tmp_path)
    service.player.save_settings(
        FrameSettings(
            change_times=["07:00", "19:00"],
            power_mode="economy",
            check_every_hours=4,
            quiet_start=None,
        )
    )
    # A fixed time: a few minutes before a change or a check the app waits
    # awake instead (failed at 14:56 UTC on 2026-11-06).
    now = _at("2026-10-28T12:00")
    _next_change(service, now + timedelta(hours=5))
    service.app.answer(BATTERY, now=now)
    assert service.app.deep_asleep()
    _fetch(service)
    service.store.publish(b"png", "png", title="Pejzaż")
    stages: list[Stage] = []
    advance = service.progress.advance

    def record(stage: Stage) -> None:
        stages.append(stage)
        advance(stage)

    service.progress.advance = record  # type: ignore[method-assign]
    state = service.player.state
    asyncio.run(service.player._push(state))
    assert Stage.SENDING not in stages
    assert state.last_error is None
    view = service.progress.view()
    assert view.stage == Stage.WAITING
    assert view.message == "Ramka jest w trybie oszczędnym."
    assert view.wakes_at == service.app.wakes_at().isoformat()  # type: ignore[union-attr]
    assert _player_view(service).delivery.state == "waiting"


def test_charger_stays_awake_and_a_change_is_waited_for(tmp_path: Path) -> None:
    service = _service(tmp_path)
    now = _at("2026-10-28T12:00")
    _next_change(service, _at("2026-10-28T19:00"))
    answer = service.app.answer(AppHello(charging=True), now=now)
    assert answer.action == "stay" and answer.wait_s == 10
    assert not service.app.asleep()

    # "Uśpij ramkę": it sleeps at its next question, even on the charger.
    service.app.request_sleep()
    assert service.app.answer(AppHello(charging=True), now=now).action == "sleep"

    # Woken a few seconds early for a change: ask again shortly.
    _next_change(service, now + timedelta(seconds=5))
    answer = service.app.answer(BATTERY, now=now)
    assert answer.action == "wait" and answer.wait_s == 15


def test_a_waiting_picture_goes_out_at_the_wake(tmp_path: Path) -> None:
    service = _service(tmp_path)
    _no_quiet_hours(service)
    now = datetime.now(UTC)
    _next_change(service, now + timedelta(hours=5))
    service.app.answer(BATTERY, now=now)  # asleep, Wi-Fi on, no MAC: no Wake-on-LAN
    _fetch(service)  # the welcome card is on the frame
    service.store.publish(b"png", "png", title="Słoneczniki")

    async def push() -> None:
        outcome = await service.push_current(wait=0)
        assert not outcome.pushed
        assert outcome.message == "Ramka nie odpowiada."

    asyncio.run(push())
    assert service.power.state.pending_push
    assert service.progress.view().wakes_at == service.app.wakes_at().isoformat()  # type: ignore[union-attr]
    delivery = _player_view(service).delivery
    assert delivery.state == "waiting"
    wake = service.app.wakes_at()
    assert wake is not None and delivery.asleep_until_at == wake.isoformat(timespec="seconds")

    # The alarm rings: the app gets it, and it stays until the next change.
    answer = service.app.answer(BATTERY)
    assert not service.power.state.pending_push
    assert answer.file_id == service.store.current().file_id  # type: ignore[union-attr]


async def test_push_to_an_awake_app(tmp_path: Path) -> None:
    service = _service(tmp_path)
    _next_change(service, datetime.now(UTC) + timedelta(hours=5))
    service.app.answer(AppHello(charging=True))  # on the charger, asking every 10 s

    task = asyncio.create_task(service.push_current(wait=5))
    await asyncio.sleep(0.2)
    _fetch(service)
    outcome = await task
    assert outcome.fetched
    assert not service.power.state.pending_push
    assert _player_view(service).delivery.state == "shown"

    # The bar shows the download until the app has the picture on its page.
    file_id = outcome.content.file_id
    service.app.report("progress", {"file_id": file_id, "loaded": 300_000, "total": 1_000_000})
    assert service.progress.view().stage == Stage.DOWNLOADING
    service.app.report("shown", {"file_id": file_id})
    await asyncio.sleep(0.05)
    assert service.progress.view().stage == Stage.REFRESHING


def test_full_colour_pictures_go_as_jpeg_dithered_ones_as_png(tmp_path: Path) -> None:
    service = _service(tmp_path)
    store, app = service.store, service.app
    gradient = Image.linear_gradient("L").resize((2560, 1440)).convert("RGB")
    store.publish(encode_image(gradient, "png"), "png", title="Passthrough")
    content = store.current()
    assert content is not None
    assert app.image_path(content) == f"/panel/app-images/{content.file_id}.jpg"
    with Image.open(store.app_image_path(content.file_id)) as img:
        assert img.size == (2560, 1440) and img.format == "JPEG"
        assert JpegImagePlugin.get_sampling(img) == 0  # 4:4:4

    inks = gradient.quantize(6)
    store.publish(encode_image(inks.convert("RGB"), "png"), "png", title="Dithered")
    content = store.current()
    assert content is not None
    assert app.image_path(content) == f"/panel/images/{content.file_name}"


@pytest.fixture(scope="module")
def server_ssl() -> ssl.SSLContext:
    ca = trustme.CA()
    ctx = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
    ca.issue_cert("panel.local").configure_cert(ctx)
    return ctx


async def test_the_server_installs_and_starts_the_app(
    tmp_path: Path, server_ssl: ssl.SSLContext
) -> None:
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        with pytest.raises(Exception, match="certyfikaty"):
            await service.app.install()
        service.app.store_package(b"PK\x03\x04signed", "2.0.0")
        await service.app.install()
        assert panel.received == [
            (CMD_CONTENT_DOWNLOAD, b"\x82http://127.0.0.1:8099/panel/app"),
            (CMD_CONTENT_DOWNLOAD, b"\x81\x01"),
        ]
        assert not service.app.active  # until it asks
        service.app.answer(AppHello(reason="start", build="2.0.0", charging=True))
        assert service.app.active and service.status.status.panel_app
    finally:
        await panel.stop()


async def test_the_server_starts_the_app_when_the_panel_does_not_run_it(
    tmp_path: Path, server_ssl: ssl.SSLContext
) -> None:
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        app = service.app
        now = _at("2026-10-28T21:00")
        await service.power.tick(now)
        assert panel.received == []  # no package to install
        app.store_package(b"PK\x03\x04signed", "2.0.0")
        await service.power.tick(now + timedelta(seconds=5))
        assert panel.received == []  # not again so soon
        await service.power.tick(now + timedelta(minutes=5))
        assert panel.received[-1] == (CMD_CONTENT_DOWNLOAD, b"\x81\x01")

        # It runs, on the charger, asking every 10 s ... then falls silent:
        # restarted a few times, then only now and then (most likely unplugged).
        panel.received.clear()
        app.answer(AppHello(reason="start", build="2.0.0", charging=True), now=now)
        await service.power.tick(now + timedelta(minutes=2))
        assert panel.received == []
        for minutes in (4, 5, 7, 9):
            await service.power.tick(now + timedelta(minutes=minutes))
        assert panel.received == START * 3
        for minutes in (10, 11, 13):
            await service.power.tick(now + timedelta(minutes=minutes))
        assert panel.received == START * 3 + INSTALL

        # The panel fell back to Mobile and fetched content.json: started again.
        panel.received.clear()
        app.left()
        assert not app.active
        await service.power.tick(now + timedelta(minutes=14))
        assert panel.received[-1] == (CMD_CONTENT_DOWNLOAD, b"\x81\x01")
    finally:
        await panel.stop()


def test_panel_routes(tmp_path: Path) -> None:
    from frame_server.web import create_app

    service = _service(tmp_path)
    app = create_app(service.settings)
    svc = app.state.service
    with TestClient(app, client=PANEL_CLIENT) as client:
        assert client.get("/panel/app/sssp_config.xml").status_code == 404
        author, distributor = _p12("Author"), _p12("Distributor")
        files = {"author": ("author.p12", author), "distributor": ("distributor.p12", distributor)}
        wrong = client.put("/api/device/app/certificates", files=files, data={"password": "no"})
        assert wrong.status_code == 400
        put = client.put(
            "/api/device/app/certificates", files=files, data={"password": PASSWORD + "\n"}
        )
        assert put.status_code == 200, put.text
        assert [c["role"] for c in put.json()["certificates"]] == ["author", "distributor"]
        assert put.json()["package"]["version"] == "2.0.0"
        config = client.get("/panel/app/sssp_config.xml").text
        assert "<ver>2.0.0</ver>" in config and "<widgetname>Frame</widgetname>" in config
        assert "<webtype>tizen</webtype>" in config
        wgt = client.get("/panel/app/Frame.wgt").content
        assert f"<size>{len(wgt)}</size>" in config
        with zipfile.ZipFile(io.BytesIO(wgt)) as z:
            assert 'version="2.0.0"' in z.read("config.xml").decode()
            assert b"http://127.0.0.1:8099" in z.read("config.js")
            # The VXT Player's metadata, copied (2.6r).
            assert "background.rendering.support" not in z.read("config.xml").decode()
        code = client.get("/panel/app/app.js")
        assert code.text.startswith("window.FRAME_CODE = ")

        answer = client.get("/panel/next", params={"reason": "start", "charging": "true"})
        assert answer.headers["access-control-allow-origin"] == "*"
        assert answer.json()["action"] == "stay"
        # The picture of the Mobile source at the panel's size; full colour as JPEG.
        gradient = Image.linear_gradient("L").resize((2560, 1440)).convert("RGB")
        svc.store.publish(encode_image(gradient, "png"), "png", title="Passthrough")
        answer = client.get("/panel/next", params={"reason": "poll", "charging": "true"})
        image = client.get(answer.json()["image"].removeprefix("http://127.0.0.1:8099"))
        assert image.status_code == 200
        with Image.open(io.BytesIO(image.content)) as img:
            assert img.size == (2560, 1440) and img.format == "JPEG"
        assert client.get("/panel/app-images/nothing.jpg").status_code == 404
        assert svc.app.active
        assert client.post("/panel/report", content='{"event": "shown"}').status_code == 200
        assert client.get("/api/device/app").json()["active"]

        # Fallen back to the Mobile source the panel fetches content.json:
        # it still gets the picture, and the server starts the app again.
        assert client.get("/panel/content.json").status_code == 200
        assert not svc.app.active

        # Asleep, the fetch is content pushed over MDC at a wake the app does
        # not run for (the source stays Custom): the app is left alone.
        client.get("/panel/next", params={"reason": "start", "charging": "true"})
        state = svc.app.state
        state.asleep = True
        svc.app._save(state)
        current = svc.store.current()
        assert current is not None
        earlier = client.get("/panel/content.json", params={"file": current.file_id})
        assert earlier.status_code == 200 and current.file_name in earlier.text
        assert svc.app.active and svc.app.state.asleep
        assert client.get("/panel/content.json", params={"file": "none"}).status_code == 404
        assert client.get("/panel/content.json", params={"file": "*"}).status_code == 404


def test_never_sleeps_for_less_than_five_minutes(tmp_path: Path) -> None:
    service = _service(tmp_path)
    service.player.save_settings(
        FrameSettings(change_times=["07:00", "19:00"], quiet_start="22:00")
    )
    _next_change(service, _at("2026-10-29T07:00"))
    # Quiet hours start in 4 minutes: an alarm that close could be lost.
    answer = service.app.answer(BATTERY, now=_at("2026-10-28T21:56"))
    assert answer.action == "wait" and answer.wait_s == 60
    assert not service.app.asleep()


async def test_a_silent_app_is_started_after_its_alarm(
    tmp_path: Path, server_ssl: ssl.SSLContext
) -> None:
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.player.save_settings(
            FrameSettings(change_times=["07:00", "19:00"], power_mode="economy", quiet_start=None)
        )
        _next_change(service, _at("2026-10-28T19:00"))
        service.app.answer(BATTERY, now=_at("2026-10-28T12:00"))  # Wi-Fi off until 19:00
        await service.power.tick(_at("2026-10-28T19:00:30"))
        assert panel.received == []  # still booting
        await service.power.tick(_at("2026-10-28T19:01:40"))
        assert panel.received == START
        await service.power.tick(_at("2026-10-28T19:16"))
        assert service.app.state.missed_wake == _at("2026-10-28T19:00").isoformat()
        # Not heard of since: pointed at the app and started every 5 minutes.
        service.app.store_package(b"PK\x03\x04signed", "2.0.0")
        await service.power.tick(_at("2026-10-28T19:21"))
        assert panel.received == START + INSTALL
        assert service.app.state.missed_wake == _at("2026-10-28T19:00").isoformat()
    finally:
        await panel.stop()


def _ms(text: str) -> int:
    return int(_at(text).timestamp() * 1000)


async def test_a_check_with_nothing_new_leaves_the_panel_asleep(
    tmp_path: Path, server_ssl: ssl.SSLContext
) -> None:
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.player.save_settings(
            FrameSettings(
                change_times=["07:00", "19:00"],
                power_mode="economy",
                check_every_hours=2,
                quiet_start=None,
            )
        )
        _next_change(service, _at("2026-10-28T19:00"))
        app = service.app
        content = service.store.current()
        assert content is not None
        hello = BATTERY.model_copy(update={"shown": content.file_id})
        answer = app.answer(hello, now=_at("2026-10-28T12:00"))
        # The Wi-Fi off: every check up to the change, set at once.
        assert answer.standby == "OFF"
        assert answer.wake_at == _at("2026-10-28T14:00").isoformat()
        assert answer.wakes_ms == [
            _ms("2026-10-28T16:00"),
            _ms("2026-10-28T18:00"),
            _ms("2026-10-28T19:00"),
        ]

        # Nothing new at 14:00: the app is not started, the cold-booted panel
        # goes back to sleep by itself and no wake is missed.
        await service.power.tick(_at("2026-10-28T14:01:10"))
        await service.power.tick(_at("2026-10-28T14:10"))
        assert panel.received == []
        assert app.state.missed_wake is None
        assert app.wakes_at(_at("2026-10-28T14:10")) == _at("2026-10-28T16:00")

        # A new picture while it sleeps: started at the next check.
        service.store.publish(b"png", "png", title="Słoneczniki")
        await service.power.tick(_at("2026-10-28T16:01:10"))
        assert panel.received == START
        new = service.store.current()
        assert new is not None
        app.report("shown", {"file_id": new.file_id})
        assert app.state.shown == new.file_id

        # Shown: 18:00 is left alone, the last alarm (19:00) never is.
        await service.power.tick(_at("2026-10-28T18:01:10"))
        assert panel.received == START
        await service.power.tick(_at("2026-10-28T19:01:10"))
        assert panel.received == START * 2
    finally:
        await panel.stop()


def test_an_alarm_ringing_minutes_early_is_no_button(tmp_path: Path) -> None:
    """The panel's clock ran 135 s fast (2026-12-20 13:57:45 for 14:00): the
    launcher's question is that alarm's, not the button's."""
    service = _service(tmp_path)
    service.player.save_settings(
        FrameSettings(
            change_times=["07:00", "19:00"],
            power_mode="economy",
            check_every_hours=2,
            quiet_start=None,
        )
    )
    _next_change(service, _at("2026-10-28T19:00"))
    app = service.app
    content = service.store.current()
    assert content is not None
    app.answer(BATTERY.model_copy(update={"shown": content.file_id}), now=_at("2026-10-28T12:00"))
    app.state.slept_at = _at("2026-10-28T12:00").isoformat()
    early = _at("2026-10-28T13:57:45")
    assert not app._button_wake(early)


async def test_an_alarm_of_an_older_plan_is_no_button(
    tmp_path: Path, server_ssl: ssl.SSLContext, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Alarms cannot be cancelled: the 20:00 check, out of the plan since the
    checks were turned off at 18:48, rang all the same (2026-12-20). It is
    no button, and the app is started at it so the panel does not cut its
    own loading screen short (with ``CHECK_REDRAWS``)."""
    monkeypatch.setattr(panel_app_module, "CHECK_REDRAWS", True)
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        settings = FrameSettings(
            change_times=["07:00", "19:00"],
            power_mode="economy",
            check_every_hours=2,
            quiet_start=None,
        )
        service.player.save_settings(settings)
        _next_change(service, _at("2026-10-28T19:00"))
        app = service.app
        content = service.store.current()
        assert content is not None
        hello = BATTERY.model_copy(update={"shown": content.file_id})
        app.answer(hello, now=_at("2026-10-28T12:00"))
        service.player.save_settings(settings.model_copy(update={"check_every_hours": 0}))
        _next_change(service, _at("2026-10-28T19:00"))
        app.answer(hello, now=_at("2026-10-28T14:30"))  # the button, the new plan
        assert app.state.wakes == [_at("2026-10-28T19:00").isoformat()]
        assert app.state.stray == [
            _at("2026-10-28T16:00").isoformat(),
            _at("2026-10-28T18:00").isoformat(),
        ]
        rung = _at("2026-10-28T15:59:10")
        assert not app._button_wake(rung)
        await app.launcher_up(rung)
        assert panel.received == START
    finally:
        await panel.stop()


def test_the_app_says_what_it_shows(tmp_path: Path) -> None:
    service = _service(tmp_path)
    app = service.app
    app.answer(AppHello(shown="abc", charging=True))
    assert app.state.shown == "abc"
    app.answer(AppHello(charging=True))  # an older app.js says nothing
    assert app.state.shown == "abc"
    app.answer(AppHello(shown="", charging=True))  # nothing on the screen
    assert app.state.shown is None


def test_the_frame_is_answered_while_another_thread_holds_the_library(
    tmp_path: Path,
) -> None:
    """The frame's question is answered on the event loop: it once waited
    78 s there for a write elsewhere to let go of the library, and with it
    every answer of the server (2026-11-09)."""
    service = _service(tmp_path)
    app = service.app
    app.answer(AppHello(shown="abc", charging=True))
    library = service.library
    held, release = threading.Event(), threading.Event()

    def hold() -> None:
        with library.batch():
            held.set()
            release.wait(10)

    holder = threading.Thread(target=hold)
    holder.start()
    try:
        assert held.wait(5)
        started = time.monotonic()
        app.answer(AppHello(shown="def", charging=True))
        assert time.monotonic() - started < 2
        assert app.state.shown == "def"
    finally:
        release.set()
        holder.join(10)
    library.write_kept()
    assert json.loads(library._kv_rows()[panel_app_module.APP_KEY])["shown"] == "def"


def test_hourly_checks_are_set_up_to_the_next_change_outside_quiet_hours(
    tmp_path: Path,
) -> None:
    service = _service(tmp_path)
    service.player.save_settings(
        FrameSettings(change_times=["07:00", "19:00"], power_mode="economy", check_every_hours=1)
    )
    app = service.app
    # By day: every full hour up to the 19:00 change.
    _next_change(service, _at("2026-10-28T19:00"))
    alarms = app.alarms(_at("2026-10-28T08:30"), _at("2026-10-28T09:00"))
    assert alarms == [_at(f"2026-10-28T{h:02d}:00") for h in range(9, 20)]
    # In the evening: 20:00 and 21:00, then quiet hours until the 07:00 change.
    _next_change(service, _at("2026-10-29T07:00"))
    alarms = app.alarms(_at("2026-10-28T19:30"), _at("2026-10-28T20:00"))
    assert alarms == [_at("2026-10-28T20:00"), _at("2026-10-28T21:00"), _at("2026-10-29T07:00")]


async def test_a_new_package_is_installed_by_a_reboot(
    tmp_path: Path, server_ssl: ssl.SSLContext
) -> None:
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        app = service.app
        app.store_package(b"PK\x03\x04signed", "2.0.1")
        now = _at("2026-10-28T21:00")
        hello = AppHello(reason="poll", build="2.0.0", charging=True)
        assert app.answer(hello, now=now).action == "reboot"
        # Installed, not started: the server starts it a minute later.
        await service.power.tick(now + timedelta(seconds=70))
        assert panel.received == START
        # Not again at once; again 10 min later while the older one asks
        # (the answer may not have reached it), at most three times, so a
        # package that does not install does not keep rebooting the panel.
        assert app.answer(hello, now=now + timedelta(minutes=2)).action == "stay"
        assert app.answer(hello, now=now + timedelta(minutes=11)).action == "reboot"
        assert app.answer(hello, now=now + timedelta(minutes=22)).action == "reboot"
        assert app.answer(hello, now=now + timedelta(minutes=40)).action == "stay"
        assert app.answer(hello, now=now + timedelta(hours=5)).action == "stay"
        new = AppHello(reason="start", build="2.0.1", charging=True)
        assert app.answer(new, now=now + timedelta(minutes=3)).action == "stay"
    finally:
        await panel.stop()


def test_wifi_reading_learns_the_home_network_and_warns_off_it() -> None:
    now = datetime(2026, 10, 28, 20, 0, tzinfo=UTC)
    host = "192.0.2.20"
    home = wifi_reading(
        {"level": 3, "ssid": "Frame_IoT", "ip": host, "frequency": 2437}, host, None, now
    )
    assert home is not None
    assert home.signal == pytest.approx(0.6) and home.level == 3 and home.frequency == 2437
    assert home.home_ssid == "Frame_IoT" and not home.wrong_network
    # After a power cut it joined the neighbour's SSID (E16).
    away = wifi_reading(
        {"signal": 0.8, "ssid": "Sasiad IoT", "ip": "198.51.100.20"}, host, home, now
    )
    assert away is not None and away.wrong_network
    assert away.home_ssid == "Frame_IoT" and away.expected_ip == host
    # Another SSID at the right address: reachable, so that is home now.
    other = wifi_reading({"signal": 0.5, "ssid": "Guest", "ip": host}, host, home, now)
    assert other is not None and other.wrong_network is False and other.home_ssid == "Guest"
    # Nothing read (no API, systeminfo silent): the last reading stays.
    assert wifi_reading({"error": "no answer"}, host, home, now) is None
    # A host name cannot be compared with the address.
    named = wifi_reading({"level": 9, "ssid": "X", "ip": "10.0.0.2"}, "frame.local", None, now)
    assert named is not None and named.signal == 1.0 and not named.wrong_network


def test_wifi_report_shows_in_the_status_until_the_panel_leaves_the_app(tmp_path: Path) -> None:
    from frame_server.web import create_app

    service = _service(tmp_path)
    app = create_app(service.settings)
    with TestClient(app, client=PANEL_CLIENT) as client:
        client.get("/panel/next", params={"reason": "start", "charging": "true"})
        report = {"event": "wifi", "via": "webapis", "level": 2, "ssid": "IoT", "ip": "127.0.0.1"}
        client.post("/panel/report", content=json.dumps(report))
        wifi = app.state.service.status.status.wifi
        assert wifi.ssid == "IoT" and wifi.level == 2 and not wifi.wrong_network
        client.post("/panel/report", content='{"event": "wifi", "ip": "10.1.1.1", "signal": 0.4}')
        assert app.state.service.status.status.wifi.wrong_network
        assert client.get("/panel/content.json").status_code == 200
        assert app.state.service.status.status.wifi is None


def test_the_package_is_built_here_and_the_certificates_watched(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from frame_server import panel_app
    from frame_server.panel_app import _next_version

    assert _next_version(None) == "2.0.0"
    assert _next_version("1.2.0") == "2.0.0"  # signed by hand on the Mac
    assert _next_version("2.0.7") == "2.0.8"
    assert _next_version("odd") == "2.0.0"

    service = _service(tmp_path)
    app = service.app
    assert app.ensure_package() is None  # no certificates yet
    view = app.store_certificates(_p12("Author", days=400), _p12("Distributor", days=30), b"secret")
    assert view.package is not None and view.package.version == "2.0.0"
    stored = tmp_path / "panel-app" / "certs"
    names = sorted(p.name for p in stored.iterdir())
    assert names == [".password", "author.p12", "distributor.p12"]
    assert all(p.stat().st_mode & 0o077 == 0 for p in stored.iterdir())
    # The distributor certificate expires within 60 days: the app warns.
    assert view.certificates_expire_at is not None
    assert service.status.status.certificates_expire_at == view.certificates_expire_at

    with zipfile.ZipFile(app.package_path()) as z:
        names = z.namelist()
        assert names[-2:] == ["author-signature.xml", "signature1.xml"]
        author = z.read("author-signature.xml").decode()
        assert "#role-author" in author and 'URI="config.xml"' in author
        assert 'URI="author-signature.xml"' in z.read("signature1.xml").decode()

    # Nothing changed: the same package. A new page: a new version.
    assert app.ensure_package() == app.package()
    index = tmp_path / "index.html"
    index.write_text("<html>new</html>")
    original = panel_app.APP_DIR
    monkeypatch.setattr(panel_app, "APP_DIR", tmp_path)
    for name in ("config.xml", "app.js"):
        (tmp_path / name).write_bytes((original / name).read_bytes())
    rebuilt = app.ensure_package()
    assert rebuilt is not None and rebuilt.version == "2.0.1"


def test_certificates_copied_in_by_hand_are_picked_up(tmp_path: Path) -> None:
    """Dropped into data/panel-app/certs (File Station), the password in a
    file with a name that does not hide: the next question builds the app."""
    service = _service(tmp_path)
    certs = tmp_path / "panel-app" / "certs"
    certs.mkdir(parents=True)
    (certs / "author.p12").write_bytes(_p12("Author"))
    (certs / "distributor.p12").write_bytes(_p12("Distributor"))
    (certs / "password.txt").write_text(PASSWORD + "\n")
    asyncio.run(service.app.ask(AppHello(reason="start", build="1.2.0", charging=True)))
    package = service.app.package()
    assert package is not None and package.version == "2.0.0"
    assert [c.role for c in service.app.view().certificates] == ["author", "distributor"]


def test_renewed_certificates_keep_the_author_key(tmp_path: Path) -> None:
    """Renewed in the Certificate Manager, the author certificate keeps its
    key: another key is refused (the panel would take the app for another
    one) unless asked for; an expired one never goes in."""
    from frame_server.web import create_app

    service = _service(tmp_path)
    app = create_app(service.settings)
    author = _p12("Author")
    with TestClient(app, client=PANEL_CLIENT) as client:

        def put(author: bytes, distributor: bytes, **extra: str) -> tuple[int, str]:
            files = {"author": ("a.p12", author), "distributor": ("d.p12", distributor)}
            reply = client.put(
                "/api/device/app/certificates", files=files, data={"password": PASSWORD, **extra}
            )
            return reply.status_code, reply.json().get("detail", "")

        assert put(author, _p12("Distributor"))[0] == 200
        assert put(author, _p12("Distributor"))[0] == 200  # renewed distributor
        status, detail = put(_p12("Other author"), _p12("Distributor"))
        assert status == 409 and "author.p12" in detail
        status, detail = put(author, _p12("Distributor", days=-1))
        assert status == 400 and "wygasł" in detail
        status, detail = put(b"not a p12", _p12("Distributor"))
        assert status == 400 and "hasło" in detail
        assert put(_p12("New author"), _p12("Distributor"), new_author="true")[0] == 200
        assert client.get("/api/device/app").json()["certificates"][0]["subject"] == "CN=New author"


def test_certificates_last_until_their_chain_ends(tmp_path: Path) -> None:
    """A Samsung intermediate bundled in the .p12 that ends before the leaf
    sets the date."""
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import rsa
    from cryptography.hazmat.primitives.serialization import pkcs12
    from cryptography.x509.oid import NameOID

    from frame_server.panel_package import Certificates

    now = datetime.now(UTC)

    def cert(name: str, issuer: str, key: rsa.RSAPrivateKey, signer: rsa.RSAPrivateKey, days: int):
        return (
            x509.CertificateBuilder()
            .subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, name)]))
            .issuer_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, issuer)]))
            .public_key(key.public_key())
            .serial_number(x509.random_serial_number())
            .not_valid_before(now - timedelta(days=1))
            .not_valid_after(now + timedelta(days=days))
            .sign(signer, hashes.SHA256())
        )

    ca_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    leaf_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    ca = cert("Partner CA", "Partner Root", ca_key, ca_key, 100)
    leaf = cert("TizenSDK", "Partner CA", leaf_key, ca_key, 365)
    encryption = serialization.BestAvailableEncryption(PASSWORD.encode())
    distributor = pkcs12.serialize_key_and_certificates(b"d", leaf_key, leaf, [ca], encryption)
    infos = Certificates(tmp_path).save(_p12("Author"), distributor, PASSWORD.encode())
    until = datetime.fromisoformat(infos[1].expires_at)
    assert infos[1].subject == "CN=TizenSDK"
    assert abs(until - (now + timedelta(days=100))) < timedelta(seconds=2)


def test_deep_sleep_for_hours_ends_at_its_time_or_with_the_button(tmp_path: Path) -> None:
    service = _service(tmp_path)
    service.player.save_settings(
        FrameSettings(
            change_times=["07:00", "19:00"],
            power_mode="economy",
            check_every_hours=4,
            quiet_start=None,
        )
    )
    app = service.app
    _next_change(service, _at("2026-10-28T19:00"))
    # Economy: alarms at 16:00 and 19:00 set; woken at 16:00, the 19:00 one
    # stays set on the panel.
    app.answer(BATTERY, now=_at("2026-10-28T12:00"))
    app.answer(BATTERY, now=_at("2026-10-28T16:01"))
    assert app.state.wakes[-1] == _at("2026-10-28T19:00").isoformat()

    # "Głęboki sen" for two days, asked while it is awake.
    app.request_rest(_at("2026-10-28T16:02"), _at("2026-10-30T16:02"))
    assert app.rest_pending()
    answer = app.answer(BATTERY, now=_at("2026-10-28T16:02:20"))
    assert answer.action == "sleep" and answer.standby == "OFF"
    assert answer.wake_ms == int(_at("2026-10-30T16:02").timestamp() * 1000)
    assert answer.wakes_ms == []
    assert app.deep_asleep() and not app.rest_pending()
    service.power.publish_status()
    status = service.status.status
    assert status.rest_until == _at("2026-10-30T16:02").isoformat() and not status.switched_off
    assert app.wakes_at() == _at("2026-10-30T16:02")

    # The 19:00 alarm set before still rings (alarms cannot be cancelled):
    # back to sleep, and no changes meanwhile.
    _next_change(service, _at("2026-10-28T19:00"))
    answer = app.answer(BATTERY, now=_at("2026-10-28T19:01:30"))
    assert answer.action == "sleep" and answer.standby == "OFF"
    assert answer.wake_ms == int(_at("2026-10-30T16:02").timestamp() * 1000)

    # The button the next day: the rest is over, the schedule is back.
    _next_change(service, _at("2026-10-29T19:00"))
    answer = app.answer(BATTERY, now=_at("2026-10-29T10:00"))
    assert app.state.rest_until is None
    assert answer.wake_at == _at("2026-10-29T12:00").isoformat()  # the next check

    # A rest that runs out: at its alarm it is over by itself.
    app.request_rest(_at("2026-10-29T10:00"), _at("2026-10-29T14:00"))
    app.answer(BATTERY, now=_at("2026-10-29T10:00:30"))
    answer = app.answer(BATTERY, now=_at("2026-10-29T13:59:50"))
    assert app.state.rest_until is None
    assert answer.wake_at == _at("2026-10-29T16:00").isoformat()


def test_a_panel_that_never_went_down_does_not_end_a_rest(tmp_path: Path) -> None:
    """The app asks again ("up") when it still runs minutes after
    goToSleep(): the panel did not go down, which is not the button."""
    service = _service(tmp_path)
    app = service.app
    now = _at("2026-10-28T12:00")
    _next_change(service, _at("2026-10-28T19:00"))
    app.request_rest(now, now + timedelta(hours=10))
    assert app.answer(BATTERY, now=now).action == "sleep"
    still_up = AppHello(reason="up", build="2.0.0", battery=80, charging=False)
    answer = app.answer(still_up, now=now + timedelta(minutes=7))
    assert answer.action == "sleep" and answer.standby == "OFF"
    assert app.state.rest_until is not None
    # The button later on: the rest is over.
    app.answer(BATTERY, now=now + timedelta(hours=1))
    assert app.state.rest_until is None


def test_switched_off_sleeps_without_an_alarm_even_on_the_charger(tmp_path: Path) -> None:
    service = _service(tmp_path)
    app = service.app
    now = _at("2026-10-28T12:00")
    _next_change(service, _at("2026-10-28T19:00"))
    app.answer(AppHello(charging=True), now=now)
    app.request_rest(now, None)
    answer = app.answer(AppHello(charging=True), now=now + timedelta(seconds=20))
    assert answer.action == "sleep" and answer.standby == "OFF"
    assert answer.wake_ms is None and answer.wake_at is None
    assert app.deep_asleep() and app.wakes_at() is None
    service.power.publish_status()
    assert service.status.status.switched_off

    # The launcher restarts the app as it goes to sleep: still off.
    answer = app.answer(AppHello(charging=True), now=now + timedelta(minutes=1))
    assert answer.action == "sleep" and answer.wake_ms is None
    # The button hours later: on again, and on the charger it stays awake.
    answer = app.answer(AppHello(charging=True), now=now + timedelta(hours=5))
    assert answer.action == "stay" and not app.state.off
    # "Obudź ramkę" / "Uśpij ramkę" also end a rest asked for.
    app.request_rest(now, None)
    app.request_sleep()
    assert not app.state.off


def test_rest_api_limits_the_hours(tmp_path: Path) -> None:
    from frame_server.web import create_app

    service = _service(tmp_path)
    app = create_app(service.settings)
    with TestClient(app) as client:
        assert client.post("/api/device/sleep", params={"hours": 73}).status_code == 422
        reply = client.post("/api/device/sleep", params={"hours": 24})
        assert reply.status_code == 200, reply.text
        assert reply.json()["until"] is not None and reply.json()["applies"] == "soon"
        reply = client.post("/api/device/sleep", params={"off": "true"})
        assert reply.json()["until"] is None
        assert app.state.service.app.state.off


async def test_a_resting_panel_is_looked_for_now_and_then(
    tmp_path: Path, server_ssl: ssl.SSLContext
) -> None:
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        app = service.app
        now = _at("2026-10-28T12:00")
        _next_change(service, _at("2026-10-28T19:00"))
        app.answer(BATTERY, now=now)
        app.request_rest(now, None)
        app.answer(BATTERY, now=now + timedelta(seconds=10))
        await service.power.tick(now + timedelta(minutes=2))
        assert panel.received == []  # just put to sleep
        # Answering MDC although nothing rang: the button. The app is started.
        await service.power.tick(now + timedelta(minutes=6))
        assert panel.received == START
        await service.power.tick(now + timedelta(minutes=6, seconds=30))
        assert panel.received == START  # not again so soon
    finally:
        await panel.stop()


async def test_the_button_is_looked_for_in_any_sleep_without_wifi(
    tmp_path: Path, server_ssl: ssl.SSLContext
) -> None:
    """After the button the launcher seldom starts the app: in the economy
    mode and asleep by itself without the Wi-Fi the server looks for the
    panel too, but not around an alarm (a check with nothing new is left
    alone)."""
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.player.save_settings(
            FrameSettings(
                change_times=["07:00", "19:00"],
                power_mode="economy",
                check_every_hours=2,
                quiet_start=None,
            )
        )
        _next_change(service, _at("2026-10-28T19:00"))
        app = service.app
        content = service.store.current()
        assert content is not None
        hello = BATTERY.model_copy(update={"shown": content.file_id})
        app.answer(hello, now=_at("2026-10-28T12:00"))
        await service.power.tick(_at("2026-10-28T12:03"))
        assert panel.received == []  # just put to sleep
        await service.power.tick(_at("2026-10-28T14:05"))
        assert panel.received == []  # the 14:00 check
        # Answering MDC although nothing rang: the button.
        await service.power.tick(_at("2026-10-28T15:00"))
        assert panel.received == START

        # Unplugged on the charger: asleep by itself, off the Wi-Fi.
        app.answer(AppHello(charging=True), now=_at("2026-10-28T15:01"))
        state = app.state
        state.asleep, state.standby, state.wifi_lost = True, False, True
        state.wakes, state.wake_at, state.slept_at = [], None, None
        app._save(state)
        panel.received.clear()
        await service.power.tick(_at("2026-10-28T15:30"))
        assert panel.received == START
    finally:
        await panel.stop()


async def test_spare_alarms_on_the_charger_wake_a_frame_unplugged(
    tmp_path: Path, server_ssl: ssl.SSLContext, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Mateusz, 2026-10-29: unplugged, the frame sleeps at once without the
    Wi-Fi. On the charger in the online mode the app keeps spare alarms, so
    it wakes by itself and the server starts the app, back to the usual
    sleep in the network. In the economy mode only the next change."""

    async def presence(host: str) -> bool | None:
        return False

    monkeypatch.setattr(status_module, "on_network", presence)
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.player.save_settings(
            FrameSettings(change_times=["07:00", "19:00"], quiet_start=None)
        )
        app = service.app
        service.status.status.power_source = "ac"
        now = _at("2026-10-29T10:12")
        answer = app.answer(AppHello(charging=True), now=now)
        assert answer.action == "stay"
        assert answer.wake_ms == _ms("2026-10-29T10:30")
        assert answer.wakes_ms == [_ms("2026-10-29T11:00")]
        # Less than five minutes before one: the next two.
        answer = app.answer(AppHello(charging=True), now=_at("2026-10-29T10:26"))
        assert answer.wake_ms == _ms("2026-10-29T11:00")
        assert len(app.state.spare) == 3

        # Unplugged at 10:27: silent, the panel does not answer, off the Wi-Fi.
        unplugged = _at("2026-10-29T10:27")
        app.heard_at = unplugged
        port = service.settings.device_port
        service.settings.device_port = 1  # nobody answers
        await service.power.tick(unplugged + timedelta(minutes=4))
        assert app.deep_asleep() and app.state.wifi_lost
        assert app.wakes_at(unplugged + timedelta(minutes=4)) == _at("2026-10-29T11:00")

        # 11:00: the spare alarm wakes it, the server starts the app.
        service.settings.device_port = port
        panel.received.clear()
        await service.power.tick(_at("2026-10-29T11:01:10"))
        assert panel.received == START

        # Economy: just the next change (2026-11-04: unplugged there with no
        # alarm, the frame slept until the button), never under 5 min ahead.
        service.player.save_settings(
            FrameSettings(
                change_times=["07:00", "19:00"],
                quiet_start=None,
                power_mode="economy",
                check_every_hours=0,
            )
        )
        service.status.status.power_source = "ac"
        noon = _at("2026-10-29T12:00")
        change = app.next_wake(noon).isoformat(timespec="seconds")
        answer = app.answer(AppHello(charging=True), now=noon)
        assert answer.action == "stay" and answer.wakes_ms == []
        assert answer.wake_ms == _ms(change) and app.state.spare[-1] == change
        soon = app.next_wake(noon) - timedelta(minutes=2)
        answer = app.answer(AppHello(charging=True), now=soon)
        assert answer.wake_ms is None or answer.wake_ms >= _ms(change) + 5 * 60000
    finally:
        await panel.stop()


async def test_a_waiting_picture_goes_out_with_the_progress_bar(tmp_path: Path) -> None:
    """Woken by the button, the app asks and gets the picture that waited
    for it: the iOS app follows its download and refresh."""
    service = _service(tmp_path)
    app = service.app
    old = service.store.current()
    assert old is not None
    service.store.publish(b"png", "png", title="Słoneczniki")
    service.power.mark_pending(True)
    answer = await app.ask(BATTERY.model_copy(update={"shown": old.file_id}))
    assert answer.title == "Słoneczniki" and not service.power.state.pending_push
    progress = service.progress.view()
    assert progress.active and progress.stage == "downloading" and progress.title == "Słoneczniki"
    app.report("shown", {"file_id": answer.file_id})
    await asyncio.sleep(0)
    assert service.progress.view().stage == "refreshing"


def test_battery_estimate_from_the_first_reading(tmp_path: Path) -> None:
    """Days left at once, from the costs others measured; the range narrows
    as readings on battery come in, and starts over after charging."""
    service = _service(tmp_path)
    status = service.status
    start = _at("2026-10-28T08:00")
    status.note_app(start, 90, False)
    service.power.publish_status()
    first = status.status.battery
    assert first is not None and first.days is not None and status.status.battery_days == first.days
    assert first.days_low is not None and first.days_high is not None
    assert first.days_low < first.days < first.days_high
    # A day in the network: asleep with standby on, a wake now and then.
    level = 90.0
    for hour in range(1, 25):
        at = start + timedelta(hours=hour)
        status.note_sleep(deep=False, now=at - timedelta(minutes=57))
        level -= 1.0
        status.note_app(at, int(level), False)
    service.power.publish_status()
    later = status.status.battery
    assert later is not None and later.days is not None
    assert later.days_low is not None and later.days_high is not None
    assert later.days_high / later.days_low < first.days_high / first.days_low
    assert later.readings > 10 and later.hours_measured > 20
    assert later.costs.learnt[0] > 0.5  # standby: measured now
    assert 10 < later.costs.standby_per_day < 30
    # On the charger: no days left, still a full battery's worth.
    status.note_app(start + timedelta(hours=25), 70, True)
    service.power.publish_status()
    charged = status.status.battery
    assert status.status.battery_days is None and status.status.battery_per_day is None
    assert charged is not None and charged.days is None and charged.full_days > 0


async def test_no_start_over_mdc_once_the_app_asked_or_sleeps(
    tmp_path: Path, server_ssl: ssl.SSLContext, monkeypatch: pytest.MonkeyPatch
) -> None:
    """2026-10-30: the server took the app for silent, and its start over MDC
    went out just as the app asked and was told to sleep. The panel went down
    halfway through the launcher's restart and the app never ran again. A
    question while the session opens, or a sleep answer moments ago, stops
    the start."""
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        _no_quiet_hours(service)
        app = service.app
        app.store_package(b"PK\x03\x04signed", "2.0.0")
        _next_change(service, datetime.now(UTC) + timedelta(hours=3))
        opened = service.panel.session

        def asking_meanwhile():  # type: ignore[no-untyped-def]
            hello = AppHello(reason="resume", build="2.0.0", battery=80, charging=False)
            assert app.answer(hello).action == "sleep"  # it asks, and goes to sleep
            return opened()

        monkeypatch.setattr(service.panel, "session", asking_meanwhile)
        assert await app._kick()
        assert panel.received == []
        monkeypatch.setattr(service.panel, "session", opened)
        assert not await app.start("did not ask after a wake")
        assert panel.received == []
        # Down for a while: started again.
        state = app.state
        state.slept_at = (datetime.now(UTC) - timedelta(minutes=4)).isoformat()
        app._save(state)
        assert await app.start("did not ask after a wake")
        assert panel.received == START
        app.report("sleep", {"why": "plan"})
        assert not await app.start("did not ask after a wake")
    finally:
        await panel.stop()


async def test_an_app_that_never_starts_is_installed_again(
    tmp_path: Path, server_ssl: ssl.SSLContext, monkeypatch: pytest.MonkeyPatch
) -> None:
    """2026-10-30: the panel acknowledged start after start over MDC and the
    app never asked (the launcher took it for running). After two starts
    without a question a new version is installed, which starts it afresh;
    a question in between resets the count."""
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        app = service.app
        app.store_package(b"PK\x03\x04signed", "2.0.0")
        built: list[str] = []

        def rebuild():  # type: ignore[no-untyped-def]
            info = app.store_package(b"PK\x03\x04again", "2.0.1")
            built.append(info.version)
            return info

        monkeypatch.setattr(app, "_rebuild_package", rebuild)
        await app.start("did not ask after a wake")
        app.answer(AppHello(reason="start", build="2.0.0", charging=True))  # it asked
        await app.start("did not ask after a wake")
        await app.start("did not ask after a wake")
        assert built == [] and panel.received == START * 3
        panel.received.clear()
        await app.start("did not ask after a wake")
        assert built == ["2.0.1"] and panel.received == INSTALL
        assert app.sssp_config() is not None and "<ver>2.0.1</ver>" in app.sssp_config()
        # Not again within half an hour: started as usual.
        panel.received.clear()
        await app.start("did not ask after a wake")
        await app.start("did not ask after a wake")
        await app.start("did not ask after a wake")
        assert built == ["2.0.1"] and panel.received == START * 3
    finally:
        await panel.stop()


def test_a_panel_that_answers_while_its_app_is_silent_says_so(tmp_path: Path) -> None:
    service = _service(tmp_path)
    app = service.app
    stay = AppHello(reason="wake", build="1.0.0", battery=90, charging=True)
    asked = datetime.now(UTC) - timedelta(minutes=51)
    app.answer(stay, now=asked)
    status = service.status.status
    assert status.power_state == "online"
    # Asked just now: nothing to say.
    assert app.silent_since(asked + timedelta(minutes=2)) is None
    # The panel answers MDC (power_state stays online), the app never asks again.
    now = datetime.now(UTC)
    assert app.silent_since(now) == asked
    service.power.publish_status()
    assert status.app_silent_since == asked.isoformat(timespec="seconds")
    # Asleep as far as the server can tell: not "silent".
    service.status.note_sleep(deep=False)
    assert app.silent_since(now) is None
    service.power.publish_status()
    assert status.app_silent_since is None


def test_unanswered_starts_space_out_on_battery(tmp_path: Path) -> None:
    """2026-10-30: a stuck app was started every few minutes all night, and
    every MDC session kept the panel up (97 % to 58 %). Past two unanswered
    starts on battery the next ones wait 5, 10, 20 ... minutes, at most an
    hour; on the charger they do not."""
    service = _service(tmp_path)
    app = service.app
    now = _at("2026-10-30T06:00")
    service.status.status.power_source = "battery"
    app._unanswered = 2
    app._kicked = now
    assert not app._backing_off(now)  # the reinstall is still to come
    app._unanswered = 3
    assert app._backing_off(now + timedelta(minutes=4))
    assert not app._backing_off(now + timedelta(minutes=5))
    app._unanswered = 5
    assert app._backing_off(now + timedelta(minutes=19))
    assert not app._backing_off(now + timedelta(minutes=20))
    app._unanswered = 20
    assert not app._backing_off(now + timedelta(hours=1))
    service.status.status.power_source = "ac"
    assert not app._backing_off(now + timedelta(minutes=1))
    app.answer(AppHello(reason="start", build="2.0.0", charging=True), now=now)
    assert app._unanswered == 0


async def test_a_panel_stuck_after_a_reinstall_is_put_into_deep_sleep(
    tmp_path: Path, server_ssl: ssl.SSLContext
) -> None:
    """2026-10-30: after the reinstall not even the launcher asked the server
    for hours, and MDC has no restart (0x11 02 NAK). Ten minutes on, the
    panel is put into deep sleep, which ends in a fresh boot at its alarm or
    the button."""
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        app = service.app
        app.answer(
            AppHello(reason="start", build="2.0.0", charging=False), now=_at("2026-10-30T00:24")
        )
        app._reinstall_pending = True
        app._reinstalled = datetime.now(UTC) - timedelta(minutes=5)
        now = datetime.now(UTC)
        assert not app._stuck_after_reinstall()
        app._reinstalled = datetime.now(UTC) - timedelta(minutes=11)
        panel.received.clear()
        await service.power.tick(now)
        assert panel.received == [(0xB5, b"\x00"), (0x11, b"\x00")]
        state = app.state
        assert state.asleep and not state.standby and state.wifi_lost
        assert app.deep_asleep()
        # Once: the next tick leaves it alone (just put to sleep).
        panel.received.clear()
        await service.power.tick(now + timedelta(seconds=5))
        assert panel.received == []
    finally:
        await panel.stop()


def test_content_json_from_another_computer_is_not_the_panel_leaving(tmp_path: Path) -> None:
    """2026-10-30: a Mac checking the server fetched content.json and the
    server took it for the panel leaving the app."""
    from frame_server.web import create_app

    service = _service(tmp_path)
    app = create_app(service.settings)
    svc = app.state.service
    gradient = Image.linear_gradient("L").resize((2560, 1440)).convert("RGB")
    svc.store.publish(encode_image(gradient, "png"), "png", title="Passthrough")
    svc.app.answer(AppHello(reason="start", build="2.0.0", charging=True))
    with TestClient(app) as client:  # its address is "testclient"
        assert client.get("/panel/content.json").status_code == 200
        assert svc.app.active
        svc.settings.device_host = "testclient"
        assert client.get("/panel/content.json").status_code == 200
        assert not svc.app.active


def test_a_sleep_without_its_report_shows_once_the_panel_is_down(tmp_path: Path) -> None:
    """2026-11-02: told to sleep, the app reports it just before goToSleep()
    and the status says "Czuwanie" at once. Should the report not come, the
    status no longer says "Online" until a look gives up on the panel: once
    it is down for sure, it sleeps as far as the app shows."""
    service = _service(tmp_path)
    _no_quiet_hours(service)
    app = service.app
    asked = datetime.now(UTC)
    _next_change(service, asked + timedelta(hours=3))
    hello = AppHello(reason="wake", build="1.0.0", battery=80, charging=False)
    assert app.answer(hello, now=asked).action == "sleep"
    status = service.status.status
    assert status.power_state == "online"
    # Still going down: it may answer for a while.
    app.note_down(asked + timedelta(minutes=1))
    assert status.power_state == "online"
    app.note_down(asked + timedelta(minutes=4))
    assert status.power_state == "standby"
    assert app.silent_since(asked + timedelta(minutes=10)) is None


def test_a_panel_found_up_after_its_sleep_stays_online(tmp_path: Path) -> None:
    """The button woke it and a look found it up (the app not started yet):
    "Online" from after the sleep is the truth."""
    service = _service(tmp_path)
    _no_quiet_hours(service)
    app = service.app
    asked = datetime.now(UTC)
    _next_change(service, asked + timedelta(hours=3))
    hello = AppHello(reason="wake", build="1.0.0", battery=80, charging=False)
    assert app.answer(hello, now=asked).action == "sleep"
    status = service.status.status
    status.last_seen = (asked + timedelta(minutes=8)).isoformat(timespec="seconds")
    app.note_down(asked + timedelta(minutes=10))
    assert status.power_state == "online"


def test_the_sleep_report_shows_at_once(tmp_path: Path) -> None:
    service = _service(tmp_path)
    _no_quiet_hours(service)
    app = service.app
    now = datetime.now(UTC)
    _next_change(service, now + timedelta(hours=3))
    hello = AppHello(reason="wake", build="1.0.0", battery=80, charging=False)
    assert app.answer(hello, now=now).action == "sleep"
    app.report("sleep", {"why": "plan"})
    service.power.publish_status()
    assert service.status.status.power_state == "standby"


def test_the_panels_clock_is_measured_at_every_question(tmp_path: Path) -> None:
    service = _service(tmp_path)
    now = datetime(2026, 11, 4, 1, 0, tzinfo=UTC)
    panel_ms = int(now.timestamp() * 1000) + 95_400  # 95 s ahead
    service.app.answer(AppHello(reason="start", charging=True, now=panel_ms), now)
    assert service.status.status.clock_offset_s == 95.4
    service.app.answer(AppHello(reason="poll", charging=True), now)  # an older app.js
    assert service.status.status.clock_offset_s == 95.4


def test_the_panels_mac_is_used_for_wake_on_lan(tmp_path: Path) -> None:
    service = _service(tmp_path)
    assert service.settings.device_mac is None
    report = {"via": "webapis", "level": 3, "ssid": "IoT", "ip": "127.0.0.1", "mac": "aabbccddeeff"}
    service.app.report("wifi", report)
    assert service.settings.device_mac == "AA:BB:CC:DD:EE:FF"
    assert service.status.status.wifi is not None
    assert service.status.status.wifi.mac == "AA:BB:CC:DD:EE:FF"
    # Kept over a restart; the frame's own Wi-Fi MAC always wins.
    again = _service(tmp_path)
    assert again.settings.device_mac == "AA:BB:CC:DD:EE:FF"
    again.settings.device_mac = "11:22:33:44:55:66"
    again.app.report("wifi", {**report, "mac": "AA:BB:CC:DD:EE:00"})
    assert again.settings.device_mac == "AA:BB:CC:DD:EE:00"


def test_a_screenshot_is_taken_only_when_asked_and_on_the_charger(tmp_path: Path) -> None:
    from frame_server.web import create_app

    service = _service(tmp_path)
    app = create_app(service.settings)
    with TestClient(app, client=PANEL_CLIENT) as client:
        svc = app.state.service
        first = client.get("/panel/next", params={"reason": "start", "charging": "true"})
        assert not first.json()["capture"]
        assert client.get("/api/debug/panel-capture.jpg").status_code == 404
        asked = client.post("/api/debug/panel-capture").json()
        assert asked == {"asked": True, "on_charger": True}
        poll = client.get("/panel/next", params={"reason": "poll", "charging": "true"})
        assert poll.json()["action"] == "stay" and poll.json()["capture"]
        again = client.get("/panel/next", params={"reason": "poll", "charging": "true"})
        assert not again.json()["capture"]  # once
        assert not client.post("/panel/capture", content=b"<html>").json()["saved"]
        jpeg = b"\xff\xd8\xff\xe0screenshot"
        assert client.post("/panel/capture", content=jpeg).json()["saved"]
        shot = client.get("/api/debug/panel-capture.jpg")
        assert shot.status_code == 200 and shot.content == jpeg
        # The same for the iOS app (Konfiguracja → Aplikacja ramki).
        view = client.get("/api/device/screenshot").json()
        assert view["taken_at"] and view["asked_at"] is None and view["on_charger"]
        asked = client.post("/api/device/screenshot").json()
        assert asked["asked_at"] and asked["asked_at"] >= view["taken_at"]
        assert client.get("/panel/next", params={"reason": "poll", "charging": "true"}).json()[
            "capture"
        ]
        time.sleep(1.1)  # a newer file time than the ask
        assert client.post("/panel/capture", content=jpeg + b"2").json()["saved"]
        view = client.get("/api/device/screenshot").json()
        assert view["asked_at"] is None and view["taken_at"] >= asked["asked_at"]
        assert client.get("/api/device/screenshot.jpg").content == jpeg + b"2"
        assert svc.app.capture_path.exists()
        # The probe is longer than the other reports and reaches the log whole.
        probe = {"event": "probe", "part": "methods", "methods": {"epaper": "x" * 9000}}
        assert client.post("/panel/report", content=json.dumps(probe)).status_code == 200


def test_a_screenshot_ordered_on_battery_is_taken_at_the_next_wake(tmp_path: Path) -> None:
    """Mateusz, 2026-11-05: "zamówienie" zrzutu przy kolejnym budzeniu. On
    battery the order waits for the next wake (over a restart of the
    server), the frame stays up for it, and sleeps once it is in; a try
    that brings nothing keeps it up ``CAPTURE_AWAKE`` at most, once a wake."""
    from frame_server.panel_app import CAPTURE_AWAKE

    service = _service(tmp_path)
    service.player.save_settings(
        FrameSettings(
            change_times=["07:00"], quiet_start=None, power_mode="economy", check_every_hours=1
        )
    )
    now = _at("2026-11-05T12:00")
    first = service.app.answer(BATTERY, now=now)
    assert first.action == "sleep" and not first.capture and first.wake_at
    view = service.app.ask_capture(now + timedelta(minutes=1))
    assert view.asked_at and not view.on_charger and view.wake_at == first.wake_at

    # A restart closes the library, which writes what keep_state kept;
    # without it the second service may read the folder before that writer
    # thread did, and see no screenshot ordered (CI, 2026-11-17).
    service.library.close()
    app = _service(tmp_path).app  # the server restarted
    wake = datetime.fromisoformat(first.wake_at)
    assert len(first.wakes_ms) > 1  # a check with nothing new, yet the app is started
    assert app._rung(wake) == wake
    answer = app.answer(BATTERY, now=wake)
    assert answer.action == "stay" and answer.capture
    later = app.answer(BATTERY, now=wake + timedelta(seconds=70))
    assert later.action == "stay" and not later.capture
    assert app.save_capture(b"\xff\xd8\xff\xe0screenshot")
    assert app.screenshot(wake).asked_at is None and app.state.capture_asked is None
    slept = app.answer(BATTERY, now=wake + timedelta(seconds=80))
    assert slept.action == "sleep" and not slept.capture

    # Nothing comes: up for CAPTURE_AWAKE, then asleep, and asked again
    # at the following wake only.
    time.sleep(0.01)
    app.ask_capture()  # now: newer than the screenshot's file time
    again = datetime.fromisoformat(slept.wake_at or "")
    assert app.answer(BATTERY, now=again).capture
    late = again + CAPTURE_AWAKE + timedelta(seconds=1)
    gone = app.answer(BATTERY, now=late)
    assert gone.action == "sleep" and not gone.capture
    next_wake = datetime.fromisoformat(gone.wake_at or "")
    assert app.answer(BATTERY, now=next_wake).capture


async def test_new_firmware_is_told(tmp_path: Path, server_ssl: ssl.SSLContext) -> None:
    firmware = {"now": b"S-RSEDWWC-1130.7"}

    def handler(command: int, data: bytes) -> tuple[bool, bytes]:
        if command == 0x1B:
            return True, bytes([0x73, 0x00, 0x01, 0x01, 80, 0x02, 0x00])
        if command == 0x0E:
            return True, firmware["now"]
        return True, b"\x01" if command == 0xB5 else b"X"

    panel = FakePanel(server_ssl, handler=handler)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        told: list[tuple[str, str]] = []
        service.status.on_firmware = lambda before, now: told.append((before, now))
        await service.status.refresh(force=True)
        assert service.status.status.firmware == "S-RSEDWWC-1130.7" and told == []
        firmware["now"] = b"S-RSEDWWC-1131.2"
        # A restart closes the library, which writes what keep_state kept;
        # without it the second service may read the folder before that
        # writer thread did, and see no firmware before.
        service.library.close()
        again = _service(tmp_path, panel.port)  # read once per run: a restart reads it again
        again.status.on_firmware = lambda before, now: told.append((before, now))
        await again.status.refresh(force=True)
        assert told == [("S-RSEDWWC-1130.7", "S-RSEDWWC-1131.2")]
    finally:
        await panel.stop()


async def test_the_frames_next_button_shows_the_next_work(tmp_path: Path) -> None:
    service = _service(tmp_path)
    asked: list[str] = []

    async def next_work(reason: str = "manual", **_: object) -> None:
        asked.append(reason)

    service.player.next = next_work  # type: ignore[method-assign]
    press = {"type": "keydown", "key": "ArrowRight", "key_code": 39}
    service.app.report("key", press)
    service.app.report("key", press)  # within BUTTON_EVERY: the same press
    service.app.report("key", {"type": "keydown", "key": "Enter", "key_code": 13})
    await asyncio.sleep(0)
    assert asked == ["button"]


def test_every_start_draws_the_picture_again(tmp_path: Path) -> None:
    """2026-11-05: Tizen's alarm started the app at checks with nothing
    new; its new page was white and, told nothing, it drew nothing."""
    service = _service(tmp_path)
    app = service.app
    now = datetime(2026, 11, 4, 9, 6, tzinfo=UTC)
    content = service.store.current()
    assert content is not None
    shown = content.file_id
    # Started by itself (the launcher, Tizen's alarm): a new, white page.
    answer = app.answer(AppHello(reason="start", charging=True, shown=shown), now)
    assert answer.redraw and answer.file_id == shown
    # Started by the server over MDC: the install screen drew over it.
    app._unanswered = 1
    answer = app.answer(AppHello(reason="start", charging=True, shown=shown), now)
    assert answer.redraw and answer.file_id == shown
    # Once: the next question is an ordinary one.
    answer = app.answer(AppHello(reason="poll", charging=True, shown=shown), now)
    assert not answer.redraw
    # A running app the server tried to start keeps its page.
    app._unanswered = 1
    answer = app.answer(AppHello(reason="poll", charging=True, shown=shown), now)
    assert not answer.redraw


def test_the_app_says_which_picture_it_remembers(tmp_path: Path) -> None:
    """2026-11-05: /panel/next dropped ``shown``, so after a start over MDC
    the app was never told to draw again and a cold-started frame stayed
    white (the launcher's screen had drawn over the picture)."""
    from frame_server.web import create_app

    service = _service(tmp_path)
    app = create_app(service.settings)
    svc = app.state.service
    content = svc.store.current()
    assert content is not None
    query = {"reason": "start", "build": "2.0.7", "charging": "true", "shown": content.file_id}
    with TestClient(app, client=PANEL_CLIENT) as client:
        svc.app._unanswered = 1  # started over MDC
        answer = client.get("/panel/next", params=query).json()
        assert answer["redraw"] is True and answer["file_id"] == content.file_id
        assert svc.app.state.shown == content.file_id
        answer = client.get("/panel/next", params=query | {"reason": "poll"}).json()
        assert answer["redraw"] is False


async def test_the_launchers_question_starts_the_app_at_once(
    tmp_path: Path, server_ssl: ssl.SSLContext, monkeypatch: pytest.MonkeyPatch
) -> None:
    """2026-11-05: after a cold boot the launcher fetches sssp_config.xml
    20-25 s after the Wi-Fi is back, before the alarm's time, and never
    starts the app itself. The server starts it then, not ``KICK_AFTER``
    after the alarm; at a check with nothing new the panel is put to sleep."""
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.app.empty_sleep_after = 0
        monkeypatch.setattr(panel_app_module, "EMPTY_SLEEP", True)
        monkeypatch.setattr(panel_app_module, "CHECK_REDRAWS", False)
        service.player.save_settings(
            FrameSettings(
                change_times=["07:00", "19:00"],
                power_mode="economy",
                check_every_hours=2,
                quiet_start=None,
            )
        )
        _next_change(service, _at("2026-10-28T19:00"))
        app = service.app
        content = service.store.current()
        assert content is not None
        shown = BATTERY.model_copy(update={"shown": content.file_id})
        app.answer(shown, now=_at("2026-10-28T12:00"))
        _refresh_on_last(app)

        # The 14:00 check, nothing new: the launcher's question starts nothing.
        await app.launcher_up(_at("2026-10-28T13:59:40"))
        assert (CMD_CONTENT_DOWNLOAD, b"\x81") not in panel.received
        panel.received.clear()

        # The 19:00 change: started 20 s before the alarm's time ...
        await app.launcher_up(_at("2026-10-28T18:59:40"))
        assert panel.received == START
        # ... and not again by the alarm's own start, nor by another look.
        await service.power.tick(_at("2026-10-28T19:01:00"))
        await app.launcher_up(_at("2026-10-28T19:00:10"))
        assert panel.received == START

        # It asks: a later look of the launcher (it checks at some sleeps)
        # starts nothing.
        app.answer(BATTERY, now=_at("2026-10-28T19:00:20"))
        panel.received.clear()
        await app.launcher_up(_at("2026-10-28T19:00:40"))
        assert panel.received == []
    finally:
        await panel.stop()


async def test_the_launchers_question_after_the_button_starts_the_app(
    tmp_path: Path, server_ssl: ssl.SSLContext
) -> None:
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.player.save_settings(
            FrameSettings(change_times=["07:00", "19:00"], power_mode="economy", quiet_start=None)
        )
        _next_change(service, _at("2026-10-28T19:00"))
        app = service.app
        content = service.store.current()
        assert content is not None
        shown = BATTERY.model_copy(update={"shown": content.file_id})
        app.answer(shown, now=_at("2026-10-28T12:00"))
        await app.launcher_up(_at("2026-10-28T15:00"))
        assert panel.received == START
        # The minute's look for the button does not start it again.
        await service.power.tick(_at("2026-10-28T15:00:30"))
        assert panel.received == START
    finally:
        await panel.stop()


def test_only_the_panels_launcher_counts(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    from frame_server.web import create_app

    service = _service(tmp_path)
    app = create_app(service.settings)
    svc = app.state.service
    svc.app.store_package(b"PK\x03\x04signed", "2.0.0")
    asked: list[bool] = []
    monkeypatch.setattr(svc.app, "launcher_asked", lambda: asked.append(True))
    with TestClient(app) as client:  # its address is "testclient"
        assert client.get("/panel/app/sssp_config.xml").status_code == 200
        assert asked == []
        svc.settings.device_host = "testclient"
        assert client.get("/panel/app/sssp_config.xml").status_code == 200
        assert asked == [True]


async def test_an_app_starting_itself_is_not_started_by_the_launchers_question(
    tmp_path: Path, server_ssl: ssl.SSLContext
) -> None:
    """Tizen's alarm starts the app at the last alarm of a sleep (PLAN 2.6j):
    the server leaves that one to it (``SELF_START_WAIT`` later if it stays
    silent), but a check with something new it starts at once."""
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.player.save_settings(
            FrameSettings(
                change_times=["07:00", "19:00"],
                power_mode="economy",
                check_every_hours=2,
                quiet_start=None,
            )
        )
        _next_change(service, _at("2026-10-28T19:00"))
        app = service.app
        content = service.store.current()
        assert content is not None
        shown = BATTERY.model_copy(update={"shown": content.file_id})
        answer = app.answer(shown, now=_at("2026-10-28T12:00"))
        assert answer.action == "sleep" and not app.state.self_start
        launch = {"ok": True, "cleared": True, "set": ["19:00:30"]}
        app.report("sleep", {"why": "plan", "launch": launch})
        assert app.state.self_start
        app._sleep_reported = _at("2026-10-28T12:00:30")  # reported on the test's clock

        # A picture sent before the 14:00 check: started at the launcher's question.
        service.power.mark_pending(True)
        await app.launcher_up(_at("2026-10-28T13:59:40"))
        assert panel.received == START
        service.power.mark_pending(False)
        panel.received.clear()
        app._kicked = None

        # The 19:00 change: Tizen's alarm starts it, the server waits ...
        app.self_start_wait = 0.2
        waiting = asyncio.create_task(app.launcher_up(_at("2026-10-28T18:59:40")))
        await asyncio.sleep(0.05)
        await app.launcher_up(_at("2026-10-28T18:59:44"))  # asked twice: one wait
        app.contacts += 1  # the app asked
        await waiting
        assert panel.received == []
        # ... and starts it itself when it stays silent, while the panel is
        # still up (2026-12-22: asked 4 min before the change, tried only a
        # minute after it, the panel asleep again).
        await app.launcher_up(_at("2026-10-28T18:55:46"))
        assert panel.received == START
        panel.received.clear()
        app._kicked = None
        # Long after a missed alarm it is the button: at once.
        app.self_start_wait = 60
        await asyncio.wait_for(app.launcher_up(_at("2026-10-28T20:20:00")), 20)
        assert panel.received == START
    finally:
        await panel.stop()


def test_a_failed_tizen_alarm_is_no_self_start(tmp_path: Path) -> None:
    app = _service(tmp_path).app
    app.report("sleep", {"launch": {"ok": True, "set": ["InvalidValuesError: past"]}})
    assert not app.state.self_start
    app.report("sleep", {"launch": {"ok": False, "error": "no tizen.alarm"}})
    assert not app.state.self_start


EMPTY_SLEEP = [(CMD_NETWORK_STANDBY, b"\x00"), (CMD_POWER, b"\x00")]


def _battery_panel(server_ssl: ssl.SSLContext, plugged: bool) -> FakePanel:
    def handler(command: int, data: bytes) -> tuple[bool, bytes]:
        if command == CMD_STATUS and data == bytes([SUB_BATTERY]):
            return True, bytes([SUB_BATTERY, 0, 0, 0, 80, 0, 0x02 if plugged else 0x00])
        return True, b""

    return FakePanel(server_ssl, handler=handler)


def _refresh_on_last(app: PanelApp) -> None:
    """The app's "sleep" report: Samsung's refresh rides on the last alarm."""
    last = datetime.fromisoformat(app.state.wakes[-1])
    app.report("sleep", {"refresh": None, "refreshFor": int(last.timestamp() * 1000)})
    app._sleep_reported = None  # reported now, the test's clock is in 2026-10


async def test_an_empty_check_sleeps_over_mdc_at_once(
    tmp_path: Path, server_ssl: ssl.SSLContext, monkeypatch: pytest.MonkeyPatch
) -> None:
    """2026-11-05: an economy check with nothing new kept the panel up ~5 min
    with the Wi-Fi on (~1% of the battery). The server puts it to sleep over
    MDC on the launcher's question; the next alarm showing up proves the
    alarms survive that, one that does not stops it for good."""
    panel = _battery_panel(server_ssl, plugged=False)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.app.empty_sleep_after = 0
        monkeypatch.setattr(panel_app_module, "EMPTY_SLEEP", True)
        monkeypatch.setattr(panel_app_module, "CHECK_REDRAWS", False)
        service.player.save_settings(
            FrameSettings(
                change_times=["07:00", "19:00"],
                power_mode="economy",
                check_every_hours=2,
                quiet_start=None,
            )
        )
        _next_change(service, _at("2026-10-28T19:00"))
        app = service.app
        content = service.store.current()
        assert content is not None
        shown = BATTERY.model_copy(update={"shown": content.file_id})
        assert app.answer(shown, now=_at("2026-10-28T12:00")).action == "sleep"
        assert app.state.empty_sleep == "untested"
        _refresh_on_last(app)

        await app.launcher_up(_at("2026-10-28T13:59:40"))
        assert panel.received[-2:] == EMPTY_SLEEP
        put = app.state.empty_sleep_at
        assert put is not None and datetime.fromisoformat(put) == _at("2026-10-28T14:00")
        assert app.state.asleep and not app.state.wifi_lost
        # The battery books it as up from a little before 14:00 to 13:59:40.
        slept = service.status.battery.activity.checks_slept
        assert [minutes for _, minutes in slept] == [pytest.approx(10 / 60, abs=0.01)]

        # A picture sent after the check waits for 16:00: 14:00 was not
        # missed (no "Ramka nie obudziła się", no nudges as for a lost app).
        service.store.current = lambda: replace(content, file_id="new")  # type: ignore[method-assign]
        await app.tick(_at("2026-10-28T14:30"))
        assert app.state.missed_wake is None and app._nudged is None
        del service.store.current

        # 16:00: up again at the next alarm, so the alarms survived.
        panel.received.clear()
        await app.launcher_up(_at("2026-10-28T15:59:50"))
        assert app.state.empty_sleep == "works"
        assert panel.received[-2:] == EMPTY_SLEEP  # and that check sleeps too

        # A launcher question long after an alarm is the button, not a check.
        panel.received.clear()
        app.state.empty_sleep_at = None
        await app.launcher_up(_at("2026-10-28T16:30:00"))
        assert (CMD_POWER, b"\x00") not in panel.received
    finally:
        await panel.stop()


async def test_an_alarm_lost_after_an_empty_checks_sleep_stops_it(
    tmp_path: Path, server_ssl: ssl.SSLContext, monkeypatch: pytest.MonkeyPatch
) -> None:
    panel = _battery_panel(server_ssl, plugged=False)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.app.empty_sleep_after = 0
        monkeypatch.setattr(panel_app_module, "EMPTY_SLEEP", True)
        monkeypatch.setattr(panel_app_module, "CHECK_REDRAWS", False)
        service.player.save_settings(
            FrameSettings(
                change_times=["07:00", "19:00"],
                power_mode="economy",
                check_every_hours=2,
                quiet_start=None,
            )
        )
        _next_change(service, _at("2026-10-28T19:00"))
        app = service.app
        content = service.store.current()
        assert content is not None
        app.answer(
            BATTERY.model_copy(update={"shown": content.file_id}), now=_at("2026-10-28T12:00")
        )
        _refresh_on_last(app)
        await app.launcher_up(_at("2026-10-28T13:59:40"))
        assert app.state.empty_sleep_at is not None

        # Nothing at 16:00: still waiting at 16:05, given up at 16:13.
        app._empty_sleep_missed(_at("2026-10-28T16:05"))
        assert app.state.empty_sleep == "untested"
        app._empty_sleep_missed(_at("2026-10-28T16:13"))
        assert app.state.empty_sleep == "failed" and app.state.wifi_lost
        assert app.state.empty_sleep_at is None
        assert service.status.battery.activity.checks_slept == []  # its own 5 min again

        # Never again: the next check's panel is left alone.
        app.state.wifi_lost = False
        panel.received.clear()
        await app.launcher_up(_at("2026-10-28T17:59:40"))
        assert (CMD_POWER, b"\x00") not in panel.received
    finally:
        await panel.stop()


async def test_an_empty_check_on_the_charger_stays_up(
    tmp_path: Path, server_ssl: ssl.SSLContext, monkeypatch: pytest.MonkeyPatch
) -> None:
    """The last reading said battery, the charger went in since: the panel
    stays up (read in the same MDC session)."""
    panel = _battery_panel(server_ssl, plugged=True)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.app.empty_sleep_after = 0
        monkeypatch.setattr(panel_app_module, "EMPTY_SLEEP", True)
        monkeypatch.setattr(panel_app_module, "CHECK_REDRAWS", False)
        service.player.save_settings(
            FrameSettings(
                change_times=["07:00", "19:00"],
                power_mode="economy",
                check_every_hours=2,
                quiet_start=None,
            )
        )
        _next_change(service, _at("2026-10-28T19:00"))
        app = service.app
        content = service.store.current()
        assert content is not None
        app.answer(
            BATTERY.model_copy(update={"shown": content.file_id}), now=_at("2026-10-28T12:00")
        )
        _refresh_on_last(app)
        await app.launcher_up(_at("2026-10-28T13:59:40"))
        assert (CMD_STATUS, bytes([SUB_BATTERY])) in panel.received
        assert (CMD_POWER, b"\x00") not in panel.received
        assert app.state.empty_sleep_at is None
    finally:
        await panel.stop()


@pytest.mark.parametrize("refresh_on", [None, "first", "failed"])
async def test_an_empty_check_with_a_refresh_is_left_alone(
    tmp_path: Path,
    server_ssl: ssl.SSLContext,
    refresh_on: str | None,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    """2026-11-05 21:00: put to sleep over MDC 16 s after the launcher's
    question, the panel lost its picture (flat yellow, a faint ghost): the
    app had moved Samsung's daily refresh to that very check. A check the
    refresh may ride on (an older app.js says nothing, the refresh is on it,
    setting it failed) is left alone."""
    panel = _battery_panel(server_ssl, plugged=False)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.app.empty_sleep_after = 0
        monkeypatch.setattr(panel_app_module, "CHECK_REDRAWS", False)
        service.player.save_settings(
            FrameSettings(
                change_times=["07:00", "19:00"],
                power_mode="economy",
                check_every_hours=2,
                quiet_start=None,
            )
        )
        _next_change(service, _at("2026-10-28T19:00"))
        app = service.app
        content = service.store.current()
        assert content is not None
        app.answer(
            BATTERY.model_copy(update={"shown": content.file_id}), now=_at("2026-10-28T12:00")
        )
        first = int(datetime.fromisoformat(app.state.wakes[0]).timestamp() * 1000)
        last = int(datetime.fromisoformat(app.state.wakes[-1]).timestamp() * 1000)
        if refresh_on == "first":
            app.report("sleep", {"refresh": {"ok": True}, "refreshFor": first})
        elif refresh_on == "failed":
            app.report("sleep", {"refresh": {"ok": False, "error": "x"}, "refreshFor": last})
        app._sleep_reported = None
        await app.launcher_up(_at("2026-10-28T13:59:40"))
        assert panel.received == []
        assert app.state.empty_sleep_at is None
    finally:
        await panel.stop()


@pytest.mark.parametrize(
    "settings",
    [
        # A change added during the sleep (2026-11-05: 22:10 added at 21:27).
        {"change_times": ["07:00", "15:00", "19:00"], "check_every_hours": 2},
        # Checks every hour instead of every two.
        {"change_times": ["07:00", "19:00"], "check_every_hours": 1},
    ],
)
async def test_a_plan_changed_during_the_sleep_starts_the_app_at_a_check(
    tmp_path: Path, server_ssl: ssl.SSLContext, settings: dict[str, object]
) -> None:
    """Only the app sets the panel's alarms, before it sleeps: at a check
    whose later alarms are not the plan now it is started to set new ones."""
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.player.save_settings(
            FrameSettings(
                change_times=["07:00", "19:00"],
                power_mode="economy",
                check_every_hours=2,
                quiet_start=None,
            )
        )
        _next_change(service, _at("2026-10-28T19:00"))
        app = service.app
        content = service.store.current()
        assert content is not None
        app.answer(
            BATTERY.model_copy(update={"shown": content.file_id}), now=_at("2026-10-28T12:00")
        )
        assert app.state.asleep

        service.player.save_settings(
            FrameSettings(power_mode="economy", quiet_start=None, **settings)  # type: ignore[arg-type]
        )
        _next_change(
            service, _at("2026-10-28T15:00" if "15:00" in str(settings) else "2026-10-28T19:00")
        )
        await app.launcher_up(_at("2026-10-28T13:59:40"))
        assert panel.received == START
    finally:
        await panel.stop()


@pytest.mark.parametrize(
    ("reason", "ahead", "early"),
    [
        ("wake", timedelta(seconds=90), True),
        ("start", timedelta(minutes=2, seconds=50), True),
        ("wake", timedelta(minutes=4), False),
        ("wake", timedelta(seconds=-10), False),  # due already: the scheduler's
        ("poll", timedelta(seconds=90), False),
    ],
)
async def test_woken_for_a_change_it_is_made_at_once(
    tmp_path: Path, reason: str, ahead: timedelta, early: bool
) -> None:
    """2026-11-06 01:00, camera: woken ~1.5 min before the change, the panel
    drew the old picture again, then the new one at the change's time. A
    start or wake that close to a change gets the change at once."""
    service = _service(tmp_path)
    now = datetime.now(UTC)
    _next_change(service, now + ahead)
    made: list[bool] = []

    async def next_early() -> None:
        made.append(True)

    service.player.next_early = next_early  # type: ignore[method-assign]
    await service.app._change_early(AppHello(reason=reason), now)
    assert made == ([True] if early else [])


async def test_the_economy_change_comes_at_a_wake_well_before_it(tmp_path: Path) -> None:
    """2026-11-15/16: the alarm for the 21:00 change rang at 20:49 (the
    panel's clock gained 11 min in a day's sleep); the panel slept again and
    the change came at a wake of its own. In the economy mode a wake up to
    15 min before a change gets it at once."""
    service = _service(tmp_path)
    service.player.save_settings(FrameSettings(change_times=["21:00"], power_mode="economy"))
    now = datetime.now(UTC)
    made: list[bool] = []

    async def next_early() -> None:
        made.append(True)

    service.player.next_early = next_early  # type: ignore[method-assign]
    _next_change(service, now + timedelta(minutes=11))
    await service.app._change_early(AppHello(reason="start"), now)
    assert made == [True]
    _next_change(service, now + timedelta(minutes=20))
    await service.app._change_early(AppHello(reason="start"), now)
    assert made == [True]


def test_a_waiting_picture_shown_just_before_a_change_takes_its_place(tmp_path: Path) -> None:
    """2026-11-16: a picture sent from the app in the morning waited for the
    economy wake; shown at 20:49 it was replaced by the 21:00 change 11 min
    later. It stays until the change after that one."""
    service = _service(tmp_path)
    service.player.save_settings(FrameSettings(change_times=["21:00"], power_mode="economy"))
    service.power.mark_pending(True)
    content = service.store.current()
    assert content is not None
    hello = BATTERY.model_copy(update={"reason": "start", "shown": "older"})
    service.app.answer(hello, now=_at("2026-11-16T20:49"))
    assert service.player.state.next_change_at == _at("2026-11-17T21:00").isoformat()

    # Shown by the button at noon it stays until this evening's change.
    service.power.mark_pending(True)
    service.app.answer(hello, now=_at("2026-11-17T12:00"))
    assert service.player.state.next_change_at == _at("2026-11-17T21:00").isoformat()


def test_alarms_are_set_later_by_what_the_panel_clock_gains(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """The panel's clock gained 654 s in a day's deep sleep (2026-11-16): an
    alarm set for 21:00 rang at 20:49. Each alarm of a sleep with the Wi-Fi
    off is set later by what the clock gains until then, 30 s early."""
    monkeypatch.setattr(panel_app_module, "CLOCK_GAIN", 0.0076)
    monkeypatch.setattr(panel_app_module, "ALARM_LEAD", timedelta(seconds=30))
    service = _service(tmp_path)
    service.player.save_settings(FrameSettings(change_times=["21:00"], power_mode="economy"))
    _next_change(service, _at("2026-11-17T21:00"))
    app = service.app
    content = service.store.current()
    assert content is not None
    hello = BATTERY.model_copy(update={"shown": content.file_id})
    now = _at("2026-11-16T21:02")
    answer = app.answer(hello, now=now)
    assert answer.action == "sleep" and answer.standby == "OFF"
    assert answer.wake_at == _at("2026-11-17T21:00").isoformat()
    due = _at("2026-11-17T21:00")
    gained = 0.0076 * (due - now).total_seconds()
    assert answer.wake_ms == int((due - timedelta(seconds=30 - gained)).timestamp() * 1000)
    assert 650 < gained < 660
    # The server keeps the alarm's own time: the wake is not "the button".
    assert app.state.wakes == [due.isoformat()]

    # Samsung's refresh on that alarm: its own time, as sent.
    app.report("sleep", {"refreshFor": answer.wake_ms, "refresh": None})
    assert app.state.refresh_for == due.isoformat()


def test_the_panel_clock_rate_is_learnt_from_the_app(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """The app sets the panel's clock right when it is 2 min off ("clock":
    before_s, after_s): the rate it gained at since it was last set counts
    for the next alarms; until the clock is 2 min off again they are made up
    for from that time."""
    monkeypatch.setattr(panel_app_module, "CLOCK_GAIN", 0.0076)
    service = _service(tmp_path)
    app = service.app
    first = _at("2026-11-15T20:52")
    app._note_clock({"ok": True, "value": None, "before_s": 400, "after_s": 0}, first)
    assert app.state.clock_set_at == first.isoformat()
    assert app.state.clock_gain is None  # nothing to count from
    second = first + timedelta(hours=24)
    app._note_clock({"ok": True, "value": None, "before_s": 691.2, "after_s": 0}, second)
    assert app.state.clock_gain == pytest.approx(0.008)
    third = second + timedelta(hours=24)
    app._note_clock({"ok": True, "value": None, "before_s": 604.8, "after_s": 1}, third)
    assert app.state.clock_gain == pytest.approx(0.0075)
    # Too short to count, or no rate at all (the panel set its clock right by
    # itself in between, 2026-12-17: 148 s in 87 h): kept.
    app._note_clock({"ok": True, "before_s": 200, "after_s": 0}, third + timedelta(hours=1))
    app._note_clock({"ok": True, "before_s": 99999, "after_s": 0}, third + timedelta(hours=9))
    app._note_clock({"ok": True, "before_s": 148, "after_s": 0}, third + timedelta(hours=96))
    assert app.state.clock_gain == pytest.approx(0.0075)

    # Set 1 h ago (gained 27 s, not set again): counted from then.
    state = app.state
    state.clock_set_at = second.isoformat()
    app._save(state)
    later = second + timedelta(hours=1)
    due = later + timedelta(hours=10)
    [ms] = app._on_panel([due], later)
    expected = due + timedelta(seconds=0.0075 * 11 * 3600)
    assert ms == int(expected.timestamp() * 1000)
    # Set a day ago: the app sets it right as it sleeps, counted from now.
    [ms] = app._on_panel([due], second + timedelta(hours=9, minutes=59))
    # A rate learnt from such readings before (0.61 %) is not gone by.
    assert panel_app_module._clock_gain(state.model_copy(update={"clock_gain": 0.0061})) == 0.0076
    sleep_at = second + timedelta(hours=9, minutes=59)
    expected = due + timedelta(seconds=0.0075 * (due - sleep_at).total_seconds())
    assert ms == int(expected.timestamp() * 1000)


async def test_samsungs_refresh_before_its_alarm_is_left_alone(
    tmp_path: Path, server_ssl: ssl.SSLContext, monkeypatch: pytest.MonkeyPatch
) -> None:
    """2026-11-17: the refresh rode on the 21:10:30 alarm (the panel's clock
    for 21:00), set at 20:52 by a clock set right: at 21:10 the same day it
    woke the panel, the server took it for the button, started the app and
    the picture was drawn again. That wake is left alone; the button later
    still starts the app."""
    monkeypatch.setattr(panel_app_module, "CLOCK_GAIN", 0.0076)
    monkeypatch.setattr(panel_app_module, "ALARM_LEAD", timedelta(seconds=30))
    panel = FakePanel(server_ssl)
    await panel.start()
    try:
        service = _service(tmp_path, panel.port)
        service.player.save_settings(
            FrameSettings(change_times=["21:00"], power_mode="economy", quiet_start=None)
        )
        _next_change(service, _at("2026-11-18T21:00"))
        app = service.app
        content = service.store.current()
        assert content is not None
        shown = BATTERY.model_copy(update={"shown": content.file_id})
        answer = app.answer(shown, now=_at("2026-11-17T20:52:39"))
        assert answer.action == "sleep" and answer.wake_ms is not None
        app.report("sleep", {"refreshFor": answer.wake_ms, "refresh": {"ok": True}})
        app._sleep_reported = None  # the report's own time is the wall clock
        assert app.state.refresh_for == _at("2026-11-18T21:00").isoformat()

        await app.launcher_up(_at("2026-11-17T21:10:16"))
        await service.power.tick(_at("2026-11-17T21:11:00"))
        assert panel.received == []

        await app.launcher_up(_at("2026-11-18T09:00"))
        assert panel.received == START
    finally:
        await panel.stop()


def _economy_app(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> tuple[PanelApp, AppHello]:
    """A change a day at 21:00, no checks, a panel clock that gains 0.76 %."""
    monkeypatch.setattr(panel_app_module, "CLOCK_GAIN", 0.0076)
    monkeypatch.setattr(panel_app_module, "ALARM_LEAD", timedelta(seconds=30))
    service = _service(tmp_path)
    service.player.save_settings(
        FrameSettings(
            change_times=["21:00"], power_mode="economy", check_every_hours=0, quiet_start=None
        )
    )
    content = service.store.current()
    assert content is not None
    return service.app, BATTERY.model_copy(update={"shown": content.file_id})


def _slept(app: PanelApp, answer: panel_app_module.NextAnswer, at: datetime) -> None:
    """The app went to sleep as told, its clock set right on the way."""
    app.report("sleep", {"refreshFor": answer.wake_ms, "refresh": {"ok": True}})
    app._note_clock({"ok": True, "before_s": 0, "after_s": 0}, at)


def test_the_frame_stays_up_past_an_old_alarm_of_the_same_change(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """2026-12-24: the alarm set at 01:10 for 21:00 (21:06:45 by the panel's
    clock) was still to ring after the button at 19:35 had set it anew
    (21:00:03); it woke the panel at 21:05 and the picture was drawn again.
    Now the app stays up past it, its next alarms set first."""
    app, hello = _economy_app(tmp_path, monkeypatch)
    change = _at("2026-12-24T21:00")
    _next_change(app.service, change)
    night = app.answer(hello, now=_at("2026-12-24T01:10:02"))
    assert night.action == "sleep"
    _slept(app, night, _at("2026-12-24T01:10:02"))
    button = hello.model_copy(update={"reason": "start"})
    evening = app.answer(button, now=_at("2026-12-24T19:35:48"))
    assert evening.action == "sleep"  # the old alarm is an hour and a half away
    _slept(app, evening, _at("2026-12-24T19:38:20"))
    assert night.wake_ms is not None and evening.wake_ms is not None
    assert night.wake_ms - evening.wake_ms > 5 * 60_000

    _next_change(app.service, change + timedelta(days=1))
    held = app.answer(button, now=_at("2026-12-24T21:00:44"))
    assert held.action == "stay"
    assert held.wake_ms is not None
    assert held.park_ms is not None  # the refresh out of the way meanwhile
    app._note_clock({"ok": True, "before_s": 0, "after_s": 0}, _at("2026-12-24T21:00:45"))
    poll = hello.model_copy(update={"reason": "poll"})
    again = app.answer(poll, now=_at("2026-12-24T21:06:00"))
    assert again.action == "stay" and again.wake_ms is None  # set already
    # The refresh moves to tomorrow's alarm, 21:10: up past that minute too.
    assert app.answer(poll, now=_at("2026-12-24T21:09:00")).action == "stay"
    done = app.answer(poll, now=_at("2026-12-24T21:12:00"))
    assert done.action == "sleep"
    assert done.wake_at == (change + timedelta(days=1)).isoformat()


def test_a_day_like_any_other_sets_one_alarm_and_does_not_hold_the_frame_up(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """One change a day and no button: the alarm that rang is no old alarm,
    the refresh stays where it was, and nothing is left to ring but the one
    alarm for the next change (as 2026-11-17 to 12-13)."""
    app, hello = _economy_app(tmp_path, monkeypatch)
    start = hello.model_copy(update={"reason": "start"})
    change = _at("2026-11-20T21:00")
    # The refresh rode on the same minute the day before.
    state = app.state
    state.refresh_ms = int((change + timedelta(seconds=625)).timestamp() * 1000)
    app._save(state)
    for day in range(4):
        _next_change(app.service, change + timedelta(days=day + 1))
        now = change + timedelta(days=day, seconds=20)
        answer = app.answer(start, now=now)
        assert answer.action == "sleep", day
        assert answer.wakes_ms == []
        assert app.state.set_ms == [answer.wake_ms]
        # The app sets its clock right and asks again before it sleeps.
        app._note_clock({"ok": True, "before_s": 655, "after_s": 0}, now + timedelta(seconds=26))
        again = app.answer(
            hello.model_copy(update={"reason": "poll"}), now=now + timedelta(seconds=150)
        )
        assert again.wake_ms == answer.wake_ms
        assert app.state.set_ms == [answer.wake_ms]
        _slept(app, again, now + timedelta(seconds=151))


def test_the_second_of_two_alarms_together_is_still_to_ring(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """2026-12-27: the change's own alarm and a spare one stood at 21:10 by a
    clock 11 min fast. The first woke the frame at 21:00, the clock was set
    right, and at 21:10 the frame woke again. The app stays up past it."""
    app, hello = _economy_app(tmp_path, monkeypatch)
    start = hello.model_copy(update={"reason": "start"})
    change = _at("2026-12-28T21:00")
    _next_change(app.service, change)
    slept = _at("2026-12-27T21:03:43")
    evening = app.answer(hello, now=slept)
    assert evening.action == "sleep" and evening.wake_ms is not None
    _slept(app, evening, slept)
    spare = evening.wake_ms + 15_000
    state = app.state
    state.set_ms = [evening.wake_ms, spare]
    app._save(state)

    _next_change(app.service, change + timedelta(days=1))
    held = app.answer(start, now=change + timedelta(seconds=61))
    assert held.action == "stay" and held.park_ms is not None
    assert evening.wake_ms not in app.state.set_ms and spare in app.state.set_ms
    app._note_clock({"ok": True, "before_s": 0, "after_s": 0}, change + timedelta(seconds=87))
    poll = hello.model_copy(update={"reason": "poll"})
    assert app.answer(poll, now=change + timedelta(minutes=9)).action == "stay"
    done = app.answer(poll, now=change + timedelta(minutes=13))
    assert done.action == "sleep"
    assert app.state.set_ms == [done.wake_ms]


def test_the_alarm_keeps_to_the_minute_of_samsungs_refresh(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """2026-12-26: the refresh stood at 21:08 and the alarm for the next day
    came out at 21:09:55, then 21:10:11 as the gain was learnt; the frame
    stayed up for the move and the screen was drawn again at 21:08. A move of
    a few seconds over the minute's edge moves nothing now."""
    app, hello = _economy_app(tmp_path, monkeypatch)
    change = _at("2026-12-27T21:00")
    _next_change(app.service, change + timedelta(days=1))
    now = change + timedelta(minutes=2, seconds=30)
    plain = app.answer(hello, now=now).wake_ms
    assert plain is not None
    minute = plain // 60_000 * 60_000
    for off in (-60_000, 60_000):
        state = app.state
        state.asleep, state.set_ms = False, []
        state.refresh_ms = minute + off - 86_400_000
        app._save(state)
        answer = app.answer(hello, now=now)
        assert answer.action == "sleep"
        assert answer.wake_ms is not None
        assert answer.wake_ms // 60_000 * 60_000 == minute + off
        assert abs(answer.wake_ms - plain) <= 60_000
    # Ten minutes on is another minute: up past it, as before.
    state = app.state
    state.asleep, state.set_ms = False, []
    state.refresh_ms = minute - 10 * 60_000
    app._save(state)
    assert app.answer(hello, now=now).action == "stay"
