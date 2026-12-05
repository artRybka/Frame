"""raw.py <build>/raw [light.npy]: the core's reading of a colour chart in the sensor's light, its putting
of that light right, its brightness and its way for the side photographs (`scan_raw.cpp`) against the
server's `imaging/rawchart.py` and `imaging/brightness.py`: on drawn charts in a made-up sensor's light,
and on a real one where `light.npy` is given (rows × columns × 3 floats; his ProRAW stays off the repo).
Run from `server/`: `uv run python ../core/scan/tools/raw.py <build>/raw`."""
import subprocess, sys, time
from pathlib import Path

import numpy as np

sys.path.insert(0, "tests")
import test_colorchecker as drawn
import test_rawchart as sensed
from frame_server.imaging import brightness, colorchecker, rawchart

binary = sys.argv[1]
shm = Path("/dev/shm/raw")
shm.mkdir(exist_ok=True)
rng = np.random.default_rng(3)


def run(*args):
    return subprocess.run([binary, *map(str, args)], capture_output=True, text=True, check=True).stdout


def found(light):
    np.save(shm / "l.npy", np.ascontiguousarray(light, np.float32))
    began = time.perf_counter()
    said = run("find", shm / "l.npy").split()
    took = time.perf_counter() - began
    if said[0] == "0":
        return None, took
    m = np.array(list(map(float, said[3:15]))).reshape(3, 4)
    return (float(said[1]), int(said[2]), m), took


lights = {
    "drawn": sensed._sensed(drawn._scene(drawn._board(colorchecker.REFERENCE))),
    "drawn, veiled": sensed._sensed(drawn._scene(drawn._board(colorchecker.REFERENCE))) + np.float32(0.0012),
    "drawn, turned": sensed._sensed(drawn._scene(drawn._board(colorchecker.REFERENCE), turned=8)),
    "none": sensed._sensed(drawn._scene(None)),
}
if len(sys.argv) > 2:
    lights["given"] = np.load(sys.argv[2]).astype(np.float32)
for label, light in lights.items():
    want = rawchart.find(light)
    got, took = found(light)
    if want is None or got is None:
        print(f"{label:14s} python {'none' if want is None else 'found'}, core {'none' if got is None else 'found'}")
        continue
    apart = np.abs(np.array(want.matrix) - got[2]).max() / np.abs(want.matrix).max()
    print(f"{label:14s} left {want.left:.4f}/{got[0]:.4f} used {want.used}/{got[1]}, matrix apart {apart:.1e}, "
          f"{took:.2f} s")
    small = light[::4, ::4] if light.shape[0] > 3000 else light
    np.save(shm / "s.npy", np.ascontiguousarray(small, np.float32))
    run("true", shm / "s.npy", shm / "t.npy", *np.array(want.matrix).ravel())
    made = np.load(shm / "t.npy").astype(int)
    truth = np.round(brightness._code(rawchart.true(small, want))).astype(int)
    print(f"{'':14s} true: {(made != truth).mean():.1e} differ, most {np.abs(made - truth).max()}")

photo = rng.integers(0, 256, (600, 800, 3), dtype=np.uint8)
for at in (0.0, 0.25, 0.5, 0.75, 1.0):
    np.save(shm / "p.npy", photo)
    run("bright", shm / "p.npy", at)
    made = np.load(shm / "p.npy").astype(int)
    truth = np.asarray(brightness.apply(__import__("PIL.Image").Image.fromarray(photo), at)).astype(int)
    print(f"bright {at:.2f}: {(made != truth).mean():.1e} differ, most {np.abs(made - truth).max()}")

picture = drawn._photographed(drawn._scene(drawn._board(colorchecker.REFERENCE)))
truth = drawn._scene(drawn._board(colorchecker.REFERENCE))
np.save(shm / "a.npy", picture)
np.save(shm / "b.npy", truth)
run("learn", shm / "a.npy", shm / "b.npy", shm / "table.npy")
table = np.load(shm / "table.npy")
want = rawchart.learn(picture, truth).reshape(-1, 3)
print(f"learn: most apart {np.abs(table - want).max():.1e}")
np.save(shm / "p.npy", picture)
run("through", shm / "p.npy", shm / "table.npy")
made = np.load(shm / "p.npy").astype(int)
truth8 = rawchart.through(picture, want.reshape(rawchart.CELLS, rawchart.CELLS, rawchart.CELLS, 3)).astype(int)
print(f"through: {(made != truth8).mean():.1e} differ, most {np.abs(made - truth8).max()}")
