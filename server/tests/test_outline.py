"""The camera's outline of his work brought to the work's edges in the
photograph (Mateusz 2026-12-08 08:00 UTC: "Czy na ekranie kadru możemy
jakoś poprawić kadrowanie dzieła?"), and the phone held to it."""

from __future__ import annotations

import re
from pathlib import Path

import numpy as np

from frame_server.imaging import outline as O

REPO = Path(__file__).resolve().parents[2]
SWIFT = REPO / "ios" / "FrameTests" / "OwnOutlineDockTests.swift"
PHONE = REPO / "ios" / "Frame" / "Model" / "OwnOutlineDock.swift"


def _work(
    corners: list[tuple[float, float]], size: tuple[int, int] = (400, 300), frame: float = 0.0
) -> O.Grey:
    """A light work with paint on it (and a dark frame so wide about it)
    on a middling wall, both a little rough."""
    columns, rows = size
    y, x = np.mgrid[0:rows, 0:columns] + 0.5
    rng = np.random.default_rng(7)

    def within(grown: float) -> np.ndarray:
        inside = np.ones((rows, columns), bool)
        for i in range(4):
            (ax, ay), (bx, by) = corners[i], corners[(i + 1) % 4]
            length = float(np.hypot(bx - ax, by - ay))
            # How far in from this side of corners that go round as a clock's hands.
            inward = ((bx - ax) * (y - ay) - (by - ay) * (x - ax)) / length
            inside &= inward >= -grown
        return inside

    # (Round a frame the wall is dark at the left and light at the right.)
    picture = 40.0 + 230.0 * x / columns if frame else np.full((rows, columns), 128.0)
    if frame:
        picture[within(frame)] = 45.0
    work = within(0.0)
    paint = 200.0 + 30.0 * np.sin(x / 9.0) * np.cos(y / 13.0)
    picture[work] = paint[work]
    return np.asarray(picture + rng.normal(0.0, 3.0, picture.shape), dtype=np.float64)


def _of(
    corners: list[tuple[float, float]], size: tuple[int, int] = (400, 300)
) -> list[list[float]]:
    return [[x / size[0], y / size[1]] for x, y in corners]


def _far(a: list[list[float]], b: list[list[float]]) -> float:
    return float(np.abs(np.asarray(a) - np.asarray(b)).max())


WORK = [(92.0, 61.0), (318.0, 52.0), (325.0, 236.0), (86.0, 229.0)]


def test_the_cameras_outline_is_brought_to_the_works_edges() -> None:
    """What the camera followed lies some way off the work on every side
    and leans a little otherwise: the corners come to the work's own."""
    seen = [(101.0, 52.0), (307.0, 60.0), (334.0, 228.0), (95.0, 240.0)]
    made = O.docked(_work(WORK), _of(seen))
    assert made is not None
    assert _far(_of(seen), _of(WORK)) > 0.025
    assert _far(made, _of(WORK)) < 0.004, made


def test_the_four_sides_go_by_one_kind_of_edge() -> None:
    """A work in a dark frame on a wall the light falls across: at the
    right the frame's outer edge is the strongest step there is, and the
    outline lies by it. The work's own edge is found all round, darker
    outside, so the right side goes to it too and not to the frame's."""
    seen = [(88.0, 55.0), (324.0, 47.0), (336.0, 243.0), (90.0, 233.0)]
    picture = _work(WORK, frame=12.0)
    made = O.docked(picture, _of(seen))
    assert made is not None
    assert _far(made, _of(WORK)) < 0.004, made
    # (By any step alone the right side is the frame's.)
    q = [np.array(c) for c in seen]
    side = O._side(O._soft(picture), q[1], q[2], 18)
    assert side[0][1] > 0 and side[0][2] > 0 and side[2][1] < 0 and side[2][2] < 0, side


