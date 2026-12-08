"""The room's light taken out of a photograph of a work by the wall
around it (``imaging/evenness.py``), on made-up walls: the same scenes
the phone's core is held to (``core/scan/tools/even.py``)."""

from __future__ import annotations

from collections.abc import Callable

import cv2
import numpy as np
import pytest
from numpy.typing import NDArray

from frame_server.imaging import evenness
from frame_server.imaging.cut import Quad

Scene = tuple[NDArray[np.uint8], Quad, Quad | None, Quad | None]
LightScene = tuple[NDArray[np.float32], Quad, Quad | None, Quad | None]

ROWS, COLUMNS = 640, 480
WALL = (0.72, 0.70, 0.66)


def _code(light: NDArray[np.float64]) -> NDArray[np.uint8]:
    x = np.clip(light, 0, 1)
    coded = np.where(x <= 0.0031308, x * 12.92, 1.055 * x ** (1 / 2.4) - 0.055)
    return np.round(coded * 255).astype(np.uint8)


def _quad(left: float, top: float, right: float, bottom: float, lean: float = 0.0) -> Quad:
    return ((left, top + lean), (right, top), (right, bottom - lean), (left, bottom))


def _fill(light: NDArray[np.float64], quad: Quad, colour: tuple[float, float, float]) -> None:
    mask = np.zeros(light.shape[:2], np.uint8)
    cv2.fillConvexPoly(mask, np.round(np.array(quad) * [COLUMNS, ROWS]).astype(np.int32), 1)
    light[mask > 0] = colour


def _work(light: NDArray[np.float64], quad: Quad, rng: np.random.Generator) -> None:
    """A painting: blocks of colour within ``quad``."""
    (x0, y0), (x1, y1) = np.array(quad).min(axis=0), np.array(quad).max(axis=0)
    blocks = rng.uniform(0.03, 0.6, (8, 6, 3))
    for row in range(8):
        for column in range(6):
            a = (x0 + (x1 - x0) * column / 6, y0 + (y1 - y0) * row / 8)
            b = (x0 + (x1 - x0) * (column + 1) / 6, y0 + (y1 - y0) * (row + 1) / 8)
            _fill(light, _quad(a[0], a[1], b[0], b[1]), tuple(blocks[row, column]))


def _lit(by: tuple[float, ...], tint: tuple[float, float] = (0.0, 0.0)) -> NDArray[np.float64]:
    """What the room's light is at each place (rows × columns × 3): the
    log of light a polynomial ``by`` of the place, bluer down by ``tint``."""
    y, x = np.mgrid[0:ROWS, 0:COLUMNS]
    x = (x + 0.5) / COLUMNS - 0.5
    y = (y + 0.5) / ROWS - 0.5
    c = [*by, 0, 0, 0, 0, 0, 0][:6]
    log = c[0] + c[1] * x + c[2] * y + c[3] * x * x + c[4] * x * y + c[5] * y * y
    return np.exp(np.stack([log + tint[0] * y, log, log + tint[1] * y], axis=-1))


#: The work, a little off square.
WORK = _quad(0.2, 0.22, 0.8, 0.8, lean=0.01)


def scene(
    by: tuple[float, ...] = (-0.2, -0.5, -0.8, 0.3, -0.4, 0.2),
    work: Quad = WORK,
    frame: float = 0.0,
    chart: Quad | None = None,
    blotches: float = 0.0,
    tint: tuple[float, float] = (0.0, 0.0),
    lit: bool = True,
    seed: int = 5,
    mount: float = 0.0,
    shade: tuple[float, ...] | None = None,
    cast: float = 0.0,
    cut: float = 0.0,
) -> Scene:
    """:func:`lit_scene` as a picture shows it: nothing past its white."""
    light, work, surround, chart = lit_scene(
        by, work, frame, chart, blotches, tint, lit, seed, mount, shade, cast, cut
    )
    return _code(light), work, surround, chart


