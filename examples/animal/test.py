"""Незалежна перевірка виходу CLI. Запуск python3 test.py --lib <бібліотека>."""
import argparse
from hashlib import sha256
import json
import math
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
BASE = dict(name="Тест", shape=[1.1, 0.8, 0.7, 1.25, 0.0],
            rough=[0.0, 0.0], bend=[0.0, 0.0, 0.0, 0.0])


def run(lib, config, out, *, error=False):
    result = subprocess.run([sys.executable, "-B", HERE / "export.py", "--lib", lib,
                             "--config", config, "--out", out], capture_output=True)
    assert result.returncode == (2 if error else 0), (result.returncode, result.stderr)
    if error:
        assert not result.stdout and result.stderr and b"Traceback" not in result.stderr
        return result.stderr
    else:
        return json.loads(result.stdout)["profiles"]


def triple(words):
    values = tuple(map(float, words))
    assert len(values) == 3 and all(map(math.isfinite, values)), words
    return values


def palette(path):
    colors = {}
    active = None
    for line in path.read_text(encoding="ascii").splitlines():
        if not line.strip():
            continue
        tag, *args = line.split()
        if tag == "newmtl":
            assert active is None and len(args) == 1 and args[0] not in colors
            active = args[0]
        elif tag == "Kd":
            color = triple(args)
            assert active and 0 <= min(color) <= max(color) <= 1, color
            colors[active] = color
            active = None
    assert colors and active is None
    return colors


def dot(a, b):
    return sum(x*y for x, y in zip(a, b))


def triangle(a, b, c):
    x, y, z = (v-u for u, v in zip(a, b))
    i, j, k = (v-u for u, v in zip(a, c))
    return y*k-z*j, z*i-x*k, x*j-y*i


def ribbons(vertices, strands, segments, bend):
    # Середини протилежних країв дають незалежні від ширини осі пасом.
    for i in range(strands):
        start = i*2*(segments+1)
        strip = vertices[start:start+2*(segments+1)]
        axis = [tuple((x+y)/2 for x, y in zip(left, right))
                for left, right in zip(strip[::2], strip[1::2])]
        lengths = [math.dist(a, b) for a, b in zip(axis, axis[1:])]
        assert min(lengths) > 0 and math.isclose(min(lengths), max(lengths), rel_tol=1e-6)
        # Без природного вигину навантаження вздовж Z задає кут
        # пропорційно інтегралу (1-s)² у середині кожної ланки.
        u, v, load_y, load_z = bend
        if u == v == load_y == 0:
            for j, length in enumerate(lengths):
                s = (j+0.5) / segments
                expected = math.sin(load_z * s * (3 - 3*s + s*s))
                actual = (axis[j+1][2]-axis[j][2]) / length
                assert math.isclose(actual, expected, abs_tol=1e-6), (i, j, actual, expected)


def surface(name, xyz, normals, faces, p, report):
    # Перевірка орієнтації кожної грані і попарного зшивання ребер.
    directed = set()
    used = set()
    for face in faces:
        area = triangle(*(xyz[i] for i in face))
        for a, b in zip(face, face[1:] + face[:1]):
            assert dot(area, normals[a]) > 0, (name, face)
            assert (a, b) not in directed, (name, a, b)
            directed.add((a, b))
            used.add(a)
    boundary = [(i, j) for i, j in directed if (j, i) not in directed]
    chi = len(used) - (len(directed) + len(boundary)) // 2 + len(faces)
    if name == "brush":
        n, m = report["strands"], report["segments"]
        assert len(faces) == 2*n*m and len(used) == 2*n*(m+1)
        assert chi == n and len(boundary) == n*2*(m+1)
        ribbons([xyz[i] for i in sorted(used)], n, m, p["bend"])
        return used

    # Звіряємо з неявним рівнянням еліпсоїда та його градієнтом.
    a, b, c, k, rim = p["shape"]
    socket = name == "socket"
    radius, sign = (k, -1) if socket else (1, 1)
    for i in used:
        x, y, z = xyz[i]
        assert math.isclose(math.hypot(x/a, y/b, z/c), radius, rel_tol=1e-6)
        gradient = (x/(a*a), y/(b*b), z/(c*c))
        assert math.isclose(sign*dot(normals[i], gradient), math.hypot(*gradient), rel_tol=1e-6)
    zs = [xyz[i][2] for i in used]
    assert math.isclose(min(zs), -radius*c, rel_tol=1e-6)
    assert math.isclose(max(zs), rim if socket else c, rel_tol=1e-6)
    if socket:
        assert chi == 1 and boundary
        assert all(math.isclose(xyz[i][2], rim, rel_tol=1e-6) for edge in boundary for i in edge)
    else:
        assert chi == 2 and not boundary
    return used


