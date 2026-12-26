"""A short description printed on the mat, like a museum wall text.

Title in serif (up to three lines), the artist and date below, a thin rule,
then the text, wrapped to the space: as many whole sentences as fit, an ellipsis only if
not even the first one does. Pure ink,
no anti-aliasing, like the caption.
"""

from __future__ import annotations

import re

import numpy as np
from PIL import Image, ImageDraw
from pydantic import BaseModel, Field

from .breaks import NBSP, bound
from .caption import Font, fit_text, font
from .layout import Lettering, Rect

MAX_BODY = 900  # characters worth considering; the space decides the rest
# Sizes and gaps as fractions of the canvas's short side; the body text is
# small, like a wall label, under a title and credit line that stand out.
TITLE_SIZE = 0.03
TITLE_LINES = 3  # a long title wraps; only a longer one ends in an ellipsis
META_SIZE = 0.021
BODY_SIZE = 0.015
MEASURE = 0.5  # widest line, about 70 characters of body text


class TextBlock(BaseModel):
    title: str = ""
    meta: list[str] = Field(default_factory=list)  # e.g. artist; date · medium
    body: str = ""
    #: Its letters over the main frame's, for their canvas: larger on a
    #: small frame, read from as near.
    scale: float = 1.0
    #: At most so many lines for each credit line: two in a narrow column.
    meta_lines: int = 1


def wrap(draw: ImageDraw.ImageDraw, text: str, fnt: Font, width: int) -> list[str]:
    """Lines of ``text`` at most ``width`` wide, broken only where Polish
    typesetting allows (``breaks.bound``: no "i" or "w" left at a line's end).
    A bound run wider than the line breaks between its words after all."""
    lines: list[str] = []
    line = ""
    for word in _words(text, draw, fnt, width):
        candidate = f"{line} {word}".strip()
        if draw.textlength(candidate, font=fnt) <= width:
            line = candidate
            continue
        if line:
            lines.append(line)
        fits = draw.textlength(word, font=fnt) <= width
        line = word if fits else fit_text(draw, word, fnt, width)
    if line:
        lines.append(line)
    return [each.replace(NBSP, " ") for each in lines]


def _words(text: str, draw: ImageDraw.ImageDraw, fnt: Font, width: int) -> list[str]:
    """The units a line breaks between: words, with the short ones bound."""
    words: list[str] = []
    for unit in re.split(r"[ \t\r\n]+", bound(text).strip()):
        if not unit:
            continue
        if NBSP in unit and draw.textlength(unit, font=fnt) > width:
            words.extend(unit.split(NBSP))  # wider than a line: binding gives way
        else:
            words.append(unit)
    return words


def _ellipsis(draw: ImageDraw.ImageDraw, line: str, fnt: Font, width: int) -> str:
    while line and draw.textlength(line.rstrip(" ,.;:") + " …", font=fnt) > width:
        line = line.rsplit(" ", 1)[0] if " " in line else line[:-1]
    # Nor an "i" or "w" just before the ellipsis.
    return re.sub(r" [aiouwzAIOUWZ]$", "", line.rstrip(" ,.;:")).rstrip(" ,.;:") + " …"


def sentences(text: str) -> list[str]:
    """Split after . ! ? when the next word starts with a capital (so "c. 1890"
    and "e.g. this" stay whole)."""
    out: list[str] = []
    for piece in re.split(r"(?<=[.!?])\s+", " ".join(text.split())):
        if out and not piece.lstrip("\"“(‘'")[:1].isupper():
            out[-1] += " " + piece
        else:
            out.append(piece)
    return out


def whole_sentences(draw: ImageDraw.ImageDraw, text: str, fnt: Font, width: int, lines: int) -> str:
    """The longest run of leading sentences that wraps into ``lines`` lines."""
    chosen: list[str] = []
    for sentence in sentences(text):
        if sum(map(len, chosen)) + len(sentence) > MAX_BODY:
            break
        if len(wrap(draw, " ".join([*chosen, sentence]), fnt, width)) > lines:
            break
        chosen.append(sentence)
    if chosen:
        return " ".join(chosen)
    return " ".join(text.split())[:MAX_BODY]  # not even one sentence fits: ellipsis


def brief(block: TextBlock) -> TextBlock:
    """The title and the credit on one line, no text below: a caption."""
    meta = " · ".join(m for m in block.meta if m)
    return TextBlock(title=block.title, meta=[meta] if meta else [], scale=block.scale)


