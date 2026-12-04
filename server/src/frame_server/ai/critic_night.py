"""A question about works asked at night, and a critic before anything is
written (Mateusz 2026-11-10: "wdrażamy K1 … K4").

What the judge of copies (``ai.twins_judge``) taught: Haiku answers well
when it says why first and then answers simple questions, and a second
Haiku with the opposite question (look for evidence against the claim)
stops the wrong decisions. So a :class:`CriticNight` asks the judge about
the works it picks, through the Batch API at half the price; every answer
that would change something is a claim, asked of the critic the next round;
only what the critic confirms is written. A claim the critic rejects
changes nothing. Each work is asked once per :attr:`version`.
"""

from __future__ import annotations

import logging
from abc import abstractmethod
from collections.abc import Callable, Collection, Mapping
from datetime import UTC, date, datetime
from typing import TYPE_CHECKING, Any

from .client import HAIKU
from .night_order import CheckedNight

if TYPE_CHECKING:
    from ..library import ImageCache, Item, Library
    from .client import Claude
    from .config import AiConfigStore

log = logging.getLogger(__name__)

#: The task in Zadania each switch's work is (``leftover``): the gatekeeper
#: is the catalogue's tidying with the judge of copies.
TASKS = {"gatekeeper": "tidy", "crops": "crops"}

#: The rank of a work nobody cares about (``cared``).
REST = 2
#: Works remembered as asked, the newest: more than the works of the
#: gathering sources there are, or the oldest would be asked again and again
#: (60 000 until the backlog of 2026-12-02 was to be asked five times as fast).
JUDGED_MAX = 150_000
#: Works in one batch of a round. A question carries its picture (some
#: 40-90 KB as it is sent) and the Batch API takes 256 MB in one batch, so a
#: round of thousands goes as several batches, one made and sent after
#: another: the NAS holds one batch's pictures at a time.
CHUNK = 1000
#: What was written (or found), the newest, for the app's list.
WRITTEN_MAX = 500
#: The state's key of what the month's rest pays for (``leftover``).
EXTRA = "extra"


def plural_batches(batches: list[str]) -> str:
    """ "batch msgbatch_1" or "3 batches, msgbatch_1 …", for the log."""
    if len(batches) == 1:
        return f"batch {batches[0]}"
    return f"{len(batches)} batches, {batches[0]} …"


