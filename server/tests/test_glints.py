"""The sparks of a canvas's weave taken out of a scan (`imaging/glints.py`)."""

import numpy as np

from frame_server.imaging import glints


def _canvas(rows: int = 240, columns: int = 320, seed: int = 7) -> np.ndarray:
    """A made-up painting: two plain fields with a little grain, a dark
    one and a light one."""
    rng = np.random.default_rng(seed)
    picture = np.empty((rows, columns, 3), np.float64)
    picture[:, : columns // 2] = (70, 48, 44)
    picture[:, columns // 2 :] = (206, 150, 140)
    picture += rng.normal(0, 2.0, picture.shape)
    return np.clip(picture, 0, 255).astype(np.uint8)


def _sparks(picture: np.ndarray, seed: int = 3, every: int = 12) -> list[tuple[int, int]]:
    """Small white dashes on a grid, as threads' tops throw them back."""
    rng = np.random.default_rng(seed)
    rows, columns = picture.shape[:2]
    places = []
    for y in range(20, rows - 20, every):
        for x in range(20, columns - 20, every):
            if rng.random() < 0.5:
                continue
            long = int(rng.integers(2, 6))
            picture[y : y + 2, x : x + long] = (236, 232, 226)
            places.append((y, x))
    return places


def with_sparks() -> tuple[np.ndarray, list[list[float]] | None, int]:
    picture = _canvas()
    _sparks(picture)
    return picture, None, glints.LENGTH


def with_painted_lights() -> tuple[np.ndarray, list[list[float]] | None, int]:
    """Sparks, and what is painted: a white blob, a long white line, a
    red dot, and the work only a part of the photograph."""
    picture = _canvas(300, 400, seed=11)
    _sparks(picture, seed=5)
    picture[60:90, 70:104] = (240, 238, 232)  # a collar's white
    picture[150:153, 40:160] = (238, 236, 230)  # a line drawn with a brush
    picture[200:204, 300:304] = (220, 40, 30)  # a dot of red
    work = [[0.1, 0.1], [0.9, 0.1], [0.9, 0.9], [0.1, 0.9]]
    return picture, work, glints.LENGTH


def of_a_large_work() -> tuple[np.ndarray, list[list[float]] | None, int]:
    picture = _canvas(200, 260, seed=2)
    _sparks(picture, seed=9, every=8)
    return picture, None, glints.LENGTH_LEAST


#: The made-up photographs the phone's core is held to (`core/scan/tools/glint.py`).
SCENES = {"sparks": with_sparks, "painted": with_painted_lights, "large": of_a_large_work}


def test_the_sparks_go_and_the_paint_about_them_stays() -> None:
    plain = _canvas()
    picture = plain.copy()
    places = _sparks(picture)
    out = glints.apply(picture)
    assert len(places) > 100
    spark = (picture.astype(int) - plain).max(axis=2) > 40
    # A spark is left a little lighter than its paint, no more.
    left = (out.astype(int) - plain)[spark]
    assert left.mean() < 30
    assert (picture.astype(int) - plain)[spark].mean() > 80
    # A place with no spark near it is as it was, to the level.
    quiet = np.ones(picture.shape[:2], bool)
    for y, x in places:
        quiet[max(0, y - 4) : y + 6, max(0, x - 4) : x + 10] = False
    assert (out[quiet] == picture[quiet]).all()


def test_what_is_painted_stays() -> None:
    picture, work, length = with_painted_lights()
    out = glints.apply(picture, work, length)
    # The collar's white and the brush's line are their own surroundings.
    assert (out[64:86, 74:100] == picture[64:86, 74:100]).all()
    assert np.abs(out[150:153, 60:140].astype(int) - picture[150:153, 60:140]).max() <= 1
    # A dot of a colour is no spark.
    assert (out[200:204, 300:304] == picture[200:204, 300:304]).all()
    # Something went all the same…
    assert (out != picture).any()
    # …and nothing outside the work's corners.
    rows, columns = picture.shape[:2]
    top, bottom, left, right = glints.box(rows, columns, work)
    outside = np.ones((rows, columns), bool)
    outside[top:bottom, left:right] = False
    assert (out[outside] == picture[outside]).all()


def test_a_line_is_as_long_as_a_thread_is_wide() -> None:
    assert glints.length(4800, None) == glints.LENGTH
    # His Girl with a Pearl: 16 pixels a millimetre.
    assert glints.length(4800, 300) == 17
    assert glints.length(4800, 600) == 9
    assert glints.length(4800, 2000) == glints.LENGTH_LEAST
    # A small work near the lens: never more than was tried.
    assert glints.length(6000, 150) == glints.LENGTH
    assert all(glints.length(5000, mm) % 2 == 1 for mm in range(100, 2000, 37))


def test_a_shorter_line_takes_only_smaller_sparks() -> None:
    picture = _canvas(120, 160, seed=4)
    picture[40:42, 30:34] = (236, 232, 226)  # four pixels long
    picture[80:82, 30:41] = (236, 232, 226)  # eleven
    long = glints.apply(picture, None, glints.LENGTH)
    short = glints.apply(picture, None, glints.LENGTH_LEAST)
    assert (long[40:42, 30:34].astype(int) < 150).all() and (
        short[40:42, 30:34].astype(int) < 150
    ).all()
    assert (long[80:82, 31:40].astype(int) < 150).all()
    assert (short[80:82, 32:39] == picture[80:82, 32:39]).all()
