from __future__ import annotations

import json

import numpy as np
import pytest
from conftest import jpeg_bytes
from fastapi.testclient import TestClient
from PIL import Image

from frame_server.imaging import PRESETS
from frame_server.imaging.color import linear_to_oklab
from frame_server.imaging.interest import InterestMap, detect_faces
from frame_server.imaging.layout import (
    DESCRIPTION_MARGIN,
    WHOLE,
    Crop,
    Fit,
    Orientation,
    crop_box,
    detail_zoom,
    mm,
    plan_layout,
    resolve_fit,
    whole,
)
from frame_server.imaging.mat import crease_dots, picture_tint
from frame_server.imaging.palette import SPECTRA6
from frame_server.imaging.pipeline import render
from frame_server.imaging.text import TextBlock, text_block_mask
from frame_server.library import ItemKind

CANVAS = (2560, 1440)


@pytest.mark.parametrize(
    ("size", "fit", "expected"),
    [
        ((1600, 900), Fit.AUTO, Fit.FILL),  # 16:9 on 16:9
        ((1200, 900), Fit.AUTO, Fit.FIT),  # 4:3: little room beside it
        ((800, 1200), Fit.AUTO, Fit.DESCRIPTION),  # portrait on a landscape frame
        ((1600, 900), Fit.DESCRIPTION, Fit.DESCRIPTION),  # chosen modes always apply
    ],
)
def test_auto_picks_fill_fit_or_description(size, fit, expected) -> None:
    assert resolve_fit(size, CANVAS, fit) == expected


def test_retired_details_mode_becomes_description() -> None:
    from frame_server.library.models import Framing
    from frame_server.schedule import FrameSettings

    settings = FrameSettings.model_validate({"art": {"fit": "details"}})
    assert settings.art.fit == Fit.DESCRIPTION
    wide, close = {"x": 0.2, "zoom": 1.5}, {"x": 0.7, "zoom": 2.5}
    framing = Framing.model_validate({"details": [wide, close]})
    assert framing.detail == Crop(**close)  # the closer one
    kept = Framing.model_validate({"details": [wide, close], "detail": wide})
    assert kept.detail == Crop(**wide)


def test_crop_box_zoom_and_clamping() -> None:
    # Cover crop of a 16:9 window on a 1000×1000 picture, then 2× closer.
    assert crop_box((1000, 1000), 16 / 9, Crop()) == pytest.approx((0, 218.75, 1000, 781.25))
    x0, _, x1, y1 = crop_box((1000, 1000), 16 / 9, Crop(x=0.0, y=1.0, zoom=2))
    assert (x0, y1) == (0, 1000) and x1 == pytest.approx(500)


U = round(1440 * DESCRIPTION_MARGIN)  # the fixed margin round text and close-ups


def _within(rect, canvas) -> bool:
    x, y, w, h = rect
    return x >= U and y >= U and x + w <= canvas[0] - U and y + h <= canvas[1] - U


@pytest.mark.parametrize(
    ("size", "layout"),
    [
        ((3550, 1000), "below"),  # a folding screen: text and three close-ups below
        ((1290, 1000), "beside"),  # a street a little wider than square: a strip at its right
        ((1000, 1000), "centred"),  # square: close-ups | the work | the text
        ((530, 1000), "centred"),
        ((330, 1000), "narrow"),  # a scroll: a close-up each side, the text below the right one
    ],
)
def test_description_shows_the_whole_work_edge_to_edge(size, layout) -> None:
    """Mateusz 2026-12-17: the whole work as large as the frame allows,
    no passe-partout round it; the margin is round the text and close-ups."""
    plan = plan_layout(size, CANVAS, Fit.DESCRIPTION, margin=0.2, text_height=lambda w: 400)
    assert plan.fit == Fit.DESCRIPTION
    main, *close_ups = plan.windows
    x, y, w, h = main.rect
    assert main.crop == WHOLE and main.box == pytest.approx(whole(size))
    assert (y, h) == (0, 1440) if layout != "below" else (x, w) == (0, 2560)
    assert abs(w / h - size[0] / size[1]) < 0.01
    assert close_ups and all(c.role == "detail" for c in close_ups)
    assert all(min(c.rect[2:]) >= 300 for c in close_ups)
    for rect in [c.rect for c in close_ups] + [t.rect for t in plan.texts]:
        assert _within(rect, CANVAS)
    if layout == "below":
        assert len(close_ups) == 3 and plan.texts[0].rect[2] == 620
        assert all(c.rect[3] == 1440 - h - 2 * U for c in close_ups)  # the strip's height
    elif layout == "beside":
        assert x == 0 and len(close_ups) == 2
        text = plan.texts[0].rect
        assert text[1] > close_ups[1].rect[1] and text[1] + text[3] == 1440 - U  # at the foot
    elif layout == "centred":
        assert x == (2560 - w) // 2
        assert all(c.rect[0] + c.rect[2] < x for c in close_ups)  # at its left
        assert plan.texts[0].rect[0] > x + w  # the text at its right
    else:
        left, right = close_ups
        assert left.rect[0] + left.rect[2] < x < x + w < right.rect[0]
        assert plan.texts[0].rect[1] > right.rect[1] + right.rect[3]


