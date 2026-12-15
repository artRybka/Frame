"""Google's image model (the Interactions API), asked for a picture: the
one client of everything here that has a picture made (the study sheets of
``ai.drawn``; whatever else asks goes through :class:`Painter` too, so that
there is one key, one count of what was spent and one month's limit). Its
embedding model too (:meth:`Painter.embed`): the looks of works,
``library.looks``.

The key is the owner's, given in the app (Konfiguracja; never the
environment's). What an answer cost is counted from its own ``usage`` into
the image model's own month's spending (:data:`SPEND_KEY`; apart from
Claude's, Mateusz 2026-11-12 23:20: "Dla Gemini trzeba dać osobny segment
w Konfiguracja (tak jak Claude) i tam ustawić osobno limit"), under the
kind its asker names, and nothing is asked once its own day's limit
(``AiConfig.gemini_daily_limit_usd``, Mateusz 2026-12-09) is reached.
"""

from __future__ import annotations

import base64
import io
import json
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from typing import TYPE_CHECKING, Any

import httpx
from PIL import Image

from .client import AiUnavailable, Spending

if TYPE_CHECKING:
    from .client import Claude
    from .config import AiConfigStore

MODEL = "gemini-nano-banana-2.1"
#: Google's cheapest image model (Nano Banana 2 Lite): its picture costs as
#: much as :data:`MODEL`'s, what goes in and its words a fifth. Good enough
#: for a simple change of a finished picture (a sheet's spill), not for
#: redrawing a work (trial of 2026-11-13: the study looks like an
#: illustration, the pencil marks wander).
LITE = "gemini-3.1-flash-lite-image"
#: Google's dearer image model (Nano Banana Pro): a picture some 2.3 times
#: :data:`MODEL`'s price, nearer the picture it is given and taking works
#: :data:`MODEL` refuses (de Chirico trial, 2026-11-12). The restorer's
#: second line (Mateusz 2026-11-16: "gdy pierwsze 2 zawiodą odpalajmy pro").
PRO = "gemini-3-pro-image"
#: Google's newest image model (Nano Banana 3, 2026-12-08), at
#: :data:`MODEL`'s price: the restorer's second try. On four museum works
#: brought down to 560 px it kept their colours and places nearer the
#: museum's own large photographs than 2.1 and drew the Vermeer and the
#: Rembrandt 2.1 refused (``image_recitation``); on a van Gogh of 415 px its
#: detail came out as beads where 2.1 painted strokes. Its studies for a
#: sheet stay too near the painting, so the sheet keeps :data:`MODEL`.
RESTORE = "gemini-nano-banana-3"
#: The text model that looks at a picture and says how it is made
#: ("Namaluj": the manner of the work a photo is painted after).
TEXT = "gemini-3.8-flash"
URL = "https://generativelanguage.googleapis.com/v1beta/interactions"
MODELS_URL = "https://generativelanguage.googleapis.com/v1beta/models"
REVISION = "2026-05-20"


#: Google's Batch: questions in the request itself (generateContent's
#: shape), answered within a day at half the price.
def batch_url(model: str = MODEL) -> str:
    return f"{MODELS_URL}/{model}:batchGenerateContent"


BATCH_URL = batch_url()
BATCHES_URL = "https://generativelanguage.googleapis.com/v1beta"
#: A batch's questions in the request may weigh this much at most (Google:
#: 20 MB).
BATCH_BYTES = 19_000_000
#: The Batch's price, a share of the one asked at once.
BATCH_SHARE = 0.5
#: USD per million tokens: what goes in, text and thinking out, picture out
#: (ai.google.dev/pricing, 2026-11-12). A picture at 1K is 1120 tokens.
PRICES = {
    MODEL: (1.50, 7.50, 30.0),
    RESTORE: (1.50, 7.50, 30.0),
    LITE: (0.25, 1.50, 30.0),
    PRO: (2.00, 12.0, 120.0),
    "gemini-3.1-flash-lite": (0.25, 1.50, 0.0),
    # 0.75 / 3.75 until 2026-12-31, then this (secondary sources, 2026-12-15).
    TEXT: (1.50, 7.50, 0.0),
}
PRICE = PRICES[MODEL]
#: Google's words for a question it will not take at all (the picture or
#: the words): nothing is drawn and nothing is paid, so asking again costs
#: nothing, and now and then the same question goes through (a nude:
#: Degas's "Retiring" about one time in four, 2026-11-13).
BLOCKED = ("prohibited_content", "image_prohibited_content", "image_safety", "safety", "blocklist")


