#!/usr/bin/env python3
"""The motion check finds planted faults where they are, in millimetres, and refuses what it cannot
measure. Expected numbers come from plane geometry written out here, not from the check itself."""
import array
import copy
import json
import math
import pathlib
import random
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent.parent / "examples" / "support-audit"
sys.dont_write_bytecode = True
sys.path.insert(0, str(HERE))
import audit  # noqa: E402
import make  # noqa: E402


def plane(a, b, c, ticks=None, sink=0.0):
    """y = a + b x + c z on a 1 m square around the origin, sink metres lower in each next layer."""
    table = {"x0": -0.5, "z0": -0.5, "pitch": 0.25, "nx": 5, "nz": 5}
    if ticks:
        table["ticks"] = ticks
    table["y"] = [a + b * (-0.5 + x * 0.25) + c * (-0.5 + z * 0.25) - sink * k
                  for k in range(len(ticks or [0])) for z in range(5) for x in range(5)]
    return table


def foot(field, places, points=None, loads=None, **more):
    poses = [{"tick": i * 20, "joint": [1, 0, 0, p[0], 0, 1, 0, p[1], 0, 0, 1, p[2]],
              "load_n": (loads or [100] * len(places))[i]} for i, p in enumerate(places)]
    return {"format": "support-audit/1", "hz": 600, "field": field, **more,
            "supports": [{"id": "foot", "contact_n": 20, "points": points or {"sole": [0, 0, 0]}, "poses": poses}]}


def rows(data):
    return audit.audit(data)["supports"]["foot"]["poses"]


def near(a, b):
    assert a is not None and abs(a - b) < 1e-6, (a, b)


def refuses(code, data):
    try:
        audit.audit(data)
    except audit.Bad as error:
        assert error.code == code, (code, str(error))
        return
    raise AssertionError(f"accepted what must fail with {code}")


def planted():
    found = {(name, r["tick"], what) for name, f in audit.audit(make.motion())["supports"].items()
             for r in f["poses"] for what in r["over"] if what != "creep"}
    assert found == {("left", 200, "slip"), ("right", 420, "lift"), ("left", 800, "sink")}, found
    worst = audit.audit(make.motion())["supports"]
    near(worst["left"]["worst"]["slip"]["mm"], 6)
    near(worst["right"]["worst"]["lift"]["mm"], 8)
    near(worst["left"]["worst"]["sink"]["mm"], 9)
    assert not any(r["over"] for f in audit.audit(make.motion(False))["supports"].values() for r in f["poses"])


def slopes():
    """On any slope a slide along it is its length, and a distance to it is the perpendicular."""
    rng = random.Random(7)
    for _ in range(200):
        a, b, c = (rng.uniform(-0.5, 0.5) for _ in range(3))
        x, z, dx, dz, gap = (rng.uniform(-0.2, 0.2) for _ in range(5))
        k = math.sqrt(1 + b * b + c * c)
        on = lambda u, v: (u, a + b * u + c * v, v)
        r = rows(foot(plane(a, b, c), [on(x, z), on(x + dx, z + dz)]))
        near(r[1]["slip"], 1000 * math.sqrt(dx * dx + dz * dz + (b * dx + c * dz) ** 2))
        off = (x - gap * b / k, a + b * x + c * z + gap / k, z - gap * c / k)
        r = rows(foot(plane(a, b, c), [off]))
        near(r[0]["lift"], 1000 * max(gap, 0))
        near(r[0]["sink"], 1000 * max(-gap, 0))


def standing():
    # Snow gives way under the foot, on a slope too: the foot goes down with it and does not slide.
    r = rows(foot(plane(0, 0.3, 0, [0, 20], 0.05), [(0, 0, 0), (0, -0.05, 0)]))
    near(r[1]["slip"], 0), near(r[1]["sink"], 0), near(r[1]["lift"], 0)
    # A slow slide is small in each pose and adds up.
    r = rows(foot(plane(0, 0, 0), [(i * 0.001, 0, 0) for i in range(11)]))
    near(max(q["slip"] for q in r[1:]), 1), near(r[10]["creep"], 10)
    # A foot that leaves the ground takes a step. It starts anew.
    r = rows(foot(plane(0, 0, 0), [(0, 0, 0), (0.1, 0.1, 0), (0.2, 0, 0)], loads=[100, 0, 100]))
    assert r[1]["slip"] is r[1]["lift"] is r[2]["slip"] is None and r[1]["sink"] == 0, r
    # The threshold itself counts as loaded.
    assert [q["loaded"] for q in rows(foot(plane(0, 0, 0), [(0, 0, 0)] * 2, loads=[20, 19.99]))] == [True, False]


