"""The server's night: heavy work in one queue while nobody looks.

The server is one Python process: work that goes through the whole
catalogue takes its time from the app's requests (at the app's start they
waited for each other up to 16 s, 2026-11-02). And every change of the
catalogue makes what was worked out from it (playlists' counts, Discover's
cards, the frame's line) stale, to be worked out again when someone looks.

So (Mateusz, 2026-11-02): the work that changes the catalogue or goes
through it whole runs at night, one task after another; by day the server
works out only what someone opens or changes. A task waits while the app is
in use or a picture goes to the frame, and the log says how long each took
("night: <task> in <n> s"). A night missed (the NAS off) is made up a few
minutes after the start, with the same waits.

The owner can also start the tasks by day (Konfiguracja → Zadania nocne,
Mateusz 2026-11-10): one of them or the whole night, at once, without
waiting for the app to be left alone; one run at a time, the night's
included.
"""

from __future__ import annotations

import logging
import threading
import time
from collections.abc import Callable
from concurrent.futures import TimeoutError as FutureTimeout
from dataclasses import dataclass, field, replace
from datetime import UTC, date, datetime, timedelta
from datetime import time as clock
from typing import TYPE_CHECKING, Any
from zoneinfo import ZoneInfo

if TYPE_CHECKING:
    from .service import FrameService

log = logging.getLogger(__name__)

#: The night's work starts at this time of the frame's time zone ...
#: (midnight to seven since 2026-12-09, Mateusz 19:57 UTC: „Zaczyna noc o
#: północy i niech trwa do 7:00 to da nam więcej czasu.”; it was 1:30 to
#: 6:00, and the longer catalogue left the tidying for the next night)
NIGHT_START = clock(0, 0)
#: ... and what is not done by this time waits for the next night.
NIGHT_END = clock(7, 0)
#: Since 2026-12-09 the owner sets the night's hours (Konfiguracja →
#: Zadania; Mateusz 20:11 UTC: „Dodaj w konfiguracji ustawienie okna
#: (godzin) nocy. Czas na zadania dziel proporcjonalnie.”): kept here, the
#: two above are their default. A night may go past midnight.
HOURS_KEY = "night_hours"
#: The tasks' parts of the night (:data:`CATALOGUE_FOR`, :data:`CLASSICS_FOR`,
#: :data:`PRINTED_FOR`, :data:`KEPT_FOR`) are for a night this long; a
#: night set longer or shorter gives each its share of it.
NIGHT_FOR = 7 * 3600.0
#: A night set is this long at least and at most (seconds).
NIGHT_LEAST, NIGHT_MOST = 2 * 3600.0, 12 * 3600.0
#: A task waits while the app was used this recently (seconds) ...
QUIET_FOR = 120.0
#: ... looking again this often.
QUIET_LOOK = 10.0
#: A night missed is made up this long after a start (seconds) ...
CATCH_UP_AFTER = 300.0
#: ... taking this long at most.
CATCH_UP_FOR = timedelta(hours=2)
#: The night last worked through (its date: the day it began).
DONE_KEY = "night_done"
#: Each task's last run: when, how long, how it ended (by task name).
RUNS_KEY = "night_runs"
#: Tasks started by day run this long at most.
ASKED_FOR = timedelta(hours=2)
#: The tasks the last night did not get to (their names).
LEFT_KEY = "night_left"
#: The package of the tidying (:data:`GROUPS`): its batches are ordered
#: before its first task, and those of its tasks the last night did not get
#: to go first the next.
TIDYING = "duplicates"
#: New works are taken in for this long a night at most (seconds; the
#: batch under way is finished). Mateusz 2026-11-11, after the audit: on
#: 2026-11-11 the catalogue took 1 h 43 min of the night and the copies got
#: five minutes, so it had three quarters of an hour, after the tidying.
#: Since 2026-11-30 ("Wdrażamy zgodnie z Twoją rekomendacją") the new works
#: come first and only at night, two hours at most: what comes in goes
#: through the steps after it the same night (:data:`STAGES`), and what
#: is worked out from the catalogue has its own time kept (:data:`KEPT_FOR`).
#: Two hours and forty minutes since 2026-12-01 21:22 UTC (his choice, "Tak,
#: 2 h 40 min od razu"): the forty minutes the night's cut had, which is gone.
#: Three hours and forty minutes since 2026-12-08 22:08 UTC ("tak.", to the
#: museums' indexes read by day alone and their night given to new works);
#: the night (then 1:30 to 6:00) without them took some three hours.
#: Six hours of the seven since 2026-12-10 07:46 UTC ("Tak. Wykorzystajmy
#: ten czas."): the night of 0:00 to 7:00 was over at 4:01, all the rest
#: done in its last sixteen minutes after 654 new works.
#: Five and a half since 2026-12-17: at six, a batch running over and a
#: restart left the night's last half hour (:data:`KEPT_FOR`) alone after
#: it, and the steps between (twins judge, sharper copies, printed…) waited
#: two nights.
CATALOGUE_FOR = 330 * 60.0
#: The classics' share of the night (classics.py), at most.
CLASSICS_FOR = 20 * 60.0
#: Sharper copies are looked for, at night, for this many next pictures.
SHARPER_AHEAD = 20
#: Works shown in an art archive's old photograph (Foto Marburg's faded
#: slides) looked at for another copy in one night, at most.
ARCHIVES_A_NIGHT = 40
#: One look for a sharper copy takes this long at most (seconds).
SHARPER_WAIT = 600.0
#: The kept pictures are looked through for printed screens (once for each
#: ``sharper.PRINTED_VERSION``) for this long a night at most; it goes on
#: where it stopped. Without it the look took the whole night twice
#: (3 h 44 min on 2026-11-27, 3 h 52 min on 2026-11-30) and sixteen tasks
#: after it never began: the copies, the crops, Odkrywaj's cards,
#: Propozycje dnia, the new works.
PRINTED_FOR = 30 * 60.0

#: Works whose museum is looked up in one night, at most ...
HOLDERS_A_NIGHT = 300
#: ... each taking this long at most (seconds).
HOLDER_WAIT = 60.0

#: Works whose technique is looked up in one night, at most ...
MEDIA_A_NIGHT = 600
#: ... each taking this long at most (seconds).
MEDIUM_WAIT = 60.0

