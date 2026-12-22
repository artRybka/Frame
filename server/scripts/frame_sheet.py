"""Draws a trial's sheet for a further frame here and hands it to the
server (``frame_server/frames/given.py``): a look is tried on the frame
with the code as this checkout has it, and the server needs no release
for it.

    uv run python scripts/frame_sheet.py http://nas:8099 Korytarz \\
        --token-file ~/.config/frame/nas-token \\
        --work rijks:200108371 --work mnw:443146 \\
        "mid:0,0/0.012,0/0.006,-0.012" "mid:0,0/0.012,0/0.006,-0.012:-0.4,0.5,0" \\
        --out /tmp/sheet --send

The frame by its name or id. ``--work``: up to three (none: the work the
frame shows); several are a row each, the ways side by side. Each way as
``inked.spec`` reads it; one work in one way is that work whole. In
``--out`` it leaves the panel's file (``sheet.bmp``), about how the inks
show it (``seen.jpg``) and the same sheet in the works' own colours to
look at beside the frame (``own.jpg``). ``--pattern``: the test pattern
(``frames/pattern.py``) as the first of the works, drawn as the first
work named is but whole. Without ``--send`` nothing reaches the frame.
The token is read from its file and never printed.
"""

from __future__ import annotations

import argparse
import sys
from collections.abc import Sequence
from pathlib import Path

import httpx

from frame_server.frames import given, inked, pattern
from frame_server.frames.models import FrameDrawing, FrameView


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("server", help="the server's address, e.g. http://nas:8099")
    parser.add_argument("frame", help="the frame's name or id")
    parser.add_argument("ways", nargs="+", help="what each field is drawn as (inked.spec)")
    parser.add_argument("--token-file", type=Path, required=True)
    parser.add_argument("--work", action="append", default=[], help="a work's id")
    parser.add_argument("--pattern", action="store_true", help="the test pattern first")
    parser.add_argument("--out", type=Path, help="a folder for the sheet's files")
    parser.add_argument("--send", action="store_true", help="hand the sheet to the server")
    args = parser.parse_args(argv)
    for way in args.ways:
        inked.spec(way)  # a wrong one is said before anything is fetched
    token = args.token_file.expanduser().read_text().strip()
    with httpx.Client(
        base_url=args.server.rstrip("/"),
        headers={"Authorization": f"Bearer {token}"},
        timeout=120,
    ) as api:
        frames = [FrameView.model_validate(view) for view in _json(api.get("/api/frames"))]
        found = [v for v in frames if args.frame in (v.frame.id, v.frame.name)]
        if len(found) != 1:
            print(f"no one frame called {args.frame!r}", file=sys.stderr)
            return 2
        view = found[0]
        ids = args.work or ([view.current.id] if view.current is not None else [])
        if not ids:
            print("the frame shows no work: say which with --work", file=sys.stderr)
            return 2
        works = []
        for item_id in ids[: inked.TRIAL_WORKS - args.pattern]:
            at = f"/api/frames/{view.frame.id}/drawing/{item_id}"
            drawing = FrameDrawing.model_validate(_json(api.get(at)))
            picture = api.get(f"{at}/original")
            picture.raise_for_status()
            works.append((picture.content, drawing))
        if args.pattern:
            works.insert(0, (pattern.png(works[0][1].canvas), given.whole(works[0][1])))
        made = given.sheet(view.frame, works, args.ways)
        data = given.file(made, works[0][1])
        if args.out is not None:
            args.out.mkdir(parents=True, exist_ok=True)
            (args.out / "sheet.bmp").write_bytes(data)
            made.simulated().save(args.out / "seen.jpg", quality=92)
            (args.out / "own.jpg").write_bytes(made.original_jpeg(92))
        print(f"{view.frame.name}: {', '.join(ids)} drawn as {', '.join(args.ways)}")
        if args.send:
            after = FrameView.model_validate(
                _json(
                    api.post(
                        f"/api/frames/{view.frame.id}/given",
                        content=data,
                        headers={"Content-Type": "image/bmp"},
                    )
                )
            )
            print(f"given: {after.waiting_what} waits for the frame ({after.waiting_picture})")
    return 0


def _json(answer: httpx.Response) -> object:
    if answer.status_code >= 400:
        raise SystemExit(f"{answer.request.url.path}: {answer.status_code} {answer.text[:300]}")
    return answer.json()


if __name__ == "__main__":
    sys.exit(main())
