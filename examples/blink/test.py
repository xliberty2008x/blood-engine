"""Прочитати GLB як незалежний споживач та перевірити анімацію повік."""
import argparse
from hashlib import sha256
import json
import math
from pathlib import Path
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent


def run(lib, config, out, fail=False):
    proc = subprocess.run([sys.executable, "-B", HERE/"export.py", "--lib", lib,
                           "--config", config, "--out", out], capture_output=True)
    assert proc.returncode == (2 if fail else 0), proc.stderr
    if fail:
        assert not proc.stdout and proc.stderr and b"Traceback" not in proc.stderr
    else:
        return json.loads(proc.stdout)["profiles"]


def read(path):
    buf = path.read_bytes()
    assert struct.unpack_from("<4sII", buf) == (b"glTF", 2, len(buf))
    size, tag = struct.unpack_from("<I4s", buf, 12)
    assert size % 4 == 0 and tag == b"JSON"
    doc = json.loads(buf[20:20+size])
    length, tag = struct.unpack_from("<I4s", buf, 20+size)
    blob = memoryview(buf)[28+size:]
    assert tag == b"BIN\0" and len(blob) == length and length % 4 == 0
    assert doc["buffers"] == [dict(byteLength=length)]
    assert doc["asset"]["version"] == "2.0" and doc["scenes"][doc["scene"]]["nodes"] == [0, 1]
    arrays = []
    for spec in doc["accessors"]:
        view = doc["bufferViews"][spec["bufferView"]]
        start = view["byteOffset"]
        assert start % 4 == 0 and view["buffer"] == 0
        data = blob[start:start+view["byteLength"]]
        width = {"VEC3": 3, "SCALAR": 1}[spec["type"]]
        fmt = "<" + {5123: "H", 5126: "f"}[spec["componentType"]]*width
        values = list(struct.iter_unpack(fmt, data))
        assert len(values) == spec["count"] and all(math.isfinite(x) for v in values for x in v)
        for column, lo, hi in zip(zip(*values), spec["min"], spec["max"]):
            assert min(column) == lo and max(column) == hi
        arrays.append([v[0] for v in values] if width == 1 else values)
    return doc, arrays


def surface(doc, arrays, i):
    mesh = doc["meshes"][doc["nodes"][i]["mesh"]]
    part, = mesh["primitives"]
    p, n, colors = [arrays[part["attributes"][key]] for key in ("POSITION", "NORMAL", "COLOR_0")]
    assert len(p) == len(n) == len(colors) and all(0 <= x <= 1 for v in colors for x in v)
    ix = arrays[part["indices"]]
    assert len(ix) % 3 == 0 and set(ix) == set(range(len(p)))
    return p, n, list(zip(ix[::3], ix[1::3], ix[2::3])), part.get("targets", [])


def check_shape(state, shape, scale, faces):
    points, normals = state
    a, b, c, rim = shape
    unit = [(x/a, y/b, (z+rim)/c) for x, y, z in points]
    for (x, y, z), n in zip(unit, normals):
        assert abs(math.hypot(x, y, z)-scale) < 1e-6
        expected = (x/a, y/b, z/c)
        length = math.hypot(*expected)
        assert math.dist(n, tuple(v/length for v in expected)) < 1e-6
    for i, j, k in faces:
        x, y, z = unit[i]
        u, v, w = unit[j]
        l, m, q = unit[k]
        assert x*(v*q-w*m)+y*(w*l-u*q)+z*(u*m-v*l) > 0, (i, j, k)
    return unit


def clearance(first, second, faces):
    # Шість вершин обох трикутників лежать за однією дотичною
    # площиною одиничної кулі. Отже, усі інтерполяції теж зовні.
    for i, j, k in faces:
        verts = (first[i], first[j], first[k], second[i], second[j], second[k])
        x, y, z = map(sum, zip(*verts))
        assert min(a*x+b*y+c*z for a, b, c in verts) > math.hypot(x, y, z), (i, j, k)


