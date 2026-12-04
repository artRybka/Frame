#!/usr/bin/env python3
"""The biggest stack frames of the app's functions, in a Release build.

An optimised SwiftUI body can keep every step of a long chain of modifiers on
the stack at once: in 1.145.524 opening Ramka took more than the main
thread's stack ("Thread stack size exceeded", NowView's body), and a Debug
build on the simulator, with eight times the stack, never showed it. There
it was a chain of frames of 15 to 67 KB, some 300 KB in all (copies of a
3.5 KB `PlayerView` on every read); boxed, the biggest frame of the app is
some 30 KB. A frame over 48 KB is a chain like that one starting: the
archive is stopped before it reaches TestFlight.

On arm64 a function with a frame over a page probes it first: the size in
bytes into x9 (``mov``, ``movk`` for the high bits), ``bl ___chkstk_darwin``
(which walks down from sp by x9, a page at a time: the crash's own bytes).
x15 holding the size over 16 is the other convention, kept just in case.

    stack-frames.py Frame.app/Frame [--dsym Frame.app.dSYM/Contents/Resources/DWARF/Frame] [--limit 49152] [--warn 32768]
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys

MOV = re.compile(r"\bmov[z]?\s+[xw](9|15),\s*#(0x[0-9a-f]+|\d+)(?:,\s*lsl\s*#(\d+))?")
MOVK = re.compile(r"\bmovk\s+[xw](9|15),\s*#(0x[0-9a-f]+|\d+),\s*lsl\s*#(\d+)")
ADDRESS = re.compile(r"^([0-9a-f]{8,16})\s")
# Another write of x9 or x15 (a size from a value witness, `mov x9, x8`):
# the constant held before is no longer the probe's.
WRITTEN = re.compile(r"^[0-9a-f]{8,16}\s+([a-z][a-z0-9.]*)\s+[xw](9|15)\b")
NOT_WRITES = ("str", "stp", "stur", "cmp", "cmn", "tst", "ccmp", "cbz", "cbnz", "tbz", "tbnz", "prfm")


def frames(binary: str) -> list[tuple[int, str, int]]:
    """(size, function, address of the probe) for every probe of a constant size."""
    text = subprocess.run(
        ["otool", "-arch", "arm64", "-tvV", binary], capture_output=True, text=True, check=True
    ).stdout
    found: list[tuple[int, str, int]] = []
    function = "?"
    held: dict[str, int] = {}
    for line in text.splitlines():
        if line and not line[0].isspace() and line.endswith(":") and not ADDRESS.match(line):
            # A symbol; a stripped binary has none, only its path.
            function, held = (line[:-1] if line.startswith("_") else "?"), {}
            continue
        if "___chkstk_darwin" in line:
            # `bl ___chkstk_darwin`, or `ldr x16, <___chkstk_darwin>` then `blr x16`.
            if "9" in held or "15" in held:
                size = held["9"] if "9" in held else held["15"] * 16
                address = ADDRESS.match(line)
                found.append((size, function, int(address.group(1), 16) if address else 0))
            held = {}
        elif m := MOV.search(line):
            held[m.group(1)] = int(m.group(2), 0) << int(m.group(3) or 0)
        elif (m := MOVK.search(line)) and m.group(1) in held:
            shift = int(m.group(3))
            held[m.group(1)] = (held[m.group(1)] & ~(0xFFFF << shift)) | (int(m.group(2), 0) << shift)
        elif (m := WRITTEN.match(line)) and not m.group(1).startswith(NOT_WRITES):
            held.pop(m.group(2), None)
        elif re.search(r"\sblr?\s", line) or re.search(r"\sbr\s", line):
            held = {}  # a call: x9 and x15 are anyone's after it
    return sorted(found, reverse=True)


def named(rows: list[tuple[int, str, int]], dsym: str | None) -> list[str]:
    """The functions' names, from the dSYM where the binary is stripped."""
    names = [function for _, function, _ in rows]
    stripped = [i for i, (_, function, address) in enumerate(rows) if function == "?" and address]
    if dsym and os.path.exists(dsym) and stripped:
        out = subprocess.run(
            ["xcrun", "atos", "-arch", "arm64", "-o", dsym, *[hex(rows[i][2]) for i in stripped]],
            capture_output=True, text=True,
        ).stdout.splitlines()
        for i, name in zip(stripped, out):
            names[i] = name
    return names


def ours(name: str) -> bool:
    """The app's Swift: a mangled name, or atos's answer with a Swift file.
    The vendored C++ (OpenCV) and Go (Tailscale) run off the main thread,
    in stacks of their own. Unnamed (no dSYM) counts as the app's."""
    return name == "?" or name.startswith(("_$s", "$s")) or ".swift:" in name


def demangled(names: list[str]) -> list[str]:
    out = subprocess.run(
        ["xcrun", "swift-demangle", "--simplified"], input="\n".join(names), capture_output=True, text=True
    ).stdout.splitlines()
    return out if len(out) == len(names) else names


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("binary")
    parser.add_argument("--dsym", help="the DWARF file in Frame.app.dSYM, for a stripped binary")
    parser.add_argument("--limit", type=int, default=48 * 1024, help="a bigger frame of the app stops the build")
    parser.add_argument("--warn", type=int, default=32 * 1024, help="a bigger frame of the app is pointed out")
    parser.add_argument("--top", type=int, default=40)
    args = parser.parse_args()

    try:
        rows = frames(args.binary)
    except (OSError, subprocess.CalledProcessError) as error:
        # The check's own failure never stops a release.
        print(f"::warning::stack frames not read: {error}")
        return 0
    if not rows:
        print("::warning::no probed stack frames found: is it an arm64 binary? (otool's listing changed?)")
        return 0
    # Everything over the warning named, and the biggest beside it.
    shown = rows[: max(args.top, sum(size > args.warn for size, _, _ in rows))]
    names = named(shown, args.dsym)
    readable = demangled(names)
    over = 0
    for (size, _, _), name, read in zip(shown, names, readable):
        mark = ""
        if size > args.warn:
            mark = "  (not the app's Swift)" if not ours(name) else (
                "  <-- over the limit" if size > args.limit else "  <-- big"
            )
        print(f"{size / 1024:8.1f} KB  {read}{mark}")
        if ours(name) and size > args.warn:
            kind = "error" if size > args.limit else "warning"
            print(f"::{kind}::stack frame of {size // 1024} KB: {read}")
            over += size > args.limit
    if over:
        print(
            f"\n{over} frame(s) of the app over {args.limit // 1024} KB: the phone's main thread has 1 MB.\n"
            "A big value copied on every read (a struct of kilobytes behind a computed property) is the\n"
            "usual cause: keep its big fields on the heap (`@Boxed`), or break the view up.",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
