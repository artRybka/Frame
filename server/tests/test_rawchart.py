"""A colour chart read in the sensor's light, on the phone (Mateusz
2026-12-05 09:08 UTC: "Musimy przepisać szukanie karty i korektę koloru
na telefon"), and how light the work is then shown, his choice at each
scan. Drawn charts in a made-up sensor's light."""

from __future__ import annotations

import cv2
import numpy as np
from PIL import Image
from test_colorchecker import _board, _scene

from frame_server.imaging import brightness, rawchart
from frame_server.imaging.color import linear_to_oklab, srgb_to_linear

#: A made-up sensor: its channels run into each other, its white is a
#: lamp's, and it takes a tenth of the light (ProRAW keeps headroom).
SENSOR = np.array([[0.7, 0.25, 0.05], [0.1, 0.8, 0.1], [0.02, 0.18, 0.8]]) * [1.4, 1.0, 0.6]


def _sensed(scene: np.ndarray, scale: float = 0.1) -> np.ndarray:
    light = srgb_to_linear(scene / 255).astype(np.float64)
    return (light @ SENSOR.T * scale).astype(np.float32)


def test_finds_the_chart_and_puts_its_colours_back() -> None:
    light = _sensed(_scene(_board(rawchart.patches())))
    chart = rawchart.find(light)
    assert chart is not None
    assert chart.left < 0.01
    assert chart.used >= 22
    true = rawchart.true(light, chart)
    # A field of the painting comes back as it was.
    field = srgb_to_linear(np.array([170, 60, 50]) / 255)
    got = true[400:500, 350:550].reshape(-1, 3).mean(0)
    assert np.linalg.norm(linear_to_oklab(got) - linear_to_oklab(field)) < 0.01


def test_no_chart_no_fit() -> None:
    assert rawchart.find(_sensed(_scene(None))) is None


def test_a_patch_at_the_sensors_top_is_left_out() -> None:
    patches = (rawchart._REFERENCE @ SENSOR.T * 0.1).astype(np.float64)
    # The sensor stops at the yellow patch's red: it says nothing there.
    top = float(patches.max()) * 1.2
    patches[15, 0] = top
    fitted = rawchart.fit(patches, top)
    assert fitted is not None
    _, left, used = fitted
    assert used == 23
    assert left < 0.005


def test_within_keeps_hue_and_light() -> None:
    light = np.array([[1.6, 0.4, 0.1], [-0.05, 0.3, 0.6]], np.float32)
    out = rawchart.within(light)
    assert (out >= 0).all() and (out <= 1).all()
    before = linear_to_oklab(np.clip(light, 0, None))
    after = linear_to_oklab(out)
    hue = lambda x: np.degrees(np.arctan2(x[:, 2], x[:, 1]))  # noqa: E731
    assert np.abs(hue(before) - hue(after)).max() < 12


def test_brightness_moves_greys_from_the_charts_to_the_phones() -> None:
    greys = np.array(brightness.CHART_GREYS)
    img = Image.fromarray(np.repeat(greys[None, :, None], 3, axis=2).astype(np.uint8))
    for at, wanted in ((0.0, brightness.CHART_GREYS), (1.0, brightness.PHONE_GREYS)):
        got = np.asarray(brightness.apply(img, at))[0, :, 1].astype(float)
        assert np.abs(got - np.array(wanted)).max() <= 1.5
    half = np.asarray(brightness.apply(img, 0.5))[0, :, 1].astype(float)
    between = (np.array(brightness.CHART_GREYS) + np.array(brightness.PHONE_GREYS)) / 2
    assert np.abs(half - between).max() <= 2