#: The steps every work goes through, in this order (Mateusz 2026-11-30:
#: "ciąg logiczny prac … logika procesowania każdego dzieła krok po kroku
#: była spójna, logiczna i oszczędna"): what costs nothing first, so that
#: nothing is paid for a work a step before would have left out. Each
#: night task is one step's (:attr:`NightTask.stage`); the night runs them
#: in the order of :func:`tasks`, which is this one.
BEFORE, INTAKE, COPIES, SELECTION, PICTURE, FACTS, TEXTS, DISCOVER, BESIDE = range(9)
#: key, name, what it does: for the app (Konfiguracja → Zadania).
STAGES: list[tuple[int, str, str, str]] = [
    (
        INTAKE,
        "intake",
        "Nowe dzieła",
        "Klasyka, losowania z muzeów, to, co pokazał Szukaj i co dobrały playlisty. "
        "Wylosowane dzieła od razu przechodzą kopie, obraz i fakty, po 10.",
    ),
    (
        COPIES,
        "copies",
        "Kopie i detale",
        "Czy to nowe dzieło, czy kopia albo fragment tego, co już jest.",
    ),
    (
        SELECTION,
        "selection",
        "Selekcja",
        "Znaczki, strony tekstu i zdjęcia sal odkładane na bok.",
    ),
    (
        PICTURE,
        "picture",
        "Obraz",
        "Lepsza kopia, raster druku, oryginały Twoich dzieł. Kadr robi telefon, "
        "a nowym dziełom serwer w ich dziesiątce.",
    ),
    (FACTS, "facts", "Fakty", "Technika, muzeum i miasto, kim jest artysta."),
    (TEXTS, "texts", "Opisy", "Słowa kluczowe i polskie opisy."),
    (
        DISCOVER,
        "discover",
        "Odkrywaj i ramka",
        "Kopie razem, liczniki playlist, karty, Propozycje dnia, kolejka ramki, Studium dnia.",
    ),
]
#: What is worked out from the catalogue (:data:`DISCOVER`) has this much
#: of the night kept for it, whatever the steps before it took: on
#: 2026-11-27 and 2026-11-30 one task took the whole night, and the morning
#: had no new Propozycje dnia and no new cards in Odkrywaj.
KEPT_FOR = 30 * 60.0

#: The whole way run by day lasts as long as he chose (Mateusz 2026-12-01:
#: „wskazując czas na jaki chcę puścić kolejkę prac i na tej podstawie
#: dobrać ilość dzieł”): one of these, seconds. Asked for with no length
#: (an older app): :data:`ASKED_FOR`.
LENGTHS = (30 * 60, 3600, 2 * 3600, 4 * 3600)
#: Where each step of such a run ends, as a part of its length, whatever the
#: steps before took; the texts and what is worked out from the catalogue
#: have the rest. The new works have three quarters: they go through their
#: copies, picture and facts as they come, ten at a time (``Way.through``;
#: Mateusz 2026-12-01: „po 10”), and the steps after them take up the works
#: that waited before. Without the parts the draws, which may take two
#: hours of a night, took the whole of a run by day and nothing came after.
ENDS = {BEFORE: 0.75, INTAKE: 0.75, COPIES: 0.79, SELECTION: 0.80, PICTURE: 0.87, FACTS: 0.92}
#: The texts and what is worked out from the catalogue have this long at
#: least at such a run's end (2026-12-01: they took six minutes).
LAST_FOR = 6 * 60.0
#: A new work takes about this long to come and go through its copies,
#: picture and facts, seconds, until the server has measured its own pace
#: (:data:`PACE_KEY`): the draws alone took 4 to 6 seconds a work on
#: 2026-12-01, a cut 3 to 5.
WORK_FOR = 11.0
#: Library state: the seconds a new work's way took in the last batches.
PACE_KEY = "night: seconds a new work's way"
#: Fewer works say nothing of the pace.
PACE_FROM = 20


def ends_in(seconds: float) -> dict[int, float]:
    """How far into a run of the whole way of ``seconds`` each step's part
    of it ends (:data:`ENDS`, drawn together where the run is short, so
    that its last part is :data:`LAST_FOR` long)."""
    last = min(max(seconds * (1 - ENDS[FACTS]), LAST_FOR), seconds / 2)
    by = (seconds - last) / (ENDS[FACTS] * seconds)
    return {stage: part * by * seconds for stage, part in ENDS.items()}


def works_in(seconds: float, each: float = WORK_FOR) -> int:
    """About how many new works a run of the whole way of ``seconds`` takes
    in and through their way, to the nearest ten: its first step's time at
    ``each`` seconds a work. The time is what such a run keeps to; this is
    what to expect."""
    return max(10, round(ends_in(seconds)[INTAKE] / each / 10) * 10)


def pace(library: Any) -> float:
    """Seconds a new work takes to come and go through its way, as last
    measured."""
    try:
        kept = float(library.get_state(PACE_KEY, None) or WORK_FOR)
    except (TypeError, ValueError):
        kept = WORK_FOR
    return min(max(kept, 1.0), 120.0)


def paced(library: Any, seconds: float, works: int) -> None:
    """The groups of a batch of the draws took ``seconds`` for ``works``,
    their way with them: the pace kept is half what it was and half
    this."""
    if works < PACE_FROM or seconds <= 0:
        return
    library.set_state(PACE_KEY, round((pace(library) + seconds / works) / 2, 2))


#: By day too, while nobody uses the app (Mateusz 2026-11-30: „gdy nikt nie
#: korzysta z aplikacji, to serwer kadruje w tle? co jeszcze mógłby tak
#: robić?”): the steps that cost nothing and have many works waiting
#: (:attr:`NightTask.idle`) go on in the background once the app has asked
#: nothing for this long (s), and stop at the app's first question.
IDLE_AFTER = 600.0
#: How often it is looked whether the background may work (s).
IDLE_LOOK = 60.0
#: One task's turn of a go in the background, at most (s).
IDLE_SLICE = 15 * 60.0
#: The rest after a go, and after one that found nothing to do (s).
IDLE_REST, IDLE_REST_EMPTY = 300.0, 3600.0
#: No go begins this near the night (s): the night's own run is not kept
#: waiting.
IDLE_BEFORE_NIGHT = 20 * 60.0
#: A run the owner asked for waits this long for the background's go to
#: stop (s; it stops after the work it is at).
IDLE_GIVES_WAY = 180.0

#: When the app last asked the server something (time.monotonic()).
_last_used = float("-inf")


def used() -> None:
    """The app asked the server something: the night's work waits."""
    global _last_used
    _last_used = time.monotonic()


def idle_for() -> float:
    """Seconds since the app last asked the server something."""
    return time.monotonic() - _last_used


#: The app's questions being answered right now (counted on the event loop).
_answering = 0
#: How long the start's work stands back for them at one go, seconds.
GIVE_WAY = 3.0


def answering(by: int) -> None:
    """One more (1) or one fewer (-1) of the app's questions is being
    answered."""
    global _answering
    _answering += by


def give_way(longest: float = GIVE_WAY) -> None:
    """Called by work nobody waits for, between its pieces: it rests while
    one of the app's questions is being answered (``longest`` s at most; an
    answer still streaming does not count). Two threads at work each get
    half of the processor, so a list asked for during Discover's round of
    cards after a start took twice its time (2026-11-14)."""
    until = time.monotonic() + longest
    while _answering > 0 and time.monotonic() < until:
        time.sleep(0.05)


