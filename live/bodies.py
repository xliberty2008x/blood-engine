"""A body made of numbers, and the checks of the skeleton: verify.py runs them, cost.py draws the body."""
import array
import ctypes
import json
import math
from pathlib import Path
import struct
import subprocess
import sys

EXE = Path(__file__).resolve().parents[1] / ".work/live/live"
W, H = 384, 216
# Where a limb begins and ends, in metres, and the joint of the first limb that carries it.
LIMBS = [((0, 0.9, 0), (0, 1.6, 0), -1), ((-0.1, 0.9, 0), (-0.15, 0.05, 0), 0), ((0.1, 0.9, 0), (0.15, 0.05, 0), 0),
         ((-0.18, 1.45, 0), (-0.75, 1.2, 0), 9), ((0.18, 1.45, 0), (0.75, 1.2, 0), 9)]
LINKS = 12
FLOOR = dict(points=[-9, 0, 9, 9, 0, 9, 9, 0, -9, -9, 0, -9], normals=[0, 1, 0]*4, indices=[0, 1, 2, 0, 2, 3])


def figure(rings=12, sides=8):
    """Five tubes on 60 joints, rings times sides vertices each. Every vertex follows four joints of its limb."""
    out = dict(points=[], normals=[], weights=[], joints=[], indices=[], parents=[], bind=[], rest=[])
    places = []
    for limb, (a, b, carrier) in enumerate(LIMBS):
        for k in range(LINKS):
            at = [p+(q-p)*k/(LINKS-1) for p, q in zip(a, b)]
            parent = carrier if k == 0 else len(places)-1
            out["parents"].append(parent)
            out["bind"] += [1, 0, 0, -at[0], 0, 1, 0, -at[1], 0, 0, 1, -at[2]]
            out["rest"].append([p-(places[parent][i] if parent >= 0 else 0) for i, p in enumerate(at)])
            places.append(at)
        way = [q-p for p, q in zip(a, b)]
        length = math.hypot(*way)
        way = [x/length for x in way]
        # Two directions across the limb: Z and the one that closes the corner.
        side = [way[1], -way[0], 0]
        base = len(out["points"])//3
        for r in range(rings):
            u = (LINKS-1)*r/(rings-1)
            radius = 0.05 + 0.03*math.cos(3*r/(rings-1))
            first = min(int(u), LINKS-2)
            t = u-first
            share = [(1-t)**3/6, (3*t**3-6*t*t+4)/6, (-3*t**3+3*t*t+3*t+1)/6, t**3/6]
            for s in range(sides):
                c, z = math.cos(2*math.pi*s/sides), math.sin(2*math.pi*s/sides)
                normal = [c*side[0], c*side[1], z]
                out["points"] += [a[i]+way[i]*length*r/(rings-1)+radius*normal[i] for i in range(3)]
                out["normals"] += normal
                out["weights"] += share
                out["joints"] += [limb*LINKS + min(LINKS-1, max(0, first-1+i)) for i in range(4)]
                if r+1 < rings:
                    p, q = base+r*sides+s, base+r*sides+(s+1) % sides
                    out["indices"] += [p, p+sides, q, q, p+sides, q+sides]
    return out


def swing(body, seconds, keys, angle, phase):
    """A clip where every joint sways around its own axis. Its last key is the first one."""
    rows = []
    for k in range(keys):
        for j, at in enumerate(body["rest"]):
            half = angle/2*math.sin(2*math.pi*k/(keys-1)+phase+0.4*j)
            axis = [math.sin(j), 0.3, math.cos(j)]
            size = math.hypot(*axis)
            rows += [*at, *(math.sin(half)*x/size for x in axis), math.cos(half), 1, 1, 1]
    rows[-10*len(body["rest"]):] = rows[:10*len(body["rest"])]
    return dict(times=[seconds*k/(keys-1) for k in range(keys)], keys=rows)


def spin(body, seconds):
    """Once around the vertical at an even speed, a key every quarter. A full turn is the first pose with another sign."""
    rows = []
    for k in range(5):
        for j, at in enumerate(body["rest"]):
            turn = [0, math.sin(math.pi*k/4), 0, math.cos(math.pi*k/4)] if j == 0 else [0, 0, 0, 1]
            rows += [*at, *turn, 1, 1, 1]
    return dict(times=[seconds*k/4 for k in range(5)], keys=rows)


