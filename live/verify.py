"""Black-box tests for the native executable built by ./run.sh."""
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from bodies import verify_bodies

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
    run(dict(scene, lamp=[0, 1, 0]), "length")
    run(dict(scene, lamp=[0, 1, 0, 0, 1, 1]), "range")
    run(dict(scene, materials=[0, 1.5]), "length")
    run(dict(scene, materials=[0, 0.5, 0]*3), "range")
    run(dict(scene, exposure=0), "range")
    print("custom scene: transformed instances, camera, colour, depth and input errors OK")


def looking(eye, target):
    """Camera rows for a view in the YZ plane, X to the right."""
    y, z = target[1]-eye[1], target[2]-eye[2]
    y, z = y/math.hypot(y, z), z/math.hypot(y, z)
    return [1, 0, 0, -eye[0], 0, -z, y, z*eye[1]-y*eye[2], 0, -y, -z, y*eye[1]+z*eye[2]]


def ball(steps=48):
    points, indices = [], []
    for j in range(steps+1):
        for i in range(2*steps+1):
            a, b = math.pi*j/steps, math.pi*i/steps
            points += [math.sin(a)*math.cos(b), math.cos(a), math.sin(a)*math.sin(b)]
            if i < 2*steps and j < steps:
                p, q = j*(2*steps+1)+i, (j+1)*(2*steps+1)+i
                indices += ([p, p+1, q+1] if j else []) + ([p, q+1, q] if j < steps-1 else [])
    return points, indices