def lettering_mask(canvas: tuple[int, int], lettering: Lettering, block: TextBlock) -> np.ndarray:
    """``block`` where ``lettering`` puts it: upright, or turned a quarter to
    read from the bottom up, in full or as a caption."""
    shown = brief(block) if lettering.brief else block
    if lettering.part == "head":
        shown = shown.model_copy(update={"body": ""})
    elif lettering.part == "body":
        shown = shown.model_copy(update={"title": "", "meta": []})
    # A caption: the title on one line across the strip and the credit under
    # it, never a title wrapped at the wall text's measure with the credit
    # pushed out (Mateusz 2026-12-21, "Odpłynięcie dygnitarza z Middelburga").
    caption = lettering.brief
    cw, ch = canvas
    x, y, w, h = lettering.rect
    if not lettering.turned and not caption:
        return text_block_mask(canvas, lettering.rect, shown)
    # Lines along the strip's length when turned; the sizes stay the canvas's.
    across, along = (w, h) if lettering.turned else (h, w)
    upright = _block(min(cw, ch), (along, across), (0, 0, along, across), shown, caption=caption)
    if caption:  # in the middle of its strip
        rows = np.flatnonzero(upright.any(axis=1))
        if rows.size:
            upright = np.roll(upright, (across - 1 - rows[-1] - rows[0]) // 2, axis=0)
    mask = np.zeros((ch, cw), dtype=bool)
    mask[y : y + h, x : x + w] = np.rot90(upright, k=1) if lettering.turned else upright
    return mask


def text_height(canvas: tuple[int, int], width: int, block: TextBlock) -> int:
    """How tall ``block`` is at ``width`` with room for all of it (to the
    canvas's height), its last line's descent included."""
    short, tall = min(canvas), max(canvas)
    mask = _block(short, (width, tall), (0, 0, width, tall), block)
    rows = np.flatnonzero(mask.any(axis=1))
    return int(rows[-1]) + 1 + round(short * 0.012) if rows.size else 0


def text_block_mask(canvas: tuple[int, int], rect: Rect, block: TextBlock) -> np.ndarray:
    return _block(min(canvas), canvas, rect, block)


def _block(
    short: int, size: tuple[int, int], rect: Rect, block: TextBlock, *, caption: bool = False
) -> np.ndarray:
    """The block's mask on an image of ``size``, its letters sized by the
    canvas's ``short`` side. A ``caption`` runs the whole width, its title
    on one line."""
    cw, ch = size
    x, y, w, h = rect
    short = round(short * block.scale)
    if not caption:
        w = min(w, round(short * MEASURE))
    title_font = font(round(short * TITLE_SIZE), "serif-bold")
    meta_font = font(round(short * META_SIZE), "sans")
    body_font = font(round(short * BODY_SIZE), "serif")
    img = Image.new("1", (cw, ch), 0)
    draw = ImageDraw.Draw(img)
    draw.fontmode = "1"
    bottom = y + h

    def step_of(fnt: Font, leading: float) -> int:
        return round((fnt.size if hasattr(fnt, "size") else 20) * leading)

    def lines_of(text: str, fnt: Font, limit: int, leading: float, cursor: int) -> int:
        step = step_of(fnt, leading)
        lines = wrap(draw, text, fnt, w)
        room = max(0, (bottom - cursor) // step)
        shown = lines[: min(limit, room)]
        if len(shown) < len(lines) and shown:
            shown[-1] = _ellipsis(draw, shown[-1], fnt, w)
        for line in shown:
            draw.text((x, cursor), line, font=fnt, fill=1)
            cursor += step
        return cursor

    cursor = y
    if block.title:
        cursor = lines_of(block.title, title_font, 1 if caption else TITLE_LINES, 1.2, cursor)
        cursor += round(short * 0.007)
    for line in block.meta:
        if line:
            cursor = lines_of(line, meta_font, block.meta_lines, 1.4, cursor)
    rule = max(2, round(short * 0.001))
    if block.body and cursor + rule + round(short * 0.03) < bottom:
        if block.title or block.meta:  # else it stands beside them
            cursor += round(short * 0.008)
            draw.rectangle([x, cursor, x + round(w * 0.12), cursor + rule - 1], fill=1)
            cursor += rule + round(short * 0.01)
        room = max(0, (bottom - cursor) // step_of(body_font, 1.42))
        body = whole_sentences(draw, block.body, body_font, w, room)
        lines_of(body, body_font, room, 1.42, cursor)
    return np.asarray(img, dtype=bool)
