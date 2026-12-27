"""Further frames (OpenPaper): the file their firmware shows as it comes,
the dither to their own inks, each frame's line and what it is answered,
and that nothing of it touches the main frame."""

from __future__ import annotations

import io
import itertools
import json
import shutil
import struct
from datetime import UTC, datetime, timedelta

import cv2
import numpy as np
import pytest
from conftest import jpeg_bytes
from fastapi.testclient import TestClient
from PIL import Image

from frame_server.frames import ExtraFrame, FrameUpdate, NewFrame, bmp, chart, inked
from frame_server.frames.aims import Found
from frame_server.frames.extra import (
    BACK_FOR_IT,
    BACK_STEPS,
    SLEEP_LEAST,
    SLEEP_MOST,
    next_change,
    next_check,
    shape,
)
from frame_server.frames.kinds import INK_CODES, OPENPAPER_L
from frame_server.frames.models import Show
from frame_server.imaging import brightness, gamut
from frame_server.imaging.caption import card_masks
from frame_server.imaging.color import linear_to_oklab, linear_to_u8, u8_to_linear
from frame_server.imaging.layout import Crop, Fit, Orientation, canvas_size
from frame_server.imaging.palette import Palette, PaletteColor
from frame_server.imaging.pipeline import LayoutSettings, RenderSettings, plan_for
from frame_server.imaging.text import TextBlock
from frame_server.imaging.tone import map_to_inks as tone_map
from frame_server.imaging.tone import tone_curve
from frame_server.library import Item, ItemKind, Playlist, PlaylistKind, PlaylistRules
from frame_server.library.models import Framing

KIND = OPENPAPER_L
PALETTE = KIND.palette
#: What the firmware says of itself with every question.
SAID = {
    "x-openpaper-battery-millivolts": "5870",
    "x-openpaper-usb-connected": "0",
    "x-openpaper-charging": "0",
    "x-openpaper-firmware-version": "0.1.54",
    "x-openpaper-display": "epd13",
    "x-openpaper-wakeup": "timer",
    "x-openpaper-wifi-rssi": "-61",
    "x-openpaper-orientation": "1",
}
NOON = datetime(2026, 12, 20, 11, 0, tzinfo=UTC)  # 12:00 in Warsaw


def _work(service, n: int, color: tuple[int, int, int], kind: ItemKind = ItemKind.ARTWORK):
    return service.importer.add_upload(
        jpeg_bytes(color, (640, 480)), kind=kind, title=f"Work {n}", artist="Ala"
    )


def _works(service, count: int = 3):
    colours = [(200, 40, 40), (40, 160, 60), (40, 60, 200), (220, 200, 40), (120, 120, 120)]
    return [_work(service, n, colours[n % len(colours)]) for n in range(count)]


def _asks(service, frame: ExtraFrame, at: datetime, etag: str | None = None, **said: str):
    headers = SAID | {f"x-openpaper-{k.replace('_', '-')}": v for k, v in said.items()}
    if etag is not None:
        headers["if-none-match"] = f'"{etag}"'
    answer = service.frames.answer(frame.token, headers, at)
    assert answer is not None
    return answer


# -- the panel's file -----------------------------------------------------------


def test_the_file_is_the_one_the_firmware_shows_as_it_comes() -> None:
    indices = np.zeros((1600, 1200), dtype=np.uint8)
    indices[0, 0] = PALETTE.index("red")
    indices[0, 1] = PALETTE.index("yellow")
    indices[1599, 1199] = PALETTE.index("white")
    data = bmp.encode(indices, PALETTE)
    # 4 bits a pixel, uncompressed, 1200 wide and written from the top
    # (a negative height): anything else the firmware dithers again.
    assert len(data) == 118 + 600 * 1600
    assert data[:2] == b"BM"
    size, _, _, offset = struct.unpack_from("<IHHI", data, 2)
    assert (size, offset) == (len(data), 118)
    head, width, height, planes, bits, compression = struct.unpack_from("<IiiHHI", data, 14)
    assert (head, width, height, planes, bits, compression) == (40, 1200, -1600, 1, 4, 0)
    # The left pixel in the high half of its byte, in the firmware's codes.
    assert data[118] == (INK_CODES["red"] << 4) | INK_CODES["yellow"]
    assert data[-1] & 0x0F == INK_CODES["white"]
    assert (bmp.decode(data) == bmp.codes(PALETTE)[indices]).all()
    # And any viewer reads it as the inks' nominal colours.
    seen = np.asarray(Image.open(io.BytesIO(data)).convert("RGB"))
    assert (seen == PALETTE.device_u8()[indices]).all()


def test_only_the_panels_inks_are_written() -> None:
    assert sorted(INK_CODES.values()) == [0, 1, 2, 3, 5, 6]  # 4 is no ink
    assert set(PALETTE.names) == set(INK_CODES)
    # Its yellow is about as light as its white: never "the lightest ink".
    assert PALETTE.white_index() == PALETTE.index("white")


def test_a_picture_is_dithered_whole_to_the_frames_inks() -> None:
    img = Image.open(io.BytesIO(jpeg_bytes((180, 90, 40), (800, 600))))
    settings = inked.PRESETS["painting"].model_copy(deep=True)
    made = inked.render(img, settings, KIND.canvas(False), PALETTE)
    assert made.indices.shape == (1200, 1600)
    assert made.original.shape == (1200, 1600, 3)
    assert made.indices.max() < len(PALETTE)
    # An orange is a mix of several inks, not one of them.
    assert len(np.unique(made.indices[500:700, 700:900])) >= 2
    # Its passe-partout is the paper itself.
    assert (made.indices[:20] == PALETTE.white_index()).all()
    panel = made.panel(KIND)
    assert panel.shape == (1600, 1200)
    assert len(made.file(KIND)) == 118 + 600 * 1600


# His OpenPaper L's inks as its chart's plain fields showed them
# (2026-12-20 22:53 UTC): a cool paper, a black a tenth of it.
HIS = Palette(
    name="his",
    colors=tuple(
        PaletteColor(c.name, c.device, seen)
        for c, seen in zip(
            PALETTE.colors,
            [
                (67, 56, 70),
                (179, 192, 195),
                (197, 183, 68),
                (144, 45, 55),
                (24, 85, 158),
                (89, 114, 111),
            ],
            strict=True,
        )
    ),
)


def _shares(indices: np.ndarray, palette: Palette) -> dict[str, float]:
    counts = np.bincount(indices.ravel(), minlength=len(palette)) / indices.size
    return dict(zip(palette.names, (float(v) for v in counts), strict=True))


def _ramp(low: int, high: int) -> Image.Image:
    """Greys from ``low`` on the left to ``high`` on the right."""
    row = np.linspace(low, high, 900).round().astype(np.uint8)
    return Image.fromarray(np.repeat(np.tile(row, (1200, 1))[..., None], 3, axis=2))


def _filling() -> RenderSettings:
    settings = inked.PRESETS["painting"].model_copy(deep=True)
    settings.layout.fit = Fit.FILL
    return settings


def _shown(indices: np.ndarray, palette: Palette) -> np.ndarray:
    """What a colour chart beside the panel would measure of ``indices``
    (OKLab): its inks mix as light."""
    light = palette.perceived_linear()[indices].reshape(-1, 3).mean(axis=0)
    return np.asarray(linear_to_oklab(light.astype(np.float32)), dtype=float)


def _patches(*colours: tuple[int, int, int]) -> Image.Image:
    """Bars of ``colours`` side by side, each 300 wide."""
    img = Image.new("RGB", (300 * len(colours), 4 * 100 * len(colours)))
    for k, colour in enumerate(colours):
        img.paste(colour, (300 * k, 0, 300 * (k + 1), img.height))
    return img


def test_a_colour_is_aimed_at_as_it_is_seen_in_the_room() -> None:
    """Mateusz 2026-12-21 16:06 UTC, of 1.145.627 (the inks taken as
    beside the panel's own paper): "Jest lepiej. Ale na oko - nadal nie
    jest dobrze." The frame hangs in a mat, and beside it its paper is a
    cool grey: every light and middle part was off towards green."""
    light, ab = gamut.greys(HIS)
    inks = HIS.perceived_oklab()
    # The lightest there is is the bare paper and the darkest the black
    # ink, each with its own tone; between them a grey is a grey.
    assert np.allclose(ab[-1], inks[HIS.white_index(), 1:], atol=2e-3)
    assert np.allclose(ab[0], inks[HIS.black_index(), 1:], atol=2e-3)
    middle = (light > 0.5) & (light < 0.7)
    assert np.abs(ab[middle]).max() < 1e-3
    # Dark, a middle grey, a tan, the sand of his picture, white.
    bars = _patches(
        (30, 30, 30), (128, 128, 128), (170, 150, 110), (240, 213, 170), (255, 255, 255)
    )
    made = inked.render(bars, _filling(), KIND.canvas(True), HIS, "room")
    bar = [made.indices[200:1400, 240 * k + 40 : 240 * k + 200] for k in range(5)]
    grey, tan, sand = (_shown(part, HIS) for part in bar[1:4])
    assert np.hypot(grey[1], grey[2]) < 0.006, grey
    # The tan is the tan's own colour (beside its paper the frame had it
    # greener by 0.015 and more).
    wanted = np.asarray(linear_to_oklab(u8_to_linear(np.array([170, 150, 110], dtype=np.uint8))))
    assert np.hypot(tan[1] - wanted[1] * 1.05, tan[2] - wanted[2] * 1.05) < 0.008, (tan, wanted)
    # The sand keeps a warm colour and pays for it in lightness: at its
    # own lightness it was the paper with a few dots, a cold white.
    assert sand[1] > 0.0 and sand[2] > 0.02, sand
    paper = inks[HIS.white_index()]
    assert paper[0] - 0.12 < sand[0] < paper[0] - 0.03, (sand, paper)
    # White is the bare paper, not dotted to take its tone out.
    assert _shares(bar[4], HIS)["white"] > 0.95, _shares(bar[4], HIS)
    # Black and white ink alone: what is between the two, nothing else asked for.
    alone = HIS.subset(["black", "white"])
    only = gamut.within(np.array([[0.6, 0.05, 0.02]], dtype=np.float32), alone, 0.75)
    assert abs(float(only[0, 0]) - 0.6) < 1e-6
    line = gamut.greys(alone)
    assert np.allclose(only[0, 1:], [np.interp(0.6, line[0], line[1][:, k]) for k in (0, 1)])


def test_the_light_parts_go_to_the_paper_as_on_the_main_frame() -> None:
    """Mateusz 2026-12-21 21:35 UTC, of 1.145.628 (every colour as a
    chart beside the frame measures it): "Obraz na ramce nadal zbyt
    żółto-zielony. Na Samsung wygląda niebo lepiej." (21:36: the whole
    picture, not its sky alone.) His photograph with the colour chart had
    the panel showing what was aimed at once more, the picture's own
    colours within 0.01: what the eye minds is not that measure. The main
    frame's look was chosen by his eye (EXPERIMENTS E14): light parts to
    the paper's white and muted, and its own dither has no dot of colour
    in a grey."""
    assert inked.MANNER == "paper"
    # A middle grey, a pale warm sky, the sand, white.
    bars = _patches((128, 128, 128), (226, 216, 190), (240, 213, 170), (255, 255, 255))
    canvas = KIND.canvas(True)

    def bar(made: inked.Inked) -> list[np.ndarray]:
        return [made.indices[200:1400, 300 * k + 40 : 300 * k + 260] for k in range(4)]

    room = bar(inked.render(bars, _filling(), canvas, HIS, "room"))
    paper = bar(inked.render(bars, _filling(), canvas, HIS))
    # A grey is aimed at as black and white ink mix, not as a grey a
    # chart would measure.
    line = gamut.greys(HIS, plain=True)
    grey = _shown(paper[0], HIS)
    assert np.allclose(
        grey[1:], [np.interp(grey[0], line[0], line[1][:, k]) for k in (0, 1)], atol=4e-3
    )
    # The sky is lighter and has fewer dots of yellow, red and green in it.
    for k in (1, 2):
        before, now = _shares(room[k], HIS), _shares(paper[k], HIS)
        assert now["white"] > before["white"] + 0.1, (before, now)
        dots = lambda shares: shares["yellow"] + shares["red"] + shares["green"]  # noqa: E731
        assert dots(now) < 0.75 * dots(before), (before, now)
        assert _shown(paper[k], HIS)[0] > _shown(room[k], HIS)[0] + 0.01
    assert _shares(paper[3], HIS)["white"] > 0.97
    # The white is never from above the white point, nor from above the
    # picture's own lightest part.
    whole = u8_to_linear(np.full((4, 4, 3), 236, dtype=np.uint8))
    tone = inked.manner().toned(_filling().tone)
    to_white = linear_to_oklab(tone_map(whole, HIS, tone, (0.0, 1.0)))[0, 0, 0]
    kept = linear_to_oklab(tone_map(whole, HIS, tone.model_copy(update={"white_point": 1.0})))
    assert to_white > kept[0, 0, 0] + 0.005
    assert abs(to_white - HIS.neutral_range()[1]) < 0.01


def test_a_colour_is_mixed_of_the_fewest_inks() -> None:
    """A dither that takes the nearest ink has a third of his picture in
    green ink, greys and all (it is dull and of a middle lightness), with
    red dots to take the green out again. The other one: black, white and
    the two coloured inks a colour's hue lies between."""
    from frame_server.imaging.dither import coverage, covered

    inks = HIS.perceived_linear().astype(np.float64)
    black, white = HIS.black_index(), HIS.white_index()
    names = HIS.names
    rng = np.random.default_rng(5)
    # Colours the inks can mix: mixes of them.
    parts = rng.dirichlet(np.ones(6) * 0.5, size=(40, 50))
    colours = (parts @ inks).astype(np.float32)
    shares = coverage(colours, inks, black, white)
    assert shares.min() >= 0 and np.allclose(shares.sum(-1), 1.0, atol=1e-5)
    assert np.abs(shares.astype(np.float64) @ inks - colours).max() < 2e-4
    assert ((shares > 1e-4).sum(-1) <= 4).all()
    # Never two that cancel each other.
    for one, other in (("red", "green"), ("yellow", "blue")):
        both = (shares[..., names.index(one)] > 1e-4) & (shares[..., names.index(other)] > 1e-4)
        assert not both.any(), (one, other)
    # A grey of the two is the two alone.
    grey = (inks[black] + (inks[white] - inks[black]) * 0.4).astype(np.float32)
    flat = np.broadcast_to(grey, (64, 64, 3)).copy()
    drawn = covered(coverage(flat, inks, black, white))
    assert set(np.unique(drawn).tolist()) == {black, white}
    assert abs((drawn == white).mean() - 0.4) < 0.01
    # A colour as it was asked for, in the middle of its field.
    tan = u8_to_linear(np.full((96, 96, 3), (150, 135, 100), dtype=np.uint8))
    got = inks[covered(coverage(tan, inks, black, white))[8:-8, 8:-8]].mean((0, 1))
    assert np.abs(got - tan[0, 0]).max() < 0.004
    # Just outside what the inks can mix: no share negative.
    beyond = np.stack([inks[white] * 1.03, inks[black] * 0.9]).astype(np.float32)[None]
    out = coverage(beyond, inks, black, white)
    assert out.min() >= 0 and np.allclose(out.sum(-1), 1.0, atol=1e-5)
    assert out[0, 0, white] > 0.95 and out[0, 1, black] > 0.95
    # Black and white ink alone.
    alone = HIS.subset(["black", "white"]).perceived_linear()
    two = coverage(flat, alone, 0, 1)
    assert np.allclose(two[..., 1], 0.4, atol=1e-3)
    # In a picture: a grey bar has no dot of colour.
    bars = _patches((128, 128, 128), (226, 216, 190), (240, 213, 170), (60, 110, 70))
    made = inked.render(bars, _filling(), KIND.canvas(True), HIS, "pure")
    grey_bar = _shares(made.indices[200:1400, 40:260], HIS)
    assert grey_bar["black"] + grey_bar["white"] > 0.99, grey_bar


def test_a_picture_is_drawn_between_the_two_dithers() -> None:
    """Mateusz 2026-12-21 23:08 UTC, of the first trial: "Najlepiej wygląda
    B. Optymalne byłoby coś pomiędzy B a C". B is the nearest ink with its
    error carried on, C the fewest inks: between them the shares of the
    two are mixed, the first one's measured on flat fields."""
    from frame_server.imaging.dither import coverage, covered, error_diffusion, habit

    inks = HIS.perceived_linear().astype(np.float32)
    black, white = HIS.black_index(), HIS.white_index()
    # What the nearest-ink dither covers a flat field with, as shares.
    rng = np.random.default_rng(7)
    parts = rng.dirichlet(np.ones(6) * 0.5, size=6)
    for colour in (parts @ inks).astype(np.float32):
        flat = np.broadcast_to(colour, (96, 96, 3)).copy()
        said = habit(flat, inks)
        assert said.min() >= 0 and np.allclose(said.sum(-1), 1.0, atol=1e-4)
        drawn = error_diffusion(flat, inks)[16:, 16:-16]
        counted = np.bincount(drawn.ravel(), minlength=6) / drawn.size
        assert np.abs(said[0, 0] - counted).max() < 0.06, (colour, said[0, 0], counted)
    # A middle grey: green and red dots in the one, none in the other,
    # and step by step fewer between them.
    grey = (inks[black] + (inks[white] - inks[black]) * 0.4).astype(np.float32)
    flat = np.broadcast_to(grey, (96, 96, 3)).copy()
    usual, few = habit(flat, inks), coverage(flat, inks, black, white)
    green = HIS.names.index("green")
    assert usual[0, 0, green] > 0.2 and few[0, 0, green] == 0
    half = covered(0.5 * usual + 0.5 * few)
    assert abs((half == green).mean() - usual[0, 0, green] / 2) < 0.02
    # In a picture, by the manners' names.
    bars = _patches((128, 128, 128), (226, 216, 190), (240, 213, 170), (60, 110, 70))
    greens, blacks = [], []
    for name in ("paper", "fine", "mid", "crisp", "pure"):
        made = inked.render(bars, _filling(), KIND.canvas(True), HIS, name)
        bar = _shares(made.indices[200:1400, 40:260], HIS)
        greens.append(bar["green"])
        blacks.append(bar["black"])
    assert all(a > b + 0.02 for a, b in itertools.pairwise(greens)), greens
    assert all(a < b - 0.02 for a, b in itertools.pairwise(blacks)), blacks
    assert greens[-1] < 0.01
    # "paper" is the dither it was: nothing of this touches it.
    assert inked.MANNERS["paper"].fewest == 0 and inked.MANNERS["pure"].fewest == 1


