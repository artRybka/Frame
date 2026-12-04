#!/usr/bin/env python3
"""The biggest stack frames of the app's functions, in a Release build.

An optimised SwiftUI body can keep every step of a long chain of modifiers on
the stack at once: in 1.145.524 opening Ramka took more than the main
thread's stack ("Thread stack size exceeded", NowView's body), and a Debug
build on the simulator, with eight times the stack, never showed it. A
frame this big is a crash waiting on the phone: the archive is stopped
before it reaches TestFlight.

On arm64 a function with a frame over a page probes it first:
``mov x15, #(size / 16)`` (``movk`` for the high bits), ``bl ___chkstk_darwin``.

    stack-frames.py Frame.app/Frame [--dsym Frame.app.dSYM] [--limit 131072] [--top 25]
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys

MOV = re.compile(r"\bmov[z]?\s+x15,\s*#(0x[0-9a-f]+|\d+)(?:,\s*lsl\s*#(\d+))?")
MOVK = re.compile(r"\bmovk\s+x15,\s*#(0x[0-9a-f]+|\d+),\s*lsl\s*#(\d+)")
ADDRESS = re.compile(r"^([0-9a-f]{8,16})\s")


def frames(binary: str) -> list[tuple[int, str, int]]:
    """(size, function, address of the probe) for every probed frame."""
    text = subprocess.run(
        ["otool", "-arch", "arm64", "-tvV", binary], capture_output=True, text=True, check=True
    ).stdout
    found: list[tuple[int, str, int]] = []
    function = "?"
    x15: int | None = None
    for line in text.splitlines():
        if line and not line[0].isspace() and line.endswith(":") and not ADDRESS.match(line):
            # A symbol; a stripped binary has none, only its path.
            function, x15 = (line[:-1] if line.startswith("_") else "?"), None
            continue
        if m := MOV.search(line):
            x15 = int(m.group(1), 0) << int(m.group(2) or 0)
        elif (m := MOVK.search(line)) and x15 is not None:
            shift = int(m.group(2))
            x15 = (x15 & ~(0xFFFF << shift)) | (int(m.group(1), 0) << shift)
        elif "___chkstk_darwin" in line and x15 is not None:
            address = ADDRESS.match(line)
            found.append((x15 * 16, function, int(address.group(1), 16) if address else 0))
            x15 = None
    return sorted(found, reverse=True)


def named(rows: list[tuple[int, str, int]], dsym: str | None) -> list[str]:
    """The functions' names, from the dSYM where the binary is stripped."""
    names = [function for _, function, _ in rows]
    stripped = [i for i, (_, function, address) in enumerate(rows) if function == "?" and address]
    if dsym and stripped:
        out = subprocess.run(
            ["xcrun", "atos", "-arch", "arm64", "-o", dsym, *[hex(rows[i][2]) for i in stripped]],
            capture_output=True, text=True,
        ).stdout.splitlines()
        for i, name in zip(stripped, out):
            names[i] = name
    demangled = subprocess.run(
        ["xcrun", "swift-demangle", "--simplified"], input="\n".join(names), capture_output=True, text=True
    ).stdout.splitlines()
    return demangled if len(demangled) == len(names) else names


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("binary")
    parser.add_argument("--dsym", help="the DWARF file in Frame.app.dSYM, for a stripped binary")
    parser.add_argument("--limit", type=int, default=128 * 1024, help="the biggest frame allowed, in bytes")
    parser.add_argument("--top", type=int, default=25)
    args = parser.parse_args()

    rows = frames(args.binary)
    if not rows:
        print("no probed frames found: is it an arm64 binary?", file=sys.stderr)
        return 2
    names = named(rows[: args.top], args.dsym)
    for (size, _, _), name in zip(rows, names):
        mark = "  <-- over the limit" if size > args.limit else ""
        print(f"{size / 1024:8.1f} KB  {name}{mark}")
    over = [size for size, _, _ in rows if size > args.limit]
    if over:
        print(
            f"\n{len(over)} frame(s) over {args.limit // 1024} KB: the phone's main thread has 1 MB.\n"
            "Break the view up (a view of its own, or a part type-erased in a function of its own).",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