@dataclass
class Night:
    """One night's run, as its tasks see it."""

    stop: threading.Event
    #: Until when (time.monotonic()).
    deadline: float
    #: Something else that must not be slowed down (a picture going to the frame).
    busy: Callable[[], bool] = lambda: False
    took: dict[str, float] = field(default_factory=dict)
    #: What each task done answered, in their order.
    did: list[object] = field(default_factory=list)
    #: Started by the owner by day: the app in use does not hold it up.
    asked: bool = False
    #: How many new works he asked for (a run started by day, "Nowe
    #: dzieła"); None: as many as the night takes.
    works: int | None = None
    #: A go in the background by day (:data:`IDLE_AFTER`): it does not wait
    #: for the app to be left alone, it ends when the app is used.
    idle: bool = False
    #: The names of the run's tasks: what is paid for is asked about the
    #: new works along the way only in a run that has its task too.
    names: frozenset[str] = frozenset()

    def open(self) -> bool:
        """Whether there is time left for more work."""
        if self.idle and (idle_for() < QUIET_FOR or self.busy()):
            self.stop.set()  # the app is in use again: the go is over
        return not self.stop.is_set() and time.monotonic() < self.deadline

    def quiet(self) -> bool:
        """Waits until nobody uses the app (but for a run the owner asked
        for) and nothing goes to the frame; False when the night ended
        meanwhile. A go in the background does not wait: False as soon as
        the app is used."""
        while self.open():
            if (self.asked or idle_for() >= QUIET_FOR) and not self.busy():
                return True
            self.stop.wait(QUIET_LOOK)
        return False

    def sleep(self, seconds: float) -> bool:
        """Waits ``seconds``; False when stopped."""
        return not self.stop.wait(seconds)

    def before(self, seconds: float) -> Night:
        """This night ending ``seconds`` before its end, for a task that
        leaves the night's last part to others (:data:`KEPT_FOR`)."""
        return replace(self, deadline=self.deadline - seconds)

    def until(self, end: float | None) -> Night:
        """This night ending at ``end`` (time.monotonic()) at the latest,
        for a step of a run with its own part of the time (:data:`ENDS`)."""
        if end is None:
            return self
        return replace(self, deadline=min(self.deadline, end))

    def within(self, seconds: float | None) -> Night:
        """This night as a task sees it that may take ``seconds`` of it at
        most (None: as long as the night lasts)."""
        if seconds is None:
            return self
        return replace(self, deadline=min(self.deadline, time.monotonic() + seconds))


@dataclass
class NightTask:
    name: str
    run: Callable[[Night], object]
    #: What the app calls it (Konfiguracja → Zadania nocne).
    label: str = ""
    #: Asks Claude (through the Batch API, at the owner's key's cost).
    paid: bool = False
    #: Its package in the app (:data:`GROUPS`).
    group: str = ""
    #: Seconds of the night it may take at most (None: what is left).
    budget: float | None = None
    #: Orders its batch before the tidying's first task (the night's own
    #: run only), so that the answer is there when its turn comes.
    ahead: Callable[[], object] | None = None
    #: The step of a work's way it is (:data:`STAGES`); :data:`BEFORE` and
    #: :data:`BESIDE` for what is no step of it.
    stage: int = BESIDE
    #: The step Zadania lists it under when it is no step of a work's way
    #: (Mateusz 2026-11-30: „czy sekcje „obok ciągu” da się może wpleść w
    #: nasze 7 kroków?”): shown there beside the step's own tasks, run at
    #: night in its own place and not by the step's "Uruchom teraz".
    shown: int | None = None
    #: Goes on by day in the background while nobody uses the app
    #: (:data:`IDLE_AFTER`): asks nobody who is paid, and stops between two
    #: works (``night.quiet()``).
    idle: bool = False
    #: Runs in the night's own run; False: by day in the background alone,
    #: or when the owner asks (the museums' indexes since 2026-12-08).
    night: bool = True


#: The tasks' packages in Konfiguracja → Zadania nocne, each started at once
#: (Mateusz 2026-11-11: "pakiety działań, np. związanych z duplikatami,
#: utrzymaniem katalogu, bo teraz lista jest długa"): key, name, what it does.
GROUPS: list[tuple[str, str, str]] = [
    (
        "catalogue",
        "Utrzymanie katalogu",
        "Nowe dzieła, porządki w plikach, kopie razem, ostrzejsze kopie i oryginały Twoich dzieł.",
    ),
    (
        "duplicates",
        "Powtórki i jakość",
        "Powtórki i detale, sędzia powtórek i strażnik katalogu. "
        "Najpierw Ulubione, playlisty i Odkrywaj.",
    ),
    (
        "descriptions",
        "Opisy i fakty",
        "Polskie teksty i słowa kluczowe, kim są artyści, gdzie wiszą dzieła, miasta i miejsca.",
    ),
    (
        "discover",
        "Odkrywaj i ramka",
        "Studium dnia, Dziś dla Ciebie, karty Odkrywaj, Propozycje dnia, playlisty, "
        "kolejka ramki i urodziny artystów.",
    ),
    (
        "indexes",
        "Spisy muzeów",
        "Lokalne spisy kolekcji (Met, NGA, Luwr, Rijksmuseum i inne), "
        "odświeżane, gdy przyjdzie pora.",
    ),
]


_STAGE_KEYS = {stage: key for stage, key, _, _ in STAGES}


@dataclass
class Run:
    """The tasks running now, at night or asked for by day."""

    tasks: list[str]
    asked: bool
    started_at: str  # ISO, UTC
    stop: threading.Event = field(default_factory=threading.Event)
    current: str | None = None
    done: list[str] = field(default_factory=list)
    #: New works he asked for (:attr:`Night.works`).
    works: int | None = None
    #: A go in the background by day (:attr:`Night.idle`).
    idle: bool = False
    #: The whole way run by day: how long it may last, each step its part
    #: (:data:`ENDS`); None for a run of chosen tasks and for the night's.
    seconds: float | None = None


@dataclass
class Done:
    """A task's answer told in words for the app ("41 kopii, 14 detali"),
    with how many it did."""

    count: int
    text: str


def _outcome(value: object) -> dict[str, Any]:
    """A task's answer as the app shows it: how many it did (``count``,
    for an int) and whether it found nothing to do (False or 0); a
    :class:`Done` says it in words too (``summary``)."""
    if isinstance(value, Done):
        return {"count": value.count, "nothing": value.count == 0, "summary": value.text}
    count = value if isinstance(value, int) and not isinstance(value, bool) else None
    return {"count": count, "nothing": value is False or count == 0}


def plural(n: int, one: str, few: str, many: str) -> str:
    """ "1 kopia", "3 kopie", "5 kopii": a count with its Polish form."""
    if n == 1:
        return f"{n} {one}"
    if n % 10 in (2, 3, 4) and n % 100 not in (12, 13, 14):
        return f"{n} {few}"
    return f"{n} {many}"


def _listed(parts: list[object], empty: str) -> str:
    """The parts said (a count of 0 or none left out), else ``empty``."""
    return ", ".join(p for p in parts if isinstance(p, str) and p) or empty


