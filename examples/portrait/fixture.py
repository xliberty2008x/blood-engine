"""Build a neutral round creature from analytic surfaces. No input assets."""
import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np
from PIL import Image

from gaze import ease, track, unit

# Canonical portrait frame shared with the face kernels. X points left on
# the subject, Y is up, Z points along the snout. Poses in the packet are Y-up.
PIVOT = np.array([0., 9.9, 5.335])
FRAME = np.array([[1., 0., 0.], [0., .9781476, -.2079117], [0., .2079117, .9781476]])
JAW = np.array([0., 9.040573, 7.958004])
JOINTS = ('root base axis torso neck head jaw lid.R ear.R lid.L ear.L '
          'Fore.R.upper Fore.R.lower Fore.R.paw Fore.L.upper Fore.L.lower Fore.L.paw '
          'Hind.R.upper Hind.R.lower Hind.R.paw Hind.L.upper Hind.L.lower Hind.L.paw '
          'spare.a spare.b spare.c spare.d').split()
PARENTS = np.array([-1, 0, 1, 2, 3, 4, 5, 5, 5, 5, 5, 3, 11, 12, 3, 14, 15,
                    1, 17, 18, 1, 20, 21, 1, 23, 24, 25], '<i4')
PIVOTS = np.zeros((len(JOINTS), 3))
PIVOTS[5] = PIVOT
PIVOTS[6] = JAW
for s in (-1, 1):
    PIVOTS[8+s] = PIVOT + [s*1.001, .088, 3.124] @ FRAME
    PIVOTS[9+s] = [s*1.75, 11.64, 6.18]


class Surface:
    def __init__(self):
        self.points, self.tiles, self.indices = [], [], []
        self.count = 0

    def oval(self, center, scale, joint, tile, columns, rows, lining=False):
        """Two poles, periodic rings and outward winding. No degenerate pole faces."""
        theta, phi = np.meshgrid(np.arange(columns)*2*np.pi/columns,
                                 np.linspace(-np.pi/2, np.pi/2, rows+1)[1:-1])
        circle = np.stack((np.sin(theta)*np.cos(phi), np.sin(phi),
                           np.cos(theta)*np.cos(phi)), axis=2).reshape(-1, 3)
        circle = np.vstack([[0., -1., 0.], circle, [0., 1., 0.]])
        local = center + circle*scale
        normals = circle / scale
        if not self.count:
            # Blend a continuous periorbital ridge into the round hull. The
            # runtime recesses the central patch below each optical opening.
            def pad(x, h):
                distance = (np.sqrt(x*x + .02)-1.01)**2 + (h-.06)**2
                rise = .214*np.exp(-distance/.68)
                bridge = .174*np.exp(-x*x/.61 - (h+.16)**2/.60)
                return rise+bridge

            x, h, z = local.T
            front = ease((z-1.25)/1.15)
            # Push normals through the inverse transpose of this shear.
            step = 1.e-4
            t = np.clip((z-1.25)/1.15, 0., 1.)
            nz = 1.+30*t*t*(1.-t)**2*pad(x,h)/1.15
            normals[:, 2] /= nz
            q = normals[:, 2]*front/(2*step)
            normals[:, 0] -= q*(pad(x+step,h)-pad(x-step,h))
            normals[:, 1] -= q*(pad(x,h+step)-pad(x,h-step))
            local[:, 2] += front*pad(x,h)
        xyz = PIVOT + local @ FRAME
        normal = unit(normals @ FRAME)
        uv = tile[:2] + circle[:, :2]*tile[2:]
        v = np.zeros((len(local), 14), dtype='<f4')
        v[:, :3] = xyz
        v[:, 3:6] = normal
        v[:, 6] = 1.
        v[:, 10] = joint
        if lining:
            # Vertical stretch of the dark oral chamber between skull and mandible.
            v[:, 7] = np.clip(.5 - .85*circle[:, 1], 0., 1.)
            v[:, 6] = 1. - v[:, 7]
            v[:, 11] = 6
        ring = np.arange(1, len(circle)-1).reshape(-1, columns)
        nxt = np.roll(ring, -1, axis=1)
        def triangles(a, b, c):
            self.indices.append((np.stack(np.broadcast_arrays(a, b, c), -1).reshape(-1, 3)
                                 + self.count).astype('<u4'))
        triangles(0, nxt[0], ring[0])
        triangles(ring[:-1], nxt[:-1], ring[1:])
        triangles(nxt[:-1], nxt[1:], ring[1:])
        triangles(ring[-1], nxt[-1], len(circle)-1)
        self.count += len(circle)
        self.points.append(v)
        self.tiles.append(uv.astype('<f4'))


