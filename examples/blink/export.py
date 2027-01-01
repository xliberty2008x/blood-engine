"""Зібрати GLB з одним нерухомим оком та анімованою парою повік."""
import argparse
from contextlib import ExitStack
import ctypes as C
import json
import math
from pathlib import Path
import struct

ROWS, ACROSS, TEMPLE = 21, 48, 8
COLUMNS = ACROSS + 1 + 2*TEMPLE
TARGETS = 6
# (час у секундах, шості частки відкриття). Нуль означає точний контакт.
KEYS = [(0., 6), (.48, 6), (.54, 5), (.57, 4), (.59, 3), (.61, 2), (.64, 1),
        (.68, 0), (.75, 0), (.81, 1), (.85, 2), (.89, 3), (.94, 4), (1., 5),
        (1.11, 6), (1.6, 6)]


def fields(items):
    result = dict(items)
    if len(result) != len(items):
        raise ValueError("Повторене поле JSON")
    return result


def profile(p):
    sizes = {"shape": 4, "opening": 5, "iris": 3}
    if not isinstance(p, dict) or p.keys() != {"name", *sizes}:
        raise ValueError("Потрібні name, shape, opening, iris")
    if not isinstance(p["name"], str) or not p["name"].strip():
        raise ValueError("Вкажіть назву профілю")
    p["name"].encode("utf-8")
    for k, n in sizes.items():
        v = p[k]
        if not isinstance(v, list) or len(v) != n or any(
            type(x) not in (int, float) or not math.isfinite(C.c_float(x).value) for x in v
        ):
            raise ValueError(f"Поле {k} потребує {n} скінченних f32")
    a, b, c, rim = p["shape"]
    width, down, up, contact, tilt = p["opening"]
    if min(a, b, c) <= 0 or not 0 <= rim <= c:
        raise ValueError("Півосі мають бути додатними, рівень краю між 0 і c")
    if not (0 < width < 1 and down > 0 and up > 0 and -down <= contact <= up
            and width**2 + tilt**2 < 1):
        raise ValueError("Перевірте ширину, висоту, лінію контакту та нахил щілини")
    if not all(0 <= x <= 1 for x in p["iris"]):
        raise ValueError("Канали кольору мають бути в [0, 1]")


class GLB:
    def __init__(self):
        self.blob = bytearray()
        self.doc = dict(asset={"version": "2.0", "generator": "Blood Engine"},
                        scene=0, scenes=[dict(nodes=[0, 1])], nodes=[], meshes=[],
                        materials=[], bufferViews=[], accessors=[])

    def add(self, values, width=3, *, indices=False):
        count = len(values)
        fmt = "<" + str(count*width) + ("H" if indices else "f")
        flat = values if width == 1 else [x for row in values for x in row]
        data = struct.pack(fmt, *flat)
        if not indices:
            flat = struct.unpack(fmt, data)
            if not all(map(math.isfinite, flat)):
                raise ValueError("Числа не вміщуються у GLB. Змініть масштаб")
        view = len(self.doc["bufferViews"])
        entry = dict(buffer=0, byteOffset=len(self.blob), byteLength=len(data))
        if indices or width == 3:
            entry["target"] = 34963 if indices else 34962
        self.doc["bufferViews"].append(entry)
        self.blob.extend(data)
        self.blob.extend(bytes(-len(data) % 4))
        bounds = [flat[i::width] for i in range(width)]
        self.doc["accessors"].append(dict(bufferView=view, type="SCALAR" if width == 1 else "VEC3",
                                          componentType=5123 if indices else 5126, count=count,
                                          min=list(map(min, bounds)), max=list(map(max, bounds))))
        return view

    def vectors(self, accessor):
        view = self.doc["bufferViews"][accessor]
        offset = view["byteOffset"]
        return list(struct.iter_unpack("<fff", self.blob[offset:offset+view["byteLength"]]))

    def surface(self, name, positions, normals, colors, indices, roughness):
        node = len(self.doc["meshes"])
        attrs = dict(POSITION=self.add(positions), NORMAL=self.add(normals), COLOR_0=self.add(colors))
        primitive = dict(attributes=attrs, indices=self.add(indices, 1, indices=True), material=node)
        for x, y, z in self.vectors(attrs["NORMAL"]):
            if abs(math.hypot(x, y, z)-1.) > 1e-6:
                raise ValueError("Втрачено одиничну нормаль, перевірте пропорції осей")
        self.doc["nodes"].append(dict(name=name, mesh=node))
        self.doc["meshes"].append(dict(name=name, primitives=[primitive]))
        pbr = dict(roughnessFactor=roughness, metallicFactor=0)
        self.doc["materials"].append(dict(name=name, pbrMetallicRoughness=pbr))
        return primitive

    def finish(self):
        self.doc["buffers"] = [dict(byteLength=len(self.blob))]
        meta = json.dumps(self.doc, separators=(",", ":"), allow_nan=False).encode()
        meta += b" " * (-len(meta) % 4)
        return (struct.pack("<4sIII4s", b"glTF", 2, 28 + len(meta) + len(self.blob), len(meta), b"JSON")
                + meta + struct.pack("<I4s", len(self.blob), b"BIN\0") + self.blob)


