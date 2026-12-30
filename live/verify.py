"""Black-box tests for the native executable built by ./run.sh."""
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

EXE = Path(__file__).resolve().parents[1] / ".work/live/live"
W, H = 384, 216


def ray(x, y):
    # Eye (0, 3.6, 7.2) looks at (0, 0.6, 0). One unit forward along
    # the optical axis per ray parameter. Vertical focal length is 270 px.
    u, v = (x - W/2) / 270, (H/2 - y) / 270
    return u, (12*v-5)/13, (-5*v-12)/13


def hit(x, y):
    a, b, c = ray(x, y)
    t = -3.6 / b if b < 0 else math.inf
    if abs(t*a) > 3.4 or abs(7.2+t*c) > 3:
        t = math.inf
    nearest = (t, 0 if math.isfinite(t) else -1)
    for index, (left, right, top, back, front) in enumerate([
        (-2.4, -1.2, 1.7, -1.2, 0), (-0.5, 0.5, 1.1, -1.7, -0.7), (-1.2, -0.2, 0.72, 0.5, 1.5)
    ], 1):
        if b >= 0 or (a == 0 and not left <= 0 <= right):
            continue
        lo, hi = sorted((left/a, right/a)) if a else (-math.inf, math.inf)
        enter = max(lo, (top-3.6)/b, (front-7.2)/c)
        if enter <= min(hi, -3.6/b, (back-7.2)/c):
            nearest = min(nearest, (enter, index))
    # |eye + t*dir - (1.5, 0.8, 0.4)|^2 = 0.8^2
    aa = a*a + b*b + c*c
    h = -1.5*a + 2.8*b + 6.8*c
    disc = h*h - aa*(1.5**2 + 2.8**2 + 6.8**2 - 0.8**2)
    if disc >= 0:
        nearest = min(nearest, ((-h - math.sqrt(disc))/aa, 4))
    return nearest


def verify_depth(raw):
    depth = struct.unpack(f"<{W*H}f", raw)
    errors = {k: [] for k in range(-1, 5)}
    corners = [[hit(x, y)[1] for x in range(W+1)] for y in range(H+1)]
    for y in range(H):
        for x in range(W):
            z = depth[y*W+x]
            assert 0 <= z <= 1, (x, y, z)
            t, obj = hit(x+0.5, y+0.5)
            if any(corners[j][i] != obj for i in (x, x+1) for j in (y, y+1)):
                continue
            if obj == -1:
                assert z == 1, (x, y, z)
                errors[obj].append(0)
            else:
                assert z < 1, (x, y, obj)
                mm = 1000 * abs(1/(1-z) - t) * math.hypot(*ray(x+0.5, y+0.5))
                errors[obj].append(mm)
                assert mm <= 1, (x, y, obj, mm)
    for obj, values in errors.items():
        print(f"surface={obj} pixels={len(values)} max_mm={max(values):.6f}")


def verify_color(ppm):
    header = f"P6\n{W} {H}\n255\n".encode()
    rgb = ppm[len(header):]
    assert ppm.startswith(header) and len(rgb) == 3*W*H
    # Project front face centres and the sphere centre. All are visible.
    for x, y, z, color, cosine in [
        (-1.8, 0.85, 0, (0.94, 0.36, 0.12), 3),
        (0, 0.55, -0.7, (0.13, 0.68, 0.53), 3),
        (-0.7, 0.36, 1.5, (0.99, 0.70, 0.2), 3),
        (1.5, 0.8, 0.4, (0.24, 0.52, 0.97), (3+11.2+20.4)/math.hypot(1.5, 2.8, 6.8)),
    ]:
        d = ((3.6-y)*5 + (7.2-z)*12)/13
        col = int(W/2 + 270*x/d)
        row = int(H/2 - 270*((y-3.6)*12 - (z-7.2)*5)/(13*d))
        shade = 0.3 + 0.7*cosine/math.sqrt(29)
        for k in range(3):
            assert abs(rgb[3*(row*W+col)+k] - 255*shade*color[k]) < 5, (col, row, k)

    # Isolated slanted left edge. The floor has constant normal (0,1,0).
    sky = 0.035
    floor = 0.42 * (0.3 + 0.7*4/math.sqrt(29))
    levels = set()
    for y in range(105, 180):
        t = -3.6 / ray(0, y+0.5)[1]
        x = int(W/2 - 270*3.4/t)
        for i in range(x-2, x+3):
            red = rgb[3*(W*y+i)]
            coverage = round(4*(red/255 - sky)/(floor-sky))
            assert coverage in range(5)
            assert abs(red - 255*(sky + (floor-sky)*coverage/4)) <= 1.5
            levels.add(coverage)
    assert levels == set(range(5)), levels
    print("edge: 0, 1, 2, 3, 4 samples")