def lit_scene(
    by: tuple[float, ...] = (-0.2, -0.5, -0.8, 0.3, -0.4, 0.2),
    work: Quad = WORK,
    frame: float = 0.0,
    chart: Quad | None = None,
    blotches: float = 0.0,
    tint: tuple[float, float] = (0.0, 0.0),
    lit: bool = True,
    seed: int = 5,
    mount: float = 0.0,
    shade: tuple[float, ...] | None = None,
    cast: float = 0.0,
    cut: float = 0.0,
) -> LightScene:
    """A work on a wall in a room's light (``lit`` false: in even light,
    as it is at the photograph's middle). ``mount``: so much of the work
    within its corners is a white mount about it; ``shade``: the light
    the wall is in, where it is another than the work's (a deep frame's
    shade on a dark wall); ``cast``: so much of the work within its
    corners lies in its frame's shade on the right and at the foot;
    ``cut``: the corners he set are so much further down at the top than
    the work's (close above what the mount holds). The light itself, as
    much of it as there is."""
    rng = np.random.default_rng(seed)
    light = np.empty((ROWS, COLUMNS, 3))
    light[:] = WALL
    if blotches:
        coarse = rng.uniform(1 - blotches, 1 + blotches, (16, 12, 1))
        light *= cv2.resize(coarse, (COLUMNS, ROWS), interpolation=cv2.INTER_NEAREST)[..., None]
    surround = None
    if frame:
        (x0, y0), (x1, y1) = np.array(work).min(axis=0), np.array(work).max(axis=0)
        surround = _quad(x0 - frame, y0 - frame, x1 + frame, y1 + frame)
        _fill(light, surround, (0.12, 0.07, 0.04))
    _work(light, work, rng)
    if mount:
        (x0, y0), (x1, y1) = np.array(work).min(axis=0), np.array(work).max(axis=0)
        inner = _quad(x0 + mount, y0 + mount, x1 - mount, y1 - mount)
        _fill(light, work, (0.8, 0.8, 0.77))
        if cast:
            _fill(light, _quad(x1 - cast, y0, x1, y1), (0.5, 0.5, 0.48))
            _fill(light, _quad(x0, y1 - cast, x1, y1), (0.5, 0.5, 0.48))
        _work(light, inner, rng)
    if chart is not None:
        _fill(light, chart, (0.03, 0.03, 0.03))
        (x0, y0), (x1, y1) = np.array(chart).min(axis=0), np.array(chart).max(axis=0)
        for n, colour in enumerate(
            ((0.8, 0.1, 0.1), (0.1, 0.6, 0.1), (0.1, 0.1, 0.7), (0.85, 0.85, 0.85))
        ):
            a = x0 + (x1 - x0) * (0.05 + 0.24 * n)
            _fill(
                light,
                _quad(a, y0 + (y1 - y0) * 0.2, a + (x1 - x0) * 0.18, y1 - (y1 - y0) * 0.2),
                colour,
            )
    room = _lit(by, tint) if lit else np.exp(by[0]) * np.ones_like(light)
    if shade is not None:
        within = np.zeros(light.shape[:2], np.uint8)
        outer = np.array(surround if surround is not None else work) * [COLUMNS, ROWS]
        cv2.fillConvexPoly(within, np.round(outer).astype(np.int32), 1)
        room = np.where((within > 0)[..., None], room, _lit(shade))
    light *= room
    light *= rng.normal(1.0, 0.01, light.shape[:2])[..., None]
    if cut:
        (x0, y0), (x1, y1) = np.array(work).min(axis=0), np.array(work).max(axis=0)
        work = _quad(x0, y0 + cut, x1, y1)
    return light.astype(np.float32), work, surround, chart


CHART = _quad(0.3, 0.04, 0.6, 0.14)
CHART_RIGHT = _quad(0.84, 0.3, 0.97, 0.6)
#: A wall in a deep frame's shade: its light falls off much faster than
#: the work's.
SHADE = (-1.6, -1.3, -1.4, 0.3, -0.4, 0.2)


#: What the phone's core is held to as well (``core/scan/tools/even.py``).
def _further(made: Scene) -> Scene:
    """The scene with its wall read from further out (``evenness.twice``)."""
    picture, work, surround, chart = made
    outer = evenness._grown(np.array(surround if surround is not None else work), evenness.RING_OUT)
    return picture, work, tuple((float(x), float(y)) for x, y in outer), chart


