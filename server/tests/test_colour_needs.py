"""Szukaj's colours narrow the catalogue by what every picture they fit
has (``colors.colour_needs``) before each work left is asked whether it
fits: the answer is the one looking at every work gives, only sooner
(a new mix went through all of the catalogue, 15-21 s on the NAS beside the
next taps' searches, 2026-12-03)."""

from __future__ import annotations

import random

from frame_server.library import Item, Library
from frame_server.library.colors import (
    ACCENT_TAG,
    GROUNDS,
    LEVELS,
    colour_needs,
    has_colours,
    level,
    meets,
)
from frame_server.library.models import PlaylistRules

FAMILIES = ["red", "orange", "yellow", "green", "teal", "blue", "brown", *GROUNDS]


def _picture(rng: random.Random) -> tuple[list[str], dict[str, float]]:
    painted = rng.sample(FAMILIES, rng.randint(0, 5))
    raw = {f: rng.random() ** rng.choice([1, 3]) for f in painted}
    whole = sum(raw.values()) or 1.0
    shares = {f: round(v / whole * rng.uniform(0.3, 1.0), 4) for f, v in raw.items()}
    tags = [f for f, v in shares.items() if v > 0.2]
    tags += [ACCENT_TAG + f for f in rng.sample(FAMILIES, rng.randint(0, 2))]
    return tags, shares


def _wanted(rng: random.Random) -> list[str]:
    wanted = [level(rng.choice(FAMILIES), rng.choice(LEVELS)) for _ in range(rng.randint(1, 4))]
    if rng.random() < 0.2:
        wanted.append(rng.choice(["tone:warm", "blue", ACCENT_TAG + "red"]))
    return wanted


def test_every_picture_the_colours_fit_has_what_they_need() -> None:
    rng = random.Random(7)
    fitted = 0
    for _ in range(40_000):
        tags, shares = _picture(rng)
        wanted = _wanted(rng)
        if has_colours(tags, wanted, shares):
            fitted += 1
            for need in colour_needs(wanted):
                assert meets(need, tags, shares), (need, wanted, tags, shares)
    assert fitted > 500  # the mixes found something to hold to


def test_the_needs_of_a_mix_do_not_hang_on_its_order() -> None:
    wanted = ["green@most", "orange@accent", "blue@clear"]
    assert colour_needs(wanted) == colour_needs(list(reversed(wanted)))
    assert ("tag", ACCENT_TAG + "orange", 0.0) in colour_needs(wanted)


def test_the_index_finds_what_looking_at_every_work_finds(tmp_path) -> None:
    rng = random.Random(11)
    lib = Library(tmp_path / "lib.db")

    def add(n: int, start: int) -> None:
        for k in range(start, start + n):
            tags, shares = _picture(rng)
            lib.upsert(
                Item(
                    id=f"met:{k}",
                    source="met",
                    source_id=str(k),
                    title=f"Work {k}",
                    color_tags=tags,
                    color_shares=shares,
                )
            )

    def scanned(rules: PlaylistRules) -> list[str]:
        return sorted(
            i.id for i in lib.all_items() if has_colours(i.color_tags, rules.colors, i.color_shares)
        )

    def indexed(rules: PlaylistRules) -> list[str]:
        lib._queries.clear()
        assert lib.search_index() is not None
        return sorted(i.id for i in lib.query(rules)[1])

    add(600, 0)
    mixes = [PlaylistRules(colors=_wanted(rng)) for _ in range(60)]
    mixes.append(PlaylistRules(colors=["green@most", "orange@accent"]))
    mixes.append(PlaylistRules(colors=["orange@accent", "green@most"]))
    for rules in mixes:
        assert indexed(rules) == scanned(rules), rules.colors
    # Works changed, taken out and added once the needs were kept.
    for item in rng.sample(lib.all_items(), 40):
        tags, shares = _picture(rng)
        lib.update(item.id, color_tags=tags, color_shares=shares)
    for item in rng.sample(lib.all_items(), 20):
        lib.delete(item.id)
    add(80, 1000)
    for rules in mixes:
        assert indexed(rules) == scanned(rules), rules.colors