def test_below_the_charts_light_the_dark_tones_are_deeper_and_the_light_stay() -> None:
    """Mateusz 2026-12-07 21:03 UTC, of a dark portrait at the chart's own
    light: "wyszedł zdecydowanie zbyt blady"; 21:19, shown the black alone
    made deeper: "powinno chyba też dotknąć innych, ciemnych tonów". Below
    0 the greys go towards where his phone's photographs have them: the
    dark half deeper, the light half where it was, nothing cut off."""
    greys = np.array(brightness.CHART_GREYS)
    deep_ = np.array(brightness.DEEP_GREYS)
    assert (deep_[:2] == greys[:2]).all() and (deep_[2:] < greys[2:]).all()
    # Deeper the darker: the black most, the middle grey least.
    assert (np.diff(greys[2:] - deep_[2:]) > 0).all() and (np.diff(deep_) < 0).all()
    img = Image.fromarray(np.repeat(greys[None, :, None], 3, axis=2).astype(np.uint8))
    deep = np.asarray(brightness.apply(img, -1.0))[0, :, 1].astype(float)
    assert np.abs(deep - deep_).max() <= 1.5 and deep[-1] < 20
    half = np.asarray(brightness.apply(img, -0.5))[0, :, 1].astype(float)
    assert np.abs(half - (greys + deep_) / 2).max() <= 2
    assert (
        np.asarray(brightness.apply(img, -3.0)).tolist()
        == np.asarray(brightness.apply(img, -1.0)).tolist()
    )
    # Darker than the chart's black is still told apart: a toe, not a cut.
    ramp = np.arange(0, 256, dtype=np.uint8)
    shown = np.asarray(
        brightness.apply(Image.fromarray(np.repeat(ramp[None, :, None], 3, axis=2)), -1.0)
    )[0, :, 1]
    assert (np.diff(shown.astype(int)) >= 0).all() and shown[0] == 0 and shown[255] == 255
    assert shown[40] > shown[10] > 0 and (shown.astype(int) <= ramp.astype(int) + 1).all()
    assert (shown[205:].astype(int) - ramp[205:]).min() >= -1  # the light tones stay
    # Where it starts: a third of that way (21:29 UTC: "E to za mocno. 1/3 z tego wzmocnienia.").
    assert brightness.DEFAULT == -0.33


def test_brightness_keeps_hue_and_saturation() -> None:
    colours = np.array([[150, 90, 40], [60, 90, 120], [120, 40, 50]], np.uint8)[None]
    lit = np.asarray(brightness.apply(Image.fromarray(colours), 0.75)).astype(float)
    before = linear_to_oklab(srgb_to_linear(colours[0] / 255))
    after = linear_to_oklab(srgb_to_linear(lit[0] / 255))
    hue = lambda x: np.degrees(np.arctan2(x[:, 2], x[:, 1]))  # noqa: E731
    chroma = lambda x: np.hypot(x[:, 1], x[:, 2])  # noqa: E731
    assert (after[:, 0] > before[:, 0]).all()
    assert np.abs(hue(before) - hue(after)).max() < 3
    # Lighter colours carry their saturation along: the chroma does not fall.
    assert (chroma(after) >= chroma(before) * 0.98).all()


def test_the_side_photographs_learn_the_firsts_way_to_its_charts_colours() -> None:
    """The side photographs are the phone's pictures (no sensor's light
    there): the first was taken both ways at once, and what the phone made
    of each colour there and what the chart says it is are the table the
    side ones go through."""
    rng = np.random.default_rng(5)
    # A painting's colours run into one another: no colour stands alone.
    coarse = rng.integers(20, 235, (8, 10, 3)).astype(np.float32)
    true_ = np.clip(cv2.resize(coarse, (400, 300), interpolation=cv2.INTER_CUBIC), 0, 255)
    true_ = true_.astype(np.uint8)

    def phone(img: np.ndarray) -> np.ndarray:
        light = srgb_to_linear(img / 255)
        light = np.clip(
            light @ np.array([[1.2, -0.15, -0.05], [-0.1, 1.15, -0.05], [0, -0.2, 1.2]]).T, 0, 1
        )
        coded = np.where(light <= 0.0031308, light * 12.92, 1.055 * light ** (1 / 2.4) - 0.055)
        return np.round(np.clip(coded**0.85 * 255, 0, 255)).astype(np.uint8)

    table = rawchart.learn(phone(true_), true_)
    # The same work from the side: its colours, a little lighter or darker.
    side = np.clip(true_[50:250, 80:330].astype(int) + rng.integers(-6, 7, (200, 250, 1)), 0, 255)
    side = side.astype(np.uint8)
    back = rawchart.through(phone(side), table)
    before = np.abs(phone(side).astype(int) - side).mean()
    after = np.abs(back.astype(int) - side).mean()
    assert after < before / 4 and after < 3


