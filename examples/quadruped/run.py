"""A four-legged animal from one file of numbers: build it, measure its feet, draw one frame.
Run after scripts/setup.sh. The measurement reads only the finished model.glb and steps.json."""
import argparse
import json
import math
from pathlib import Path
import struct
import subprocess as sp
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
ENGINE = ROOT / 'scripts/blood-engine'
AUDIT = ROOT / 'examples/support-audit/audit.py'


def read_glb(path):
    """Joint matrices of every key, and the points of each paw that rest on the floor."""
    raw = path.read_bytes()
    size = struct.unpack('<I', raw[12:16])[0]
    doc, blob = json.loads(raw[20:20 + size]), raw[28 + size:]

    def rows(index):
        a = doc['accessors'][index]
        view = doc['bufferViews'][a['bufferView']]
        n = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16}[a['type']]
        kind = {5126: 'f', 5125: 'I', 5123: 'H', 5121: 'B'}[a['componentType']]
        step = view.get('byteStride', n * struct.calcsize(kind))
        start = view.get('byteOffset', 0) + a.get('byteOffset', 0)
        return [struct.unpack_from(f'<{n}{kind}', blob, start + i * step) for i in range(a['count'])]

    nodes = doc['nodes']
    parent = {c: i for i, n in enumerate(nodes) for c in n.get('children', [])}
    clip = doc['animations'][0]
    keys, times = {}, None
    for channel in clip['channels']:
        sampler = clip['samplers'][channel['sampler']]
        keys[channel['target']['node'], channel['target']['path']] = rows(sampler['output'])
        times = [t[0] for t in rows(sampler['input'])]

    def local(i, k):
        move = keys.get((i, 'translation'))
        turn = keys.get((i, 'rotation'))
        x, y, z = move[k] if move else nodes[i].get('translation', (0, 0, 0))
        a, b, c, w = turn[k] if turn else nodes[i].get('rotation', (0, 0, 0, 1))
        s = 2 / (a * a + b * b + c * c + w * w)
        return [[1 - s * (b * b + c * c), s * (a * b - c * w), s * (a * c + b * w), x],
                [s * (a * b + c * w), 1 - s * (a * a + c * c), s * (b * c - a * w), y],
                [s * (a * c - b * w), s * (b * c + a * w), 1 - s * (a * a + b * b), z]]

    def times_matrix(p, q):
        return [[sum(p[r][j] * q[j][c] for j in range(3)) + (p[r][3] if c == 3 else 0) for c in range(4)]
                for r in range(3)]

    def world(i, k):
        m = local(i, k)
        while i in parent:
            i = parent[i]
            m = times_matrix(local(i, k), m)
        return m

    skin = doc['skins'][0]
    bind = rows(skin['inverseBindMatrices'])
    soles = {}
    for mesh in doc['meshes']:
        for part in mesh['primitives']:
            at = part['attributes']
            for p, j, w in zip(rows(at['POSITION']), rows(at['JOINTS_0']), rows(at['WEIGHTS_0'])):
                if p[1] < .0005 and max(w) > .999:
                    b = bind[j[w.index(max(w))]]
                    point = [sum(b[4 * c + r] * p[c] for c in range(3)) + b[12 + r] for r in range(3)]
                    soles.setdefault(skin['joints'][j[w.index(max(w))]], []).append(point)
    return nodes, times, world, soles


