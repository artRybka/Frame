"""How long each work was looked at in Galeria, and what follows from it
(Mateusz 2026-12-01: "parametr który będzie mierzyć jak długo dane dzieło
jest oglądane w galerii. Jeżeli dłużej lub ktoś wszedł w ekran »całe
dzieło« to zyskuje ono wyższą wagę"; card B: two like it come a little
further on at once).

The app says, for each work it showed on the whole screen, how long it lay
there (``ms``, at most a minute, a still phone counted no longer than
:data:`STILL`) and what was done with it: held to see it whole, its card
opened, picked out of the grid, gone back to. Each look gets a score from
-1 to 5 against the person's own pace (their median), kept for each person
(:data:`KEEP` of them, their weight halved every :data:`HALF_LIFE`).
Galeria then draws look-alikes of the works looked at longest (their own
pool, ``watched``) and leaves out what looks like works passed over
quickly, twice. Their look-alikes are the ones Galeria keeps
(``gallery._look_alikes``): a work not asked yet is asked behind the batch
and counts from the next one.
"""

from __future__ import annotations

import random
import statistics
import time
from collections import Counter
from collections.abc import Iterable

from pydantic import BaseModel, Field

from .library.repo import Library

#: ``gallery_looks:<user id>``: the person's last looks, the newest last.
LOOKS_KEY = "gallery_looks"
#: ``gallery_from:<user id>``: the pool each work given out lately came from.
FROM_KEY = "gallery_from"
#: Looks kept for each person, and sent at once at most.
KEEP = 500
SENT_MOST = 200
#: Pools remembered for the works given out (as many as Galeria's seen).
FROM_MOST = 400
#: The longest look counted, and the longest one with no touch (the app
#: cuts them; the server holds to it as well).
LONGEST_MS = 60_000
STILL_MS = 45_000
#: Looks the person's pace is worked out of, and the pace taken while
#: there are fewer than :data:`PACE_LEAST`.
PACE_OF = 200
PACE_LEAST = 20
PACE_GUESS_MS = 4_000
#: As many times the pace for +1 and +2, and as little of it for a pass.
LONGER = 2.0
MUCH_LONGER = 4.0
PASSED = 0.4
#: What each thing done with a work adds.
WHOLE = 2
CARD = 3
PICKED = 1
BACK = 1
TOP = 5
#: A look's weight halves in this many seconds (two weeks); older than
#: :data:`OLDEST` it is not gone by.
HALF_LIFE = 14 * 86_400.0
OLDEST = 60 * 86_400.0
#: Looks this good make a work a seed of ``watched``; seeds in a batch.
SEED_SCORE = 2
SEEDS = 4
#: Passes gone by: of the last week, the latest ones; a work like this
#: many of them is left out.
PASSES_FOR = 7 * 86_400.0
PASSES = 8
PASSES_LIKE = 2


class Look(BaseModel):
    """One work as the app showed it on Galeria's whole screen."""

    id: str = Field(min_length=1, max_length=200)
    ms: int = Field(0, ge=0)
    #: Held until it showed whole ("całe dzieło").
    whole: bool = False
    #: Its card opened.
    card: bool = False
    #: Opened out of the grid.
    picked: bool = False
    #: Gone back to after the next ones.
    back: bool = False
    #: Passed in a quick run of swipes: no look at all.
    fast: bool = False


class Kept(BaseModel):
    id: str
    ms: int
    score: int
    at: float
    pool: str = ""
    fast: bool = False


def looks_key(user: str) -> str:
    return f"{LOOKS_KEY}:{user}"


def from_key(user: str) -> str:
    return f"{FROM_KEY}:{user}"


def kept(library: Library, user: str) -> list[Kept]:
    raw = library.get_state(looks_key(user), [])
    out: list[Kept] = []
    for row in raw if isinstance(raw, list) else []:
        try:
            out.append(Kept.model_validate(row))
        except ValueError:
            continue
    return out


def pace(looks: Iterable[Kept]) -> float:
    """The person's usual look, in ms: the median of their last ones that
    were looks at all (not quick runs)."""
    times = [k.ms for k in looks if not k.fast and k.ms > 0][-PACE_OF:]
    if len(times) < PACE_LEAST:
        return float(PACE_GUESS_MS)
    return max(float(statistics.median(times)), 500.0)