def blocked(code: str) -> bool:
    """Whether Google's ``code`` is one of :data:`BLOCKED`."""
    return code.lower() in BLOCKED


PATIENCE = 300.0
#: Answers worth asking for again: the service is busy or broke off.
AGAIN = (429, 500, 502, 503, 504)
TRIES = 3


class GeminiRejected(AiUnavailable):
    """Google does not accept the key."""


class NoCredit(AiUnavailable):
    """The key's prepaid credit is used up (HTTP 402)."""


class TooHeavy(ValueError):
    """A batch's questions weigh more than Google takes in one request
    (:data:`BATCH_BYTES`): fewer at a time."""


class NotDrawn(Exception):
    """The model gave no picture, or one that cannot be used. ``code``:
    Google's own word for why, when it gave one (``image_recitation``: it
    will not redraw a work it takes for a protected one). ``usd``: what
    Google billed for the answer all the same (what went in, its thinking,
    a picture that cannot be read), 0 when it said nothing of it."""

    def __init__(self, message: str, code: str = "", usd: float = 0.0) -> None:
        super().__init__(message)
        self.code = code
        self.usd = usd


class Busy(NotDrawn):
    """Google stayed busy (429, 5xx) through every try: ask again later."""


@dataclass(frozen=True)
class Ask:
    """One question of a batch (:meth:`Painter.batch`): the name its answer
    comes back under, and what :meth:`Painter.paint` takes."""

    name: str
    prompt: str
    pictures: Sequence[Image.Image]
    size: str = "1K"
    #: How much the model thinks first ("minimal", "medium", "high"; None:
    #: its own default), as :meth:`Painter.paint` takes it.
    think: str | None = None


def _code(answer: httpx.Response) -> str:
    """Google's word for an error: the first that is one among its fields."""
    try:
        error = answer.json().get("error")
    except ValueError:
        return ""
    if not isinstance(error, dict):
        return ""
    words = (error.get(name) for name in ("code", "status", "reason"))
    return next((w for w in words if isinstance(w, str) and not w.isdigit()), "")


def cost(usage: dict[str, Any], model: str = MODEL) -> float:
    """What an answer of ``model`` cost, by its own count of tokens."""
    into, text, picture = PRICES.get(model, PRICE)
    pictured = sum(
        part.get("tokens", 0)
        for part in usage.get("output_tokens_by_modality") or []
        if str(part.get("modality", "")).lower() == "image"
    )
    said = max(usage.get("total_output_tokens", 0) - pictured, 0)
    said += usage.get("total_thought_tokens", 0)
    spent = usage.get("total_input_tokens", 0) * into + said * text + pictured * picture
    return round(spent / 1e6, 4)


def batch_cost(usage: dict[str, Any], model: str = MODEL) -> float:
    """What a batch's answer of ``model`` cost (generateContent's
    ``usageMetadata``), at the Batch's price."""
    into, text, picture = PRICES.get(model, PRICE)
    pictured = sum(
        part.get("tokenCount", 0)
        for part in usage.get("candidatesTokensDetails") or []
        if str(part.get("modality", "")).lower() == "image"
    )
    said = max(usage.get("candidatesTokenCount", 0) - pictured, 0)
    said += usage.get("thoughtsTokenCount", 0)
    spent = usage.get("promptTokenCount", 0) * into + said * text + pictured * picture
    return round(spent * BATCH_SHARE / 1e6, 4)


def _jpeg(img: Image.Image) -> str:
    out = io.BytesIO()
    img.convert("RGB").save(out, "JPEG", quality=92)
    return base64.b64encode(out.getvalue()).decode()


def _request(ask: Ask) -> dict[str, Any]:
    """One question as generateContent takes it."""
    parts: list[dict[str, Any]] = [{"text": ask.prompt}]
    parts += [{"inline_data": {"mime_type": "image/jpeg", "data": _jpeg(p)}} for p in ask.pictures]
    config: dict[str, Any] = {
        "responseModalities": ["IMAGE"],
        "imageConfig": {"imageSize": ask.size},
    }
    if ask.think:
        config["thinkingConfig"] = {"thinkingLevel": ask.think}
    return {"contents": [{"role": "user", "parts": parts}], "generation_config": config}


