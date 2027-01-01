"""Check a sliding support across three profiles against a sine projection."""
import argparse
import ctypes as C
import json
from math import atan2, isfinite, sin
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def profile(sample, length, slope, request):
    # Signed distance from support to point, in the moving support frame.
    # Exact binary fractions keep the reference and the batch inputs identical.
    frees = [j*length/128 for j in range(-128, 129)]
    rows = (C.c_float*(6*len(frees)))(
        *(v for f in frees for x in (request, -request) for v in (x, f, slope)))
    out = (C.c_float*(2*len(frees)))(*([float('nan')]*(2*len(frees))))
    if sample(rows, len(rows), out, len(out)) != 1:
        raise ValueError('seatspan_sample')
    errors = []
    for i, f in enumerate(frees):
        y, opposite = out[2*i:2*i+2]
        bound = max(f, 0.)*slope
        if not (isfinite(y) and 0 <= y <= min(bound, request) and y == -opposite):
            raise ValueError(('bound or reflection', f))
        if i and y < out[2*i-2]:
            raise ValueError(('release order', f))
        reference = request*sin(atan2(bound, request))
        errors.append(abs(reference-y)/request)
    if max(errors) >= 1e-6:
        raise ValueError(('error', max(errors)))
    return dict(length=length, slope=slope, request=request, samples=len(frees),
                last_offset=out[-2], max_relative_to_request=max(errors))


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
            work = Path(tmp)/'seatspan'
            work.mkdir()
            for file in (Path(__file__).resolve().parents[2]/'seatspan').glob('*.blood'):
                shutil.copyfile(file, work/file.name)
            path = work.parent/('seatspan.dylib' if sys.platform == 'darwin' else 'seatspan.so')
            blood = Path(shutil.which(args.blood) or args.blood).resolve(strict=True)
            subprocess.run([blood, 'build', 'seatspan', '--emit', 'cdylib',
                            '-o', '../'+path.name], cwd=work, env=dict(os.environ, BLOOD_OFFLINE='1'),
                           stdout=sys.stderr, check=True)
        sample = C.CDLL(str(path)).seatspan_sample
        sample.argtypes = [C.POINTER(C.c_float), C.c_size_t]*2
        sample.restype = C.c_int32
        profiles = [(.0625, .25, .125), (.5, .75, .25), (2., 1., .125)]
        print(json.dumps([profile(sample, *p) for p in profiles], indent=2))


if __name__ == '__main__':
    main()