class CriticNight(CheckedNight):
    """The judge's question about works, its claims checked by a critic
    (the night's loop: :class:`.night_order.CheckedNight`)."""

    #: The spending's kind and the state's key.
    kind: str
    #: The owner's switch (:meth:`AiConfigStore.enabled`).
    switch: str
    #: Changes when the question changes: works asked before are asked again.
    version: int = 1
    #: Works asked about in one round at most (a night's own step is up to
    #: :meth:`rounds` of them).
    per_night: int = 200
    #: Works in one batch of a round (:data:`CHUNK`).
    chunk: int = CHUNK
    judge_model = HAIKU
    critic_model = HAIKU

    def __init__(
        self,
        library: Library,
        images: ImageCache,
        claude: Claude,
        config: AiConfigStore,
    ) -> None:
        self.library = library
        self.images = images
        self.claude = claude
        self.config = config
        #: The works cared about, by id: 0 kept, 1 shown (``cared.Cared``);
        #: their candidates go first.
        self.cared: Callable[[], Mapping[str, int]] = dict
        self.tally = {}
        self.name = self.kind

    # -- what a job says ----------------------------------------------------------

    @abstractmethod
    def candidates(self, asked: dict[str, Any]) -> list[Item]:
        """Works to ask the judge about tonight, best first (``asked``: what
        was asked before, by work)."""

    @abstractmethod
    def question(self, item: Item) -> dict[str, Any]:
        """The judge's question (``client.request``); may download the thumbnail."""

    @abstractmethod
    def claim(self, item: Item, data: dict[str, Any]) -> dict[str, Any] | None:
        """What the judge's answer would change, for the critic; None for nothing."""

    @abstractmethod
    def critic_question(self, item: Item, claim: dict[str, Any]) -> dict[str, Any]:
        """The critic's question about ``claim``."""

    @abstractmethod
    def confirmed(self, item: Item, claim: dict[str, Any], data: dict[str, Any]) -> dict[str, Any]:
        """The part of ``claim`` the critic's answer confirms ({} for none)."""

    @abstractmethod
    def write(self, item: Item, claim: dict[str, Any]) -> bool:
        """Writes what the critic confirmed; whether something changed."""

    # -- state ---------------------------------------------------------------------

    def state(self) -> dict[str, Any]:
        return dict(self.library.get_state(self.kind, {}) or {})

    def _save(self, state: dict[str, Any]) -> None:
        asked = state.get("asked") or {}
        if len(asked) > JUDGED_MAX:
            state["asked"] = dict(list(asked.items())[-JUDGED_MAX:])
        written = state.get("written") or []
        state["written"] = written[:WRITTEN_MAX]
        self.library.set_state(self.kind, state)

    def asked(self) -> dict[str, Any]:
        """Works asked about with this version of the question."""
        return {
            k: v
            for k, v in (self.state().get("asked") or {}).items()
            if isinstance(v, dict) and v.get("v") == self.version
        }

    def written(self) -> list[dict[str, Any]]:
        """What the critic confirmed and was written, newest first."""
        return list(self.state().get("written") or [])

    def forget_written(self, item_id: str) -> dict[str, Any] | None:
        """Takes ``item_id`` off the written list; what it said, or None."""
        state = self.state()
        written = state.get("written") or []
        found = next((w for w in written if w.get("id") == item_id), None)
        state["written"] = [w for w in written if w.get("id") != item_id]
        self._save(state)
        return found

    def forget_many(self, item_ids: set[str]) -> None:
        """Takes every one of ``item_ids`` off the list at once (a choice
        in "Do sprawdzenia" for many works, Mateusz 2026-12-04)."""
        state = self.state()
        written = state.get("written") or []
        state["written"] = [w for w in written if w.get("id") not in item_ids]
        self._save(state)

    # -- more from the month's rest ------------------------------------------------

    def base_limit(self, critic: bool) -> int:
        """Works one round asks about, of its own (``critic``: the critic's)."""
        return self.per_night

    def extra(self, critic: bool, today: date | None = None) -> int:
        """Works more the month's rest pays for (``leftover``), until used
        or its period ends."""
        extra = self.state().get(EXTRA) or {}
        day = (today or datetime.now(UTC).date()).isoformat()
        if str(extra.get("until") or "") <= day:
            return 0
        return max(int(extra.get("critic" if critic else "judge") or 0), 0)

    def give_extra(self, judge: int, critic: int, until: date) -> None:
        """What the month's rest pays for from tonight on, instead of what it
        paid for before and was not used."""
        state = self.state()
        state[EXTRA] = {"judge": judge, "critic": critic, "until": until.isoformat()}
        self._save(state)

    def own_limit(self, critic: bool) -> int:
        """The night's own portion: none when the owner has the task run
        only in the month's last days or when he asks (Zadania), but for a
        run he started."""
        return 0 if self.asked_only(TASKS.get(self.switch)) else self.base_limit(critic)

    def limit(self, critic: bool) -> int:
        return self.own_limit(critic) + self.extra(critic)

    def _extra_used(self, critic: bool, asked: int) -> None:
        over = asked - self.own_limit(critic)
        if over <= 0:
            return
        state = self.state()
        extra = dict(state.get(EXTRA) or {})
        key = "critic" if critic else "judge"
        if not extra.get(key):
            return
        extra[key] = max(int(extra[key]) - over, 0)
        state[EXTRA] = extra
        self._save(state)

    # -- the night -------------------------------------------------------------------

    def among(self, only: Collection[str], asked: dict[str, Any]) -> list[Item]:
        """Of the works ``only``, those to ask about (:meth:`candidates`)."""
        return [i for i in self.candidates(asked) if i.id in only]

    def _round(
        self, state: dict[str, Any], only: Collection[str] | None = None
    ) -> tuple[bool, list[tuple[Item, dict[str, Any]]]]:
        """The critic's claims when there are any, else the judge's works
        (``only``: of these)."""
        claims: dict[str, Any] = state.get("claims") or {}
        if claims:
            most = self.limit(True)
            found: list[tuple[Item, dict[str, Any]]] = []
            gone: list[str] = []
            for item_id, claim in claims.items():
                if len(found) >= most:
                    break
                item = self.library.get(item_id)
                if item is not None:
                    found.append((item, claim))
                else:
                    gone.append(item_id)
            if gone:
                self._forget(gone)
            if found or len(gone) < len(claims):
                return True, found
            # Every claim was of a work gone since: the judge's turn.
        limit = self.limit(False)
        if limit <= 0:
            return False, []
        asked = self.asked()
        works = self.candidates(asked) if only is None else self.among(only, asked)
        return False, [(i, {}) for i in works[:limit]]

    def _forget(self, gone: list[str]) -> None:
        """The claims of works that are in the catalogue no more (trimmed,
        or given way to a better copy) taken off for good. Dropped only in
        passing they stayed, and once they were all that was left every
        round was the critic's with nothing to ask: on his NAS the
        gatekeeper asked nothing for weeks ("gatekeeper in 0.0 s",
        2026-12-02)."""
        state = self.state()
        claims = dict(state.get("claims") or {})
        for item_id in gone:
            claims.pop(item_id, None)
        state["claims"] = claims
        self._save(state)
        log.info("%s: %d claims of works gone since forgotten", self.kind, len(gone))

    def critics_turn(self) -> bool:
        return bool((self.state().get("order") or {}).get("critic"))

    def open_for(self) -> set[str]:
        state = self.state()
        ordered = (state.get("order") or {}).get("ids") or {}
        return {*ordered.values(), *(state.get("claims") or {})}

    def order(self, only: Collection[str] | None = None) -> bool:
        """The next round (the critic's claims first) asked of the Batch API,
        unless one is under way or nothing waits. Whether one was sent.
        ``only``: the judge is asked about nothing but these works."""
        if not self.config.enabled(self.switch):
            return False
        state = self.state()
        if state.get("order"):
            return False
        critic, round_ = self._round(state, only)
        if not round_:
            return False
        ids: dict[str, str] = {}
        batches: list[str] = []
        broken: list[str] = []
        sent: list[tuple[Item, dict[str, Any]]] = []
        for start in range(0, len(round_), max(self.chunk, 1)):
            part = round_[start : start + max(self.chunk, 1)]
            requests: list[dict[str, Any]] = []
            part_ids: dict[str, str] = {}
            for n, (item, claim) in enumerate(part, start):
                try:
                    params = self.critic_question(item, claim) if critic else self.question(item)
                except Exception as err:  # a thumbnail gone: no opinion, not asked again
                    log.info("%s: %s not asked (%s)", self.kind, item.id, err)
                    broken.append(item.id)
                    continue
                custom = f"w{n}"
                requests.append({"custom_id": custom, "params": params})
                part_ids[custom] = item.id
            if not requests:
                continue
            batch = self.send(requests)
            if batch is None:
                break  # what was sent stands; the rest waits for the next round
            batches.append(batch)
            ids.update(part_ids)
            sent.extend(part)
            # Kept batch by batch: one sent and not written down would be
            # paid for and never read.
            state = self.state()
            state["order"] = {
                "batch": batches[0],
                "more": batches[1:],
                "critic": critic,
                "ids": dict(ids),
            }
            self._save(state)
        if broken:
            state = self.state()
            asked = state.get("asked") or {}
            claims = state.get("claims") or {}
            for item_id in broken:
                asked[item_id] = {"v": self.version, "broken": True}
                claims.pop(item_id, None)
            state["asked"], state["claims"] = asked, claims
            self._save(state)
        if not batches:
            return False
        self._extra_used(critic, self.asked_in(sent, critic))
        log.info(
            "%s: %d works ordered for the %s (%s)",
            self.kind,
            len(ids),
            "critic" if critic else "judge",
            plural_batches(batches),
        )
        return True

    def asked_in(self, round_: list[tuple[Item, dict[str, Any]]], critic: bool) -> int:
        """Of a round, the works its limit counts."""
        return len(round_)

    def noted(self, item: Item) -> dict[str, Any]:
        """What else is kept with a work asked about (``asked[id]``)."""
        return {}

    def collect(self) -> bool | None:
        """The batch's answers put in once it is done: True when they were,
        False while it runs, None without one."""
        state = self.state()
        order = state.get("order")
        if not order:
            return None
        # Every batch of the round, or none: a round is put in whole.
        results: list[tuple[str, Any]] = []
        for batch in (order["batch"], *(order.get("more") or [])):
            part = self.answers(batch)
            if part is None:
                return False
            results.extend(part)
        critic = bool(order.get("critic"))
        model = self.critic_model if critic else self.judge_model
        state = self.state()
        claims: dict[str, Any] = dict(state.get("claims") or {})
        asked: dict[str, Any] = dict(state.get("asked") or {})
        written: list[dict[str, Any]] = list(state.get("written") or [])
        at = datetime.now(UTC).isoformat(timespec="seconds")
        counts = {"nothing": 0, "claims": 0, "written": 0, "rejected": 0}
        for custom, message in results:
            item_id = order["ids"].get(custom)
            if item_id is None or message is None:
                continue  # failed: asked again another night
            answer = self.claude.answer(self.kind, model, message, batch=True)
            item = self.library.get(item_id)
            if item is None:
                claims.pop(item_id, None)
                continue
            data = answer.data or {}
            if not critic:
                found = None if answer.refused else self.claim(item, data)
                asked[item_id] = {"v": self.version, "at": at[:10], **self.noted(item)}
                if found:
                    claims[item_id] = found
                    counts["claims"] += 1
                else:
                    counts["nothing"] += 1
                continue
            claim = claims.pop(item_id, None) or {}
            kept = {} if answer.refused else self.confirmed(item, claim, data)
            asked[item_id] = {
                "v": self.version,
                "at": at[:10],
                "critic": bool(kept),
                **self.noted(item),
            }
            if kept and self.write(item, kept):
                written.insert(0, {"id": item_id, "at": at, **kept})
                counts["written"] += 1
            else:
                counts["rejected"] += 1
                log.info("%s: %s rejected by the critic: %s", self.kind, item_id, data.get("why"))
        self.count(counts)
        state = self.state()
        state.pop("order", None)
        state["claims"], state["asked"], state["written"] = claims, asked, written
        self._save(state)
        log.info(
            "%s (%s): %d nothing to change, %d claims for the critic, %d written, %d rejected",
            self.kind,
            "critic" if critic else "judge",
            counts["nothing"],
            counts["claims"],
            counts["written"],
            counts["rejected"],
        )
        return True