class NightQueue:
    def __init__(
        self,
        service: FrameService,
        tasks: list[NightTask],
        now: Callable[[], datetime] | None = None,
    ) -> None:
        self.service = service
        self.tasks = tasks
        self._now = now or (lambda: datetime.now(self.tz()))
        self._stop = threading.Event()
        #: One run at a time: the night's, one the owner asked for, or a
        #: go in the background.
        self._running = threading.Lock()
        self.current: Run | None = None
        #: When the background may next work (time.monotonic()).
        self._idle_from = 0.0

    def tz(self) -> ZoneInfo:
        return self.service.player.settings.tz()

    # -- when ----------------------------------------------------------------

    def hours(self) -> tuple[clock, clock]:
        """The night's start and end the owner set (:data:`HOURS_KEY`)."""
        kept = self.service.library.get_state(HOURS_KEY, None)
        if isinstance(kept, dict):
            try:
                return _hhmm(str(kept["start"])), _hhmm(str(kept["end"]))
            except (KeyError, ValueError):
                pass
        return NIGHT_START, NIGHT_END

    def set_hours(self, start: str, end: str) -> None:
        """The night from ``start`` to ``end`` (HH:MM, the frame's time);
        ValueError when it is not :data:`NIGHT_LEAST` to :data:`NIGHT_MOST`
        long."""
        begins, ends = _hhmm(start), _hhmm(end)
        if not NIGHT_LEAST <= _span(begins, ends) <= NIGHT_MOST:
            raise ValueError("noc trwa od 2 do 12 godzin")
        self.service.library.set_state(
            HOURS_KEY, {"start": begins.strftime("%H:%M"), "end": ends.strftime("%H:%M")}
        )

    def length(self) -> float:
        """How long the night is, seconds."""
        return _span(*self.hours())

    def share(self) -> float:
        """The night set as a part of :data:`NIGHT_FOR`: each task's part
        of it grows or shrinks with it."""
        return self.length() / NIGHT_FOR

    def began(self, now: datetime) -> datetime:
        """When the night that began last began."""
        start = datetime.combine(now.date(), self.hours()[0], now.tzinfo)
        return start if start <= now else start - timedelta(days=1)

    def last_night(self, now: datetime) -> date:
        """The night that began last (its date)."""
        return self.began(now).date()

    def until_next(self, now: datetime) -> float:
        """Seconds until the next night begins."""
        return (self.began(now) + timedelta(days=1) - now).total_seconds()

    def left(self, now: datetime) -> float:
        """Seconds left of tonight's work (0 by day)."""
        end = self.began(now) + timedelta(seconds=self.length())
        return max((end - now).total_seconds(), 0.0)

    def missed(self, now: datetime) -> bool:
        """The last night was not worked through (the server was off)."""
        done = self.service.library.get_state(DONE_KEY, "")
        return done < self.last_night(now).isoformat()

    # -- running ---------------------------------------------------------------

    def run(self) -> None:
        """Makes up a missed night a few minutes after the start, then works
        every night."""
        if self._stop.wait(CATCH_UP_AFTER):
            return
        threading.Thread(target=self.background, name="night-idle", daemon=True).start()
        now = self._now()
        if self.missed(now):
            seconds = self.left(now) or CATCH_UP_FOR.total_seconds()
            self.work(self.last_night(now), seconds)
        while not self._stop.wait(self.until_next(self._now())):
            now = self._now()
            self.work(self.last_night(now), self.left(now) or 60.0)

    def work(self, night_of: date, seconds: float) -> Night:
        """Every task once, while there is time; tonight is then done. A run
        the owner asked for is waited for first."""
        deadline = time.monotonic() + seconds  # not moved by a run waited for
        with self._running:
            tasks = [t for t in self.in_turn() if t.night]
            run = Run([t.name for t in tasks], asked=False, started_at=_utc_now())
            night = self._go(run, tasks, deadline)
            if not self._stop.is_set():
                self.service.library.set_state(DONE_KEY, night_of.isoformat())
        return night

    # -- by day, in the background -------------------------------------------------

    def background(self) -> None:
        """By day, while nobody uses the app: a go of the free steps every
        so often (:data:`IDLE_AFTER`)."""
        while not self._stop.wait(IDLE_LOOK):
            if self.idle_due(self._now()):
                self.work_idle()

    def idle_due(self, now: datetime) -> bool:
        """Whether a go in the background may begin: the app left alone
        long enough, nothing going to the frame, no run under way, the
        night neither on nor about to begin, and the last go rested."""
        return (
            idle_for() >= IDLE_AFTER
            and time.monotonic() >= self._idle_from
            and self.current is None
            and not self.service.player.busy
            and not self.left(now)
            and self.until_next(now) > IDLE_BEFORE_NIGHT
        )

    def work_idle(self) -> Night | None:
        """One go in the background: each free task its turn
        (:data:`IDLE_SLICE` at most), until the app is used; None when
        another run goes on."""
        tasks = [t for t in self.tasks if t.idle]
        if not tasks or not self._running.acquire(blocking=False):
            return None
        try:
            seconds = min(
                len(tasks) * IDLE_SLICE, self.until_next(self._now()) - IDLE_BEFORE_NIGHT / 2
            )
            run = Run([t.name for t in tasks], asked=False, started_at=_utc_now(), idle=True)
            night = self._go(run, tasks, time.monotonic() + seconds)
            did = sum(_outcome(result).get("count") or 0 for result in night.did)
            self._idle_from = time.monotonic() + (IDLE_REST if did else IDLE_REST_EMPTY)
            return night
        finally:
            self._running.release()

    def in_turn(self) -> list[NightTask]:
        """The night's tasks in tonight's order: the tidying's tasks the
        last night did not get to take the places of those it did (a night
        cut short would else give every night to the first of them)."""
        left = set(self.service.library.get_state(LEFT_KEY, []) or [])
        tidying = [t for t in self.tasks if t.group == TIDYING]
        waiting = [t for t in tidying if t.name in left]
        if not waiting or len(waiting) == len(tidying):
            return list(self.tasks)
        turns = iter(waiting + [t for t in tidying if t.name not in left])
        return [next(turns) if t.group == TIDYING else t for t in self.tasks]

    def stage_tasks(self, key: str) -> list[str]:
        """The names of the tasks of the step ``key`` (:data:`STAGES`), in
        the night's order; unknown: ValueError."""
        stage = next((stage for stage, known, _, _ in STAGES if known == key), None)
        if stage is None:
            raise ValueError(key)
        return [t.name for t in self.tasks if t.stage == stage]

    def start(
        self,
        names: list[str] | None = None,
        works: int | None = None,
        seconds: float | None = None,
    ) -> Run | None:
        """The tasks ``names`` (all of them, in the night's order, for None)
        started now, in the background, without waiting for the app to be
        left alone; None while a run goes on. Unknown names: ValueError.
        ``works``: how many new works to take in, about. ``seconds``: how
        long the run may last (:data:`ASKED_FOR` for None); the whole way
        gives each step its part of that (:data:`ENDS`), and its draws take
        in what comes in theirs (about :func:`works_in`)."""
        known = {t.name: t for t in self.tasks}
        unknown = [n for n in names or [] if n not in known]
        if unknown:
            raise ValueError(", ".join(unknown))
        if names is None:
            chosen = list(self.tasks)
        else:
            wanted = set(names)
            chosen = [t for t in self.tasks if t.name in wanted]
        # A go in the background gives way: it stops after the work it is
        # at, and this run begins then.
        under_way = self.current
        waits = under_way is not None and under_way.idle
        if under_way is not None and waits:
            under_way.stop.set()
        elif not self._running.acquire(blocking=False):
            return None
        lasts = float(seconds) if seconds else ASKED_FOR.total_seconds()
        whole = names is None
        run = Run(
            [t.name for t in chosen],
            asked=True,
            started_at=_utc_now(),
            works=works,
            seconds=lasts if whole else None,
        )
        self.current = run

        def go() -> None:
            from .library.hosts import ASKED_NOW, asking_for

            if waits and not self._running.acquire(timeout=IDLE_GIVES_WAY):
                log.warning("night: the background's work did not stop, %s not run", run.tasks)
                if self.current is run:
                    self.current = None
                return
            self.current = run
            try:
                # Asked for now: the museums are not held back for the app.
                with asking_for(ASKED_NOW):
                    self._go(run, chosen, time.monotonic() + lasts)
            finally:
                self._running.release()

        log.info(
            "night: %s asked for now, for %.0f min", ", ".join(run.tasks) or "nothing", lasts / 60
        )
        threading.Thread(target=go, name="night-now", daemon=True).start()
        return run

    def cancel(self) -> bool:
        """Stops a run the owner asked for after its current task's step;
        False when none goes on (the night's own goes on)."""
        run = self.current
        if run is None or not run.asked:
            return False
        run.stop.set()
        return True

    def _go(self, run: Run, tasks: list[NightTask], deadline: float) -> Night:
        self.current = run
        stop = run.stop
        if self._stop.is_set():
            stop.set()
        night = Night(
            stop,
            deadline,
            busy=lambda: self.service.player.busy,
            asked=run.asked,
            works=run.works,
            idle=run.idle,
            names=frozenset(t.name for t in tasks),
        )
        started = time.monotonic()
        own = not run.asked and not run.idle  # the night's own run
        ordered = not own  # by day each task orders its own
        left: list[str] = []
        try:
            # The night's own run keeps its last part for what is worked
            # out from the catalogue, when any of that is to come.
            keeps = own and any(t.stage == DISCOVER for t in tasks)
            share = self.share() if own else 1.0
            early = night.before(KEPT_FOR * share) if keeps else night
            # The whole way by day: where each step's part of the time ends.
            ends = (
                {stage: started + off for stage, off in ends_in(run.seconds).items()}
                if run.seconds
                else {}
            )
            for at, task in enumerate(tasks):
                if not night.quiet():
                    if run.idle:
                        log.info("night: the background's work stops before %s", task.name)
                    else:
                        log.info("night: %s and the rest left for the next night", task.name)
                    left += [t.name for t in tasks[at:]]
                    break
                # The texts are an order through the Batch API, sent in
                # seconds: they go in the kept part too. On 2026-12-01 the
                # steps before them ended a second after it began, and no
                # keyword was ordered that night.
                if task.stage < TEXTS and not early.open():
                    log.info("night: %s left for the next night", task.name)
                    left.append(task.name)
                    continue
                end = ends.get(task.stage)
                if end is not None and time.monotonic() >= end:
                    log.info("night: %s not run, its step's time is over", task.name)
                    left.append(task.name)
                    continue
                if not ordered and task.group == TIDYING:
                    ordered = True
                    self._order_ahead(tasks[at:])
                run.current = task.name
                began = time.monotonic()
                grouped = _groupings(self.service)
                failed = False
                result: object = None
                try:
                    mine = early if task.stage < DISCOVER else night
                    budget = task.budget
                    if budget is not None:  # its share of the night set
                        budget *= share
                    if run.idle:  # each its turn of the go
                        budget = min(budget or IDLE_SLICE, IDLE_SLICE)
                    result = task.run(mine.until(end).within(budget))
                except Exception:
                    failed = True
                    log.exception("night: %s failed", task.name)
                night.took[task.name] = took = time.monotonic() - began
                again = _regrouped(self.service, grouped)
                log.info("night: %s in %.1f s%s", task.name, took, again)
                run.done.append(task.name)
                night.did.append(result)
                if run.idle and not _outcome(result).get("count"):
                    continue  # nothing done in the background: nothing to tell
                self._remember(task.name, took, failed, result, run.asked, run.idle)
            if own:
                self.service.library.set_state(LEFT_KEY, left)
            if not stop.is_set():
                log.info("night: done in %.0f s", time.monotonic() - started)
        finally:
            run.current = None
            if self.current is run:
                self.current = None
        return night

    @staticmethod
    def _order_ahead(tasks: list[NightTask]) -> None:
        """The batches of the tasks to come ordered now: their answers are
        there by the time the pictures have been looked at."""
        for task in tasks:
            if task.ahead is None:
                continue
            try:
                task.ahead()
            except Exception:
                log.exception("night: %s could not order ahead", task.name)

    def _remember(
        self, name: str, took: float, failed: bool, result: object, asked: bool, idle: bool = False
    ) -> None:
        library = self.service.library
        runs = dict(library.get_state(RUNS_KEY, {}) or {})
        runs[name] = {
            "at": _utc_now(),
            "took": round(took, 1),
            "failed": failed,
            **_outcome(result),
            # A go in the background is no night's run either: "asked" for
            # the apps that tell only the two apart.
            "asked": asked or idle,
            "idle": idle,
        }
        library.set_state(RUNS_KEY, runs)

    def view(self) -> dict[str, Any]:
        """The tasks for the app: their order and last runs, what runs now
        and when the night is."""
        runs = self.service.library.get_state(RUNS_KEY, {}) or {}
        run = self.current
        if run is not None and run.idle:
            # Over by the time the app shows it: the app's question ends it.
            run = None
        way = getattr(self.service, "way", None)
        waiting = {s["key"]: s for s in way.view()} if way is not None else {}
        return {
            "tasks": [
                {
                    "name": t.name,
                    "label": t.label or t.name,
                    "paid": t.paid,
                    "group": t.group or None,
                    "stage": _STAGE_KEYS.get(t.stage),
                    "last": runs.get(t.name),
                }
                for t in self.tasks
            ],
            "stages": [
                {
                    "key": key,
                    "label": label,
                    "about": about,
                    "tasks": [t.name for t in self.tasks if t.stage == stage],
                    # No steps of a work's way, listed with this one.
                    "beside": [t.name for t in self.tasks if t.shown == stage],
                    # What waits for the step, and for its parts (way.py);
                    # None while not counted yet.
                    "waiting": waiting.get(key, {}).get("waiting"),
                    "parts": waiting.get(key, {}).get("parts", []),
                }
                for stage, key, label, about in STAGES
            ],
            # The tasks the last night did not get to.
            "left": list(self.service.library.get_state(LEFT_KEY, []) or []),
            "groups": [
                {
                    "key": key,
                    "label": label,
                    "about": about,
                    "tasks": [t.name for t in self.tasks if t.group == key],
                }
                for key, label, about in GROUPS
                if any(t.group == key for t in self.tasks)
            ],
            "running": None
            if run is None
            else {
                "tasks": run.tasks,
                "asked": run.asked,
                "started_at": run.started_at,
                "current": run.current,
                "done": run.done,
                "stopping": run.stop.is_set(),
                # The whole way run by day: how long it was given.
                "seconds": run.seconds,
            },
            # The free steps go on by day while nobody uses the app.
            "background": [t.name for t in self.tasks if t.idle],
            # How long the whole way can be run for by day, and about how
            # many new works come in each length, at the pace last measured.
            "lengths": [
                {"seconds": s, "works": works_in(s, pace(self.service.library))} for s in LENGTHS
            ],
            "night_start": self.hours()[0].strftime("%H:%M"),
            "night_end": self.hours()[1].strftime("%H:%M"),
            # How long the new works have of it (minutes), at its share.
            "catalogue_minutes": round(CATALOGUE_FOR * self.share() / 60),
            "last_night": self.service.library.get_state(DONE_KEY, None),
        }

    def stop(self) -> None:
        self._stop.set()
        run = self.current
        if run is not None:
            run.stop.set()