def globe(model, shape, iris):
    a, b, c, rim = shape
    sides = 96
    points, normals, colors, faces = [], [], [], []
    # Щільніші кільця біля зіниці й лімба. Пігмент рухається разом із сіткою.
    rings = [0., .18, .26, .271] + [.28 + .015*i for i in range(20)]
    rings += [.58, .6, .62] + [.62 + (math.pi-.62)*i/36 for i in range(1, 37)]
    for j, t in enumerate(rings):
        pole = j in (0, len(rings)-1)
        start = len(points)
        for i in range(1 if pole else sides):
            angle = math.tau*i / sides
            x, y = math.sin(t)*math.cos(angle), math.sin(t)*math.sin(angle)
            z = math.cos(t)
            points.append((a*x, b*y, c*z-rim))
            n = (x/a, y/b, z/c)
            length = math.hypot(*n)
            normals.append(tuple(v / length for v in n))
            if t < .28:
                color = (.006, .004, .009)
            elif t < .6:
                fiber = .79 + .13*math.sin(31*angle + 3*t) + .08*math.cos(43*angle - 8*t)
                envelope = .12 + .88*math.sin(math.pi*(t-.28)/.32)
                color = tuple(channel*fiber*envelope for channel in iris)
            else:
                color = (.76, .72, .64)
            colors.append(color)
        if j:
            for i in range(sides):
                k = (i+1) % sides
                if j == 1:
                    faces.extend((0, start+i, start+k))
                elif pole:
                    faces.extend((prev+i, start, prev+k))
                else:
                    faces.extend((prev+i, start+i, start+k, prev+i, start+k, prev+k))
        prev = start
    part = model.surface("globe", points, normals, colors, faces, .19)
    encoded = unit_space(model.vectors(part["attributes"]["POSITION"]), shape)
    for i, j, k in zip(faces[::3], faces[1::3], faces[2::3]):
        if det(encoded[i], encoded[j], encoded[k]) <= 0:
            raise ValueError("Вироджена грань яблука, перевірте масштаб")
    # Після запису f32 навіть нормалізоване яблуко може вийти за радіус 1.
    return max(1., max(math.hypot(*p) for p in encoded))


def tracks(p, closure):
    a, b, _, _ = p["shape"]
    width, down, up, contact, tilt = p["opening"]
    values = []
    for i in range(-TEMPLE, ACROSS + TEMPLE + 1):
        if 0 <= i <= ACROSS:
            u = math.sin(math.pi*(i/ACROSS-.5))
            w = math.sqrt(max(0., 1-u*u))
            x, center = u*width, tilt*u
        else:
            # Поза кутиками обидва краї йдуть разом до бічних полюсів.
            v = (1 - max(-i, i-ACROSS)/(TEMPLE+1))*math.acos(width)
            side = -1 if i < 0 else 1
            x = side*math.cos(v)
            center = side*tilt*math.sin(v)/math.sqrt(1-width*width)
            w = 0.
        values.extend((a*x, b*(center-down*w), b*(center+up*w), b*(center+contact*w), closure))
    return values


