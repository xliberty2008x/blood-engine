"""Feed an orientation channel into canopy_drag and use the lag of the
up-axis projection to vary compliance near a supporting surface.
Python 3.10+, no third-party packages. See canopy/README.md for units.
"""
import argparse
import ctypes as C
import json
from math import cos, hypot, isfinite, pi
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def solve(api, rows, dt, tau):
    """Open track. Pack one dimensionless projection and three positions."""
    drag = api.canopy_drag
    block = [C.POINTER(C.c_float), C.c_size_t]
    drag.argtypes = block + [C.c_uint64, C.c_float, C.c_float, C.c_int32] + block
    drag.restype = C.c_int32
    data = (C.c_float*(4*len(rows)))(*(x for row in rows for x in row))
    result = (C.c_float*len(data))()
    code = drag(data, len(data), 4, dt, tau, 0, result, len(data))
    if code != 1:
        raise ValueError(code)
    return [result[i:i+4] for i in range(0, len(result), 4)]


def extra_slip(lag, elastic, width, radius, gain, drag_weight):
    """Return an extra displacement. Keep gravity and the base spring separate."""
    if width <= 0 or radius <= 0:
        raise ValueError("Positive transition width and radius required")
    # Positive lag means the projection is decreasing. In this example
    # inclination loads the support, so independent sliding diminishes.
    u = lag[0]
    freedom = .5*(1-u/hypot(width, u))
    weight = gain*freedom*radius/hypot(radius, *elastic)
    delta = [weight*(x+drag_weight*v) for x, v in zip(elastic, lag[1:])]
    return freedom, delta


def check(api, length, tau, width):
    # A rigid frame tilts away from vertical, reverses and holds.
    # Use its local up dotted with world up, never the Euler angle sign.
    angles = [.4*(1-cos(pi*i/60)) for i in range(121)] + [0.]*120
    axis = [cos(theta) for theta in angles]
    def run(scale):
        rows = [(u, scale*length*u, 0., 0.) for u in axis]
        states = solve(api, rows, 1/120, tau)
        trace = []
        for state in states:
            # Constant test deflection isolates the change in compliance.
            elastic = (0., scale*length*.1, 0.)
            freedom, delta = extra_slip(state, elastic, width, scale*length*.2, 1., .25)
            trace.append((freedom, *(v/scale for v in delta)))
        return trace
    a, b = run(1.), run(100.)
    drift = max(abs(x-y) for p, q in zip(a,b) for x,y in zip(p,q))
    if not all(isfinite(x) for row in a+b for x in row) or drift > 1e-6:
        raise ValueError("Non-finite output or inconsistent length units")
    if not (0 < a[30][0] < a[0][0] == .5 < a[90][0] < 1 and a[30][2] < a[90][2]):
        raise ValueError("Missing loading or release")
    if abs(a[-1][0]-.5) > 1e-5 or abs(a[-1][1]) > 1e-6:
        raise ValueError("A held support did not relax")
    return dict(length=length, tau=tau, loading=a[30][0], release=a[90][0],
                final=a[-1][0], unit_error=drift, samples=len(a))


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
            base = Path(__file__).resolve().parents[2]/'canopy'
            work = Path(tmp)/'canopy'
            work.mkdir()
            for file in base.glob('*.blood'):
                shutil.copyfile(file, work/file.name)
            path = work.parent/('canopy.dylib' if sys.platform=='darwin' else 'canopy.so')
            subprocess.run([args.blood.resolve(strict=True), 'build', 'canopy', '--emit', 'cdylib',
                            '-o', '../'+path.name], cwd=work, stdout=sys.stderr, check=True)
        api = C.CDLL(str(path))
        profiles = [(.05,.012,.01), (.12,.03,.02), (.2,.06,.03)]
        print(json.dumps([check(api,*profile) for profile in profiles], allow_nan=False))


if __name__ == '__main__':
    main()