def inspect(path, report, p):
    doc, data = read(path)
    g, gn, sphere, fixed = surface(doc, data, 0)
    points, normals, faces, targets = surface(doc, data, 1)
    assert len(g)+len(points) == report["vertices"]
    assert len(sphere)+len(faces) == report["triangles"]
    assert not fixed and len(targets) == report["targets"] == 6
    check_shape((g, gn), p["shape"], 1., sphere)
    anim, = doc["animations"]
    channel, = anim["channels"]
    assert channel["target"] == dict(node=1, path="weights")
    sampler = anim["samplers"][channel["sampler"]]
    times, weights = data[sampler["input"]], data[sampler["output"]]
    assert sampler["interpolation"] == "LINEAR" and all(a < b for a, b in zip(times, times[1:]))
    assert times[0] == 0 and math.isclose(times[-1], report["duration"], abs_tol=1e-6)
    assert len(weights) == len(times)*6 and set(weights) == {0, 1}
    assert doc["meshes"][1]["weights"] == weights[:6] == weights[-6:]
    phases = []
    for i in range(0, len(weights), 6):
        blend = weights[i:i+6]
        assert sum(blend) <= 1
        phases.append(blend.index(1)+1 if sum(blend) else 0)
    assert phases == [6, 6, 5, 4, 3, 2, 1, 0, 0, 1, 2, 3, 4, 5, 6, 6]
    assert [round(t, 5) for t, phase in zip(times, phases) if phase == 0] == [.68, .75]

    def apply(key, base, target):
        delta = data[target[key]]
        assert len(base) == len(delta)
        return [(x+dx, y+dy, z+dz) for (x, y, z), (dx, dy, dz) in zip(base, delta)]

    cols, rows = report["columns"], report["rows"]
    layer = cols*rows
    assert len(points) == 2*layer+2 and points[:cols] == points[layer:layer+cols]
    a, b, _, _ = p["shape"]
    width, down, up, contact, tilt = p["opening"]
    previous = check_shape((points, normals), p["shape"], 1.03, faces)
    for phase, target in enumerate(targets, 1):
        now = apply("POSITION", points, target)
        n = apply("NORMAL", normals, target)
        current = check_shape((now, n), p["shape"], 1.03, faces)
        clearance(previous, current, faces)
        previous = current
        for anchor in (layer-cols, 2*layer-cols):
            assert now[anchor:anchor+cols] == points[anchor:anchor+cols]
        for j in range(cols):
            x, lo, _ = now[j]
            x2, hi, _ = now[layer+j]
            assert x == x2 and lo <= hi
            if 8 < j < cols-9:
                u = x/(1.03*a*width)
                w = math.sqrt(1-u*u)
                for value, end in ((lo, -down), (hi, up)):
                    expect = tilt*u+w*(contact + (end-contact)*phase/6)
                    assert abs(value/(1.03*b)-expect) < 1e-6
            else:
                assert now[j] == now[layer+j]


def hashes(folder):
    return {f.name:sha256(f.read_bytes()).digest() for f in folder.iterdir()}


def check_support():
    # Мала грань за одиничною сферою, але в межах похибки більшого яблука.
    from export import certify
    face = [(-.001, -.001, 1.0002), (.001, -.001, 1.0002), (0., .002, 1.0002)]
    certify(face, face, [0, 1, 2], 1, 1.)
    try:
        certify(face, face, [0, 1, 2], 1, 1.0009)
    except ValueError:
        return
    raise AssertionError("Не враховано радіус після запису GLB")


def verify(lib, tmp):
    check_support()
    config = HERE/"profiles.json"
    profiles = json.loads(config.read_text())
    out = tmp/"first"
    reports = run(lib, config, out)
    assert len(reports) == len(profiles) == len(hashes(out)) == 3
    for j, (item, p) in enumerate(zip(reports, profiles), 1):
        assert item["glb"] == f"{j:03d}.glb" and item["name"] == p["name"]
        inspect(out/item["glb"], item, p)
    assert reports == run(lib, config, tmp/"second")
    assert hashes(tmp/"second") == hashes(out)
    run(lib, config, out, fail=True)
    assert hashes(tmp/"second") == hashes(out)
    print("ok GLB, topology, animation, clearance and replay")

    plan, bad = tmp/"cases.json", tmp/"partial"
    good = profiles[0]
    cases = [dict(good, name=False), dict(good, shape=[1, 0, 1, 0]),
             dict(good, shape=[1, 1, 1, 2]), dict(good, iris=[0, True, 0]),
             dict(good, iris=[-1, 0, 0]), dict(good, opening=[.7, .3, .4, .5, .1]),
             dict(good, opening=[.7, .4, 1.1, .1, .2]),
             # Усі краї в еліпсі, але між ключами зазор не підтверджено.
             dict(good, opening=[.8, .99, .99, -.98, 0])]
    for text in ["[", "[]", '[{"a": 1, "a": 2}]'] + [json.dumps([good, c]) for c in cases]:
        plan.write_text(text)
        run(lib, plan, bad, fail=True)
        assert not bad.exists()
    print("ok invalid profiles and rollback")


if __name__ == "__main__":
    if not __debug__:
        sys.exit("Запустіть Python без -O")
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--lib", type=Path, required=True)
    with TemporaryDirectory() as directory:
        verify(cli.parse_args().lib.resolve(strict=True), Path(directory))