def _state(raw: dict[str, Any]) -> str:
    """A batch's state, the last word of Google's ("BATCH_STATE_SUCCEEDED"
    or "JOB_STATE_SUCCEEDED": "SUCCEEDED")."""
    meta = raw.get("metadata") if isinstance(raw.get("metadata"), dict) else raw
    state = str((meta or {}).get("state") or "")
    return state.rsplit("_", 1)[-1] if state else ""


def _answers(node: Any) -> list[dict[str, Any]]:
    """A finished batch's answers, wherever Google put them (``response``
    or ``metadata.output``, under ``inlinedResponses`` once or twice)."""
    if isinstance(node, dict):
        inlined = node.get("inlinedResponses")
        if inlined is None:  # the embedding model's batch
            inlined = node.get("inlinedEmbedContentResponses")
        if isinstance(inlined, list):
            return [a for a in inlined if isinstance(a, dict)]
        if isinstance(inlined, dict):
            return _answers(inlined)
        for key in ("response", "output", "metadata", "dest"):
            found = _answers(node.get(key))
            if found:
                return found
    return []


def _drawn(answer: dict[str, Any], model: str = MODEL) -> tuple[Image.Image, float] | NotDrawn:
    """One answer of a batch: its picture and cost, or why there is none."""
    error = answer.get("error")
    if isinstance(error, dict):
        words = (error.get(name) for name in ("status", "reason", "code"))
        code = next((w for w in words if isinstance(w, str) and not w.isdigit()), "")
        if "prohibited content" in str(error.get("message") or "").lower():
            code = "prohibited_content"
        return NotDrawn(f"Google: {str(error.get('message') or error)[:300]}", code)
    response = answer.get("response") or {}
    usd = batch_cost(response.get("usageMetadata") or {}, model)
    for candidate in response.get("candidates") or []:
        for part in (candidate.get("content") or {}).get("parts") or []:
            data = (part.get("inlineData") or part.get("inline_data") or {}).get("data")
            if isinstance(data, str):
                try:
                    img = Image.open(io.BytesIO(base64.b64decode(data)))
                    img.load()
                except (OSError, ValueError) as err:
                    return NotDrawn(f"Google's picture cannot be read: {err}", usd=usd)
                return img.convert("RGB"), usd
    reasons = [str(c.get("finishReason") or "") for c in response.get("candidates") or []]
    held = (response.get("promptFeedback") or {}).get("blockReason")
    code = next((r for r in [*reasons, str(held or "")] if r and r != "STOP"), "")
    return NotDrawn("Google's answer has no picture", code.lower(), usd)


def _block(img: Image.Image) -> dict[str, Any]:
    out = io.BytesIO()
    img.convert("RGB").save(out, "JPEG", quality=92)
    data = base64.b64encode(out.getvalue()).decode()
    return {"type": "image", "mime_type": "image/jpeg", "data": data}


def _pictures(node: Any, found: list[str]) -> None:
    if isinstance(node, dict):
        if node.get("type") == "image" and isinstance(node.get("data"), str):
            found.append(node["data"])
        for value in node.values():
            _pictures(value, found)
    elif isinstance(node, list):
        for value in node:
            _pictures(value, found)


def _texts(node: Any, found: list[str]) -> None:
    if isinstance(node, dict):
        if node.get("type") == "text" and isinstance(node.get("text"), str):
            found.append(node["text"])
        for value in node.values():
            _texts(value, found)
    elif isinstance(node, list):
        for value in node:
            _texts(value, found)


#: Where what the image model's answers cost is kept (state), by month and kind.
SPEND_KEY = "gemini_spend"


