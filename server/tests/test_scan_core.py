"""The scan's C++ core (``core/scan``: the merge of three photographs as
the phone makes it in its trial, Mateusz 2026-11-19: "Najpierw próba na
iPhonie") takes the merge's numbers from the server's."""

from __future__ import annotations

import importlib.util
import re
from pathlib import Path
from typing import Any

import numpy
import pytest

CORE = Path(__file__).resolve().parents[2] / "core" / "scan"


def test_the_cores_numbers_are_the_servers() -> None:
    """A number changed in ``imaging/reflections.py`` is changed in the
    core's ``constants.hpp`` by making it again (``tools/constants.py``),
    never by hand: the two merge alike only with the same numbers."""
    tool = CORE / "tools" / "constants.py"
    if not tool.is_file():
        pytest.skip("the server's tree without the core beside it")
    spec = importlib.util.spec_from_file_location("scan_core_constants", tool)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    again = "uv run python ../core/scan/tools/constants.py > ../core/scan/src/constants.hpp"
    assert module.text() == (CORE / "src" / "constants.hpp").read_text(), again


IOS = Path(__file__).resolve().parents[2] / "ios"


def test_the_phone_goes_by_the_servers_numbers() -> None:
    """The phone makes the scan itself (``PhoneScan`` in the app; Mateusz
    2026-11-19 07:42 UTC: "Tak, składaj na iPhonie") by rules that are
    the server's: which side photographs, how small they are read, what
    corners will do, how far around them is cleaned, the JPEG kept."""
    import re

    from frame_server import own_works
    from frame_server.imaging import cut, reflections

    source = IOS / "Frame" / "Model" / "PhoneScan.swift"
    if not source.is_file():
        pytest.skip("the server's tree without the app beside it")
    text = source.read_text()

    def number(name: str) -> float:
        found = re.search(rf"static let {name} = ([0-9._]+)", text)
        assert found is not None, name
        return float(found.group(1).replace("_", ""))

    assert number("matchSide") == reflections.MATCH_SIDE
    assert number("sideAngle") == own_works.SIDE_ANGLE
    assert number("around") == reflections.AROUND
    assert number("leastKept") == cut.LEAST_KEPT
    assert number("square") == cut.SQUARE
    assert number("quality") * 100 == own_works.INCOMING_QUALITY
    # How its core merges: raised with the server's, once the core is
    # changed as ``reflections`` was (the server makes a scan that says
    # less again of its kept photographs).
    assert number("merging") == own_works.MERGING


