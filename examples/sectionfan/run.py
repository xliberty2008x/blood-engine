"""An expanding cross section on a sliding guide, measured in the support frame."""
import argparse
import ctypes as C
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def load(tmp, args, name, symbol):
    if args.lib:
        path = args.lib.resolve(strict=True)
    else:
        work = tmp/name
        work.mkdir()
        for file in (Path(__file__).resolve().parents[2]/name).glob('*.blood'):
            shutil.copyfile(file, work/file.name)
        path = tmp/(name+('.dylib' if sys.platform == 'darwin' else '.so'))
        blood = Path(shutil.which(args.blood) or args.blood).resolve(strict=True)
        subprocess.run([blood, 'build', name, '--emit', 'cdylib', '-o', '../'+path.name],
                       cwd=work, env=dict(os.environ, BLOOD_OFFLINE='1'),
                       stdout=sys.stderr, check=True)
    fn = getattr(C.CDLL(str(path)), symbol)
    fn.argtypes = [C.POINTER(C.c_float), C.c_size_t]*2
    fn.restype = C.c_int32
    return fn


def batch(fn, rows, width):
    values = [x for row in rows for x in row]
    src = (C.c_float*len(values))(*values)
    dest = (C.c_float*(len(rows)*width))(*([math.nan]*(len(rows)*width)))
    if fn(src, len(src), dest, len(dest)) != 1 or not all(map(math.isfinite, dest)):
        raise ValueError(fn.__name__)
    return list(dest)


def profile(shift, fan, gain, slope, cup):
    # Sample a tapered strip at equally spaced material coordinates.
    # Evaluate both faces at the same width coordinates before translation.
    offsets = batch(shift, [(.25, d/16, .5) for d in range(-8, 17)], 1)
    x = [i/32 for i in range(-32, 33)]
    half = [.5-.25*t*t for t in x]
    rest = sum((a+b)/32 for a,b in zip(half,half[1:]))
    areas, tips, errors = [], [], []
    for d, dx in enumerate(offsets, -8):
        release = max(d/16, 0.)
        g = 1+(gain-1)*release
        m, c = slope*release, cup*release
        rows = [(t, y, g, m, c) for t,h in zip(x, half) for y in (-h, h)]
        out = batch(fan, rows, 2)
        u = [w+dx for w in out[::4]]
        thickness = [hi-lo for lo,hi in zip(out[1::4],out[3::4])]
        if d <= 0 and (dx or u != x or thickness != [2*h for h in half]):
            raise ValueError('support moved')
        if min(thickness) <= 0 or any(b <= a for a,b in zip(u,u[1:])):
            raise ValueError('inverted section')
        # Trapezoids between the two faces. Translation cannot change their area.
        areas.append(sum((b-a)*(l+r)/2 for a,b,l,r in zip(u,u[1:],thickness,thickness[1:])))
        for w,z,(_,y,_,_,_) in zip(out[::2],out[1::2],rows):
            errors.append(abs((z-c*w*w-m*w)*g-y))
        tips.append([u[-1],out[-1]])
    if max(errors) > 1e-6 or max(abs(a-rest) for a in areas) > 1e-6:
        raise ValueError('area or height error')
    return dict(gain=gain, slope=slope, cup=cup, sections=len(areas), area_before=rest,
                area_range=[min(areas),max(areas)], max_inverse_error=max(errors), tip=tips[-1])


def main():
    cli = argparse.ArgumentParser()
    source = cli.add_mutually_exclusive_group(required=True)
    source.add_argument('--blood')
    source.add_argument('--lib', type=Path)
    args = cli.parse_args()
    with TemporaryDirectory() as tmp:
        shift = load(Path(tmp), args, 'seatspan', 'seatspan_sample')
        fan = load(Path(tmp), args, 'sectionfan', 'sectionfan_sample')
        shapes = [(.5, .25, -.5), (1.25, -.375, .125), (2., 0., .25)]
        print(json.dumps([profile(shift, fan, *p) for p in shapes], indent=2))


if __name__ == '__main__':
    main()