def inspect(out, p, report, index):
    obj, mtl = f"{index:03d}.obj", f"{index:03d}.mtl"
    assert (report["name"], report["obj"], report["mtl"]) == (p["name"], obj, mtl)
    for field in ("vertices", "faces", "materials", "strands", "segments"):
        assert type(report[field]) is int and report[field] > 0, field
    mean = report["mean_rt"]
    assert len(mean) == 2 and all(math.isfinite(d) and d >= 0 for d in mean)
    colors = palette(out / mtl)
    assert report["materials"] == len(colors)
    lines = (out / obj).read_text(encoding="ascii").splitlines()
    assert lines[0] == f"mtllib {mtl}"
    xyz, normals, references = [None], [None], {}
    objects, hashes, materials = {}, {}, set()
    name = current = None
    for line in lines[1:]:
        tag, *args = line.split()
        if tag == "o":
            name, = args
            assert name not in objects
            objects[name], hashes[name], current = [], sha256(), None
        elif tag == "usemtl":
            current, = args
            assert current in colors
        else:
            hashes[name].update((line + "\n").encode())
            if tag == "v":
                xyz.append(triple(args))
            elif tag == "vn":
                normal = triple(args)
                assert math.isclose(math.hypot(*normal), 1, rel_tol=1e-6)
                normals.append(normal)
            else:
                assert tag == "f" and len(args) == 3 and current
                materials.add(current)
                face = []
                for pair in args:
                    i, j = map(int, pair.split("//"))
                    assert 0 < i < len(xyz) and 0 < j < len(normals)
                    assert references.setdefault(i, j) == j
                    face.append(i)
                objects[name].append(face)
    assert set(objects) == {"globe", "socket", "brush"}
    assert len(xyz) == report["vertices"] + 1 and len(set(references.values())) == len(normals)-1
    assigned = {i: normals[j] for i, j in references.items()}
    assert sum(map(len, objects.values())) == report["faces"] and materials == colors.keys()
    used = set()
    for name, faces in objects.items():
        indices = surface(name, xyz, assigned, faces, p, report)
        assert used.isdisjoint(indices)
        used.update(indices)
    assert len(used) == report["vertices"]
    return {name: h.digest() for name, h in hashes.items()}, colors, mean


def files(root):
    return {p.name: sha256(p.read_bytes()).digest() for p in root.iterdir()}


def examples(lib, tmp):
    config = HERE / "profiles.json"
    profiles = json.loads(config.read_text(encoding="utf-8"))
    out = tmp / "first"
    reports = run(lib, config, out)
    assert profiles and len(reports) == len(profiles)
    for i, (p, report) in enumerate(zip(profiles, reports), 1):
        inspect(out, p, report, i)
    original = files(out)
    assert len(original) == 2*len(profiles)
    assert reports == run(lib, config, tmp / "second")
    assert original == files(tmp / "second")
    # Навіть тека з однойменними файлами має лишитися недоторканою.
    (out / "001.obj").write_bytes(b"existing")
    existing = files(out)
    run(lib, config, out, error=True)
    assert existing == files(out)
    empty = tmp / "empty"
    empty.mkdir()
    run(lib, config, empty, error=True)
    assert empty.is_dir() and not list(empty.iterdir())


