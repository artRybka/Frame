"""A work's way: which of its steps a work has behind it, told in one place
(Mateusz 2026-11-30: "ciąg logiczny prac … logika procesowania każdego
dzieła krok po kroku była spójna, logiczna i oszczędna", "czytelny i prosty
podgląd automatyzacji, możliwość jej wykonywania na żądanie").

Every work goes through the steps of :data:`night.STAGES` in their order,
however it came in (a night's draw, the classics, Szukaj, a playlist, a
heart). Each step is done by a part of the server that keeps its own mark
of what it looked at (``Item.twins_seen``, the gatekeeper's asked, the
crops' looked, the notes). Here those marks are read together:

- :meth:`Way.of` says, for one work, what each step did with it and where
  it stands (its card's "Etap", for the owner);
- :meth:`Way.waiting` counts, for every step, the works it still has to
  look at: the one number the app shows as "czeka", made in one go over the
  catalogue and kept for a while, never while a question waits for it;
- :meth:`Way.soon` takes the works someone just kept (a heart, a playlist)
  through their steps at once, in the background, without waiting for the
  night (those that ask Claude at the usual price: a few works, a fraction
  of a cent each).

A work a step leaves out goes no further and nothing more is spent on it:
a copy the server took in of a work it shows in another, a detail, what the
gatekeeper set aside. What someone kept is never left out.
"""

from __future__ import annotations

import logging
import threading
import time
from collections.abc import Callable, Collection, Iterable
from dataclasses import dataclass
from typing import TYPE_CHECKING, Any

from . import holders as holders_module
from . import media as media_module
from .ai.crops import Crops
from .ai.gatekeeper import asked_by_rules
from .library import Item, ItemKind
from .library.images import OWN_SOURCES
from .library.twins import VERSION as TWINS_VERSION
from .library.twins import artist_key, candidate
from .night import COPIES, FACTS, PICTURE, SELECTION, STAGES, TEXTS

if TYPE_CHECKING:
    from .night import Night
    from .service import FrameService

log = logging.getLogger(__name__)

#: How long the counts are kept (seconds); asked again sooner, the app
#: gets those it has, and new ones are made in the background.
#: An hour: a count of 265 thousand works took 77 s on the NAS (2026-11-30)
#: and the app's other requests waited up to 20 s meanwhile; the night
#: counts anew when it ends.
FRESH_FOR = 3600.0
#: The count lets the server's other threads in: a pause after this many
#: works (the requests of the app waited for the whole count otherwise).
BREATH_EVERY, BREATH = 200, 0.004
#: Works taken through their steps at once, waiting at most.
SOON_QUEUE = 400
#: One look of a step for one work takes this long at most (seconds).
STEP_WAIT = 120.0
#: A group of new works (:meth:`Way.through`): its copies are looked for
#: this long at most, a fact of one work waited for this long, seconds.
GROUP_COPIES_FOR = 90.0
GROUP_FACT_WAIT = 30.0

#: What a step did with a work.
DONE, WAITS, LEFT_OUT, NOT_ITS = "done", "waits", "left_out", "none"
#: Why a work goes no further.
COPY, DETAIL, SET_ASIDE = "copy", "detail", "set_aside"
WHY = {
    COPY: "Kopia dzieła pokazywanego z innego źródła",
    DETAIL: "Detal innego dzieła",
    SET_ASIDE: "Odłożone przez strażnika katalogu",
}
#: The parts of the steps that have several, as the app names them.
PARTS: dict[str, tuple[tuple[str, str], ...]] = {
    "picture": (("picture", "Kadr"),),
    "facts": (("medium", "Technika"), ("holder", "Muzeum")),
    "texts": (("keywords", "Słowa kluczowe"), ("pl_text", "Polski opis")),
}
#: Parts no task of the server's works off: told apart, not counted as
#: what the night has before it, with whose they are. The cut is the
#: phone's, of the works it shows (Mateusz 2026-12-01: „Zrezygnujemy z
#: kadrowania przez serwer”); the server cuts a new work with its group.
ELSEWHERE = {"picture": " (na telefonie)"}
_KEYS = {stage: key for stage, key, _, _ in STAGES}
#: The texts' night task, and the note ordered for the new works with
#: their group (:meth:`Way.asked_along`).
TEXTS_TASK = "language model"
KEYWORDS = "keywords"