def test_a_trial_shows_a_picture_in_four_manners() -> None:
    bars = _patches((128, 128, 128), (226, 216, 190), (240, 213, 170), (60, 110, 70))
    canvas = KIND.canvas(True)
    made = inked.trial(bars, _filling(), canvas, HIS)
    assert made.indices.shape == (1600, 1200) and made.original.shape == (1600, 1200, 3)
    assert len(made.file(KIND)) == 118 + 600 * 1600
    quarters = [made.indices[y : y + 800, x : x + 600] for y in (0, 800) for x in (0, 600)]
    for k, name in enumerate(inked.TRIAL):
        alone = inked.render(bars, _filling(), (600, 800), HIS, name).indices
        # The picture as that manner draws it at half the size, but for
        # its letter's corner and the line between the four.
        assert (quarters[k][100:-20, 100:-20] == alone[100:-20, 100:-20]).all(), name
        # The letter: black on white, nothing else.
        corner = set(np.unique(quarters[k][:60, :60]).tolist())
        assert corner == {HIS.black_index(), HIS.white_index()}, name
    assert (quarters[0] != quarters[1]).mean() > 0.05
    # A name nobody gave a manner is the one frames are drawn in.
    assert inked.manner("nobody's") is inked.MANNERS[inked.MANNER]
    # Every manner has a letter of its own, the first trial's as he saw them.
    assert set(inked.LETTERED) == set(inked.MANNERS) and len(set(inked.LETTERED)) == len(
        inked.LETTERED
    )
    assert [inked.letter(name) for name in ("room", "paper", "pure", "warm")] == list("ABCD")
    assert [inked.letter(name) for name in inked.TRIAL] == list("BEFG")
    # The letter drawn is the manner's own, wherever on the sheet it is.
    other = inked.trial(bars, _filling(), canvas, HIS, ("fine", "paper"))
    assert (other.indices[:60, 600:660] == made.indices[:60, :60]).all()  # B
    assert (other.indices[:60, :60] == made.indices[:60, 600:660]).all()  # E


def test_a_lit_face_keeps_its_colour_and_a_cloud_stays_the_paper() -> None:
    """A light colour with colour in it gives lightness up for it, one
    nearly without is the bare paper as before ("glow")."""
    lo, hi = HIS.neutral_range()
    at = lo + 0.9 * (hi - lo)
    face = np.array([[at, 0.03, 0.08]], np.float32)
    cloud = np.array([[at, 0.004, 0.012]], np.float32)
    for colour, gives in ((face, True), (cloud, False)):
        kept = gamut.within(colour, HIS, 0.75, 0.0, True)
        all_of_it = gamut.within(colour, HIS, 0.75, 0.5, True)
        told = gamut.within(colour, HIS, 0.75, 0.5, True, 0.05)
        assert np.allclose(told, all_of_it if gives else kept, atol=1e-5)
        assert not gives or all_of_it[0, 0] < kept[0, 0] - 0.01
    assert np.hypot(*gamut.within(face, HIS, 0.75, 0.5, True, 0.05)[0, 1:]) > 1.5 * np.hypot(
        *gamut.within(face, HIS, 0.75, 0.0, True)[0, 1:]
    )
    glow, mid = inked.MANNERS["glow"], inked.MANNERS["mid"]
    assert (glow.fewest, glow.white_point, glow.plain) == (mid.fewest, mid.white_point, mid.plain)
    assert glow.given > mid.given == 0


def _lch(lab: np.ndarray) -> tuple[float, float, float]:
    light, a, b = (float(v) for v in np.ravel(lab))
    return light, float(np.hypot(a, b)), float(np.degrees(np.arctan2(b, a)) % 360)


def _of(light: float, chroma: float, hue: float) -> np.ndarray:
    at = np.radians(hue)
    return np.array([[light, chroma * np.cos(at), chroma * np.sin(at)]], np.float32)


def test_a_strong_colour_is_drawn_where_its_hue_is_strong() -> None:
    """Mateusz 2026-12-22 23:07 UTC, of the test pattern on his frame: the
    chart's orange "chyba ma dziwne składowe. To powinien być mocny
    pomarańcz." It was the paper with some red and yellow: a colour of
    much chroma is drawn further down, where its hue is strong."""
    lo, hi = HIS.neutral_range()
    inks = dict(zip(HIS.names, HIS.perceived_oklab(), strict=True))
    yellow, red = _lch(inks["yellow"]), _lch(inks["red"])
    tip_yellow = float(gamut.tip(HIS, np.radians(np.float32(yellow[2]))))
    tip_red = float(gamut.tip(HIS, np.radians(np.float32(red[2]))))
    assert yellow[0] - 0.05 < tip_yellow <= yellow[0] + 0.01  # nearly the ink itself
    assert red[0] - 0.01 <= tip_red < red[0] + 0.06
    # The true grey is not among the inks' mixes up there, a light yellow is.
    under = np.float32(yellow[0] - 0.01), np.radians(np.float32(yellow[2]))
    assert float(gamut.reached(HIS, *under)) > 0.06

    orange = _of(lo + 0.7 * (hi - lo), 0.12, 59)
    pale = _lch(gamut.within(orange, HIS, 0.75, 0.5, True, 0.05))
    full = _lch(gamut.within(orange, HIS, 0.75, 0.5, True, 0.05, 0.6))
    assert full[1] > 1.3 * pale[1] and full[0] < pale[0] - 0.03
    assert abs(full[2] - 59) < 4
    # A lit face has less colour than that and stays as light as it was.
    face = _of(lo + 0.8 * (hi - lo), 0.06, 50)
    was = _lch(gamut.within(face, HIS, 0.75, 0.5, True, 0.05))
    now = _lch(gamut.within(face, HIS, 0.75, 0.5, True, 0.05, 0.6))
    assert abs(now[0] - was[0]) < 0.02
    # And a colour the inks can mix is not moved for it.
    mixed = _of(lo + 0.5 * (hi - lo), 0.04, 40)
    assert np.allclose(
        gamut.within(mixed, HIS, 0.75, 0.5, True, 0.05, 0.6),
        gamut.within(mixed, HIS, 0.75, 0.5, True, 0.05),
        atol=2e-3,
    )


def test_a_colour_does_not_take_the_greys_tone() -> None:
    """The same message: "cegła nadal zbyt czerwona", and of the yellow
    ramp "Widać że żółty się dziwnie składa w połowie." A grey is the
    panel's own at its lightness, violet with the black ink and cyan
    with the paper; added to a brick it made a red of it, and to a light
    yellow a colour past the yellow ink's hue, which only green ink
    mixes."""
    lo, hi = HIS.neutral_range()
    brick = _of(lo + 0.4 * (hi - lo), 0.06, 46)
    toned = _lch(gamut.within(brick, HIS, 0.75, 0.5, True, 0.05))
    kept = _lch(gamut.within(brick, HIS, 0.75, 0.5, True, 0.05, 0.0, 0.06))
    assert toned[2] < 46 - 5  # redder
    assert abs(kept[2] - 46) < 2 and abs(kept[1] - 0.06) < 0.005
    yellow_ink = _lch(dict(zip(HIS.names, HIS.perceived_oklab(), strict=True))["yellow"])[2]
    light = _of(hi - 0.01, 0.07, yellow_ink - 5)
    toned = _lch(gamut.within(light, HIS, 0.75, 0.5, True, 0.05, 0.6))
    kept = _lch(gamut.within(light, HIS, 0.75, 0.5, True, 0.05, 0.6, 0.06))
    assert toned[2] > yellow_ink + 20 and kept[2] < yellow_ink + 5
    # A grey is the panel's grey either way, and nearly one nearly so.
    grey = _of(lo + 0.4 * (hi - lo), 0.0, 0.0)
    assert np.allclose(
        gamut.within(grey, HIS, 0.75, 0.5, True, 0.05, 0.0, 0.06),
        gamut.within(grey, HIS, 0.75, 0.5, True, 0.05),
    )


def test_a_colour_lifted_with_the_panels_black_is_muted() -> None:
    """ "Powinna być bardziej stonowana": the panel's black is a dark grey,
    a dark brick is drawn much lighter than it is and looked a brighter
    colour for it. It keeps its chroma for its lightness."""
    tone = inked.PRESETS["painting"].tone
    brick = u8_to_linear(np.array([[[87, 49, 31]]], np.uint8))
    light = u8_to_linear(np.array([[[224, 190, 160]]], np.uint8))

    def drawn(colour: np.ndarray, muted: float) -> tuple[float, float, float]:
        made = tone_map(colour, HIS, tone, (0.1, 0.9), 0.5, True, None, 0.05, muted=muted)
        return _lch(linear_to_oklab(made))

    source = _lch(linear_to_oklab(brick))
    as_it_was, muted = drawn(brick, 0.0), drawn(brick, 1.0)
    assert as_it_was[0] > source[0] + 0.08  # lifted
    assert muted[0] == pytest.approx(as_it_was[0], abs=0.01)
    assert muted[1] < 0.9 * as_it_was[1]
    assert drawn(light, 1.0)[1] == pytest.approx(drawn(light, 0.0)[1], abs=0.003)


def test_a_light_blue_gives_its_lightness_up_sooner_than_a_light_red() -> None:
    """Mateusz 2026-12-22 23:35 UTC, of the test pattern: "Chyba błękit
    kończy się za wcześnie."; 23:50, of both ending by the blue's
    number: "gradient czerwony chyba za daleko sięga?" The paper is a
    pale blue itself: a cool colour has a number of its own."""
    lo, hi = HIS.neutral_range()
    light = lo + 0.92 * (hi - lo)
    sky, pink, grey = _of(light, 0.028, 252), _of(light, 0.028, 15), _of(light, 0.0, 0)

    def drawn(colour: np.ndarray, cool: float) -> float:
        return _lch(gamut.within(colour, HIS, 0.75, 0.5, True, 0.05, cool=cool))[0]

    assert drawn(sky, 0.03) < drawn(sky, 0.0) - 0.01
    assert drawn(pink, 0.03) == pytest.approx(drawn(pink, 0.0), abs=1e-4)
    assert drawn(grey, 0.03) == pytest.approx(drawn(grey, 0.0), abs=1e-4)


def test_a_manners_lights_lift_the_lightest_parts_alone() -> None:
    """Mateusz 2026-12-22 23:50 UTC, of a landscape's clouds: their greys
    "zbyt ciemne". The bare paper and the middle tones stay."""
    tone = inked.PRESETS["painting"].tone
    lifted = inked.manner("glow+lights=0.2").toned(tone)
    as_it_was = inked.manner("glow").toned(tone)
    at = np.array([0.0, 0.5, 0.85, 1.0], np.float32)
    was, now = tone_curve(at, as_it_was), tone_curve(at, lifted)
    assert now[2] > was[2] + 0.03
    assert now[1] - was[1] < (now[2] - was[2]) / 3
    assert (now[0], now[3]) == (was[0], was[3])


def test_the_manner_he_chose_is_what_his_sheets_showed() -> None:
    """Mateusz 2026-12-23: eleven series of sheets, each field a manner
    with numbers of its own; what he chose in the end is kept under a
    name, and is those very numbers."""
    shown = (
        "glow+strong=0.6+tinged=0.06+muted=2.4+white_point=0.97+lights=0.25"
        "+coloured=0.03+cool=0.02+fewest=0.75+blue=0.25+deep=0.3+spared=0.12"
        "+opened=1+drawn=1"
    )
    assert inked.manner("tuned") == inked.manner(shown)
    assert inked.letter("tuned") == "L"
    assert inked.MANNER == "paper"


def test_a_dark_colour_is_lifted_for_its_colour_and_a_strong_one_not_muted() -> None:
    """Mateusz 2026-12-23 16:42 UTC, of whole works in what his sheets
    had settled on: "trochę za mało zieleni w tle (za ciemne tło) i
    kubrak za mało czerwony?", "za ciemno w cieniach". A dark green is
    drawn lighter and keeps its green, a dark grey stays as dark; a red
    of much chroma is not muted with the brick."""
    pal = OPENPAPER_L.palette
    look = inked.InkLook(lightness=-0.2, contrast=0.35, saturation=-0.15, shadows=-0.2)
    tone = inked.manner("tuned").toned(inked.tuned(inked.PRESETS["painting"].tone, look))

    def drawn(colour: tuple[int, int, int], **how: float) -> np.ndarray:
        lin = u8_to_linear(np.full((4, 4, 3), colour, np.uint8))
        aim = tone_map(lin, pal, tone, (0.0, 1.0), 0.5, True, muted=2.4, **how)
        return linear_to_oklab(aim)[0, 0]

    green, grey, jacket, brick = (22, 34, 20), (28, 28, 28), (140, 40, 30), (110, 80, 55)
    assert drawn(green, deep=0.5)[0] > drawn(green)[0] + 0.015
    assert drawn(green, deep=0.5)[1] < drawn(green)[1] - 0.003  # greener
    assert drawn(grey, deep=0.5) == pytest.approx(drawn(grey), abs=1e-4)
    assert drawn(brick, deep=0.5) == pytest.approx(drawn(brick), abs=1e-4)
    red = float(np.hypot(*drawn(jacket)[1:]))
    assert float(np.hypot(*drawn(jacket, spared=0.12)[1:])) > 1.4 * red
    assert drawn(brick, spared=0.12) == pytest.approx(drawn(brick), abs=2e-3)
    assert drawn(green, spared=0.12) == pytest.approx(drawn(green), abs=1e-4)


def test_a_dark_picture_has_its_dark_tones_opened_and_a_light_one_not() -> None:
    """Mateusz 2026-12-23 20:55 UTC, of five dark works whole in what
    his sheets had settled on: "dół obrazu to prawie ciemna plama",
    "tło i ciemne partie … za ciemne. Nic nie widać." A picture that is
    mostly dark has its dark tones spread over more of the panel's
    scale; one whose dark parts are a door and a window keeps them as
    deep as he chose them. The middle tones stay (21:57 UTC, of an
    opening that lifted them: "homar stracił na czerwieni", "trochę
    brakuje kontrastu?"), and a figure against the dark is not made a
    light picture ("2 jest zbyt jasne")."""
    rng = np.random.default_rng(3)

    def picture(dark: float, depth: float) -> np.ndarray:
        """So much of it dark paint of that depth, the rest a lit wall."""
        tones = np.where(rng.random((64, 64)) < dark, depth, 0.5)
        tones = tones * rng.uniform(0.8, 1.25, tones.shape)
        return np.repeat(tones[..., None], 3, -1).astype(np.float32)

    def opening(lin: np.ndarray, by: float = 1.0) -> float:
        return inked.opening(lin, None, inked.span(lin), 0.97, by)

    night, street, figure = picture(0.8, 0.012), picture(0.04, 0.012), picture(0.9, 0.004)
    assert 1.2 < opening(night) < inked.OPEN_MOST
    assert opening(street) == 1.0
    assert opening(night, 0.0) == 1.0
    assert 1.0 < opening(night, 0.5) < opening(night)
    assert 1.0 < opening(figure) < opening(night)

    x = np.linspace(0.0, 1.0, 501, dtype=np.float32)
    plain = inked.PRESETS["painting"].tone
    was = tone_curve(x, plain)
    for gamma in (opening(night), inked.OPEN_MOST):
        opened = tone_curve(x, plain.model_copy(update={"opened": gamma}))
        assert np.all(np.diff(opened) >= 0)
        assert opened[35] > was[35] + 0.03  # a tone at 0.07 of the way
        assert opened[x >= 0.5] == pytest.approx(was[x >= 0.5], abs=1e-6)
        assert np.abs(opened - was)[x >= 0.35].max() < 0.02
    assert inked.manner("tuned").opened == 1.0
    assert inked.manner("tuned+opened=0").opened == 0.0
    assert inked.manner("glow").opened == 0.0


