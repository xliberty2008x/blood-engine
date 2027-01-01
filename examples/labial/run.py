"""Compare lip residuals with an independent scalar reference on paired arcs."""
import argparse
import ctypes as ct
import hashlib
import json
from pathlib import Path
import math
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import perf_counter

ROOT = Path(__file__).resolve().parents[2]
CASES = {
    'narrow': (.24,.16,.18,.07,.10,0.),
    'unequal': (.14,.22,.12,.15,.24,-.3),
    'wide': (.32,.035,.08,-.075,.12,.18),
}


def array(values):
    return (ct.c_float*len(values))(*values)


def expected(profile,x,m,p,w):
    # Evaluate the cubic with its Bernstein basis, and the quadratic
    # transverse envelope as a product of distances to both corners.
    upper,lower,draw,flare,roll,skew=profile
    f=p**3+3*p*p*(1-p)
    g=w*(1+skew*x)*f
    base=(1-x)**2*(1+x)**2
    wing=27/4*x*x*base
    height=(upper*max(m,0)**3-lower*max(-m,0)**3)
    return (flare*wing*x*g, height*base*(.42+3.915*x*x)*g,
            g*(roll*base*(1-f)-draw*wing))


def check(fn,name,coeffs):
    profile=array(coeffs)
    grid=[(i/64,m,p/32,w) for p in range(33) for w in (0.,.25,1.)
          for m in (-1.,1.) for i in range(-64,65)]
    rows=array([q for v in grid for q in v])
    result=(ct.c_float*(3*len(grid)))()
    def run():
        if fn(profile,6,rows,len(rows),result,len(result))!=1:
            raise ValueError('Rejected valid input')
        return bytes(result)
    raw=run()
    ct.memset(result,0xff,ct.sizeof(result))
    if run()!=raw:
        raise ValueError('Not repeatable')
    err=0.
    for n,point in enumerate(grid):
        ref=expected(profile,*point)
        got=result[3*n:3*n+3]
        if not all(math.isfinite(q) for q in got):
            raise ValueError('Non-finite residual')
        err=max(err,max(abs(a-b) for a,b in zip(got,ref)))
        x,_,p,w=point
        if (abs(x)==1 or p==0 or w==0) and any(got):
            raise ValueError('Broken attachment')
    # Finite differences in normalized aperture at both ends.
    slope=0.
    samples=array([q for v in (-1.,1.) for p in (0.,1/4096,1-1/4096,1.)
                   for q in (.625,v,p,1.)])
    small=(ct.c_float*24)()
    if fn(profile,6,samples,len(samples),small,len(small))!=1:
        raise ValueError('End values missing')
    for j in (0,6,12,18):
        slope=max(slope,max(abs(small[j+k]-small[j+k+3])*4096 for k in range(3)))
    if err>1e-6 or slope>.001:
        raise ValueError((name,err,slope))
    return dict(profile=name,points=len(grid),max_error=err,
                endpoint_slope=slope,sha256=hashlib.sha256(raw).hexdigest())


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    source=parser.add_mutually_exclusive_group(required=True)
    source.add_argument('--lib',type=Path)
    source.add_argument('--blood',type=Path)
    args=parser.parse_args()
    with TemporaryDirectory() as tmp:
        if args.lib:
            path=args.lib.resolve(strict=True)
        else:
            src=Path(tmp)/'labial'
            src.mkdir()
            for file in (ROOT/'labial').glob('*.blood'):
                shutil.copyfile(file,src/file.name)
            path=src.parent/('labial.dylib' if sys.platform=='darwin' else 'labial.so')
            subprocess.run([args.blood.resolve(strict=True),'build','labial','--emit','cdylib',
                            '-o','../'+path.name],cwd=src,check=True,stdout=sys.stderr)
        api=ct.CDLL(str(path))
        fn=api.labial_sample
        fn.argtypes=[ct.POINTER(ct.c_float),ct.c_size_t]*3
        fn.restype=ct.c_int32
        start=perf_counter()
        print(json.dumps([check(fn,key,p) for key,p in CASES.items()],allow_nan=False))
        print(f'{perf_counter()-start:.5f} s',file=sys.stderr)


if __name__=='__main__':
    main()