def test_description_on_the_portrait_frame_puts_close_ups_side_by_side() -> None:
    """A wide work on the portrait frame: two close-ups under it, the text
    under them, the group centred in the strip (Mateusz 2026-12-18, "A")."""
    canvas = (1440, 2560)
    plan = plan_layout((2000, 1000), canvas, Fit.DESCRIPTION, text_height=lambda w: 300)
    main, left, right = plan.windows
    (text,) = plan.texts
    assert main.rect == (0, 0, 1440, 720)
    assert left.rect[1] == right.rect[1] and left.rect[0] + left.rect[2] < right.rect[0]
    assert text.rect[1] > left.rect[1] + left.rect[3] and text.rect[2] == 1440 - 2 * U
    above, below = left.rect[1] - 720, 2560 - (text.rect[1] + text.rect[3])
    assert abs(above - below) <= 1  # centred


def test_description_turns_text_in_a_narrow_column() -> None:
    # Square: the columns beside it are under 480 px, so the text is turned.
    plan = plan_layout((1000, 1000), CANVAS, Fit.DESCRIPTION, text_height=lambda w: 400)
    (text,) = plan.texts
    assert text.turned and not text.brief and text.rect[2] < 480
    # A poppy field (1.54): only a strip beside it, the whole text turned in it.
    plan = plan_layout((1540, 1000), CANVAS, Fit.DESCRIPTION, text_height=lambda w: 400)
    assert len(plan.windows) == 1 and plan.texts[0].turned


@pytest.mark.parametrize(
    ("size", "canvas", "kind"),
    [
        ((1690, 1000), CANVAS, "strip"),  # Monet's haystacks: cut 3.8 % for a turned caption
        ((2000, 1000), CANVAS, "strip"),  # Heade's harbour: cut 4 % for a caption below
        ((530, 1000), (1440, 2560), "card"),  # Sargent on the portrait frame: fills it
    ],
)
def test_description_of_nearly_the_frames_shape(size, canvas, kind) -> None:
    plan = plan_layout(size, canvas, Fit.DESCRIPTION, text_height=lambda w: 400)
    (main,) = plan.windows
    x0, y0, x1, y1 = main.box
    shown = (x1 - x0) * (y1 - y0) / (size[0] * size[1])
    assert 0.92 < shown < 1  # trimmed a little, never much
    if kind == "card":
        assert main.rect == (0, 0, *canvas) and plan.card_at is not None and not plan.texts
    else:
        (text,) = plan.texts
        assert text.brief and plan.card_at is None
        assert text.turned == (size[0] / size[1] < 16 / 9)


def test_description_caption_keeps_its_title_on_one_line() -> None:
    """Mateusz 2026-12-21: the title on one line, the author under it."""
    from frame_server.imaging.layout import Lettering
    from frame_server.imaging.text import lettering_mask

    block = TextBlock(
        title="Odpłynięcie dygnitarza z Middelburga",
        meta=["Adriaen Pietersz van de Venne", "1615 · olej na desce"],
    )
    for turned in (False, True):
        rect = (2392, 48, 120, 1344) if turned else (48, 1272, 2464, 120)
        mask = lettering_mask(CANVAS, Lettering(rect, turned=turned, brief=True), block)
        x, y, w, h = rect
        across = mask[y : y + h, x : x + w].any(axis=0 if turned else 1)
        runs = np.flatnonzero(np.diff(np.concatenate([[0], across.astype(int), [0]])))
        assert len(runs) // 2 == 2  # two lines: the title and the credit
        lead, trail = runs[0], len(across) - runs[-1]
        assert abs(lead - trail) <= 4  # in the middle of the strip


def test_description_has_no_margin_of_its_own() -> None:
    """The owner's passe-partout width does not change "Opis" (2026-12-17)."""
    at = [plan_layout((750, 1000), CANVAS, Fit.DESCRIPTION, margin=m) for m in (0, 0.05, 0.2)]
    assert at[0].windows == at[1].windows == at[2].windows
    assert at[0].texts == at[1].texts == at[2].texts