SCENES: dict[str, Callable[[], Scene]] = {
    "wall all round": lambda: scene(),
    "read from further out": lambda: _further(scene()),
    "framed, read from further out": lambda: _further(scene(frame=0.04, chart=CHART)),
    "framed, a chart": lambda: scene(frame=0.04, chart=CHART),
    "walls beside": lambda: scene(work=_quad(0.25, 0.0, 0.75, 1.0)),
    "a wall's corner": lambda: scene(work=_quad(0.3, 0.3, 1.0, 1.0)),
    "bluer down": lambda: scene(tint=(-0.1, 0.15)),
    "no wall": lambda: scene(work=_quad(0.0, 0.0, 1.0, 1.0)),
    "one wall": lambda: scene(work=_quad(0.0, 0.3, 1.0, 1.0)),
    "blotched": lambda: scene(blotches=0.45),
    "even light": lambda: scene(by=(-0.2, 0.01, -0.02)),
    "a dark room": lambda: scene(by=(-0.2, -1.6, -1.9)),
    "a mount": lambda: scene(mount=0.07, frame=0.03, chart=CHART, shade=SHADE),
    "a mount, no chart": lambda: scene(mount=0.07, shade=SHADE),
    "a narrow mount": lambda: scene(mount=0.012),
    "a mount in its frame's shade": lambda: scene(mount=0.07, shade=SHADE, cast=0.02),
    "a mount cut close at the top": lambda: scene(mount=0.07, shade=SHADE, cut=0.065),
}


#: A lamp from the left on a table: the wall is past a picture's white
#: (the chart's, on the right) left of the work, above it and below.
LAMP = (0.9, -1.6, -0.3, 0.2, -0.2, 0.1)


def _further_lit(made: LightScene) -> LightScene:
    light, work, surround, chart = made
    outer = evenness._grown(np.array(surround if surround is not None else work), evenness.RING_OUT)
    return light, work, tuple((float(x), float(y)) for x, y in outer), chart


#: The same of the light itself (``evenness.by_light``).
LIGHT_SCENES: dict[str, Callable[[], LightScene]] = {
    "wall all round": lambda: lit_scene(),
    "past a picture's white": lambda: lit_scene(by=LAMP, chart=CHART_RIGHT),
    "past white, from further out": lambda: _further_lit(lit_scene(by=LAMP, chart=CHART_RIGHT)),
    "past white, framed": lambda: lit_scene(by=LAMP, frame=0.04),
    "a mount is not looked for": lambda: lit_scene(mount=0.07, shade=SHADE),
    "blotched": lambda: lit_scene(blotches=0.45),
    "even light": lambda: lit_scene(by=(-0.2, 0.01, -0.02)),
    "one wall": lambda: lit_scene(work=_quad(0.0, 0.3, 1.0, 1.0)),
}


def _wall(picture: NDArray[np.uint8], *places: tuple[float, float]) -> list[float]:
    """How light the wall is about each place (linear, of green)."""
    out = []
    for x, y in places:
        row, column = int(y * ROWS), int(x * COLUMNS)
        part = picture[row - 6 : row + 6, column - 6 : column + 6, 1]
        out.append(float(evenness._linear(part).mean()))
    return out


ABOUT = ((0.08, 0.1), (0.92, 0.1), (0.08, 0.9), (0.92, 0.9), (0.5, 0.92), (0.08, 0.5))


def test_a_wall_in_uneven_light_tells_how_it_goes_and_the_work_is_put_in_even_light() -> None:
    picture, work, surround, chart = scene()
    before = _wall(picture, *ABOUT)
    assert max(before) / min(before) > 2
    field = evenness.find(picture, work, surround, chart)
    assert field is not None and field.sides == 4 and evenness.uneven(field)
    # The field is the light the scene was made in.
    assert np.allclose(field.light[1:], (-0.5, -0.8, 0.3, -0.4, 0.2), atol=0.04)
    assert 1.5 < field.spread < 2.6 and field.left < 0.03
    after = _wall(evenness.apply(picture, field), *ABOUT)
    assert max(after) / min(after) < 1.04
    # The work is what it is in even light, as light as at its middle.
    flat = scene(lit=False)[0]
    made = evenness.apply(picture, field)
    quad = np.array(work) * [COLUMNS, ROWS]
    (x0, y0), (x1, y1) = quad.min(axis=0).astype(int) + 8, quad.max(axis=0).astype(int) - 8
    one = evenness._linear(made[y0:y1, x0:x1].astype(float))
    other = evenness._linear(flat[y0:y1, x0:x1].astype(float))
    middle = float(np.exp(-0.2 - 0.5 * (field.at[0] - 0.5) - 0.8 * (field.at[1] - 0.5))) / float(
        np.exp(-0.2)
    )
    assert abs(float(np.median(one / np.maximum(other, 1e-4))) / middle - 1) < 0.06


