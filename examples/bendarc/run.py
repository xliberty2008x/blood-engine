"""Validate three synthetic profiles via the public C ABI."""
import argparse
import ctypes as C
import json
from math import dist, isfinite
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def check(api, length, a, b):
    # Integrate the material frame and centreline independently with RK4.
    # Each state row holds one coordinate of (centre,tangent,side,up).
    block = [C.POINTER(C.c_float), C.c_size_t]
    api.bendarc_map.argtypes = block + block
    api.bendarc_map.restype = C.c_int32
    n = 384
    dt = length/n

    def rate(row):
        _,t,x,y = row
        return t,a*x+b*y,-a*t,-b*t

    def add(row,k,f=1.):
        return [v+dt*f*dv for v,dv in zip(row,k)]

    def advance(row):
        p = rate(row)
        q = rate(add(row,p,.5))
        r = rate(add(row,q,.5))
        u = rate(add(row,r))
        return add(row,[(w+2*x+2*y+z)/6 for w,x,y,z in zip(p,q,r,u)])

    section = [(0.,0.), (.11*length,0.), (0.,-.07*length)]
    rows = [v for i in range(n+1) for x,y in section for v in (dt*i,x,y,a,b)]
    data = (C.c_float*len(rows))(*rows)
    out = (C.c_float*(9*(n+1)))()
    if api.bendarc_map(data,len(data),out,len(out)) != 1:
        raise ValueError("invalid strip")
    frame = [[0.,1.,0.,0.], [0.,0.,1.,0.], [0.,0.,0.,1.]]
    errors, chord, prev = [], 0., None
    for i in range(n+1):
        points = [out[9*i+3*j:9*i+3*j+3] for j in range(3)]
        if prev is not None:
            chord += dist(prev, points[0])
        prev = points[0]
        for point,(x,y) in zip(points,section):
            expected = [c+side*x+up*y for c,_,side,up in frame]
            errors.append(dist(point,expected))
        errors.append(abs(dist(*points[1:])-dist(*section[1:])))
        frame = [advance(row) for row in frame]
    if not all(isfinite(e) and e<1e-6*length for e in errors) or abs(chord-length)>2e-6*length:
        raise ValueError((max(errors), chord))
    return dict(length=length, curvature=[a,b], chord_sum=chord, max_error=max(errors))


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
            base = Path(__file__).resolve().parents[2]/'bendarc'
            work = Path(tmp)/'bendarc'
            work.mkdir()
            for file in base.glob('*.blood'):
                shutil.copyfile(file, work/file.name)
            path = work.parent/('bendarc.dylib' if sys.platform=='darwin' else 'bendarc.so')
            subprocess.run([args.blood.resolve(strict=True), 'build', 'bendarc', '--emit', 'cdylib',
                            '-o', '../'+path.name], cwd=work, stdout=sys.stderr, check=True)
        api = C.CDLL(str(path))
        profiles = [(1.,.75,-.5), (4.,-.25,.125), (.5,0.,.0001)]
        print(json.dumps([check(api,*profile) for profile in profiles], allow_nan=False))


if __name__ == '__main__':
    main()
