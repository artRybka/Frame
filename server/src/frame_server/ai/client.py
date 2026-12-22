"""Asking Claude (Anthropic's API) and counting what it costs.

Every question is a structured one: a stable system prompt (cached), the
item's content (a thumbnail, its text) and a JSON schema the answer must
follow. What each answer cost is added to this period's spending (a month
from the owner's "Dzień odnowienia"), by kind of job; nothing more is asked
once the owner's monthly limit is reached.
"""

from __future__ import annotations

import base64
import io
import json
import logging
import threading
import time
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from dataclasses import dataclass, replace
from datetime import UTC, date, datetime, timedelta
from typing import TYPE_CHECKING, Any

import anthropic
from PIL import Image

from ..imaging.layout import load_image

if TYPE_CHECKING:
    from ..library import ImageCache, Item, Library
    from .config import AiConfigStore

log = logging.getLogger(__name__)

HAIKU = "claude-haiku-5-5"
SONNET = "claude-sonnet-5-6"
OPUS = "claude-opus-5-6"
#: The models before them, until 2026-12-21: in a trial of every kind of
#: question the 5.6 ones came out better, or as good and cheaper, in all but
#: the movement in a composition (``ai.motion``). What an order for later
#: kept of the earlier ones' answers still counts, and is paid for as theirs.
SONNET_BEFORE, OPUS_BEFORE = "claude-sonnet-5-5", "claude-opus-5-5"
BEFORE = {SONNET_BEFORE: SONNET, OPUS_BEFORE: OPUS}
#: Why the 5.6 models stop when their answer does not come out in its
#: schema: it ends midway (4 of 47 notes in the trial).
CUT_OFF = "schema_enforcement_failed"
#: Tried as the judge of copies (``ai.twins_judge``), nothing else yet.
FABLE = "claude-fable-5-2"
SPEND_KEY = "ai_spend"
#: The Batch API's discount on every token.
BATCH_DISCOUNT = 0.5
#: A web search (Anthropic's server tool): 10 USD per 1000.
SEARCH_USD = 0.01
#: How many times a question with server tools may be continued after the
#: API paused its turn (a long run of searches).
PAUSES = 5
#: Thumbnails go out at most this big: plenty to tell what a picture shows,
#: 266 image tokens at 512×384 (the server keeps 640 px ones).
IMAGE_SIDE = 512


@dataclass(frozen=True)
class Price:
    """USD per million tokens (prompts up to 100k tokens)."""

    input: float
    cache_write: float  # 5-minute cache
    cache_read: float
    output: float


PRICES = {
    HAIKU: Price(0.10, 0.125, 0.01, 0.50),
    SONNET: Price(2.00, 2.50, 0.10, 10.00),
    OPUS: Price(4.00, 5.00, 0.20, 20.00),
    SONNET_BEFORE: Price(2.00, 2.50, 0.10, 10.00),
    OPUS_BEFORE: Price(4.00, 5.00, 0.20, 20.00),
    FABLE: Price(8.00, 10.00, 0.20, 40.00),
}


class AiUnavailable(Exception):
    """No key, or the month's limit is reached: nothing is asked."""


class KeyRejected(AiUnavailable):
    """Anthropic does not accept the key."""


@dataclass
class Answer:
    data: dict[str, Any] | None  # the JSON answer; None when refused
    refused: bool
    cost_usd: float
    model: str
    #: Ended midway (:data:`CUT_OFF`), nothing in it to read: worth asking
    #: for once more.
    cut_off: bool = False


def _price(model: str) -> Price:
    """The model's price; a dated id ("claude-haiku-5-5-2026…") counts as its
    model, an unknown model as the dearest."""
    for known, price in PRICES.items():
        if model == known or model.startswith(f"{known}-"):
            return price
    return PRICES[SONNET]


def answered_for(model: str, asked: str) -> bool:
    """Whether an answer of ``model`` is one to a question for ``asked``:
    of that model (its id may be dated) or of the one before it."""
    return model.startswith((asked, *(old for old, new in BEFORE.items() if new == asked)))