def score(look: Look, usual: float) -> int:
    """-1 to 5: longer than the person's pace, held whole, its card
    opened…; a single quick pass between looks is -1."""
    ms = min(look.ms, LONGEST_MS)
    points = 0
    if ms >= MUCH_LONGER * usual:
        points += 2
    elif ms >= LONGER * usual:
        points += 1
    points += WHOLE * look.whole + CARD * look.card + PICKED * look.picked + BACK * look.back
    if points == 0 and not look.fast and ms < PASSED * usual:
        return -1
    return min(points, TOP)


def note(library: Library, user: str, looks: list[Look], now: float | None = None) -> list[Kept]:
    """Keeps ``looks`` scored, with the pool each work came from."""
    now = time.time() if now is None else now
    before = kept(library, user)
    came = given_from(library, user)
    added: list[Kept] = []
    for look in looks:
        usual = pace(before + added)
        added.append(
            Kept(
                id=look.id,
                ms=min(look.ms, LONGEST_MS),
                score=score(look, usual),
                at=now,
                pool=came.get(look.id, ""),
                fast=look.fast,
            )
        )
    library.keep_state(looks_key(user), [k.model_dump() for k in (before + added)[-KEEP:]])
    return added


def given_from(library: Library, user: str) -> dict[str, str]:
    raw = library.get_state(from_key(user), [])
    return {str(p[0]): str(p[1]) for p in raw if isinstance(p, list) and len(p) == 2}


def remember_from(library: Library, user: str, came: dict[str, str]) -> None:
    if not came:
        return
    raw = library.get_state(from_key(user), [])
    pairs = [p for p in raw if isinstance(p, list) and len(p) == 2 and p[0] not in came]
    pairs += [[i, p] for i, p in came.items()]
    library.keep_state(from_key(user), pairs[-FROM_MOST:])


def weight(look: Kept, now: float) -> float:
    age = max(now - look.at, 0.0)
    return look.score * 0.5 ** (age / HALF_LIFE)


def seeds(
    looks: list[Kept], leave: set[str], rng: random.Random, now: float | None = None
) -> list[str]:
    """Up to :data:`SEEDS` works looked at well (a score of
    :data:`SEED_SCORE` and more, of the last :data:`OLDEST`), the likelier
    the more they weigh now.
    ``leave``: works not to start from (the hearted ones have their own
    pool)."""
    now = time.time() if now is None else now
    best: dict[str, Kept] = {}
    for look in looks:
        if look.score < SEED_SCORE or look.id in leave or now - look.at > OLDEST:
            continue
        if look.id not in best or weight(look, now) > weight(best[look.id], now):
            best[look.id] = look
    chosen: list[str] = []
    left = list(best.values())
    while left and len(chosen) < SEEDS:
        pick = rng.choices(left, [max(weight(k, now), 1e-6) for k in left])[0]
        left.remove(pick)
        chosen.append(pick.id)
    return chosen


def passes(looks: list[Kept], now: float | None = None) -> list[str]:
    """The works passed over quickly in the last week, the latest
    :data:`PASSES` of them."""
    now = time.time() if now is None else now
    out: list[str] = []
    for look in reversed(looks):
        if look.score < 0 and now - look.at <= PASSES_FOR and look.id not in out:
            out.append(look.id)
            if len(out) >= PASSES:
                break
    return out


def like_passes(alikes: dict[str, list[str]]) -> set[str]:
    """Works like at least :data:`PASSES_LIKE` of the passes (``alikes``:
    each pass's look-alikes)."""
    counts: Counter[str] = Counter()
    for ids in alikes.values():
        counts.update(set(ids))
    return {i for i, n in counts.items() if n >= PASSES_LIKE}


class PoolSummary(BaseModel):
    pool: str
    looks: int
    median_ms: int
    held_whole: float = Field(description="Share of looks with a score of 2 and more")
    passed: float = Field(description="Share of quick passes")


def summary(
    library: Library, user: str, days: int = 7, now: float | None = None
) -> list[PoolSummary]:
    """For the owner: how each pool's works were looked at lately, to see
    whether ``watched`` does what it is for."""
    now = time.time() if now is None else now
    by: dict[str, list[Kept]] = {}
    for look in kept(library, user):
        if now - look.at <= days * 86_400 and not look.fast:
            by.setdefault(look.pool or "?", []).append(look)
    out = []
    for pool, looks in sorted(by.items()):
        n = len(looks)
        out.append(
            PoolSummary(
                pool=pool,
                looks=n,
                median_ms=int(statistics.median(k.ms for k in looks)),
                held_whole=round(sum(k.score >= SEED_SCORE for k in looks) / n, 3),
                passed=round(sum(k.score < 0 for k in looks) / n, 3),
            )
        )
    return out
