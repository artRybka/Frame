"""Loading source images and laying them out on the panel canvas."""

from __future__ import annotations

import io
import math
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from enum import StrEnum
from pathlib import Path
from typing import Literal

import numpy as np
from PIL import Image, ImageCms, ImageOps
from pillow_heif import register_heif_opener
from pydantic import BaseModel, Field

from . import bands
from .color import FloatArray, linear_to_u8, u8_to_linear

PANEL_WIDTH = 2560
PANEL_HEIGHT = 1440

_SRGB_PROFILE = ImageCms.createProfile("sRGB")

# iPhone originals (newer shared iCloud albums, uploads) are HEIC.
register_heif_opener()


class Orientation(StrEnum):
    LANDSCAPE = "landscape"
    PORTRAIT = "portrait"


class Fit(StrEnum):
    FILL = "fill"  # cover the canvas, crop the overflow
    FIT = "fit"  # whole image visible, mat around it
    DESCRIPTION = "description"  # the image, a close-up beside it and a printed description
    MULTI = "multi"  # photos only: several on one board, each in its own window
    AUTO = "auto"  # fill when the crop would be small, description when very different, else fit

    @classmethod
    def _missing_(cls, value: object) -> Fit | None:
        # "details" (two close-ups) was retired: settings saved with it get
        # the description, its closest relative.
        return cls.DESCRIPTION if value == "details" else None


class Crop(BaseModel):
    """Which part of a picture a window shows: its centre, as fractions of the
    picture, and the zoom (1 = the largest part of the window's shape)."""

    x: float = Field(0.5, ge=0, le=1)
    y: float = Field(0.5, ge=0, le=1)
    zoom: float = Field(1.0, ge=1, le=8)
    # FIT only: the window's shape (width / height); None keeps the picture's.
    aspect: float | None = Field(None, ge=0.2, le=5)


def canvas_size(orientation: Orientation) -> tuple[int, int]:
    if orientation == Orientation.PORTRAIT:
        return PANEL_HEIGHT, PANEL_WIDTH
    return PANEL_WIDTH, PANEL_HEIGHT


def load_image(source: str | Path | bytes | Image.Image) -> Image.Image:
    """Open an image, apply EXIF orientation and convert it to 8-bit sRGB.

    iPhone photos are Display P3; converting through the embedded ICC profile
    keeps their colours instead of reading P3 numbers as sRGB.
    """
    if isinstance(source, Image.Image):
        img = source
    elif isinstance(source, bytes):
        img = Image.open(io.BytesIO(source))
    else:
        img = Image.open(source)
    img = ImageOps.exif_transpose(img) or img
    icc = img.info.get("icc_profile")
    if img.mode not in ("RGB", "RGBA"):
        img = img.convert("RGBA" if "A" in img.getbands() or "transparency" in img.info else "RGB")
    if img.mode == "RGBA":
        background = Image.new("RGB", img.size, (255, 255, 255))
        background.paste(img, mask=img.getchannel("A"))
        img = background
    if icc:
        try:
            src_profile = ImageCms.ImageCmsProfile(io.BytesIO(icc))
            converted = ImageCms.profileToProfile(
                img, src_profile, _SRGB_PROFILE, renderingIntent=ImageCms.Intent.PERCEPTUAL
            )
            img = converted or img
        except (ImageCms.PyCMSError, OSError):
            pass  # unreadable profile: assume sRGB
    return img


def resize_linear(img: Image.Image, size: tuple[int, int]) -> FloatArray:
    """Resample in linear light (gamma-correct) and return linear float RGB."""
    pixels = np.asarray(img, dtype=np.uint8)
    if img.size == size:
        return u8_to_linear(pixels)
    out = np.empty((size[1], size[0], 3), dtype=np.float32)

    def plane(c: int) -> None:  # the three side by side: Pillow lets go of the GIL
        channel = Image.fromarray(u8_to_linear(pixels[..., c]))
        out[..., c] = np.asarray(channel.resize(size, Image.Resampling.LANCZOS))

    for _ in bands.pool.map(plane, range(3)):
        pass
    return np.clip(out, 0.0, 1.0, out=out)