def measure(out, doc):
    """Hand the paws to the independent audit of supports, then look at the trunk in the air."""
    profile = doc['profile']
    nodes, times, world, soles = read_glb(out / 'model.glb')
    steps = json.loads((out / 'steps.json').read_text())
    clock = profile['clock']
    hz = clock['fps'] * clock['steps']
    index = {n.get('name'): i for i, n in enumerate(nodes)}
    supports, air = [], []
    for j, limb in enumerate(profile['gait']['limbs']):
        name = profile['bones'][limb['toe']]['name']
        node = index[name]
        assert soles.get(node), f'{name} has no point on the floor'
        swings = [(s['lift'], s['land']) for s in steps if s['limb'] == j]
        poses = []
        for k, t in enumerate(times):
            down = not any(a < t < b for a, b in swings)
            poses.append(dict(tick=k, joint=sum(world(node, k), []), load_n=100 if down else 0))
        air.append([p['load_n'] == 0 for p in poses])
        points = {f'p{i}': p for i, p in enumerate(soles[node])}
        supports.append(dict(id=name, contact_n=20, points=points, poses=poses))
    far = max(p['joint'][11] for s in supports for p in s['poses']) + 2
    cells = math.ceil(far + 2)
    field = dict(x0=-1, z0=-2, pitch=1, nx=3, nz=cells + 1, ticks=[0], y=[0] * (3 * (cells + 1)))
    field.pop('ticks')
    report = dict(format='support-audit/1', hz=hz, near_mm=1, field=field, supports=supports,
                  limits_mm=dict(slip=.1, creep=.1, lift=.1, sink=.1))
    (out / 'feet.json').write_text(json.dumps(report))
    run(out, 'audit', [sys.executable, AUDIT, 'feet.json', '--report', 'feet-report.json'])

    trunk = index[profile['bones'][0]['name']]
    y = [world(trunk, k)[1][3] for k in range(len(times))]
    flying = [k for k in range(1, len(times) - 1) if all(a[k - 1] and a[k] and a[k + 1] for a in air)]
    fall = [(y[k + 1] - 2 * y[k] + y[k - 1]) * hz * hz for k in flying]
    assert flying, 'the animal never leaves the ground'
    return dict(seconds=times[-1], forward_m=world(trunk, len(times) - 1)[2][3], steps=len(steps),
                airborne_share=len(flying) / len(times), fall_m_s2=sum(fall) / len(fall))


def run(cwd, label, argv):
    with (cwd / (label + '.log')).open('wb') as log:
        if sp.run([str(a) for a in argv], cwd=cwd, stdout=log, stderr=sp.STDOUT).returncode:
            sys.exit(f'{label} failed\n' + (cwd / (label + '.log')).read_text())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out', required=True, type=Path, help='a new folder')
    parser.add_argument('--film', action='store_true', help='draw the whole film too, which takes an hour or more')
    parser.add_argument('--hair', default='0.1', help='share of hairs to draw, 0.01 to 1')
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True)
    shell = 'set -e; source "$1/scripts/env.sh"; engine_packages; engine_toolchain; "$BLOOD" build assemble.main -o "$2/assemble"'
    run(out, 'compile', ['bash', '-c', shell, 'bash', ROOT, out])
    doc = json.loads((HERE / 'animal.json').read_text())
    run(out, 'build', [out / 'assemble', 'build', HERE / 'animal.json', '.'])
    result = measure(out, doc)
    report = json.loads((out / 'report.json').read_text())
    assert report['contact'] < 1e-4 and report['contacts'] == 4
    assert abs(result['fall_m_s2'] + doc['profile']['gait'].get('gravity', 9.81)) < 1, result
    last = f"{doc['profile']['clock']['frames']}/{doc['profile']['clock']['fps']}"
    fps = str(doc['profile']['clock']['fps'])
    run(out, 'check', [ENGINE, 'check', 'scene.json', '--to', last, '--fps', fps])
    run(out, 'render', [ENGINE, 'render', 'scene.json', '--camera', 'Side', '--time', '5.95', '--hair', args.hair, '--out', 'still'])
    if args.film:
        run(out, 'film', [ENGINE, 'film', 'scene.json', '--camera', 'Side', '--to', last, '--fps', fps, '--hair', args.hair, '--out', 'film'])
        run(out, 'join', [out / 'assemble', 'join', 'out.mp4', 'mix.wav', 'film/Side.mp4'])
    (out / 'results.json').write_text(json.dumps(result, indent=2) + '\n')
    print('ok', json.dumps(result))


if __name__ == '__main__':
    main()