def test_the_veil_of_the_lens_is_taken_off_the_darks() -> None:
    """Mateusz 2026-12-05 16:24 UTC ("ten obraz w rzeczywistości nie jest
    blady. Ma czystą czerń … Na nim czerń także jest szara"): the lens
    spreads a little of the picture's light over all of it. A fit of
    three colours alone left the chart's black 8 levels light, and every
    dark of the work with it; the fourth column takes the veil off."""
    patches = (rawchart._REFERENCE @ SENSOR.T * 0.1).astype(np.float64)
    veil = np.array([0.0015, 0.0013, 0.0009])
    fitted = rawchart.fit(patches + veil, float(patches.max()) * 2)
    assert fitted is not None
    matrix, left, used = fitted
    assert matrix.shape == (3, 4) and used == 24 and left < 0.003
    black = np.hstack([patches[23] + veil, 1.0]) @ matrix.T
    assert np.abs(brightness._code(black) - brightness._code(rawchart._REFERENCE[23])).max() < 1.5
    # A chart kept before the veil was known puts colours as it did.
    old = rawchart.RawChart.from_json(
        {"corners": [[0, 0]] * 4, "matrix": np.eye(3).tolist(), "left": 0.01, "used": 24}
    )
    assert np.array(old.matrix).shape == (3, 4)
    light = np.full((2, 2, 3), 0.2, np.float32)
    assert np.allclose(rawchart.true(light, old), 0.2)


def test_the_charts_patches_are_those_made_since_2014() -> None:
    """Mateusz 2026-12-05 17:21 UTC: "Karta to Calibrite ColorChecker
    Passport Photo 2 kupiona miesiąc temu." The patches' paints were
    changed in November 2014; the fit goes by what their maker measures
    of them since (L*a*b*, D50), not by the older sRGB table, which is
    0.010 off what sRGB shows of them in OKLab on average and 0.023 on the
    blue."""
    from frame_server.imaging import colorchecker

    now = linear_to_oklab(np.clip(rawchart._REFERENCE, 0, 1)).astype(np.float64)
    old = linear_to_oklab(colorchecker._REFERENCE).astype(np.float64)
    apart = np.linalg.norm(now - old, axis=1)
    assert 0.008 < apart.mean() < 0.012 and apart.argmax() == 12 and 0.02 < apart.max() < 0.026
    # The white: L* 95.19, a hair yellow; the black: L* 20.64.
    assert np.allclose(rawchart._REFERENCE[18] @ rawchart.LUMA, 0.881, atol=0.002)
    assert np.allclose(rawchart._REFERENCE[23] @ rawchart.LUMA, 0.0314, atol=0.0005)
    # How light the six greys are is where the brightness starts from.
    greys = brightness._code(rawchart._REFERENCE[18:] @ rawchart.LUMA)
    assert np.abs(greys - np.array(brightness.CHART_GREYS)).max() < 0.06
    # A chart to draw is what sRGB shows of them.
    assert rawchart.patches().shape == (24, 3) and rawchart.patches()[17, 0] == 0


def test_a_chart_a_little_off_all_over_is_still_the_chart() -> None:
    """Mateusz 2026-12-06 22:30 UTC: "Ostatni skan - dlaczego nie
    wykorzystał karty koloru?" His chart stood whole above the canvas in
    a warm, mixed light: every patch a little off once put back and none
    far (0.0271, where it had been 0.009 to 0.017 in thirty scans), and
    it was refused at 0.025 without a word."""
    base = rawchart.patches().astype(np.float64)

    def off(by: float) -> np.ndarray:
        rng = np.random.default_rng(1)
        return np.clip(base + rng.normal(0, by, base.shape), 0, 255).astype(np.uint8)

    light = _sensed(_scene(_board(off(12))))
    chart = rawchart.find(light)
    assert chart is not None and 0.025 < chart.left < rawchart.LEFT_MOST
    assert chart.used >= 20
    # What it gives is still near the colours: a field of the painting.
    field = srgb_to_linear(np.array([170, 60, 50]) / 255)
    got = rawchart.true(light, chart)[400:500, 350:550].reshape(-1, 3).mean(0)
    assert np.linalg.norm(linear_to_oklab(got) - linear_to_oklab(field)) < 0.04
    # Further off than that it is no chart to go by.
    far = rawchart.find(_sensed(_scene(_board(off(24)))))
    assert far is None
    # A patch is left out as before: only one far off the others.
    assert rawchart.OUTLYING == 0.025 < rawchart.LEFT_MOST