def crop_box(size: tuple[int, int], aspect: float, crop: Crop) -> tuple[float, float, float, float]:
    """The part of a picture of ``size`` shown in a window of ``aspect``."""
    w, h = size
    bw, bh = (h * aspect, float(h)) if w / h > aspect else (float(w), w / aspect)
    bw, bh = bw / crop.zoom, bh / crop.zoom
    cx = min(max(crop.x * w, bw / 2), w - bw / 2)
    cy = min(max(crop.y * h, bh / 2), h - bh / 2)
    return cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2


def edge_color(img: Image.Image) -> tuple[int, int, int]:
    """Average colour of the image border, a natural mat colour."""
    arr = np.asarray(img.convert("RGB"), dtype=np.float32)
    border = np.concatenate([arr[0], arr[-1], arr[:, 0], arr[:, -1]])
    lin = u8_to_linear(border).mean(axis=0)
    return tuple(int(v) for v in linear_to_u8(lin))  # type: ignore[return-value]


# -- Planning the canvas ------------------------------------------------------

AUTO_CROP_TOLERANCE = 0.12  # aspect mismatch AUTO still fills
DESCRIPTION_ROOM = 0.35  # canvas share beside the picture from which AUTO adds a description
DETAIL_ZOOM = 3.0  # the close-up, if the source has the pixels
DETAIL_MAX_UPSCALE = 1.6  # enlarge source pixels at most this much, unless...
DETAIL_MIN_ENLARGEMENT = 1.8  # ...the close-up would be less than this times the picture
#: Until 1.145.165 a mat window was 2 % per side smaller than the picture
#: behind it (the picture enlarged ~4 % to hide a museum's frame or
#: backdrop at its edge). The automatic cut does that now and the trim only
#: cut off the work's own edges (Mateusz 2026-11-15): the whole picture is
#: shown. Saved corrections that kept the old default zoom are read as 1.
OLD_TRIM_ZOOM = 1 / (1 - 2 * 0.02)
PIXEL_PITCH_MM = 0.272  # the EM32DX: the app shows the passe-partout in millimetres


def mm(millimetres: float) -> float:
    """A passe-partout width on the panel as a share of its short side."""
    return millimetres / (PANEL_HEIGHT * PIXEL_PITCH_MM)


#: DESCRIPTION ("Opis", Mateusz 2026-12-17): the whole work touches two
#: opposite edges of the screen, with no passe-partout round it; one fixed
#: margin, never the owner's to change, goes round the text and the
#: close-ups only: from the screen's edge, from the work and between them.
DESCRIPTION_MARGIN = mm(13)
# Sizes on the canvas's 1440 px short side (scaled with it):
TEXT_COLUMN = 620  # the text's column
TEXT_LEAST = 480  # upright text at least this wide; narrower, it is turned
STRIP_LEAST = 120  # the narrowest strip a turned caption goes in
DETAIL_LEAST = 300  # a close-up's short side
NARROW_SIDES = 850  # beside a very narrow work, centred: a close-up each side
#: A work of nearly the frame's own shape is cut by at most about this much
#: (the smaller of the two cuts, which never exceeds 8 %) rather than
#: leaving thin bands: to open a strip for a turned caption, or to fill the
#: screen with the caption on a card.
TRIM_MOST = 0.07

Rect = tuple[int, int, int, int]  # x, y, w, h
#: DESCRIPTION: the height the text needs at a width (0: there is no text).
TextHeight = Callable[[int], int]
# Picks crops automatically: (window aspect, one zoom per crop) -> crops,
# each showing something away from the ones before it.
AutoCrop = Callable[[float, Sequence[float]], list[Crop]]


@dataclass(frozen=True)
class Window:
    """A cut-out of the canvas showing (part of) the picture."""

    rect: Rect
    box: tuple[float, float, float, float]  # part of the picture shown, in its pixels
    role: str  # "picture" (all of it, or as cropped), "fill" or "detail"
    crop: Crop | None = None  # what the user can adjust; None for MULTI's photos

    @property
    def aspect(self) -> float:
        return self.rect[2] / self.rect[3]


