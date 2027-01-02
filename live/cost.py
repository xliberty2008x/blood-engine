"""What each part of the light costs: one table with sixteen balls, drawn with parts left out.

python3 cost.py [frames] [passes] after ./run.sh. Times are of this machine, only their ratios travel.
A graphics card needs more passes, say 16: a wait for it takes longer than one light frame."""
import json
import math
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from bodies import figure, swing
from verify import EXE, ball, looking

R = 0.034
CLOTH, LACQUER, MATTE = [0, 1, 1], [0, 1.5, 0.03], [0, 1, 1]
# Eye, target, and how many times everything is larger: the near plane stands 1 m from the eye.
VIEWS = {"table": ((0.2, 1.4, 1.2), (0.1, 0, 0.05), 1), "balls": ((0.42, 0.2, 0.3), (0.58, 0.02, 0), 5),
         "above": ((0, 1.9, 0.01), (0, 0, 0), 1)}
BESIDE = ((0.3, 0.9, 2.6), (0, 0.05, -0.3))


def table(view="table", lamp=True, shadow=True, coat=True, cue=True):
    points, indices = ball(24)
    spheres = [(-0.7, R, 0.05)] + [(0.5+1.7322*R*i, R, (2*j-i)*R) for i in range(5) for j in range(i+1)]
    cushions = [(0, 0.02, z, 1.3, 0.02, 0.03) for z in (-0.68, 0.68)] + [(x, 0.02, 0, 0.03, 0.02, 0.65) for x in (-1.27, 1.27)]
    first, count = len(points)//3, len(indices)
    # The cloth, then a cube for the cushions. Every face is four vertices, counter-clockwise outside.
    cube, flat, order = [], [], []
    for axis in range(3):
        for sign in (1, -1):
            base = first + len(cube)//3
            for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                p = [0, 0, 0]
                p[axis], p[(axis+1) % 3], p[(axis+2) % 3] = sign, sign*a, b
                cube += p
                flat += [sign*(k == axis) for k in range(3)]
            order += [base, base+1, base+2, base, base+2, base+3]
    top = order[12:18]  # +Y
    place = lambda c, s: [s[0], 0, 0, c[0], 0, s[1], 0, c[1], 0, 0, s[2], c[2]]
    things = [place((0, -0.01, 0), (1.3, 0.01, 0.7))] + [place(b[:3], b[3:]) for b in cushions] + [place(s, (R, R, R)) for s in spheres]
    colors = [[0.02, 0.16, 0.07]] + [[0.25, 0.1, 0.04]]*4 + [[0.8, 0.76, 0.62]] + [[0.5, 0.03, 0.03]]*15
    gloss = LACQUER if coat else MATTE
    scene = dict(points=points+cube, normals=points+flat, indices=indices+top+order,
                 meshes=[count, 6, 0, 1, count+6, 36, 1, 4, 0, count, 5, 16],
                 transforms=sum(things, []), colors=sum(colors, []), materials=CLOTH+gloss*20,
                 camera=looking(*VIEWS[view][:2]), exposure=4)
    if lamp:
        scene["lamp"] = [0, 0.8, 0, 1.5, 0.3, 1]
    if shadow:
        scene["spheres"] = [x for s in spheres for x in (*s, R)]
        scene["boxes"] = [x for b in cushions for x in b]
        scene["rods"] = [] if not cue else [-0.8, 0.05, 0.06, 0.006, -1.9, 0.25, 0.14, 0.014]
        scene["paints"] = sum((c + gloss for c in colors[5:] + colors[1:5]), [])
    grow = VIEWS[view][2]
    for name in ("transforms", "camera", "lamp", "spheres", "boxes", "rods"):
        # All numbers are lengths, except the rotation of the camera and the radiance.
        keep = {"camera": (0, 1, 2, 4, 5, 6, 8, 9, 10), "lamp": (5,)}.get(name, ())
        scene[name] = [x if i in keep else x*grow for i, x in enumerate(scene.get(name, []))]
    return scene


def beside(skeleton):
    """The table with a body behind it, 20 004 vertices. Without a skeleton the same vertices are one more mesh that stands."""
    scene, body = dict(table(), camera=looking(*BESIDE)), figure(200, 20)
    before, first = len(scene["points"])//3, len(scene["indices"])
    bodies = dict(weights=[0]*4*before+body["weights"], joints=[0]*4*before+body["joints"],
                  bodies=[dict(mesh=len(scene["meshes"])//4, parents=body["parents"], bind=body["bind"], **swing(body, 2, 31, 0.3, 0))])
    for name, more in dict(points=body["points"], normals=body["normals"], indices=[before+i for i in body["indices"]],
                           meshes=[first, len(body["indices"]), len(scene["colors"])//3, 1],
                           transforms=[1, 0, 0, 0, 0, 1, 0, -0.85, 0, 0, 1, -1.05], colors=[0.3, 0.3, 0.35], materials=MATTE).items():
        scene[name] = scene[name]+more
    return dict(scene, **bodies) if skeleton else scene


def measure(scene, frames, folder, percent=100, passes=1, exe=EXE):
    path = Path(folder) / "cost.json"
    path.write_text(json.dumps(scene))
    out = subprocess.run([exe, "--scene", path, str(frames), "hd", str(percent), str(passes)], cwd=folder, check=True, capture_output=True, text=True).stdout
    return float(re.search(r"median_ms=([\d.]+)", out)[1])


def main():
    frames = int(sys.argv[1]) if len(sys.argv) > 1 else 15
    passes = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    with tempfile.TemporaryDirectory(dir=EXE.parent) as folder:
        for view in VIEWS:
            steps = [("no lamp", dict(lamp=False, shadow=False, coat=False)), ("+ lamp", dict(shadow=False, coat=False)),
                     ("+ lacquer", dict(shadow=False)), ("+ shadows, no lacquer", dict(coat=False)), ("everything but the cue", dict(cue=False)), ("everything", {})]
            for name, parts in steps:
                print(f"{view}: {name}: {measure(table(view, **parts), frames, folder, passes=passes):.2f} ms", flush=True)
            for percent in (70, 50):
                print(f"{view}: everything at {percent}% of the side: {measure(table(view), frames, folder, percent, passes):.2f} ms", flush=True)
        for name, scene in (("alone", dict(table(), camera=looking(*BESIDE))), ("with a body that stands", beside(False)), ("with a body on 60 joints", beside(True))):
            print(f"the table {name}: {measure(scene, frames, folder, passes=passes):.2f} ms", flush=True)


if __name__ == "__main__":
    main()