def geometry():
    surface = Surface()
    # Each atlas island selects a material and a follicle population. All
    # components are generated here. Face geometry is appended at run time.
    surface.oval([0., .10, -.04], [3.29, 3.06, 3.145], 5, [.5, .75, .46, .23], 176, 112)
    coat = surface.count
    for s in (-1, 1):
        surface.oval([2.37*s, 2.39, .87], [.94, .98, .69], 9+s,
                     [.625, .375, .119, .119], 64, 40)
        surface.oval([.875*s, -1.34, 2.38], [.62, .64, .756], 5,
                     [.33, .365, .080, .080], 52, 32)
    surface.oval([0., -.666, 3.054], [.681, .433, .851], 5,
                 [.438, .062, .057, .057], 68, 44)
    surface.oval([0., -.961, 2.74], [1.41, .472, 1.075], 5,
                 [.438, .062, .057, .057], 128, 80)
    surface.oval([0., -1.696, 2.79], [.874, .330, .712], 6,
                 [.656, .062, .027, .057], 96, 64)
    surface.oval([0., -1.432, 2.84], [.816, .144, .554], 5,
                 [.562, .062, .057, .057], 72, 36, lining=True)
    v, uv, index = (np.concatenate(items) for items in
                    (surface.points, surface.tiles, surface.indices))
    a, b, c = v[index, :3].transpose(1, 0, 2)
    normal = np.cross(b-a, c-a)
    if not (np.einsum('ij,ij->i', normal, v[index[:, 0], 3:6]) > 0).all():
        raise ValueError('invalid winding')
    return coat, v, uv, index


def textures(out):
    """Coarse pigment and tangent-space fibre relief. Fine strands use Metal."""
    y, x = np.mgrid[0:256, 0:256] * (2*np.pi/256)
    field = .4*np.sin(7*x+np.sin(y)) + .5*np.cos(11*y+.9*np.sin(8*x))
    relief = np.stack([128+6*np.sin(49*y+field), 128+5*np.cos(47*x+field),
                       np.full_like(field, 255.)], axis=-1)
    for surface, rgb in [('Coat', [240, 219, 193]), ('Fringe', [235, 201, 164])]:
        albedo = rgb + (6*field+7*np.cos(y))[..., None]
        # The main sphere occupies the upper UV half. Keep the forward
        # cheek, chin and ear swatches in the other half untinted.
        if surface == 'Coat':
            albedo[128:] += np.array([143, 172, 205])-rgb
        Image.fromarray(albedo.astype('uint8')).save(out/(surface+'Color.png'))
        Image.fromarray(relief.astype('uint8')).save(out/(surface+'Normal.png'))


def muscles():
    regions = 'head neck spine tail chest belly sling arm forearm manus hip thigh crus pes'.split()
    roles = ('open close blink ear face tongue neck extend flex inhale exhale wag core '
             'protract retract brace abduct adduct elbow_extend elbow_flex hip_extend hip_flex '
             'knee_extend knee_flex plantar dorsal grip spread gaze_up gaze_down gaze_in gaze_out unblink').split()
    paths = []
    def add(role, a, b, c, radius, reach, gain):
        for sign, label in [(-1, 'R'), (1, 'L')]:
            def site(point):
                joint, x, h, z = point
                if joint == 10 and sign == -1:
                    joint = 8
                return [joint, *(PIVOT + [sign*x, h, z] @ FRAME)]
            paths.append([role+'.'+label, 0, roles.index(role), sign,
                          site(a), site(b), site(c), radius, 1., reach, gain])
    # Compact, symmetric synthetic drives. No body musculature on this rig.
    add('inhale', (5,.31,-.62,-1.), (5,1.65,-1.71,-.22), (5,.94,-1.95,1.), .28, .97, .43)
    add('exhale', (5,.45,-.71,-1.), (5,1.25,-1.94,.63), (5,.82,-1.98,1.34), .25, 1., .36)
    add('open', (5,.86,-.54,1.67), (5,.93,-1.42,2.), (6,.72,-1.68,3.08), .16, .83, .42)
    add('close', (5,1.53,.23,1.48), (5,1.85,-.71,1.81), (6,.66,-1.58,2.8), .28, .96, .64)
    add('face', (5,1.05,.26,2.22), (5,1.87,-.49,1.95), (6,.92,-1.47,2.94), .28, .81, .52)
    add('blink', (5,.72,.33,2.76), (5,1.38,.75,2.56), (5,1.81,.19,2.32), .13, .6, .55)
    add('ear', (5,1.12,1.76,.9), (5,1.98,1.91,.58), (10,2.49,2.28,.59), .15, .7, .5)
    return dict(roles=roles, regions=regions, paths=paths)


