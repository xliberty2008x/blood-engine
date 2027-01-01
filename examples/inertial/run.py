"""Synthetic accelerated trajectories. Compare with exact data at three sample rates."""
import argparse
import ctypes as ct
import json
import math
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import perf_counter

ROOT = Path(__file__).resolve().parents[2]


def vec(xs):
    return (ct.c_float * len(xs))(*xs)


def solve(lib, name, expected):
    a = lib.inertial_accel
    q = lib.inertial_target
    buf = [ct.POINTER(ct.c_float), ct.c_size_t]
    a.argtypes = buf + [ct.c_float] + buf
    q.argtypes = buf * 2 + [ct.c_float] + buf
    results = []
    for freq, radius in [(24, 2), (48, 4), (96, 8)]:
        dt = 1 / freq
        center = [0., .5, .25]
        samples = []
        for i in range(-radius, radius + 1):
            t = i * dt
            samples.extend(x + v*t + .5*b*t*t for x,v,b in zip(center,[.5,-.25,0.],expected))
        out = vec([0]*3)
        accel = vec([0]*3)
        if a(vec(samples),len(samples),dt,accel,3) != 1:
            raise ValueError('invalid trajectory')
        status = q(vec(center),3,accel,3,9.,out,3)
        normal = 9. + expected[1]
        truth = ([-.5*expected[0]/normal,.25-.5*expected[2]/normal,normal/9.]
                 if normal > 0 else [0.,.25,0.])
        error=max(abs(x-y) for x,y in zip([*accel,*out],[*expected,*truth]))
        if status != int(normal>0) or not all(map(math.isfinite,[*out,*accel])) or error>5e-5:
            raise ValueError((name,freq,status,list(accel),list(out),truth,error))
        results.append(dict(hz=freq,target=list(out),error=error))
    return dict(profile=name,acceleration=expected,rates=results)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    mode=parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--blood',type=Path)
    mode.add_argument('--lib',type=Path)
    args=parser.parse_args()
    with TemporaryDirectory() as tmp:
        if args.lib:
            path=args.lib.resolve(strict=True)
        else:
            folder=Path(tmp)/'inertial'
            folder.mkdir()
            for src in (ROOT/'inertial').glob('*.blood'):
                shutil.copyfile(src,folder/src.name)
            path=folder.parent/('lib.dylib' if sys.platform=='darwin' else 'lib.so')
            subprocess.run([args.blood.resolve(strict=True),'build','inertial','--emit','cdylib',
                            '-o','../'+path.name],cwd=folder,check=True,stdout=sys.stderr)
        api=ct.CDLL(str(path))
        start=perf_counter()
        profiles={'glide':[0,0,0],'brake':[0,0,-3],'launch':[0,0,3],
                  'side':[2,3,0],'fall':[0,-12,0]}
        print(json.dumps([solve(api,k,v) for k,v in profiles.items()],allow_nan=False))
        print(f'{perf_counter()-start:.6f} s',file=sys.stderr)


if __name__=='__main__':
    main()