class Painter:
    """Asks Google's image model and counts what it costs, in a month's
    spending and under a month's limit of its own."""

    def __init__(
        self,
        config: AiConfigStore,
        claude: Claude,
        http: Callable[[], httpx.Client] | None = None,
    ) -> None:
        self.config = config
        self.claude = claude
        self.spending = Spending(claude.spending.library, SPEND_KEY)
        self.http = http or (lambda: httpx.Client(timeout=PATIENCE))

    def spent_today(self) -> float:
        """What the image model's answers cost today (UTC)."""
        return sum(self.spending.last_days(1).values())

    def budget_left(self) -> float:
        """What is left of the image model's day's limit (Mateusz
        2026-12-09: "Limit w aplikacji daj dzienny")."""
        return self.config.config.gemini_daily_limit_usd - self.spent_today()

    def check_budget(self) -> None:
        if self.budget_left() <= 0:
            raise AiUnavailable("today's limit for the image model is reached")

    def enabled(self) -> bool:
        """Whether there is a key to ask with."""
        return bool(self.config.gemini_key)

    def check_key(self, key: str) -> None:
        """Raises GeminiRejected when Google refuses ``key`` (costs nothing)."""
        with self.http() as http:
            answer = http.get(MODELS_URL, headers={"x-goog-api-key": key}, params={"pageSize": 1})
        if answer.status_code in (400, 401, 403):
            raise GeminiRejected("Google did not accept the key")
        answer.raise_for_status()

    def paint(
        self,
        kind: str,
        prompt: str,
        pictures: Sequence[Image.Image],
        size: str = "1K",
        *,
        model: str = MODEL,
        think: str | None = None,
        aspect: str | None = None,
    ) -> tuple[Image.Image, float]:
        """The picture of ``model`` in answer to ``prompt`` and ``pictures``
        (``size``: "1K", "2K", "4K"; ``think``: how much it thinks first,
        None for its default; ``aspect``: the picture's shape, "3:2", None
        for the model's choice), and what it cost, counted as ``kind`` in the
        month's spending. Raises :class:`AiUnavailable` (no key, the
        month's limit, :class:`GeminiRejected`, :class:`NoCredit`) or
        :class:`NotDrawn` (this answer)."""
        key = self.config.gemini_key
        if not key:
            raise AiUnavailable("no Google API key")
        self.check_budget()
        body: dict[str, Any] = {
            "model": model,
            "input": [{"type": "text", "text": prompt}, *(_block(p) for p in pictures)],
            "response_format": {"type": "image", "image_size": size},
        }
        if aspect:
            body["response_format"]["aspect_ratio"] = aspect
        if think:
            body["generation_config"] = {"thinking_level": think}
        headers = {"x-goog-api-key": key, "Api-Revision": REVISION}
        answer = None
        with self.http() as http:
            for attempt in range(TRIES):
                answer = http.post(URL, json=body, headers=headers)
                if answer.status_code not in AGAIN or attempt == TRIES - 1:
                    break
                time.sleep(4.0 * (attempt + 1))
        assert answer is not None
        if answer.status_code == 402:
            raise NoCredit("Google: the key's prepaid credit is used up")
        if answer.status_code in (401, 403):
            raise GeminiRejected("Google did not accept the key")
        if answer.status_code >= 400:
            said = f"Google answered {answer.status_code}: {answer.text[:300]}"
            raise NotDrawn(said, _code(answer))
        raw = answer.json()
        usd = cost(raw.get("usage") or {}, model)
        self.spending.add(kind, usd)
        found: list[str] = []
        _pictures(raw, found)
        if not found:
            raise NotDrawn("Google's answer has no picture")
        img = Image.open(io.BytesIO(base64.b64decode(found[-1])))
        img.load()
        return img.convert("RGB"), usd

    def describe(
        self, kind: str, prompt: str, pictures: Sequence[Image.Image], model: str = TEXT
    ) -> tuple[str, float]:
        """What the text ``model`` says to ``prompt`` and ``pictures``, and
        what it cost, counted as ``kind`` in the day's spending. Raises as
        :meth:`paint` does; :class:`NotDrawn` for an answer with no words."""
        key = self.config.gemini_key
        if not key:
            raise AiUnavailable("no Google API key")
        self.check_budget()
        body: dict[str, Any] = {
            "model": model,
            "input": [{"type": "text", "text": prompt}, *(_block(p) for p in pictures)],
        }
        headers = {"x-goog-api-key": key, "Api-Revision": REVISION}
        answer = None
        with self.http() as http:
            for attempt in range(TRIES):
                answer = http.post(URL, json=body, headers=headers)
                if answer.status_code not in AGAIN or attempt == TRIES - 1:
                    break
                time.sleep(4.0 * (attempt + 1))
        assert answer is not None
        if answer.status_code == 402:
            raise NoCredit("Google: the key's prepaid credit is used up")
        if answer.status_code in (401, 403):
            raise GeminiRejected("Google did not accept the key")
        if answer.status_code >= 400:
            said = f"Google answered {answer.status_code}: {answer.text[:300]}"
            raise NotDrawn(said, _code(answer))
        raw = answer.json()
        usd = cost(raw.get("usage") or {}, model)
        self.spending.add(kind, usd)
        # The answer's words are in its "model_output" steps (its thinking
        # in others); "outputs" in older revisions.
        steps = [s for s in raw.get("steps") or [] if s.get("type") == "model_output"]
        words: list[str] = []
        _texts(steps or raw.get("outputs") or [], words)
        said = " ".join(w.strip() for w in words if w.strip())
        if not said:
            raise NotDrawn("Google's answer has no words")
        return said, usd

    def batch(self, kind: str, asks: Sequence[Ask], model: str = MODEL) -> str:
        """Hands the questions to ``model``'s Batch (answered within a day, at
        half the price): the batch's name, to ask :meth:`batched` with.
        Raises :class:`AiUnavailable` as :meth:`paint` does (no key, the
        month's limit, the key's trouble), ValueError when the questions
        weigh more than Google takes in one request (:data:`BATCH_BYTES`:
        fewer at a time) or have names twice."""
        key = self.config.gemini_key
        if not key:
            raise AiUnavailable("no Google API key")
        names = [ask.name for ask in asks]
        if not names or len(set(names)) != len(names):
            raise ValueError("a batch needs questions, each under a name of its own")
        self.check_budget()
        requests = [{"request": _request(a), "metadata": {"key": a.name}} for a in asks]
        weight = sum(len(json.dumps(r)) for r in requests)
        if weight > BATCH_BYTES:
            raise TooHeavy(
                f"a batch of {len(asks)} questions weighs {weight / 1e6:.1f} MB, "
                f"Google takes {BATCH_BYTES / 1e6:.0f} MB at most: send fewer at a time"
            )
        body = {
            "batch": {
                "display_name": f"frame-{kind}",
                "input_config": {"requests": {"requests": requests}},
            }
        }
        answer = self._send("post", batch_url(model), key, json=body)
        name = answer.json().get("name")
        if not isinstance(name, str) or not name.startswith("batches/"):
            raise NotDrawn(f"Google's batch has no name: {answer.text[:200]}")
        return name

    def batched(
        self, kind: str, batch: str, model: str = MODEL
    ) -> dict[str, tuple[Image.Image, float] | NotDrawn] | None:
        """The answers of a batch of ``model`` by the questions' names: a picture and
        what it cost, or why there is none; None while Google is at it.
        What they cost is counted as ``kind`` once, when they are read.
        Raises :class:`NotDrawn` when the batch itself is lost (expired,
        cancelled, unknown), :class:`AiUnavailable` for the key's trouble."""
        key = self.config.gemini_key
        if not key:
            raise AiUnavailable("no Google API key")
        try:
            answer = self._send("get", f"{BATCHES_URL}/{batch}", key)
        except (Busy, httpx.HTTPError):
            return None  # looked at again next time
        except NotDrawn as err:
            raise NotDrawn(f"batch {batch}: {err}", err.code or "lost") from err
        raw = answer.json()
        state = _state(raw)
        if state in ("PENDING", "RUNNING", "UNSPECIFIED", ""):
            return None
        if state != "SUCCEEDED":
            raise NotDrawn(f"batch {batch}: {state.lower()}", state.lower())
        found: dict[str, tuple[Image.Image, float] | NotDrawn] = {}
        spent = 0.0
        for at, one in enumerate(_answers(raw)):
            name = str((one.get("metadata") or {}).get("key") or at)
            drawn = _drawn(one, model)
            # An answer with no picture is billed too (2026-12-09: the
            # count stayed under Google's).
            spent += drawn.usd if isinstance(drawn, NotDrawn) else drawn[1]
            found[name] = drawn
        self.spending.add(kind, round(spent, 4))
        return found

    def _send(self, method: str, url: str, key: str, **kw: Any) -> httpx.Response:
        """A request of the Batch, asked again while Google is busy. Raises
        as :meth:`paint` does; :class:`NotDrawn` for other refusals."""
        headers = {"x-goog-api-key": key}
        answer = None
        with self.http() as http:
            for attempt in range(TRIES):
                answer = http.request(method.upper(), url, headers=headers, **kw)
                if answer.status_code not in AGAIN or attempt == TRIES - 1:
                    break
                time.sleep(4.0 * (attempt + 1))
        assert answer is not None
        if answer.status_code == 402:
            raise NoCredit("Google: the key's prepaid credit is used up")
        if answer.status_code in (401, 403):
            raise GeminiRejected("Google did not accept the key")
        if answer.status_code >= 400:
            said = f"Google answered {answer.status_code}: {answer.text[:300]}"
            busy = answer.status_code in AGAIN
            raise (Busy if busy else NotDrawn)(said, _code(answer))
        return answer