def test_a_light_wall_keeps_its_colour_and_its_drawing() -> None:
    """Mateusz 2026-12-23 20:55 UTC, of a boulevard in the sun: "trochę
    detali, rysunku ginie w jasnych partiach"; 23:10 UTC, of the wall
    drawn as light as it is: "Za blado", "mniejsza spójność i niskie
    nasycenie?". A light orange wall gives of its lightness what the
    place about it gives: its lighter and darker strokes stay apart and
    it is as coloured as it was. An orange stroke in a red cloth is not
    of the red's place and stays the orange it was."""
    pal = OPENPAPER_L.palette
    look = inked.InkLook(lightness=-0.2, contrast=0.35, saturation=-0.15, shadows=-0.2)
    how = inked.manner("tuned")
    tone = how.toned(inked.tuned(inked.PRESETS["painting"].tone, look))

    def drawn(lin: np.ndarray, by: float, **other: float) -> np.ndarray:
        numbers = {"given": how.given, "strong": how.strong, **other}
        aim = tone_map(
            lin,
            pal,
            tone,
            (0.0, 1.0),
            numbers["given"],
            True,
            coloured=how.coloured,
            strong=numbers["strong"],
            tinged=how.tinged,
            muted=how.muted,
            cool=how.cool,
            about=cv2.GaussianBlur(lin, (0, 0), 6.0),
            drawn=by,
        )
        return linear_to_oklab(aim)

    def striped(one: tuple[int, int, int], other: tuple[int, int, int]) -> np.ndarray:
        rows = np.where((np.arange(64) // 4 % 2 == 0)[:, None, None], one, other)
        return u8_to_linear(np.broadcast_to(rows, (64, 64, 3)).astype(np.uint8).copy())

    wall = striped((236, 178, 110), (190, 138, 80))
    lit, shaded = np.s_[25:27, 16:48], np.s_[29:31, 16:48]

    def apart(lab: np.ndarray) -> float:
        return float(lab[lit][..., 0].mean() - lab[shaded][..., 0].mean())

    def colour(lab: np.ndarray) -> float:
        return float(np.hypot(lab[16:48, 16:48, 1], lab[16:48, 16:48, 2]).mean())

    as_was, kept, pale = (
        drawn(wall, 0.0),
        drawn(wall, 1.0),
        drawn(wall, 0.0, given=0.25, strong=0.0),
    )
    assert apart(kept) > 2 * apart(as_was)
    assert colour(kept) > 0.85 * colour(as_was)
    assert colour(kept) > 1.2 * colour(pale)

    shawl = striped((235, 150, 40), (120, 30, 25))
    assert drawn(shawl, 1.0)[lit] == pytest.approx(drawn(shawl, 0.0)[lit], abs=0.02)
    assert inked.manner("tuned").drawn == 1.0
    assert inked.manner("glow").drawn == 0.0


def test_a_pale_sky_is_turned_off_the_green_ink() -> None:
    """Mateusz 2026-12-23, of a landscape's clouds: "cienie na chmurach
    są zielonkawe"; of a tint towards magenta: "nadal zostało trochę
    zieleni". A pale sky lies between the green ink and the blue; a
    manner's ``blue`` turns it to the blue. A foliage's green, a deep
    blue and a grey stay."""
    pal = OPENPAPER_L.palette
    tone = inked.manner("glow").toned(inked.PRESETS["painting"].tone)
    from frame_server.imaging.dither import coverage

    names = pal.names

    def green_ink(colour: tuple[int, int, int], blue: float) -> float:
        lin = u8_to_linear(np.full((4, 4, 3), colour, np.uint8))
        aim = tone_map(lin, pal, tone, (0.0, 1.0), 0.5, True, coloured=0.03, cool=0.02, blue=blue)
        shares = coverage(aim, pal.perceived_linear(), pal.black_index(), pal.white_index())
        return float(shares[0, 0, names.index("green")])

    sky = (176, 204, 222)
    assert green_ink(sky, 0.0) > 0.1
    assert green_ink(sky, 0.5) < 0.7 * green_ink(sky, 0.0)
    assert green_ink(sky, 0.9) < green_ink(sky, 0.5)

    def drawn(colour: tuple[int, int, int], blue: float) -> np.ndarray:
        lin = u8_to_linear(np.full((4, 4, 3), colour, np.uint8))
        return tone_map(lin, pal, tone, (0.0, 1.0), 0.5, True, blue=blue)[0, 0]

    for other in ((70, 148, 73), (30, 50, 120), (128, 128, 128), (224, 172, 138)):
        assert drawn(other, 0.5) == pytest.approx(drawn(other, 0.0), abs=2e-3), other


def test_a_grey_is_of_black_and_white_while_a_colour_is_dithered_finer() -> None:
    """Mateusz 2026-12-23, of the grey steps: the dark ones "ciepła/
    brązowa", and of the finer dither "lekko wpada w zieleń. Szczególnie
    widać to na paskach szarości". A manner's ``grey`` is its dither of
    the fewest inks for a grey alone."""
    pal = OPENPAPER_L.palette
    inks = pal.perceived_linear()
    black, white = inks[pal.black_index()], inks[pal.white_index()]
    grey = (black + (white - black) * 0.4)[None, None].repeat(8, 0).repeat(8, 1)
    red = (0.5 * inks[pal.names.index("red")] + 0.5 * white)[None, None].repeat(8, 0).repeat(8, 1)
    d = inked.PRESETS["painting"].dither
    plain = [pal.black_index(), pal.white_index()]

    def of(field: np.ndarray, how: str) -> np.ndarray:
        shares = inked.shared(field.astype(np.float32), pal, d, inked.manner(how))
        return np.asarray(shares[0, 0])

    assert of(grey, "glow")[plain].sum() < 0.9  # other inks in a grey
    assert of(grey, "glow+grey=1")[plain].sum() == pytest.approx(1.0, abs=1e-3)
    assert of(red, "glow+grey=1") == pytest.approx(of(red, "glow"), abs=1e-4)
    # Never less of the fewest than the manner has for every colour.
    assert of(grey, "pure+grey=0.5") == pytest.approx(of(grey, "pure"), abs=1e-5)


def test_a_sheets_field_can_change_a_manners_numbers() -> None:
    """A further round of sheets needs no new manner: "glow+strong=0.6"."""
    glow = inked.MANNERS["glow"]
    changed = inked.manner("glow+strong=0.6+white_point=1")
    assert (changed.strong, changed.white_point) == (0.6, 1.0)
    assert (changed.given, changed.coloured, changed.plain) == (glow.given, glow.coloured, True)
    assert inked.manner("glow") is glow and glow.strong == 0
    name, tint, look = inked.spec("glow+muted=1:0.01,0:0,0.2,0")
    assert name == "glow+muted=1" and tint is not None and look is not None
    for wrong in ("glue+strong=1", "glow+plain=1", "glow+strength=1", "glow+strong=much"):
        with pytest.raises(ValueError):
            inked.spec(wrong)
    # Only a manner by its name is kept with a frame.
    with pytest.raises(ValueError):
        ExtraFrame(id="a", name="A", token="t" * 16, kind="openpaper_l", manner="glow+strong=0.6")


def test_a_frames_colours_are_moved_by_eye() -> None:
    """Mateusz 2026-12-22 13:03 UTC, of the second trial: "Najlepiej E albo
    F, ale zbyt zielono." The frame's tint moves every colour by so much
    of OKLab's a and b, and the bare paper stays bare."""
    bars = _patches((128, 128, 128), (226, 216, 190), (255, 255, 255), (40, 40, 40))

    def fields(tint: inked.Tint | None, how: str = "mid") -> list[np.ndarray]:
        made = inked.render(bars, _filling(), (600, 800), HIS, how, tint).indices
        return [made[100:-100, 150 * k + 30 : 150 * (k + 1) - 30] for k in range(4)]

    for how in ("paper", "mid"):
        plain = fields(None, how)
        pink = fields(inked.Tint(a=0.02), how)
        warm = fields(inked.Tint(b=0.02), how)
        grey, rosy, sunny = _shown(plain[0], HIS), _shown(pink[0], HIS), _shown(warm[0], HIS)
        assert rosy[1] - grey[1] == pytest.approx(0.02, abs=0.004), how
        assert abs(rosy[0] - grey[0]) < 0.01 and abs(rosy[2] - grey[2]) < 0.004, how
        assert sunny[2] - grey[2] == pytest.approx(0.02, abs=0.004), how
        # White is the bare paper whatever the tint: a warmer white would
        # be yellow dots in it.
        for made in (pink, warm, fields(inked.Tint(a=-0.03, b=0.05), how)):
            assert (made[2] == HIS.white_index()).all(), how
    # The dark and the light tones moved another way than the middle ones
    # (13:58 UTC, of one tint for every tone: "Na chmurach trochę za dużo
    # czerwieni. … W czerni drzwi za dużo czerwonego.").
    apart = inked.Tint(a=0.02, dark=inked.Shift(), light=inked.Shift(a=-0.01))
    assert apart.three() == ((0.0, 0.0), (0.02, 0.0), (-0.01, 0.0))
    assert inked.Tint(a=0.02).three() == ((0.02, 0.0),) * 3
    assert not inked.Tint() and inked.Tint(light=inked.Shift(b=0.01))
    plain, whole, parted = fields(None), fields(inked.Tint(a=0.02)), fields(apart)
    grey = [_shown(made[0], HIS) for made in (plain, whole, parted)]
    assert grey[2][1] - grey[0][1] == pytest.approx(0.02, abs=0.005)
    dark = [_shown(made[3], HIS) for made in (plain, whole, parted)]
    assert dark[1][1] - dark[0][1] > 0.012
    assert abs(dark[2][1] - dark[0][1]) < 0.004
    cream = [_shown(made[1], HIS) for made in (plain, whole, parted)]
    assert cream[2][1] < cream[0][1] < cream[1][1]
    # No tint and a tint of nothing are one picture.
    none = inked.render(bars, _filling(), (600, 800), HIS, "mid").indices
    assert (
        inked.render(bars, _filling(), (600, 800), HIS, "mid", inked.Tint()).indices == none
    ).all()
    # What a trial's field is drawn as.
    assert inked.spec("mid") == ("mid", None, None)
    assert inked.spec("fine:0.012,-0.01") == ("fine", inked.Tint(a=0.012, b=-0.01), None)
    assert inked.spec("mid:0,0") == ("mid", inked.Tint(), None)
    deeper = inked.InkLook(lightness=-0.4, contrast=0.5)
    assert inked.spec("mid:0.012,0:-0.4,0.5,0") == ("mid", inked.Tint(a=0.012), deeper)
    assert inked.spec("mid::-0.4,0.5,0") == ("mid", None, deeper)
    # A fourth number: the dark parts lifted over the preset's own.
    lifted = inked.spec("mid::-0.4,0.5,0,0.5")[2]
    assert lifted == deeper.model_copy(update={"shadows": 0.5})
    tone = inked.PRESETS["painting"].tone
    assert inked.tuned(tone, lifted).toe == pytest.approx(0.5)
    assert inked.tuned(tone, deeper) == inked.tuned(tone, lifted).model_copy(update={"toe": 0.0})
    # The darkest parts alone: a deep shadow is lifted, a sky is not.
    from frame_server.imaging.tone import ToneSettings, tone_curve

    steps = np.linspace(0, 1, 101, dtype=np.float32)
    plain, raised = tone_curve(steps, ToneSettings()), tone_curve(steps, ToneSettings(toe=1.0))
    assert raised[14] - plain[14] == pytest.approx(0.25, abs=0.01)
    assert raised[55] - plain[55] < 0.025 and raised[0] == plain[0] == 0.0
    assert (np.diff(raised) > 0).all()
    assert inked.InkLook.model_validate({"contrast": 0.5}).shadows == 0.0
    assert inked.spec("mid:0,0/0.012,-0.008/0.006,0")[1] == inked.Tint(
        a=0.012, b=-0.008, dark=inked.Shift(), light=inked.Shift(a=0.006)
    )
    # The warm colours turned towards yellow, after a fourth stroke.
    warmer = inked.spec("glow:0,0/0.008,0.008/0.004,0/0.25")[1]
    assert warmer is not None and warmer.warm == 0.25 and warmer.light == inked.Shift(a=0.004)
    assert inked.Tint(warm=0.25) and not inked.Tint()
    assert inked.Tint.model_validate({"a": 0.01}).warm == 0.0
    flat = np.ones((1, 4, 3), np.float32) * np.array(
        [[0.75, 0.55, 0.35], [0.5, 0.5, 0.5], [0.3, 0.5, 0.75], [0.35, 0.6, 0.3]], np.float32
    )
    plain = linear_to_oklab(
        tone_map(u8_to_linear((flat * 255).astype(np.uint8)), HIS, ToneSettings())
    )
    turned = linear_to_oklab(
        tone_map(u8_to_linear((flat * 255).astype(np.uint8)), HIS, ToneSettings(), warm=0.5)
    )
    assert turned[0, 0, 2] > plain[0, 0, 2] + 0.01  # a light orange is yellower
    brick = u8_to_linear(np.full((1, 1, 3), (120, 60, 45), np.uint8))
    assert np.allclose(  # a brick is the red it was
        tone_map(brick, HIS, ToneSettings(), warm=0.5), tone_map(brick, HIS, ToneSettings())
    )
    assert np.allclose(turned[0, 1:], plain[0, 1:], atol=2e-3)  # a grey, a blue, a green stay
    for bad in (
        "nobody's",
        "nobody's:0,0",
        "mid:0.01",
        "mid:0,0/0,0/0,0/2",
        "mid:0,0/0,0/0,0/0.1,0",
        "mid:a,b",
        "mid:0.2,0",
        "mid:0,0,0",
        "mid:0,0/0,0",
        "mid:0,0/0,0/0.2,0",
        "mid:0,0:0.5",
        "mid:0,0:0,2,0",
        "mid:0,0:0,0,0:0",
    ):
        with pytest.raises(ValueError):
            inked.spec(bad)


def test_a_trial_of_tints_is_nine_numbered_fields() -> None:
    """The work nine times on one sheet, each with a tint of its own, a
    number in its corner and three plain greys under it: he says the
    number on the frame itself, the pattern on his phone beside it."""
    bars = _patches((128, 128, 128), (226, 216, 190), (240, 213, 170), (60, 110, 70))
    canvas = KIND.canvas(True)
    tints = [(a, b) for b in (0.012, 0.0, -0.012) for a in (0.0, 0.012, 0.024)]
    hows = tuple(f"mid:{a},{b}" for a, b in tints)
    made = inked.trial(bars, _filling(), canvas, HIS, hows)
    assert made.indices.shape == (1600, 1200) and made.original.shape == (1600, 1200, 3)
    assert len(made.file(KIND)) == 118 + 600 * 1600
    w, h = 400, 533
    strip = max(8, round(h * inked.GREY_STRIP))
    cells = [made.indices[y : y + h, x : x + w] for y in (0, h, 2 * h) for x in (0, w, 2 * w)]
    corners = []
    for k, (a, b) in enumerate(tints):
        alone = inked.render(bars, _filling(), (w, h), HIS, "mid", inked.Tint(a=a, b=b)).indices
        # The picture with that tint at a third of the size, down to its
        # greys, but for its number's corner and the lines between.
        inner = (slice(80, h - strip - 4), slice(80, -20))
        assert (cells[k][inner] == alone[inner]).all(), k
        corner = cells[k][:60, :60]
        assert set(np.unique(corner).tolist()) == {HIS.black_index(), HIS.white_index()}, k
        corners.append(corner)
    # Nine numbers, each another.
    assert all((corners[i] != corners[j]).any() for i in range(9) for j in range(i + 1, 9))

    def grey(k: int, which: int) -> np.ndarray:
        third = w // 3
        field = cells[k][h - strip + 8 : -8, which * third + 12 : (which + 1) * third - 12]
        return _shown(field, HIS)

    # The greys are plain fields, darker to lighter, and take the tint.
    assert grey(3, 0)[0] < grey(3, 1)[0] < grey(3, 2)[0]
    assert grey(5, 1)[1] - grey(3, 1)[1] == pytest.approx(0.024, abs=0.005)
    assert grey(1, 1)[2] - grey(7, 1)[2] == pytest.approx(0.024, abs=0.006)
    # A field that names no tint has the frame's; more than four manners
    # are numbered too.
    names = ("paper", "fine", "mid", "crisp", "pure")
    kept = inked.trial(bars, _filling(), canvas, HIS, names, inked.Tint(a=0.024))
    assert (
        kept.indices[80 : h - strip - 4, 2 * w + 80 : -20] == cells[5][80 : h - strip - 4, 80:-20]
    ).all()
    assert (kept.indices[:60, :60] == made.indices[:60, :60]).all()  # "1"
    # A field's own look (Mateusz 2026-12-22 13:56 UTC, of field 8: "w
    # ciemnych partiach mało kontrastu"): the picture tuned as the frame's
    # look would tune it, in place of the frame's.
    looks = inked.trial(
        bars,
        _filling(),
        canvas,
        HIS,
        ("mid:0.012,0", "mid:0.012,0:-0.4,0.5,0", "mid::0,0,0"),
        inked.Tint(a=0.012),
        inked.InkLook(lightness=-0.4, contrast=0.5),
    )
    tuned = _filling()
    tuned.tone = inked.tuned(tuned.tone, inked.InkLook(lightness=-0.4, contrast=0.5))
    alone = inked.render(bars, tuned, (w, h), HIS, "mid", inked.Tint(a=0.012)).indices
    inner = (slice(80, h - strip - 4), slice(80, w - 20))
    assert (looks.indices[inner] == alone[inner]).all()  # the frame's look
    assert (looks.indices[80 : h - strip - 4, w + 80 : 2 * w - 20] == alone[inner]).all()
    untuned = inked.render(bars, _filling(), (w, h), HIS, "mid", inked.Tint(a=0.012)).indices
    assert (looks.indices[80 : h - strip - 4, 2 * w + 80 : -20] == untuned[inner]).all()
    assert (alone[inner] != untuned[inner]).mean() > 0.02
    # Larger, and on more than one work (16:30 UTC, of the nine: "Tak małe
    # obrazki jak teraz utrudniają ocenę. Może po 2 na raz (w poziomie
    # jeden obok drugiego. Na różnych dziełach."): a row a work, the ways
    # side by side under one number in every row.
    other = _patches((200, 60, 50), (70, 90, 160), (235, 235, 230), (20, 20, 20))
    drawing = _filling()
    drawing.inks = ["black", "white"]
    pair = ("mid:0,0/0.012,0/0.006,-0.012", "mid:0,0/0.012,0/0.006,-0.012:-0.4,0.5,0")
    rows = inked.trial(
        bars, _filling(), canvas, HIS, pair, further=[(other, _filling()), (other, drawing)]
    )
    assert rows.indices.shape == (1600, 1200) and len(rows.file(KIND)) == 118 + 600 * 1600
    cw, ch = 600, 533
    deep = max(8, round(ch * inked.GREY_STRIP))
    inner = (slice(80, ch - deep - 4), slice(80, cw - 20))
    for row, (picture, s) in enumerate(((bars, _filling()), (other, _filling()))):
        for k, text in enumerate(pair):
            _, moved, own = inked.spec(text)
            tuned = s.model_copy(deep=True)
            if own is not None:
                tuned.tone = inked.tuned(tuned.tone, own)
            alone = inked.render(picture, tuned, (cw, ch), HIS, "mid", moved).indices
            cell = rows.indices[row * ch : (row + 1) * ch, k * cw : (k + 1) * cw]
            assert (cell[inner] == alone[inner]).all(), (row, k)
    # One number for a way, whichever work it is on.
    assert (rows.indices[:60, :60] == rows.indices[ch : ch + 60, :60]).all()
    assert (rows.indices[:60, cw : cw + 60] == rows.indices[ch : ch + 60, cw : cw + 60]).all()
    assert (rows.indices[:60, :60] != rows.indices[:60, cw : cw + 60]).any()
    # A work of black and white alone is of those two among the panel's.
    plain = set(np.unique(rows.indices[2 * ch + 80 : 3 * ch - deep - 4, 80:-20]).tolist())
    assert plain == {HIS.black_index(), HIS.white_index()}
    # Up to four with no tint of their own: the sheet of letters.
    four = inked.trial(bars, _filling(), canvas, HIS, tint=inked.Tint(a=0.024))
    alone = inked.render(bars, _filling(), (600, 800), HIS, "paper", inked.Tint(a=0.024)).indices
    assert (four.indices[100:780, 100:580] == alone[100:780, 100:580]).all()


def test_a_pictures_darkest_is_the_panels_black_and_its_lightest_its_white() -> None:
    """Mateusz 2026-12-20 23:12 UTC: "Nadal wygląda to źle." (flat: the
    file's black and white were the panel's, and no picture has them)."""
    made = inked.render(_ramp(45, 225), _filling(), KIND.canvas(True), HIS)
    dark, light = _shares(made.indices[:, :60], HIS), _shares(made.indices[:, -60:], HIS)
    assert dark["black"] > 0.7, dark
    assert light["white"] > 0.85, light
    # Nothing dark in it: it is given no black, and stays a pale picture.
    low, high = inked.span(u8_to_linear(np.asarray(_ramp(170, 235))))
    assert low == inked.BLACK_MOST and 0.9 < high < 0.97
    pale = inked.render(_ramp(170, 235), _filling(), KIND.canvas(True), HIS)
    assert _shares(pale.indices[:, :60], HIS)["black"] < 0.5
    # Nothing light in it: no white either.
    low, high = inked.span(u8_to_linear(np.asarray(_ramp(20, 110))))
    assert high == inked.WHITE_LEAST and low < 0.2
    # The mat about a picture is none of it.
    canvas = u8_to_linear(np.full((400, 300, 3), 250, dtype=np.uint8))
    canvas[100:300, 50:250] = u8_to_linear(np.asarray(_ramp(60, 120).resize((200, 200))))
    picture = np.zeros((400, 300), dtype=bool)
    picture[100:300, 50:250] = True
    assert inked.span(canvas, picture)[1] == inked.WHITE_LEAST
    assert inked.span(canvas)[1] > 0.95


def test_a_lying_canvas_is_turned_a_quarter_to_the_left() -> None:
    indices = np.zeros((1200, 1600), dtype=np.uint8)
    indices[0, 1599] = 3  # the canvas's top right
    made = inked.Inked(indices=indices, palette=PALETTE, original=np.zeros((1200, 1600, 3)))
    assert made.panel(KIND)[0, 0] == 3  # the panel's top left
    assert made.panel(KIND, flipped=True)[1599, 1199] == 3
    upright = inked.Inked(
        indices=np.zeros((1600, 1200), dtype=np.uint8),
        palette=PALETTE,
        original=np.zeros((1600, 1200, 3)),
    )
    assert upright.panel(KIND).shape == (1600, 1200)
    assert KIND.canvas(True) == (1200, 1600) and KIND.canvas(False) == (1600, 1200)


def test_drawings_get_black_and_white_ink_alone() -> None:
    img = Image.open(io.BytesIO(jpeg_bytes((128, 128, 128), (800, 600))))
    made = inked.render(img, inked.PRESETS["bw"], KIND.canvas(False), PALETTE)
    assert made.palette.names == ["black", "white"]
    codes = np.unique(bmp.decode(made.file(KIND)))
    assert set(codes) <= {INK_CODES["black"], INK_CODES["white"]}


def test_the_main_frames_canvas_is_as_it_was() -> None:
    """``plan_for`` took a canvas for the further frames: without one it
    plans for the EM32DX as before."""
    img = Image.new("RGB", (900, 700), (90, 120, 160))
    for orientation in Orientation:
        layout = LayoutSettings(orientation=orientation, margin=0.05)
        plain = plan_for(img, layout, caption=True)
        given = plan_for(img, layout, caption=True, canvas=canvas_size(orientation))
        assert plain == given
        assert plain.canvas == canvas_size(orientation)
    assert canvas_size(Orientation.LANDSCAPE) == (2560, 1440)


# -- the inks' chart ------------------------------------------------------------


#: The chart's corners in a photograph from the front, and from a little
#: to its left (its right side a quarter shorter: some eighteen degrees).
FRONT = ((520, 430), (2540, 380), (2600, 1930), (470, 1870))
ASIDE = ((560, 330), (2380, 520), (2400, 1740), (540, 1960))


def _photographed(
    made: inked.Inked, inks: np.ndarray, corners: tuple[tuple[int, int], ...] = FRONT
) -> Image.Image:
    """The chart as a camera sees it on a wall: the inks as they look, a
    little soft, in perspective."""
    shown = cv2.GaussianBlur(inks[made.indices].astype(np.float32), (0, 0), 1.5)
    h, w = made.indices.shape
    src = np.float32([[0, 0], [w, 0], [w, h], [0, h]])
    dst = np.float32(corners)
    way = cv2.getPerspectiveTransform(src, dst)
    photo = cv2.warpPerspective(linear_to_u8(shown), way, (3000, 2300), borderValue=(120, 112, 100))
    return Image.fromarray(photo)


@pytest.mark.parametrize("upright", [False, True])
def test_the_inks_are_read_from_a_photograph_of_the_chart(upright: bool) -> None:
    canvas = KIND.canvas(upright)
    made = chart.draw(canvas, PALETTE)
    assert made.indices.shape == (canvas[1], canvas[0])
    assert len(chart.fields(canvas, PALETTE)) == 25
    # A frame whose inks are a little other than the maker's.
    true = PALETTE.perceived_linear().astype(np.float64)
    true[PALETTE.index("red")] *= 0.85
    true[PALETTE.index("blue")] = true[PALETTE.index("blue")] * 0.9 + 0.01
    photo = _photographed(made, true)
    assert chart.has_chart(photo)
    reading = chart.read(photo, canvas, PALETTE, "test")
    assert reading.warnings == []
    assert reading.off < 0.01
    # Each ink in four places, the paper in five; no ink beside itself.
    rows = chart._inks(PALETTE)
    count = {name: sum(row.count(name) for row in rows) for name in PALETTE.names}
    assert count == {name: 5 if name == "white" else 4 for name in PALETTE.names}
    for r in range(5):
        for c in range(5):
            assert rows[r][c] == rows[4 - r][4 - c]  # in pairs across the middle
            assert c == 4 or rows[r][c] != rows[r][c + 1]
            assert r == 4 or rows[r][c] != rows[r + 1][c]
    # The paper at the reference level, the inks beside it as they are.
    white = true[PALETTE.index("white")]
    gain = 0.5149 / float(white @ np.array([0.2126, 0.7152, 0.0722]))
    for colour in reading.palette.colors:
        want = linear_to_u8((true[PALETTE.index(colour.name)] * gain).astype(np.float32))
        assert np.abs(np.array(colour.perceived, dtype=int) - want.astype(int)).max() <= 5
        assert colour.device == PALETTE.colors[PALETTE.index(colour.name)].device


def test_the_chart_is_found_by_its_markers_from_a_little_to_the_side() -> None:
    """Mateusz 2026-12-20 22:33 UTC: "Trzeba zostawić zdjęcie na wprost lub
    pod lekkim kątem. […] kadrowanie może zrobić automat po znacznika w
    narożnych planszy." The one photograph comes whole, with no corners
    of his: the chart is where its markers are."""
    canvas = KIND.canvas(True)
    made = chart.draw(canvas, PALETTE)
    true = PALETTE.perceived_linear().astype(np.float64)
    true[PALETTE.index("green")] *= 0.8
    front = chart.read(_photographed(made, true), canvas, PALETTE, "test")
    aside = chart.read(_photographed(made, true, ASIDE), canvas, PALETTE, "test")
    assert aside.warnings == []
    assert aside.off < 0.02
    for seen, straight in zip(aside.palette.colors, front.palette.colors, strict=True):
        assert np.abs(np.array(seen.perceived, dtype=int) - np.array(straight.perceived)).max() <= 3


def _lit(photo: Image.Image, light: np.ndarray) -> Image.Image:
    """``photo`` under ``light`` (a share of the light it had, a pixel a
    pixel)."""
    seen = u8_to_linear(np.asarray(photo)) * light[..., None].astype(np.float32)
    return Image.fromarray(linear_to_u8(np.clip(seen, 0.0, 1.0)))


def test_a_light_that_leans_across_the_chart_is_taken_out() -> None:
    """Mateusz 2026-12-20 23:30 UTC: "może warto je usunąć z tablicy
    próbnej i powiększyć (albo powielić dla uśrednienia gdy światło nie
    jest jednolite na zdjęciu testowym)"."""
    canvas = KIND.canvas(True)
    made = chart.draw(canvas, PALETTE)
    true = PALETTE.perceived_linear().astype(np.float64)
    even = _photographed(made, true)
    straight = chart.read(even, canvas, PALETTE, "test")
    # A lamp to its left: the light a third less at the photograph's right.
    across = np.tile(np.linspace(1.0, 0.67, even.width), (even.height, 1))
    leaning = chart.read(_lit(even, across), canvas, PALETTE, "test")
    assert any("wyrównałem" in w for w in leaning.warnings)
    for got, want in zip(leaning.palette.colors, straight.palette.colors, strict=True):
        assert np.abs(np.array(got.perceived, dtype=int) - np.array(want.perceived)).max() <= 3
    # A reflection on one field of an ink: the other three are the ink.
    x0, y0, x1, y1 = chart.fields(canvas, PALETTE)[1].box  # black's first field
    h, w = made.indices.shape
    way = cv2.getPerspectiveTransform(
        np.float32([[0, 0], [w, 0], [w, h], [0, h]]), np.float32(FRONT)
    )
    spot = cv2.perspectiveTransform(
        np.float32([[[x0, y0]], [[x1, y0]], [[x1, y1]], [[x0, y1]]]), way
    ).reshape(4, 2)
    veiled = np.asarray(even).copy()
    mask = np.zeros(veiled.shape[:2], dtype=np.uint8)
    cv2.fillConvexPoly(mask, np.round(spot).astype(np.int32), 1)
    veiled[mask == 1] = np.minimum(veiled[mask == 1].astype(int) + 60, 255).astype(np.uint8)
    shone = chart.read(Image.fromarray(veiled), canvas, PALETTE, "test")
    assert any("czarnej" in w for w in shone.warnings)
    black = PALETTE.index("black")
    assert (
        np.abs(
            np.array(shone.palette.colors[black].perceived, dtype=int)
            - np.array(straight.palette.colors[black].perceived)
        ).max()
        <= 3
    )


def test_the_chart_with_mixed_fields_is_told_of_not_read(monkeypatch) -> None:
    canvas = KIND.canvas(False)
    monkeypatch.setattr(chart, "MARKERS", chart.OLD_MARKERS)
    old = _photographed(chart.draw(canvas, PALETTE), PALETTE.perceived_linear())
    monkeypatch.undo()
    assert chart.has_chart(old)
    with pytest.raises(chart.ChartError, match="starszego wzoru"):
        chart.read(old, canvas, PALETTE, "test")


def test_a_scan_made_darker_is_read_as_the_chart_measured_it() -> None:
    canvas = KIND.canvas(False)
    made = chart.draw(canvas, PALETTE)
    true = PALETTE.perceived_linear().astype(np.float64)
    photo = _photographed(made, true)
    as_measured = chart.read(photo, canvas, PALETTE, "test")
    # The phone shows a scan with deeper dark tones unless he moves the
    # slider: the inks' black would be read darker than it is.
    deeper = brightness.apply(photo, brightness.DEFAULT)
    wrong = chart.read(deeper, canvas, PALETTE, "test")
    black = PALETTE.index("black")
    assert (
        wrong.palette.colors[black].perceived[1]
        < as_measured.palette.colors[black].perceived[1] - 4
    )
    right = chart.read(deeper, canvas, PALETTE, "test", brightness.DEFAULT)
    for got, want in zip(right.palette.colors, as_measured.palette.colors, strict=True):
        assert np.abs(np.array(got.perceived) - np.array(want.perceived)).max() <= 2


def test_a_photograph_of_something_else_is_no_chart() -> None:
    photo = Image.open(io.BytesIO(jpeg_bytes((200, 180, 150), (1200, 900))))
    assert not chart.has_chart(photo)
    with pytest.raises(chart.ChartError):
        chart.read(photo, KIND.canvas(False), PALETTE, "test")


# -- when it changes ------------------------------------------------------------


def test_change_times_of_a_further_frame() -> None:
    from zoneinfo import ZoneInfo

    tz = ZoneInfo("Europe/Warsaw")
    frame = ExtraFrame(id="a", token="t", name="Kuchnia", change_times=["19:00", "7:00"])
    assert frame.change_times == ["07:00", "19:00"]
    at = datetime(2026, 12, 20, 12, 0, tzinfo=tz)
    assert next_change(at, frame, tz) == datetime(2026, 12, 20, 19, 0, tzinfo=tz)
    weekly = frame.model_copy(update={"change_times": ["08:00"], "change_every_days": 7})
    after = datetime(2026, 12, 20, 8, 0, tzinfo=tz)
    assert next_change(after, weekly, tz) == datetime(2026, 12, 27, 8, 0, tzinfo=tz)
    assert next_check(at, frame, tz) is None
    looks = frame.model_copy(update={"check_every_hours": 4})
    assert next_check(at, looks, tz) == datetime(2026, 12, 20, 16, 0, tzinfo=tz)
    late = datetime(2026, 12, 20, 21, 30, tzinfo=tz)
    assert next_check(late, looks, tz) == datetime(2026, 12, 21, 0, 0, tzinfo=tz)


# -- a frame's line ---------------------------------------------------------------


def test_a_new_frame_is_answered_before_its_first_picture(service) -> None:
    _works(service)
    frame = service.frames.add(NewFrame(name="  Kuchnia "))
    assert frame.name == "Kuchnia"
    assert len(service.frames.url(frame)) <= 128  # the firmware's longest address
    answer = _asks(service, frame, NOON, wakeup="button")
    # Never an error for a known frame: its firmware would show an error
    # text. A notice, and back soon for the picture being drawn.
    assert answer.status == 200 and answer.draw
    assert answer.sleep == BACK_FOR_IT
    headers = answer.headers()
    # Both validators, always (without a Last-Modified the firmware takes
    # a new picture for the one it has).
    assert headers["ETag"] and headers["Last-Modified"].endswith("GMT")
    assert int(headers["X-OpenPaper-Sleep-Seconds"]) == answer.sleep
    assert len(answer.path.read_bytes()) == 118 + 600 * 1600
    assert service.frames.answer("no-such-frame", SAID, NOON) is None


def test_the_line_goes_on_at_the_frames_hours(service) -> None:
    works = _works(service)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    assert service.frames.draw(frame.id)
    first = _asks(service, frame, NOON, wakeup="button")
    state = service.frames.state(frame.id)
    assert first.status == 200
    assert state.current is not None and state.current.what == "work"
    assert state.current.item_id in {w.id for w in works}
    assert state.ahead is None and first.draw
    # Until 07:00 tomorrow (06:00 UTC), within what the firmware takes.
    assert state.next_change_at == "2026-12-21T06:00:00+00:00"
    assert first.sleep == 19 * 3600
    assert SLEEP_LEAST <= first.sleep <= SLEEP_MOST

    assert service.frames.draw(frame.id)
    # It looks again before its hour (its button was not pressed): the same.
    again = _asks(service, frame, NOON + timedelta(hours=1), etag=first.etag)
    assert again.status == 304 and again.etag == first.etag
    assert again.headers()["ETag"] == first.headers()["ETag"]
    assert again.sleep == 18 * 3600
    # At its hour, a few minutes early by its own clock: the next work,
    # and the change after it a day on, not this hour once more.
    at_seven = datetime(2026, 12, 21, 5, 52, tzinfo=UTC)
    changed = _asks(service, frame, at_seven, etag=first.etag)
    state = service.frames.state(frame.id)
    assert changed.status == 200 and changed.etag != first.etag
    assert state.current.item_id != state.history[-1]
    assert state.next_change_at == "2026-12-22T06:00:00+00:00"
    assert state.shown.keys() == {state.current.item_id, state.history[-1]}


def test_nothing_of_the_main_frame_is_touched(service) -> None:
    works = _works(service)
    before_state = service.player.state.model_dump()
    before_settings = service.player.settings.model_dump()
    before_content = service.store.current()
    before_requests = list(service.store.recent_requests)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    service.frames.draw(frame.id)
    _asks(service, frame, NOON + timedelta(days=1), etag=first.etag)
    service.frames.show(frame.id, works[0].id)
    service.frames.draw(frame.id)
    _asks(service, frame, NOON + timedelta(days=1, hours=1))
    assert service.player.state.model_dump() == before_state
    assert service.player.settings.model_dump() == before_settings
    assert service.store.current() == before_content
    assert list(service.store.recent_requests) == before_requests
    # When a work was last on the main frame is the main frame's alone.
    assert [service.library.get(w.id).last_shown_at for w in works] == [None] * 3
    assert service.library.history() == []
    # And the list is a file of its own beside the main frame's settings.
    assert (service.settings.data_dir / "frames.json").is_file()


def test_the_days_proposals_are_read_and_never_made(service, monkeypatch) -> None:
    """A frame on Propozycje dnia must not have them made: making them
    draws the main frame's line again."""
    _works(service)

    def never(*args: object, **kwargs: object) -> None:
        raise AssertionError("the day's proposals were made for a further frame")

    monkeypatch.setattr(service.player, "day_picks", never)
    monkeypatch.setattr(service.player, "reset_queue", never)
    monkeypatch.setattr(service.player, "candidates", never)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    assert service.frames.draw(frame.id)
    assert service.frames.state(frame.id).ahead is not None


def test_a_work_sent_from_the_app_waits_for_the_next_wake(service) -> None:
    works = _works(service, 4)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    was_next = state.ahead.item_id
    due = state.next_change_at
    sent = next(w for w in works if w.id not in (state.current.item_id, was_next))
    assert service.frames.show(frame.id, sent.id)
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.ahead.item_id == sent.id and state.ahead.now
    assert state.queue[0] == was_next  # its turn is not lost
    view = service.frames.view(frame, NOON)
    assert view.waiting is not None and view.waiting.id == sent.id
    assert view.waiting_picture == service.frames.state(frame.id).ahead.etag
    # Whatever the hour, and its changes stay where they were.
    got = _asks(service, frame, NOON + timedelta(hours=2), etag=first.etag)
    state = service.frames.state(frame.id)
    assert got.status == 200 and state.current.item_id == sent.id
    assert state.next_change_at == due
    service.frames.draw(frame.id)
    assert service.frames.state(frame.id).ahead.item_id == was_next


def test_while_a_sent_work_is_drawn_the_frame_comes_back_soon(service) -> None:
    works = _works(service)
    frame = service.frames.add(
        NewFrame(
            name="Kuchnia",
        )
    )
    service.frames.update(frame.id, FrameUpdate(check_every_hours=4))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    assert first.sleep == 4 * 3600  # 16:00 by the clock, for what the app sent
    service.frames.show(frame.id, works[0].id)  # not drawn yet
    waits = _asks(service, frame, NOON + timedelta(minutes=5), etag=first.etag)
    assert waits.status == 304 and waits.sleep == BACK_FOR_IT and waits.draw


def test_a_frame_that_asks_twice_in_one_wake_is_told_the_same(service) -> None:
    # Its firmware asks twice within a wake (his OpenPaper L, 2026-12-20).
    works = _works(service)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    service.frames.show(frame.id, works[0].id)  # not drawn yet
    at = NOON + timedelta(minutes=5)
    once = _asks(service, frame, at, etag=first.etag)
    twice = _asks(service, frame, at + timedelta(milliseconds=59), etag=first.etag)
    assert once.sleep == twice.sleep == BACK_FOR_IT
    # Its next wake is the second step, not the third.
    later = _asks(service, frame, at + timedelta(seconds=BACK_FOR_IT), etag=first.etag)
    assert later.sleep == 300


def test_a_frame_that_asks_while_its_picture_is_drawn_comes_back_for_it(
    service, monkeypatch
) -> None:
    works = _works(service)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    service.frames.draw(frame.id)
    sent = next(w for w in works if w.id != service.frames.state(frame.id).current.item_id)
    service.frames.show(frame.id, sent.id)
    render, asked = service.frames.render, []

    def slow(frame_, item):
        # The frame wakes while the work sent to it is drawn: off its
        # line already, not waiting yet.
        asked.append(_asks(service, frame, NOON + timedelta(minutes=5), etag=first.etag))
        return render(frame_, item)

    monkeypatch.setattr(service.frames, "render", slow)
    assert service.frames.draw(frame.id)
    assert asked[0].status == 304 and asked[0].sleep == BACK_FOR_IT
    got = _asks(service, frame, NOON + timedelta(minutes=8), etag=first.etag)
    assert got.status == 200 and service.frames.state(frame.id).current.item_id == sent.id


def test_a_frame_with_nothing_to_show_is_not_woken_for_nothing(service) -> None:
    # No works at all: nothing can be drawn for it.
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    assert not service.frames.draw(frame.id)
    at, sleeps = NOON, []
    for _ in range(6):
        answer = _asks(service, frame, at, wakeup="timer")
        sleeps.append(answer.sleep)
        at += timedelta(seconds=answer.sleep)
    # Back soon for its first picture, later each time, then at its hours.
    assert sleeps[:4] == list(BACK_STEPS)
    assert sleeps[4] > 3600 and sleeps[5] > 3600
    # A work comes: shown when it next asks, and the count starts anew.
    _works(service)
    assert service.frames.draw(frame.id)
    got = _asks(service, frame, at)
    assert got.status == 200 and service.frames.state(frame.id).current.what == "work"
    assert service.frames.state(frame.id).back == 0


def test_a_change_with_nothing_ready_is_let_go_after_a_while(service, monkeypatch) -> None:
    _works(service)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    # Its hour comes, and nothing was drawn for it.
    at = datetime(2026, 12, 21, 6, 0, 30, tzinfo=UTC)
    assert service.frames.state(frame.id).ahead is None
    sleeps = []
    for _ in range(5):
        answer = _asks(service, frame, at, etag=first.etag)
        assert answer.status == 304
        sleeps.append(answer.sleep)
        at += timedelta(seconds=answer.sleep)
    assert sleeps[:4] == [300, 300, 900, 3600]
    assert sleeps[4] > 3600  # till the next day's hour


def test_a_question_that_is_not_the_frames_changes_nothing(service) -> None:
    _works(service)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    service.frames.draw(frame.id)
    before = service.frames.state(frame.id).model_copy(deep=True)
    # A browser, the maker's page trying the address: the day after, when
    # the frame's change is due.
    looked = service.frames.answer(
        frame.token, {"user-agent": "Mozilla/5.0"}, NOON + timedelta(days=1)
    )
    assert looked is not None and looked.status == 200 and looked.etag == first.etag
    assert not looked.draw
    assert service.frames.state(frame.id) == before


def test_the_button_shows_the_next_work(service) -> None:
    # Five works, each of its own colour: a sixth is the first's twin, and
    # the frame is rightly told that a picture like the one it has is no
    # new one.
    works = _works(service, 5)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON, wakeup="button")  # set up: its first picture
    service.frames.draw(frame.id)
    due = service.frames.state(frame.id).next_change_at
    pressed = _asks(service, frame, NOON + timedelta(hours=3), etag=first.etag, wakeup="button")
    state = service.frames.state(frame.id)
    assert pressed.status == 200 and pressed.etag != first.etag
    assert state.next_change_at == due
    # A timer's wake at that hour would have left it.
    service.frames.draw(frame.id)
    timer = _asks(service, frame, NOON + timedelta(hours=4), etag=pressed.etag)
    assert timer.status == 304
    # "Następne" in the app: at its next wake, without the button.
    assert service.frames.skip(frame.id)
    skipped = _asks(service, frame, NOON + timedelta(hours=5), etag=pressed.etag)
    assert skipped.status == 200 and skipped.etag != pressed.etag
    # A work sent from the app and the button pressed for it: that work,
    # not the line's next.
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    sent = next(w for w in works if w.id not in (state.current.item_id, state.ahead.item_id))
    assert service.frames.show(frame.id, sent.id)
    service.frames.draw(frame.id)
    got = _asks(service, frame, NOON + timedelta(hours=6), etag=skipped.etag, wakeup="button")
    assert got.status == 200 and service.frames.state(frame.id).current.item_id == sent.id


def test_a_change_of_its_look_draws_the_picture_again(service) -> None:
    _works(service)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    service.frames.draw(frame.id)
    showing = service.frames.state(frame.id).current.item_id
    waiting = service.frames.state(frame.id).ahead.item_id
    service.frames.update(frame.id, FrameUpdate(upright=True))
    frame = service.frames.get(frame.id)
    assert service.frames.canvas(frame) == (1200, 1600)
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.ahead.item_id == showing and state.ahead.now
    assert state.queue[0] == waiting
    again = _asks(service, frame, NOON + timedelta(hours=1), etag=first.etag)
    assert again.status == 200 and again.etag != first.etag
    jpg = Image.open(io.BytesIO(service.frames.picture(frame.id, "current", inks=False)))
    assert jpg.size == (1200, 1600)
    seen = Image.open(io.BytesIO(service.frames.picture(frame.id, "current", width=300)))
    assert seen.size == (300, 400)


def test_which_manner_looks_right_is_tried_on_the_frame_itself(service) -> None:
    """The work the frame shows, four times on one sheet and each in
    another manner; its button brings the work back, and the manner he
    chose is kept with the frame and its picture drawn again in it."""
    works = _works(service, 4)
    frame = service.frames.add(NewFrame(name="Korytarz", upright=True))
    assert not service.frames.show_trial(frame.id)  # it shows no work yet
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    showing, waiting = state.current.item_id, state.ahead.item_id
    assert service.frames.show_trial(frame.id)
    assert service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.ahead.what == "trial" and state.ahead.now and state.ahead.item_id is None
    assert state.ahead.manners == list(inked.TRIAL) and state.trial is None
    # What waited keeps its turn.
    assert state.queue[0] == waiting
    sheet = _asks(service, frame, NOON + timedelta(minutes=5), etag=first.etag, wakeup="button")
    state = service.frames.state(frame.id)
    assert sheet.status == 200 and state.current.what == "trial"
    assert showing not in state.history[-1:] or state.history.count(showing) == 1
    # The sheet stays through the frame's timer wakes.
    service.frames.draw(frame.id)
    stays = _asks(service, frame, NOON + timedelta(minutes=30), etag=sheet.etag)
    assert stays.status == 304 and service.frames.state(frame.id).current.what == "trial"
    # Its button: the work comes back (drawn while the frame comes back soon).
    pressed = _asks(service, frame, NOON + timedelta(hours=1), etag=sheet.etag, wakeup="button")
    assert pressed.status == 304 and pressed.sleep <= 120
    service.frames.draw(frame.id)
    back = _asks(service, frame, NOON + timedelta(hours=1, minutes=1), etag=sheet.etag)
    state = service.frames.state(frame.id)
    assert back.status == 200 and state.current.what == "work"
    assert state.current.item_id == showing and state.before_chart is None
    # The one he chose.
    service.frames.draw(frame.id)
    assert service.frames.update(frame.id, FrameUpdate(manner="warm")).manner == "warm"
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.ahead.item_id == showing and state.ahead.now
    again = _asks(service, frame, NOON + timedelta(hours=2), etag=back.etag)
    assert again.status == 200 and again.etag != back.etag
    with pytest.raises(ValueError, match="no such manner"):
        service.frames.update(frame.id, FrameUpdate(manner="nobody's"))
    # The tint he chose: kept with the frame, its picture drawn again.
    tinted = service.frames.update(frame.id, FrameUpdate(tint=inked.Tint(a=0.012, b=-0.01)))
    assert tinted.tint == inked.Tint(a=0.012, b=-0.01) and tinted.manner == "warm"
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.ahead.item_id == showing and state.ahead.now
    moved = _asks(service, frame, NOON + timedelta(hours=3), etag=again.etag)
    assert moved.status == 200 and moved.etag != again.etag
    # What the app sends of the frame's look leaves the tint as it was.
    looked = service.frames.update(frame.id, FrameUpdate(look=inked.InkLook(contrast=0.5)))
    assert looked.tint == inked.Tint(a=0.012, b=-0.01)
    # A sheet of nine tints waits as it was asked for.
    nine = [f"mid:{a},{b}" for b in (0.012, 0.0, -0.012) for a in (0.0, 0.012, 0.024)]
    service.frames.draw(frame.id)
    _asks(service, frame, NOON + timedelta(hours=4), etag=moved.etag)
    assert service.frames.show_trial(frame.id, nine)
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.ahead.what == "trial" and state.ahead.manners == nine
    # Two ways side by side on the work it shows and on another under it.
    beside = next(w.id for w in works if w.id != showing)
    assert service.frames.show_trial(frame.id, nine[:2], further=[beside, showing, "nobody's"])
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.trial_with == [beside, "nobody's"]
    assert state.ahead.what == "trial" and state.ahead.manners == nine[:2]
    assert service.frames.show_trial(frame.id, nine)
    service.frames.draw(frame.id)
    assert service.frames.state(frame.id).trial_with == []
    # He looks at it, and a further sheet is put in its place: the button
    # shows that one, it does not bring the work back.
    sheet = _asks(service, frame, NOON + timedelta(hours=5), etag=moved.etag, wakeup="button")
    assert sheet.status == 200 and service.frames.state(frame.id).current.manners == nine
    further = [f"mid:0,0/0.012,{b}/{a},{b}" for b in (0, -0.006, -0.012) for a in (0.012, 0.006, 0)]
    assert service.frames.show_trial(frame.id, further)
    service.frames.draw(frame.id)
    second = _asks(service, frame, NOON + timedelta(hours=6), etag=sheet.etag, wakeup="button")
    state = service.frames.state(frame.id)
    assert second.status == 200 and second.etag != sheet.etag
    assert state.current.what == "trial" and state.current.manners == further
    assert state.before_chart == showing
    # And that one's button, once looked at: the work again.
    service.frames.draw(frame.id)
    pressed = _asks(service, frame, NOON + timedelta(hours=7), etag=second.etag, wakeup="button")
    assert pressed.status == 304
    service.frames.draw(frame.id)
    back = _asks(service, frame, NOON + timedelta(hours=7, minutes=1), etag=second.etag)
    state = service.frames.state(frame.id)
    assert back.status == 200 and state.current.what == "work"
    assert state.current.item_id == showing
    # Other manners on another sheet, and the sheet taken back unseen.
    assert service.frames.show_trial(frame.id, ["even", "clean"])
    service.frames.draw(frame.id)
    assert service.frames.state(frame.id).ahead.manners == ["even", "clean"]
    assert service.frames.show_trial(frame.id, on=False)
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.trial is None and state.ahead.what == "work"


def test_the_update_that_brings_the_manners_shows_a_trial_first(service) -> None:
    _works(service)
    frame = service.frames.add(NewFrame(name="Korytarz", upright=True))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    showing, waiting = state.current.item_id, state.ahead.item_id
    state.way = inked.TRIAL_FIRST - 1
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.way == inked.WAY
    assert state.ahead.what == "trial" and state.ahead.now and state.at_once is None
    assert state.queue[0] == waiting
    sheet = _asks(service, frame, NOON + timedelta(hours=1), etag=first.etag)
    assert sheet.status == 200 and service.frames.state(frame.id).current.what == "trial"
    # Its button: the work, drawn the new way.
    service.frames.draw(frame.id)
    _asks(service, frame, NOON + timedelta(hours=2), etag=sheet.etag, wakeup="button")
    service.frames.draw(frame.id)
    back = _asks(service, frame, NOON + timedelta(hours=2, minutes=1), etag=sheet.etag)
    state = service.frames.state(frame.id)
    assert back.status == 200 and state.current.item_id == showing
    assert state.current.what == "work" and back.etag != sheet.etag
    # Once: a frame whose manner he chose is drawn again and nothing more.
    service.frames.update(frame.id, FrameUpdate(manner="paper"))
    service.frames.draw(frame.id)
    _asks(service, frame, NOON + timedelta(hours=3), etag=back.etag)
    state = service.frames.state(frame.id)
    state.way = inked.TRIAL_FIRST - 1
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.ahead.what == "work" and state.trial is None


def test_a_trial_of_earlier_manners_gives_way_to_the_new_one(service) -> None:
    """He looked at the first trial and left it on the frame: the update
    that brings further manners shows those, not the same sheet again."""
    _works(service)
    frame = service.frames.add(NewFrame(name="Korytarz", upright=True))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    showing = service.frames.state(frame.id).current.item_id
    assert service.frames.show_trial(frame.id, ["room", "paper", "pure", "warm"])
    service.frames.draw(frame.id)
    sheet = _asks(service, frame, NOON + timedelta(hours=1), etag=first.etag)
    state = service.frames.state(frame.id)
    assert state.current.what == "trial" and state.current.manners[0] == "room"
    state.way = inked.TRIAL_FIRST - 1
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.way == inked.WAY
    assert state.ahead.what == "trial" and state.ahead.manners == list(inked.TRIAL)
    again = _asks(service, frame, NOON + timedelta(hours=2), etag=sheet.etag)
    assert again.status == 200 and again.etag != sheet.etag
    # Its button still brings the work back.
    service.frames.draw(frame.id)
    _asks(service, frame, NOON + timedelta(hours=3), etag=again.etag, wakeup="button")
    service.frames.draw(frame.id)
    back = _asks(service, frame, NOON + timedelta(hours=3, minutes=1), etag=again.etag)
    state = service.frames.state(frame.id)
    assert back.status == 200 and state.current.what == "work"
    assert state.current.item_id == showing


def test_a_picture_drawn_an_earlier_way_is_drawn_again(service, monkeypatch) -> None:
    monkeypatch.setattr(inked, "TRIAL_FIRST", 0)  # not the update that brought the manners
    _works(service)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    showing, waiting = state.current.item_id, state.ahead.item_id
    assert state.way == inked.WAY
    # An update that draws pictures another way.
    state.way = inked.WAY - 1
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.way == inked.WAY
    assert state.ahead.item_id == showing and state.ahead.now
    assert state.queue[0] == waiting
    again = _asks(service, frame, NOON + timedelta(hours=1), etag=first.etag)
    assert again.status in (200, 304) and service.frames.state(frame.id).current.item_id == showing
    # Once: the next drawing is the line's.
    service.frames.draw(frame.id)
    assert service.frames.state(frame.id).ahead.item_id == waiting


def _halves(service):
    """A work red on its left and blue on its right, wider than tall."""
    img = Image.new("RGB", (800, 600), (200, 30, 30))
    img.paste((30, 30, 200), (400, 0, 800, 600))
    out = io.BytesIO()
    img.save(out, "JPEG", quality=95)
    return service.importer.add_upload(
        out.getvalue(), kind=ItemKind.ARTWORK, title="Halves", artist="Ala"
    )


def _left_is_red(jpeg: bytes) -> bool:
    seen = np.asarray(Image.open(io.BytesIO(jpeg)).convert("RGB")).astype(int)
    r, _, b = seen[seen.shape[0] // 2, seen.shape[1] // 2]
    return bool(r > b)


def test_a_work_is_cut_for_the_frames_own_shape(service) -> None:
    """Mateusz 2026-12-20 17:42 UTC: "Brakuje mi opcji kadrowania pod te
    proporcje ramki." A cut for the frame's canvas, kept beside the main
    frame's and never in its place."""
    work = _halves(service)
    frames = service.frames
    frame = frames.add(NewFrame(name="Kuchnia", upright=True))
    frames.update(frame.id, FrameUpdate(art=Show(fit="fill")))
    frame = frames.get(frame.id)
    assert shape(frames.canvas(frame)) == "3x4"
    lying = frames.add(NewFrame(name="Salon"))
    assert shape(frames.canvas(lying)) == "4x3"
    for each in (frame, lying):
        frames.draw(each.id)
        _asks(service, each, NOON)
        assert frames.state(each.id).current.item_id == work.id
    lying_shows = frames.state(lying.id).current.etag

    plan, size, _ = frames.framing(frame, work)
    assert plan.fit == Fit.FILL and plan.canvas == (1200, 1600) and size == (800, 600)
    assert round(plan.windows[0].aspect, 3) == 0.75

    # The main frame's cut for its upright canvas is gone by, read only.
    mains = {"portrait": Framing(fill=Crop(x=0.9, y=0.5, zoom=1.0))}
    work = service.library.update(work.id, framing=mains)
    assert not _left_is_red(frames.framed(frame, work))
    # His own for this shape goes before it.
    work = frames.cut(frame, work, Crop(x=0.1, y=0.5, zoom=1.0))
    assert work.framing["portrait"] == mains["portrait"]
    assert work.framing["3x4"].fill == Crop(x=0.1, y=0.5, zoom=1.0)
    assert _left_is_red(frames.framed(frame, work, width=300))
    assert Image.open(io.BytesIO(frames.framed(frame, work, width=300))).size == (300, 400)
    # A cut only tried, and none of the frame's own at all.
    tried = Framing(fill=Crop(x=0.9, y=0.5, zoom=1.0))
    assert not _left_is_red(frames.framed(frame, work, tried))
    assert not _left_is_red(frames.framed(frame, work, Framing()))

    # What the frame shows of it is shown again in the new cut at its next wake.
    frames.draw(frame.id)
    state = frames.state(frame.id)
    assert state.ahead.item_id == work.id and state.ahead.now
    assert _left_is_red(frames.picture(frame.id, "next", inks=False))
    # A frame of another shape shows it as it did.
    assert frames.state(lying.id).ahead is None or not frames.state(lying.id).ahead.now
    assert frames.state(lying.id).current.etag == lying_shows

    work = frames.cut(frame, work, None)
    assert set(work.framing) == {"portrait"}
    frames.draw(frame.id)
    assert not _left_is_red(frames.picture(frame.id, "next", inks=False))

    # In a passe-partout the cut is the window's: its part and its shape.
    frames.update(frame.id, FrameUpdate(art=Show(fit="fit")))
    frame = frames.get(frame.id)
    work = frames.cut(frame, work, Crop(x=0.1, y=0.5, zoom=1.0, aspect=1.0))
    assert work.framing["3x4"].fit.aspect == 1.0 and work.framing["3x4"].fill is None
    plan, _, _ = frames.framing(frame, work)
    assert plan.fit == Fit.FIT and round(plan.windows[0].aspect, 2) == 1.0


def test_a_waiting_work_cut_anew_keeps_its_place(service) -> None:
    _works(service, 4)
    frames = service.frames
    frame = frames.add(NewFrame(name="Kuchnia", upright=True))
    frames.update(frame.id, FrameUpdate(art=Show(fit="fill")))
    frame = frames.get(frame.id)
    frames.draw(frame.id)
    _asks(service, frame, NOON)
    frames.draw(frame.id)
    state = frames.state(frame.id)
    showing, waiting, was = state.current.item_id, state.ahead.item_id, state.ahead.etag
    frames.cut(frame, service.library.get(waiting), Crop(x=0.2, y=0.2, zoom=2.0))
    assert frames.state(frame.id).ahead is None  # to be drawn again
    frames.draw(frame.id)
    state = frames.state(frame.id)
    assert state.ahead.item_id == waiting and not state.ahead.now
    assert state.current.item_id == showing and state.at_once is None
    assert state.ahead.etag != was
    # A work the frame neither shows nor has waiting: nothing is drawn again.
    other = next(i for i in state.queue if i not in (showing, waiting))
    version = state.version
    frames.cut(frame, service.library.get(other), Crop(x=0.2, y=0.2, zoom=2.0))
    assert frames.state(frame.id).version == version
    assert frames.state(frame.id).ahead is not None


def test_the_cut_for_a_frame_over_http(service) -> None:
    from frame_server.web import create_app

    work = _halves(service)
    app = create_app(service.settings)
    svc = app.state.service
    with TestClient(app) as client:
        made = client.post("/api/frames", json={"name": "Kuchnia", "upright": True}).json()
        frame_id = made["frame"]["id"]
        client.patch(f"/api/frames/{frame_id}", json={"art": {"fit": "fill"}})
        base = f"/api/frames/{frame_id}/framing/{work.id}"
        view = client.get(base).json()
        assert view["fit"] == "fill" and view["orientation"] == "portrait"
        assert (view["width"], view["height"]) == (800, 600)
        (window,) = view["windows"]
        assert window["role"] == "fill" and window["aspect"] == 0.75 and not window["custom"]
        assert window["rect"] == [0.0, 0.0, 1.0, 1.0]

        kept = client.put(base, json={"crops": [{"x": 0.1, "y": 0.5, "zoom": 1.0}]})
        assert kept.status_code == 200
        (window,) = kept.json()["windows"]
        assert window["custom"] and window["crop"]["x"] == 0.1
        assert set(svc.library.get(work.id).framing) == {"3x4"}
        # The main frame's own answer for the work is as it was.
        mains = client.get(f"/api/library/items/{work.id}/framing?orientation=portrait").json()
        assert not any(w["custom"] for w in mains["windows"])
        # As it would be without it, nothing changed.
        auto = client.get(base + "?automatic=true").json()
        assert not auto["windows"][0]["custom"] and auto["windows"][0]["crop"]["x"] != 0.1
        assert client.get(base).json()["windows"][0]["custom"]

        preview = client.get(base + "/preview?width=300")
        assert preview.headers["content-type"] == "image/jpeg"
        assert Image.open(io.BytesIO(preview.content)).size == (300, 400)
        assert _left_is_red(preview.content)
        tried = json.dumps({"fill": {"x": 0.9, "y": 0.5, "zoom": 1.0}})
        assert not _left_is_red(client.get(base + "/preview", params={"framing": tried}).content)
        assert client.get(base + "/preview", params={"framing": "{"}).status_code == 422

        assert client.put(base, json={"crops": []}).status_code == 422
        assert client.get(f"/api/frames/nobody/framing/{work.id}").status_code == 404
        assert client.get(f"/api/frames/{frame_id}/framing/nothing").status_code == 404

        back = client.delete(base)
        assert back.status_code == 200 and not back.json()["windows"][0]["custom"]
        assert svc.library.get(work.id).framing == {}


def test_the_framed_picture_alone_is_the_one_drawn_with_its_inks() -> None:
    img = Image.new("RGB", (640, 480), (180, 90, 40))
    settings = inked.PRESETS["painting"].model_copy(deep=True)
    settings.caption = "Ala, Work"
    canvas = KIND.canvas(True)
    drawn = inked.render(img, settings, canvas, PALETTE)
    alone = inked.framed(img, settings, canvas, PALETTE)
    assert alone.shape == drawn.original.shape
    assert np.array_equal(alone, drawn.original)


def test_the_frames_clock_is_learnt_from_its_timer_wakes(service) -> None:
    _works(service)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    assert first.sleep == 19 * 3600
    service.frames.draw(frame.id)
    # Its clock runs 2 % fast: it is back that much before it was to be.
    back = NOON + timedelta(seconds=first.sleep * 0.98)
    early = _asks(service, frame, back, etag=first.etag)
    state = service.frames.state(frame.id)
    assert state.clock == pytest.approx(0.99, abs=1e-3)
    assert early.status == 304  # 23 minutes early: not its hour yet
    # The rest of the way is sent longer by what was learnt.
    left = (datetime(2026, 12, 21, 6, 0, tzinfo=UTC) - back).total_seconds()
    assert early.sleep == pytest.approx(left / state.clock, abs=2)
    # A wake by the button says nothing of its clock.
    _asks(service, frame, back + timedelta(seconds=2000), etag=first.etag, wakeup="button")
    assert service.frames.state(frame.id).clock == state.clock


def test_a_frame_plays_its_own_playlist_by_its_own_history(service) -> None:
    works = _works(service, 5)
    mine = [works[0].id, works[1].id]
    playlist = service.library.save_playlist(
        Playlist(name="Kuchenna", kind=PlaylistKind.MANUAL, item_ids=mine)
    )
    frame = service.frames.add(NewFrame(name="Kuchnia", playlist_id=playlist.id))
    shown = []
    at = NOON
    etag = None
    for _ in range(4):
        service.frames.draw(frame.id)
        answer = _asks(service, frame, at, etag=etag)
        etag = answer.etag
        shown.append(service.frames.state(frame.id).current.item_id)
        at += timedelta(days=1)
    assert set(shown) == set(mine)
    assert shown[0] != shown[1] and shown[2] != shown[3]
    # The frame's own no-repeat days, in its own state.
    assert set(service.frames.state(frame.id).shown) == set(mine)


def test_frames_outlive_a_restart(service) -> None:
    from frame_server.frames import ExtraFrames

    _works(service)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    service.frames.draw(frame.id)
    again = ExtraFrames(service)
    assert [f.model_dump() for f in again.all()] == [frame.model_dump()]
    # The picture it has is still the one it is answered with.
    answer = again.answer(frame.token, SAID | {"if-none-match": f'"{first.etag}"'}, NOON)
    assert answer is not None and answer.status == 304
    assert again.state(frame.id).ahead is not None
    assert service.frames.remove(frame.id)
    assert service.frames.all() == []
    assert not (service.settings.data_dir / "frames" / frame.id).exists()


def test_what_the_app_sees_of_a_frame(service) -> None:
    _works(service)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON, battery_millivolts="4300")
    service.frames.draw(frame.id)
    view = service.frames.view(frame, NOON + timedelta(minutes=1))
    assert (view.width, view.height) == (1600, 1200)
    assert view.url.endswith(f"/op/{frame.token}.bmp")
    assert view.current is not None and view.picture == first.etag
    assert view.taken_at is not None and view.waiting is None
    assert view.seen.battery_mv == 4300 and view.seen.rssi == -61
    assert view.seen.firmware == "0.1.54" and view.seen.wakeup == "timer"
    assert view.battery_low  # the firmware stops changing pictures at 4.0 V
    assert view.battery_level == 15  # none left at 4.0 V, all at 6.0 V
    assert not view.missed
    assert view.upcoming and view.upcoming[0].id == service.frames.state(frame.id).ahead.item_id
    assert [ink.name for ink in view.inks] == PALETTE.names
    assert view.calibrated_at is None
    # It did not ask when it was to: its batteries, its Wi-Fi, an error text.
    late = service.frames.view(frame, NOON + timedelta(hours=22))
    assert late.missed


def test_its_inks_are_read_from_the_newest_scan_of_its_chart(service, tmp_path) -> None:
    works = _works(service)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    service.frames.draw(frame.id)
    first = _asks(service, frame, NOON)
    showing = service.frames.state(frame.id).current.item_id
    with pytest.raises(chart.ChartError):
        service.frames.read_inks(frame.id)  # none of his works shows the chart
    # The chart on the frame at its next wake.
    assert service.frames.show_chart(frame.id)
    service.frames.draw(frame.id)
    on = _asks(service, frame, NOON + timedelta(minutes=10), etag=first.etag)
    state = service.frames.state(frame.id)
    assert on.status == 200 and state.current.what == "chart" and state.current.item_id is None
    made = chart.draw(KIND.canvas(False), PALETTE)
    assert (bmp.decode(on.path.read_bytes()) == bmp.decode(made.file(KIND))).all()
    # He scans the frame: a work of his own that shows the chart.
    true = PALETTE.perceived_linear().astype(np.float64)
    true[PALETTE.index("green")] *= 0.8
    out = io.BytesIO()
    _photographed(made, true).save(out, "JPEG", quality=92)

    def scanned() -> Item:
        return service.importer.add_upload(out.getvalue(), kind=ItemKind.OWN, title="Skan ramki")

    # How light that scan was made is not known: said, and it is taken as
    # the phone starts a scan.
    scan = scanned()
    unknown = service.frames.read_inks(frame.id)
    assert any("jasno" in w for w in unknown.warnings)
    # The scan was of the chart, no work of his: read, it left his
    # collection and is kept beside the frame.
    assert service.library.get(scan.id) is None
    assert (service.frames._dir(frame.id) / "chart-scan.jpg").read_bytes()
    with pytest.raises(chart.ChartError):
        service.frames.read_inks(frame.id)
    # The phone said it with the scan (as its colour chart measured it).
    scan = scanned()
    sources = service.own_works.sources / "0123456789abcdef01234567"
    sources.mkdir(parents=True)
    (sources / "work.txt").write_text(scan.id)
    (sources / "made.json").write_text(json.dumps({"bright": 0.0}))
    assert service.frames._scan_bright(scan) == 0.0
    reading = service.frames.read_inks(frame.id)
    assert reading.palette.name == f"openpaper-l-{frame.id}"
    assert not any("jasno" in w for w in reading.warnings)
    # Or in the note of what the scan was made of, where that is all there is.
    (sources / "made.json").unlink()
    (sources / "sources.json").write_text(json.dumps({"note": {"bright": -0.33}}))
    assert service.frames._scan_bright(scan) == -0.33
    shutil.rmtree(sources)
    green = service.frames.palette(frame).colors[PALETTE.index("green")].perceived
    assert green[1] < PALETTE.colors[PALETTE.index("green")].perceived[1] - 5
    view = service.frames.view(frame)
    # The inks are their plain fields', whatever an app before 1.145.627
    # asks: the mixed fields' gave his frame a violet black.
    assert view.calibrated_at is not None and not view.inks_mixed_read
    assert service.frames.palette(frame) == reading.palette
    mixed = service.frames.update(frame.id, FrameUpdate(inks_mixed=True))
    assert service.frames.palette(mixed) == reading.palette
    # The work the chart took the place of comes back, drawn by the new inks.
    service.frames.draw(frame.id)
    state = service.frames.state(frame.id)
    assert state.ahead.item_id == showing and state.ahead.now
    back = _asks(service, frame, NOON + timedelta(minutes=20), etag=on.etag)
    assert back.status == 200 and back.etag != first.etag
    assert service.frames.forget_inks(frame.id)
    assert service.frames.palette(frame) == PALETTE
    assert scan.id not in {w.id for w in works}


def test_the_chart_scanned_from_the_frames_page_is_never_a_work_of_his(service) -> None:
    """Mateusz 2026-12-20 12:38 UTC: "Kalibrację barw w całości przeprowadź
    w karcie kalibracja farb. Pomiń dodawanie do galerii etc." """
    from frame_server.own_works import Finished

    _works(service)
    frame = service.frames.add(NewFrame(name="Kuchnia"))
    made = chart.draw(KIND.canvas(False), PALETTE)
    true = PALETTE.perceived_linear().astype(np.float64)
    true[PALETTE.index("green")] *= 0.8
    out = io.BytesIO()
    _photographed(made, true).save(out, "JPEG", quality=92)
    before = {i.id for i in service.library.query(PlaylistRules(), sort="recent")[1]}

    def scanned(note: dict[str, object], data: bytes = out.getvalue()) -> str:
        return service.own_works.take(data, None, None, Finished(note=note)).token

    # As the phone's colour chart measured it: read, and gone from where it waited.
    token = scanned({"bright": 0.0})
    reading = service.frames.read_inks(frame.id, token=token, charted=True)
    assert not reading.warnings
    green = service.frames.palette(frame).colors[PALETTE.index("green")].perceived
    assert green[1] < PALETTE.colors[PALETTE.index("green")].perceived[1] - 5
    assert service.frames.view(frame).calibrated_at is not None
    with pytest.raises(LookupError):
        service.own_works.path(token)
    assert {i.id for i in service.library.query(PlaylistRules(), sort="recent")[1]} == before
    assert (service.frames._dir(frame.id) / "chart-scan.jpg").read_bytes() == out.getvalue()
    # What it was made of may still follow it, and says whose it was.
    kept = next(s for s in service.own_works.kept_sources() if s["token"] == token)
    assert kept["item"] == f"chart of frame {frame.id}" and kept["made"] == {"bright": 0.0}
    assert service.own_works.source_part(token, "first.dng")
    # A scan read once is not there to be read twice.
    with pytest.raises(chart.ChartError):
        service.frames.read_inks(frame.id, token=token)
    # No colour chart beside the frame: read, and said.
    bare = service.frames.read_inks(frame.id, token=scanned({"balance": 0.0}), charted=False)
    assert any("karty koloru" in w for w in bare.warnings)
    # A photograph of something else: said, kept for the looking into, and
    # the inks read before stay.
    other = scanned({"bright": 0.0}, jpeg_bytes((90, 120, 60), (1200, 900)))
    with pytest.raises(chart.ChartError, match="znaczniki"):
        service.frames.read_inks(frame.id, token=other)
    with pytest.raises(LookupError):
        service.own_works.path(other)
    assert (service.frames._dir(frame.id) / "chart-scan-failed.jpg").is_file()
    assert service.frames.view(frame).calibrated_at is not None
    assert {i.id for i in service.library.query(PlaylistRules(), sort="recent")[1]} == before


# -- over HTTP --------------------------------------------------------------------


def test_the_frame_and_the_app_over_http(service) -> None:
    from frame_server.web import create_app

    works = _works(service)
    app = create_app(service.settings)
    svc = app.state.service
    with TestClient(app) as client:
        assert client.get("/api/frames").json() == []
        # A firmware that asks an address nobody gave it.
        assert client.get("/op/nobody.bmp").status_code == 404
        made = client.post("/api/frames", json={"name": "Kuchnia"})
        assert made.status_code == 200
        view = made.json()
        frame_id, url = view["frame"]["id"], view["url"]
        path = url.removeprefix("http://127.0.0.1:8099")
        assert path == f"/op/{view['frame']['token']}.bmp"
        svc.frames.draw(frame_id)
        requests_before = list(svc.store.recent_requests)

        # The firmware: its headers, the validator of the picture it has,
        # and the sleep it is told.
        first = client.get(path, headers=SAID | {"x-openpaper-wakeup": "button"})
        assert first.status_code == 200
        assert first.headers["content-type"] == "image/bmp"
        assert len(first.content) == 118 + 600 * 1600
        assert first.content[:2] == b"BM"
        assert 60 <= int(first.headers["x-openpaper-sleep-seconds"]) <= 86400
        assert first.headers["last-modified"].endswith("GMT")
        etag = first.headers["etag"]
        # As the firmware keeps it ("etag:" before it) and sends it back.
        same = client.get(path, headers=SAID | {"If-None-Match": etag})
        assert same.status_code == 304 and same.content == b""
        assert same.headers["etag"] == etag
        assert 60 <= int(same.headers["x-openpaper-sleep-seconds"]) <= 86400
        # Nothing the main frame's side watches saw it.
        assert list(svc.store.recent_requests) == requests_before

        shown = client.get(f"/api/frames/{frame_id}").json()
        assert shown["current"]["title"].startswith("Work")
        assert shown["seen"]["battery_mv"] == 5870 and shown["seen"]["status"] == 304
        picture = client.get(f"/api/frames/{frame_id}/picture?width=400")
        assert picture.headers["content-type"] == "image/jpeg"
        assert Image.open(io.BytesIO(picture.content)).size == (400, 300)
        own = client.get(f"/api/frames/{frame_id}/picture?look=own")
        assert Image.open(io.BytesIO(own.content)).size == (1600, 1200)

        changed = client.patch(
            f"/api/frames/{frame_id}",
            json={"change_times": ["08:30", "20:00"], "art": {"fit": "auto", "label": True}},
        ).json()
        assert changed["frame"]["change_times"] == ["08:30", "20:00"]
        assert changed["frame"]["art"]["fit"] == "auto"
        assert changed["frame"]["name"] == "Kuchnia"
        assert (
            client.patch(f"/api/frames/{frame_id}", json={"playlist_id": 9999}).status_code == 404
        )
        bad = client.patch(f"/api/frames/{frame_id}", json={"change_times": ["25:00"]})
        assert bad.status_code == 422

        # The work in several manners on the frame itself, and the one
        # that looked right kept with the frame.
        trial = f"/api/frames/{frame_id}/trial"
        assert client.post(trial, json={"manners": ["room", "pure"]}).status_code == 200
        assert svc.frames.state(frame_id).before_chart == shown["current"]["id"]
        assert client.post(trial, json={"manners": ["nobody's"]}).status_code == 422
        nine = [f"fine:{a},{b}" for b in (0.01, 0, -0.01) for a in (0, 0.012, 0.024)]
        assert client.post(trial, json={"manners": nine}).status_code == 200
        assert client.post(trial, json={"manners": [*nine, "mid"]}).status_code == 422
        assert client.post(trial, json={"manners": ["mid:0.2,0"]}).status_code == 422
        assert client.post(trial, json={"manners": ["mid:pink"]}).status_code == 422
        assert client.post(trial, json={"manners": ["mid:0.012,0:0,3,0"]}).status_code == 422
        both = {"manners": ["mid:0.012,0", "mid:0.012,0:0,0.5,0"], "items": ["nobody's"]}
        assert client.post(trial, json=both).status_code == 404
        others = [w.id for w in works if w.id != shown["current"]["id"]]
        assert client.post(trial, json={**both, "items": others[:1]}).status_code == 200
        assert svc.frames.state(frame_id).trial_with == others[:1]
        assert client.post(trial, json={**both, "items": [*others, *others]}).status_code == 422
        tuned = [f"mid:0.012,0:{li},{c},0" for li in (0, -0.4, -0.8) for c in (0, 0.5, 1)]
        assert client.post(trial, json={"manners": tuned}).status_code == 200
        assert client.post(trial, json={"on": False}).status_code == 200
        kept = client.patch(f"/api/frames/{frame_id}", json={"manner": "warm"})
        assert kept.json()["frame"]["manner"] == "warm"
        bad = client.patch(f"/api/frames/{frame_id}", json={"manner": "nobody's"})
        assert bad.status_code == 422
        tinted = client.patch(f"/api/frames/{frame_id}", json={"tint": {"a": 0.012, "b": -0.01}})
        assert tinted.json()["frame"]["tint"] == {
            "a": 0.012,
            "b": -0.01,
            "dark": None,
            "light": None,
            "warm": 0.0,
        }
        assert tinted.json()["frame"]["manner"] == "warm"
        bad = client.patch(f"/api/frames/{frame_id}", json={"tint": {"a": 0.2}})
        assert bad.status_code == 422
        parted = {"a": 0.012, "b": -0.008, "dark": {"a": 0, "b": 0}, "light": {"a": 0.006, "b": 0}}
        kept = client.patch(
            f"/api/frames/{frame_id}", json={"tint": parted, "look": {"contrast": 0.5}}
        )
        assert kept.json()["frame"]["tint"] == {
            "a": 0.012,
            "b": -0.008,
            "dark": {"a": 0.0, "b": 0.0},
            "light": {"a": 0.006, "b": 0.0},
            "warm": 0.0,
        }
        assert kept.json()["frame"]["look"]["contrast"] == 0.5
        # The look found on the sheets is kept apart from the app's
        # sliders: they go over it, and what the app sends leaves it.
        found = {"lightness": -0.2, "contrast": 0.35, "saturation": -0.15, "shadows": 0.5}
        graded = client.patch(f"/api/frames/{frame_id}", json={"grade": found}).json()["frame"]
        assert graded["grade"] == found and graded["look"]["contrast"] == 0.5
        reset = {"lightness": 0, "contrast": 0, "saturation": 0}
        back = client.patch(f"/api/frames/{frame_id}", json={"look": reset}).json()["frame"]
        assert back["grade"] == found and back["look"]["shadows"] == 0
        over = inked.both(inked.InkLook(**found), inked.InkLook(contrast=0.5, lightness=-0.9))
        assert (over.contrast, over.lightness, over.shadows) == (0.85, -1.0, 0.5)
        kept = client.patch(f"/api/frames/{frame_id}", json={"grade": reset | {"shadows": 0}})
        assert kept.json()["frame"]["grade"]["contrast"] == 0

        item_id = shown["current"]["id"]
        sent = client.post(f"/api/frames/{frame_id}/show", json={"item_id": item_id})
        assert sent.status_code == 200
        assert client.post(f"/api/frames/{frame_id}/show", json={"item_id": "x"}).status_code == 404
        assert client.post(f"/api/frames/{frame_id}/next").status_code == 200
        # (No manner kept: the inks can be measured.)
        plain = client.patch(f"/api/frames/{frame_id}", json={"manner": ""}).json()
        assert plain["frame"]["manner"] == ""
        assert client.post(f"/api/frames/{frame_id}/chart", json={"on": True}).status_code == 200
        assert client.post(f"/api/frames/{frame_id}/inks", json={}).status_code == 422
        # The chart scanned from the frame's own page: a finished scan
        # that is no work of his, read by its token.
        shot = io.BytesIO()
        seen = PALETTE.perceived_linear().astype(np.float64)
        _photographed(chart.draw(KIND.canvas(False), PALETTE), seen).save(shot, "JPEG", quality=92)
        sent = client.post(
            "/api/own/photos",
            files={"file": ("p.jpg", shot.getvalue())},
            data={"finished": json.dumps({"no_work": True, "note": {"bright": 0}})},
        )
        assert sent.status_code == 200
        read = client.post(
            f"/api/frames/{frame_id}/inks", json={"token": sent.json()["token"], "charted": True}
        )
        assert read.status_code == 200 and read.json()["warnings"] == []
        assert read.json()["frame"]["calibrated_at"]
        # A look found by his eye is for the inks the frame has: while
        # its manner is kept they are neither read anew nor given up
        # (an app that still has "Kalibracja farb" is told why).
        chosen = client.patch(f"/api/frames/{frame_id}", json={"manner": "tuned"}).json()
        assert chosen["frame"]["manner"] == "tuned"
        again = client.post(
            "/api/own/photos",
            files={"file": ("p.jpg", shot.getvalue())},
            data={"finished": json.dumps({"no_work": True, "note": {"bright": 0}})},
        )
        refused = client.post(
            f"/api/frames/{frame_id}/inks", json={"token": again.json()["token"], "charted": True}
        )
        assert refused.status_code == 409 and "dobrany" in refused.json()["detail"]
        assert client.delete(f"/api/frames/{frame_id}/inks").status_code == 409
        assert client.get(f"/api/frames/{frame_id}").json()["calibrated_at"]
        assert client.patch(f"/api/frames/{frame_id}", json={"manner": ""}).status_code == 200
        assert client.delete(f"/api/frames/{frame_id}/inks").status_code == 200

        assert client.get("/api/frames/nobody").status_code == 404
        assert client.delete(f"/api/frames/{frame_id}").status_code == 204
        assert client.get(path, headers=SAID).status_code == 404
        assert client.get("/api/frames").json() == []


def test_a_sheet_drawn_away_from_the_server_is_handed_to_it(service) -> None:
    """His Mac draws a trial's sheet with the code as a branch has it, of
    what the server says of the works and from its pictures, and hands
    the panel's file over: the frame shows it as a trial drawn here, and
    no release is needed for a further round."""
    from frame_server.frames import given
    from frame_server.frames.models import FrameDrawing, FrameView
    from frame_server.web import create_app

    works = _works(service, 4)
    app = create_app(service.settings)
    svc = app.state.service
    with TestClient(app) as client:
        view = client.post("/api/frames", json={"name": "Korytarz", "upright": True}).json()
        frame_id = view["frame"]["id"]
        path = view["url"].removeprefix("http://127.0.0.1:8099")
        tinted = {
            "tint": {"a": 0.006, "b": 0.0, "warm": 0.5},
            "look": {"contrast": 0.3},
            "grade": {"lightness": -0.2, "shadows": 0.5},
            "manner": "glow",
        }
        client.patch(f"/api/frames/{frame_id}", json=tinted)
        svc.frames.draw(frame_id)
        first = client.get(path, headers=SAID)
        svc.frames.draw(frame_id)
        state = svc.frames.state(frame_id)
        showing, waited = state.current.item_id, state.ahead.item_id
        other = next(w.id for w in works if w.id not in (showing, waited))
        frame = FrameView.model_validate(client.get(f"/api/frames/{frame_id}").json()).frame

        # What the Mac asks: how each work is drawn, and its picture.
        fetched = []
        for item_id in (showing, other):
            at = f"/api/frames/{frame_id}/drawing/{item_id}"
            said = client.get(at)
            assert said.status_code == 200
            drawing = FrameDrawing.model_validate(said.json())
            assert drawing.canvas == (1200, 1600) and not drawing.flipped
            picture = client.get(f"{at}/original")
            assert picture.status_code == 200
            assert picture.content == svc.frames.original(svc.library.get(item_id)).read_bytes()
            fetched.append((picture.content, drawing))
        assert client.get(f"/api/frames/{frame_id}/drawing/nobody").status_code == 404
        assert client.get(f"/api/frames/nobody/drawing/{showing}").status_code == 404

        # Drawn there as the server draws a trial of the same.
        hows = ("mid:0,0/0.012,0/0.006,-0.012", "mid::-0.4,0.5,0")
        made = given.sheet(frame, fetched, hows)
        here = svc.frames.render(frame, svc.library.get(showing), hows, [svc.library.get(other)])
        assert np.array_equal(made.indices, here.indices)
        data = given.file(made, fetched[0][1])
        assert data == here.file(KIND, frame.flipped)
        # One work in one way: the work whole, as the frame kept that way.
        whole = given.sheet(frame, fetched[:1], ("mid:0.012,0:0,0.5,0",))
        kept = frame.model_copy(
            update={
                "manner": "mid",
                "tint": inked.Tint(a=0.012, b=0.0),
                "look": inked.InkLook(contrast=0.5),
                # A field's own look is the whole of it, the found one too.
                "grade": inked.InkLook(),
            }
        )
        assert np.array_equal(
            whole.indices, svc.frames.render(kept, svc.library.get(showing)).indices
        )

        # Handed over: it waits as a trial does, what waited keeps its turn.
        give = f"/api/frames/{frame_id}/given"
        assert client.post(give, content=b"BM nothing").status_code == 422
        assert client.post(give, content=data[:-4]).status_code == 422
        lying = bytearray(data)
        lying[-1] = 0x44  # a code that is no ink
        assert client.post(give, content=bytes(lying)).status_code == 422
        across = bmp.encode(np.zeros((1200, 1600), dtype=np.uint8), PALETTE)
        assert client.post(give, content=across).status_code == 422
        assert client.post("/api/frames/nobody/given", content=data).status_code == 404
        assert svc.frames.state(frame_id).ahead.what == "work"
        after = client.post(give, content=data)
        assert after.status_code == 200
        assert after.json()["waiting_what"] == "trial" and after.json()["waiting"] is None
        state = svc.frames.state(frame_id)
        assert state.ahead.given and state.ahead.now and state.before_chart == showing
        assert state.queue[0] == waited
        assert not svc.frames.draw(frame_id) or svc.frames.state(frame_id).ahead.given
        seen = client.get(f"/api/frames/{frame_id}/picture?which=next&width=300")
        assert Image.open(io.BytesIO(seen.content)).size == (300, 400)

        # The frame takes it as it came at its button, and keeps it.
        pressed = SAID | {"x-openpaper-wakeup": "button", "If-None-Match": first.headers["etag"]}
        sheet = client.get(path, headers=pressed)
        assert sheet.status_code == 200 and sheet.content == data
        state = svc.frames.state(frame_id)
        assert state.current.what == "trial" and state.current.given
        svc.frames.draw(frame_id)
        assert svc.frames.state(frame_id).ahead.item_id in {w.id for w in works}
        # A further sheet in its place: the button is for that one.
        again = given.file(given.sheet(frame, fetched, ("mid", "fine")), fetched[0][1])
        assert client.post(give, content=again).status_code == 200
        pressed["If-None-Match"] = sheet.headers["etag"]
        second = client.get(path, headers=pressed)
        assert second.status_code == 200 and second.content == again
        # A change of the frame's look draws nothing of a sheet again.
        client.patch(f"/api/frames/{frame_id}", json={"tint": {"a": 0.012, "b": 0.0}})
        svc.frames.draw(frame_id)
        state = svc.frames.state(frame_id)
        assert state.current.given and state.trial is None
        # Its button once he has looked: the work is back.
        later = datetime.now(UTC) + timedelta(minutes=5)  # another wake of the frame's
        has = second.headers["etag"].strip('"')
        soon = _asks(svc, svc.frames.get(frame_id), later, etag=has, wakeup="button")
        assert soon.status == 304 and soon.sleep <= 120
        svc.frames.draw(frame_id)
        state = svc.frames.state(frame_id)
        assert state.ahead.item_id == showing and state.ahead.now

        # The script his Mac runs does the same over the API.
        import contextlib
        import importlib.util
        from pathlib import Path

        at = Path(__file__).parent.parent / "scripts" / "frame_sheet.py"
        found = importlib.util.spec_from_file_location("frame_sheet", at)
        script = importlib.util.module_from_spec(found)
        found.loader.exec_module(script)
        script.httpx = type("Borrowed", (), {"Client": lambda **_: contextlib.nullcontext(client)})
        out = service.settings.data_dir / "sheet"
        token = service.settings.data_dir / "token"
        token.write_text("secret\n")
        said = ["http://nas", "Korytarz", "mid", "fine", "--token-file", str(token)]
        said += ["--work", showing, "--work", other, "--out", str(out)]
        assert script.main(said) == 0
        assert not svc.frames.state(frame_id).ahead.given  # nothing sent unasked
        assert (out / "sheet.bmp").read_bytes() != again  # the frame's tint is another now
        assert Image.open(out / "seen.jpg").size == Image.open(out / "own.jpg").size == (1200, 1600)
        assert script.main([*said, "--send"]) == 0
        state = svc.frames.state(frame_id)
        assert state.ahead.given and state.ahead.now
        assert svc.frames.file(frame_id, "next").read_bytes() == (out / "sheet.bmp").read_bytes()
        assert script.main(["http://nas", "Nobody", "mid", "--token-file", str(token)]) == 2

        # A series of sheets goes one by one, each once the frame took
        # the one before it: his button on a sheet brings the next.
        import json

        at = Path(__file__).parent.parent / "scripts" / "frame_series.py"
        found = importlib.util.spec_from_file_location("frame_series", at)
        series = importlib.util.module_from_spec(found)
        found.loader.exec_module(series)
        series.httpx = type(
            "Borrowed",
            (),
            {"Client": lambda **_: contextlib.nullcontext(client), "HTTPError": OSError},
        )
        slides = service.settings.data_dir / "slides.json"
        rows = [{"work": showing}, {"work": showing, "part": [0.5, 0.4, 2]}]
        slides.write_text(
            json.dumps(
                [
                    {"rows": rows, "ways": ["mid", "fine"]},
                    {
                        "rows": [{"pattern": "lights"}, {"pattern": "greys"}],
                        "ways": ["mid", "glow"],
                    },
                    # What he chose in the end, a work whole in it.
                    {"rows": [{"work": showing}], "ways": ["tuned:0,0/0,0/0.01,0/0.4"]},
                ]
            )
        )
        took: list[bytes] = []
        woke = [later]

        def pressed_again(_seconds: float) -> None:
            state = svc.frames.state(frame_id)
            if state.ahead is None or not state.ahead.given:
                return  # he presses only for a sheet that waits
            woke[0] += timedelta(minutes=3)
            has = state.current.etag
            _asks(svc, svc.frames.get(frame_id), woke[0], etag=has, wakeup="button")
            took.append(svc.frames.file(frame_id, "current").read_bytes())

        series.time = type(
            "Clock", (), {"sleep": staticmethod(pressed_again), "monotonic": lambda: 0.0}
        )
        out = service.settings.data_dir / "series"
        said = ["http://nas", "Korytarz", str(slides), "--token-file", str(token)]
        said += ["--out", str(out)]
        before = svc.frames.file(frame_id, "next").read_bytes()
        assert series.main(said) == 0
        assert svc.frames.file(frame_id, "next").read_bytes() == before  # nothing sent unasked
        first_sheet = (out / "01" / "sheet.bmp").read_bytes()
        second_sheet = (out / "02" / "sheet.bmp").read_bytes()
        assert first_sheet != second_sheet
        assert Image.open(out / "02" / "own.jpg").size == (1200, 1600)
        # Each has its number in the series in its top right corner.
        corner = np.asarray(Image.open(out / "02" / "own.jpg").convert("L"))[:60, -110:]
        assert (corner < 80).mean() > 0.03 and (corner > 200).mean() > 0.5
        assert series.main([*said, "--send"]) == 0
        whole_sheet = (out / "03" / "sheet.bmp").read_bytes()
        assert whole_sheet not in (first_sheet, second_sheet)
        assert took == [first_sheet, second_sheet, whole_sheet]
        assert svc.frames.state(frame_id).current.given


def test_the_main_frames_api_is_as_before_with_a_further_frame(service) -> None:
    """An older app knows nothing of further frames: what it asks is the
    main frame's, as it was."""
    from frame_server.web import create_app

    _works(service)
    app = create_app(service.settings)
    with TestClient(app) as client:
        settings = client.get("/api/settings").json()
        player = client.get("/api/player").json()
        client.post("/api/frames", json={"name": "Kuchnia", "upright": True})
        assert client.get("/api/settings").json() == settings
        after = client.get("/api/player").json()
        for key in ("playlist", "current", "upcoming", "queued", "next_change_at", "hold"):
            assert after[key] == player[key]
        assert client.get("/panel/content.json").status_code == 200


def test_the_test_pattern_is_the_chart_and_ramps_drawn_whole() -> None:
    """A look is judged on the colour chart's patches and on ramps, drawn
    as a work is: the sheet script puts the pattern first."""
    from frame_server.frames import given, pattern
    from frame_server.frames.models import FrameDrawing
    from frame_server.imaging.colorchecker import REFERENCE

    seen = np.asarray(pattern.picture((600, 800)))
    assert seen.shape == (800, 600, 3)
    top = round(800 * pattern.PATCHES)
    for k in (0, 6, 14, 18, 23):  # each patch its colour, in the chart's own order
        row, col = divmod(k, 6)
        at = seen[top * row // 4 + top // 8, 100 * col + 50]
        assert tuple(at) == tuple(REFERENCE[k].astype(np.uint8))
    ramps = seen[top + 4 : top + round(800 * pattern.RAMPED) - 4]
    assert (ramps[:, 0] == 0).any() and (ramps[:, -1] == 255).any()
    assert tuple(ramps[4, 300]) == pattern.RAMPS[0]
    assert Image.open(io.BytesIO(pattern.png((60, 80)))).size == (60, 80)
    # The lightest tones alone, and greys alone, for a series' sheets.
    pale = np.asarray(pattern.lights((320, 480)))
    assert tuple(pale[30, 20]) == (255, 255, 255)  # a row begins with no colour
    assert pale[30, 300].max() < 250 and pale[30, 20:300].min() >= pale[30, 300].min()
    grey = np.asarray(pattern.greys((330, 400)))
    assert tuple(grey[10, 10]) == (0, 0, 0) and tuple(grey[10, 325]) == (255, 255, 255)
    assert (grey[..., 0] == grey[..., 1]).all() and (grey[..., 1] == grey[..., 2]).all()
    assert Image.open(io.BytesIO(pattern.png((60, 80), "greys"))).size == (60, 80)
    cut = _filling()
    cut.layout.margin = 0.1
    cut.caption = "A work's own"
    drawing = FrameDrawing(
        kind=KIND.id, canvas=(600, 800), flipped=False, palette=HIS.to_json(), settings=cut
    )
    whole = given.whole(drawing).settings
    assert (whole.layout.margin, whole.caption, whole.layout.fit) == (0.0, None, Fit.FILL)
    assert drawing.settings.caption == "A work's own"


# -- where a work that fills a frame is cut about ------------------------------


def _filled(service, upright: bool = True) -> ExtraFrame:
    frame = service.frames.add(NewFrame(name="Kuchnia", upright=upright))
    service.frames.update(frame.id, FrameUpdate(art=Show(fit="fill")))
    return service.frames.get(frame.id)


def test_a_work_is_cut_about_what_the_phone_found_in_it(service) -> None:
    work = _halves(service)
    frames = service.frames
    frame = _filled(service)
    frames.add(NewFrame(name="Salon"))  # in a passe-partout: nothing to look for
    frames.draw(frame.id)
    (wanted,) = frames.wanted()
    assert wanted.item_id == work.id and wanted.shapes == {"3x4": 0.75}

    # Which side it is cut to is the phone's to say.
    for x, red in ((0.05, True), (0.95, False)):
        frames.aim([Found(item_id=work.id, picture=wanted.picture, points={"3x4": (x, 0.5)})])
        assert _left_is_red(frames.framed(frame, work)) == red
        assert _left_is_red(frames.tile(frame, work, 200)) == red
    plan, _, _ = frames.framing(frame, work)
    # The middle of the part shown, not the point beside the edge.
    assert plan.windows[0].crop.x == pytest.approx(1 - 0.75 * 600 / 800 / 2)
    assert frames.wanted() == [] and frames.wanted(work.id) == []

    # His own cut goes before it, and is back to it when given up.
    work = frames.cut(frame, work, Crop(x=0.1, y=0.5, zoom=1.0))
    assert _left_is_red(frames.framed(frame, work))
    work = frames.cut(frame, work, None)
    assert not _left_is_red(frames.framed(frame, work))

    # Another picture of the work: what was found on the old one is not gone by.
    service.library.update(work.id, picture_stamp="another")
    (again,) = frames.wanted()
    assert again.picture != wanted.picture
    frames.aim([Found(item_id=work.id, picture=wanted.picture, points={"3x4": (0.1, 0.5)})])
    assert len(frames.wanted()) == 1


def test_what_waits_is_drawn_again_about_its_subject_and_what_is_shown_stays(service) -> None:
    work = _halves(service)
    frames = service.frames
    frame = _filled(service)
    frames.draw(frame.id)
    (wanted,) = frames.wanted()

    def found(x: float) -> list[str]:
        return frames.aim(
            [Found(item_id=work.id, picture=wanted.picture, points={"3x4": (x, 0.5)})]
        )

    found(0.05)
    frames.show(frame.id, work.id)
    frames.draw(frame.id)
    assert _left_is_red(frames.picture(frame.id, "next", inks=False))
    assert found(0.06) == []  # the same cut
    assert found(0.95) == [frame.id]
    frames.draw(frame.id)
    assert frames.state(frame.id).ahead.now
    assert not _left_is_red(frames.picture(frame.id, "next", inks=False))
    _asks(service, frame, NOON)
    shown = frames.state(frame.id).current
    assert shown.item_id == work.id
    assert found(0.05) == [] and frames.state(frame.id).current == shown


def test_the_tiles_of_a_frames_line_are_as_it_shows_them(service) -> None:
    from frame_server.web import create_app

    _halves(service)
    app = create_app(service.settings)
    svc = app.state.service
    with TestClient(app) as client:
        frame_id = client.post("/api/frames", json={"name": "Kuchnia", "upright": True}).json()[
            "frame"
        ]["id"]
        svc.frames.draw(frame_id)
        view = client.get(f"/api/frames/{frame_id}").json()
        work_id = view["upcoming"][0]["id"]
        stamp = view["tiles"][work_id]
        base = f"/api/frames/{frame_id}/tile/{work_id}"

        def corner() -> tuple[int, ...]:
            tile = Image.open(io.BytesIO(client.get(base, params={"width": 240}).content))
            assert tile.size == (240, 320)
            return tile.getpixel((120, 5))

        assert min(corner()) > 230  # the passe-partout
        view = client.patch(f"/api/frames/{frame_id}", json={"art": {"fit": "fill"}}).json()
        svc.frames.draw(frame_id)
        view = client.get(f"/api/frames/{frame_id}").json()
        filled = view["tiles"][work_id]
        assert filled != stamp
        assert min(corner()) < 120  # the work itself, to the edge

        (wanted,) = client.get("/api/frames/aims").json()
        body = [{"item_id": work_id, "picture": wanted["picture"], "points": {"3x4": [0.05, 0.5]}}]
        assert client.post("/api/frames/aims", json=body).status_code == 204
        assert client.get("/api/frames/aims").json() == []
        assert client.get(f"/api/frames/{frame_id}").json()["tiles"][work_id] != filled
        assert _left_is_red(client.get(base).content)
        body[0]["points"]["3x4"] = [1.5, 0.5]
        assert client.post("/api/frames/aims", json=body).status_code == 422
        assert client.get("/api/frames/nobody/tile/" + work_id).status_code == 404


def _in_line(service, count: int = 6):
    """A frame that shows a work, its next one drawn, and the line of it."""
    _works(service, count)
    frames = service.frames
    frame = frames.add(NewFrame(name="Kuchnia"))
    frames.draw(frame.id)
    _asks(service, frame, NOON)
    frames.draw(frame.id)
    return frame, [i.id for i in frames.view(frame, NOON).upcoming]


def test_a_frames_line_is_put_in_order_with_a_finger(service) -> None:
    frame, line = _in_line(service)
    frames = service.frames
    drawn = frames.state(frame.id).ahead.etag

    def now() -> list[str]:
        frames.draw(frame.id)
        return [i.id for i in frames.view(frame, NOON).upcoming]

    # The next one stays first: its picture is not drawn again, the rest is
    # the rotation still.
    moved = [line[0], line[2], line[1], *line[3:]]
    assert frames.arrange(frame.id, moved)
    assert now() == moved and frames.state(frame.id).ahead.etag == drawn
    assert frames.view(frame, NOON).queued == []

    # Another put before it: that one is drawn, as a pick, and nothing is lost.
    first = [moved[3], *moved[:3], *moved[4:]]
    assert frames.arrange(frame.id, first)
    assert now() == first
    view = frames.view(frame, NOON)
    assert frames.state(frame.id).ahead.item_id == first[0] and view.queued == [first[0]]

    # A work of the rotation put before a pick goes with the picks.
    again = [first[2], first[0], first[1], *first[3:]]
    assert frames.arrange(frame.id, again)
    assert now() == again
    assert set(frames.view(frame, NOON).queued) == set(again[:2])

    # Works the app does not name follow; what is not in the line is passed over.
    frames.arrange(frame.id, [again[1], "nobody:1"])
    assert now() == [again[1], again[0], *again[2:]]
    assert not frames.arrange("nobody", again)


def test_next_on_a_frame_goes_before_earlier_picks(service) -> None:
    frame, line = _in_line(service)
    frames = service.frames
    for pick in (line[3], line[2], line[0]):
        frames.show(frame.id, pick, now=False)
        frames.draw(frame.id)
    view = frames.view(frame, NOON)
    assert [i.id for i in view.upcoming] == [line[0], line[2], line[3], line[1], *line[4:]]
    assert set(view.queued) == {line[0], line[2], line[3]}
    assert view.waiting is None  # at the frame's change, not at its next wake


def test_a_work_taken_out_of_a_frames_line_stays_out_for_the_round(service) -> None:
    frame, line = _in_line(service)
    frames = service.frames
    for out in (line[0], line[2]):  # the one drawn, and one further on
        assert frames.unqueue(frame.id, out)
        frames.draw(frame.id)
    left = [line[1], *line[3:]]
    assert [i.id for i in frames.view(frame, NOON).upcoming] == left
    # Once none is left the rotation is drawn anew, and they are in it again.
    for out in left:
        frames.unqueue(frame.id, out)
        frames.draw(frame.id)
    assert {i.id for i in frames.view(frame, NOON).upcoming} == set(line)
    assert frames.state(frame.id).passed == []


def test_a_work_has_its_own_way_on_one_frame(service) -> None:
    work = _halves(service)
    frames = service.frames
    frame = frames.add(NewFrame(name="Kuchnia", upright=True))
    other = frames.add(NewFrame(name="Salon", upright=True))
    frames.draw(frame.id)
    stamp, beside = frames.tile_stamp(frame, work), frames.tile_stamp(other, work)
    was = frames.state(frame.id).ahead.etag

    def corner(which: ExtraFrame) -> int:
        tile = Image.open(io.BytesIO(frames.tile(which, work, 240)))
        return min(tile.getpixel((120, 5)))

    assert corner(frame) > 230  # the passe-partout
    assert frames.set_fit(frame.id, work.id, "fill")
    frames.draw(frame.id)
    assert corner(frame) < 120 and corner(other) > 230
    assert frames.state(frame.id).ahead.etag != was
    assert frames.tile_stamp(frame, work) != stamp
    assert frames.tile_stamp(other, work) == beside
    assert frames.view(frame, NOON).fits == {work.id: "fill"}
    assert frames.set_fit(frame.id, work.id, None)
    assert corner(frame) > 230 and frames.view(frame, NOON).fits == {}


def test_the_app_goes_back_through_what_a_frame_showed(service) -> None:
    frame, _ = _in_line(service)
    frames = service.frames
    shown = [frames.state(frame.id).current.item_id]
    for day in (1, 2):
        frames.skip(frame.id)
        frames.draw(frame.id)
        _asks(service, frame, NOON + timedelta(days=day))
        frames.draw(frame.id)
        shown.append(frames.state(frame.id).current.item_id)
    view = frames.view(frame, NOON)
    assert [i.id for i in view.history] == [shown[1], shown[0]]
    assert set(view.history_at) == set(shown[:2])
    assert set(shown[:2]) <= set(view.tiles)


def test_a_frames_line_over_http(service) -> None:
    from frame_server.web import create_app

    _works(service, 5)
    app = create_app(service.settings)
    frames = app.state.service.frames
    with TestClient(app) as client:
        made = client.post("/api/frames", json={"name": "Kuchnia"}).json()
        base = f"/api/frames/{made['frame']['id']}"
        frames.draw(made["frame"]["id"])
        line = [i["id"] for i in client.get(base).json()["upcoming"]]
        turned = [line[0], *reversed(line[1:])]
        view = client.put(f"{base}/queue", json={"item_ids": turned}).json()
        assert [i["id"] for i in view["upcoming"]] == turned
        view = client.put(f"{base}/fit", json={"item_id": turned[1], "fit": "fill"}).json()
        assert view["fits"] == {turned[1]: "fill"}
        view = client.put(f"{base}/fit", json={"item_id": turned[1], "fit": None}).json()
        assert view["fits"] == {}
        assert client.put(f"{base}/fit", json={"item_id": turned[1], "fit": "x"}).status_code == 422
        assert client.put(f"{base}/fit", json={"item_id": "no:1", "fit": "fit"}).status_code == 404
        nobody = client.put("/api/frames/nobody/queue", json={"item_ids": turned})
        assert nobody.status_code == 404


def test_a_line_moved_while_its_next_work_is_drawn_loses_nothing(service, monkeypatch) -> None:
    frame, line = _in_line(service)
    frames = service.frames
    frames.arrange(frame.id, [line[1], line[0], *line[2:]])  # line[1] to be drawn
    seen: list[list[str]] = []
    render = frames.render

    def moved(*given, **named):
        if not seen:
            seen.append([i.id for i in frames.view(frame, NOON).upcoming])
            frames.arrange(frame.id, [line[2], line[1], line[0], *line[3:]])
        elif len(seen) == 1:
            seen.append([i.id for i in frames.view(frame, NOON).upcoming])
            frames.unqueue(frame.id, line[2])
        return render(*given, **named)

    monkeypatch.setattr(frames, "render", moved)
    assert frames.draw(frame.id)
    # The one being drawn stands in the line all the while.
    assert seen == [[line[1], line[0], *line[2:]], [line[2], line[1], line[0], *line[3:]]]
    assert [i.id for i in frames.view(frame, NOON).upcoming] == [line[1], line[0], *line[3:]]


def test_a_line_moved_leaves_what_was_sent_at_once(service) -> None:
    frame, line = _in_line(service)
    frames = service.frames
    frames.show(frame.id, line[4])
    frames.draw(frame.id)
    left = [i.id for i in frames.view(frame, NOON).upcoming]
    frames.arrange(frame.id, [left[1], left[0], *left[2:]])
    view = frames.view(frame, NOON)
    assert view.waiting.id == line[4]
    assert [i.id for i in view.upcoming] == [left[1], left[0], *left[2:]]


# -- "Opis": the whole work and its text (Mateusz 2026-12-26) ------------------


SAID_OF_IT = TextBlock(
    title="Sypialnia w Arles",
    meta=["Vincent van Gogh", "Holender · 1889 · olej na płótnie"],
    body="Pochyłe ściany i mocne barwy miały dawać spokój. " * 9,
    scale=1.4,
    meta_lines=2,
)


@pytest.mark.parametrize("canvas", [(1200, 1600), (1600, 1200)])
@pytest.mark.parametrize(
    "ratio", [0.2, 0.33, 0.46, 0.68, 0.75, 0.8, 1.0, 1.2, 1.33, 1.5, 1.85, 3.5]
)
@pytest.mark.parametrize("said", [SAID_OF_IT, TextBlock(title="Bez tytułu", scale=1.4)])
def test_a_small_frames_description_is_the_whole_work_and_its_text(canvas, ratio, said) -> None:
    img = Image.new("RGB", (round(800 * ratio), 800))
    layout = LayoutSettings(fit=Fit.DESCRIPTION, close_ups=False)
    plan = plan_for(img, layout, caption=False, text=said, canvas=canvas)
    assert plan.fit == Fit.DESCRIPTION
    (window,) = plan.windows  # no close-ups
    assert window.role == "picture"
    x, y, w, h = window.rect
    assert x >= 0 and y >= 0 and x + w <= canvas[0] and y + h <= canvas[1]
    # As large as it goes, never made smaller for its text (Mateusz
    # 2026-12-26: "większe dzieło, nawet gdyby zostać miał sam tytuł i autor").
    assert w == canvas[0] or h == canvas[1]
    x0, y0, x1, y1 = window.box
    seen = (x1 - x0) * (y1 - y0) / (img.width * img.height)
    if abs(ratio / (canvas[0] / canvas[1]) - 1) < 0.15:
        assert seen > 0.9  # of the frame's own shape: cut slightly at most
    else:
        assert seen == pytest.approx(1)  # all of it
        assert w / h == pytest.approx(ratio, rel=0.02)
    assert plan.texts or plan.card_at
    if plan.card_at:
        assert (w, h) == canvas
    for text in plan.texts:
        tx, ty, tw, th = text.rect
        assert tx >= 40 and ty >= 40 and tx + tw <= canvas[0] - 40 and ty + th <= canvas[1]
        assert not text.turned or tw < 0.42 * min(canvas)
        assert tx >= x + w or ty >= y + h  # never over the work


def test_a_self_portrait_fills_a_small_frame_with_its_title_and_author() -> None:
    img = Image.new("RGB", (706, 900))
    layout = LayoutSettings(fit=Fit.DESCRIPTION, close_ups=False)
    plan = plan_for(img, layout, caption=False, text=SAID_OF_IT, canvas=(1200, 1600))
    assert plan.windows[0].rect == (0, 0, 1200, 1600)
    # On its card in the small frame's larger letters.
    small, large = (card_masks(plan.canvas, plan.card_at, "A · B", k)[0].sum() for k in (1, 1.4))
    assert large > 1.7 * small


def test_the_main_frames_description_keeps_its_close_ups() -> None:
    img = Image.new("RGB", (400, 800), (120, 90, 60))
    layout = LayoutSettings(fit=Fit.DESCRIPTION)
    plan = plan_for(img, layout, caption=False, text=SAID_OF_IT, canvas=(2560, 1440))
    assert [w.role for w in plan.windows].count("detail") >= 1


def test_a_work_with_its_description_on_a_further_frame(service) -> None:
    from frame_server.web import create_app

    work = _halves(service)
    app = create_app(service.settings)
    library, frames = app.state.service.library, app.state.service.frames
    with TestClient(app) as client:
        made = client.post("/api/frames", json={"name": "Kuchnia", "upright": True}).json()
        frame_id = made["frame"]["id"]
        assert made["modes"] == ["fit", "fill", "description"]
        frame = frames.get(frame_id)
        plain = frames.tile_stamp(frame, work)
        base = f"/api/frames/{frame_id}"

        # For all works, and for one alone.
        assert client.patch(base, json={"art": {"fit": "description"}}).status_code == 200
        frame = frames.get(frame_id)
        settings = frames.settings_for(frame, work, (800, 600))
        assert settings.layout.fit == Fit.DESCRIPTION and not settings.layout.close_ups
        assert settings.text is not None and settings.text.title == work.title
        assert settings.caption is None
        stamp = frames.tile_stamp(frame, work)
        assert stamp != plain
        client.patch(base, json={"art": {"fit": "fit"}})
        answer = client.put(f"{base}/fit", json={"item_id": work.id, "fit": "description"})
        assert answer.status_code == 200
        frame = frames.get(frame_id)
        assert frames.settings_for(frame, work, (800, 600)).text is not None

        # The crop screen has one window, the work's.
        view = client.get(f"{base}/framing/{work.id}").json()
        assert view["fit"] == "description"
        (window,) = view["windows"]
        assert window["role"] == "picture" and not window["custom"]
        cut = {"crops": [{"x": 0.2, "y": 0.5, "zoom": 1.5}]}
        view = client.put(f"{base}/framing/{work.id}", json=cut).json()
        assert view["windows"][0]["custom"]
        work = library.get(work.id)
        assert work.framing["3x4"].picture is not None and work.framing["3x4"].fill is None

        # Its text is in the stamp of its tile: another text, another tile.
        stamp = frames.tile_stamp(frame, work)
        work = library.update(work.id, title="Another title")
        assert frames.tile_stamp(frame, work) != stamp

    # Drawn, its letters are the black ink alone on bare paper.
    plan, _, _ = frames.framing(frame, work)
    x, y, w, h = plan.texts[0].rect
    inks = np.unique(frames.render(frame, work).indices[y : y + h, x : x + w])
    assert set(inks) == {PALETTE.index("black"), PALETTE.index("white")}


def test_the_look_of_a_frame_is_kept_and_nothing_is_drawn_for_it(service) -> None:
    """ "Wygląd ramki" (Mateusz 2026-12-27) is the app's drawing of the
    frame: kept here for every phone, its pictures left as they are."""
    from fastapi.testclient import TestClient

    from frame_server.web import create_app

    app = create_app(service.settings)
    svc = app.state.service
    frame = svc.frames.add(NewFrame(name="Kuchnia"))
    assert frame.moulding == ""
    version = svc.frames.state(frame.id).version
    with TestClient(app) as client:
        url = f"/api/frames/{frame.id}"
        assert client.patch(url, json={"moulding": "wood"}).json()["frame"]["moulding"] == "wood"
        assert client.patch(url, json={"moulding": "gold"}).status_code == 422
        assert client.get(url).json()["frame"]["moulding"] == "wood"
        assert svc.frames.state(frame.id).version == version

        settings = client.get("/api/settings").json()
        assert settings["moulding"] == "white"
        settings["moulding"] = "black"
        assert client.put("/api/settings", json=settings).json()["moulding"] == "black"
        # An app that knows nothing of it sends the rest and leaves it.
        del settings["moulding"]
        assert client.put("/api/settings", json=settings).json()["moulding"] == "black"
