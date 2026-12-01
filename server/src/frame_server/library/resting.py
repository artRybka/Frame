"""Work nobody waits for stands back for the app's questions as it goes
through the catalogue (``repo.behind``): what it goes through, handed on
with a rest every so many works."""

from __future__ import annotations

from collections.abc import Callable, Iterable, Iterator

#: Works gone through between two calls of what rests.
LOOK = 1024


def resting[T](items: Iterable[T], rests: Callable[[], None] | None) -> Iterable[T]:
    """``items`` as they are, with ``rests`` called before the first and
    after every :data:`LOOK` of them; themselves when nothing rests (most
    lists are somebody's question: no step more for them)."""
    return items if rests is None else _resting(items, rests)


def _resting[T](items: Iterable[T], rests: Callable[[], None]) -> Iterator[T]:
    for at, item in enumerate(items):
        if at % LOOK == 0:
            rests()
        yield item