def test_a_side_with_no_edge_stays_where_the_camera_had_it() -> None:
    """The work's right end is the wall's own grey, from further in than
    is looked: nothing says where it ends there, and that side is not
    moved to the roughness about."""
    picture = _work(WORK)
    rng = np.random.default_rng(3)
    picture[:, 260:] = 128.0 + rng.normal(0.0, 3.0, picture[:, 260:].shape)
    seen = [(98.0, 55.0), (300.0, 55.0), (300.0, 235.0), (92.0, 235.0)]
    made = O.docked(picture, _of(seen))
    assert made is not None
    # The right side is the upright line it was, the left came to the work.
    assert abs(made[1][0] - 300 / 400) < 1e-9 and abs(made[2][0] - 300 / 400) < 1e-9
    assert abs(made[0][0] - 92 / 400) < 0.006 and abs(made[3][0] - 86 / 400) < 0.006


def test_nothing_to_go_by_moves_nothing() -> None:
    plain = np.full((300, 400), 128.0)
    seen = _of([(98.0, 55.0), (300.0, 55.0), (300.0, 235.0), (92.0, 235.0)])
    made = O.docked(plain, seen)
    assert made is not None and _far(made, seen) < 1e-9
    assert O.docked(plain, seen[:3]) is None
    # Sides too short to look along.
    assert O.docked(plain, [[0.5, 0.5], [0.51, 0.5], [0.51, 0.51], [0.5, 0.51]]) is None


def _made_up() -> O.Grey:
    """The made-up picture ``OwnOutlineDockTests`` draws too, 320 × 240: a
    light work with a dark bar on it, in a dark frame on a middling
    wall, all of it rough by whole numbers."""
    picture = np.zeros((240, 320))
    for y in range(240):
        for x in range(320):
            grain = (x * 7 + y * 13) % 11 + (x * y) % 7
            work = (
                20 * x - y >= 1300
                and 25 * y + x >= 1100
                and 100 * x + 3 * y <= 26000
                and 50 * y - x <= 9600
            )
            frame = (
                20 * x - y >= 1120
                and 25 * y + x >= 875
                and 100 * x + 3 * y <= 26900
                and 50 * y - x <= 10050
            )
            if work:
                value = 60 if 120 <= x < 130 else 188
            elif frame:
                value = 50
            else:
                value = 140
            picture[y, x] = value + grain
    return picture


MADE_UP_SEEN = [[0.225, 0.155], [0.795, 0.16], [0.805, 0.8], [0.22, 0.835]]


def _swift_rows(name: str) -> np.ndarray:
    text = SWIFT.read_text()
    block = re.search(rf"// {name}: begin\n(.*?)// {name}: end", text, re.S)
    assert block, f"no {name} in {SWIFT.name}"
    numbers = [float(n) for n in re.findall(r"-?\d+\.\d+", block.group(1))]
    return np.asarray(numbers, dtype=np.float64).reshape(-1, 2)


def _swift(rows: list[list[float]]) -> str:
    """Rows as the Swift fixture writes them."""
    return "\n".join("        [" + ", ".join(f"{v:.9f}" for v in row) + "]," for row in rows)


def test_the_phone_docks_an_outline_as_the_server_does() -> None:
    """``OwnOutlineDockTests`` holds the phone to these: the made-up
    picture's corners, and the numbers the two go by. A change here is a
    change there: print ``_swift(made)`` and paste it between the
    markers."""
    made = O.docked(_made_up(), MADE_UP_SEEN)
    assert made is not None
    # The fixture is a work found: its corners moved, to the work in its frame.
    assert _far(made, MADE_UP_SEEN) > 0.02
    assert np.allclose(_swift_rows("seen"), MADE_UP_SEEN, atol=1e-12)
    assert np.allclose(_swift_rows("made-up"), made, atol=1e-8), "\n" + _swift(made)
    phone = PHONE.read_text()
    for name, value in {
        "long": O.LONG,
        "reach": O.REACH,
        "reachLeast": O.REACH_LEAST,
        "least": O.LEAST,
        "lean": O.LEAN,
        "places": O.PLACES,
        "parts": O.PARTS,
        "near": O.NEAR,
        "one": O.ONE,
        "sure": O.SURE,
        "far": O.FAR,
    }.items():
        assert re.search(rf"static let {name} = {re.escape(repr(value))}\n", phone), name
    assert f"static let along = ({O.ALONG[0]!r}, {O.ALONG[1]!r})\n" in phone
