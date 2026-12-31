"""Validate three synthetic profiles via the public C ABI."""
import argparse
import ctypes as C
import json
from math import sin, cos, hypot, isfinite
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def check(api, length, curvature):
    block = [C.POINTER(C.c_float), C.c_size_t]
    api.curlspan_map.argtypes = block + block
    api.curlspan_map.restype = C.c_int32
    n = 256
    chord = 0.
    prev = None
    rows = [v for i in range(n+1) for y in (0., .1*length)
            for v in (length*i/n, y, curvature)]
    data = (C.c_float*len(rows))(*rows)
    out = (C.c_float*(4*(n+1)))()
    if api.curlspan_map(data,len(data),out,len(out)) != 1:
        raise ValueError("invalid strip")
    errors = []
    for i in range(n+1):
        x,y,u,v = out[4*i:4*i+4]
        if prev is not None:
            chord += hypot(x-prev[0], y-prev[1])
        prev = x,y
        angle = curvature*length*i/n
        errors.extend([abs(x-sin(angle)/curvature), abs(y-(cos(angle)-1)/curvature),
                       abs(u-x-.1*length*sin(angle)), abs(v-y-.1*length*cos(angle))])
    if not all(isfinite(e) and e<1e-6*length for e in errors) or abs(chord-length)>2e-6*length:
        raise ValueError((max(errors), chord))
    for row, status in [((1.,0.,float('nan')),-2), ((1.,1.,-1.),-3)]:
        if api.curlspan_map((C.c_float*3)(*row),3,out,2)!=status:
            raise ValueError("incorrect rejection")
    return dict(length=length, curvature=curvature, chord_sum=chord, max_error=max(errors))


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
            base = Path(__file__).resolve().parents[2]/'curlspan'
            work = Path(tmp)/'curlspan'
            work.mkdir()
            for file in base.glob('*.blood'):
                shutil.copyfile(file, work/file.name)
            path = work.parent/('curlspan.dylib' if sys.platform=='darwin' else 'curlspan.so')
            subprocess.run([args.blood.resolve(strict=True), 'build', 'curlspan', '--emit', 'cdylib',
                            '-o', '../'+path.name], cwd=work, stdout=sys.stderr, check=True)
        api = C.CDLL(str(path))
        profiles = [(1.,.25), (4.,-.375), (.5,.0001)]
        print(json.dumps([check(api,*profile) for profile in profiles], allow_nan=False))


if __name__ == '__main__':
    main()