def sample(sweep, p, closure):
    a, b, c, rim = p["shape"]
    shape = (C.c_float*4)(a, b, c, rim)
    columns = (C.c_float*(5*COLUMNS))(*tracks(p, closure))
    output = (C.c_float*(12*COLUMNS*ROWS))()
    status = sweep(shape, len(shape), columns, len(columns), ROWS, output, len(output))
    if status != 1:
        raise ValueError(f"blink_sweep повернула {status}. Перевірте форму та краї щілини")
    points, normals = [], []
    # Радіальний зазор компенсує хорди між сусідніми ключами й вершинами.
    for i in range(0, len(output), 6):
        x, y, z, nx, ny, nz = output[i:i+6]
        points.append((1.03*x, 1.03*y, 1.03*(z+rim)-rim))
        normals.append((nx, ny, nz))
    points.extend([(-a*1.03, 0., -rim), (a*1.03, 0., -rim)])
    normals.extend([(-1., 0., 0.), (1., 0., 0.)])
    return points, normals


def lid_mesh():
    colors, faces = [], []
    pole = 2*COLUMNS*ROWS
    for layer in (0, 1):
        start = layer*ROWS*COLUMNS
        for row in range(ROWS):
            for column in range(COLUMNS):
                edge = .17 if row == 0 and TEMPLE < column < COLUMNS-TEMPLE-1 else 1.
                tone = edge*(.8+.2*math.sin(row*math.pi/(ROWS-1)))
                colors.append((.40*tone, .215*tone, .14*tone))
            if row == ROWS-1:
                continue
            s = start+row*COLUMNS
            for i in range(s, s+COLUMNS-1):
                j = i+COLUMNS
                # Симетричні діагоналі обходять різкий вигин кутиків.
                if i-s < COLUMNS//2:
                    faces.extend((i, i+1, j, j, i+1, j+1) if layer else (i, j, i+1, j, j+1, i+1))
                else:
                    faces.extend((i, i+1, j+1, i, j+1, j) if layer else (i, j+1, i+1, i, j, j+1))
            q = s+COLUMNS-1
            faces.extend((pole, s, s+COLUMNS, q, pole+1, q+COLUMNS) if layer else
                         (pole, s+COLUMNS, s, q, q+COLUMNS, pole+1))
    colors.extend([(.32, .172, .112)]*2)
    return colors, faces


def unit_space(points, shape):
    a, b, c, rim = shape
    return [(x/a, y/b, (z+rim)/c) for x, y, z in points]


def det(a, b, c):
    x, y, z = a
    u, v, w = b
    l, m, q = c
    return x*(v*q-w*m)+y*(w*l-u*q)+z*(u*m-v*l)


def certify(first, second, faces, phase, globe_radius):
    for idx in range(0, len(faces), 3):
        i, j, k = faces[idx:idx+3]
        a, b, c = first[i], first[j], first[k]
        d, e, f = second[i], second[j], second[k]
        # Знак орієнтації трикутника при лінійній інтерполяції задає
        # кубічний поліном. Достатньо додатних коефіцієнтів Бернштейна.
        orientation = min(det(a, b, c), det(d, b, c) + det(a, e, c) + det(a, b, f),
                          det(d, e, c) + det(d, b, f) + det(a, e, f), det(d, e, f))
        # Усі вершини двох ключів мають лежати за однією опорною
        # площиною еліпсоїда, включно з похибкою чисел GLB.
        vertices = (a, b, c, d, e, f)
        x, y, z = map(sum, zip(*vertices))
        support = min(x*u+y*v+z*w for u, v, w in vertices)
        if orientation <= 0 or support <= (globe_radius + .00001)*math.hypot(x, y, z):
            raise ValueError(f"Форма {phase}, грань {1+idx//3}. Не підтверджено орієнтацію "
                             "чи зазор. Зменште розкриття або нахил щілини")


