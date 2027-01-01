"""Check surface offsets against an orthonormal frame on synthetic surfaces."""
import argparse
import ctypes as ct
import hashlib
import json
import math
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
PROFILES = {
    'sliding': (0., 1., 4.),
    'compressed': (.12, .8, .3),
    'raised': (1.25, .18, 2.5),
}


def floats(values):
    return (ct.c_float * len(values))(*values)


def unit(v):
    length = math.hypot(*v)
    return tuple(x / length for x in v)


def cross(a, b):
    return tuple(a[i-2]*b[i-1] - a[i-1]*b[i-2] for i in range(3))


def expected(row):
    # Choose the least aligned coordinate axis to build a stable tangent
    # pair, then scale independent coordinates in this orthonormal frame.
    n = unit(row[3:6])
    axis = min(range(3), key=lambda i: abs(n[i]))
    first = unit(cross(n, [float(i == axis) for i in range(3)]))
    basis = n, first, unit(cross(n, first))
    components = [gain * math.fsum(x*y for x, y in zip(row[:3], v))
                  for gain, v in zip((row[6], row[7], row[7]), basis)]
    denominator = math.hypot(1., *(c/row[8] for c in components))
    return tuple(math.fsum(c*v[j] for c, v in zip(components, basis))/denominator
                 for j in range(3))


def check(fn, name, controls):
    samples = [(3., 4., 0., 0., 1., 0., *controls)]
    for i in range(64):
        angle = math.tau*i/64
        for k in range(-16, 17):
            y = k/16
            x = math.sqrt(1-y*y)*math.cos(angle)
            z = math.sqrt(1-y*y)*math.sin(angle)
            d = (3*z - 2*y, 5*x + y, x*z - 4*x)
            # Flipping the normal and scaling by powers of two preserves
            # its plane, even beyond the safe f32 squared-length range.
            for scale in (1., -2.**80, 2.**-80):
                samples.append((*d, x*scale, y*scale, z*scale, *controls))
    values = floats([v for row in samples for v in row])
    dst = (ct.c_float * (3*len(samples)))()

    def run():
        if fn(values, len(values), dst, len(dst)) != 1:
            raise ValueError('Rejected a valid input')
        return bytes(dst)

    digest = run()
    ct.memset(dst, 0xff, ct.sizeof(dst))
    if digest != run():
        raise ValueError('Non-repeatable offset or unwritten output')
    err, drift = 0., 0.
    for i in range(len(samples)):
        ref = expected(values[9*i:9*i+9])
        got = dst[3*i:3*i+3]
        if not all(math.isfinite(q) for q in got) or math.hypot(*got) > controls[2] + 1e-6:
            raise ValueError(f'Invalid radius at row {i}')
        err = max(err, math.dist(ref, got))
        if i > 0:
            start = 3 * (i - (i-1) % 3)
            drift = max(drift, math.dist(got, dst[start:start+3]))
    if err > 1e-5 or drift > 1e-5:
        raise ValueError((name, err, drift))
    return dict(profile=name, rows=len(samples), max_error=err, max_normal_drift=drift,
                first=list(dst[:3]), sha256=hashlib.sha256(digest).hexdigest())


def boundaries(fn):
    good = [3., 4., 0., 0., 1., 0., 0., 1., 4.]
    rows = floats(good + good)
    out = floats([-1.]*6)
    before = bytes(out)
    for j in range(9):
        for value in (math.nan, math.inf, -math.inf):
            rows[9+j] = value
            if fn(rows, 18, out, 6) != -2 or bytes(out) != before:
                raise ValueError(f'Invalid batch changed output at field {j}')
        rows[9+j] = good[j]
    if fn(rows, 0, out, 0) != 1 or bytes(out) != before:
        raise ValueError('Empty batch rejected or output touched')
    # The product of displacement and gain would overflow f32 before
    # limiting. A one-axis input should approach the radius from below.
    extreme = floats([3e38, 0., 0., 0., 1e-32, 0., 0., 3e38, 4.])
    if fn(extreme, 9, out, 3) != 1 or out[:3] != [4., 0., 0.]:
        raise ValueError('Overflow before limiting')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument('--lib', type=Path)
    source.add_argument('--blood', type=Path)
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        if args.lib:
            path = args.lib.resolve(strict=True)
        else:
            src = Path(tmp)/'mantle'
            src.mkdir()
            for file in (ROOT/'mantle').glob('*.blood'):
                shutil.copyfile(file, src/file.name)
            path = src.parent/('mantle.dylib' if sys.platform == 'darwin' else 'mantle.so')
            subprocess.run([args.blood.resolve(strict=True), 'build', 'mantle',
                            '--emit', 'cdylib', '-o', '../'+path.name],
                           cwd=src, check=True, stdout=sys.stderr)
        api = ct.CDLL(str(path))
        fn = api.mantle_sample
        fn.argtypes = [ct.POINTER(ct.c_float), ct.c_size_t]*2
        fn.restype = ct.c_int32
        boundaries(fn)
        print(json.dumps([check(fn, k, v) for k, v in PROFILES.items()], allow_nan=False))


if __name__ == '__main__':
    main()