def _groupings(service: FrameService) -> tuple[int, float, int, float]:
    return (*service.library.regrouped(), *service.library.regrouped_in_part())


def _regrouped(service: FrameService, before: tuple[int, float, int, float]) -> str:
    """ ", the works regrouped 5 time(s) in 17.2 s, 41 change(s) regrouped
    in part in 0.3 s" since ``before``, for the log of a task (the app's
    requests waited for each whole regrouping, for none in part); empty
    when neither."""
    made, seconds, parts, part_seconds = _groupings(service)
    told = ""
    if made > before[0]:
        told += f", the works regrouped {made - before[0]} time(s) in {seconds - before[1]:.1f} s"
    if parts > before[2]:
        took = part_seconds - before[3]
        told += f", {parts - before[2]} change(s) regrouped in part in {took:.1f} s"
    return told


def _utc_now() -> str:
    return datetime.now(UTC).isoformat(timespec="seconds")


def tasks(service: FrameService) -> list[NightTask]:
    """The night's tasks, in the order of a work's way (:data:`STAGES`):
    first what changes the catalogue, then what is worked out from it."""
    from .library import (
        courtauld,
        dumps,
        louvre,
        met_index,
        nga,
        paris_index,
        rijks_index,
        ycba_index,
    )
    from .notifications import births_at_night
    from .web import discover_api

    player, library = service.player, service.library

    def tidy(night: Night) -> None:
        player.trim_cache()
        # The disk measured exactly once a night, for Konfiguracja and the
        # originals' room (Mateusz 2026-11-25).
        service.storage.measure_now()

    def daily(night: Night) -> None:
        service.daily.tick()

    def leftover(night: Night) -> Done:
        return Done(*service.leftover.at_night(night.quiet))

    def grouping(night: Night) -> None:
        library.works()  # copies of one work together, after the turnover
        library.hearts_to_best()  # a heart follows the work to its best copy
        library.term_index()  # the suggestions while typing
        service.way.recount()  # what waits for each step, for the morning

    def playlists(night: Night) -> None:
        library.recount()

    def frame_line(night: Night) -> None:
        player.catch_up()

    def sharper(night: Night) -> int:
        """The frame's next pictures from sharper copies, where there are;
        then the library's works shown in an art archive's old photograph,
        from any other copy (their slides' colours have faded)."""
        looked = 0
        archives = service.cared.first(service.sharper.archive_works(), lambda i: [i.id])
        archives = archives[:ARCHIVES_A_NIGHT]
        for item in [*player.upcoming(SHARPER_AHEAD), *archives]:
            if service.sharper.status(item) is not None:
                continue  # known
            if not night.quiet():
                break
            try:
                service.sharper.soon(item).result(SHARPER_WAIT)
            except FutureTimeout:
                break  # a museum this slow: the rest another night
            looked += 1
        return looked

    def printed(night: Night) -> Done:
        """Once: the kept pictures that are scans of a printed page (an
        album's reproduction) shown without their screen of dots, and their
        works looked at anew for a clean copy (Mateusz 2026-11-26)."""
        looked, found = service.sharper.printed_at_night(night.quiet)
        parts: list[object] = [
            looked
            and plural(looked, "obraz sprawdzony", "obrazy sprawdzone", "obrazów sprawdzonych"),
            found and f"{found} bez rastra",
        ]
        return Done(found, _listed(parts, "nic nowego"))

    def museums(night: Night) -> int:
        """Which museums the library's works from Commons, Openverse and
        WikiArt are in, for those nobody looked up yet."""
        looked = 0
        # Favourites, playlists and Discover first (Mateusz 2026-11-11).
        items = service.cared.first(service.library.all_items(), lambda i: [i.id])
        for item in items:
            if looked == HOLDERS_A_NIGHT or not night.quiet():
                break
            if service.holders.known(item) is not None:
                continue
            try:
                service.holders.soon(item).result(HOLDER_WAIT)
            except FutureTimeout:
                break
            looked += 1
        return looked

    def media(night: Night) -> int:
        """How the library's works are made, for those whose source does
        not say and nobody looked up yet (frame_server.media)."""
        looked = 0
        # Favourites, playlists and Discover first (Mateusz 2026-11-11).
        items = service.cared.first(service.library.all_items(), lambda i: [i.id])
        for item in items:
            if looked == MEDIA_A_NIGHT or not night.quiet():
                break
            if service.media.known(item) is not None:
                continue
            try:
                service.media.soon(item).result(MEDIUM_WAIT)
            except FutureTimeout:
                break
            looked += 1
        return looked

    def read_again(night: Night) -> int:
        """Works kept with a type or maker an older reading of their
        museum's record got wrong, read again (``Importer.read_again``)."""
        return service.importer.read_again(night.quiet)

    def places(night: Night) -> int:
        """The towns of photos from the camera roll and older albums (their
        coordinates come with the original)."""
        return service.places.fill()

    def dump(key: str) -> Callable[[Night], object]:
        """A museum's published dump read again every two months
        (library/dumps.py), for the sources on offer only."""

        def refresh(night: Night) -> bool:
            if key not in service.importer.sources():
                return False
            return dumps.refresh_at_night(key, service.settings.data_dir)

        return refresh

    def rijks(night: Night) -> int:
        """The Rijksmuseum's collection read over OAI-PMH a few hours a
        night until whole, then what changed every two months
        (library/rijks_index.py)."""
        if "rijks" not in service.importer.sources():
            return 0
        return rijks_index.read_at_night(service.settings.data_dir, night.quiet, night.sleep)

    def paris(night: Night) -> int:
        """Paris Musées' collection read over its API until whole, then
        again every two months (library/paris_index.py; Mateusz
        2026-12-05)."""
        token = service.importer.access().paris_token
        if "paris" not in service.importer.sources() or not token:
            return 0
        return paris_index.read_at_night(service.settings.data_dir, token, night.quiet, night.sleep)

    def ycba(night: Night) -> int:
        """The Yale Center for British Art's collection read over OAI-PMH
        until whole, then what changed every two months
        (library/ycba_index.py; Mateusz 2026-12-05)."""
        if "yale" not in service.importer.sources():
            return 0
        return ycba_index.read_at_night(service.settings.data_dir, night.quiet, night.sleep)

    def themes(night: Night) -> None:
        discover_api.work_out_cards(service, force=True)

    def suggestions(night: Night) -> None:
        discover_api.suggestion_rows(service)  # the owner's
        # Everyone's Propozycje dnia for the new day, the frame's first.
        users = [service.player.suggestions_user, *(u.id for u in service.users.users())]
        for user in dict.fromkeys(users):
            service.player.day_picks(user)

    def twins(night: Night) -> Done:
        began = _utc_now()
        seen = service.twins.at_night(night.quiet)
        made = service.twins.log.since(began)
        parts: list[object] = [
            plural(seen, "obraz obejrzany", "obrazy obejrzane", "obrazów obejrzanych"),
            made["copy"] and plural(made["copy"], "kopia", "kopie", "kopii"),
            made["detail"] and plural(made["detail"], "detal", "detale", "detali"),
            made["scene"]
            and plural(
                made["scene"], "zdjęcie na ścianie", "zdjęcia na ścianie", "zdjęć na ścianie"
            ),
        ]
        return Done(seen, _listed(parts, ""))

    def catalogue(night: Night) -> Done | int:
        """The draws from the museums; how many works they brought, told
        in words (a night that began no batch says nothing)."""
        batches = player.grow_at_night(night)
        brought = player.night_took
        if not batches:
            return 0
        return Done(brought, plural(brought, "nowe dzieło", "nowe dzieła", "nowych dzieł"))

    def classics(night: Night) -> Done:
        """The paintings the world knows into the catalogue (classics.py)."""
        marked, brought = service.classics.at_night(night.quiet)
        parts: list[object] = [
            brought and plural(brought, "nowe dzieło", "nowe dzieła", "nowych dzieł"),
            marked and plural(marked, "oznaczone", "oznaczone", "oznaczonych"),
        ]
        return Done(brought, _listed(parts, "nic nowego"))

    def work_ids(night: Night) -> Done:
        """The Wikidata items of the library's pictures from Commons, then
        pictures naming one item made copies of one work (work_ids.py)."""
        first = service.cared.first
        read, joined = service.work_ids.at_night(night.quiet, lambda i: first(i, lambda x: [x.id]))
        parts: list[object] = [
            read and plural(read, "obraz sprawdzony", "obrazy sprawdzone", "obrazów sprawdzonych"),
            joined and plural(joined, "kopia", "kopie", "kopii"),
        ]
        return Done(joined, _listed(parts, "nic nowego"))

    def twins_judge(night: Night) -> Done:
        began = _utc_now()
        service.twins_judge.at_night(night)
        tally = service.twins_judge.tally
        made = service.twins.log.since(began)
        written = made["judge"]
        parts: list[object] = [
            written and plural(written, "para połączona", "pary połączone", "par połączonych"),
            tally.get("kept") and plural(tally["kept"], "para osobno", "pary osobno", "par osobno"),
            tally.get("rejected")
            and plural(
                tally["rejected"],
                "odrzucona przez krytyka",
                "odrzucone przez krytyka",
                "odrzuconych przez krytyka",
            ),
        ]
        return Done(written, _listed(parts, "nic nowego od sędziego"))

    def critic_night(job: Any, written_words: tuple[str, str, str]) -> Callable[[Night], Done]:
        def run(night: Night) -> Done:
            job.at_night(night)
            tally = job.tally
            looked = tally.get("nothing", 0) + tally.get("claims", 0)
            written = tally.get("written", 0)
            parts: list[object] = [
                looked
                and plural(looked, "dzieło obejrzane", "dzieła obejrzane", "dzieł obejrzanych"),
                written and plural(written, *written_words),
                tally.get("rejected")
                and plural(
                    tally["rejected"],
                    "odrzucone przez krytyka",
                    "odrzucone przez krytyka",
                    "odrzuconych przez krytyka",
                ),
            ]
            return Done(written, _listed(parts, "nic nowego"))

        return run

    dump_labels = {
        "aic": "Spis Art Institute of Chicago",
        "cma": "Spis Cleveland Museum of Art",
        "si": "Spis Smithsonian",
        "wellcome": "Spis Wellcome Collection",
    }
    cat, dup, text, disc, idx = "catalogue", "duplicates", "descriptions", "discover", "indexes"
    # A work's way, step by step (:data:`STAGES`): the new works first, then
    # every step for them and for what waited, the cheap sieves before what
    # is paid for; what is worked out from the catalogue once, at the end,
    # from the catalogue as the night left it; the indexes and what is done
    # once in whatever time is left. Within a step the works someone cares
    # about go first (cared.py, Mateusz 2026-11-11).
    return [
        # The pictures' files within the disk's limits, and the disk
        # measured: before anything is brought in; listed with the picture.
        NightTask("tidy", tidy, "Porządki w plikach", group=cat, stage=BEFORE, shown=PICTURE),
        # 1. The classics first (classics.py, Mateusz 2026-11-29), then the
        # draws, 5 h 30 min of a 7 h night at most (2026-12-17); nothing is drawn by day
        # (2026-11-30).
        NightTask(
            "classics",
            classics,
            "Klasyka malarstwa",
            group=cat,
            budget=CLASSICS_FOR,
            stage=INTAKE,
        ),
        NightTask(
            "catalogue",
            catalogue,
            "Nowe dzieła do katalogu",
            group=cat,
            budget=CATALOGUE_FOR,
            stage=INTAKE,
        ),
        # 2 and 3. Is it a new work, and is it a work at all. The three
        # that ask Claude order their batches before the first of these
        # begins (``ahead``) and collect them when their turn comes; those
        # the last night did not get to go first (``NightQueue.in_turn``).
        # Copies under other titles and details, by their pictures.
        NightTask("twins", twins, "Powtórki i detale", group=dup, stage=COPIES, idle=True),
        # Copies by the work their Commons pages name, however unlike their
        # pictures (Mateusz 2026-11-23): after the pictures' look, which
        # keeps details and photographs on a wall out of it.
        NightTask("work ids", work_ids, "Kopie według Wikidaty", group=dup, stage=COPIES),
        # The catalogue's gatekeeper before the judge: what it sets aside
        # as no artwork the judge is not asked about (ai/gatekeeper.py).
        NightTask(
            "gatekeeper",
            critic_night(service.gatekeeper, ("odłożone", "odłożone", "odłożonych")),
            "Strażnik katalogu",
            paid=True,
            group=dup,
            ahead=service.gatekeeper.ahead,
            stage=SELECTION,
        ),
        # What the pictures could not settle, tonight's included: Haiku,
        # then Haiku as the critic, a quarter of an hour at most for each
        # batch (a later answer is collected the next night).
        NightTask(
            "twins judge",
            twins_judge,
            "Sędzia powtórek",
            paid=True,
            group=dup,
            ahead=service.twins_judge.ahead,
            stage=COPIES,
        ),
        # 4. The picture: a sharper copy, the printed screen off. The cut
        # is no night's task any more (Mateusz 2026-12-01: „Zrezygnujemy z
        # kadrowania przez serwer. Zostawmy je jedynie dla telefonu i
        # nowoprzychodzących dzieł w ramach cyklu »10«”): the phone cuts
        # what it shows, the server a new work with its group
        # (``Way.through``) and one somebody just kept (``Way.now``).
        NightTask("sharper", sharper, "Ostrzejsze kopie", group=cat, stage=PICTURE),
        NightTask(
            "printed",
            printed,
            "Raster druku w zdjęciach dzieł",
            group=cat,
            budget=PRINTED_FOR,
            stage=PICTURE,
        ),
        # Downloads, gently, a limited number a night.
        NightTask(
            "kept originals",
            service.kept.at_night,
            "Oryginały Twoich dzieł",
            group=cat,
            stage=PICTURE,
        ),
        # 5. What is known of the work, asked of nobody who is paid.
        NightTask("media", media, "Technika dzieł", group=text, stage=FACTS, idle=True),
        NightTask("museums", museums, "Gdzie wiszą dzieła", group=text, stage=FACTS, idle=True),
        NightTask(
            "museum places",
            lambda night: service.museum_places.at_night(night.quiet),
            "Miasta muzeów",
            group=text,
            stage=FACTS,
            idle=True,
        ),
        NightTask(
            "artist people",
            lambda night: service.artist_people.at_night(night.quiet),
            "Kim są artyści",
            group=text,
            stage=FACTS,
            idle=True,
        ),
        NightTask(
            "read again", read_again, "Rodzaj i autor czytane ponownie", group=text, stage=FACTS
        ),
        # His photographs' towns: no step of a work's way, listed with its
        # facts.
        NightTask("places", places, "Miejsca zdjęć", group=text, stage=BESIDE, shown=FACTS),
        # 6. Keywords, Polish texts and the sheets' pen sketches drawn anew
        # (``ai.redraw``) nobody waits for, through the Batch API at half
        # the price (their answers come in by day): after the sieves, so
        # that none is ordered for what tonight made a copy or set aside.
        NightTask(
            "language model",
            # with the keywords of the run's new works that waited for the
            # gatekeeper's or the judge's answer (``Way.asked_along``)
            lambda night: service.ai.order_night() + service.way.texts_left(),
            "Słowa kluczowe i polskie teksty",
            paid=True,
            group=text,
            stage=TEXTS,
        ),
        # In the period's last days, what Claude's limit leaves goes on more
        # studies (leftover.py), through the Batch API.
        # No step of a work's way (listed with Studium dnia in Zadania),
        # but ordered here, with the texts, while the Batch has the day to
        # answer.
        NightTask(
            "leftover",
            leftover,
            "Studia z zapasu",
            paid=True,
            group=disc,
            stage=BESIDE,
            shown=DISCOVER,
        ),
        # 7. What is worked out from the catalogue, once, as the night left
        # it (:data:`KEPT_FOR` of the night is kept for these): the groups
        # of copies and Szukaj's hints first, the rest goes by them.
        NightTask(
            "grouping",
            grouping,
            "Odświeżenie grup kopii i podpowiedzi Szukaj",
            group=cat,
            stage=DISCOVER,
        ),
        NightTask("playlists", playlists, "Liczniki playlist", group=disc, stage=DISCOVER),
        NightTask(
            "births",
            lambda night: births_at_night(service, night),
            "Urodziny artystów",
            group=disc,
            stage=DISCOVER,
        ),
        NightTask("daily", daily, "Studium dnia", paid=True, group=disc, stage=DISCOVER),
        # Waits for its batch while the night is quiet (an hour at most),
        # so that "themes" works out the new cards' covers.
        NightTask(
            "curator",
            service.curator.at_night,
            "Dziś dla Ciebie",
            paid=True,
            group=disc,
            stage=DISCOVER,
        ),
        NightTask("themes", themes, "Karty Odkrywaj", group=disc, stage=DISCOVER),
        NightTask("suggestions", suggestions, "Propozycje dnia", group=disc, stage=DISCOVER),
        NightTask("frame line", frame_line, "Kolejka ramki", group=disc, stage=DISCOVER),
        # Beside the way, in the time that is left: the museums' indexes
        # (what new works are drawn and searched from: listed with them),
        # what is done once a month, and last the Rijksmuseum's index (2.5
        # hours at most, NIGHT_SECONDS) until it is whole.
        NightTask(
            "nga",
            lambda night: nga.refresh_at_night(service.settings.data_dir),
            "Spis National Gallery of Art",
            group=idx,
            shown=INTAKE,
        ),
        NightTask(
            "courtauld",
            lambda night: courtauld.refresh_at_night(service.settings.data_dir),
            "Spis Courtauld Gallery",
            group=idx,
            shown=INTAKE,
        ),
        NightTask(
            "louvre",
            lambda night: louvre.refresh_at_night(service.settings.data_dir),
            "Spis Luwru",
            group=idx,
            shown=INTAKE,
        ),
        NightTask(
            "met",
            lambda night: met_index.refresh_at_night(service.settings.data_dir),
            "Spis Metropolitan Museum",
            group=idx,
            shown=INTAKE,
        ),
        *(
            NightTask(f"{key} dump", dump(key), dump_labels.get(key, ""), group=idx, shown=INTAKE)
            for key in dumps.DUMPS
        ),
        # Once a month: Commons' files with a tile set ("Pod lupą").
        NightTask(
            "tile sets",
            service.player.tile_sets_at_night,
            "Kafle „Pod lupą”",
            group=cat,
            shown=PICTURE,
        ),
        # Both read by day alone, while nobody uses the app (Mateusz
        # 2026-12-08: „Może faktycznie spróbujmy jakoś to przyspieszyć?”,
        # then „noc zostawmy na dociąganie nowych dzieł? a spis w dzień?”):
        # Paris Musées' 180 thousand works at its 1000 requests a day.
        NightTask(
            "paris index",
            paris,
            "Spis Paris Musées",
            group=idx,
            shown=INTAKE,
            idle=True,
            night=False,
        ),
        NightTask(
            "ycba index",
            ycba,
            "Spis Yale Center for British Art",
            group=idx,
            shown=INTAKE,
            idle=True,
            night=False,
        ),
        NightTask("rijks", rijks, "Spis Rijksmuseum", group=idx, shown=INTAKE),
    ]


def _hhmm(text: str) -> clock:
    hour, minute = text.strip().split(":")
    return clock(int(hour), int(minute))


def _span(start: clock, end: clock) -> float:
    """Seconds from ``start`` to ``end``, past midnight where it is before."""
    a = start.hour * 3600 + start.minute * 60
    b = end.hour * 3600 + end.minute * 60
    return float((b - a) % 86400)