@dataclass(frozen=True)
class Lettering:
    """DESCRIPTION: where the text goes and how."""

    rect: Rect
    turned: bool = False  # a quarter turn, read from the bottom up
    brief: bool = False  # the title and one credit line, no text below
    #: What of the text goes here: the title with the credit ("head") and
    #: the text itself ("body") side by side in a shallow strip.
    part: Literal["all", "head", "body"] = "all"


@dataclass(frozen=True)
class Plan:
    fit: Fit  # resolved: FIT, FILL, DESCRIPTION or MULTI
    canvas: tuple[int, int]
    windows: list[Window]
    caption_at: tuple[int, int, int] | None = None  # right x, top y, max width
    texts: tuple[Lettering, ...] = ()  # DESCRIPTION: where the text is printed on the mat
    # FILL: the caption on a white card on the picture, at its bottom right:
    # the card's right x, bottom y and widest width.
    card_at: tuple[int, int, int] | None = None

    def mat_mask(self) -> np.ndarray:
        """Canvas pixels not covered by a window: the passe-partout."""
        cw, ch = self.canvas
        mask = np.ones((ch, cw), dtype=bool)
        for x, y, w, h in (window.rect for window in self.windows):
            mask[y : y + h, x : x + w] = False
        return mask


#: FILL's caption card: its distance from the canvas's right and bottom
#: edges (share of the short side; 0.03 until Mateusz 2026-11-08 asked for it
#: nearer the edge) and its widest width (share of the width).
CARD_INSET = 0.018
CARD_MAX_WIDTH = 0.6


def caption_size(canvas: tuple[int, int]) -> int:
    return max(18, round(min(canvas) * 0.02))


def caption_band(canvas: tuple[int, int]) -> int:
    """Height of the strip a caption needs below a picture."""
    return round(caption_size(canvas) * 2.6)


def _room_beside(size: tuple[int, int], canvas: tuple[int, int]) -> float:
    """Canvas share left over when the picture spans the full height (or width)."""
    (iw, ih), (cw, ch) = size, canvas
    ratio = iw / ih
    if ratio < cw / ch:
        return 1 - ch * ratio / cw
    return 1 - cw / ratio / ch


def resolve_fit(size: tuple[int, int], canvas: tuple[int, int], fit: Fit) -> Fit:
    ratio, target = size[0] / size[1], canvas[0] / canvas[1]
    room = _room_beside(size, canvas)
    if fit == Fit.AUTO:
        if abs(ratio - target) / max(ratio, target) <= AUTO_CROP_TOLERANCE:
            return Fit.FILL
        return Fit.DESCRIPTION if room >= DESCRIPTION_ROOM else Fit.FIT
    return fit


def plan_layout(
    size: tuple[int, int],
    canvas: tuple[int, int],
    fit: Fit,
    *,
    margin: float = 0.0,
    caption: bool = False,
    crop: Crop | None = None,
    detail: Crop | None = None,
    picture_crop: Crop | None = None,
    fit_crop: Crop | None = None,
    auto: AutoCrop | None = None,
    more: Sequence[Crop] = (),
    text_height: TextHeight | None = None,
    close_ups: bool = True,
    text_scale: float = 1.0,
) -> Plan:
    """Where the picture, its close-up and its text go on the canvas.

    ``crop`` (FILL), ``detail``, ``more`` and ``picture_crop``
    (DESCRIPTION) and ``fit_crop`` (FIT) are corrections saved by the user;
    without them ``auto`` (the interest analysis) picks the crops, or they
    are centred, and FIT and DESCRIPTION show the whole picture.
    DESCRIPTION has no margin of its own choosing and places its text by
    ``text_height``. ``close_ups`` off: the whole work and its text alone,
    a small frame's (:func:`_plan_work_and_text`, its letters ``text_scale``
    times larger for their canvas).
    """
    picture_crop, fit_crop = _untrimmed(picture_crop), _untrimmed(fit_crop)
    resolved = resolve_fit(size, canvas, fit)  # MULTI with one picture: as FIT
    if resolved == Fit.FILL:
        return _plan_fill(size, canvas, caption, crop, auto)
    if resolved == Fit.DESCRIPTION:
        measure = text_height or (lambda _: 0)
        if not close_ups:
            return _plan_work_and_text(size, canvas, picture_crop, measure, text_scale)
        details = [detail, *more] if detail is not None else list(more)
        return _plan_description(size, canvas, details, picture_crop, auto, measure)
    return _plan_fit(size, canvas, margin, caption, fit_crop)


