"""Validate three synthetic profiles via the public C ABI."""
import argparse
import cmath
import ctypes as C
import json
from math import sin, cos, hypot, isfinite
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def check(api, angle, fast, slow, free):
    block = [C.POINTER(C.c_float), C.c_size_t]
    api.twist_sample.argtypes = block + block
    api.twist_rotate.argtypes = [C.c_float] + block + block
    api.twist_rotate.restype = api.twist_sample.restype = C.c_int32
    frames, expected = [], []
    for a in (angle, -angle, 0.):
        t = sin(a)
        frames.extend([cos(a),t,0,-t,cos(a),0,1,0,0,0,1,0,
                       fast,slow,free,.25,.2,.125,.05,2.,.75])
        lag = .75*fast + .25*slow
        force = abs(lag)/hypot(1, lag/.05)*((1-free) if lag>0 else .75*free)
        expected.append(.2*t/hypot(1,t) - 2*t*force/hypot(.125,t))
    data = (C.c_float*len(frames))(*frames)
    out = (C.c_float*3)()
    if api.twist_sample(data,len(data),out,len(out)) != 1:
        raise ValueError("invalid frame")
    xy = complex(3,4)
    points = (C.c_float*9)(3,4,0,3,4,.5,3,4,1)
    delta = (C.c_float*6)()
    errors = []
    for measured, ref in zip(out,expected):
        errors.append(abs(measured-ref))
        if api.twist_rotate(measured,points,9,delta,6) != 1:
            raise ValueError("invalid point")
        for i in range(3):
            z = xy + complex(*delta[2*i:2*i+2])
            errors.extend([abs(abs(z)-5), abs(z-xy*cmath.exp(-.5j*i*ref))])
    if not all(isfinite(x) and x<1e-6 for x in errors):
        raise ValueError(errors)
    return dict(turn=angle, result=out[0], max_error=max(errors))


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
            base = Path(__file__).resolve().parents[2]/'twist'
            work = Path(tmp)/'twist'
            work.mkdir()
            for file in base.glob('*.blood'):
                shutil.copyfile(file, work/file.name)
            path = work.parent/('twist.dylib' if sys.platform=='darwin' else 'twist.so')
            subprocess.run([args.blood.resolve(strict=True), 'build', 'twist', '--emit', 'cdylib',
                            '-o', '../'+path.name], cwd=work, stdout=sys.stderr, check=True)
        api = C.CDLL(str(path))
        profiles = [(.3,.04,.01,.1), (.8,-.02,-.06,.9), (1.2,0.,0.,.5)]
        print(json.dumps([check(api,*profile) for profile in profiles], allow_nan=False))


if __name__ == '__main__':
    main()
