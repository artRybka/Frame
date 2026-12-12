"""Draws the flags of Szukaj's countries into the app's assets.

The countries and their flags are the server's (`library/countries.py`);
the flags themselves are the `flag-icons` package's square ones (MIT,
https://github.com/lipis/flag-icons). Run from `server/` after a country or
its flag changes:

    npm pack flag-icons && tar xzf flag-icons-*.tgz
    uv run --with cairosvg python ../ios/scripts/make-flags.py package/flags/1x1

Each flag is a square PNG named `flag-<country key>`, drawn round by the
app (`CountryFlag`); a country of two flags ("nl|be", the old Low
Countries) is cut corner to corner, the first above.
"""

from __future__ import annotations

import io
import json
import sys
from pathlib import Path

import cairosvg
from PIL import Image, ImageDraw

from frame_server.library.countries import COUNTRIES

#: Pixels a side: a 22 pt mark at 3×, and some to spare.
SIDE = 96
ASSETS = Path(__file__).resolve().parents[1] / "Frame/Resources/Assets.xcassets/Flags"


def square(svgs: Path, code: str) -> Image.Image:
    png = cairosvg.svg2png(url=str(svgs / f"{code}.svg"), output_width=SIDE, output_height=SIDE)
    return Image.open(io.BytesIO(png)).convert("RGB")


def drawn(svgs: Path, flag: str) -> Image.Image:
    codes = flag.split("|")
    if len(codes) == 1:
        return square(svgs, codes[0])
    first, second = square(svgs, codes[0]), square(svgs, codes[1])
    mask = Image.new("L", (SIDE, SIDE), 0)
    ImageDraw.Draw(mask).polygon([(0, 0), (SIDE, 0), (0, SIDE)], fill=255)
    second.paste(first, (0, 0), mask)
    ImageDraw.Draw(second).line((SIDE, 0, 0, SIDE), fill=(255, 255, 255), width=3)
    return second


def main(svgs: Path) -> None:
    ASSETS.mkdir(parents=True, exist_ok=True)
    (ASSETS / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n"
    )
    for country in COUNTRIES:
        if not country.flag:
            continue
        name = f"flag-{country.key}"
        folder = ASSETS / f"{name}.imageset"
        folder.mkdir(exist_ok=True)
        drawn(svgs, country.flag).save(folder / f"{name}.png", optimize=True)
        contents = {
            "images": [{"filename": f"{name}.png", "idiom": "universal"}],
            "info": {"author": "xcode", "version": 1},
        }
        (folder / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