def _auto(auto: AutoCrop | None, aspect: float, zooms: Sequence[float]) -> list[Crop]:
    found = auto(aspect, zooms) if auto else []
    return found if len(found) == len(zooms) else [Crop(zoom=z) for z in zooms]


def whole(size: tuple[int, int]) -> tuple[float, float, float, float]:
    """The picture in a mat window: all of it, to its edges."""
    iw, ih = size
    return 0.0, 0.0, float(iw), float(ih)


WHOLE = Crop()  # FIT uncropped: ``whole`` as a crop


def _untrimmed(crop: Crop | None) -> Crop | None:
    """A saved correction whose zoom is the old trimmed default
    (:data:`OLD_TRIM_ZOOM`, never set by hand to a thousandth) at zoom 1:
    the owner moved the window or changed its shape, he did not enlarge."""
    if crop is None or abs(crop.zoom - OLD_TRIM_ZOOM) >= 1e-3:
        return crop
    return crop.model_copy(update={"zoom": 1.0})


def _fitted(aspect: float, avail_w: int, avail_h: int) -> tuple[int, int]:
    if avail_w / avail_h > aspect:
        return max(1, round(avail_h * aspect)), avail_h
    return avail_w, max(1, round(avail_w / aspect))


def fit_area(canvas: tuple[int, int], margin: float, caption: bool) -> Rect:
    """FIT: where the mat window may go; it is centred in it at any shape."""
    cw, ch = canvas
    pad = round(min(cw, ch) * margin)
    bottom = max(pad, caption_band(canvas)) if caption else pad
    return pad, pad, cw - 2 * pad, ch - pad - bottom


def _plan_fit(
    size: tuple[int, int],
    canvas: tuple[int, int],
    margin: float,
    caption: bool,
    crop: Crop | None = None,
) -> Plan:
    """The picture in one mat window: whole, or cropped to any shape."""
    (iw, ih), (cw, _) = size, canvas
    chosen = crop or WHOLE
    aspect = chosen.aspect or iw / ih
    pad, _, avail_w, avail_h = fit_area(canvas, margin, caption)
    w, h = _fitted(aspect, avail_w, avail_h)
    x, y = (cw - w) // 2, pad + (avail_h - h) // 2
    at = (x + w, y + h + round(caption_size(canvas) * 0.6), w) if caption else None
    window = Window((x, y, w, h), crop_box(size, aspect, chosen), "picture", chosen)
    return Plan(Fit.FIT, canvas, [window], at)


def _plan_fill(
    size: tuple[int, int],
    canvas: tuple[int, int],
    caption: bool,
    crop: Crop | None,
    auto: AutoCrop | None,
) -> Plan:
    """The picture over the whole canvas; a caption goes on a small white
    card laid on the picture at the bottom right ("Podpis na dziele")."""
    cw, ch = canvas
    aspect = cw / ch
    chosen = crop or _auto(auto, aspect, [1.0])[0]
    window = Window((0, 0, cw, ch), crop_box(size, aspect, chosen), "fill", chosen)
    card = None
    if caption:
        pad = round(min(cw, ch) * CARD_INSET)
        card = (cw - pad, ch - pad, round(cw * CARD_MAX_WIDTH))
    return Plan(Fit.FILL, canvas, [window], card_at=card)


