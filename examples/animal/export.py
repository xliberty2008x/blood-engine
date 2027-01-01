"""Експорт двох поверхонь та освітлених пасом через три функції Blood."""
import argparse
from contextlib import ExitStack
import ctypes as C
import json
import math
from pathlib import Path

SIDES, ROWS = 64, 33
STRANDS, SEGMENTS = 40, 12
FRONT = (-0.5, 0.45, 0.88)
BACK = (0.56, 0.2, -0.90)
VIEW = (0, 0, 1)


def fields(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("Повторене поле JSON")
    return result


def read_profiles(path):
    profiles = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=fields)
    if not isinstance(profiles, list) or not profiles:
        raise ValueError("Потрібен непорожній список профілів")
    sizes = {"shape": 5, "rough": 2, "bend": 4}
    for index, p in enumerate(profiles, 1):
        if not isinstance(p, dict) or p.keys() != {"name", *sizes}:
            raise ValueError(f"Профіль {index} потребує name, shape, rough, bend")
        if not isinstance(p["name"], str) or not p["name"].strip():
            raise ValueError(f"Профіль {index} потребує непорожньої назви")
        p["name"].encode("utf-8")
        for key, size in sizes.items():
            v = p[key]
            if not isinstance(v, list) or len(v) != size or any(
                type(x) not in (int, float) or not math.isfinite(C.c_float(x).value)
                for x in v
            ):
                raise ValueError(f"Профіль {index}, поле {key} потребує {size} скінченних f32")
        a, b, c, k, rim = p["shape"]
        if min(a, b, c) <= 0 or k <= 1 or not 0 <= rim <= c:
            raise ValueError(f"Профіль {index} потребує додатних осей, k > 1 та 0 ≤ rim ≤ c")
        if not all(0 <= r <= 1 for r in p["rough"]):
            raise ValueError(f"Шорсткість профілю {index} має лежати в [0,1]")
    return profiles


class Engine:
    def __init__(self, path):
        self.lib = C.CDLL(str(path.resolve(strict=True)))
        span = [C.POINTER(C.c_float), C.c_size_t]
        for name in ("orbit_mesh", "reed_tangents", "azimuth_scatter"):
            fn = getattr(self.lib, name)
            dims = [C.c_uint64, C.c_uint64] if name == "orbit_mesh" else []
            fn.argtypes = span + dims + span
            fn.restype = C.c_int32

    def call(self, name, values, count, *dims):
        data = (C.c_float * len(values))(*values)
        out = (C.c_float * count)()
        status = getattr(self.lib, name)(data, len(data), *dims, out, count)
        if status != 1:
            raise ValueError(f"{name} повернула код {status}")
        if not all(map(math.isfinite, out)):
            raise ValueError(f"{name} повернула нескінченність або NaN")
        return out


def unit(v):
    length = math.hypot(*v)
    if not length:
        raise ValueError("Невизначений напрямок")
    return tuple(x / length for x in v)


def cross(a, b):
    x, y, z = a
    u, v, w = b
    return (y*w-z*v, z*u-x*w, x*v-y*u)


def offset(p, axis, scale):
    return tuple(x + scale*d for x, d in zip(p, axis))


def xyz(v):
    return " ".join(format(x, ".12g") for x in v)


class Mesh:
    def __init__(self, stem):
        self.stem = stem
        self.lines = [f"mtllib {stem}.mtl"]
        self.colors = {}
        self.vertices = self.faces = 0
        self.positions, self.normals = [None], [None]

    def begin(self, name):
        self.part = name
        self.lines.append("o " + name)

    def vertex(self, position, normal):
        # Перевіряємо саме ті координати й нормалі, які прочитає імпортер.
        v, vn = xyz(position), xyz(normal)
        self.positions.append(tuple(map(float, v.split())))
        self.normals.append(tuple(map(float, vn.split())))
        self.lines.extend(("v " + v, "vn " + vn))
        self.vertices += 1
        return self.vertices

    def triangle(self, a, b, c):
        x, y, z = self.positions[a]
        u, v, w = self.positions[b]
        i, j, k = self.positions[c]
        dx, dy, dz = cross((u-x, v-y, w-z), (i-x, j-y, k-z))
        for index in (a, b, c):
            nx, ny, nz = self.normals[index]
            if not dx*nx + dy*ny + dz*nz > 0:
                raise ValueError(f"Профіль {self.stem}.obj, {self.part}, грань {self.faces+1}: "
                                 "вироджений або перевернутий трикутник. "
                                 "Перевірте пропорції осей і вигин пасом.")
        self.lines.append(f"f {a}//{a} {b}//{b} {c}//{c}")
        self.faces += 1

    def material(self, rgb):
        key = tuple(round(v, 4) for v in rgb)
        name = self.colors.setdefault(key, f"m{len(self.colors)}")
        self.lines.append(f"usemtl {name}")

    def write(self, folder, rollback):
        obj = self.stem + ".obj"
        mtl = self.stem + ".mtl"
        materials = [f"newmtl {name}\nKd {xyz(rgb)}\nillum 1\n" for rgb, name in self.colors.items()]
        for path, lines in ((folder / obj, self.lines), (folder / mtl, materials)):
            with path.open("x", encoding="ascii", newline="\n") as stream:
                rollback.callback(path.unlink, missing_ok=True)
                stream.write("\n".join(lines) + "\n")
        return dict(obj=obj, mtl=mtl, vertices=self.vertices, faces=self.faces,
                    materials=len(materials), strands=STRANDS, segments=SEGMENTS)