def encode(sweep, p):
    profile(p)
    model = GLB()
    globe_radius = globe(model, p["shape"], p["iris"])
    colors, faces = lid_mesh()
    # Базова форма зімкнена. При нульових вагах контакт точний навіть
    # після запису різниць цільових форм в одинарній точності.
    positions, normals = sample(sweep, p, 1.)
    lid = model.surface("lids", positions, normals, colors, faces, .64)
    lid["targets"] = []

    def delta(new, old):
        return model.add([(x-a, y-b, z-c) for (x, y, z), (a, b, c) in zip(new, old)])

    base = model.vectors(lid["attributes"]["POSITION"])
    previous = unit_space(base, p["shape"])
    for phase in range(1, TARGETS+1):
        pos, norm = sample(sweep, p, 1.-phase/TARGETS)
        target = dict(POSITION=delta(pos, positions), NORMAL=delta(norm, normals))
        lid["targets"].append(target)
        change = model.vectors(target["POSITION"])
        actual = [(x+u, y+v, z+w) for (x, y, z), (u, v, w) in zip(base, change)]
        current = unit_space(actual, p["shape"])
        certify(previous, current, faces, phase, globe_radius)
        previous = current
    model.doc["meshes"][1]["weights"] = [0.]*(TARGETS-1)+[1.]
    times = model.add([t for t, _ in KEYS], 1)
    values = [float(i == phase) for _, phase in KEYS for i in range(1, TARGETS+1)]
    sampler = dict(input=times, output=model.add(values, 1), interpolation="LINEAR")
    channel = dict(sampler=0, target=dict(node=1, path="weights"))
    model.doc["animations"] = [dict(name="blink", samplers=[sampler], channels=[channel])]
    accessors = model.doc["accessors"]
    primitives = [m["primitives"][0] for m in model.doc["meshes"]]
    stats = dict(vertices=sum(accessors[m["attributes"]["POSITION"]]["count"] for m in primitives),
                 triangles=sum(accessors[m["indices"]]["count"] for m in primitives)//3,
                 columns=COLUMNS, rows=ROWS, targets=TARGETS, duration=KEYS[-1][0])
    return model.finish(), stats


def export(lib, config, out):
    profiles = json.loads(config.read_text(encoding="utf-8"), object_pairs_hook=fields)
    if not isinstance(profiles, list) or not profiles:
        raise ValueError("Потрібен непорожній список профілів")
    sweep = C.CDLL(str(lib.resolve(strict=True))).blink_sweep
    span = [C.POINTER(C.c_float), C.c_size_t]
    sweep.argtypes = span*2 + [C.c_uint64] + span
    sweep.restype = C.c_int32
    result = []
    with ExitStack() as cleanup:
        out.mkdir()
        cleanup.callback(out.rmdir)
        for index, p in enumerate(profiles, 1):
            name = f"{index:03d}.glb"
            try:
                data, report = encode(sweep, p)
            except (ValueError, OverflowError, struct.error) as exc:
                raise ValueError(f"{name} — {exc}") from exc
            path = out/name
            with path.open("xb") as stream:
                cleanup.callback(path.unlink, missing_ok=True)
                stream.write(data)
            result.append(dict(name=p["name"], glb=name, **report))
        cleanup.pop_all()
    return dict(profiles=result)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    for field in ("lib", "out", "config"):
        cli.add_argument("--"+field, type=Path, required=True)
    args = cli.parse_args()
    try:
        print(json.dumps(export(args.lib, args.config, args.out), allow_nan=False))
    except (OSError, AttributeError, ValueError, OverflowError, RecursionError) as error:
        cli.error(str(error))
