"""Draws a series of trial sheets for a further frame here and hands them
to the server one after another, each as the frame takes the one before
it: a slide a question, two ways side by side, for him to answer by the
slide's number (Mateusz 2026-12-23 00:02 UTC: "przygotuj serię slajdów z
porównaniem 2 opcji. Obrazy na ramce poziomo, jeden obok drugiego. Tak
dobierz testy i porównania żeby dojść do perfekcji").

    uv run python scripts/frame_series.py http://nas:8099 Korytarz \\
        slides.json --token-file ~/.config/frame/nas-token \\
        --out /tmp/series --send

``slides.json`` is a list of slides, each

    {"rows": [{"work": "rijks:200108371"},
              {"work": "rijks:200108371", "part": [0.5, 0.3, 2]}],
     "ways": ["glow", "glow+lights=0.2"]}

A row is a work of the library (``work``) or a test pattern
(``pattern``: ``frames/pattern.py``'s ``KINDS``); ``part``: only the
part about that x and y of it, so many times nearer (``given.detail``).
The ways as ``inked.spec`` reads them. One row in one way is that work
whole, as the frame would show it kept that way (``given.sheet``): what
he chose, to be looked at before it is kept.
Every sheet has its number in the series at its head.

All are drawn first, into ``--out`` (``NN/sheet.bmp``, ``seen.jpg`` as
the inks show it, ``own.jpg`` in the pictures' own colours). With
``--send`` the first (``--first``) is handed over at once and each next
one once the frame has taken the one before: his button on a sheet then
brings the next. It ends when the last was taken or ``--hours`` have
passed. The token is read from its file and never printed.
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from collections.abc import Sequence
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

import httpx

from frame_server.frames import given, inked, pattern
from frame_server.frames.models import FrameDrawing, FrameView

#: How often the frame's state is asked for, and how long a sheet taken
#: is left alone before the next is put to wait (the frame asks twice in
#: one waking: the second question is to get the same sheet), seconds.
ASK_EVERY, SETTLE = 10, 20


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("server", help="the server's address, e.g. http://nas:8099")
    parser.add_argument("frame", help="the frame's name or id")
    parser.add_argument("slides", type=Path, help="the series, a JSON list")
    parser.add_argument("--token-file", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True, help="a folder for the sheets")
    parser.add_argument("--send", action="store_true", help="hand the sheets to the server")
    parser.add_argument("--first", type=int, default=1, help="the slide to begin sending at")
    parser.add_argument("--hours", type=float, default=30.0, help="how long to wait for him")
    args = parser.parse_args(argv)
    slides = json.loads(args.slides.read_text())
    for slide in slides:
        for way in slide["ways"]:
            inked.spec(way)  # a wrong one is said before anything is fetched
    token = args.token_file.expanduser().read_text().strip()
    with httpx.Client(
        base_url=args.server.rstrip("/"),
        headers={"Authorization": f"Bearer {token}"},
        timeout=120,
    ) as api:
        view = _view(api, args.frame)
        if view is None:
            print(f"no one frame called {args.frame!r}", file=sys.stderr)
            return 2
        files = _drawn(api, view, slides, args.out)
        if not args.send:
            return 0
        ends = time.monotonic() + args.hours * 3600
        for number in range(args.first, len(files) + 1):
            after = FrameView.model_validate(
                _json(
                    api.post(
                        f"/api/frames/{view.frame.id}/given",
                        content=files[number - 1],
                        headers={"Content-Type": "image/bmp"},
                    )
                )
            )
            waits = after.waiting_picture
            _say(f"slide {number}/{len(files)} waits for the frame ({waits})")
            while True:
                if time.monotonic() > ends:
                    _say(f"gave up waiting at slide {number}")
                    return 1
                time.sleep(ASK_EVERY)
                try:
                    now = _view(api, view.frame.id)
                except (httpx.HTTPError, SystemExit) as error:
                    _say(f"the server did not answer ({error}); asking again")
                    continue
                if now is None:
                    continue
                if now.picture == waits:
                    _say(f"slide {number} is on the frame")
                    break
                if now.waiting_picture != waits:
                    # Something else was put in its place (the app, another sheet).
                    _say(f"slide {number} no longer waits; the series ends here")
                    return 1
            if number < len(files):
                time.sleep(SETTLE)
        _say("the last slide was taken")
    return 0


def _drawn(
    api: httpx.Client, view: FrameView, slides: list[dict[str, Any]], out: Path
) -> list[bytes]:
    """Every slide's panel file, drawn and written into ``out``."""
    drawings: dict[str, FrameDrawing] = {}
    pictures: dict[str, bytes] = {}

    def drawing(item_id: str) -> FrameDrawing:
        if item_id not in drawings:
            at = f"/api/frames/{view.frame.id}/drawing/{item_id}"
            drawings[item_id] = FrameDrawing.model_validate(_json(api.get(at)))
        return drawings[item_id]

    def picture(item_id: str) -> bytes:
        if item_id not in pictures:
            got = api.get(f"/api/frames/{view.frame.id}/drawing/{item_id}/original")
            got.raise_for_status()
            pictures[item_id] = got.content
        return pictures[item_id]

    named = [row["work"] for slide in slides for row in _rows(slide) if "work" in row]
    if not named and view.current is None:
        raise SystemExit("no work named and the frame shows none: one is needed to draw by")
    base = drawing(str(named[0]) if named or view.current is None else view.current.id)
    files = []
    for number, slide in enumerate(slides, start=1):
        works: list[given.Work] = []
        for row in _rows(slide):
            part = row.get("part")
            if "work" in row:
                how, data = drawing(str(row["work"])), picture(str(row["work"]))
            else:
                how, data = given.whole(base), pattern.png(base.canvas, str(row["pattern"]))
            if part is not None:
                x, y, zoom = (float(v) for v in part)
                how = given.detail(how, x, y, zoom)
            works.append((data, how))
        ways = [str(way) for way in slide["ways"]]
        made = given.sheet(view.frame, works, ways, titled=f"{number}/{len(slides)}")
        data = given.file(made, works[0][1])
        folder = out / f"{number:02d}"
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "sheet.bmp").write_bytes(data)
        made.simulated().save(folder / "seen.jpg", quality=92)
        (folder / "own.jpg").write_bytes(made.original_jpeg(92))
        _say(f"slide {number}/{len(slides)} drawn: {' | '.join(ways)}")
        files.append(data)
    return files


def _rows(slide: dict[str, Any]) -> list[dict[str, Any]]:
    rows = slide["rows"]
    assert isinstance(rows, list) and 1 <= len(rows) <= inked.TRIAL_WORKS, "one to three rows"
    return rows


def _view(api: httpx.Client, frame: str) -> FrameView | None:
    frames = [FrameView.model_validate(view) for view in _json(api.get("/api/frames"))]
    found = [v for v in frames if frame in (v.frame.id, v.frame.name)]
    return found[0] if len(found) == 1 else None


def _say(text: str) -> None:
    print(f"{datetime.now(UTC):%H:%M:%S}Z {text}", flush=True)


def _json(answer: httpx.Response) -> Any:
    if answer.status_code >= 400:
        raise SystemExit(f"{answer.request.url.path}: {answer.status_code} {answer.text[:300]}")
    return answer.json()


if __name__ == "__main__":
    sys.exit(main())
