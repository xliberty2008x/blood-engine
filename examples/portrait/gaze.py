"""World-space fixation cues for the portrait fixture, sampled at native clip rate."""
import ctypes
import numpy as np


def unit(vector):
    return vector / np.linalg.norm(vector, axis=-1, keepdims=True)


def ease(t):
    a = np.clip(t, 0., 1.)
    return a**3 * (10 + a * (6*a - 15))


def local_rays(rows, library):
    """Origin, forward, up hint, target. Check the Blood result against NumPy."""
    rows = np.ascontiguousarray(rows, dtype='<f4')
    origin, front, up, target = np.split(rows.astype(float), 4, axis=-1)
    right = unit(np.cross(up, front))
    frame = np.stack([right, unit(np.cross(front, right)), unit(front)], axis=-2)
    reference = np.einsum('...ij,...j->...i', frame, unit(target-origin))
    if library is None:
        return reference.astype('<f4')
    fn = ctypes.CDLL(str(library.resolve())).fixation_local
    fn.argtypes = [np.ctypeslib.ndpointer(np.float32, flags='C_CONTIGUOUS'), ctypes.c_size_t]*2
    fn.restype = ctypes.c_int32
    out = np.empty_like(reference, dtype='<f4', order='C')
    if fn(rows, rows.size, out, out.size) != 1:
        raise ValueError('fixation_local rejected the track')
    np.testing.assert_allclose(reference, out, atol=2.e-6)
    return out


# (arrival frame, reference frame, horizontal slope, vertical slope, distance).
# The fixed targets are expressed once in world space, independently of the camera.
HOLDS = (
    (0, 0, .015, .01, 31), (6, 17, .102, -.084, 19),
    (35, 49, -.105, .034, 28), (61, 63, .012, .068, 17), (78, 78, .015, .01, 31),
)


def track(clip, pose, lid, library):
    """pose is the head skinning transform for each key, including the last key."""
    f = np.arange(clip['frames'] + 1)
    t = f / clip['frames']
    rot = pose[:, :, :3]
    right = rot[:, :, 0]
    up = rot @ [0, .9781476, -.2079117]
    front = rot @ [0, .2079117, .9781476]
    origin = pose @ [0, 9.9, 5.335, 1] + .088*up + 3.124*front
    u = unit(front)
    if clip['key'] == 'head_tilt':
        def point(i, gx, gy, distance):
            return origin[i] + distance * (u[i] + gx*unit(right[i]) + gy*unit(up[i]))

        first, *later = HOLDS
        target = np.tile(point(*first[1:]), (len(f), 1))
        for at, *xyz in later:
            target += ease((f-at+3)/3)[:, None] * (point(*xyz)-target)
    else:
        def beat(a, b):
            v = np.clip(np.minimum(t-a, b-t)*clip['frames']/2.4, 0., 1.)
            return v*v*(3.-2.*v)

        x = .132*beat(.13, .43) - .088*beat(.50, .76) + .013*np.sin(2*np.pi*t)
        y = .063*beat(.24, .71) - .049*beat(.74, .96)
        k = np.minimum(f+4, f[-1])
        direction = u + x[:, None]*unit(right) + y[:, None]*unit(up)
        direction += .41*(u[k]-u)*(ease(f/5)*ease((f[-1]-f)/5))[:, None]
        target = origin + 29*direction
    rows = np.stack([np.c_[origin + s*1.001*right, front, up, target]
                     for s in (-1, 1)], axis=1)
    rays = local_rays(rows, library)
    if np.min(rays[..., 2]) <= .7:
        raise ValueError('target outside forward gaze')
    slopes = rays[:, :, :2]/rays[:, :, 2:]
    radius = np.linalg.norm(slopes, axis=2, keepdims=True)
    slopes *= np.where(radius > .21, (.21+.096*np.tanh((radius-.21)/.096))/np.maximum(radius, 1.e-6), 1.)
    near = np.clip((1/np.linalg.norm(target-origin, axis=1) - 1/29)*25, -.35, 1)
    # Offset the moving lids while preserving the fully closed seam.
    lids = lid[:, None] + np.outer(np.gradient(lid)*4*lid*(1-lid), [.105, -.085])
    effort = np.zeros_like(t)
    for marker in clip['barks']:
        effort += np.exp(-((f-marker)/4.8)**2)
    return np.c_[-slopes[:, 0, 0], slopes[:, 0, 1], np.clip(lids, 0, 1),
                 slopes[:, 1], near, np.clip(effort, 0, 1)].astype('<f4')