def verify_light(folder):
    path = Path(folder) / "light.json"

    def run(scene):
        path.write_text(json.dumps(scene))
        subprocess.run([EXE, "--scene", path], cwd=folder, check=True, capture_output=True)
        raw = struct.unpack(f"<{3*W*H}f", (Path(folder) / "light.f32").read_bytes())
        return lambda x, y: raw[3*(W*y+x):3*(W*y+x)+3]

    floor = dict(points=[-9, 0, 9, 9, 0, 9, 9, 0, -9, -9, 0, -9], normals=[0, 1, 0]*4,
                 indices=[0, 1, 2, 0, 2, 3], meshes=[0, 6, 0, 1], transforms=[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0],
                 colors=[1, 1, 1], lamp=[0, 0.8, 0, 1.5, 0.3, 1])

    def down(x, z, scene):
        # A view straight down, X to the right. The point is a corner of the four middle pixels.
        pixel = run(dict(scene, camera=[1, 0, 0, -x, 0, 0, -1, z, 0, 1, 0, -2]))
        return [sum(pixel(W//2-i, H//2-j)[k] for i in (0, 1) for j in (0, 1))/4 for k in range(3)]

    # The table of reference/README.md: radiance of a white matte table, then widths of the glare.
    for x, expected in [(0, 0.14654), (0.5, 0.11959), (1.0, 0.05483)]:
        value = down(x, 0, floor)[0]
        print(f"matte x={x}: {value:.5f}, reference {expected}")
        assert abs(value/expected - 1) < 0.05
    for r, width in [(0.1, 0.300134), (0.4, 0.466917), (0.8, 1.090045)]:
        metal = dict(floor, materials=[1, 1, r])
        half = down(0, 0, metal)[0]/2
        near, far = 0, 1
        for _ in range(9):
            middle = (near+far)/2
            near, far = (middle, far) if down(0, middle, metal)[0] > half else (near, middle)
        print(f"glare r={r}: width {2000*near:.0f} mm, reference {1000*width:.0f} mm")
        assert abs(2*near/width - 1) < 0.1

    # Mean over a sphere is base*albedo + gloss. Both numbers come from reference.render for the same
    # rays with 24*24 samples and no bounces: radius 0.34 m, coat 1.5, the lamp fifteen by three metres.
    points, indices = ball()
    eye, target = (0, 1.5, 4), (0, 0.34, 0)
    paint = [(0.18, 0.18, 0.18), (0.6, 0.03, 0.04), (0.9, 0.9, 0.9)]
    for r, means in [(0, [(0.045936, 0.002131), (0.045670, 0.002224)]), (0.4, [(0.047067, 0.002137), (0.046886, 0.002139)])]:
        pixel = run(dict(points=points, normals=points, indices=indices, meshes=[0, len(indices), 0, 3],
                         transforms=sum(([0.34, 0, 0, x, 0, 0.34, 0, 0.34, 0, 0, 0.34, 0] for x in (-1, 0, 1)), []),
                         colors=sum(map(list, paint), []), materials=[0, 1.5, r]*3,
                         lamp=[0, 8, 0, 15, 3, 1], camera=looking(eye, target)))
        for index, color in enumerate(paint):
            total, count = [0, 0, 0], 0
            base, gloss = means[index % 2]
            for y in range(H):
                for x in range(W):
                    # Same test as for the reference rays: the centre of the pixel sees the sphere.
                    c = looking(eye, target)
                    u, v = (x+0.5-W/2)/270, (H/2-y-0.5)/270
                    d = [u*c[4*0+k] + v*c[4+k] - c[8+k] for k in range(3)]
                    o = [eye[0]-(index-1), eye[1]-0.34, eye[2]]
                    b = sum(p*q for p, q in zip(o, d))
                    if b*b - sum(p*p for p in d)*(sum(p*p for p in o)-0.34**2) > 0:
                        total = [p+q for p, q in zip(total, pixel(x, y))]
                        count += 1
            weights = (0.2126, 0.7152, 0.0722)
            value = sum(w*p for w, p in zip(weights, total))/count
            expected = base*sum(w*p for w, p in zip(weights, color)) + gloss
            print(f"sphere {color} r={r}: {100*(value/expected-1):+.1f}%")
            assert abs(value/expected - 1) < 0.05

    # A metal ball beside what it mirrors, and metal seen from the side where its normal looks away from the eye.
    metal = dict(points=points+floor["points"], normals=points+floor["normals"], indices=indices+[len(points)//3+i for i in floor["indices"]],
                 meshes=[0, len(indices), 0, 1, len(indices), 6, 1, 1], transforms=[0.06, 0, 0, -1, 0, 0.06, 0, 0.06, 0, 0, 0.06, 0.5]+floor["transforms"],
                 colors=[0.8]*6, materials=[1, 1, 0.3, 0, 1, 1], spheres=[-1, 0.06, 0.5, 0.06], lamp=[-0.5, 0.8, 0, 0.8, 1, 1],
                 camera=looking((0, 1.5, 1.5), (0, 0, 0)))
    away = dict(floor, normals=[0, 0.1, -1]*4, materials=[1, 1, 0.3], camera=metal["camera"])
    for name, scene in (("metal ball", metal), ("metal from behind", away)):
        pixel = run(scene)
        broken = sum(not all(map(math.isfinite, pixel(x, y))) for y in range(H) for x in range(W))
        print(f"{name}: {broken} broken pixels")
        assert broken == 0

    # The screen curve: a glare fifty times brighter than white keeps its gradient, dark stays visible.
    run(dict(floor, colors=[0.02]*3, camera=[1, 0, 0, 0, 0, 0, -1, 0, 0, 1, 0, -2]))
    dark = (Path(folder) / "frame.ppm").read_bytes().split(b"\n", 3)[3][3*(W*(H//2)+W//2)]
    peaks = []
    for power in (25, 50):
        run(dict(floor, materials=[1, 1, 0.4], lamp=floor["lamp"][:5]+[power], camera=[1, 0, 0, 0, 0, 0, -1, 0, 0, 1, 0, -2]))
        peaks.append((Path(folder) / "frame.ppm").read_bytes().split(b"\n", 3)[3][3*(W*(H//2)+W//2)])
    print(f"screen: dark cloth {dark}, glare {peaks}")
    assert dark > 5 and peaks[0] < peaks[1] < 255


def lamp_reference(p, blocked, lamp=(0, 0.8, 0, 1.5, 0.3), steps=(600, 120)):
    """Radiance of a white matte table point by plain summation over the lamp, with a ray to each piece."""
    x0, h, z0, a, b = lamp
    total = 0
    for i in range(steps[0]):
        for j in range(steps[1]):
            d = (x0 + a*((i+0.5)/steps[0]-0.5) - p[0], h, z0 + b*((j+0.5)/steps[1]-0.5) - p[1])
            if not blocked((p[0], 0, p[1]), d):
                total += h*h/(d[0]*d[0]+d[1]*d[1]+d[2]*d[2])**2
    return total*a*b/(steps[0]*steps[1]*math.pi)


def crosses_ball(ball):
    def test(p, d):
        o = [p[k]-ball[k] for k in range(3)]
        a, b, c = sum(x*x for x in d), sum(x*y for x, y in zip(o, d)), sum(x*x for x in o)-ball[3]**2
        return b < 0 and b*b > a*c
    return test


def crosses_box(box):
    def test(p, d):
        near, far = 0, 1
        for k in range(3):
            low, high = box[k]-box[k+3]-p[k], box[k]+box[k+3]-p[k]
            if d[k] == 0:
                if low > 0 or high < 0:
                    return False
                continue
            s, t = sorted((low/d[k], high/d[k]))
            near, far = max(near, s), min(far, t)
        return near < far
    return test


def crosses_rod(rod):
    """A ray meets the rod when it comes closer to the axis than the radius there."""
    a, ra, b, rb = rod[:3], rod[3], rod[4:7], rod[7]
    u = [b[k]-a[k] for k in range(3)]
    uu = sum(x*x for x in u)

    def test(p, d):
        # Closest pair of points of the ray and the axis segment.
        w = [p[k]-a[k] for k in range(3)]
        dd, du = sum(x*x for x in d), sum(x*y for x, y in zip(d, u))
        dw, uw = sum(x*y for x, y in zip(d, w)), sum(x*y for x, y in zip(u, w))
        den = dd*uu-du*du
        s = min(1, max(0, (dd*uw-du*dw)/den if den > 1e-12 else 0))
        t = min(1, max(0, (s*du-dw)/dd))
        gap = [w[k]+t*d[k]-s*u[k] for k in range(3)]
        return sum(x*x for x in gap) < (ra+(rb-ra)*s)**2
    return test


def verify_shadow(folder):
    path = Path(folder) / "shadow.json"
    table = dict(points=[-9, 0, 9, 9, 0, 9, 9, 0, -9, -9, 0, -9], normals=[0, 1, 0]*4,
                 indices=[0, 1, 2, 0, 2, 3], meshes=[0, 6, 0, 1], transforms=[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0],
                 colors=[1, 1, 1], lamp=[0, 0.8, 0, 1.5, 0.3, 1])

    def look(scene, x, z, height=2, wide=False):
        # Straight down, X to the right, +Z down the image. The scale at the table is 270/height px/m.
        scene = dict(scene, camera=[1, 0, 0, -x, 0, 0, -1, z, 0, 1, 0, -height])
        path.write_text(json.dumps(scene))
        subprocess.run([EXE, "--scene", path], cwd=folder, check=True, capture_output=True, timeout=60)
        raw = struct.unpack(f"<{3*W*H}f", (Path(folder) / "light.f32").read_bytes())
        return lambda px, pz: raw[3*(W*min(H-1, max(0, int(H/2+(pz-z)*270/height)))+int(W/2+(px-x)*270/height))]

    # The edge of a long thin shelf runs along the lamp. The penumbra spreads as 0.3 h/(0.8-h).
    for h, width in [(0.034, 13), (0.068, 28), (0.2, 100)]:
        shelf = dict(table, boxes=[0, h, -1, 4, 1e-4, 1])
        height = 1
        values = look(shelf, 0, 0, height)
        full = look(table, 0, 0, height)
        ratio = [values(0, (r-H/2+0.5)/270)/full(0, (r-H/2+0.5)/270) for r in range(H)]
        assert min(ratio) < 0.01 and max(ratio) > 0.99, (h, min(ratio), max(ratio))

        def crossing(level):
            i = next(k for k in range(H) if ratio[k] >= level)
            return (i - (ratio[i]-level)/(ratio[i]-ratio[i-1]))/270
        measured = 1000*(crossing(0.9)-crossing(0.1))/0.8
        print(f"penumbra h={1000*h:.0f} mm: {measured:.1f} mm, expected {width}")
        assert abs(measured/width - 1) < 0.15

    # A ball on the table, away from the middle of the lamp. Same points against plain summation.
    ball = (0.3, 0.034, 0.1, 0.034)
    # The table is seen from below its plane, so the drawn scene has only the table.
    pixel = look(dict(table, spheres=list(ball)), 0.3, 0.1, 1.05)
    worst = 0
    for dx, dz in [(0.002, 0), (0.01, 0), (0.02, 0.01), (0.034, 0), (0.05, 0), (0, 0.04), (0, -0.04), (-0.06, 0.02), (0.09, 0)]:
        px, pz = 0.3+dx, 0.1+dz
        # Compare at the centre of the pixel that was read.
        qx = (int(W/2+(px-0.3)*270/1.05)+0.5-W/2)*1.05/270+0.3
        qz = (int(H/2+(pz-0.1)*270/1.05)+0.5-H/2)*1.05/270+0.1
        expected = lamp_reference((qx, qz), crosses_ball(ball))
        worst = max(worst, abs(pixel(px, pz)-expected))
    lit = lamp_reference((0.3, 0.1), lambda p, d: False)
    print(f"ball: worst difference {100*worst/lit:.2f}% of the open table")
    assert worst < 0.02*lit
    contact = [pixel(0.3+0.004*k, 0.1) for k in range(9)]
    assert contact[0] < 0.001*lit and all(b >= a-1e-6 for a, b in zip(contact, contact[1:])), contact

    # A cushion-like box: the same sum over the lamp, before and behind it.
    box = (0.2, 0.02, 0.3, 0.4, 0.02, 0.03)
    pixel = look(dict(table, boxes=list(box)), 0.2, 0.3)
    for px, pz in [(0.2, 0.34), (0.2, 0.36), (0.2, 0.25), (0.63, 0.33), (-0.25, 0.35)]:
        qx = (int(W/2+(px-0.2)*135)+0.5-W/2)/135+0.2
        qz = (int(H/2+(pz-0.3)*135)+0.5-H/2)/135+0.3
        expected = lamp_reference((qx, qz), crosses_box(box))
        assert abs(pixel(px, pz)-expected) < 0.02*lit, (px, pz, pixel(px, pz), expected)

    # A tapered rod at any angle: along the lamp, across it, askew and steep, with one end over the table.
    for rod, points in [
        ((-0.5, 0.05, 0.05, 0.006, 0.9, 0.12, 0.05, 0.014), [(0.1, 0.05), (0.1, 0.07), (0.4, 0.03), (-0.49, 0.05)]),
        ((0.1, 0.05, -0.3, 0.006, 0.1, 0.15, 0.8, 0.014), [(0.1, 0.1), (0.13, 0.1), (0.06, 0.3), (0.1, -0.29)]),
        ((0.2, 0.04, 0.1, 0.006, 1.1, 0.3, 0.9, 0.014), [(0.3, 0.19), (0.32, 0.17), (0.45, 0.3), (0.21, 0.11)]),
        ((-0.3, 0.012, 0.02, 0.01, 0.4, 0.016, 0.08, 0.01), [(0, 0.08), (0, 0.03), (0, 0.02), (0.1, 0.053)]),
        # Near the prolongation of a rod one of its ends hides the rest.
        ((0, 0.05, 0, 0.01, 0, 0.6, 0, 0.01), [(0, 0), (0.008, 0), (0, 0.012), (0.02, 0.01)]),
        ((0.2, 0.1, 0.1, 0.02, 0.2, 0.7, 0.1, 0.02), [(0.2, 0.1), (0.205, 0.1), (0.2, 0.115), (0.22, 0.12)]),
        ((0.1, 0.03, 0, 0.006, 0.6, 0.896, 0, 0.014), [(0.0827, 0), (0.0827, 0.005), (0.09, 0.008), (0.075, 0)]),
        ((0, 0.01, 0, 0.01, 0.03, 0.6, 0.02, 0.01), [(0, 0), (0.01, 0), (0, -0.015), (0.02, 0.01)]),
        ((0, 0.02, 0, 0.01, 0.1, 0.7, 0.05, 0.01), [(0.01, 0.01), (0.04, 0.03), (-0.03, -0.02), (0.05, 0), (0, 0.04)]),
    ]:
        pixel = look(dict(table, rods=list(rod)), points[0][0], points[0][1], 1.05)
        x0, z0 = points[0]
        worst = deepest = 0
        for px, pz in points:
            qx = (int(W/2+(px-x0)*270/1.05)+0.5-W/2)*1.05/270+x0
            qz = (int(H/2+(pz-z0)*270/1.05)+0.5-H/2)*1.05/270+z0
            open_table = lamp_reference((qx, qz), lambda p, d: False, steps=(300, 60))
            expected = lamp_reference((qx, qz), crosses_rod(rod))
            worst = max(worst, abs(pixel(px, pz)-expected)/open_table)
            deepest = max(deepest, 1-expected/open_table)
        print(f"rod: shade up to {100*deepest:.0f}%, worst difference {100*worst:.2f}% of the open table")
        assert deepest > 0.05 and worst < 0.03, (rod, worst)

    # Eight specks right over the point, out of the way of a lamp that stands aside, and a ball in that way, listed last.
    aside = dict(table, lamp=[1, 1, 0, 0.2, 0.2, 1])
    specks = [x for i in range(8) for x in (0, 0.1+0.05*i, 0, 0.005)]
    open_, specked, hidden = (look(dict(aside, spheres=s), 0, 0)(0, 0) for s in ([], specks, specks+[0.5, 0.5, 0, 0.1]))
    print(f"lamp aside: {open_:.5f}, past specks {specked:.5f}, behind a ball {hidden:.5f}")
    assert open_ > 0.001 and specked == open_ and hidden < 0.001*open_

    # Four rods at one place, more than keep their outline. Their shadows lie apart, and two of them cross.
    rods = [(-0.6, 0.05+0.03*i, 0.04*i, 0.006, 0.7, 0.08+0.02*i, 0.04*i+0.03, 0.01) for i in range(3)] + [(0.1, 0.2, -0.3, 0.008, 0.12, 0.25, 0.5, 0.008)]
    pixel = look(dict(table, rods=sum(map(list, rods), [])), 0.05, 0.05, 1.05)
    tests = [crosses_rod(r) for r in rods]
    worst = deepest = 0
    for px, pz in [(0.05, 0), (0.05, 0.03), (0.08, 0.05), (0.1, 0.08), (0.11, 0.1), (0.0, 0.11), (0.2, 0.07)]:
        qx = (int(W/2+(px-0.05)*270/1.05)+0.5-W/2)*1.05/270+0.05
        qz = (int(H/2+(pz-0.05)*270/1.05)+0.5-H/2)*1.05/270+0.05
        expected = lamp_reference((qx, qz), lambda p, d: any(test(p, d) for test in tests), steps=(300, 60))
        worst, deepest = max(worst, abs(pixel(px, pz)-expected)/lit), max(deepest, 1-expected/lit)
    print(f"four rods: shade up to {100*deepest:.0f}%, worst difference {100*worst:.2f}% of the open table")
    assert deepest > 0.3 and worst < 0.03

    # Things stand still, the camera moves: brightness belongs to the point of the table, not to the view.
    # Pixels of different views never hit the same point, so each is compared with the sum over the lamp there.
    balls = [(0, 0.034, 0, 0.034), (0.068, 0.034, 0, 0.034), (0.034, 0.034, 0.059, 0.034)]
    crowd = dict(table, spheres=sum(map(list, balls), []))
    tests = [crosses_ball(b) for b in balls]

    def level(light):
        return 255*(1.055*(light/(1+light))**(1/2.4)-0.055) if light > 0.0032 else 255*12.92*light
    errors = []
    for eye in [(0.6, 1), (0.9, 1.2), (1.1, 0.7), (0.8, 1.6)]:
        rows = looking((0, *eye), (0, 0, 0.1))
        path.write_text(json.dumps(dict(crowd, camera=rows)))
        subprocess.run([EXE, "--scene", path], cwd=folder, check=True, capture_output=True)
        raw = struct.unpack(f"<{3*W*H}f", (Path(folder) / "light.f32").read_bytes())
        for px, py in [(W//2, H//2), (W//2-6, H//2+4), (W//2+9, H//2-5)]:
            u, v = (px+0.5-W/2)/270, (H/2-py-0.5)/270
            d = [u*rows[k]+v*rows[4+k]-rows[8+k] for k in range(3)]
            t = -eye[0]/d[1]
            expected = lamp_reference((t*d[0], eye[1]+t*d[2]), lambda p, d: any(test(p, d) for test in tests))
            errors.append(level(raw[3*(W*py+px)]) - level(expected))
    print(f"moving camera: {min(errors):+.2f} to {max(errors):+.2f} of 255 against the lamp itself")
    assert max(errors)-min(errors) <= 1

    # A ball above the lamp is behind it.
    open_, above = (look(s, 0, 0)(0.1, 0.1) for s in (table, dict(table, spheres=[0.1, 1.5, 0.1, 0.3])))
    print(f"ball above the lamp: {above:.5f}, open table {open_:.5f}")
    assert above == open_

    # More balls than one point can take: a tight triangle of 15 far from the lamp, its middle ball listed last.
    r = 0.034
    rack = sorted(((1.2+0.0589*i, r, (j-i/2)*2*r, r) for i in range(5) for j in range(i+1)),
                  key=lambda b: -math.hypot(b[0]-1.3767, b[2]-r))
    pixel = look(dict(table, spheres=sum(map(list, rack), [])), 1.36, 0)
    tests = [crosses_ball(b) for b in rack]
    worst = 0
    for px, pz in [(1.32, 0), (1.34, 0.03), (1.36, 0), (1.36, 0.05), (1.38, 0.03), (1.41, 0.01), (1.41, 0.07), (1.48, 0)]:
        qx = (int(W/2+(px-1.36)*135)+0.5-W/2)/135+1.36
        qz = (int(H/2+pz*135)+0.5-H/2)/135
        expected = lamp_reference((qx, qz), lambda p, d: any(test(p, d) for test in tests))
        worst = max(worst, abs(pixel(px, pz)-expected))
    here = lamp_reference((1.36, 0), lambda p, d: False)
    print(f"rack of 15: worst difference {100*worst/here:.2f}% of the open table there")
    assert worst < 0.02*here

    # Lists of what shades where hold for the cells of a grid, from the lowest thing up. Forty balls take two words
    # a cell, the slab under the table lets the table have lists, and beside the things the outer cells go on.
    balls = [(-0.9+0.2*(i % 10), 0.05+0.01*i, -0.3+0.2*(i//10), 0.02+0.001*i) for i in range(40)]
    slab = (0, -0.1, 0, 0.05, 0.01, 0.05)
    spots = [(-0.9, -0.28), (-0.3, 0.1), (0.3, 0.32), (0.92, 0.36), (0.5, 0.05), (-1.0, 0.3), (1.05, 0.42), (-1.12, -0.35)]
    worst = deepest = 0
    for px, pz in spots:
        values = [look(dict(table, spheres=sum(map(list, balls), []), boxes=b), px, pz)(px, pz) for b in ([], list(slab))]
        assert values[0] == values[1], (px, pz, values)
        # The pixel that was read begins at the middle of the picture.
        q = (px+1/270, pz+1/270)
        open_table = lamp_reference(q, lambda p, d: False, steps=(300, 60))
        expected = lamp_reference(q, lambda p, d: any(crosses_ball(b)(p, d) for b in balls), steps=(300, 60))
        worst = max(worst, abs(values[1]-expected)/open_table)
        deepest = max(deepest, 1-expected/open_table)
    print(f"forty balls: shade up to {100*deepest:.0f}%, worst difference {100*worst:.2f}% of the open table, the same with and without lists")
    assert deepest > 0.2 and worst < 0.02

    for bad, code in [(dict(table, spheres=[0, 0, 0]), "length"), (dict(table, boxes=[0]*6), "range"), (dict(table, spheres=[0, 0, 0, -1]), "range"),
                      (dict(table, rods=[0]*7), "length"), (dict(table, rods=[0, 0, 0, 1]*2), "range")]:
        path.write_text(json.dumps(dict(bad, camera=looking((0, 1, 1), (0, 0, 0)))))
        result = subprocess.run([EXE, "--scene", path], cwd=folder, capture_output=True)
        assert result.returncode == 1 and json.loads(result.stderr.splitlines()[-1])["code"] == code


def verify_mirror(folder):
    # A black lacquered ball, a white neighbour on its right, a grey table, one lamp.
    # Numbers and edges come from reference.render: smooth surfaces, bounces 1, 160 by 160 paths a pixel.
    size, width, height, focal = 0.68, 1920, 1080, 1350
    points, indices = ball(100)
    scene = dict(points=points, normals=points, indices=indices, meshes=[0, len(indices), 0, 1],
                 transforms=[size, 0, 0, 0, 0, size, 0, size, 0, 0, size, 0], colors=[0]*3, materials=[0, 1.5, 0.03],
                 lamp=[0, 16, 0, 30, 6, 1], camera=looking((0.8, 2.5, 4.5), (0, size, 0)),
                 spheres=[0, size, 0, size, 1.6, size, 0, size], boxes=[0, -1, 0, 35, 1, 17],
                 paints=[0, 0, 0, 0, 1.5, 0.03, 0.8, 0.8, 0.8, 0, 1.5, 0.03, 0.5, 0.5, 0.5, 0, 1, 1])
    path = Path(folder) / "mirror.json"
    path.write_text(json.dumps(scene))
    subprocess.run([EXE, "--scene", path, "1", "hd"], cwd=folder, check=True, capture_output=True)
    raw = struct.unpack(f"<{3*width*height}f", (Path(folder) / "light.f32").read_bytes())
    # Neighbour face on and near the rim, table face on and near the rim.
    worst = 0
    for x, y, expected in [(860, 536, 0.0019), (884, 536, 0.00212), (912, 536, 0.00286), (920, 536, 0.01858), (924, 536, 0.03134),
                           (844, 560, 0.00195), (852, 560, 0.0027), (892, 560, 0.00131), (916, 560, 0.01466), (920, 560, 0.02116)]:
        worst = max(worst, abs(raw[3*(width*y+x)]/expected - 1))
    print(f"mirror: worst difference {100*worst:.1f}% of the reference")
    assert worst < 0.05
    # Lamp and neighbour begin or end between these pixels. Two percent of the radius are 3.7 pixels.
    for name, y, dark, bright, half in [("lamp", 450, 822, 821, 0.023), ("neighbour", 540, 854, 855, 0.0007)]:
        way = 1 if bright > dark else -1
        found = next(k for k in range(-9, 10) if raw[3*(width*y+dark+way*k)] > half) - 1
        print(f"mirror: edge of the {name} is {found} pixels off, radius 187")
        assert abs(found) <= 2
    del scene["paints"]
    path.write_text(json.dumps(dict(scene, paints=[1])))
    result = subprocess.run([EXE, "--scene", path], cwd=folder, capture_output=True)
    assert result.returncode == 1 and json.loads(result.stderr.splitlines()[-1])["code"] == "length"


def verify_scale(folder):
    """A smaller picture shows the same light at the same place. 1248 pixels a row need padding in the copy."""
    path = Path(folder) / "scale.json"
    table = dict(points=[-9, 0, 9, 9, 0, 9, 9, 0, -9, -9, 0, -9], normals=[0, 1, 0]*4,
                 indices=[0, 1, 2, 0, 2, 3], meshes=[0, 6, 0, 1], transforms=[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0],
                 colors=[1, 1, 1], lamp=[0, 0.8, 0, 1.5, 0.3, 1], spheres=[0.3, 0.1, 0.1, 0.1], camera=looking((0, 1.5, 1.5), (0, 0, 0)))
    path.write_text(json.dumps(table))

    def run(percent):
        subprocess.run([EXE, "--scene", path, "1", "hd", str(percent)], cwd=folder, check=True, capture_output=True)
        w, h = 1920*percent//100, 1080*percent//100
        assert (Path(folder) / "frame.ppm").read_bytes().startswith(f"P6\n{w} {h}\n255\n".encode())
        raw = struct.unpack(f"<{3*w*h}f", (Path(folder) / "light.f32").read_bytes())

        def at(u, v):
            x, y = u*w-0.5, v*h-0.5
            i, j = int(x), int(y)
            a, b = x-i, y-j
            return sum(k*raw[3*(w*q+p)] for p, q, k in [(i, j, (1-a)*(1-b)), (i+1, j, a*(1-b)), (i, j+1, (1-a)*b), (i+1, j+1, a*b)])
        return at
    full, small = run(100), run(65)
    points = [(0.1+0.8*i/40, 0.3+0.6*j/20) for i in range(41) for j in range(21)]
    worst = max(abs(full(u, v) - small(u, v)) for u, v in points)
    bright = max(full(u, v) for u, v in points)
    print(f"65% of the side: worst difference {100*worst/bright:.2f}% of the brightest point")
    assert worst < 0.01*bright
    for bad in ("49", "72", "x"):
        result = subprocess.run([EXE, "1", "hd", bad], cwd=folder, capture_output=True)
        assert result.returncode == 1 and json.loads(result.stderr.splitlines()[-1])["at"] == "scale"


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
        verify_light(folder)
        verify_shadow(folder)
        verify_mirror(folder)
        verify_scale(folder)
        verify_bodies(folder)
        if sys.platform.startswith("linux"):
            env = dict(os.environ, VK_DRIVER_FILES=str(Path(folder)/"absent.json"),
                       VK_ICD_FILENAMES=str(Path(folder)/"absent.json"))
            p = subprocess.run([EXE], cwd=folder, env=env, capture_output=True)
            assert p.returncode == 1
            err = json.loads(p.stderr.splitlines()[-1])
            assert err["code"] == "no_adapter" and err["at"] == "adapter" and "lavapipe" in err["message"]


if __name__ == "__main__":
    main()
