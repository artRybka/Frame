"""constants.py > ../src/constants.hpp: the merge's numbers as `imaging/reflections.py` has them, and
the museum crop's as `imaging/cut.py` and `imaging/crop_model.py` have them, and the restorer's as
`imaging/descreen.py` and `restorer.py` have them, and the colour chart read on the phone's as
`imaging/rawchart.py` and `imaging/brightness.py` have them, and the light's evening's as
`imaging/evenness.py` has them, and the sparks' as `imaging/glints.py` has them, so
the C++ core cannot fall out of step with them unnoticed (`tests/test_scan_core.py` makes the file
again and compares). Run it with the server's Python: `cd server && uv run python
../core/scan/tools/constants.py > ../core/scan/src/constants.hpp`."""

from frame_server import restorer
from frame_server.imaging import brightness, crop_model, cut, descreen, evenness, glints, rawchart
from frame_server.imaging import reflections as R

#: What of `restorer.py` the phone's restorer goes by (`scan_restore.cpp`).
RESTORER = ("COLOUR_SIGMA", "GRAIN_SIGMA", "DRAWN", "LAID_SIDE", "LAID_MATCH", "LAID_SHIFT", "LONGEST",
            "SKEW_FIXED", "SKEW_MAX", "BACK", "BLOCKS_FROM", "BLOCKS_SPAN", "CORED", "RINGS", "EDGE", "FINISH",
            "FINISH_SIGMA")


def text() -> str:
    lines = [
        "// Made by tools/constants.py from server/src/frame_server/imaging/reflections.py",
        "// (and cut.py, crop_model.py, descreen.py, restorer.py, rawchart.py, brightness.py, evenness.py, glints.py): the numbers are set",
        "// there (and told there why),",
        "// never here.",
        "#pragma once\n\n#include <array>\n\nnamespace frame::scan {\n",
    ]
    lines += _numbers({name: getattr(R, name) for name in vars(R)})
    lines.append("\n}  // namespace frame::scan\n\nnamespace frame::crop {\n")
    lines += _numbers({**{n: getattr(cut, n) for n in vars(cut)}, **{n: getattr(crop_model, n) for n in vars(crop_model)}})
    lines.append("\n}  // namespace frame::crop\n\nnamespace frame::restore {\n")
    lines += _numbers({**{n: getattr(descreen, n) for n in vars(descreen)}, **{n: getattr(restorer, n) for n in RESTORER}})
    lines.append("\n}  // namespace frame::restore\n\nnamespace frame::raw {\n")
    lines += _numbers({**{n: getattr(rawchart, n) for n in vars(rawchart)},
                       **{n: getattr(brightness, n) for n in vars(brightness)},
                       "LUMA": tuple(float(v) for v in rawchart.LUMA)})
    lines.append("\n}  // namespace frame::raw\n\nnamespace frame::even {\n")
    lines += _numbers({n: getattr(evenness, n) for n in vars(evenness)})
    lines.append("\n}  // namespace frame::even\n\nnamespace frame::glint {\n")
    lines += _numbers({n: getattr(glints, n) for n in vars(glints)})
    lines.append("\n}  // namespace frame::glint")
    return "\n".join(lines) + "\n"


def _numbers(found: dict) -> list[str]:
    lines = []
    for name in sorted(found):
        v = found[name]
        if not name.isupper() or name.startswith("_") or isinstance(v, bool):
            continue
        if isinstance(v, int):
            lines.append(f"inline constexpr int {name} = {v};")
        elif isinstance(v, float):
            lines.append(f"inline constexpr double {name} = {v!r};")
        elif isinstance(v, tuple) and all(isinstance(e, (int, float)) for e in v):
            kind = "int" if all(isinstance(e, int) for e in v) else "double"
            given = ", ".join(repr(e) for e in v)
            lines.append(f"inline constexpr std::array<{kind}, {len(v)}> {name}{{{given}}};")
        elif isinstance(v, tuple) and all(isinstance(e, tuple) for e in v):
            kind = "int" if all(isinstance(n, int) for e in v for n in e) else "double"
            given = ", ".join("{" + ", ".join(map(repr, e)) + "}" for e in v)
            lines.append(
                f"inline constexpr std::array<std::array<{kind}, {len(v[0])}>, {len(v)}> {name}{{{{{given}}}}};"
            )
    return lines


if __name__ == "__main__":
    print(text(), end="")