def test_nothing_changes_where_the_chart_stands() -> None:
    picture, work, surround, chart = SCENES["framed, a chart"]()
    field = evenness.find(picture, work, surround, chart)
    assert field is not None and chart is not None
    assert field.at == (0.45, 0.09)
    made = evenness.apply(picture, field)
    row, column = int(0.09 * ROWS), int(0.45 * COLUMNS)
    assert (
        np.abs(
            made[row, column - 3 : column + 3].astype(int) - picture[row, column - 3 : column + 3]
        ).max()
        <= 1
    )
    # The frame is no wall: the field is as with no frame told.
    after = _wall(made, *ABOUT)
    assert max(after) / min(after) < 1.05


def test_walls_on_two_sides_tell_less_and_one_wall_nothing() -> None:
    picture, work, surround, chart = SCENES["walls beside"]()
    beside = evenness.find(picture, work, surround, chart)
    assert beside is not None and beside.sides == 2
    # Across the work only a slope; the bend is along the walls.
    assert beside.light[3] == 0 and beside.light[4] == 0 and beside.light[5] != 0
    picture, work, surround, chart = SCENES["a wall's corner"]()
    corner = evenness.find(picture, work, surround, chart)
    assert corner is not None and corner.sides == 2 and corner.light[3:] == [0, 0, 0]
    assert evenness._terms(True, False, False, False) is None
    for name in ("no wall", "one wall"):
        assert evenness.find(*SCENES[name]()) is None, name


def test_a_wall_that_is_no_even_surface_or_a_room_too_dark_tells_nothing() -> None:
    assert evenness.find(*SCENES["blotched"]()) is None
    assert evenness.find(*SCENES["a dark room"]()) is None


def test_even_light_is_left_alone() -> None:
    field = evenness.find(*SCENES["even light"]())
    assert field is not None and not evenness.uneven(field)
    assert not evenness.uneven(None)


def test_the_lights_colour_is_evened_with_it() -> None:
    picture, work, surround, chart = SCENES["bluer down"]()
    field = evenness.find(picture, work, surround, chart)
    assert field is not None
    assert abs(field.red[2] + 0.1) < 0.02 and abs(field.blue[2] - 0.15) < 0.02
    made = evenness.apply(picture, field).astype(float)
    top, foot = made[20:40, -60:-20].mean(axis=(0, 1)), made[-40:-20, -60:-20].mean(axis=(0, 1))
    assert np.abs(top / top[1] - foot / foot[1]).max() < 0.02


def test_a_field_is_kept_as_it_was_found() -> None:
    field = evenness.find(*scene())
    assert field is not None
    assert evenness.Field.from_json(field.to_json()) == field


def test_a_mount_tells_the_light_where_the_work_has_one_and_the_wall_is_not_asked() -> None:
    """His cows of 2026-12-05: a white mount under glass in a deep black
    frame on a dark wall, which lay in the frame's shade."""
    picture, work, surround, chart = SCENES["a mount"]()
    field = evenness.find(picture, work, surround, chart)
    assert field is not None and field.border and field.sides == 4
    # The light is the work's, not the wall's.
    assert np.allclose(field.light[1:], (-0.5, -0.8, 0.3, -0.4, 0.2), atol=0.05)
    # Nothing changes where the way to the chart leaves the work: the
    # mount says nothing of the wall the chart stands on.
    assert chart is not None
    assert abs(field.at[0] - 0.45) < 0.03 and abs(field.at[1] - 0.22) < 0.02
    made = evenness.apply(picture, field)
    quad = np.array(work)
    (x0, y0), (x1, y1) = quad.min(axis=0), quad.max(axis=0)
    left, right, top, foot = x0 + 0.03, x1 - 0.03, y0 + 0.04, y1 - 0.04
    places = [(left, top), (right, top), (left, foot), (right, foot)]
    before, after = _wall(picture, *places), _wall(made, *places)
    assert max(before) / min(before) > 1.6 and max(after) / min(after) < 1.05
    # The same with no chart and no frame; a painting's own edge is no mount.
    bare = evenness.find(*SCENES["a mount, no chart"]())
    assert bare is not None and bare.border
    plain = evenness.find(*scene())
    assert plain is not None and not plain.border


