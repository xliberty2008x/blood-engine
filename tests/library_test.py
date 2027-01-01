#!/usr/bin/env python3
"""Every item of the library loads in any scene, takes the least and the most of each number, and does not
change without a new version. Run after a change of an item: library_test.py ENGINE --update"""
import json, pathlib, subprocess, sys, tempfile

REPO = pathlib.Path(__file__).resolve().parent.parent
LIBRARY = REPO / "library"
INDEX = LIBRARY / "index.json"


def check(engine, folder, item, choice, at):
    scene = folder / "scene.json"
    scene.write_text(json.dumps({
        "format": "blood.scene/1", "name": "library-test",
        "use": [{"id": "item", "file": str(item), "at": at, "set": choice}],
        "materials": [{"id": "floor"}],
        "objects": [{"id": "floor", "shape": {"kind": "box", "size": [40, 0.2, 40]}, "at": [0, -0.1, 0], "material": "floor"}],
        "cameras": [{"id": "c", "eye": [0, 30, 120], "target": [0, 1, 0]}],
        "render": {"width": 64, "height": 64, "samples": 1, "ambient": "#ffffff", "ambient_power": 1}}))
    # An item with a weight has to be laid on the floor before it can be looked at.
    (folder / "scene.rest.glb").unlink(missing_ok=True)
    for command in ("settle", "check"):
        run = subprocess.run([engine, command, scene], capture_output=True, text=True)
        out = json.loads(run.stdout)
        if not out["ok"] or run.returncode:
            raise SystemExit(f"{item.name} with {choice} at {at}, {command}: {out['findings']}")
    return {m["name"]: m["value"] for m in out["measures"]}


def main():
    engine, update = sys.argv[1], "--update" in sys.argv
    old = json.loads(INDEX.read_text()) if INDEX.exists() else {}
    new, wrong = {}, []
    with tempfile.TemporaryDirectory() as tmp:
        folder = pathlib.Path(tmp)
        for item in sorted(LIBRARY.glob("*.json")):
            if item == INDEX:
                continue
            piece = json.loads(item.read_text())
            name = item.stem
            here = check(engine, folder, item, {}, [0, 0, 0])
            there = check(engine, folder, item, {}, [3, 0, -2])
            if here["item.fingerprint"] != there["item.fingerprint"]:
                wrong.append(f"{name}: differs from one place to another")
            for key, param in piece.get("params", {}).items():
                for end in ("min", "max"):
                    if end in param:
                        check(engine, folder, item, {key: param[end]}, [0, 0, 0])
            row = {"version": piece["version"], "fingerprint": int(here["item.fingerprint"]), "about": piece["about"]}
            new[name] = row
            before = old.get(name)
            if before and before["fingerprint"] != row["fingerprint"] and before["version"] == row["version"]:
                wrong.append(f"{name}: the file changed, so raise its version, then run with --update")
            elif before != row and not update:
                wrong.append(f"{name}: index.json is behind, run with --update")
    if set(old) - set(new) and not update:
        wrong.append(f"index.json names items that are gone: {sorted(set(old) - set(new))}")
    if update and not any("raise its version" in w for w in wrong):
        INDEX.write_text(json.dumps(new, ensure_ascii=False, indent=1) + "\n")
        wrong = [w for w in wrong if "differs" in w]
    if wrong:
        raise SystemExit("\n".join(wrong))
    print(f"ok: {len(new)} items")


if __name__ == "__main__":
    main()
