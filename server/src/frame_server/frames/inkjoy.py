"""InkJoy's cloud: his account there, the frames on it, and a picture
handed to one of them.

An InkJoy frame asks nobody for a picture: its maker's cloud pushes one to
it (https://openapi.inkjoyframe.com). Every answer is ``{code, msg, data}``
with code 0 for done. The cloud keeps one login an account at a time, so
all its questions go one after another, and a token it no longer knows is
asked for anew once.

The account's e-mail and password are entered in the app (Konfiguracja),
checked by a login before they are kept, and the password is never sent
back nor logged.
"""

from __future__ import annotations

import logging
import re
import threading
from collections.abc import Callable
from dataclasses import dataclass
from datetime import datetime
from typing import TYPE_CHECKING, Any

import httpx

if TYPE_CHECKING:
    from ..library import Library

log = logging.getLogger(__name__)

BASE = "https://openapi.inkjoyframe.com"
STATE_KEY = "inkjoy_account"
#: The cloud's "operation too frequent, please try again in N seconds": a
#: frame takes some fifty pictures in a day and night, others have measured.
TOO_OFTEN = 10011
_AGAIN_IN = re.compile(r"again in (\d+) second", re.IGNORECASE)
#: What is waited where it does not say how long.
BUSY_FOR = 600
_TOKEN_GONE = ("token", "unauthor", "not logged", "expired")


class InkjoyError(Exception):
    """The cloud did not do it; the message is for him to read."""


class Refused(InkjoyError):
    """The account's e-mail and password are not accepted."""


class Unreachable(InkjoyError):
    """The cloud gave no answer that can be read."""


class Busy(InkjoyError):
    """Asked too often: again after ``seconds``."""

    def __init__(self, seconds: int) -> None:
        super().__init__("InkJoy przyjął już za dużo zmian. Serwer spróbuje ponownie później.")
        self.seconds = seconds


class _TokenGone(Exception):
    pass


@dataclass(frozen=True)
class Device:
    """A frame on the account, as the cloud last knew it."""

    id: str
    name: str
    width: int
    height: int
    status: str  # ONLINE | OFFLINE | SLEEPING | SHUTDOWN
    #: How it hangs: 0 upright, 90 and 270 lying, 180 upside down.
    orientation: int = 0
    battery: int | None = None
    charging: bool | None = None
    rssi: int | None = None
    firmware: str | None = None

    @property
    def online(self) -> bool:
        return self.status == "ONLINE"

    @property
    def reachable(self) -> bool:
        """Awake, or asleep by its Wi-Fi's hours: the cloud still has it."""
        return self.status not in ("OFFLINE", "SHUTDOWN")


@dataclass(frozen=True)
class Played:
    """How far the frame is with a picture it was sent."""

    status: str  # PROCESSING | SUCCESS | FAILED
    #: The panel has finished changing (older frames never say).
    shown: bool


def _whole(value: Any) -> int | None:
    try:
        return round(float(value))
    except (TypeError, ValueError):
        return None


def _device(raw: dict[str, Any]) -> Device | None:
    now = raw.get("currentStatus") or {}
    size = raw.get("resolution") or {}
    if not raw.get("deviceId"):
        return None
    charge = _whole(now.get("charge"))
    return Device(
        id=str(raw["deviceId"]),
        name=str(raw.get("deviceName") or "InkJoy"),
        width=_whole(size.get("width")) or 0,
        height=_whole(size.get("height")) or 0,
        status=str(raw.get("status") or "OFFLINE").upper(),
        orientation=(_whole(raw.get("orientation")) or 0) % 360,
        battery=_whole(now.get("battery")),
        charging=None if charge is None else charge == 1,
        rssi=_whole(now.get("wifiRssi")),
        firmware=str(now["version"])[:40] if now.get("version") else None,
    )


def _client() -> httpx.Client:
    return httpx.Client(base_url=BASE, timeout=60, headers={"User-Agent": "Frame"})