def test_description_keeps_the_owners_close_ups() -> None:
    first, second = Crop(x=0.2, y=0.3, zoom=2), Crop(x=0.8, y=0.7, zoom=2.5)
    size = (3550, 1000)  # three close-ups
    plan = plan_layout(size, CANVAS, Fit.DESCRIPTION, detail=first, more=[second])
    crops = [w.crop for w in plan.windows[1:]]
    assert crops[:2] == [first, second] and len(crops) == 3


def test_fit_crop_takes_any_shape() -> None:
    plain = plan_layout((800, 1200), CANVAS, Fit.FIT, margin=0.05)
    (window,) = plain.windows
    assert window.crop is not None and window.box == pytest.approx(whole((800, 1200)))
    square = plan_layout(
        (800, 1200), CANVAS, Fit.FIT, margin=0.05, fit_crop=Crop(y=0.3, zoom=1.5, aspect=1.0)
    )
    (window,) = square.windows
    _, _, w, h = window.rect
    assert w == h and h == 1440 - 2 * 72  # the square fills the height between the margins
    x0, y0, x1, y1 = window.box
    assert x1 - x0 == pytest.approx(800 / 1.5) and y1 - y0 == pytest.approx(800 / 1.5)
    assert (y0 + y1) / 2 == pytest.approx(0.3 * 1200)


def test_mat_window_shows_the_work_to_its_edges() -> None:
    """No enlargement behind the mat (until 1.145.165 2 % a side was hidden):
    the automatic cut takes a museum's frame away, the work's edges stay."""
    for fit in (Fit.FIT, Fit.DESCRIPTION):
        main = plan_layout((800, 1200), CANVAS, fit, margin=0.05).windows[0]
        assert main.box == pytest.approx((0, 0, 800, 1200)) and main.crop == WHOLE
    # A saved correction at the old default zoom (only moved, or reshaped)
    # is read at zoom 1; one enlarged by hand stays as it was.
    old = 1 / (1 - 2 * 0.02)
    moved = plan_layout((800, 1200), CANVAS, Fit.FIT, fit_crop=Crop(x=0.4, zoom=old))
    assert moved.windows[0].box == pytest.approx((0, 0, 800, 1200))
    square = plan_layout((800, 1200), CANVAS, Fit.FIT, fit_crop=Crop(zoom=old, aspect=1.0))
    assert square.windows[0].box == pytest.approx((0, 200, 800, 1000))
    shown = plan_layout(
        (800, 1200), CANVAS, Fit.DESCRIPTION, picture_crop=Crop(y=0.4, zoom=old)
    ).windows[0]
    assert shown.box == pytest.approx((0, 0, 800, 1200))
    hand = plan_layout((800, 1200), CANVAS, Fit.FIT, fit_crop=Crop(zoom=1.2)).windows[0]
    assert hand.box[2] - hand.box[0] == pytest.approx(800 / 1.2)


def test_picture_tint_follows_the_main_hue() -> None:
    white, black = np.ones(3, np.float32), np.zeros(3, np.float32)
    blue = np.zeros((100, 100, 3), np.float32)
    blue[:] = (0.1, 0.25, 0.7)
    blue[:20] = (0.6, 0.1, 0.05)  # a little red
    tint = picture_tint(blue, white, black)
    light, a, b = linear_to_oklab(tint)
    assert light > 0.85 and b < 0 and np.hypot(a, b) <= 0.025  # pale, blue, muted
    assert linear_to_oklab(picture_tint(blue * 0.02, white, black))[0] > 0.85  # light stays light
    light, a, b = linear_to_oklab(picture_tint(blue, white, black, dark=True))
    assert light < 0.4 and b < 0 and np.hypot(a, b) > 0.015  # deep, blue, muted
    grey = picture_tint(np.full((10, 10, 3), 0.4, np.float32), white, black)
    assert np.hypot(*linear_to_oklab(grey)[1:]) < 0.013  # nearly colourless: an off-white


def test_picture_mat_and_its_lettering() -> None:
    settings = PRESETS["painting"].model_copy(deep=True)
    settings.layout.fit = Fit.FIT
    settings.layout.mat = "picture_dark"
    settings.caption = "Someone — Something"
    dark = render(Image.new("RGB", (800, 1000), (30, 20, 15)), settings)
    plan = plan_layout((800, 1000), CANVAS, Fit.FIT, margin=0.05, caption=True)
    right, top, _ = plan.caption_at
    white = SPECTRA6.device_u8()[SPECTRA6.white_index()]
    text = dark.panel[top : top + 40, right - 300 : right]
    assert np.any(np.all(text == white, axis=-1))  # white letters on a deep mat
    x, y, w, h = plan.windows[0].rect
    core = dark.panel[y + h + 1 : y + h + 4, x + 20 : x + w - 20]
    assert np.all(core == white, axis=-1).mean() > 0.5  # a white core in the bevel