def stage(body, clips, **more):
    """The floor, and one body for each clip, a metre and a half apart. They share their vertices."""
    plain = [0]*16
    shift = [i+4 for i in body["indices"]]
    count = len(clips)
    return dict(points=FLOOR["points"]+body["points"], normals=FLOOR["normals"]+body["normals"], indices=FLOOR["indices"]+shift,
                weights=plain+body["weights"], joints=plain+body["joints"],
                meshes=sum(([6, len(shift), 1+i, 1] for i in range(count)), [0, 6, 0, 1]),
                transforms=sum(([1, 0, 0, 1.5*(i-(count-1)/2), 0, 1, 0, 0, 0, 0, 1, 0] for i in range(count)), [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0]),
                colors=[0.4, 0.4, 0.4]+[0.8, 0.3, 0.2]*count, camera=[1, 0, 0, 0, 0, 1, 0, -0.9, 0, 0, 1, -4],
                bodies=[dict(mesh=1+i, parents=body["parents"], bind=body["bind"], **clip) for i, clip in enumerate(clips)], **more)


class Rig:
    """The same skeleton on the processor, with the library that the program itself uses."""
    def __init__(self):
        self.lib = ctypes.CDLL(str(EXE.with_name("librig.dylib" if sys.platform == "darwin" else "librig.so")))

    def call(self, name, *values):
        args = []
        for v in values:
            if isinstance(v, array.array):
                kind = {"f": ctypes.c_float, "i": ctypes.c_int32, "Q": ctypes.c_uint64}[v.typecode]
                args += [(kind*len(v)).from_buffer(v), ctypes.c_size_t(len(v))]
            else:
                args.append(v)
        assert getattr(self.lib, name)(*args) == 1, name

    def bend(self, scene, body, seconds):
        """Place and normal of every vertex of the scene that has weights, by its number."""
        ticks = array.array("Q", (int(t*1e6+0.5) for t in array.array("f", body["times"])))
        pair, share = array.array("Q", [0, 0]), array.array("f", [0])
        self.call("rig_cycle", ticks, ctypes.c_uint64(int((body.get("from", 0)+seconds)*1e6+0.5)), pair, share)
        world, palette = (array.array("f", bytes(48*len(body["parents"]))) for _ in range(2))
        self.call("rig_pose", array.array("i", body["parents"]), array.array("f", body["bind"]), array.array("f", body["keys"]),
                  ctypes.c_uint64(pair[0]), ctypes.c_uint64(pair[1]), ctypes.c_float(share[0]), world, palette)
        own = [v for v in range(len(scene["points"])//3) if any(scene["weights"][4*v:4*v+4])]
        source = array.array("f")
        for v in own:
            source.extend(scene["points"][3*v:3*v+3]+scene["normals"][3*v:3*v+3]+scene["weights"][4*v:4*v+4]+scene["joints"][4*v:4*v+4])
        out = array.array("f", bytes(24*len(own)))
        self.call("rig_skin", source, palette, out)
        return {v: out[6*i:6*i+6] for i, v in enumerate(own)}


def verify_bodies(folder):
    path, rig, body = Path(folder) / "bodies.json", Rig(), figure()

    def run(scene, frames=1):
        path.write_text(json.dumps(scene))
        result = subprocess.run([EXE, "--scene", path, str(frames)], cwd=folder, capture_output=True, timeout=60)
        assert result.returncode == 0, result.stderr
        raw, size = (Path(folder) / "bent.f32").read_bytes(), len(scene["points"])//3
        assert len(raw) == 24*size*len(scene["bodies"])
        rows = struct.unpack(f"<{len(raw)//4}f", raw)
        return [lambda v, at=6*size*i: rows[at+6*v:at+6*v+6] for i in range(len(scene["bodies"]))]

    # Two bodies with clips of their own length, each at its own moment, ten frames of a run that goes past both seams.
    scene = stage(body, [dict(swing(body, 0.7, 8, 0.5, 0), **{"from": 0.3}), dict(swing(body, 0.5, 6, 0.35, 2), **{"from": 0.11})])
    far = tilt = 0
    for frame in (0, 1, 4, 9, 14, 19, 25, 31, 38, 47):
        seen = run(scene, frame+1)
        here = [rig.bend(scene, b, frame/60) for b in scene["bodies"]]
        for got, expected in zip(seen, here):
            for v, row in expected.items():
                far = max(far, math.dist(got(v)[:3], row[:3]))
                tilt = max(tilt, math.dist(got(v)[3:], row[3:]))
        apart = max(math.dist(here[0][v][:3], here[1][v][:3]) for v in here[0])
        assert apart > 0.05, "the two bodies must not do the same"
    print(f"two bodies, ten frames: {1000*far:.5f} mm and {tilt:.1e} of a normal from rig.skin")
    assert far < 1e-4 and tilt < 1e-4

    # The same vertices given as a plain mesh make the same picture, so nothing else of the vertex stage differs.
    def files():
        return [(Path(folder) / name).read_bytes() for name in ("frame.ppm", "depth.f32")]
    seen, bent = run(scene, 20), files()
    size, count = len(scene["points"])//3, len(body["indices"])
    plain = dict(scene, points=FLOOR["points"]+[x for got in seen for v in range(4, size) for x in got(v)[:3]],
                 normals=FLOOR["normals"]+[x for got in seen for v in range(4, size) for x in got(v)[3:]],
                 indices=scene["indices"]+[i+size-4 for i in scene["indices"][6:]],
                 meshes=[0, 6, 0, 1, 6, count, 1, 1, 6+count, count, 2, 1])
    for name in ("weights", "joints", "bodies"):
        del plain[name]
    path.write_text(json.dumps(plain))
    subprocess.run([EXE, "--scene", path], cwd=folder, check=True, capture_output=True)
    still = files()
    off = max(abs(a-b) for a, b in zip(bent[0], still[0]))
    deep = max(abs(a-b) for a, b in zip(*(struct.unpack(f"<{W*H}f", f[1]) for f in (bent, still))))
    drawn = sum(x < 1 for x in struct.unpack(f"<{W*H}f", bent[1]))
    print(f"the same bodies as plain meshes: {off} of 255 and {deep:.1e} of depth apart")
    assert off <= 1 and deep < 1e-6 and drawn > W*H//4

    # An even turn has one right answer at any moment: frames around the seam, and ten thousand turns later.
    turn = stage(body, [spin(body, 0.8)])
    worst, steps, was = 0, [], None
    for frame, start in [(k, 0.7) for k in range(4, 9)] + [(7, 8000.7)]:
        turn["bodies"][0]["from"] = start
        got = run(turn, frame+1)[0]
        angle = 2*math.pi*(start+frame/60)/0.8
        c, s = math.cos(angle), math.sin(angle)
        for v in range(4, size):
            x, y, z = turn["points"][3*v:3*v+3]
            worst = max(worst, math.dist(got(v)[:3], (c*x+s*z, y, c*z-s*x)))
        hand = max(range(4, size), key=lambda v: turn["points"][3*v])
        if was and start < 1:
            steps.append(math.dist(was, got(hand)[:3]))
        was = got(hand)[:3]
    print(f"even turn: {1000*worst:.5f} mm from the formula, a hand goes {1000*min(steps):.2f} to {1000*max(steps):.2f} mm a frame across the seam")
    assert worst < 1e-4 and max(steps)-min(steps) < 1e-4

    def refused(code, change):
        bad = json.loads(json.dumps(turn))
        change(bad, bad["bodies"][0])
        path.write_text(json.dumps(bad))
        result = subprocess.run([EXE, "--scene", path], cwd=folder, capture_output=True)
        assert result.returncode == 1, code
        reason = json.loads(result.stderr.splitlines()[-1])
        assert reason["code"] == code and reason["at"] and reason["message"], (code, reason)
    refused("length", lambda s, b: s.pop("weights"))
    refused("length", lambda s, b: b["keys"].pop())
    refused("range", lambda s, b: b.update(mesh=2))
    refused("range", lambda s, b: s["bodies"].append(b))
    refused("weights", lambda s, b: s["weights"].__setitem__(16, 2))
    refused("weights", lambda s, b: s["joints"].__setitem__(17, 60))
    refused("times", lambda s, b: b["times"].reverse())
    refused("joints", lambda s, b: b.update(parents=list(range(-1, 128)), bind=[0]*12*129, keys=[0]*10*129*5))
    refused("pose", lambda s, b: b["keys"].__setitem__(-4, 0))
    refused("pose", lambda s, b: b["parents"].__setitem__(3, 5))
    print("bodies: errors name what to change")
