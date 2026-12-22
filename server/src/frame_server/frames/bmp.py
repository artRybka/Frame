"""The one picture file an OpenPaper shows as it comes.

Its firmware puts a BMP on the panel pixel for pixel only when it is
4 bits a pixel, uncompressed, of the panel's own size and written from the
top (a negative height): each half byte is then an ink's code, the left
pixel in the high half. Anything else (another size, a JPEG, a BMP from the
bottom up) it dithers again by itself against the inks' nominal colours,
without a word (``processHttpDownload``, ``epaper_display.cpp``). The head
is the one its maker's own page writes (``web/src/app.js`` ``buildBmp``).
"""

from __future__ import annotations

import struct

import numpy as np

from ..imaging.palette import Palette
from .kinds import INK_CODES, Kind

HEAD = 14 + 40 + 16 * 4  # file header, info header, sixteen colours
_PER_METRE = 2835  # 72 dpi, as the maker's page says
#: What a picture viewer shows each code as (the firmware goes by the code).
_SHOWN = {0: (0, 0, 0), 1: (0, 0, 255), 2: (0, 255, 0), 3: (255, 0, 0)} | {
    5: (255, 255, 0),
    6: (255, 255, 255),
}


def codes(palette: Palette) -> np.ndarray:
    """The firmware's code of each of ``palette``'s inks, by its index."""
    unknown = [name for name in palette.names if name not in INK_CODES]
    if unknown:
        raise ValueError(f"not inks of an OpenPaper: {unknown}")
    return np.array([INK_CODES[name] for name in palette.names], dtype=np.uint8)


def encode(indices: np.ndarray, palette: Palette) -> bytes:
    """``indices`` (height × width, into ``palette``) as the panel's file:
    its shape is to be the panel's as its controller reads it."""
    height, width = indices.shape
    if width % 2:
        raise ValueError("an odd width does not fill its bytes")
    row = width // 2
    if row % 4:
        raise ValueError("rows of a BMP are whole 32-bit words")
    inks = codes(palette)[indices]
    packed = (inks[:, 0::2] << 4) | inks[:, 1::2]
    size = HEAD + row * height
    table = bytearray(16 * 4)
    for code, (r, g, b) in _SHOWN.items():
        table[code * 4 : code * 4 + 4] = bytes((b, g, r, 0))
    head = struct.pack("<2sIHHI", b"BM", size, 0, 0, HEAD) + struct.pack(
        "<IiiHHIIiiII", 40, width, -height, 1, 4, 0, row * height, _PER_METRE, _PER_METRE, 16, 16
    )
    return head + bytes(table) + packed.astype(np.uint8).tobytes()


def decode(data: bytes) -> np.ndarray:
    """The inks' codes of a file made by :func:`encode` (height × width)."""
    if data[:2] != b"BM":
        raise ValueError("not a BMP")
    offset = struct.unpack_from("<I", data, 10)[0]
    width, height, _, bits, compression = struct.unpack_from("<iiHHI", data, 18)
    if bits != 4 or compression != 0 or height >= 0:
        raise ValueError("not the panel's file: 4 bits, uncompressed, from the top")
    height = -height
    flat = np.frombuffer(data, dtype=np.uint8, count=width // 2 * height, offset=offset)
    packed = flat.reshape(height, width // 2)
    out = np.empty((height, width), dtype=np.uint8)
    out[:, 0::2] = packed >> 4
    out[:, 1::2] = packed & 0x0F
    return out


def checked(data: bytes, kind: Kind) -> np.ndarray:
    """The inks' codes (height × width) of a file handed in for a panel of
    ``kind``, drawn away from the server (``ExtraFrames.give``).
    ValueError: not that panel's file, which its firmware would dither
    again its own way without a word."""
    width, height = kind.native
    if len(data) != HEAD + width // 2 * height:
        raise ValueError(f"not a 4-bit BMP of {width} × {height}")
    try:
        found = decode(data)
    except struct.error as err:
        raise ValueError(str(err)) from err
    if found.shape != (height, width):
        raise ValueError(f"{found.shape[1]} × {found.shape[0]}, not {width} × {height}")
    inks = [INK_CODES[name] for name in kind.palette.names]
    if not np.isin(found, inks).all():
        raise ValueError("codes that are none of the panel's inks")
    return found