def test_description_layout() -> None:
    plan = plan_layout((800, 1200), CANVAS, Fit.DESCRIPTION, caption=True)
    main, close_up, *_ = plan.windows
    assert plan.fit == Fit.DESCRIPTION and (main.role, close_up.role) == ("picture", "detail")
    assert plan.caption_at is None  # the text says it all
    assert main.crop == WHOLE and main.box == pytest.approx(whole((800, 1200)))


def enlargement(plan) -> float:
    """How much larger the close-up shows the picture than the main window."""
    main, close_up, *_ = plan.windows
    scale = [w.rect[2] / (w.box[2] - w.box[0]) for w in (main, close_up)]
    return scale[1] / scale[0]


@pytest.mark.parametrize(
    ("size", "canvas"),
    [
        ((800, 1200), CANVAS),  # a small source: the pixels would allow little zoom
        ((8000, 12000), CANVAS),  # a large one
        ((1500, 600), (1440, 2560)),
        ((2400, 1500), (1440, 2560)),
    ],
)
def test_automatic_close_up_is_at_least_much_larger(size, canvas) -> None:
    plan = plan_layout(size, canvas, Fit.DESCRIPTION)
    assert enlargement(plan) >= 1.8 - 1e-6
    # Also when the picture itself is zoomed in its window.
    zoomed = plan_layout(size, canvas, Fit.DESCRIPTION, picture_crop=Crop(zoom=1.5))
    assert enlargement(zoomed) >= 1.8 - 1e-6
    # A close-up chosen by the user is kept as it is.
    mine = plan_layout(size, canvas, Fit.DESCRIPTION, detail=Crop(zoom=1.0))
    assert mine.windows[1].crop == Crop(zoom=1.0)


def test_detail_zoom_prefers_the_sources_pixels() -> None:
    # A large source and a small picture: as close as DETAIL_ZOOM, beyond 1.8×.
    assert detail_zoom((8000, 8000), 1.0, 800, 0.05) == pytest.approx(3.0)
    # The picture shown large: 1.8× it, even past the pixels' limit.
    assert detail_zoom((1000, 1000), 1.0, 800, 1.0) == pytest.approx(1.8 * 1000 / 800)


def test_description_picture_can_be_cropped() -> None:
    crop = Crop(x=0.3, y=0.4, zoom=2.0)
    plan = plan_layout((800, 1200), CANVAS, Fit.DESCRIPTION, picture_crop=crop)
    main = plan.windows[0]
    assert main.crop == crop and main.rect == (800, 0, 960, 1440)  # same window, same shape
    x0, y0, x1, y1 = main.box
    assert x1 - x0 == pytest.approx(400) and y1 - y0 == pytest.approx(600)
    assert (x0 + x1) / 2 == pytest.approx(0.3 * 800) and (y0 + y1) / 2 == pytest.approx(480)


def test_description_text_block() -> None:
    rect = (1400, 800, 1000, 560)
    meta = ["Alphonse Mucha", "1896 · lithograph"]
    block = TextBlock(title="Zodiac", meta=meta, body="Word " * 2000)
    mask = text_block_mask(CANVAS, rect, block)
    ys, xs = np.nonzero(mask)
    assert xs.min() >= rect[0] and xs.max() < rect[0] + rect[2]
    assert ys.min() >= rect[1] and ys.max() < rect[1] + rect[3]  # long body: cut, not spilled
    assert mask[rect[1] : rect[1] + 120].any()  # the title on top


def test_description_keeps_whole_sentences() -> None:
    from PIL import ImageDraw

    from frame_server.imaging.caption import font
    from frame_server.imaging.text import sentences, whole_sentences

    text = "Painted c. 1890 in Paris. It shows the artist's room! Then a very long third one."
    assert sentences(text) == [
        "Painted c. 1890 in Paris.",
        "It shows the artist's room!",
        "Then a very long third one.",
    ]
    draw = ImageDraw.Draw(Image.new("1", (10, 10)))
    fnt = font(30, "serif")
    width = round(draw.textlength("Painted c. 1890 in Paris. It shows the", font=fnt))
    assert whole_sentences(draw, text, fnt, width, 1) == "Painted c. 1890 in Paris."
    assert whole_sentences(draw, text, fnt, width, 2) == " ".join(sentences(text)[:2])


