"""Compare three moving sections against a direct cubic basis sum. Standard library only."""
from array import array
import argparse
import ctypes as ct
import hashlib
import json
import math
from pathlib import Path
import shutil
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import perf_counter

ROOT = Path(__file__).resolve().parents[2]
PROFILES = [
    ("symmetric", (0.62,), (0.62,), 0.0),
    ("tilted", (0.1, 0.3, 0.7, 0.38), (0.5, 0.9, 0.78), 0.21),
    ("wide", (0., 0., 0.4, 0.3, 0.24, 0.12), (0.32, 0.41, 0.27, 0.18), -0.14),
]


def distance(values, x):
    # Cardinal cubic expressed as truncated powers, independent of the
    # segment polynomial in Blood. Sum the complete padded control lattice.
    def basis(z):
        return sum(c*max(z+k, 0)**3 for k,c in zip(range(-2,3),(1,-4,6,-4,1)))/6
    q=(1+x)*(len(values)-1)/2
    return math.sqrt(1-x*x)*sum(values[min(max(i,0),len(values)-1)]*basis(q-i)
                                for i in range(-2,len(values)+2))


def sample(lib, name, lower, upper, slope):
    xs=[k/128 for k in range(-128,129)]
    rows=array('f')
    for i in range(17):
        for x in xs:
            rows.extend((x, slope*x+.04*(1-x*x), i/16))
    f=lib.lidarc_sample
    f.argtypes=[ct.POINTER(ct.c_float),ct.c_size_t]*4
    f.restype=ct.c_int32
    args=[]
    for data in (lower,upper,rows):
        args.extend(((ct.c_float*len(data))(*data),len(data)))
    out=(ct.c_float*(len(rows)//3*2))()
    rc=f(*args,out,len(out))
    if rc!=1:
        raise ValueError((name,rc))
    err=0.
    areas=[]
    a=[distance(lower,x) for x in xs]
    b=[distance(upper,x) for x in xs]
    for i in range(17):
        gaps=[]
        for j,x in enumerate(xs):
            k=len(xs)*i+j
            s=rows[3*k+1]
            lo,hi=out[2*k:2*k+2]
            if not (lo<=s<=hi) or ((abs(x)==1 or i==16) and lo!=hi):
                raise ValueError((name,i,j,"contact"))
            err=max(err,abs(s-(1-i/16)*a[j]-lo),abs(s+(1-i/16)*b[j]-hi))
            gaps.append(hi-lo)
        areas.append(sum(gaps)/128)
    if err>2e-6 or areas[-1]!=0 or any(a<=b for a,b in zip(areas,areas[1:])):
        raise ValueError((name,err,areas))
    taper=lib.lidarc_taper
    taper.argtypes=[ct.c_float]*3
    taper.restype=ct.c_float
    factors=[taper(x,.75,.25) for x in xs]
    for x,k in zip(xs,factors):
        t=max(0.,(abs(x)-.75)*4)
        s=10*t**3*(1-t)**2+5*t**4*(1-t)+t**5
        expect=math.sqrt((1-x*x)/(1-x*x+s/16))
        if not 0<=k<=1 or abs(k-expect)>1e-7 or (abs(x)<=.75 and k!=1):
            raise ValueError((name,x,k,expect))
    narrowed=sum(k*(hi-lo) for k,lo,hi in zip(factors,out[:514:2],out[1:514:2]))/128
    if not 0<narrowed<areas[0]:
        raise ValueError((name,narrowed))
    raw=struct.pack("<"+"f"*len(out),*out)
    return dict(profile=name,pairs=len(out)//2,max_error=err,areas=areas,taper_area=narrowed,
                sha256=hashlib.sha256(raw).hexdigest())


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    which=cli.add_mutually_exclusive_group(required=True)
    which.add_argument("--blood",type=Path)
    which.add_argument("--lib",type=Path)
    args=cli.parse_args()
    with TemporaryDirectory() as tmp:
        if args.lib:
            path=args.lib.resolve(strict=True)
        else:
            src=Path(tmp)/"lidarc"
            src.mkdir()
            for file in (ROOT/"lidarc").glob("*.blood"):
                shutil.copyfile(file,src/file.name)
            path=Path(tmp)/("arc.dylib" if sys.platform=="darwin" else "arc.so")
            subprocess.run([args.blood.resolve(strict=True),"build","lidarc","--emit","cdylib",
                            "-o","../"+path.name],cwd=src,check=True,stdout=sys.stderr)
        api=ct.CDLL(str(path))
        start=perf_counter()
        result=[sample(api,*p) for p in PROFILES]
        print(json.dumps(result,allow_nan=False))
        print(f"{perf_counter()-start:.3f} s",file=sys.stderr)


if __name__=="__main__":
    main()