def verify_input(folder):
    source = Path(__file__).with_name("example.json")
    scene = json.loads(source.read_text())
    path = Path(folder) / "input.json"

    def run(data, error=None):
        path.write_text(json.dumps(data))
        result = subprocess.run([EXE, "--scene", path], cwd=folder, capture_output=True)
        if error:
            assert result.returncode == 1, (error, result.stderr)
            reason = json.loads(result.stderr.splitlines()[-1])
            assert reason["code"] == error and reason["at"] and reason["message"], reason
            return
        assert result.returncode == 0, result.stderr
        rgb = (Path(folder) / "frame.ppm").read_bytes().split(b"\n", 3)[3]
        z = struct.unpack(f"<{W*H}f", (Path(folder) / "depth.f32").read_bytes())

        def sample(x, channel, distance):
            # +Z normals. Compare flat colour and projected depth, not a previous run.
            i = W*(H//2) + x
            value = 255*(0.3 + 0.7*3/math.sqrt(29))
            for k in range(3):
                assert abs(rgb[3*i+k] - (value if k == channel else 0)) <= 1, (x, k)
            assert abs(z[i] - (1 - 1/distance)) < 1e-6

        return sample

    # The two outer triangles share a mesh. A square is one metre closer.
    sample = run(scene)
    sample(int(W/2 - 270*1.25/4), 0, 4)
    sample(int(W/2 + 270*1.25/4), 2, 4)
    sample(W//2, 1, 3)
    # One mesh, just the second copy, camera translated by 1.25 m in X.
    moved = dict(scene, meshes=[0, 3, 1, 1], camera=scene["camera"].copy())
    moved["camera"][3] = -1.25
    run(moved)(W//2, 2, 4)
    run(dict(scene, meshes=[]), "empty")
    run(dict(scene, meshes=[0, 0, 0, 1]), "triangles")
    run(dict(scene, meshes=[0, 3, 0, 4]), "range")
    run(dict(scene, indices=[10] + scene["indices"][1:]), "index")
    run(dict(scene, colors=[]), "length")
    run(dict(scene, camera=[math.nan]*12), "json")
    print("custom scene: transformed instances, camera, colour, depth and input errors OK")


def main():
    with tempfile.TemporaryDirectory(dir=EXE.parent) as folder:
        def render(n):
            subprocess.run([EXE, str(n)], cwd=folder, check=True)
            return tuple((Path(folder)/f).read_bytes() for f in ("frame.ppm", "depth.f32"))

        frame = render(1)
        assert render(1) == frame
        assert all(a != b for a, b in zip(render(2), frame))
        verify_depth(frame[1])
        verify_color(frame[0])
        verify_input(folder)
        if sys.platform.startswith("linux"):
            env = dict(os.environ, VK_DRIVER_FILES=str(Path(folder)/"absent.json"),
                       VK_ICD_FILENAMES=str(Path(folder)/"absent.json"))
            p = subprocess.run([EXE], cwd=folder, env=env, capture_output=True)
            assert p.returncode == 1
            err = json.loads(p.stderr.splitlines()[-1])
            assert err["code"] == "no_adapter" and err["at"] == "adapter" and "lavapipe" in err["message"]


if __name__ == "__main__":
    main()