def test_a_mount_is_looked_for_past_its_frames_shade_and_past_the_frame() -> None:
    """His cows of 2026-12-06, in light from a window beside them: the
    frame's shade lay on the mount further than the band begins, and the
    mount was just too far off its field to tell."""
    picture, work, surround, chart = SCENES["a mount in its frame's shade"]()
    assert evenness._by_band(*_seen(picture, work), 0.0) is None
    field = evenness.find(picture, work, surround, chart)
    assert field is not None and field.border
    assert np.allclose(field.light[1:], (-0.5, -0.8, 0.3, -0.4, 0.2), atol=0.05)
    # Corners set on the frame: its bar lies before the mount.
    picture, work, surround, chart = SCENES["a mount"]()
    assert surround is not None
    framed = evenness.find(picture, surround, None, chart)
    assert framed is not None and framed.border
    assert np.allclose(framed.light[1:], (-0.5, -0.8, 0.3, -0.4, 0.2), atol=0.05)


def test_a_mount_cut_away_on_one_side_tells_the_light_by_the_other_three() -> None:
    """His cows of 2026-12-06 once more: he set the corners close above
    the top row of prints, so the band at the top lay on the prints, and
    the scan went without its light evened. Three sides of a mount tell
    it as well; two do not, nor does a painting with no mount."""
    picture, work, surround, chart = SCENES["a mount cut close at the top"]()
    field = evenness.find(picture, work, surround, chart)
    assert field is not None and field.border and field.sides == 3
    whole = evenness.find(*SCENES["a mount, no chart"]())
    assert whole is not None and whole.sides == 4
    # The same light as the whole mount tells, counted from the cut's own middle.
    assert abs(field.spread / whole.spread - 1) < 0.12
    (x0, y0), (x1, y1) = np.array(work).min(axis=0), np.array(work).max(axis=0)
    two = evenness.find(picture, _quad(x0 + 0.065, y0, x1, y1), surround, chart)
    assert two is None or not two.border


def _seen(
    picture: NDArray[np.uint8], work: Quad
) -> tuple[NDArray[np.float64], NDArray[np.float64], NDArray[np.bool_], NDArray[np.float64]]:
    """What :func:`evenness._by_band` is given of ``picture``."""
    light = evenness._linear(picture)
    seen = light @ np.array(evenness.LUMA)
    usable = (seen > evenness.DARK) & (light.max(axis=2) < evenness.TOP) & (light.min(axis=2) > 0)
    rows, columns = picture.shape[:2]
    return light, seen, usable, np.array(work, np.float64) * [columns, rows]


def test_a_mount_too_narrow_to_tell_leaves_it_to_the_wall() -> None:
    field = evenness.find(*SCENES["a narrow mount"]())
    assert field is not None and not field.border
    # A field kept before the mount was looked at is read as the wall's.
    said = field.to_json()
    del said["border"]
    assert evenness.Field.from_json(said) == field


# The phone's lamp: a made-up pair (the core is held to the same,
# ``core/scan/tools/even.py``).

LampScene = tuple[NDArray[np.float32], NDArray[np.float32], float, NDArray[np.uint8], Quad, float]
#: A lens of 24 mm on a 35 mm film: its length over the picture's diagonal.
LENS = 24 / 43.27
#: The room's light in the lamp's scenes: a plane (the lamp tells no bend).
LAMP_BY = (-0.2, -0.5, 0.35)


