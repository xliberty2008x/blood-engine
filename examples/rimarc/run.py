"""Compare a projected edge with a trigonometric arc at three scales."""
import argparse
import ctypes as C
import json
from math import atan2, copysign, isfinite, sin
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def profile(sample, half, radius):
    # Exact binary fractions keep the reference inputs identical.
    xs = [i*radius/16 for i in range(-128, 129)]
    rows = (C.c_float*(3*len(xs)))(*(v for x in xs for v in (x, half, radius)))
    out = (C.c_float*(2*len(xs)))(*([float('nan')]*(2*len(xs))))
    if sample(rows, len(rows), out, len(out)) != 1:
        raise ValueError('rimarc_sample')
    errors = []
    for i, x in enumerate(xs):
        side, drop = out[2*i:2*i+2]
        if not (isfinite(side) and 0 <= drop <= radius and abs(side) <= abs(x)):
            raise ValueError(('bounds', x, side, drop))
        if i and side < out[2*i-2]:
            raise ValueError(('order', x))
        if (side, drop) != (-out[-2*i-2], out[-2*i-1]):
            raise ValueError(('symmetry', x))
        angle = atan2(max(0., abs(x)-half), radius)
        expected = copysign(min(half, abs(x))+radius*sin(angle), x)
        fall = 2*radius*sin(angle/2)**2
        errors.append(max(abs(side-expected), abs(drop-fall))/radius)
    if max(errors) >= 1e-6:
        raise ValueError(('error', max(errors)))
    return dict(half=half, radius=radius, samples=len(xs), max_error_over_radius=max(errors),
                last_x=xs[-1], last_side=out[-2], last_drop=out[-1])


def main():
    cli = argparse.ArgumentParser()
    source = cli.add_mutually_exclusive_group(required=True)
    source.add_argument('--blood')
    source.add_argument('--lib', type=Path)
    args = cli.parse_args()
    with TemporaryDirectory() as tmp:
        if args.lib:
            path = args.lib.resolve(strict=True)
        else:
            work = Path(tmp)/'rimarc'
            work.mkdir()
            for file in (Path(__file__).resolve().parents[2]/'rimarc').glob('*.blood'):
                shutil.copyfile(file, work/file.name)
            path = work.parent/('rimarc.dylib' if sys.platform == 'darwin' else 'rimarc.so')
            blood = Path(shutil.which(args.blood) or args.blood).resolve(strict=True)
            subprocess.run([blood, 'build', 'rimarc', '--emit', 'cdylib',
                            '-o', '../'+path.name], cwd=work, env=dict(os.environ, BLOOD_OFFLINE='1'),
                           stdout=sys.stderr, check=True)
        sample = C.CDLL(str(path)).rimarc_sample
        sample.argtypes = [C.POINTER(C.c_float), C.c_size_t]*2
        sample.restype = C.c_int32
        profiles = [(0., .125), (.5, 1.), (6., 4.)]
        print(json.dumps([profile(sample, *p) for p in profiles], indent=2))


if __name__ == '__main__':
    main()