def test_the_phone_and_the_server_read_a_photograph_alike() -> None:
    """The made-up photograph the app's tests read (Display P3, lying on
    its side with an EXIF turn) and what they hold the phone's reading to
    (``PhoneScanTests``): the server's reading of that very file. A scan
    made on the phone is of the colours the server would have had."""
    import base64
    import io
    import re

    import numpy as np
    from PIL import Image

    from frame_server.imaging.layout import load_image
    from frame_server.own_works import INCOMING_QUALITY

    source = IOS / "FrameTests" / "PhoneScanTests.swift"
    if not source.is_file():
        pytest.skip("the server's tree without the app beside it")
    text = source.read_text()
    file = re.search(r'static let photograph = """\n(.*?)\n\s*"""', text, re.S)
    table = re.search(r"static let read: \[\[Int\]\] = \[\n(.*?)\n    \]", text, re.S)
    assert file is not None and table is not None
    data = base64.b64decode("".join(file.group(1).split()))
    squares = re.findall(r"\[([0-9, ]+)\]", table.group(1))
    told = [[int(n) for n in square.split(",")] for square in squares]
    assert len(told) == 24

    with Image.open(io.BytesIO(data)) as stored:
        assert stored.size == (96, 64) and stored.info.get("icc_profile")
    upright = load_image(data).convert("RGB")
    assert upright.size == (64, 96)
    seen = np.asarray(upright)
    middles = [seen[r * 16 + 8, k * 16 + 8].tolist() for r in range(6) for k in range(4)]
    assert middles == told
    # Read as they stand, the camera's numbers are other colours: its
    # 200, 100, 50 is sRGB's 215, 93, 31.
    with Image.open(io.BytesIO(data)) as stored:
        lying = np.asarray(stored.convert("RGB")).astype(int)
    as_stored = [lying[r * 16 + 8, k * 16 + 8] for r in range(4) for k in range(6)]
    assert any(np.abs(colour - (200, 100, 50)).max() <= 2 for colour in as_stored)
    assert [215, 93, 31] in told

    # As the merge reads it here: of the server's own copy, a side one small.
    kept = io.BytesIO()
    upright.save(kept, "JPEG", quality=INCOMING_QUALITY)
    for side, square in ((None, 16), (24, 8)):
        with Image.open(io.BytesIO(kept.getvalue())) as again:
            if side is not None:
                again.draft("RGB", (side, side))
            read = np.asarray(again.convert("RGB"))
        assert read.shape == (6 * square, 4 * square, 3)
        for n, colour in enumerate(told):
            r, k = divmod(n, 4)
            here = read[r * square + square // 2, k * square + square // 2].astype(int)
            assert np.abs(here - colour).max() <= 6, (side, n, here, colour)


def test_a_charts_tables_carry_all_that_puts_its_colours() -> None:
    """Mateusz 2026-11-19 08:09 UTC: "Czy iPhone będzie także obsługiwać
    kartę koloru". The phone is given what ``colorchecker.apply`` goes by
    (``colorchecker.tables``) and puts its own photographs through it
    before it makes the scan. Read as the core reads them, the tables
    make of any picture what ``apply`` makes of it: but for a level in
    one value of a million (the server's OpenCV adds up in one step where
    the processor can), also with the photograph's top in the chart."""
    import numpy as np
    import test_colorchecker as drawn

    from frame_server.imaging import colorchecker

    board = drawn._board(colorchecker.REFERENCE.astype(np.uint8))
    rng = np.random.default_rng(5)
    picture = rng.integers(0, 256, (600, 800, 3), dtype=np.uint8)
    picture[:8] = 255
    picture[8:16] = 0
    tops = []
    for shot in (drawn._photographed, drawn._in_a_dim_room, drawn._under_a_lamp):
        chart = colorchecker.find(shot(drawn._scene(board)))
        assert chart is not None
        tops.append(chart.lightest > 0)
        tables = colorchecker.tables(chart)
        for photo in (picture, shot(drawn._scene(board))):
            want = colorchecker.apply(photo, chart).astype(int)
            apart = np.abs(_as_the_core(tables, photo).astype(int) - want)
            assert apart.max() <= 1 and (apart > 0).mean() < 1e-4, shot.__name__
    assert tops == [False, False, True]


def test_the_phone_puts_a_charts_colours_as_the_server_does() -> None:
    """The chart the app's tests put a made-up picture in the colours of
    (``PhoneScanTests``), with the tables of it and what the core makes
    of the picture: the tables are this server's of that chart, the core
    read them as this file's reading does (value for value), and that is
    what ``colorchecker.apply`` makes of the picture here."""
    import base64
    import json
    import re
    import zlib

    import numpy as np

    from frame_server.imaging import colorchecker

    source = IOS / "FrameTests" / "PhoneScanTests.swift"
    if not source.is_file():
        pytest.skip("the server's tree without the app beside it")
    text = source.read_text()

    def held(name: str) -> bytes:
        found = re.search(rf'static let {name} = """\n(.*?)\n\s*"""', text, re.S)
        assert found is not None, name
        return base64.b64decode("".join(found.group(1).split()))

    said = re.search(r'static let chart = #"(.*)"#', text)
    assert said is not None
    chart = colorchecker.Chart.from_json(json.loads(said.group(1)))
    # (Packed with no head: what the phone's ``NSData`` unpacks.)
    tables = zlib.decompress(held("chartTables"), -15)
    picture = np.frombuffer(held("chartPicture"), np.uint8).reshape(24, 32, 3)
    put = np.frombuffer(held("chartPut"), np.uint8).reshape(24, 32, 3)

    mine = colorchecker.tables(chart)
    head = len(colorchecker.TABLES)
    floats = head + 4 * (3 * 256 + 256 + 9)
    assert len(mine) == len(tables) and mine[:head] == tables[:head]
    # (To the last bit but where a processor's power of 2.4 ends otherwise.)
    assert np.allclose(
        np.frombuffer(mine[head:floats], "<f4"),
        np.frombuffer(tables[head:floats], "<f4"),
        1e-6,
        1e-9,
    )
    assert mine[floats:] == tables[floats:]
    # The fixture is of a chart with the photograph's top in it, and of
    # colours that ran into each other.
    assert chart.lightest > 0 and abs(chart.matrix[0][1]) > 0.02

    assert (_as_the_core(tables, picture) == put).all()
    apart = np.abs(colorchecker.apply(picture, chart).astype(int) - put)
    assert apart.max() <= 1 and (apart > 0).mean() < 0.002
    assert (np.abs(put.astype(int) - picture) > 8).mean() > 0.3  # the chart did set colours


def test_the_phone_takes_a_lens_bend_out_as_the_server_does() -> None:
    """Mateusz 2026-11-19 09:52 UTC: "prostowanie obiektywu. Czy tego
    także nie lepiej robić na iPhone?". The made-up picture the app's
    tests straighten with the core (``PhoneScanTests``), by the one
    measured term and by a camera's table about a middle of its own, and
    the corners they move both ways: what ``lens.straight``,
    ``lens.moved`` and ``lens.bent`` make of them here, pixel for pixel.
    (The core against them on whole photographs, on this processor and on
    one like the phone's: ``core/scan/tools/lens.py``.)"""
    import base64
    import json
    import re

    import numpy as np

    from frame_server.imaging import lens

    source = IOS / "FrameTests" / "PhoneScanTests.swift"
    if not source.is_file():
        pytest.skip("the server's tree without the app beside it")
    text = source.read_text()

    def held(name: str) -> Any:
        found = re.search(rf'static let {name} = """\n(.*?)\n\s*"""', text, re.S)
        assert found is not None, name
        data = base64.b64decode("".join(found.group(1).split()))
        return np.frombuffer(data, np.uint8).reshape(48, 36, 3)

    def said(name: str) -> Any:
        found = re.search(rf"static let {name}(?:: [\[\]A-Za-z]+)? = (.*)\n", text)
        assert found is not None, name
        return json.loads(found.group(1))

    number, table, centre = said("lensNumber"), said("lensTable"), said("lensCentre")
    # The number is the one measured of his phone; the table one the
    # server would take from a camera, about a middle that is not the
    # photograph's.
    assert number == lens.BENDS[lens.PHONE]
    own = lens.table(table, centre)
    assert own is not None and own[1] != (0.5, 0.5)
    bends = [lens.Bend(k1=number), lens.Bend(table=own[0], centre=own[1])]
    picture = held("lensPicture")
    corners = [tuple(c) for c in said("lensCorners")]
    moved, bent = said("lensMoved"), said("lensBent")
    for n, (bend, name) in enumerate(zip(bends, ("lensByNumber", "lensByTable"), strict=True)):
        want = held(name)
        assert (lens.straight(picture, bend) == want).all(), name
        assert (want != picture).mean() > 0.3  # the bend did move the picture
        assert lens.moved(corners, 6048, 8064, bend) == [tuple(c) for c in moved[n]]
        assert lens.bent(corners, 6048, 8064, bend) == [tuple(c) for c in bent[n]]
    # The two bends are not one another's.
    assert (held("lensByNumber") != held("lensByTable")).mean() > 0.05


def _as_the_core(tables: bytes, photo: Any) -> Any:
    """``photo`` (uint8 RGB) put through a chart's ``tables`` as the core
    does it (``core/scan`` ``scan_chart.cpp``): in float32, one sum after
    another and nothing fused, so that it comes out the same on every
    processor."""
    import numpy as np

    from frame_server.imaging import colorchecker

    head = len(colorchecker.TABLES)
    assert tables[:head] == colorchecker.TABLES
    assert len(tables) == head + 4 * (3 * 256 + 256 + 9) + 4 + 8 * 3 + 65536
    at = head

    def take(kind: str, count: int) -> Any:
        nonlocal at
        out = np.frombuffer(tables, kind, count, at)
        at += out.nbytes
        return out

    curves = take("<f4", 3 * 256).reshape(3, 256)
    linear = take("<f4", 256)
    matrix = take("<f4", 9).reshape(3, 3)
    top = bool(take("<u4", 1)[0])
    start = take("<f8", 3)
    lit = take("u1", 65536)
    none, all_ = np.float32(0), np.float32(1)
    light = np.stack([curves[c][photo[..., c]] for c in range(3)], axis=-1)
    if top:
        lifted = light.copy()
        for c in range(3):
            above = np.float32(max(1.0 - float(start[c]), 1e-6))
            near = np.clip((linear[photo[..., c]] - np.float32(start[c])) / above, none, all_)
            others = np.maximum(light[..., (c + 1) % 3], light[..., (c + 2) % 3])
            lifted[..., c] = light[..., c] + near * np.maximum(others - light[..., c], none)
        light = lifted
    out = np.empty_like(photo)
    for c in range(3):
        total = matrix[c, 0] * light[..., 0] + matrix[c, 1] * light[..., 1]
        total = np.clip(total + matrix[c, 2] * light[..., 2], none, all_)
        out[..., c] = lit[(total * np.float32(65535) + np.float32(0.5)).astype(np.uint16)]
    return out


def test_the_phone_finds_a_museum_work_as_the_server_does() -> None:
    """Mateusz 2026-11-20: „Przecież wszystko miało iść na iPhone”. The
    museum photographs are cut on the phone (``MuseumCrop`` in the app,
    the core's ``frame_crop_find``) by what ``imaging/crop_model.py`` makes
    of the model's answer: the app's numbers are the server's, and what the
    app's tests find with the core in a made-up photograph and made-up
    masks (``MuseumCropTests``) is what ``crop_model.find`` finds here.
    (The core against it on museum photographs and the model's own
    answers: ``core/scan/tools/crop.py``.)"""
    import json
    import re

    import numpy as np

    from frame_server.imaging import crop_model as cm

    source = IOS / "Frame" / "Model" / "MuseumCrop.swift"
    tests = IOS / "FrameTests" / "MuseumCropTests.swift"
    if not source.is_file() or not tests.is_file():
        pytest.skip("the server's tree without the app beside it")
    text, held = source.read_text(), tests.read_text()
    assert re.search(r'static let model = "([^"]+)"', text).group(1) == cm.MODEL  # type: ignore[union-attr]
    painting = re.search(r'static let paintingModel = "([^"]+)"', text)
    assert painting is not None and painting.group(1) == cm.PAINTING_MODEL
    for name, number in (("sure", cm.SURE), ("paintingSure", cm.PAINTING_SURE)):
        found = re.search(rf"static let {name} = ([0-9.]+)\n", text)
        assert found is not None and float(found.group(1)) == number, name
    assert re.search(r"static let side = (\d+)", text).group(1) == str(cm.SIDE)  # type: ignore[union-attr]
    found = re.search(r"static let photoSide = (\d+)", text)
    assert found is not None and int(found.group(1)) == cm.PHOTO_SIDE

    def said(name: str) -> Any:
        found = re.search(rf"static let {name}(?:: [\[\]A-Za-z?]+)? = (.*)\n", held)
        assert found is not None, name
        return json.loads(found.group(1))

    # The made-up photograph and masks, as the app's test makes them.
    h, w = 240, 300
    photo = np.full((h, w, 3), 120, np.uint8)
    photo[30:210, 40:260] = (200, 160, 60)
    y, x = np.mgrid[50:190, 60:240]
    photo[50:190, 60:240, 0] = (x * 7 + y * 13) % 60 + 30
    photo[50:190, 60:240, 1] = (x * 3 + y * 5) % 40 + 20
    photo[50:190, 60:240, 2] = (x + y * 11) % 80 + 90
    logits = np.full((2, cm.SIDE, cm.SIDE), -8.0, np.float32)
    logits[0, 102:281, 77:307] = 8.0
    logits[1, 76:307, 51:333] = 8.0
    assert "photo[(y * columns + x) * 3] = UInt8((x * 7 + y * 13) % 60 + 30)" in held
    assert "logits[(y * side + x)] = 8" in held

    want = cm.find(photo, logits, said("sure"))
    assert want.verdict == said("verdict") == "cut"
    assert [list(c) for c in want.work or []] == said("work")
    assert [list(c) for c in want.surround or []] == said("surround")
    # Not sure enough, or sure it wants none: as here.
    assert cm.find(photo, logits, 0.5).verdict == "unsure"
    assert cm.find(photo, logits, 0.05).verdict == "whole"

    # A print's wide sheet cut down round its impression (Mateusz
    # 2026-11-24): as here, and the app says it did it as the server would.
    found = re.search(r"static let plates = (\d+)\n", text)
    assert found is not None and int(found.group(1)) == cm.PLATE
    found = re.search(r"static let plateOver = ([0-9.]+)\n", text)
    assert found is not None and float(found.group(1)) == cm.PLATE_OVER
    found = re.search(r"static let upright = ([0-9.]+)\n", text)
    assert found is not None and float(found.group(1)) == cm.UPRIGHT
    found = re.search(r"static let plateSame = ([0-9.]+)\n", text)
    assert found is not None and float(found.group(1)) == cm.PLATE_SAME
    found = re.search(r"static let printKind = (\d+)\n", text)
    assert found is not None and int(found.group(1)) == cm.KINDS.index("print")
    sheet = np.full((h, w, 3), 50, np.uint8)
    sheet[20:220, 30:270] = (236, 230, 216)
    y, x = np.mgrid[70:170, 100:200]
    sheet[70:170, 100:200][(x * 3 + y * 7) % 19 < 8] = (70, 60, 50)
    assert "where (x * 3 + y * 7) % 19 < 8" in held
    edges = [[30, 20], [270, 20], [270, 220], [30, 220]]
    assert said("printSheet") == [[a / w, b / h] for a, b in edges]
    made = cm.plate(sheet, said("printSheet"))
    assert made is not None
    assert [list(c) for c in made[0]] == said("printCut")
    assert [list(c) for c in made[1]] == said("printPlate")


def test_the_servers_crop_models_are_the_apps() -> None:
    """Mateusz 2026-11-24 10:53 UTC, „Na serwerze w nocy”: the night cuts
    museum photographs with the app's own models, exported to ONNX
    (``imaging/models``, ``crop_night.py``). Each names its model as
    ``crop_model`` does and the app's weights it was made beside: a new
    model comes on both sides at once, or this fails."""
    import hashlib

    import onnxruntime as ort

    from frame_server.imaging import crop_model as cm

    for model, package in ((cm.MODEL, "Kadr"), (cm.PAINTING_MODEL, "KadrPainting")):
        session = ort.InferenceSession(str(cm.WEIGHTS / f"{model}.onnx"))
        said = session.get_modelmeta().custom_metadata_map
        assert said["model"] == model
        weights = IOS / "Models" / f"{package}.mlpackage" / "Data" / "com.apple.CoreML"
        weights = weights / "weights" / "weight.bin"
        if weights.is_file():
            assert hashlib.sha256(weights.read_bytes()).hexdigest() == said["mlpackage"], package


def test_the_phones_restorer_goes_by_the_servers_numbers() -> None:
    """Our restorer on the phone (``PhoneRestorer`` in the app; Mateusz
    2026-11-27: „Wszystko.”): the model's windows as the server's tiles, the
    drawing's length and what is kept of it as ``restorer.py`` has them, and
    the made-up print of ``PhoneRestorerTests`` holds the screen
    ``descreen.screen`` finds in it. (The core's steps against the
    server's, number by number: ``core/scan/tools/restore.py``.)"""
    import re

    import numpy as np
    from PIL import Image

    from frame_server import restorer
    from frame_server.imaging import artsr, descreen

    source = IOS / "Frame" / "Model" / "PhoneRestorer.swift"
    tests = IOS / "FrameTests" / "PhoneRestorerTests.swift"
    if not source.is_file() or not tests.is_file():
        pytest.skip("the server's tree without the app beside it")
    text, held = source.read_text(), tests.read_text()

    def number(name: str) -> float:
        found = re.search(rf"static let {name} = ([0-9.]+)\n", text)
        assert found is not None, name
        return float(found.group(1))

    assert number("window") == artsr.TILE + 2 * artsr.OVERLAP
    assert number("overlap") == artsr.OVERLAP and number("scale") == artsr.SCALE
    assert number("longest") == restorer.LONGEST and number("drawn") == restorer.DRAWN

    rows, columns = 320, 400
    y, x = np.mgrid[0:rows, 0:columns]
    base = 40 + (x * 100) // columns + (y * 30) // rows
    ink = (np.cos(2 * np.pi * x / 4.5) + np.cos(2 * np.pi * y / 4.5)) > 0
    v = np.where(ink, base, base + 70).astype(np.uint8)
    rgb = np.stack([v, v, (v * 0.8).astype(np.uint8)], -1)
    assert (
        "let ink = cos(2 * Double.pi * Double(x) / 4.5) + cos(2 * Double.pi * Double(y) / 4.5) > 0"
        in held
    )
    found = re.search(r"static let screenPoints = (\d+)\n", held)
    assert found is not None
    assert len(descreen.screen(Image.fromarray(rgb))) == int(found.group(1))


def test_the_phone_reads_a_chart_in_the_sensors_light_as_the_server_does() -> None:
    """Mateusz 2026-12-05 09:08 UTC: "Musimy przepisać szukanie karty i
    korektę koloru na telefon." What the app's tests hold of the core
    (``PhoneScanTests``: a made-up sensor's light put in a chart's colours,
    lit at 0.3, a picture put through the way learnt between it and the
    same in the chart's colours) is what ``rawchart`` and ``brightness``
    make of the same here, and the app goes by their numbers."""
    import base64
    import re

    import numpy as np
    from PIL import Image

    from frame_server.imaging import brightness, colorchecker, rawchart

    source = IOS / "FrameTests" / "PhoneScanTests.swift"
    chart_source = IOS / "Frame" / "Model" / "PhoneChart.swift"
    if not source.is_file():
        pytest.skip("the server's tree without the app beside it")
    text = source.read_text()

    def held(name: str, dtype: str, shape: tuple[int, ...]) -> np.ndarray:
        found = re.search(rf'static let {name} = """\n(.*?)\n\s*"""', text, re.S)
        assert found is not None, name
        data = base64.b64decode("".join(found.group(1).split()))
        return np.frombuffer(data, dtype).reshape(shape)

    said = re.search(r"static let rawMatrix: \[Double\] = \[(.*?)\]", text)
    bright = re.search(r"static let rawBright = ([\d.]+)", text)
    assert said is not None and bright is not None
    matrix = np.array([float(v) for v in said.group(1).split(",")]).reshape(3, 4)
    assert np.abs(matrix[:, 3]).max() > 0  # the lens's veil taken off
    chart = rawchart.RawChart(
        corners=[(0, 0), (1, 0), (1, 1), (0, 1)], matrix=matrix.tolist(), left=0.01, used=24
    )

    light = held("rawLight", "<f4", (12, 16, 3))
    trued = held("rawTrued", np.uint8, (12, 16, 3))
    mine = np.round(brightness._code(rawchart.true(light, chart))).astype(int)
    assert np.abs(mine - trued).max() <= 1
    assert (trued.max(axis=2) == 255).any()  # a colour past what can be shown

    lit = held("rawLit", np.uint8, (12, 16, 3))
    at = float(bright.group(1))
    mine = np.asarray(brightness.apply(Image.fromarray(trued), at)).astype(int)
    assert np.abs(mine - lit).max() <= 1 and (lit.astype(int) > trued).mean() > 0.5
    # Below the chart's light (Mateusz 2026-12-07: "zdecydowanie zbyt blady").
    below = re.search(r"static let rawDeepAt = (-[\d.]+)", text)
    assert below is not None and float(below.group(1)) == -1.0
    deep = held("rawDeep", np.uint8, (12, 16, 3))
    mine = np.asarray(brightness.apply(Image.fromarray(trued), float(below.group(1)))).astype(int)
    assert np.abs(mine - deep).max() <= 1 and (deep.astype(int) < trued).mean() > 0.5

    picture = held("rawPicture", np.uint8, (24, 32, 3))
    truth = held("rawTruth", np.uint8, (24, 32, 3))
    put = held("rawPut", np.uint8, (24, 32, 3))
    mine = rawchart.through(picture, rawchart.learn(picture, truth)).astype(int)
    assert np.abs(mine - put).max() <= 1
    assert np.abs(put.astype(int) - truth).mean() < np.abs(picture.astype(int) - truth).mean() / 3

    app = chart_source.read_text()
    numbers = {
        "seenSide": colorchecker.SEEN_SIDE,
        "learntSide": rawchart.LEARNT_SIDE,
    }
    for name, value in numbers.items():
        found = re.search(rf"static let {name} = (\d+)", app)
        assert found is not None and int(found.group(1)) == value, name
    middle = re.search(r"static let middle = (-?[\d.]+)", app)
    assert middle is not None and float(middle.group(1)) == brightness.DEFAULT
    slider = (IOS / "Frame" / "Views" / "Playlists" / "OwnScanResult.swift").read_text()
    ends = re.search(r"static let ends = \(deep: (-?[\d.]+), light: (-?[\d.]+)\)", slider)
    assert ends is not None and (float(ends.group(1)), float(ends.group(2))) == (-1.0, 1.0)
    assert brightness.curve(-2.0).tolist() == brightness.curve(-1.0).tolist()


def test_the_phone_takes_the_rooms_light_out_as_the_server_does() -> None:
    """Mateusz 2026-12-05 17:21 UTC, of the trial on his forest: "Próba
    którą pokazałeś wygląda super". What the app's tests hold of the core
    (``PhoneScanTests``: a wall drawn lighter at its top left, a work in
    its middle) is what ``evenness`` makes of the same here, and the app
    goes by its number."""
    import re

    import cv2
    import numpy as np

    from frame_server.imaging import evenness

    source = IOS / "FrameTests" / "PhoneScanTests.swift"
    if not source.is_file():
        pytest.skip("the server's tree without the app beside it")
    text = source.read_text()

    def held(name: str) -> list[float]:
        found = re.search(rf"static let {name}(?:: \[\w+\])? = \[?([-\d., ]+)\]?", text)
        assert found is not None, name
        return [float(v) for v in found.group(1).split(",")]

    # As the app's test draws it.
    rows, columns = 64, 48
    y, x = np.mgrid[0:rows, 0:columns]
    wall = 220 - x - y
    picture = np.stack([wall, wall - 2, wall - 6], axis=-1)
    inside = (x >= 12) & (x < 36) & (y >= 16) & (y < 48)
    work = np.stack(
        [40 + (x * 7 + y * 3) % 120, 30 + (x * 5 + y * 11) % 90, 20 + (x * 13 + y * 7) % 70],
        axis=-1,
    )
    picture[inside] = work[inside]
    picture = picture.astype(np.uint8)
    for line in (
        "let wall = 220 - x - y",
        "(x * 7 + y * 3) % 120",
        "(x * 5 + y * 11) % 90",
        "(x * 13 + y * 7) % 70",
    ):
        assert line in text, line

    field = evenness.find(picture, ((0.25, 0.25), (0.75, 0.25), (0.75, 0.75), (0.25, 0.75)))
    assert field is not None and field.sides == 4 and field.at == (0.5, 0.5)
    assert field.light == held("evenLight")
    assert field.red == held("evenRed") and field.blue == held("evenBlue")
    assert [field.spread] == held("evenSpread")
    made = evenness.apply(picture, field)
    assert made.reshape(-1, 3).astype(int).sum(axis=0).tolist() == held("evenSums")
    assert abs(int(made[2, 2, 1]) - int(made[61, 45, 1])) <= 4
    assert evenness.find(picture, ((0, 0), (1, 0), (1, 1), (0, 1))) is None
    assert not field.border

    # And the work with a mount, on a dark wall in another light.
    rows, columns = 320, 240
    y, x = np.mgrid[0:rows, 0:columns]
    wall = 120 - x // 4 - y // 6
    picture = np.stack([wall, wall, wall], axis=-1)
    mount = 215 - x // 4 - y // 8
    within = (x >= 60) & (x < 180) & (y >= 80) & (y < 240)
    picture[within] = np.stack([mount, mount - 1, mount - 3], axis=-1)[within]
    inside = (x >= 72) & (x < 168) & (y >= 92) & (y < 228)
    work = np.stack(
        [40 + (x * 7 + y * 3) % 120, 30 + (x * 5 + y * 11) % 90, 20 + (x * 13 + y * 7) % 70],
        axis=-1,
    )
    picture[inside] = work[inside]
    picture = picture.astype(np.uint8)
    for line in ("let mount = 215 - x / 4 - y / 8", "let wall = 120 - x / 4 - y / 6"):
        assert line in text, line
    field = evenness.find(picture, ((0.25, 0.25), (0.75, 0.25), (0.75, 0.75), (0.25, 0.75)))
    assert field is not None and field.border and field.sides == 4
    assert field.light == held("evenMountLight")
    assert [field.spread] == held("evenMountSpread")
    made = evenness.apply(picture, field)
    assert made.reshape(-1, 3).astype(int).sum(axis=0).tolist() == held("evenMountSums")
    assert abs(int(made[84, 64, 1]) - int(made[235, 175, 1])) <= 3
    assert int(picture[84, 64, 1]) - int(picture[235, 175, 1]) == 46

    app = (IOS / "Frame" / "Model" / "OwnEven.swift").read_text()
    least = re.search(r"static let spreadLeast = ([\d.]+)", app)
    assert least is not None and float(least.group(1)) == evenness.SPREAD_LEAST

    # And a wall lit past a picture's white, in the photograph's light as
    # it was (``evenness.by_light``; his Girl with a Pearl of 2026-12-08).
    rows, columns = 64, 48
    y, x = np.mgrid[0:rows, 0:columns]
    wall = 60 + 8 * (columns - 1 - x) + 2 * (rows - 1 - y)
    light = np.stack([wall, wall - 2, wall - 6], axis=-1).astype(np.float32) / np.float32(256)
    inside = (x >= 12) & (x < 36) & (y >= 16) & (y < 48)
    work = np.stack(
        [40 + (x * 7 + y * 3) % 120, 30 + (x * 5 + y * 11) % 90, 20 + (x * 13 + y * 7) % 70],
        axis=-1,
    ).astype(np.float32) / np.float32(256)
    light[inside] = work[inside]
    for line in (
        "let wall = 60 + 8 * (columns - 1 - x) + 2 * (rows - 1 - y)",
        "light[at] = Float(wall) / 256",
        "light[at + 1] = Float(wall - 2) / 256",
        "light[at + 2] = Float(wall - 6) / 256",
        "light[at] = Float(40 + (x * 7 + y * 3) % 120) / 256",
        "light[at + 1] = Float(30 + (x * 5 + y * 11) % 90) / 256",
        "light[at + 2] = Float(20 + (x * 13 + y * 7) % 70) / 256",
    ):
        assert line in text, line
    square = ((0.25, 0.25), (0.75, 0.25), (0.75, 0.75), (0.25, 0.75))
    clipped = np.clip(light.astype(np.float64), 0, 1)
    coded = np.where(clipped <= 0.0031308, clipped * 12.92, 1.055 * clipped ** (1 / 2.4) - 0.055)
    assert evenness.find(np.round(coded * 255).astype(np.uint8), square) is None
    field = evenness.by_light(light, square)
    assert field is not None and field.sides == 4 and not field.border
    assert field.light == held("evenLitLight")
    assert field.red == held("evenLitRed") and field.blue == held("evenLitBlue")
    assert [field.spread] == held("evenLitSpread")
    assert evenness.twice_by_light(light, square) == (field, True)
    assert evenness.by_light(light, ((0, 0), (1, 0), (1, 1), (0, 1))) is None
    # The app's reading twice of it, and what it makes the light of.
    assert "guard let told = read(surround) else { return (nil, false) }" in app
    assert "settled(told, further: read(grown(surround ?? work, by: ringOut)), work: work)" in app
    chart = (IOS / "Frame" / "Model" / "PhoneChart.swift").read_text()
    assert "into[n * 3] = m[0] * r + m[1] * g + m[2] * b + m[3]" in chart
    matrix = np.array([[20, -2, -1, -0.01], [0.5, 25, -1, -0.02], [0.25, 1, 36, -0.03]], np.float32)
    sensor = np.array([[[0.05, 0.04, 0.03], [0.01, 0.02, 0.06]]], np.float32)
    assert cv2.transform(sensor, matrix).reshape(-1).tolist() == pytest.approx(
        [0.88, 0.975, 1.1025, 0.09, 0.425, 2.1525], abs=1e-5
    )
    assert "let wanted: [Float] = [0.88, 0.975, 1.1025, 0.09, 0.425, 2.1525]" in text


def test_the_phone_puts_the_white_balance_in_as_the_server_does() -> None:
    """The scan is made whole on the phone (Mateusz 2026-12-05 13:15 UTC:
    "Cała obróbka na telefonie"): the white balance he set is put in there
    (``OwnBalance.levels``), held to :func:`.imaging.balance.apply`."""
    import re

    import numpy as np
    from PIL import Image

    from frame_server.imaging import balance

    text = (IOS / "FrameTests" / "PhoneScanTests.swift").read_text()
    at = re.search(r"static let balanceAt = ([-0-9.]+)\n", text)
    held = re.search(r"static let balanceLevels: \[Int\] = \[(.*)\]\n", text)
    assert at is not None and held is not None
    levels = [int(v) for v in held.group(1).split(",")]
    ramp = Image.fromarray(np.repeat(np.arange(256, dtype=np.uint8)[None, :, None], 3, axis=2))
    want = np.asarray(balance.apply(ramp, float(at.group(1))))[0]
    assert levels == [int(v) for v in want.T.reshape(-1)]


def test_the_phone_chooses_the_lens_bend_as_the_server_does() -> None:
    """Mateusz 2026-12-05 13:46 UTC: "Po co telefon pyta serwer o
    krzywiznę obiektywu?": ``OwnLensChoice`` chooses it, by
    :mod:`.imaging.lens`'s numbers and its ``like`` of a made-up table."""
    import re

    from frame_server.imaging import lens

    text = (IOS / "Frame" / "Model" / "OwnFinish.swift").read_text()

    def said(name: str) -> str:
        found = re.search(rf"static let {name}(?:: [\[\]A-Za-z: ]+)? = (.*)\n", text)
        assert found is not None, name
        return found.group(1).strip()

    assert said("bends") == "[" + ", ".join(f'"{k}": {v}' for k, v in lens.BENDS.items()) + "]"
    assert (float(said("mainLeast")), float(said("mainMost"))) == lens.MAIN
    assert said("shape") == "4.0 / 3.0" and lens.SHAPE == 4 / 3
    assert float(said("shapeOff")) == lens.SHAPE_OFF
    assert float(said("agrees")) == lens.AGREES
    assert said("alone") == str(lens.ALONE).lower()
    assert int(said("tableLeast")) == lens.TABLE_LEAST
    assert int(said("tableMost")) == lens.TABLE_MOST
    assert float(said("tableFar")) == lens.TABLE_FAR
    assert float(said("centreOff")) == lens.CENTRE_OFF

    tests = (IOS / "FrameTests" / "PhoneScanTests.swift").read_text()

    def held(name: str) -> str:
        found = re.search(rf"static let {name}(?:: \[Double\])? = (.*)\n", tests)
        assert found is not None, name
        return found.group(1).strip().strip("[]")

    table = tuple(float(v) for v in held("chosenTable").split(","))
    centre = tuple(float(v) for v in held("chosenCentre").split(","))
    found = lens.table(table, centre)
    assert found is not None
    assert lens.like(lens.Bend(table=found[0], centre=found[1])) == pytest.approx(
        float(held("chosenLike")), abs=1e-12
    )
    assert lens.chosen(-0.023, table, centre) == lens.Bend(k1=-0.023)
    assert lens.chosen(-0.031, table, centre) == lens.Bend(table=found[0], centre=found[1])


def test_the_phone_names_what_a_scan_was_made_of_as_the_server_keeps_it() -> None:
    """The names ``OwnSources`` sends a scan's files under are those the
    server takes (``own_works._SOURCE_FILE``): the app's test holds the
    very pattern."""
    from frame_server.own_works import _SOURCE_FILE

    swift = (IOS / "FrameTests" / "PhoneScanTests.swift").read_text()
    assert f'pattern: #"{_SOURCE_FILE.pattern}"#' in swift
    sources = (IOS / "Frame" / "Model" / "OwnFinish.swift").read_text()
    for name in ("sources.json", "merged.jpg", "true.jpg", "first.dng"):
        assert f'"{name}"' in sources and _SOURCE_FILE.match(name)
    # And the room's light measured with the lamp, by its pictures' names.
    lamp = (IOS / "Frame" / "Model" / "OwnLamp.swift").read_text()
    names = re.search(r"static let names = \[([^\]]+)\]", lamp)
    assert names is not None and "static let most = 2" in lamp
    for name in re.findall(r'"(\w+)"', names.group(1)):
        assert _SOURCE_FILE.match(f"lamp1-{name}.jpg") and _SOURCE_FILE.match(f"lamp2-{name}.jpg")
    assert not _SOURCE_FILE.match("lamp3-lit.jpg")
    # And the work from a side without the lamp and with it, by its photographs' names.
    pair = (IOS / "Frame" / "Model" / "OwnPair.swift").read_text()
    names = re.search(r"static let names = \[([^\]]+)\]", pair)
    assert names is not None and "pair-\\($0.name).dng" in pair
    for name in re.findall(r'"(\w+)"', names.group(1)):
        assert _SOURCE_FILE.match(f"pair-{name}.dng")
    assert not _SOURCE_FILE.match("pair-room.jpg")


def _lamp_pair() -> tuple[Any, Any, float, Any, tuple[tuple[float, float], ...], float]:
    """The pair the app's test draws (``PhoneScanTests``): a work of
    blocks on a wall in light that leans, photographed from the front and
    twice from 28° beside it, without a lamp at the lens and with one."""
    import numpy as np

    def paint(x: Any, y: Any) -> Any:
        i, j = np.floor(x * 40).astype(np.int64), np.floor(y * 40).astype(np.int64)
        block = 0.08 + 0.5 * ((i * 73 + j * 151 + i * j * 7) % 97) / 97
        return np.where((x >= 0.2) & (x < 0.8) & (y >= 0.3) & (y < 1.05), block, 0.7)

    def room(x: Any, y: Any) -> Any:
        return np.exp(-0.5 * (x - 0.5) + 0.35 * (y * 0.75 - 0.5))

    py, px = np.mgrid[0:640, 0:480]
    x, y = (px + 0.5) / 480, (py + 0.5) / 480
    light = np.minimum(1.0, 0.6 * paint(x, y) * room(x, y))
    coded = np.where(light <= 0.0031308, light * 12.92, 1.055 * light ** (1 / 2.4) - 0.055)
    picture = np.repeat(np.rint(255 * coded).astype(np.uint8)[..., None], 3, axis=2)

    length = 24 / 43.27 * float(np.hypot(1024, 768))
    turn = np.radians(28.0)
    eye = np.array([0.5 + 1.25 * np.sin(turn), 640 / 480 / 2, -1.25 * np.cos(turn)])
    v, u = np.mgrid[0:768, 0:1024]
    ray = np.stack([(u + 0.5 - 512) / length, (v + 0.5 - 384) / length, np.ones(u.shape)])
    ray /= np.linalg.norm(ray, axis=0)
    # The lens looks at the work's middle: right (cos, 0, sin), up (0, 1, 0), ahead (-sin, 0, cos).
    across = ray[0] * np.cos(turn) - ray[2] * np.sin(turn)
    deep = ray[0] * np.sin(turn) + ray[2] * np.cos(turn)
    way = -eye[2] / deep
    x, y = eye[0] + way * across, eye[1] + way * ray[1]
    lamp = deep / way**2
    strong = 2.0 * float(room(np.array(0.5), np.array(640 / 480 / 2))) / float(lamp[384, 512])
    bare = 0.3 * paint(x, y) * room(x, y)
    lit = 0.3 * paint(x, y) * (room(x, y) + strong * lamp) / 3.0
    work = ((0.2, 0.225), (0.8, 0.225), (0.8, 0.7875), (0.2, 0.7875))
    return bare.astype(np.float32), lit.astype(np.float32), 3.0, picture, work, 24 / 43.27


def test_the_phones_lamp_tells_the_rooms_light_as_the_server_says() -> None:
    """Mateusz 2026-12-06 09:58 UTC: "Zastanów się jak możemy wyrównywać
    światło dla dzieł które nie wiszą na jednolitej ścianie"; 10:02:
    "Spróbujmy 2". The pair the app's test draws is drawn here the same
    way, and what ``evenness.by_lamp`` says of it is what that test holds
    the core to; the app reads a pair as ``by_lamp`` is to be given one."""
    import re

    from frame_server.imaging import evenness

    source = IOS / "FrameTests" / "PhoneScanTests.swift"
    if not source.is_file():
        pytest.skip("the server's tree without the app beside it")
    text = source.read_text()

    def held(name: str) -> list[float]:
        found = re.search(rf"static let {name}(?:: \[\w+\])? = \[?([-\d., ]+)\]?", text)
        assert found is not None, name
        return [float(v) for v in found.group(1).split(",")]

    for line in (
        "(i * 73 + j * 151 + i * j * 7) % 97",
        "let across: Double = -0.5 * (x - 0.5), down: Double = 0.35 * (y * 0.75 - 0.5)",
        "return exp(across + down)",
        "let turn = 28.0 * Double.pi / 180",
        "let paper: Double = 0.3 * paint(x, y), here: Double = room(x, y)",
        "let both: Double = here + strong * lamp",
        "Float(paper * both / 3.0)",
    ):
        assert line in text, line
    field = evenness.by_lamp(*_lamp_pair())
    assert field is not None and field.lamp and field.at == (0.5, 0.50625)
    # (The app's build of OpenCV lays the pictures a hair otherwise.)
    assert field.light == pytest.approx(held("lampLight"), abs=2e-3)
    assert [field.spread] == pytest.approx(held("lampSpread"), abs=5e-3)
    # The light that was drawn: a plane, to a fiftieth.
    assert field.light[1] == pytest.approx(-0.5, abs=0.02)
    assert field.light[2] == pytest.approx(0.35, abs=0.02)
    assert field.light[3:] == [0.0, 0.0, 0.0]

    # Beside a wall's word the lamp is a second witness: how far apart
    # the two are and which is gone by, the app's as here.
    square = ((0.25, 0.25), (0.75, 0.25), (0.75, 0.75), (0.25, 0.75))
    none = [0.0, 0.0, 0.0]
    wall = evenness.Field(held("evenLight"), none, none, (0.5, 0.5), 0.01, 4, held("evenSpread")[0])
    lamp = evenness.Field(
        held("lampLight"), none, none, (0.5, 0.5), 0.01, 0, held("lampSpread")[0], lamp=True
    )
    assert [evenness.apart(wall, lamp, square)] == pytest.approx(held("evenApart"), abs=1e-5)
    assert evenness.chosen(wall, lamp, square) is lamp
    even = (IOS / "Frame" / "Model" / "OwnEven.swift").read_text()
    most = re.search(r"static let apartMost = ([\d.]+)", even)
    assert most is not None and float(most.group(1)) == evenness.APART_MOST
    assert "apart > apartMost && lamp.spread < told.spread ? lamp : told" in even

    # A wall's word held against the same wall read from further out
    # (`evenness.twice`): the app's numbers and its way with the two.
    for name, here in (
        ("ringOut", evenness.RING_OUT),
        ("ringSure", evenness.RING_SURE),
        ("ringDoubt", evenness.RING_DOUBT),
    ):
        said = re.search(rf"static let {name} = ([\d.]+)", even)
        assert said is not None and float(said.group(1)) == here, name
    assert "if off > ringDoubt { return (further, false) }" in even
    assert "return (told, off <= ringSure)" in even
    assert "read(grown(surround ?? work, by: ringOut))" in even
    further = evenness.Field(
        held("lampLight"), none, none, (0.5, 0.5), 0.01, 4, held("lampSpread")[0]
    )
    assert evenness.settled(wall, further, square) == (further, False)
    assert evenness.settled(wall, wall, square) == (wall, True)
    some = evenness.Field(
        [v + 0.6 * (n == 2) for n, v in enumerate(held("evenLight"))],
        none,
        none,
        (0.5, 0.5),
        0.01,
        4,
        held("evenSpread")[0],
    )
    assert evenness.RING_SURE < evenness.apart(wall, some, square) <= evenness.RING_DOUBT
    assert evenness.settled(wall, some, square) == (wall, False)
    grown = evenness._grown(numpy.array(square), evenness.RING_OUT)
    assert grown[0, 0] == pytest.approx(0.235) and grown[2, 1] == pytest.approx(0.765)

    # The app reads the pair as it is to be given: its longest side, the
    # lamp's photograph by name, the lens.
    app = (IOS / "Frame" / "Model" / "OwnPairLight.swift").read_text()
    side = re.search(r"static let side = (\d+)", app)
    assert side is not None and int(side.group(1)) == evenness.LAMP_SIDE
    assert "static let film = 43.27" in app and "static let lens = 24.0" in app
    assert '$0.name == "flash"' in app
    assert "seconds * iso * pow(2, -baseline)" in app
    pair = (IOS / "Frame" / "Model" / "OwnPair.swift").read_text()
    assert 'static let names = ["room", "flash"]' in pair