def lamp_scene(
    by: tuple[float, ...] = LAMP_BY, strength: float = 2.0, turn: float = 28.0, beam: float = 0.0
) -> LampScene:
    """A painting on a wall in the room's light ``by``, photographed from
    the front (the picture), and from ``turn`` degrees beside it twice:
    without the lamp, and with a lamp at the lens that adds ``strength``
    of the room's light at the work's middle (``beam``: so much less at
    45° off its axis, in logs, a lamp that is no even one)."""
    rng = np.random.default_rng(7)
    light = np.empty((ROWS, COLUMNS, 3))
    light[:] = WALL
    _work(light, WORK, rng)
    grain = cv2.GaussianBlur(rng.uniform(0.6, 1.4, (ROWS, COLUMNS)), (0, 0), 1.2)
    paint = light[..., 1] * (0.5 + 0.5 * grain / grain.mean())
    lit = _lit(by)[..., 1]
    picture = _code(np.repeat((paint * lit)[..., None], 3, axis=2))

    # The pair's lens: beside the work, turned to its middle. The wall is
    # the plane z = 0, a place of the picture so many of its widths.
    rows, columns = 768, 1024
    length = LENS * float(np.hypot(columns, rows))
    lens = np.array([[length, 0, columns / 2], [0, length, rows / 2], [0, 0, 1]])
    middle = np.array([0.5, 0.5 * ROWS / COLUMNS, 0.0])
    angle = np.radians(turn)
    eye = middle + 1.25 * np.array([np.sin(angle), 0.0, -np.cos(angle)])
    ahead = (middle - eye) / np.linalg.norm(middle - eye)
    right = np.cross([0.0, 1.0, 0.0], ahead)
    right /= np.linalg.norm(right)
    turned = np.stack([right, np.cross(ahead, right), ahead])
    moved = -turned @ eye
    to_pair = (
        lens
        @ np.stack([turned[:, 0], turned[:, 1], moved], axis=1)
        @ np.diag([1 / COLUMNS, 1 / COLUMNS, 1.0])
    )

    def seen(of: NDArray[np.float64], by_: NDArray[np.float64]) -> NDArray[np.float64]:
        out: NDArray[np.float64] = cv2.warpPerspective(
            of, by_, (columns, rows), flags=cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE
        )
        return out

    ys, xs = np.mgrid[0:rows, 0:columns]
    rays = np.linalg.inv(lens) @ np.stack([xs.ravel() + 0.5, ys.ravel() + 0.5, np.ones(xs.size)])
    rays /= np.linalg.norm(rays, axis=0)
    world = turned.T @ rays
    way = -eye[2] / world[2]
    slant = np.abs(world[2])
    off = np.arccos(np.clip(rays[2], -1, 1))
    lamp = (slant / way**2 * np.exp(-beam * np.tan(off) ** 2)).reshape(rows, columns)
    lamp *= (
        strength
        * float(seen(lit, to_pair)[rows // 2, columns // 2])
        / lamp[rows // 2, columns // 2]
    )
    room = seen(paint * lit, to_pair)
    # The hand moved a little between the two.
    shift = np.array([[1.0, 0.004, 3.0], [-0.004, 1.0, -2.0], [0.0, 0.0, 1.0]])
    with_lamp = seen(paint * lit, shift @ to_pair) + seen(
        paint, shift @ to_pair
    ) * cv2.warpPerspective(
        lamp, shift, (columns, rows), flags=cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE
    )
    scale = 3.0
    return (
        (room * 0.5).astype(np.float32),
        (with_lamp * 0.5 / scale).astype(np.float32),
        scale,
        picture,
        WORK,
        LENS,
    )


LAMP_SCENES: dict[str, Callable[[], LampScene]] = {
    "a lamp": lamp_scene,
    "a lamp from the left": lambda: lamp_scene(turn=-24.0, strength=1.2),
    "a weak lamp": lambda: lamp_scene(strength=0.4),
    "even light": lambda: lamp_scene(by=(-0.2, 0.05, -0.04)),
}


def _across(field: evenness.Field, by: tuple[float, ...]) -> float:
    """The most the field is off ``by`` within the work (logs of light,
    their middles apart left out)."""
    quad = np.array(WORK)
    x, y = np.meshgrid(np.linspace(0.05, 0.95, 9), np.linspace(0.05, 0.95, 9))
    top = quad[0] + (quad[1] - quad[0]) * x[..., None]
    bottom = quad[3] + (quad[2] - quad[3]) * x[..., None]
    at = top + (bottom - top) * y[..., None]
    said = evenness._poly(np.array(field.light), at[..., 0] - 0.5, at[..., 1] - 0.5)
    true = evenness._poly(np.array([*by, 0, 0, 0, 0, 0, 0][:6]), at[..., 0] - 0.5, at[..., 1] - 0.5)
    apart = (said - said.mean()) - (true - true.mean())
    return float(np.abs(apart).max())


def test_the_phones_lamp_tells_the_rooms_light_where_no_wall_does() -> None:
    room, lit, scale, picture, work, lens = lamp_scene()
    field = evenness.by_lamp(room, lit, scale, picture, work, lens)
    assert field is not None and field.lamp and not field.border and field.sides == 0
    assert _across(field, LAMP_BY) < 0.03
    assert field.red == [0.0, 0.0, 0.0] and field.blue == [0.0, 0.0, 0.0]
    assert evenness.Field.from_json(field.to_json()) == field
    # From the other side, a weaker lamp: the same light.
    other = evenness.by_lamp(*LAMP_SCENES["a lamp from the left"]())
    assert other is not None and _across(other, LAMP_BY) < 0.03


def test_a_weak_lamp_and_light_all_but_even_tell_nothing() -> None:
    assert evenness.by_lamp(*LAMP_SCENES["a weak lamp"]()) is None
    assert evenness.by_lamp(*LAMP_SCENES["even light"]()) is None
    room, lit, scale, picture, work, lens = lamp_scene()
    # Two photographs that are not one view, a lens that is none.
    assert evenness.by_lamp(room, lit[::-1].copy(), scale, picture, work, lens) is None
    assert evenness.by_lamp(room, lit, scale, picture, work, 0.0) is None


def test_a_wall_and_a_lamp_far_apart_go_by_the_one_that_changes_less() -> None:
    """His bridge of 2026-12-06: 3.3 times by the wall, whose ring took in
    the shadow under the canvas, 2.15 by the lamp; his tram and his cows
    had the two within 1.25 of each other."""
    work = ((0.2, 0.2), (0.8, 0.2), (0.8, 0.8), (0.2, 0.8))
    none = [0.0, 0.0, 0.0]

    def told(light: list[float], spread: float, **kind: bool) -> evenness.Field:
        return evenness.Field(
            light + [0.0] * (6 - len(light)), none, none, (0.5, 0.1), 0.02, 4, spread, **kind
        )

    wall = told([0.0, -0.45, -1.0, 0.0, -0.8, 0.0], 3.3)
    lamp = told([0.0, -0.45, -0.55], 2.15, lamp=True)
    assert evenness.apart(wall, lamp, work) == pytest.approx(evenness.apart(lamp, wall, work))
    assert evenness.apart(wall, lamp, work) > evenness.APART_MOST
    assert evenness.chosen(wall, lamp, work) is lamp
    # The lamp says more than the wall: the wall's word stays.
    assert (
        evenness.chosen(
            told([0.0, -0.45, -0.55], 2.15), told([0.0, -0.45, -1.4], 3.6, lamp=True), work
        ).lamp
        is False
    )
    # Near each other: the wall's.
    near = told([0.0, -0.4, -0.5], 2.0, lamp=True)
    assert evenness.apart(told([0.0, -0.45, -0.55], 2.15), near, work) < evenness.APART_MOST
    assert evenness.chosen(told([0.0, -0.45, -0.55], 2.15), near, work).lamp is False
    # A border's word is not doubted, and either alone is the light.
    mount = told([0.0, -0.45, -1.0, 0.0, -0.8, 0.0], 3.3, border=True)
    assert evenness.chosen(mount, lamp, work) is mount
    assert evenness.chosen(None, lamp, work) is lamp
    assert evenness.chosen(wall, None, work) is wall
    assert evenness.chosen(None, None, work) is None


def test_a_wall_read_the_same_from_further_out_is_sure() -> None:
    """Mateusz 2026-12-06 20:26 UTC: "Wolę szybszy skan gdy błysk nie jest
    potrzebny". His bridge's wall read 3.5 times from beside the canvas
    (its shadow) and 1.9 from a little further out, where his other walls
    read the same from both."""
    picture, work, surround, chart = scene()
    field, sure = evenness.twice(picture, work, surround, chart)
    assert field == evenness.find(picture, work, surround, chart) and sure
    # A mount's word is as it is, and spares the scan nothing.
    picture, work, surround, chart = scene(mount=0.06)
    field, sure = evenness.twice(picture, work, surround, chart)
    assert field is not None and field.border and not sure
    # No wall: nothing, and nothing sure.
    picture, work, surround, chart = scene(blotches=0.5)
    assert evenness.twice(picture, work, surround, chart) == (None, False)

    square = ((0.2, 0.2), (0.8, 0.2), (0.8, 0.8), (0.2, 0.8))
    none = [0.0, 0.0, 0.0]

    def told(light: list[float], spread: float, **kind: bool) -> evenness.Field:
        return evenness.Field(
            light + [0.0] * (6 - len(light)), none, none, (0.5, 0.1), 0.02, 4, spread, **kind
        )

    near = told([0.0, -0.45, -1.0, 0.0, -0.8, 0.0], 3.3)
    far = told([0.0, -0.45, -0.55], 1.9)
    # Far apart: the ring further out is gone by, and it is not sure.
    assert evenness.apart(near, far, square) > evenness.RING_DOUBT
    assert evenness.settled(near, far, square) == (far, False)
    # A little apart: the wall's word as it was, not sure.
    some = told([0.0, -0.45, -0.75], 2.05)
    assert evenness.RING_SURE < evenness.apart(far, some, square) <= evenness.RING_DOUBT
    assert evenness.settled(far, some, square) == (far, False)
    # The same from both: sure.
    same = told([0.0, -0.44, -0.57], 1.92)
    assert evenness.settled(far, same, square) == (far, True)
    # Nothing further out, or a mount there or here: as it was, not sure.
    assert evenness.settled(far, None, square) == (far, False)
    mount = told([0.0, -0.45, -0.55], 1.9, border=True)
    assert evenness.settled(far, mount, square) == (far, False)
    assert evenness.settled(mount, same, square) == (mount, False)
    assert evenness.settled(None, same, square) == (None, False)


def test_a_wall_lit_past_the_pictures_white_tells_the_light_in_the_light_itself() -> None:
    """His Girl with a Pearl of 2026-12-08 on a table with a lamp from
    the left: where the wall is lighter than the chart's white a picture
    shows nothing of it, and the same wall tells the whole light in the
    photograph's light as it was."""
    light, work, surround, chart = lit_scene(by=LAMP, chart=CHART_RIGHT)
    picture = _code(light)
    past = evenness._linear(picture).max(axis=2) >= evenness.TOP
    assert past[:, : COLUMNS // 6].mean() > 0.9  # the wall on the left is past white
    assert evenness.find(picture, work, surround, chart) is None

    field = evenness.by_light(light, work, surround, chart)
    assert field is not None
    assert not field.border
    assert field.sides >= 3
    assert 2.8 < field.spread < 3.4
    assert _across(field, LAMP) < 0.02

    told, sure = evenness.twice_by_light(light, work, surround, chart)
    assert told is not None and sure


def test_the_light_itself_tells_what_the_picture_does_where_nothing_is_past_white() -> None:
    light, work, surround, chart = lit_scene()
    seen = evenness.find(_code(light), work, surround, chart)
    told = evenness.by_light(light, work, surround, chart)
    assert seen is not None and told is not None
    assert np.allclose(told.light, seen.light, atol=0.02)
    assert abs(told.spread - seen.spread) < 0.03
    # A mount is the scan's to read once its reflections are gone.
    light, work, surround, chart = lit_scene(mount=0.07, shade=SHADE)
    seen = evenness.find(_code(light), work, surround, chart)
    told = evenness.by_light(light, work, surround, chart)
    assert seen is not None and seen.border
    assert told is None or not told.border
    # And what tells nothing in a picture tells nothing here.
    assert evenness.by_light(*lit_scene(work=_quad(0.0, 0.3, 1.0, 1.0))) is None
    assert evenness.by_light(*lit_scene(blotches=0.45)) is None
    assert evenness.twice_by_light(*lit_scene(blotches=0.45)) == (None, False)
