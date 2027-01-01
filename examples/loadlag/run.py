"""Compare the public C ABI with independent RK4 integration in seconds."""
import argparse
import ctypes as C
import json
from math import ceil, isfinite, tau
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def reference(keys, dt, hz, damping, periodic):
    w = tau*hz
    steps = 64
    h = dt/steps

    def acceleration(x, v, q):
        return w*w*(q-x) - 2*damping*w*v

    # Allow 35 decay times for both position and velocity to settle.
    warmup = ceil(35/(damping*w*dt*(len(keys)-1))) if periodic else 0
    x, v = keys[0], 0.
    for _ in range(warmup+1):
        samples = [x]
        for a, b in zip(keys, keys[1:]):
            dq = (b-a)/steps
            for i in range(steps):
                q = a+i*dq
                v1, k1 = v, acceleration(x, v, q)
                v2 = v+h*k1/2
                k2 = acceleration(x+h*v1/2, v2, q+dq/2)
                v3 = v+h*k2/2
                k3 = acceleration(x+h*v2/2, v3, q+dq/2)
                v4 = v+h*k3
                k4 = acceleration(x+h*v3, v4, q+dq)
                x += h*(v1+2*v2+2*v3+v4)/6
                v += h*(k1+2*k2+2*k3+k4)/6
            samples.append(x)
    return samples


def check(sample, keys, dt, hz, damping, periodic):
    def solve(values, step):
        n = len(values)
        block = C.c_float*n
        out = block(*([float('nan')]*n))
        status = sample(block(*values), n, step, hz, damping, periodic, out, n)
        if status != 1 or not all(map(isfinite, out)):
            raise ValueError(('sample', status))
        if out[0] != (out[-1] if periodic else values[0]):
            raise ValueError('incorrect initial state or seam')
        return list(out)

    # Dyadic keys and midpoints are exactly representable at the ABI boundary.
    refined = [x for a,b in zip(keys, keys[1:]) for x in (a,(a+b)/2)] + [keys[-1]]
    coarse = solve(keys, dt)
    fine = solve(refined, dt/2)
    expected = reference(refined, dt/2, hz, damping, periodic)
    error = max(abs(x-y) for x,y in zip(expected, fine))
    error = max(error, max(abs(x-y) for x,y in zip(expected[::2], coarse)))
    split = max(abs(x-y) for x,y in zip(coarse, fine[::2]))
    if not (error < 1e-6 and split < 1e-6):
        raise ValueError((error, split))
    return dict(dt=dt, hz=hz, damping=damping, periodic=periodic,
                max_error=error, subdivision_error=split)


def main():
    cli = argparse.ArgumentParser()
    source = cli.add_mutually_exclusive_group(required=True)
    source.add_argument('--blood', type=Path)
    source.add_argument('--lib', type=Path)
    args = cli.parse_args()
    with TemporaryDirectory() as tmp:
        if args.lib:
            path = args.lib.resolve(strict=True)
        else:
            work = Path(tmp)/'loadlag'
            work.mkdir()
            for file in (Path(__file__).resolve().parents[2]/'loadlag').glob('*.blood'):
                shutil.copyfile(file, work/file.name)
            path = work.parent/('loadlag.dylib' if sys.platform == 'darwin' else 'loadlag.so')
            subprocess.run([args.blood.resolve(strict=True), 'build', 'loadlag', '--emit', 'cdylib',
                            '-o', '../'+path.name], cwd=work, env=dict(os.environ, BLOOD_OFFLINE='1'),
                           stdout=sys.stderr, check=True)
        sample = C.CDLL(str(path)).loadlag_sample
        block = [C.POINTER(C.c_float), C.c_size_t]
        sample.argtypes = block + [C.c_float]*3 + [C.c_int32] + block
        sample.restype = C.c_int32
        profiles = [
            ([0., 1., 1., 1., .5, 0., 0., 0., 0.], 1/32, 3.5, .375, 0),
            ([2., 2., -.5, -.5, .25, .25, .25], 1/64, 9., .875, 0),
            ([.25, 1., .5, -.5, -1., -.25, .375, .25], 1/32, 4.5, .25, 1),
        ]
        print(json.dumps([check(sample, *p) for p in profiles], separators=(',', ':'), allow_nan=False))


if __name__ == '__main__':
    main()