def detail_zoom(size: tuple[int, int], aspect: float, window_width: int, picture: float) -> float:
    """The close-up: as close as the source's pixels allow, and at least
    ``DETAIL_MIN_ENLARGEMENT`` times larger than the picture beside it, shown
    at ``picture`` canvas pixels per source pixel."""
    iw, ih = size
    cover_w = min(iw, ih * aspect)  # source pixels across the window at zoom 1
    closest = cover_w * DETAIL_MAX_UPSCALE / window_width
    least = DETAIL_MIN_ENLARGEMENT * picture * cover_w / window_width
    return min(max(1.5, min(DETAIL_ZOOM, closest), least), 8.0)


def _plan_description(
    size: tuple[int, int],
    canvas: tuple[int, int],
    details: Sequence[Crop],
    picture_crop: Crop | None,
    auto: AutoCrop | None,
    text_height: TextHeight,
) -> Plan:
    """The whole work, its close-ups and its text (Mateusz 2026-12-17).

    The work spans the canvas's height (or width) from edge to edge; the
    close-ups and the text share the rest within one fixed margin:

    - a very narrow work is centred, a tall close-up at its left and one at
      its right with the text below it;
    - a narrower one is centred too, close-ups stacked at its left and the
      text at its right (turned where the column is narrow);
    - one a little wider than square goes at the left, two close-ups and
      the text below them in the strip at its right;
    - a wide one goes at the top, the text and up to three close-ups the
      strip's full height below it; where the strip is tall (the portrait
      frame), two close-ups side by side and the text under them;
    - one of nearly the frame's own shape keeps only a caption, in a strip
      a slight cut opens, or on a card on the work filling the screen.

    ``details`` are the close-ups the owner placed, the first first; the
    others are chosen apart from them. ``picture_crop`` moves and zooms the
    work in its window, which keeps its shape.
    """
    (iw, ih), (cw, ch) = size, canvas
    short = min(cw, ch)

    def px(v: int) -> int:
        return round(v * short / 1440)

    u = round(short * DESCRIPTION_MARGIN)
    ratio = iw / ih
    texts: list[Lettering] = []
    rects: list[Rect] = []
    if ratio <= cw / ch:  # the full height
        pw = min(cw, round(ch * ratio))
        x0 = (cw - pw) // 2
        side = x0 - 2 * u  # beside the work, centred, within the margins
        h = ch - 2 * u
        strip = cw - pw - 2 * u  # beside it at the left
        if side > px(NARROW_SIDES):
            main = (x0, 0, pw, ch)
            right = x0 + pw + u
            th = min(text_height(side), h - px(DETAIL_LEAST) - u)
            rects.append((u, u, side, h))
            if th > 0:
                rects.append((right, u, side, h - th - u))
                texts.append(Lettering((right, u + h - th, side, th)))
            else:
                rects.append((right, u, side, h))
        elif side >= px(DETAIL_LEAST):
            main = (x0, 0, pw, ch)
            n, dh, _ = _shared(h, side, u, px(DETAIL_LEAST))
            rects += [(u, u + k * (dh + u), side, dh) for k in range(n)]
            column = (x0 + pw + u, u, side, h)
            texts.append(Lettering(column, turned=side < px(TEXT_LEAST)))
        elif strip >= px(TEXT_LEAST):
            main = (0, 0, pw, ch)
            x = pw + u
            th = text_height(strip)
            room = h - th - u if th else h
            n = 2 if (room - u) // 2 >= px(DETAIL_LEAST) else 1 if room >= px(DETAIL_LEAST) else 0
            dh = (room - (n - 1) * u) // n if n else 0
            rects += [(x, u + k * (dh + u), strip, dh) for k in range(n)]
            if th:
                at = u + h - th if n else u
                texts.append(Lettering((x, at, strip, h - at + u)))
        elif strip >= px(STRIP_LEAST):
            main = (0, 0, pw, ch)
            caption = strip < px(2 * STRIP_LEAST)  # too narrow for more
            texts.append(Lettering((pw + u, u, strip, h), turned=True, brief=caption))
        else:
            return _nearly_its_shape(size, canvas, picture_crop, u, px(STRIP_LEAST))
    else:  # the full width
        ph = min(ch, round(cw / ratio))
        h = ch - ph - 2 * u
        if h < px(STRIP_LEAST):
            return _nearly_its_shape(size, canvas, picture_crop, u, px(STRIP_LEAST))
        main = (0, 0, cw, ph)
        y, w = ph + u, cw - 2 * u
        if h < px(DETAIL_LEAST):
            texts.append(Lettering((u, y, w, h), brief=h < px(2 * STRIP_LEAST)))
        else:
            tw = min(px(TEXT_COLUMN), w)
            rest = w - tw - u
            x = u + tw + u
            n, dw, across = _shared(rest, h, u, px(DETAIL_LEAST), row=True)
            _, _, down = _shared(h, rest, u, px(DETAIL_LEAST))
            pair = (w - u) // 2
            th = text_height(w)
            ph2 = min(round(pair * 4 / 3), h - th - u if th else h)
            if down > across and ph2 >= px(DETAIL_LEAST):
                # A tall strip (the portrait frame): two close-ups side by side
                # under the work and the text under them, the group centred in
                # the strip (Mateusz 2026-12-18, "A").
                top = y + (h - (ph2 + (u + th if th else 0))) // 2
                rects += [(u + k * (pair + u), top, pair, ph2) for k in range(2)]
                if th:
                    texts.append(Lettering((u, top + ph2 + u, w, th)))
            else:
                rects += [(x + k * (dw + u), y, dw, h) for k in range(n)]
                texts.append(Lettering((u, y, tw if rects else w, h)))
    if picture_crop is None:
        shown, box = WHOLE, whole(size)
    else:
        shown, box = picture_crop, crop_box(size, main[2] / main[3], picture_crop)
    windows = [Window(main, box, "picture", shown)]
    windows += _close_ups(size, rects, main[2] / (box[2] - box[0]), details, auto)
    return Plan(Fit.DESCRIPTION, canvas, windows, texts=tuple(texts))