@dataclass
class Marks:
    """What the steps keep about the works, read once for a look at many."""

    spare: frozenset[str]
    asked: dict[str, Any]
    kept: set[str]
    looked: dict[str, Any]
    notes: dict[str, dict[str, Any]]
    #: The texts' jobs that are on, and whether each runs by itself.
    texts: dict[str, bool]


class Way:
    def __init__(self, service: FrameService) -> None:
        self.service = service
        self.clock: Callable[[], float] = time.monotonic
        self._lock = threading.Lock()
        self._counted: tuple[float, dict[str, Any]] | None = None
        self._counting = False
        self._soon: dict[str, None] = {}
        self._going = False
        #: The run (its ``Night.stop``) whose new works are asked about
        #: along the way, and those of them each paid task was not asked
        #: about yet, by its name (:meth:`asked_along`).
        self._along_run: object = None
        self._along: dict[str, list[str]] = {}

    # -- the marks -------------------------------------------------------------------

    def marks(self) -> Marks:
        svc = self.service
        gate = svc.gatekeeper.state()
        texts: dict[str, bool] = {}
        for kind, _ in PARTS["texts"]:
            job = svc.ai.jobs.get(kind)
            if job is not None and job.enabled():
                texts[kind] = svc.leftover.runs_itself(kind)
        kinds = (media_module.KIND, holders_module.KIND, *texts)
        return Marks(
            spare=svc.library.spare_copies(),
            asked=dict(gate.get("asked") or {}),
            kept=set(gate.get("kept") or []),
            looked=svc.phone_crops.looked(),
            notes={kind: svc.library.notes(kind) for kind in kinds},
            texts=texts,
        )

    @staticmethod
    def applies(item: Item) -> bool:
        """A museum's work: what the steps are for. Not his photographs,
        nor his own works (they have their own way in, ``own_works``)."""
        return (
            item.kind == ItemKind.ARTWORK
            and item.look is None
            and not item.excluded
            and item.source not in OWN_SOURCES
        )

    @staticmethod
    def left_out(item: Item, marks: Marks) -> str:
        """Why ``item`` goes no further ("" when it does). Never what
        someone kept."""
        if not item.pooled or item.favorite:
            return ""
        if item.detail_of:
            return DETAIL
        if item.id in marks.spare:
            return COPY
        return SET_ASIDE if item.seen_as else ""

    def _parts(self, item: Item, marks: Marks) -> dict[str, dict[str, str]]:
        """What each step did with ``item``, part by part (a step with one
        part has it under its own key)."""
        svc = self.service
        out = self.left_out(item, marks)
        state: dict[str, dict[str, str]] = {}

        def put(stage: int, part: str, waits: bool, its: bool = True) -> None:
            key = _KEYS[stage]
            if not its:
                told = NOT_ITS
            elif waits:
                told = WAITS
            else:
                told = DONE
            state.setdefault(key, {})[part] = told

        copies = candidate(item) and bool(artist_key(item.artist))
        put(COPIES, "copies", item.twins_seen < TWINS_VERSION, copies)
        gate = asked_by_rules(item) and item.id not in marks.kept
        # A copy or a detail went no further at the step before.
        gate = gate and not item.seen_as and out not in (COPY, DETAIL)
        put(SELECTION, "selection", item.id not in marks.asked, gate)
        if out:
            # Left out here: the steps after are not its own any more.
            for stage in (PICTURE, FACTS, TEXTS):
                for part, _ in PARTS.get(_KEYS[stage], ((_KEYS[stage], ""),)):
                    put(stage, part, False, False)
            return state
        put(PICTURE, "picture", svc.phone_crops.wants(item, marks.looked), Crops.wanted(item))
        medium = marks.notes[media_module.KIND].get(item.id)
        put(
            FACTS,
            "medium",
            medium is None or medium.prompt_version != media_module.VERSION,
            svc.media.applies(item),
        )
        holder = marks.notes[holders_module.KIND].get(item.id)
        put(
            FACTS,
            "holder",
            (holder is None or holder.prompt_version != holders_module.VERSION)
            and not svc.holders.fill(item).held_by,
            svc.holders.applies(item),
        )
        for kind, _ in PARTS["texts"]:
            job = svc.ai.jobs.get(kind)
            its = kind in marks.texts and job is not None and job.in_library(item)
            waits = its and job is not None and not job.fresh(item, marks.notes[kind].get(item.id))
            put(TEXTS, kind, waits, its)
        return state

    # -- one work --------------------------------------------------------------------

    def of(self, item: Item) -> dict[str, Any]:
        """``item``'s way for its card: every step with what it did, the
        step it waits for and why it goes no further, if it does not."""
        if not self.applies(item):
            return {"steps": [], "at": None, "left_out": None, "done": 0, "of": 0}
        marks = self.marks()
        parts = self._parts(item, marks)
        out = self.left_out(item, marks)
        steps: list[dict[str, Any]] = []
        for _stage, key, label, _ in STAGES:
            mine = parts.get(key)
            if mine is None:
                continue
            told = set(mine.values())
            if WAITS in told:
                state = WAITS
            elif DONE in told:
                state = DONE
            else:
                state = NOT_ITS
            names = dict(PARTS.get(key, ()))
            steps.append(
                {
                    "key": key,
                    "label": label,
                    "state": state,
                    "waits": [names.get(p, label) for p, s in mine.items() if s == WAITS],
                }
            )
        its = [s for s in steps if s["state"] != NOT_ITS]
        at = next((s["key"] for s in its if s["state"] == WAITS), None)
        return {
            "steps": steps,
            "at": at,
            "left_out": {"why": out, "label": WHY[out]} if out else None,
            "done": sum(1 for s in its if s["state"] == DONE),
            "of": len(its),
        }

    # -- every work ------------------------------------------------------------------

    def count(self) -> dict[str, Any]:
        """How many works each step still has to look at, in one go over
        the catalogue: by step and by part, and how many went no further."""
        began = self.clock()
        marks = self.marks()
        waits: dict[str, dict[str, int]] = {}
        left: dict[str, int] = {}
        works = 0
        for item in self.service.library.all_items():
            if not self.applies(item):
                continue
            works += 1
            if works % BREATH_EVERY == 0:
                time.sleep(BREATH)
            if out := self.left_out(item, marks):
                left[out] = left.get(out, 0) + 1
            for key, parts in self._parts(item, marks).items():
                mine = waits.setdefault(key, {})
                for part, told in parts.items():
                    mine[part] = mine.get(part, 0) + (told == WAITS)
        steps: dict[str, Any] = {}
        for _stage, key, _label, _ in STAGES:
            counted = waits.get(key)
            if counted is None:
                continue
            # A part that runs only when he asks is told, not counted as
            # what the night has before it.
            asked = [
                part for part in counted if part in ELSEWHERE or not marks.texts.get(part, True)
            ]
            own = sum(n for part, n in counted.items() if part not in asked)
            steps[key] = {"waiting": own, "parts": counted, "asked": asked}
        log.info("way: %d works counted in %.1f s", works, self.clock() - began)
        return {"works": works, "left_out": left, "steps": steps}

    def waiting(self, wait: bool = False) -> dict[str, Any] | None:
        """The counts (:meth:`count`) as last made, made anew in the
        background when they are older than :data:`FRESH_FOR`; None while
        there are none yet. ``wait``: made here and now when stale."""
        with self._lock:
            kept = self._counted
            fresh = kept is not None and self.clock() - kept[0] < FRESH_FOR
            start = not fresh and not self._counting and not wait
            if start:
                self._counting = True
        if wait and not fresh:
            return self.recount()
        if start:
            threading.Thread(target=self._recount, name="way", daemon=True).start()
        return kept[1] if kept is not None else None

    def _recount(self) -> None:
        try:
            self.recount()
        except Exception:
            log.exception("way: counting")
        finally:
            with self._lock:
                self._counting = False

    def recount(self) -> dict[str, Any]:
        found = self.count()
        with self._lock:
            self._counted = (self.clock(), found)
        return found

    def view(self) -> list[dict[str, Any]]:
        """The steps for the app, each with what waits for it (None while
        not counted yet)."""
        counted = self.waiting()
        steps = (counted or {}).get("steps", {})
        found: list[dict[str, Any]] = []
        for _stage, key, label, about in STAGES:
            mine = steps.get(key)
            names = dict(PARTS.get(key, ()))
            found.append(
                {
                    "key": key,
                    "label": label,
                    "about": about,
                    "waiting": mine["waiting"] if mine else None,
                    "parts": [
                        {
                            "key": part,
                            # Not what the night has before it: told apart
                            # (the Polish texts written when a card opens).
                            "label": names.get(part, label)
                            + (
                                ELSEWHERE.get(part, " (na żądanie)")
                                if part in mine.get("asked", ())
                                else ""
                            ),
                            "waiting": n,
                        }
                        for part, n in (mine["parts"] if mine else {}).items()
                        if part in names
                    ],
                }
            )
        return found

    # -- the works someone just kept, at once ----------------------------------------

    def soon(self, item_ids: Iterable[str]) -> None:
        """The works just kept (a heart, a playlist) taken through their
        steps in the background, one after another."""
        with self._lock:
            for item_id in item_ids:
                if len(self._soon) >= SOON_QUEUE:
                    break
                self._soon[item_id] = None
            if self._going or not self._soon:
                return
            self._going = True
        threading.Thread(target=self._drain, name="way-soon", daemon=True).start()

    def _drain(self) -> None:
        while True:
            with self._lock:
                if not self._soon:
                    self._going = False
                    return
                item_id = next(iter(self._soon))
                del self._soon[item_id]
            try:
                self.now(item_id)
            except Exception:
                log.exception("way: %s through its steps", item_id)

    # -- the works just taken in, a group at a time -----------------------------------

    def through(
        self, item_ids: Iterable[str], quiet: Callable[[], bool] = lambda: True
    ) -> dict[str, int]:
        """A group of works just taken in through the steps that cost
        nothing, before more are drawn (Mateusz 2026-12-01: „czy kroki nie
        powinny iść dzieło po dziele?… po 10”): the copies of their artists
        looked for together, then each work's picture and its facts. What a
        step set aside (a copy, a detail) goes no further. What is paid for
        is asked after it (:meth:`asked_along`). How many works each step
        took; it ends between two works when ``quiet()`` says the time is
        over."""
        svc = self.service
        ids = list(item_ids)
        took: dict[str, int] = {}

        def here() -> list[Item]:
            found = (svc.library.get(item_id) for item_id in ids)
            return [i for i in found if i is not None and self.applies(i)]

        items = here()
        waits = [
            i
            for i in items
            if candidate(i) and artist_key(i.artist) and i.twins_seen < TWINS_VERSION
        ]
        if waits and quiet():
            try:
                svc.twins.look(
                    {artist_key(i.artist) for i in waits},
                    budget=GROUP_COPIES_FOR,
                    quiet=quiet,
                    downloads=len(waits),
                )
                took["copies"] = len(waits)
            except Exception:
                log.exception("way: a group's copies")
            items = here()
        facts = (
            ("medium", svc.media.known, svc.media.soon),
            ("holder", svc.holders.known, svc.holders.soon),
        )
        for item in items:
            if not quiet():
                break
            if item.detail_of or item.seen_as:
                continue  # a copy or a detail: its way ends here
            try:
                if svc.phone_crops.look_here(item) is not None:
                    took["picture"] = took.get("picture", 0) + 1
                    item = svc.library.get(item.id) or item
            except Exception as err:
                log.info("way: the picture of %s: %s", item.id, err)
            for part, known, look in facts:
                if known(item) is not None:
                    continue
                try:
                    look(item).result(GROUP_FACT_WAIT)
                    took[part] = took.get(part, 0) + 1
                except Exception as err:
                    log.info("way: %s of %s: %s", part, item.id, err)
        return took

    def now(self, item_id: str) -> list[str]:
        """One work through the steps it waits for, in their order, now;
        which were taken. The gatekeeper is the night's alone (what someone
        kept it never sets aside)."""
        svc = self.service
        item = svc.library.get(item_id)
        if item is None or not self.applies(item):
            return []
        took: list[str] = []
        marks = self.marks()
        parts = self._parts(item, marks)

        def waits(key: str, part: str) -> bool:
            return parts.get(key, {}).get(part) == WAITS

        if waits("copies", "copies"):
            svc.twins.look({artist_key(item.artist)})
            took.append("copies")
            item = svc.library.get(item_id) or item
            parts = self._parts(item, self.marks())
        if waits("picture", "picture") and svc.phone_crops.look_here(item) is not None:
            took.append("picture")
            item = svc.library.get(item_id) or item
        for part, look in (("medium", svc.media.soon), ("holder", svc.holders.soon)):
            if waits("facts", part):
                try:
                    look(item).result(STEP_WAIT)
                    took.append(part)
                except Exception as err:
                    log.info("way: %s of %s: %s", part, item_id, err)
        for kind, _ in PARTS["texts"]:
            if waits("texts", kind):
                try:
                    svc.ai.need_now(item_id, kind).result(STEP_WAIT)
                    took.append(kind)
                except Exception as err:
                    log.info("way: %s of %s: %s", kind, item_id, err)
        if took:
            log.info("way: %s through %s", item_id, ", ".join(took))
        return took

    def asked_along(self, ids: Collection[str], night: Night) -> None:
        """After a group of new works ``ids``: what is paid for asked about
        them through the Batch API, ten after ten (Mateusz 2026-12-01:
        „batch przecież też możemy puszczać co 10 dzieł, prawda?”), the
        gatekeeper before the judge of copies as at night. An answer takes
        minutes: none is waited for. What ended meanwhile is put in, and
        the next order has every work that came since the last (one batch
        each at a time). Then their keywords („Słowa kluczowe róbmy w
        ramach pytań wysyłanych co 10”), once neither has a question about
        the work open, so that none is paid for what one of them sets
        aside. Each only in a run that has the task itself, which asks
        what is left when its turn comes; a new work's Polish text is
        ordered once somebody keeps or sees it, as ever."""
        if night.idle:
            return
        if self._along_run is not night.stop:
            self._along_run, self._along = night.stop, {}
        svc = self.service
        for name, job in (("gatekeeper", svc.gatekeeper), ("twins judge", svc.twins_judge)):
            if name not in night.names:
                continue
            waits = self._along.setdefault(name, [])
            waits.extend(ids)
            try:
                if job.along(frozenset(waits), night):
                    waits.clear()
            except Exception:
                log.exception("way: %s asked along the way", name)
        if TEXTS_TASK in night.names:
            self._along.setdefault(KEYWORDS, []).extend(ids)
            self.texts_left()

    def texts_left(self) -> int:
        """The keywords of the run's new works that wait for them, but for
        those the gatekeeper or the judge of copies still has a question
        about (they wait on); how many were ordered. After each group, and
        once more when the texts' own turn comes."""
        waits = self._along.get(KEYWORDS)
        if not waits:
            return 0
        svc = self.service
        held: set[str] = set()
        for name, job in (("gatekeeper", svc.gatekeeper), ("twins judge", svc.twins_judge)):
            held.update(self._along.get(name, ()))
            try:
                held |= job.open_for()
            except Exception:
                log.exception("way: what %s has open", name)
        ready = [i for i in waits if i not in held]
        if not ready:
            return 0
        waits[:] = [i for i in waits if i in held]
        try:
            sent = svc.leftover.texts_along(KEYWORDS, ready)
        except Exception:
            log.exception("way: the keywords of a group")
            return 0
        if sent:
            log.info("way: the keywords of %d new works ordered", sent)
        return sent