def quaternion(pitch, yaw, roll):
    """Local XYZ Euler angles, degrees. Store XYZW."""
    x, y, z = np.deg2rad(np.broadcast_arrays(pitch, yaw, roll))*.5
    a, b, c = np.sin([x, y, z])
    d, e, f = np.cos([x, y, z])
    return np.stack([a*e*f-d*b*c, d*b*f+a*e*c, d*e*c-a*b*f, d*e*f+a*b*c], axis=-1)


def head_transform(keys):
    x, y, z, w = keys[:, 5, 3:7].T
    rotation = np.array([[1-2*(y*y+z*z), 2*(x*y-w*z), 2*(x*z+w*y)],
                         [2*(x*y+w*z), 1-2*(x*x+z*z), 2*(y*z-w*x)],
                         [2*(x*z-w*y), 2*(y*z+w*x), 1-2*(x*x+y*y)]]).transpose(2, 0, 1)
    offset = keys[:, 5, :3] - rotation @ PIVOT
    return np.concatenate((rotation, offset[:, :, None]), axis=2)


def motion(clip, library):
    f = np.arange(clip['frames'] + 1)
    phase = f/f[-1]
    keys = np.zeros((len(f), len(JOINTS), 10), dtype='<f4')
    keys[:, :, :3] = PIVOTS - PIVOTS[PARENTS.clip(0)]
    keys[:, :, 6:] = 1.
    def rise(a, b):
        return ease((f-a)/(b-a))
    def blink(when):
        return rise(when-3, when)*rise(when+4, when+1)
    if clip['key'] == 'head_tilt':
        # The host drives the opening before releasing the tongue.
        left = rise(1, 15)*rise(42, 30)
        right = rise(32, 48)*rise(78, 59)
        bank = 23*left-21*right
        yaw = 5*left-6*right
        pitch = 2-5*left+3*right
        lid = blink(31)
    elif clip['key'] == 'bark_double':
        lead = sum(rise(i-5, i)*rise(i+8, i) for i in clip['barks'])
        keys[:, 6, 3:7] = quaternion(26*lead, 0., 0.)
        bank, yaw, pitch = 3*np.sin(phase*2*np.pi), 3*lead, 2-8*lead
        lid = blink(48)
    else:
        v = rise(5, 19)*rise(39, 27)
        bank, yaw, pitch = -6*v, 8*v, 2-3*v
        lid = blink(7)
    keys[:, 5, 3:7] = quaternion(pitch, yaw, bank)
    for sign in (-1, 1):
        keys[:, 9+sign, 3:7] = quaternion(0., 0., sign*5*np.sin(phase*2*np.pi+.3*sign))
    gaze = track(clip, head_transform(keys), lid, library)
    np.testing.assert_allclose(np.linalg.norm(keys[:, :, 3:7], axis=2), 1., atol=1.e-6)
    return keys, gaze


def build(out, library):
    out.mkdir(parents=True, exist_ok=True)
    coat, vertices, uv, indices = geometry()
    bind = np.tile(np.eye(3, 4, dtype='<f4'), (len(JOINTS), 1, 1))
    bind[:, :, 3] = -PIVOTS
    records, keys, gaze = [], [], []
    start = 0
    for name, duration in [('alert', 40), ('head_tilt', 78), ('bark_double', 60)]:
        clip = dict(key=name, title=name, frames=duration, start=start, loop=False,
                    speed=0., distance=0., barks=[14, 40] if name == 'bark_double' else [],
                    events=[dict(name='sniff_inhale', seconds=.65)] if name == 'alert' else [],
                    controller=[])
        row, eyes = motion(clip, library)
        keys.append(row)
        gaze.append(eyes)
        records.append(clip)
        start += len(row)
    meta = dict(portraitOnly=True, coatTint=[.165, .39, .67], gazeStride=8, clips=records, joints=JOINTS,
                vertices=len(vertices), coat=coat, parts=dict(Coat=coat, Face=len(vertices)-coat,
                FaceFur=0, Wisps=0), triangles=len(indices), frames=start)
    buffers = [PARENTS, bind, vertices, uv, indices, np.concatenate(keys),
               np.zeros((start, 2), '<f4'), np.concatenate(gaze)]
    with (out/'Portrait.bin').open('wb') as fp:
        for array in buffers:
            if not np.isfinite(array).all():
                raise ValueError('non-finite packet field')
            fp.write(array.tobytes())
    for name, data in [('Clips', meta), ('Muscles', muscles())]:
        (out/(name+'.json')).write_text(json.dumps(data, indent=2, allow_nan=False)+'\n')
    textures(out)