def variations(lib, tmp):
    # Міняємо лише одне поле за раз, тримаючи початкові розміри.
    profiles = [BASE, dict(BASE, rough=[1, 0]), dict(BASE, rough=[0, 1]),
                dict(BASE, bend=[0, 0, 0, 0.15]),
                dict(BASE, shape=[*BASE["shape"][:4], BASE["shape"][2]])]
    config, out = tmp / "cases.json", tmp / "variants"
    config.write_text(json.dumps(profiles), encoding="utf-8")
    reports = run(lib, config, out)
    assert len(profiles) == len(reports)
    samples = [inspect(out, p, r, i) for i, (p, r) in enumerate(zip(profiles, reports), 1)]
    geometry, colors, mean = samples[0]
    for channel, (mesh, palette, rt) in enumerate(samples[1:3]):
        assert mesh == geometry and palette != colors
        assert rt[1-channel] == mean[1-channel]
        assert math.isclose(rt[channel], 1/math.tau, rel_tol=1e-6) and rt[channel] < mean[channel]
    for (mesh, palette, rt), changed in zip(samples[3:], ("brush", "socket")):
        assert {name for name in mesh if mesh[name] != geometry[name]} == {changed}
        assert (palette != colors) == (rt != mean) == (changed == "brush")


def errors(lib, tmp):
    config, out = tmp / "bad.json", tmp / "rejected"
    bad = [dict(BASE, name=" "), dict(BASE, bend=[True, 0, 0, 0]),
           dict(BASE, bend=[0, 1, 2]), dict(BASE, bend=[0, 0, 0, 1e40]),
           dict(BASE, rough=[0, -0.1]), dict(BASE, rough=[1.1, 0]),
           dict(BASE, shape=[0, 1, 1, 1.1, 0]), dict(BASE, shape=[1, 1, 1, 1.1, 2]),
           dict(BASE, shape=[1e38, 1, 1, 4, 0]),
           # k > 1 у JSON, але k = 1 у f32. Помилка ABI вже після першого OBJ.
           dict(BASE, shape=[1, 1, 1, 1.00000000001, 0])]
    duplicate = '[{"name":"duplicate",' + json.dumps(BASE)[1:] + ']'
    cases = ["[", "[]", "{}", duplicate] + [json.dumps([BASE, p]) for p in bad]
    for data in cases:
        config.write_text(data, encoding="utf-8")
        run(lib, config, out, error=True)
        assert not out.exists(), data
    # Відмовляємо за реальною геометрією, без порога кута або довжини.
    for p in (dict(BASE, bend=[0, 0, 10, 0]), dict(BASE, bend=[20, 0, 0, 0]),
              dict(BASE, shape=[1e12, 0.8, 0.7, 1.25, 0])):
        config.write_text(json.dumps([BASE, p]), encoding="utf-8")
        message = run(lib, config, out, error=True)
        assert b"002.obj" in message and not out.exists(), p
    run(tmp / "missing", HERE / "profiles.json", out, error=True)
    assert not out.exists()
    valid = [dict(BASE, bend=[12, 0, 0, 0]), dict(BASE, shape=[1e12, 8e11, 7e11, 1.25, 0])]
    config.write_text(json.dumps(valid), encoding="utf-8")
    reports = run(lib, config, out)
    assert len(reports) == len(valid)
    for i, p in enumerate(valid, 1):
        inspect(out, p, reports[i-1], i)


if __name__ == "__main__":
    if not __debug__:
        sys.exit("Запустіть Python без -O, щоб увімкнути перевірки")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lib", type=Path, required=True)
    library = parser.parse_args().lib.resolve(strict=True)
    with TemporaryDirectory() as folder:
        for case in (examples, variations, errors):
            case(library, Path(folder))
            print("ok", case.__name__)