def rolling():
    """Heel, then the whole sole, then the toe. Turning about a resting point is not a slide."""
    def turn(angle, px):
        c, s = math.cos(angle), math.sin(angle)
        return [c, -s, 0, px - c * px, s, c, 0, -s * px, 0, 0, 1, 0]
    data = foot(plane(0, 0, 0), [(0, 0, 0)] * 3, {"heel": [0, 0, 0], "toe": [0.2, 0, 0]})
    for pose, joint in zip(data["supports"][0]["poses"], (turn(0.5, 0), turn(0, 0), turn(-0.5, 0.2))):
        pose["joint"] = joint
    r = rows(data)
    near(r[1]["slip"], 0), near(r[2]["slip"], 0), near(r[0]["lift"], 0), near(r[2]["lift"], 0)
    # A loaded foot that hangs cannot hide a jump aside.
    near(rows(foot(plane(0, 0, 0), [(0, 0, 0), (0.03, 0.01, 0)]))[1]["slip"], 30)


def refusals():
    good = foot(plane(0, 0, 0), [(0, 0, 0), (0, 0, 0)])
    audit.audit(good)

    def broken(code, change):
        data = copy.deepcopy(good)
        change(data)
        refuses(code, data)

    sup = lambda d: d["supports"][0]
    broken("format", lambda d: d.update(format="support-audit/2"))
    broken("unknown_field", lambda d: d.update(near=3))
    broken("unknown_field", lambda d: d.update(limits_mm={"slide": 1}))
    broken("missing_field", lambda d: sup(d).pop("contact_n"))
    broken("not_a_number", lambda d: sup(d)["poses"][0].update(load_n=float("nan")))
    broken("not_a_number", lambda d: sup(d)["poses"][0].update(load_n=True))
    broken("wrong_length", lambda d: sup(d)["poses"][1]["joint"].append(1))
    broken("ticks_out_of_order", lambda d: sup(d)["poses"][1].update(tick=0))
    broken("not_a_whole_number", lambda d: sup(d)["poses"][1].update(tick=20.5))
    broken("wrong_length", lambda d: d["field"]["y"].pop())
    broken("not_positive", lambda d: d["field"].update(pitch=0))
    broken("no_ground", lambda d: d.update(field=plane(0, 0, 0, [0, 40])))
    broken("repeated_name", lambda d: d["supports"].append(copy.deepcopy(sup(d))))
    # The last node still belongs to the field. One step further is not measured, and it is said.
    r = rows(foot(plane(0, 0, 0), [(0.5, 0, 0.5), (0.5001, 0, 0)]))
    assert "outside" not in r[0] and r[1]["outside"] == ["sole"] and r[1]["lift"] is None, r


def command():
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)

        def run(name, data, *more):
            (tmp / name).write_text(json.dumps(data))
            done = subprocess.run([sys.executable, "-B", HERE / "audit.py", tmp / name, *more], capture_output=True, text=True)
            return done.returncode, done.stdout + done.stderr

        code, text = run("walk.json", make.motion(), "--fps", "30", "--report", tmp / "out.json")
        assert code == 1 and "frame 10  slip 6.00 mm" in text, text
        report = json.loads((tmp / "out.json").read_text())
        assert json.loads((tmp / "walk.json").read_text()) == make.motion(), "the motion changed"
        assert run("clean.json", make.motion(False))[0] == 0
        assert run("bad.json", {})[0] == 2
        assert run("edge.json", foot(plane(0, 0, 0), [(0.6, 0, 0)]))[0] == 2
        code, text = run("walk.json", make.motion(), "--report", tmp / "walk.json")
        assert code == 2 and "same_file" in text, text
        # The same heights from a binary file give the same report, up to float32.
        data = make.motion()
        raw = array.array("f", data["field"].pop("y"))
        if sys.byteorder == "big":
            raw.byteswap()
        (tmp / "ground.f32").write_bytes(raw.tobytes())
        data["field"]["y_f32"] = "ground.f32"
        assert run("walk2.json", data, "--report", tmp / "out2.json")[0] == 1
        other = json.loads((tmp / "out2.json").read_text())
        for name, one in report["supports"].items():
            for a, b in zip(one["poses"], other["supports"][name]["poses"]):
                assert a["over"] == b["over"]
                for what in audit.MEASURES:
                    assert a[what] is b[what] is None or abs(a[what] - b[what]) < 1e-3, (a, b)
        (tmp / "ground.f32").write_bytes(raw.tobytes()[:-4])
        assert run("walk2.json", data)[0] == 2


if __name__ == "__main__":
    tests = (planted, slopes, standing, rolling, refusals, command)
    for test in tests:
        test()
    print(f"support audit: passed={len(tests)} failed=0")
