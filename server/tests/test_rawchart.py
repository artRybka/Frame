"""A colour chart read in the sensor's light, on the phone (Mateusz
2026-12-05 09:08 UTC: "Musimy przepisać szukanie karty i korektę koloru
na telefon"), and how light the work is then shown, his choice at each
scan. Drawn charts in a made-up sensor's light."""

from __future__ import annotations

import numpy as np
from PIL import Image
from test_colorchecker import _board, _scene

from frame_server.imaging import brightness, rawchart
from frame_server.imaging.color import linear_to_oklab, srgb_to_linear
from frame_server.imaging.colorchecker import REFERENCE

#: A made-up sensor: its channels run into each other, its white is a
#: lamp's, and it takes a tenth of the light (ProRAW keeps headroom).
SENSOR = np.array([[0.7, 0.25, 0.05], [0.1, 0.8, 0.1], [0.02, 0.18, 0.8]]) * [1.4, 1.0, 0.6]


def _sensed(scene: np.ndarray, scale: float = 0.1) -> np.ndarray:
    light = srgb_to_linear(scene / 255).astype(np.float64)
    return (light @ SENSOR.T * scale).astype(np.float32)


def test_finds_the_chart_and_puts_its_colours_back() -> None:
    light = _sensed(_scene(_board(REFERENCE)))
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
    patches = (srgb_to_linear(REFERENCE / 255) @ SENSOR.T * 0.1).astype(np.float64)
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
    greys = np.array(brightness.TRUE)
    img = Image.fromarray(np.repeat(greys[None, :, None], 3, axis=2).astype(np.uint8))
    for at, wanted in ((0.0, brightness.TRUE), (1.0, brightness.PHONE)):
        got = np.asarray(brightness.apply(img, at))[0, :, 1].astype(float)
        assert np.abs(got - np.array(wanted)).max() <= 1.5
    half = np.asarray(brightness.apply(img, 0.5))[0, :, 1].astype(float)
    assert np.abs(half - (np.array(brightness.TRUE) + np.array(brightness.PHONE)) / 2).max() <= 2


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