def orbit(mesh, api, shape):
    data = api.call("orbit_mesh", shape, 12*SIDES*ROWS, SIDES, ROWS)
    for layer, name in enumerate(("globe", "socket")):
        mesh.begin(name)
        mesh.material((0.12, 0.25, 0.31) if layer == 0 else (0.78, 0.57, 0.36))
        previous = []
        for row in range(ROWS):
            pole = row == 0 or (row == ROWS-1 and layer == 0)
            ring = []
            for i in range(1 if pole else SIDES):
                k = 6*((layer*ROWS+row)*SIDES+i)
                ring.append(mesh.vertex(data[k:k+3], data[k+3:k+6]))
            if pole:
                ring *= SIDES
            # Зварені полюси, замкнений шов та внутрішній обхід чаші.
            if previous:
                for i in range(SIDES):
                    a, b = previous[i-1], previous[i]
                    c, d = ring[i], ring[i-1]
                    if a != b:
                        mesh.triangle(*(a, c, b) if layer else (a, b, c))
                    if c != d:
                        mesh.triangle(*(a, d, c) if layer else (a, c, d))
            previous = ring


def ribbon(mesh, root, length, tangents, response):
    # Переносимо поперечну вісь уздовж стрічки, щоб краї змикалися.
    side = (0, 1, 0)
    point = root
    previous = None
    for j in range(SEGMENTS+1):
        t = tangents[min(j, SEGMENTS-1)]
        if 0 < j < SEGMENTS:
            t = unit(offset(t, tangents[j-1], 1))
        normal = cross(t, side)
        if math.hypot(*normal) < 1e-7:
            normal = cross(t, (0, 0, 1) if abs(t[2]) < 0.9 else (1, 0, 0))
        normal = unit(normal)
        side = unit(cross(normal, t))
        width = length * 0.02 * (1 - 0.93*j/SEGMENTS)
        left = mesh.vertex(offset(point, side, -width), normal)
        right = mesh.vertex(offset(point, side, width), normal)
        if previous:
            # Густини для двох ламп, помножені на 2π та косинус
            # падіння на циліндр. Kd містить колір за фіксованого огляду.
            axis = tangents[j-1]
            r = math.tau*response[4*(j-1)]*math.hypot(*cross(axis, unit(FRONT)))
            t_back = math.tau*response[4*(j-1)+3]*math.hypot(*cross(axis, unit(BACK)))
            mesh.material((0.07+0.10*r+0.17*t_back, 0.06+0.12*r+0.09*t_back,
                           0.05+0.15*r+0.04*t_back))
            a, b = previous
            mesh.triangle(a, left, right)
            mesh.triangle(a, right, b)
        previous = (left, right)
        if j < SEGMENTS:
            point = offset(point, tangents[j], length/SEGMENTS)


def brush(mesh, api, p):
    mesh.begin("brush")
    local = api.call("reed_tangents", p["bend"], 3*SEGMENTS)
    strands, rows = [], []
    for i in range(STRANDS):
        angle = 0.24*(i % 10 / 4.5 - 1)
        c, s = math.cos(angle), math.sin(angle)
        tangents = []
        for j in range(SEGMENTS):
            x, y, z = local[3*j:3*j+3]
            t = (c*x-s*y, s*x+c*y, z)
            tangents.append(t)
            for light in (FRONT, BACK):
                rows.extend((*t, *light, *VIEW, *p["rough"]))
        strands.append(tangents)
    result = api.call("azimuth_scatter", rows, 4*STRANDS*SEGMENTS)
    a, b, _, k, _ = p["shape"]
    for i, strand in enumerate(strands):
        layer, row = divmod(i, 10)
        root = (k*a + b*(0.24+0.04*layer), b*(0.081*row-0.40+0.023*layer), b*(0.12*layer-0.18))
        length = b*(1.25+0.11*math.sin(i*2.4))
        ribbon(mesh, root, length, strand, result[4*i*SEGMENTS:4*(i+1)*SEGMENTS])
    return [math.fsum(result[j::4])/(STRANDS*SEGMENTS) for j in (0, 3)]


def export(api, profiles, folder):
    report = []
    with ExitStack() as rollback:
        folder.mkdir()
        rollback.callback(folder.rmdir)
        for i, p in enumerate(profiles, 1):
            mesh = Mesh(f"{i:03d}")
            orbit(mesh, api, p["shape"])
            mean = brush(mesh, api, p)
            report.append(dict(name=p["name"], mean_rt=mean, **mesh.write(folder, rollback)))
        rollback.pop_all()
    return {"profiles": report}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for option in ("lib", "config", "out"):
        parser.add_argument("--" + option, type=Path, required=True)
    args = parser.parse_args()
    try:
        profiles = read_profiles(args.config)
        report = export(Engine(args.lib), profiles, args.out)
    except (OSError, ValueError, OverflowError, AttributeError, RecursionError) as exc:
        parser.error(str(exc))
    print(json.dumps(report, allow_nan=False))


if __name__ == "__main__":
    main()
