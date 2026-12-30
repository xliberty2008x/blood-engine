#!/usr/bin/env python3
"""Run a package's assemble.luau against the stand-in for Studio.

usage: run.py LUAU PACKAGE_DIR
"""
import json
import pathlib
import subprocess
import sys
import tempfile


def literal(data: bytes) -> str:
    return '"' + "".join(f"\\x{b:02x}" for b in data) + '"'


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    here = pathlib.Path(__file__).parent
    package = pathlib.Path(sys.argv[2])
    doc = json.loads((package / "package.json").read_text())
    files = {name: (package / name).read_bytes() for name in ["package.json", *doc["files"]]}
    maps = sorted(p.relative_to(package).as_posix() for p in (package / "maps").glob("*.png"))
    files["maps.json"] = json.dumps({m: f"rbxassetid://{i + 1}" for i, m in enumerate(maps)}).encode()

    globals_ = "game workspace Instance Enum Vector3 Vector2 Color3 CFrame Content".split()
    source = "\n".join([
        "local studio = (function(...)", (here / "mock.luau").read_text(), "end)({",
        *(f"[{json.dumps(name)}] = {literal(data)}," for name, data in files.items()), "})",
        *(f"local {name} = studio.env.{name}" for name in globals_),
        "local function assemble()", (package / "assemble.luau").read_text(), "end",
        "(function(...)", (here / "cases.luau").read_text(), "end)(studio, assemble)",
    ])
    with tempfile.TemporaryDirectory() as tmp:
        script = pathlib.Path(tmp) / "studio.luau"
        script.write_text(source)
        return subprocess.run([sys.argv[1], str(script)], timeout=120).returncode


if __name__ == "__main__":
    sys.exit(main())
