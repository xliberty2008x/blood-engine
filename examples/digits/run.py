"""Reproduce load transfer, lift and axis rotations on synthetic contacts."""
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
CASES = [
    ('pair', [(-1,0,1),(1,0,1)], (.5,0,.5)),
    ('tripod', [(-1,0,1),(1,0,1),(0,1,2),(0,-2,0)], (.125,.4,.25)),
    ('fan', [(-1,0,1),(-.5,.5,1),(0,.75,1),(.5,.5,1),(1,0,1),(0,-1,3)], (-.25,.25,.5))
]


def floats(values):
    return (ct.c_float*len(values))(*values)


def sample(api, name, sites, goal):
    data=floats([x for site in sites for x in site])
    args=[ct.POINTER(ct.c_float),ct.c_size_t]
    share=api.digits_share
    share.argtypes=args*2+[ct.c_uint64]+args
    pose=api.digits_pose
    pose.argtypes=args*2
    p=floats([0.]*len(sites))
    if share(data,len(data),floats(goal),3,512,p,len(p))!=1:
        raise ValueError('Could not solve contact problem')
    if min(p)<0 or abs(sum(p)-1)>1e-6 or any(q and not s[2] for q,s in zip(p,sites)):
        raise ValueError('Invalid reaction')
    # Independently check first-order conditions on the simplex.
    x=sum(q*s[0] for q,s in zip(p,sites))-goal[0]
    z=sum(q*s[1] for q,s in zip(p,sites))-goal[1]
    g=[(a*x+b*z+goal[2]*q/k,q) for q,(a,b,k) in zip(p,sites) if k]
    gap=max(v for v,q in g if q)-min(v for v,q in g)
    if gap>2e-6:
        raise ValueError((name,gap))
    err=0.
    for q,(a,b,_) in zip(p,sites):
        for i in range(33):
            bend,spread=(i-16)/32.,q*.25
            pivot=floats([a,0.,b,bend,spread])
            row=floats([a,0.,b+1,0.,0.,1.])
            if pose(pivot,5,row,6)!=1:
                raise ValueError('Could not move digit')
            ref=[math.cos(bend)*math.sin(pivot[4]),-math.sin(bend),math.cos(bend)*math.cos(pivot[4])]
            for j,offset in enumerate(pivot[:3]):
                err=max(err,abs(row[j]-offset-ref[j]),abs(row[3+j]-ref[j]))
    if err>2e-6:
        raise ValueError((name,err))
    return dict(profile=name,shares=list(p),moment=[x,z],kkt_gap=gap,max_error=err)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    mode=parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--lib',type=Path)
    mode.add_argument('--blood',type=Path)
    args=parser.parse_args()
    with TemporaryDirectory() as tmp:
        if args.lib:
            path=args.lib.resolve(strict=True)
        else:
            src=Path(tmp)/'digits'
            src.mkdir()
            for file in (ROOT/'digits').glob('*.blood'):
                shutil.copyfile(file,src/file.name)
            path=src.parent/('digits.dylib' if sys.platform=='darwin' else 'digits.so')
            subprocess.run([args.blood.resolve(strict=True),'build','digits','--emit','cdylib',
                            '-o','../'+path.name],cwd=src,check=True,stdout=sys.stderr)
        api=ct.CDLL(str(path))
        start=perf_counter()
        print(json.dumps([sample(api,*case) for case in CASES],allow_nan=False))
        print(f'{perf_counter()-start:.5f} s',file=sys.stderr)


if __name__=='__main__':
    main()