class Cloud:
    def __init__(self, library: Library, client: Callable[[], httpx.Client] = _client) -> None:
        self.library = library
        self.client = client
        self._lock = threading.Lock()  # one question at a time
        self._token: str | None = None
        #: The kept password was refused: not tried again until it is
        #: changed (the cloud locks an account out after a few).
        self._refused = False

    # -- the account ------------------------------------------------------------

    def _account(self) -> tuple[str, str] | None:
        kept = self.library.get_state(STATE_KEY)
        if not isinstance(kept, dict) or not kept.get("email") or not kept.get("password"):
            return None
        return str(kept["email"]), str(kept["password"])

    @property
    def email(self) -> str | None:
        account = self._account()
        return account[0] if account else None

    @property
    def refused(self) -> bool:
        return self._refused

    def sign_in(self, email: str, password: str) -> None:
        """The account kept once the cloud has let it in."""
        with self._lock:
            token = self._login(email, password)
            self.library.set_state(STATE_KEY, {"email": email, "password": password})
            self._token, self._refused = token, False

    def sign_out(self) -> None:
        with self._lock:
            self.library.set_state(STATE_KEY, None)
            self._token, self._refused = None, False

    def _login(self, email: str, password: str) -> str:
        with self._http() as http:
            resp = self._send(
                http, "POST", "/api/v1/auth/login", json={"email": email, "password": password}
            )
        if resp.status_code == 429:
            raise Busy(_whole(resp.headers.get("Retry-After")) or BUSY_FOR)
        if resp.status_code >= 500:
            raise Unreachable(f"InkJoy nie odpowiada (błąd {resp.status_code}).")
        try:
            token = self._data(resp).get("token")
        except (InkjoyError, _TokenGone, AttributeError) as err:
            if isinstance(err, Busy | Unreachable):
                raise
            token = None
        if not token:
            raise Refused("InkJoy nie przyjął tego adresu e-mail i hasła.")
        return str(token)

    # -- asking -------------------------------------------------------------------

    def _http(self) -> httpx.Client:
        return self.client()

    @staticmethod
    def _send(http: httpx.Client, method: str, path: str, **what: Any) -> httpx.Response:
        try:
            return http.request(method, path, **what)
        except httpx.HTTPError as err:
            raise Unreachable("Serwer nie może połączyć się z InkJoy.") from err

    @staticmethod
    def _data(resp: httpx.Response) -> Any:
        if resp.status_code in (401, 403):
            raise _TokenGone
        try:
            body = resp.json()
            code, said = body["code"], str(body.get("msg") or "")
        except (ValueError, KeyError, TypeError, AttributeError) as err:
            raise Unreachable(f"InkJoy nie odpowiada (błąd {resp.status_code}).") from err
        if code == 0:
            return body.get("data")
        if code == TOO_OFTEN or resp.status_code == 429:
            wait = _AGAIN_IN.search(said)
            raise Busy(int(wait.group(1)) if wait else BUSY_FOR)
        if any(word in said.lower() for word in _TOKEN_GONE):
            raise _TokenGone
        raise InkjoyError(f"InkJoy odmówił: {said[:200]} ({code})")

    def _ask(self, method: str, path: str, **what: Any) -> Any:
        with self._lock:
            account = self._account()
            if account is None:
                raise Refused("Nie podano konta InkJoy.")
            if self._refused:
                raise Refused("InkJoy nie przyjmuje zapisanego hasła.")
            for last in (False, True):
                if self._token is None:
                    try:
                        self._token = self._login(*account)
                    except Refused:
                        self._refused = True
                        raise
                headers = {"Authorization": f"Bearer {self._token}"}
                with self._http() as http:
                    resp = self._send(http, method, path, headers=headers, **what)
                try:
                    return self._data(resp)
                except _TokenGone:
                    self._token = None
                    if last:
                        raise Unreachable("InkJoy nie uznaje logowania serwera.") from None
            raise AssertionError("unreachable")  # pragma: no cover

    def devices(self) -> list[Device]:
        found = (_device(raw) for raw in self._ask("GET", "/api/v1/devices") or [])
        return [device for device in found if device is not None]

    def publish(self, device_id: str, picture: bytes, timezone: str) -> str:
        """``picture`` (a PNG of the panel's own size) sent to the frame;
        the number the cloud follows it by."""
        number = self._ask(
            "POST",
            f"/api/v1/devices/{device_id}/publish",
            files={"file": ("picture.png", picture, "image/png")},
            data={"timezone": timezone},
        )
        if number is None:
            raise Unreachable("InkJoy nie potwierdził przyjęcia obrazu.")
        return str(number)

    def sent_since(self, device_id: str, since: datetime) -> str | None:
        """The number of the last picture handed over for the frame by
        hand (as ours are) since then."""
        data = self._ask(
            "POST",
            f"/api/v1/devices/{device_id}/publish/history/list",
            json={"pageNo": 1, "pageSize": 20, "fromTime": since.isoformat(timespec="seconds")},
        )
        for sent in (data or {}).get("list") or []:  # the newest first
            if sent.get("sourceType") == "MANUAL" and sent.get("msgId"):
                return str(sent["msgId"])
        return None

    def played(self, device_id: str, number: str) -> Played:
        data = self._ask("GET", f"/api/v1/devices/playCheck/{device_id}/{number}") or {}
        return Played(
            status=str(data.get("status") or "PROCESSING").upper(),
            shown=str(data.get("displayStatus") or "").upper() == "END",
        )