def cost(model: str, usage: Any, batch: bool = False) -> float:
    price = _price(model)
    usd = (
        (usage.input_tokens or 0) * price.input
        + (getattr(usage, "cache_creation_input_tokens", 0) or 0) * price.cache_write
        + (getattr(usage, "cache_read_input_tokens", 0) or 0) * price.cache_read
        + (usage.output_tokens or 0) * price.output
    ) / 1_000_000
    return usd * (BATCH_DISCOUNT if batch else 1.0)


def request(
    *,
    model: str,
    system: str,
    content: list[dict[str, Any]],
    schema: dict[str, Any],
    max_tokens: int = 2000,
    effort: str = "low",
) -> dict[str, Any]:
    """The Messages API parameters of one question (sent alone or in a batch).

    The system prompt is the same for every item of a job: it is cached.
    Thinking is on for current models and counts towards ``max_tokens``."""
    return {
        "model": model,
        "max_tokens": max_tokens,
        "system": [{"type": "text", "text": system, "cache_control": {"type": "ephemeral"}}],
        "messages": [{"role": "user", "content": content}],
        "output_config": {"effort": effort, "format": {"type": "json_schema", "schema": schema}},
    }


def image_block(images: ImageCache, item: Item, max_side: int = IMAGE_SIDE) -> dict[str, Any]:
    """The item's thumbnail as an image content block (downloaded if missing)."""
    img = load_image(images.ensure_thumb(item).read_bytes()).convert("RGB")
    img.thumbnail((max_side, max_side), Image.Resampling.LANCZOS)
    out = io.BytesIO()
    img.save(out, "JPEG", quality=85)
    data = base64.standard_b64encode(out.getvalue()).decode("ascii")
    return {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": data}}


def _month_after(day: date) -> date:
    return date(day.year + day.month // 12, day.month % 12 + 1, 1)


def period(today: date, start_day: int = 1) -> tuple[date, date]:
    """The billing period ``today`` falls in: its first day and the first
    day of the next. It begins on ``start_day`` of each month (1..28): the
    owner's credit may be renewed on another day than the 1st (Mateusz
    2026-11-13, "Dzień odnowienia")."""
    start_day = min(max(start_day, 1), 28)
    if today.day >= start_day:
        start = today.replace(day=start_day)
    else:
        first = today.replace(day=1)
        start = (first - timedelta(days=1)).replace(day=start_day)
    return start, _month_after(start).replace(day=start_day)


class Spending:
    """What answers cost, by day and kind of job (kept in the library),
    summed over the billing period (:func:`period`).

    Kept by month before 2026-11-13 ("2026-11"): such a month counts whole
    in the period its 1st falls in, and in the period that began within it
    the share of its days (until the first day kept) after that beginning."""

    #: Days kept: a little over a year.
    KEEP_DAYS = 400

    def __init__(
        self, library: Library, key: str = SPEND_KEY, start_day: Callable[[], int] = lambda: 1
    ) -> None:
        self.library = library
        #: Where it is kept (Claude's and the image model's are apart).
        self.key = key
        #: The day of the month the period begins on.
        self.start_day = start_day
        self._lock = threading.Lock()
        #: What the meters running on each thread counted (:meth:`meter`).
        self._meters = threading.local()

    @contextmanager
    def meter(self) -> Iterator[list[float]]:
        """Counts what the answers asked on this thread cost while it lasts
        (a run on demand, ``frame_server.on_demand``): ``[usd]``. What other
        threads ask meanwhile, even of the same kind, is not counted."""
        counted = [0.0]
        meters: list[list[float]] = getattr(self._meters, "on", None) or []
        self._meters.on = [*meters, counted]
        try:
            yield counted
        finally:
            self._meters.on = meters

    def add(self, kind: str, usd: float) -> None:
        if usd <= 0:
            return
        for counted in getattr(self._meters, "on", None) or []:
            counted[0] += usd
        with self._lock:
            spent = self.library.get_state(self.key, {})
            today = datetime.now(UTC).date()
            this = spent.setdefault(today.isoformat(), {})
            this[kind] = round(this.get(kind, 0.0) + usd, 6)
            cutoff = (today - timedelta(days=self.KEEP_DAYS)).isoformat()
            spent = {k: v for k, v in spent.items() if len(k) != 10 or k >= cutoff}
            self.library.set_state(self.key, spent)

    def period(self, now: datetime | None = None) -> tuple[date, date]:
        return period((now or datetime.now(UTC)).date(), self.start_day())

    def by_kind(self, now: datetime | None = None) -> dict[str, float]:
        """This period's spending (the one ``now`` falls in), by kind."""
        start, end = self.period(now)
        found: dict[str, float] = {}

        def add(kinds: dict[str, float], share: float) -> None:
            for kind, usd in kinds.items():
                found[kind] = found.get(kind, 0.0) + usd * share

        kept: dict[str, dict[str, float]] = self.library.get_state(self.key, {})
        days = [key for key in kept if len(key) == 10]
        # The months kept before the days were spent before the first day.
        before = date.fromisoformat(min(days)) if days else date.max
        for key, kinds in kept.items():
            if len(key) == 10:  # a day
                if start.isoformat() <= key < end.isoformat():
                    add(kinds, 1.0)
                continue
            try:  # a month, from before the days
                first = date.fromisoformat(f"{key}-01")
            except ValueError:
                continue
            following = min(_month_after(first), before)
            if start <= first < end:
                add(kinds, 1.0)
            elif first < start < following:
                add(kinds, (following - start).days / (following - first).days)
        return {k: round(v, 6) for k, v in found.items()}

    def total(self, now: datetime | None = None) -> float:
        return sum(self.by_kind(now).values())

    def last_days(self, days: int, now: datetime | None = None) -> dict[str, float]:
        """What the last ``days`` days cost (today the last of them), by
        kind: Konfiguracja's "Ostatnie 7 dni" (Mateusz 2026-11-16: "ciężko
        się połapać co ile kosztuje"). The months kept before the days are
        too coarse for it and left out."""
        today = (now or datetime.now(UTC)).date()
        first = (today - timedelta(days=days - 1)).isoformat()
        found: dict[str, float] = {}
        kept: dict[str, dict[str, float]] = self.library.get_state(self.key, {})
        for key, kinds in kept.items():
            if len(key) == 10 and first <= key <= today.isoformat():
                for kind, usd in kinds.items():
                    found[kind] = found.get(kind, 0.0) + usd
        return {k: round(v, 6) for k, v in found.items()}


def _text(message: Any) -> str:
    return next((b.text for b in message.content if b.type == "text"), "")


class Claude:
    def __init__(
        self,
        config: AiConfigStore,
        library: Library,
        factory: Callable[[str], Any] | None = None,
    ) -> None:
        self.config = config
        self.spending = Spending(library, start_day=lambda: config.config.period_day)
        self.factory = factory or (
            lambda key: anthropic.Anthropic(api_key=key, max_retries=3, timeout=120.0)
        )
        self._clients: dict[str, Any] = {}

    def client(self) -> Any:
        key = self.config.api_key
        if not key:
            raise AiUnavailable("no Anthropic API key")
        if key not in self._clients:
            self._clients = {key: self.factory(key)}
        return self._clients[key]

    def budget_left(self) -> float:
        return self.config.config.monthly_limit_usd - self.spending.total()

    def check_budget(self) -> None:
        if self.budget_left() <= 0:
            raise AiUnavailable("this month's limit is reached")

    def check_key(self, key: str) -> None:
        """Raises KeyRejected when Anthropic refuses ``key`` (costs nothing)."""
        try:
            self.factory(key).models.retrieve(HAIKU)
        except anthropic.AuthenticationError as err:
            raise KeyRejected("Anthropic did not accept the key") from err
        except anthropic.PermissionDeniedError as err:
            raise KeyRejected("the key may not use Claude models") from err

    def ask(
        self, kind: str, params: dict[str, Any], on_text: Callable[[str], None] | None = None
    ) -> Answer:
        """One question now (``params`` from :func:`request`). With
        ``on_text``, the answer is streamed and each piece of its text is
        passed on as it comes (e.g. a title before the rest is written).
        An answer that ended midway is asked for once more, no other is."""
        answer = self._ask(kind, params, on_text)
        if not answer.cut_off:
            return answer
        log.info("%s: the answer ended midway: asked once more", kind)
        again = self._ask(kind, params)  # (its beginning was passed on already)
        return replace(again, cost_usd=answer.cost_usd + again.cost_usd)

    def _ask(
        self, kind: str, params: dict[str, Any], on_text: Callable[[str], None] | None = None
    ) -> Answer:
        self.check_budget()
        started = time.monotonic()
        try:
            if on_text is None:
                message = self.client().messages.create(**params)
            else:
                with self.client().messages.stream(**params) as stream:
                    for piece in stream.text_stream:
                        try:
                            on_text(piece)
                        except Exception:  # only a head start: never the answer's end
                            log.exception("%s: reading the answer as it came failed", kind)
                    message = stream.get_final_message()
        except anthropic.AuthenticationError as err:
            raise KeyRejected("Anthropic did not accept the key") from err
        if params["model"] == OPUS:  # the long answers (pages, their checks): how each went
            log.info(
                "%s answered in %.0f s: %s, %s output tokens, %d characters",
                kind,
                time.monotonic() - started,
                message.stop_reason,
                getattr(message.usage, "output_tokens", "?"),
                len(_text(message)),
            )
        return self.answer(kind, params["model"], message, batch=False)

    def search(self, kind: str, params: dict[str, Any]) -> tuple[str, float, str]:
        """A question with server tools (the web search): continued while
        the API pauses its turn. The answer's text (no schema: the web
        search's citations do not go with one), what it cost (its tokens
        and searches, counted) and why it stopped."""
        self.check_budget()
        messages = list(params["messages"])
        usd = 0.0
        message: Any = None
        try:
            for _ in range(PAUSES + 1):
                message = self.client().messages.create(**{**params, "messages": messages})
                tools = getattr(message.usage, "server_tool_use", None)
                searches = (getattr(tools, "web_search_requests", 0) or 0) if tools else 0
                usd += cost(params["model"], message.usage) + searches * SEARCH_USD
                if message.stop_reason != "pause_turn":
                    break
                messages = [*messages, {"role": "assistant", "content": message.content}]
        except anthropic.AuthenticationError as err:
            raise KeyRejected("Anthropic did not accept the key") from err
        finally:
            self.spending.add(kind, usd)
        text = "".join(b.text for b in message.content if b.type == "text")
        return text, usd, str(message.stop_reason)

    def answer(self, kind: str, model: str, message: Any, *, batch: bool) -> Answer:
        usd = cost(model, message.usage, batch)
        self.spending.add(kind, usd)
        if message.stop_reason == "refusal":
            return Answer(None, True, usd, model)
        try:
            data = json.loads(_text(message))
        except ValueError:
            log.warning("%s: an answer that is not JSON (%s)", kind, message.stop_reason)
            return Answer(None, False, usd, model, message.stop_reason == CUT_OFF)
        return Answer(data if isinstance(data, dict) else None, False, usd, model)

    # -- batches -----------------------------------------------------------

    def create_batch(self, requests: list[dict[str, Any]]) -> str:
        """``requests``: ``{"custom_id": ..., "params": request(...)}``."""
        self.check_budget()
        # (``timeout`` is the client's own for a long answer, no part of a request)
        requests = [
            {**r, "params": {k: v for k, v in r["params"].items() if k != "timeout"}}
            for r in requests
        ]
        try:
            return str(self.client().messages.batches.create(requests=requests).id)
        except anthropic.AuthenticationError as err:
            raise KeyRejected("Anthropic did not accept the key") from err

    def batch_ended(self, batch_id: str) -> tuple[bool, int]:
        """Whether the batch is done, and how many of its questions are."""
        batch = self.client().messages.batches.retrieve(batch_id)
        counts = batch.request_counts
        done = counts.succeeded + counts.errored + counts.canceled + counts.expired
        return batch.processing_status == "ended", done

    def batch_results(self, batch_id: str) -> Iterator[tuple[str, Any | None]]:
        """``(custom_id, message)``; the message is None for a failed question."""
        for result in self.client().messages.batches.results(batch_id):
            message = result.result.message if result.result.type == "succeeded" else None
            yield result.custom_id, message