def check(path):
    meta = json.loads((path/'Clips.json').read_text())
    count, frames, points, faces = (len(meta['joints']), meta['frames'], meta['vertices'], meta['triangles'])
    with (path/'Portrait.bin').open('rb') as stream:
        def take(shape, dtype='<f4'):
            return np.fromfile(stream, dtype, np.prod(shape)).reshape(shape)
        parent = take((count,), '<i4')
        take((count, 3, 4))
        vertices = take((points, 14))
        uv = take((points, 2))
        index = take((faces, 3), '<u4')
        keys = take((frames, count, 10))
        travel = take((frames, 2))
        eyes = take((frames, 8))
        if stream.read(1) or (index >= points).any():
            raise ValueError('invalid stream size or indices')
    if (parent >= np.arange(count)).any() or (parent < -1).any():
        raise ValueError('invalid joint order')
    # Closed components have one oppositely directed edge per side.
    edges = np.stack((index, np.roll(index, -1, axis=1)), axis=-1).reshape(-1, 2)
    edge_code = edges.astype(np.uint64) @ np.array([points, 1], dtype=np.uint64)
    reverse = edges[:, ::-1].astype(np.uint64) @ np.array([points, 1], dtype=np.uint64)
    np.testing.assert_array_equal(np.sort(edge_code), np.sort(reverse))
    np.testing.assert_equal(len(np.unique(edge_code)), len(edge_code))
    np.testing.assert_allclose(np.linalg.norm(vertices[:, 3:6], axis=-1), 1., atol=1.e-6)
    np.testing.assert_allclose(vertices[:, 6:10].sum(axis=1), 1., atol=1.e-6)
    # The 24 whisker casts can only bind to rigid skull triangles in this UV patch.
    snout = (uv[:, 0] > .375) & (uv[:, 0] < .5) & (uv[:, 1] < .125)
    np.testing.assert_equal(vertices[snout, 10], 5.)
    np.testing.assert_equal(vertices[snout, 6], 1.)
    local = (vertices[:, :3]-PIVOT) @ FRAME.T
    a, b, c = local[index[snout[index].all(axis=1)]].transpose(1, 0, 2)
    u, v = b-a, c-a

    def cross(a, b):
        return a[..., 0]*b[..., 1] - a[..., 1]*b[..., 0]

    det = cross(u, v)
    valid = np.abs(det) >= 1.e-7
    a, u, v, det = a[valid], u[valid], v[valid], det[valid]
    for k in range(24):
        side, row, col = 2*(k % 2)-1, k//8, (k//2) % 4
        target = [side*(.348+.173*col+.046*(row % 2))+.018*np.sin(7*k),
                  -.862-.165*row+.030*np.cos(1.87*k)-.018*col]
        delta = target-a[:, :2]
        s, r = cross(delta, v)/det, cross(u, delta)/det
        hit = (s >= 0.) & (r >= 0.) & (s+r <= 1.)
        if not np.any(hit & (a[:, 2] + s*u[:, 2] + r*v[:, 2] > 3.)):
            raise ValueError(f'whisker {k} does not intersect its pad')
    np.testing.assert_equal(travel, 0.)
    np.testing.assert_equal((frames, len(meta['clips'])), (181, 3))
    np.testing.assert_equal(eyes[:, 2:4].max(axis=0), [1., 1.])
    np.testing.assert_equal(eyes[:, 2:4].min(axis=0), [0., 0.])
    voice = next(c for c in meta['clips'] if c['key'] == 'bark_double')
    start = voice['start']
    angle = np.rad2deg(2*np.arcsin(keys[start:start + voice['frames']+1, 6, 3]))
    np.testing.assert_array_equal(np.flatnonzero(np.abs(angle-26.) < 1.e-4), voice['barks'])
    print(f'OK: {points} vertices, {faces} triangles, {frames} poses, 24 whiskers, both lids and jaw peaks')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('out', type=Path, nargs='?')
    parser.add_argument('--check', action='store_true', help='validate a fresh temporary packet')
    parser.add_argument('--lib', type=Path, help='verify and use the Blood fixation ABI')
    args = parser.parse_args()
    if args.check:
        if args.out is not None:
            parser.error('--check uses a temporary directory and takes no output directory')
        with TemporaryDirectory() as tmp:
            build(Path(tmp), args.lib)
            check(Path(tmp))
    elif args.out is not None:
        build(args.out, args.lib)
    else:
        parser.error('supply an output directory or use --check')
