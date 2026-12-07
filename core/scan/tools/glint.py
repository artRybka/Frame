"""glint.py <build>/glint [photo.npy [x0 y0 … (the work's 8)]]: the core's taking of a canvas's sparks out
of a scan (`scan_glint.cpp`) against the server's `imaging/glints.py`: on made-up paintings, and on a real
photograph where one is given (rows × columns × 3 of 8 bits; his photographs stay off the repo).
Run from `server/`: `uv run python ../core/scan/tools/glint.py <build>/glint`."""
import subprocess, sys, time
from pathlib import Path

import numpy as np

sys.path.insert(0, "tests")
import test_glints as made
from frame_server.imaging import glints

binary = sys.argv[1]
shm = Path("/dev/shm/glint")
shm.mkdir(exist_ok=True)


def run(*args):
    return subprocess.run([binary, *map(str, args)], capture_output=True, text=True, check=True).stdout


scenes = {name: make() for name, make in made.SCENES.items()}
if len(sys.argv) > 2:
    given = [float(v) for v in sys.argv[3:11]]
    work = [[given[2 * k], given[2 * k + 1]] for k in range(4)] if len(given) == 8 else None
    scenes["given"] = (np.load(sys.argv[2]), work, glints.LENGTH)
worst = 0
for label, (photo, work, length) in scenes.items():
    began = time.perf_counter()
    truth = glints.apply(photo, work, length)
    python = time.perf_counter() - began
    np.save(shm / "p.npy", np.ascontiguousarray(photo))
    began = time.perf_counter()
    run("apply", shm / "p.npy", length, *([v for p in work for v in p] if work else ["-"]))
    took = time.perf_counter() - began
    mine = np.load(shm / "p.npy")
    differ = int(np.abs(mine.astype(int) - truth.astype(int)).max())
    print(f"{label:10s} {photo.shape[0]}×{photo.shape[1]} length {length}: changed {(truth != photo).any(axis=2).mean():.4f}, "
          f"{(mine != truth).mean():.1e} differ, most {differ}; core {took:.2f} s, python {python:.2f} s")
    worst = max(worst, differ)
for pixels, mm in ((4800, 0), (4800, 300), (4800, 400), (4800, 600), (4800, 2000), (6000, 150), (3100, 777)):
    want = glints.length(pixels, mm or None)
    got = int(run("length", pixels, mm))
    print(f"length {pixels} px, {mm} mm: {want}/{got}")
    worst = max(worst, abs(want - got))
print("OK" if worst == 0 else f"OFF by {worst}")
sys.exit(0 if worst == 0 else 1)
