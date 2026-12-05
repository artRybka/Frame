"""even.py <build>/even [photo.npy x0 y0 … (the work's 8, its frame's 8, a chart's 8; -1s for none)]: the
core's reading of the room's light by the wall about a work and its taking of it out (`scan_even.cpp`)
against the server's `imaging/evenness.py`: on made-up walls, and on a real photograph where one is given
(rows × columns × 3 of 8 bits; his photographs stay off the repo).
Run from `server/`: `uv run python ../core/scan/tools/even.py <build>/even`."""
import subprocess, sys, time
from pathlib import Path

import numpy as np

sys.path.insert(0, "tests")
import test_evenness as made
from frame_server.imaging import evenness

binary = sys.argv[1]
shm = Path("/dev/shm/even")
shm.mkdir(exist_ok=True)


def run(*args):
    return subprocess.run([binary, *map(str, args)], capture_output=True, text=True, check=True).stdout


def flat(quad):
    return [-1.0] * 8 if quad is None else [float(v) for p in quad for v in p]


def numbers(field):
    return [*field.at, *field.light, *field.red, *field.blue]


scenes = {name: make() for name, make in made.SCENES.items()}
if len(sys.argv) > 2:
    given = [float(v) for v in sys.argv[3:27]]
    quads = [None if given[i] < 0 else [(given[i + 2 * k], given[i + 2 * k + 1]) for k in range(4)] for i in (0, 8, 16)]
    scenes["given"] = (np.load(sys.argv[2]), *quads)
worst = 0.0
for label, (photo, work, surround, chart) in scenes.items():
    want = evenness.find(photo, work, surround, chart)
    np.save(shm / "p.npy", np.ascontiguousarray(photo))
    began = time.perf_counter()
    said = run("find", shm / "p.npy", *flat(work), *flat(surround), *flat(chart)).split()
    took = time.perf_counter() - began
    got = None if said[0] == "0" else [float(v) for v in said[4:-1]]
    if want is None or got is None:
        print(f"{label:16s} python {'none' if want is None else 'found'}, core {'none' if got is None else 'found'}")
        worst = max(worst, 0.0 if (want is None) == (got is None) else 1.0)
        continue
    apart = float(np.abs(np.array(numbers(want)) - np.array(got)).max())
    worst = max(worst, apart, 0.0 if int(want.border) == int(said[-1]) else 1.0)
    print(f"{label:16s} border {int(want.border)}/{said[-1]} sides {want.sides}/{said[2]} spread {want.spread}/{said[3]} "
          f"left {want.left}/{said[1]}, "
          f"field apart {apart:.1e}, {took:.2f} s")
    began = time.perf_counter()
    run("apply", shm / "p.npy", *numbers(want))
    took = time.perf_counter() - began
    mine = np.load(shm / "p.npy").astype(int)
    truth = evenness.apply(photo, want).astype(int)
    print(f"{'':16s} apply: {(mine != truth).mean():.1e} differ, most {np.abs(mine - truth).max()}, {took:.2f} s")
    worst = max(worst, float(np.abs(mine - truth).max()) > 1 or float((mine != truth).mean()) > 1e-3)
print("the two agree" if worst < 5e-6 else f"THE TWO DIFFER ({worst})")
