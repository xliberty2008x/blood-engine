"""Reproducible turn, stop and recoil in local coordinates.

Choose --blood with the drape and mantle packages in --modules, or
--lib with all three FFI symbols in a single application library.
No renderer, file assets, network or third-party Python packages.
"""
import argparse
import ctypes as C
import json
import math
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
PROFILES = ((.04, .001, .000002), (.08, .003, .000006), (.16, .004, .000032))


def bind(api, name):
    f = getattr(api, name+'_sample')
    f.argtypes = [C.POINTER(C.c_float), C.c_size_t]*2
    f.restype = C.c_int32

    def call(row):
        src = (C.c_float*len(row))(*row)
        dst = (C.c_float*3)(math.nan, math.nan, math.nan)
        code = f(src, len(src), dst, 3)
        if code != 1 or not all(map(math.isfinite, dst)):
            raise ValueError((name, code, row))
        return tuple(dst)
    return call


def unit(x):
    return tuple(t/math.hypot(*x) for t in x)


def simulate(modules, profile, scale, sign):
    length, mass, ei = profile
    # Change length units by scale while keeping mass and time units.
    length *= scale
    mass /= scale
    ei *= scale**3
    canopy, drape, mantle = modules
    axis = unit((0., -.8, .6))
    normal = (0., 0., 1.)

    def solve(t, dynamic, slow_weight=.55):
        # Two decaying oscillations following an abrupt stop. At a
        # rotating support the end has an additional angular term.
        fast = math.cos(29*t)*math.exp(-14*t) if dynamic else 0.
        slow = math.cos(15*t)*math.exp(-7*t) if dynamic else 0.
        v = (1-slow_weight)*fast + slow_weight*slow
        offset = mantle((sign*.02*scale*v, -.004*scale, .03*scale*v,
                         *normal, .4, 1., .035*scale))
        slopes = []
        for j in range(3):
            u = fast if not j else v
            root_load = (sign*15*scale*u, -9.81*scale, 9*scale*u)
            tip_load = (root_load[0]+sign*60*length*u, *root_load[1:])
            slopes.append(drape((*axis,*root_load,*tip_load,length,mass,ei,(j+.5)/3)))
        tip = list(offset)
        for j,s in enumerate(slopes):
            q = canopy((*s,*(s if not j else slopes[-1]),*normal,1.4,4.))
            direction = unit([a+b for a,b in zip(axis,q)])
            start = tip.copy()
            tip = [a+b*length/3 for a,b in zip(tip,direction)]
            if abs(math.dist(tip,start)/length-1/3)>1e-12:
                raise ValueError('Link length changed')
            if not j:
                first = direction
        return tuple(a-b for a,b in zip(tip,offset)), first

    base = solve(0.,False)[0]
    trace = []
    for i in range(121):
        end, first = solve(i/120, True)
        if first != solve(i/120, True, .95)[1]:
            raise ValueError('Slow mode changed the first link')
        trace.append(math.dist(end,base)/length)
        if i==0 and sign*end[0]<=0:
            raise ValueError('Missing continuation')
        if i==24 and sign*end[0]>=0:
            raise ValueError('Missing reversal')
    if not 0 < trace[-1] < .01*trace[0]:
        raise ValueError('Did not settle')
    return trace


def main():
    parser = argparse.ArgumentParser()
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument('--blood',type=Path)
    source.add_argument('--lib',type=Path)
    parser.add_argument('--modules',type=Path,default=ROOT)
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        modules = []
        for name in ('canopy','drape','mantle'):
            if args.lib:
                lib = args.lib.resolve(strict=True)
            else:
                folder = (ROOT if name=='canopy' else args.modules)/name
                if not (folder/'package.blood').exists():
                    parser.error('Supply --modules pointing to a tree containing drape and mantle')
                work = Path(tmp)/name
                work.mkdir()
                for file in folder.glob('*.blood'):
                    shutil.copyfile(file, work/file.name)
                lib = work.parent/(name+('.dylib' if sys.platform=='darwin' else '.so'))
                subprocess.run([args.blood.resolve(strict=True),'build',name,'--emit','cdylib',
                                '-o','../'+lib.name],cwd=work,stdout=sys.stderr,check=True)
            modules.append(bind(C.CDLL(str(lib)),name))
        results = []
        for profile in PROFILES:
            ref = simulate(modules,profile,1.,1)
            mirror = simulate(modules,profile,1.,-1)
            largest = max(abs(a-b) for a,b in zip(ref,simulate(modules,profile,100.,1)))
            if mirror!=ref or largest>1e-5:
                raise ValueError('Reflection or change of units altered the response')
            results.append(dict(length=profile[0],samples=len(ref),bend=ref[0],
                                residual=ref[-1],unit_error=largest))
        print(json.dumps(results,allow_nan=False))


if __name__=='__main__':
    main()