#: DESCRIPTION without close-ups, as shares of the canvas's short side (of
#: the text's own scale): the text's narrowest and widest column, and the
#: least strip under a work for more than its title and author.
LABEL_LEAST, LABEL_WIDEST = 0.3, 0.5
LABEL_LOW = 0.13
#: The title and its credit beside the text where the strip is this many
#: times the narrowest column wide.
LABEL_SPLIT = 2.9


def _plan_work_and_text(
    size: tuple[int, int],
    canvas: tuple[int, int],
    picture_crop: Crop | None,
    text_height: TextHeight,
    scale: float,
) -> Plan:
    """The whole work and its text, no close-ups: "Opis" of a small frame
    (Mateusz 2026-12-26: "dla opisu samo dzieło w całości + opis").

    The work spans the canvas from edge to edge as on the main frame, the
    text beside it at its foot or under it, where that leaves the text its
    room. Where little is left the work stays as large and the text gives
    way, by the main frame's rule (Mateusz 2026-12-26, of a self-portrait
    made smaller for its text: "większe dzieło, nawet gdyby zostać miał sam
    tytuł i autor. (Ta sama zasada co na ramce Samsung)"): turned beside the
    work, in a narrower strip only the title and the author, and a work of
    the canvas's own shape has those in a strip a slight cut opens, or on a
    card on the work filling the canvas (:func:`_nearly_its_shape`)."""
    (iw, ih), (cw, ch) = size, canvas
    short = min(cw, ch)
    ratio = iw / ih
    u = round(short * DESCRIPTION_MARGIN)
    least = round(short * LABEL_LEAST * scale)
    widest = round(short * LABEL_WIDEST * scale)
    low = round(short * LABEL_LOW * scale)

    def under(x: int, y: int, w: int, h: int) -> tuple[Lettering, ...]:
        """The text in a strip under the work: in one column, or in two."""
        if w < LABEL_SPLIT * least:
            return (Lettering((x, y, w, h)),)
        head = (w - u) * 2 // 5
        return (
            Lettering((x, y, head, h), part="head"),
            Lettering((x + head + u, y, w - u - head, h), part="body"),
        )

    texts: tuple[Lettering, ...] = ()
    if not text_height(least):  # nothing to say of it: as large as it goes
        w, h = _fitted(ratio, cw, ch)
        main = ((cw - w) // 2, (ch - h) // 2, w, h)
    elif (strip := cw - round(ch * ratio) - 2 * u) >= least:
        pw, tw = round(ch * ratio), min(strip, widest)
        th = min(text_height(tw), ch - 2 * u)
        # A narrow work and its text stand in the middle as one.
        x = max(0, (cw - pw - 2 * u - tw) // 2) if strip > tw * 1.25 else 0
        main = (x, 0, pw, ch)
        # Down to the canvas's edge: the last line is not lost to a pixel.
        texts = (Lettering((x + pw + u, ch - u - th, tw, th + u)),)
    elif (strip := ch - round(cw / ratio) - 2 * u) >= low:
        ph, w = round(cw / ratio), cw - 2 * u
        main = (0, 0, cw, ph)
        texts = under(u, ph + u, w, strip + u // 2)
        if len(texts) == 1 and (spare := strip - text_height(min(w, widest))) > 0:
            # The text close under the work; with much room to spare the
            # two stand in the middle as one.
            down = spare // 2 if spare >= ch // 5 else 0
            main = (0, down, cw, ph)
            top = down + ph + u
            texts = (Lettering((u, top, w, ch - top)),)
    else:
        strip_least = round(short * STRIP_LEAST / 1440 * scale)
        if ratio <= cw / ch and (strip := cw - round(ch * ratio) - 2 * u) >= strip_least:
            pw = round(ch * ratio)
            main = (0, 0, pw, ch)
            column = (pw + u, u, strip, ch - 2 * u)
            texts = (Lettering(column, turned=True, brief=strip < 2 * strip_least),)
        elif ratio > cw / ch and (strip := ch - round(cw / ratio) - 2 * u) >= strip_least:
            ph = round(cw / ratio)
            main = (0, 0, cw, ph)
            texts = (Lettering((u, ph + u, cw - 2 * u, strip), brief=True),)
        else:
            return _nearly_its_shape(size, canvas, picture_crop, u, strip_least, scale)
    if picture_crop is None:
        shown, box = WHOLE, whole(size)
    else:
        shown, box = picture_crop, crop_box(size, main[2] / main[3], picture_crop)
    return Plan(Fit.DESCRIPTION, canvas, [Window(main, box, "picture", shown)], texts=texts)


def _shared(
    length: int, breadth: int, gap: int, least: int, *, row: bool = False
) -> tuple[int, int, float]:
    """How many close-ups (up to three) share a column (``row``: a row)
    ``length`` long and ``breadth`` across, the length of each and how good
    their shape is: the nearest a gentle upright or square one. Stacked, one
    more only where it is clearly nearer; side by side, as many as keep it."""
    best = (0, 0, -1.0)
    for n in (1, 2, 3):
        each = (length - (n - 1) * gap) // n
        if each < least:
            break
        good = _good_shape(each / breadth if row else breadth / each)
        if best[0] == 0 or (
            good > best[2] + 0.05 if not row else good > 0 and good >= best[2] - 0.05
        ):
            best = (n, each, max(good, best[2]) if row else good)
    return best


def _good_shape(aspect: float) -> float:
    """1 for a close-up between 3:4 and 7:5, less the further outside."""
    log = math.log(aspect)
    off = max(math.log(0.75) - log, log - math.log(1.4), 0.0)
    return max(0.0, 1 - off / 0.8)


def _close_ups(
    size: tuple[int, int],
    rects: Sequence[Rect],
    picture: float,
    details: Sequence[Crop],
    auto: AutoCrop | None,
) -> list[Window]:
    """The close-ups' windows: the owner's, then the interest analysis's,
    each away from the ones before (by the first window's shape; each
    keeps its centre and zoom in its own)."""
    if not rects:
        return []
    aspect = rects[0][2] / rects[0][3]
    zoom = detail_zoom(size, aspect, rects[0][2], picture)
    chosen = list(details[: len(rects)])
    if len(chosen) < len(rects):
        found = _auto(auto, aspect, [zoom] * len(rects))
        chosen += found[len(chosen) :]
    return [
        Window(rect, crop_box(size, rect[2] / rect[3], crop), "detail", crop)
        for rect, crop in zip(rects, chosen, strict=True)
    ]


def _nearly_its_shape(
    size: tuple[int, int],
    canvas: tuple[int, int],
    picture_crop: Crop | None,
    u: int,
    least: int,
    scale: float = 1.0,
) -> Plan:
    """A work of about the frame's shape: cut a little to open a strip for
    a turned caption (beside it) or a short one (below), or, where that
    would cut more, filling the screen with the caption on a card, wider
    where its letters are larger (``scale``)."""
    (iw, ih), (cw, ch) = size, canvas
    ratio = iw / ih
    beside = ratio <= cw / ch
    need = least + 2 * u
    opened_ratio = (cw - need) / ch if beside else cw / (ch - need)
    opened = 1 - min(ratio, opened_ratio) / max(ratio, opened_ratio)
    filled = 1 - min(ratio, cw / ch) / max(ratio, cw / ch)
    chosen = picture_crop or Crop()
    shown = picture_crop or WHOLE
    if opened < filled:
        if beside:
            main = (0, 0, cw - need, ch)
            text = Lettering((cw - need + u, u, least, ch - 2 * u), turned=True, brief=True)
        else:
            main = (0, 0, cw, ch - need)
            text = Lettering((u, ch - need + u, cw - 2 * u, least), brief=True)
        window = Window(main, crop_box(size, main[2] / main[3], chosen), "picture", shown)
        return Plan(Fit.DESCRIPTION, canvas, [window], texts=(text,))
    window = Window((0, 0, cw, ch), crop_box(size, cw / ch, chosen), "picture", shown)
    pad = round(min(cw, ch) * CARD_INSET)
    card = (cw - pad, ch - pad, round(cw * min(CARD_MAX_WIDTH * scale, 0.9)))
    return Plan(Fit.DESCRIPTION, canvas, [window], card_at=card)


def compose_plan(
    img: Image.Image | Sequence[Image.Image],
    plan: Plan,
    mat_color: tuple[int, int, int] = (255, 255, 255),
    fast: bool = False,
) -> FloatArray:
    """Linear RGB canvas: each window gets its part of the picture, resampled
    in linear light; the rest is ``mat_color`` (painted over later).

    ``img`` is one picture for all windows, or one per window (MULTI).
    ``fast`` resamples in sRGB instead, a little darker in fine detail but
    much quicker: for previews in the app."""
    cw, ch = plan.canvas
    out = np.empty((ch, cw, 3), dtype=np.float32)
    out[:] = u8_to_linear(np.array(mat_color, dtype=np.uint8))
    images = [img] * len(plan.windows) if isinstance(img, Image.Image) else list(img)
    for window, img in zip(plan.windows, images, strict=True):
        x, y, w, h = window.rect
        x0, y0, x1, y1 = window.box
        part = img.crop((round(x0), round(y0), round(x1), round(y1)))
        if fast:
            part = part.resize((w, h), Image.Resampling.LANCZOS)
        out[y : y + h, x : x + w] = resize_linear(part, (w, h))
    return out


def to_panel(canvas_pixels: np.ndarray, orientation: Orientation, rotation: int) -> np.ndarray:
    """Rotate a portrait canvas into the panel's native landscape framebuffer.

    ``rotation`` is the clockwise rotation (90 or 270) the frame was hung
    with; the image is turned the other way so it appears upright.
    """
    if orientation == Orientation.LANDSCAPE:
        return canvas_pixels
    k = 1 if rotation == 90 else -1  # np.rot90 rotates counter-clockwise
    return np.ascontiguousarray(np.rot90(canvas_pixels, k=k))