def test_fill_puts_the_caption_on_a_card_on_the_picture() -> None:
    from frame_server.imaging.caption import card_layout

    plan = plan_layout((1600, 900), CANVAS, Fit.FILL, caption=True)
    (window,) = plan.windows
    assert window.rect == (0, 0, 2560, 1440)  # no strip: the picture fills the frame
    assert plan.caption_at is None and plan.card_at is not None
    # Always two lines, however short: the artist above, the title below
    # (Mateusz 2026-11-08).
    (x, y, w, h), lines = card_layout(CANVAS, plan.card_at, "Someone — Something, 1900")
    assert lines == ["Someone", "Something, 1900"]
    assert x + w == plan.card_at[0] < 2560 and y + h == plan.card_at[1] < 1440  # bottom right
    assert w < 2560 * 0.6 and 30 < h < 120
    _, lines = card_layout(CANVAS, plan.card_at, "Long title " * 60)
    assert len(lines) == 1 and lines[0].endswith("…")  # never wider than its share of the frame
    (_, _, _, h1), _ = card_layout(CANVAS, plan.card_at, "Untitled")
    assert h > h1 + 20  # one line only without a separator
    upright = plan_layout((900, 1600), (1440, 2560), Fit.FILL, caption=True)
    assert upright.card_at is not None
    long_title = "Portret mężczyzny w wysokim kapeluszu, ok. 1663"
    (_, _, w2, h2), lines = card_layout(
        (1440, 2560), upright.card_at, f"Rembrandt van Rijn — {long_title}"
    )
    assert lines == ["Rembrandt van Rijn", long_title]
    assert h2 == h and w2 <= 1440 * 0.6
    _, lines = card_layout(CANVAS, plan.card_at, "Someone — " + "Long title " * 60)
    assert lines[0] == "Someone" and lines[1].endswith("…")
    # Flush right: both lines end at the card's right padding.
    from frame_server.imaging.caption import card_masks

    text = "Rembrandt van Rijn — Portret mężczyzny w wysokim kapeluszu z rękawiczkami w dłoni"
    (x3, y3, w3, h3), _ = card_layout((1440, 2560), upright.card_at, text)
    _, letters = card_masks((1440, 2560), upright.card_at, text)
    rows = letters[y3 : y3 + h3, x3 : x3 + w3]
    top, bottom = rows[: h3 // 2], rows[h3 // 2 :]
    right_edge = [int(np.nonzero(half.any(axis=0))[0].max()) for half in (top, bottom)]
    left_edge = [int(np.nonzero(half.any(axis=0))[0].min()) for half in (top, bottom)]
    assert abs(right_edge[0] - right_edge[1]) <= 3 and left_edge[0] > left_edge[1] + 100

    settings = PRESETS["painting"].model_copy(deep=True)
    settings.layout.fit = Fit.FILL
    settings.caption = "Someone — Something, 1900"
    result = render(Image.new("RGB", (1600, 900), (40, 70, 160)), settings)
    panel = result.panel
    white = SPECTRA6.device_u8()[SPECTRA6.white_index()]
    black = SPECTRA6.device_u8()[SPECTRA6.black_index()]
    card = panel[y : y + h, x : x + w]
    on_card = np.all(card == white, axis=-1).mean()
    assert 0.7 < on_card < 1  # a white card with black letters on it
    assert np.any(np.all(card == black, axis=-1))
    original = np.asarray(result.original_image())
    below = original[y + h + 2, x + w // 2].astype(int)
    away = original[y + h + 2, x - 60].astype(int)  # beside it, on the bare picture
    assert below.sum() < away.sum()  # its soft shadow on the picture


def test_mat_colour_bevel_and_caption_ink() -> None:
    settings = PRESETS["painting"].model_copy(deep=True)
    settings.layout.fit = Fit.FIT
    settings.layout.mat = "black"
    settings.layout.margin = 0.1
    settings.caption = "Someone — Something, 1900"
    result = render(Image.new("RGB", (800, 1000), (200, 60, 40)), settings)
    panel = result.panel
    black = SPECTRA6.device_u8()[SPECTRA6.black_index()]
    white = SPECTRA6.device_u8()[SPECTRA6.white_index()]
    assert np.all(panel[20, 20] == black)  # the mat is pure black ink
    plan = plan_layout((800, 1000), CANVAS, Fit.FIT, margin=0.1, caption=True)
    x, y, w, h = plan.windows[0].rect
    # A dark grey core around the window: not white, but not the board's black.
    for bevel in (panel[y + h + 3, x + 20 : x + w - 20], panel[y - 4, x + 20 : x + w - 20]):
        assert np.all(bevel == white, axis=-1).mean() < 0.2
        assert (~np.all(bevel == black, axis=-1)).mean() > 0.2
    right, top, _ = plan.caption_at
    text = panel[top : top + 40, right - 400 : right]
    assert np.any(np.all(text == white, axis=-1))  # white letters on black


def test_interest_finds_the_busy_part() -> None:
    rng = np.random.default_rng(1)
    pixels = np.full((1200, 800, 3), 128, dtype=np.uint8)
    pixels[850:1150, 100:700] = rng.integers(0, 255, (300, 600, 3), dtype=np.uint8)
    img = Image.fromarray(pixels)
    (crop,) = InterestMap(img).pick(16 / 9, [1.0])
    assert crop.y > 0.65  # the noisy bottom, not the middle
    first, second = InterestMap(img).pick(2.3, [1.5, 2.5])
    assert (first.zoom, second.zoom) == (1.5, 2.5)
    b1 = crop_box(img.size, 2.3, first)
    b2 = crop_box(img.size, 2.3, second)
    # Not one next to the other: a clear gap between them in one direction.
    gap_x = max(b1[0], b2[0]) - min(b1[2], b2[2])
    gap_y = max(b1[1], b2[1]) - min(b1[3], b2[3])
    assert max(gap_x, gap_y) > 0


def test_face_detector_loads() -> None:
    assert detect_faces(Image.new("RGB", (640, 480), (90, 90, 90))) == []


def test_framing_api(service) -> None:
    from frame_server.web import create_app

    app = create_app(service.settings)
    svc = app.state.service
    item = svc.importer.add_upload(
        jpeg_bytes((200, 40, 40), size=(1600, 1000)), kind=ItemKind.OWN, title="Wide"
    )
    with TestClient(app) as client:
        settings = client.get("/api/settings").json()
        settings["art"]["fit"] = "fill"
        client.put("/api/settings", json=settings)

        url = f"/api/library/items/{item.id}/framing"
        view = client.get(url, params={"orientation": "landscape"}).json()
        assert view["fit"] == "fill" and len(view["windows"]) == 1
        assert not view["windows"][0]["custom"]
        # The app draws its crop over the preview, at the window's place.
        x, y, w, h = view["windows"][0]["rect"]
        assert (x, y, w) == (0, 0, 1) and 0.9 < h <= 1 and view["windows"][0]["area"] is None

        crop = {"x": 0.3, "y": 0.5, "zoom": 1.5}
        saved = client.put(url, json={"orientation": "landscape", "crops": [crop]}).json()
        assert saved["windows"][0]["custom"] and saved["windows"][0]["crop"]["zoom"] == 1.5
        stored = svc.library.get(item.id).framing["landscape"].fill
        assert stored.zoom == 1.5
        # The automatic crop, offered without forgetting the saved one.
        auto = client.get(url, params={"orientation": "landscape", "automatic": True}).json()
        assert not auto["windows"][0]["custom"] and auto["windows"][0]["crop"]["zoom"] == 1
        assert svc.library.get(item.id).framing["landscape"].fill == stored
        render_settings = svc.player.render_settings(svc.library.get(item.id), svc.player.settings)
        assert render_settings.layout.crop == stored

        two = {"orientation": "landscape", "crops": [crop, crop]}
        assert client.put(url, json=two).status_code == 422  # FILL takes one

        reset = client.delete(url, params={"orientation": "landscape"}).json()
        assert not reset["windows"][0]["custom"]

        settings["art"]["fit"] = "description"
        client.put("/api/settings", json=settings)
        view = client.get(url, params={"orientation": "portrait"}).json()
        assert view["fit"] == "description" and len(view["windows"]) == 3
        picture, close_up, further = view["windows"]
        assert (picture["role"], close_up["role"], further["role"]) == (
            "picture",
            "detail",
            "detail",
        )
        # Only the close-up (apps that could not crop the picture yet).
        one = {"orientation": "portrait", "crops": [crop]}
        saved = client.put(url, json=one).json()
        assert saved["windows"][1]["custom"]
        stored = svc.library.get(item.id).framing["portrait"]
        assert stored.detail == Crop(**crop) and stored.picture is None
        # The picture left as it was stays automatic; a moved one is saved.
        both = {"orientation": "portrait", "crops": [picture["crop"], crop]}
        client.put(url, json=both)
        assert svc.library.get(item.id).framing["portrait"].picture is None
        moved = {"x": 0.4, "y": 0.5, "zoom": 1.6}
        both = {"orientation": "portrait", "crops": [moved, crop]}
        saved = client.put(url, json=both).json()
        assert saved["windows"][0]["crop"]["zoom"] == 1.6
        stored = svc.library.get(item.id).framing["portrait"]
        assert stored.picture == Crop(**moved) and stored.detail == Crop(**crop)
        # Every close-up the app shows can be placed.
        second = {"x": 0.3, "y": 0.3, "zoom": 2.0}
        client.put(url, json={"orientation": "portrait", "crops": [moved, crop, second]})
        assert svc.library.get(item.id).framing["portrait"].more == [Crop(**second)]
        render_settings = svc.player.render_settings(
            svc.library.get(item.id),
            svc.player.settings.model_copy(update={"orientation": Orientation.PORTRAIT}),
        )
        assert render_settings.layout.picture_crop == stored.picture

        # Passe-partout: one crop, with the window's shape.
        settings["art"]["fit"] = "fit"
        client.put("/api/settings", json=settings)
        view = client.get(url, params={"orientation": "portrait"}).json()
        assert view["fit"] == "fit" and not view["windows"][0]["custom"]
        square = {"x": 0.5, "y": 0.5, "zoom": 1.2, "aspect": 1.0}
        saved = client.put(url, json={"orientation": "portrait", "crops": [square]}).json()
        assert saved["windows"][0]["custom"] and saved["windows"][0]["aspect"] == 1.0
        # A square window centred in the area a window of any shape may take.
        _, ay, aw, ah = saved["windows"][0]["area"]
        x, y, w, h = saved["windows"][0]["rect"]
        assert w * 1440 == pytest.approx(h * 2560, abs=2) and w == pytest.approx(aw, abs=1e-3)
        assert y - ay == pytest.approx(ay + ah - y - h, abs=1e-3)
        # Another shape, tried on the preview before it is sent.
        preview = f"/api/library/items/{item.id}/preview"
        portrait = svc.player.settings.model_copy(update={"orientation": Orientation.PORTRAIT})
        tall = {"fit": {"x": 0.5, "y": 0.5, "zoom": 1, "aspect": 0.5}}
        query = {"settings": portrait.model_dump_json()}
        saved_png = client.get(preview, params=query).content
        tried_png = client.get(preview, params=query | {"framing": json.dumps(tall)}).content
        assert saved_png != tried_png
        assert svc.library.get(item.id).framing["portrait"].fit.aspect == 1.0
        bad = client.get(preview, params={"framing": '{"fit": {"zoom": 0}}'})
        assert bad.status_code == 422
        # Resetting it keeps the description's crops.
        client.delete(url, params={"orientation": "portrait"})
        stored = svc.library.get(item.id).framing["portrait"]
        assert stored.fit is None and stored.detail == Crop(**crop)
        assert stored.picture == Crop(**moved)


def test_upload_photo_with_place(service) -> None:
    from frame_server.web import create_app

    app = create_app(service.settings)
    with TestClient(app) as client:
        response = client.post(
            "/api/library/upload",
            files={"file": ("a.jpg", jpeg_bytes((90, 120, 200)), "image/jpeg")},
            data={
                "kind": "photo",
                "title": "Morze",
                "taken_at": "2026-07-01T10:00:00",
                "latitude": "54.5",
                "longitude": "18.6",
            },
        ).json()
    assert response["kind"] == "photo" and response["photo"]["latitude"] == 54.5
    assert response["date_text"] == "2026-07-01"


def test_photo_sent_once_has_its_own_look(service) -> None:
    from frame_server.library import PlaylistRules
    from frame_server.web import create_app

    app = create_app(service.settings)
    svc = app.state.service
    settings = svc.player.settings
    settings.photo.fit = Fit.MULTI  # the settings' look for photos does not apply
    settings.photo.preset = "bw"
    svc.player.save_settings(settings)
    upload = {
        "files": {"file": ("a.jpg", jpeg_bytes((90, 120, 200), (1200, 800)), "image/jpeg")},
        "data": {"kind": "photo", "look": json.dumps({"fit": "fit", "mat": "cream"})},
    }
    with TestClient(app) as client:
        item = client.post("/api/library/upload", **upload).json()
        assert item["look"] == {"fit": "fit", "mat": "cream", "margin": mm(10)}
        stored = svc.library.get(item["id"])
        assert not svc.player.multi(stored, svc.player.settings)
        layout = svc.player.render_settings(stored, svc.player.settings)
        assert (layout.layout.fit, layout.layout.mat) == (Fit.FIT, "cream")
        assert svc.player.preset_for(stored, svc.player.settings) != "bw"  # automatic
        # Never listed, so never in a playlist or a rotation.
        assert svc.library.query(PlaylistRules(kinds=[ItemKind.PHOTO]))[0] == 0
        url = f"/api/library/items/{item['id']}"
        assert client.get(f"{url}/framing").json()["fit"] == "fit"
        # Prezentacja tries the settings for photos on it.
        own = client.get(f"{url}/preview").content
        assert client.get(f"{url}/preview", params={"own_look": "true"}).content == own
        tried = client.get(f"{url}/preview", params={"own_look": "false"})
        assert tried.status_code == 200 and tried.content != own
        assert svc.library.get(item["id"]).look is not None

        changed = client.patch(url, json={"look": {"fit": "fill"}}).json()
        assert changed["look"]["fit"] == "fill"
        assert client.get(f"{url}/framing").json()["fit"] == "fill"
        assert client.post(f"{url}/queue").status_code == 202
        assert client.get("/api/player").json()["queued"] == [item["id"]]
        # Sent: first in "Historia przesłanych", made for it, and again once deleted.
        (history,) = [p for p in svc.library.playlists() if p.name == "Historia przesłanych"]
        assert history.item_ids == [item["id"]]
        assert svc.library.delete_playlist(history.id)
        assert client.post(f"{url}/queue").status_code == 202
        (history,) = [p for p in svc.library.playlists() if p.name == "Historia przesłanych"]
        assert history.item_ids == [item["id"]]

        own = client.post("/api/library/upload", files=upload["files"]).json()
        assert client.post(f"/api/library/items/{own['id']}/queue").status_code == 202
        assert svc.library.playlist(history.id).item_ids == [item["id"]]  # works stay out
        bad = client.patch(f"/api/library/items/{own['id']}", json={"look": {"fit": "fit"}})
        assert bad.status_code == 422
        bad = client.post(
            "/api/library/upload", files=upload["files"], data=upload["data"] | {"kind": "own"}
        )
        assert bad.status_code == 422


def test_crease_outlines_the_cut() -> None:
    settings = PRESETS["painting"].model_copy(deep=True)
    settings.layout.mat = "white"
    result = render(Image.new("RGB", (800, 1000), (200, 60, 40)), settings)
    plan = plan_layout((800, 1000), CANVAS, Fit.FIT, margin=0.05)
    (marks,) = crease_dots(plan, "k.").values()
    x, y, w, h = plan.windows[0].rect
    assert np.all(result.panel[marks] == SPECTRA6.device_u8()[SPECTRA6.black_index()])
    edges = (
        marks[y + h :, x : x + w],
        marks[:y, x : x + w],
        marks[y : y + h, :x],
        marks[y : y + h, x + w :],
    )
    assert all(edge.any() for edge in edges)
    assert not marks[y : y + h, x : x + w].any()  # never on the picture
    # On a dark board: white and blue dots, half as many of each.
    settings.layout.mat = "black"
    dark = render(Image.new("RGB", (800, 1000), (200, 60, 40)), settings)
    dots = crease_dots(plan, "w.b.")
    assert dots["white"].sum() + dots["blue"].sum() == marks.sum()
    for name, where in dots.items():
        assert np.all(dark.panel[where] == SPECTRA6.device_u8()[SPECTRA6.index(name)])


def test_a_work_of_the_frames_shape_with_its_description_is_cropped(service) -> None:
    """Its only window is the picture's: the crop was kept as a close-up's."""
    from frame_server.web import create_app

    app = create_app(service.settings)
    svc = app.state.service
    item = svc.importer.add_upload(jpeg_bytes((90, 60, 40), (1600, 900)), kind=ItemKind.ARTWORK)
    settings = svc.player.settings.model_copy(deep=True)
    settings.art.fit = Fit.DESCRIPTION
    svc.player.save_settings(settings)
    with TestClient(app) as client:
        url = f"/api/library/items/{item.id}/framing"
        view = client.get(url, params={"orientation": "landscape"}).json()
        assert [w["role"] for w in view["windows"]] == ["picture"]
        moved = {"x": 0.4, "y": 0.5, "zoom": 1.6}
        view = client.put(url, json={"orientation": "landscape", "crops": [moved]}).json()
        assert view["windows"][0]["custom"] and view["windows"][0]["crop"]["zoom"] == 1.6
        assert svc.library.get(item.id).framing["landscape"].detail is None
