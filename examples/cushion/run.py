"""Compile a single Blood package or load the consumer ABI. No scene files."""
import argparse
import ctypes as ct
from hashlib import sha256
import json
import math
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from time import perf_counter

PROFILES = [('round', [1,1,.7,0,0,0,1.72]),
            ('inclined', [.6,1.3,.5,-.1,.07,-.4,1.84]),
            ('lobed', [1.4,1,.84,.32,.76,.16,1.65])]


def sample(lib, name, params):
    sides, rings = 48, 17
    n = sides*rings
    shape = (ct.c_float*7)(*params)
    row = ct.c_float*(n*6)
    data = row()
    ptr = ct.POINTER(ct.c_float)
    lib.cushion_mesh.argtypes = [ptr,ct.c_size_t,ct.c_uint64,ct.c_uint64,ptr,ct.c_size_t]
    lib.cushion_press.argtypes = [ct.c_float,ct.c_float,ptr,ct.c_size_t]
    if lib.cushion_mesh(shape,7,sides,rings,data,len(data))!=1:
        raise ValueError('Shape rejected')
    digest = sha256(bytes(data))
    hs = []
    for scale in (1.2,.85,.55):
        v = row(*data)
        floor = ct.c_float(-shape[2]*scale).value
        if lib.cushion_press(floor,shape[2]*.25,v,len(v))!=1:
            raise ValueError('Compression rejected')
        contact = 0
        for k in range(0,len(v),6):
            x,y,z,nx,ny,nz = v[k:k+6]
            if not (x==data[k] and z==data[k+2] and y>=floor and abs(math.hypot(nx,ny,nz)-1)<2e-6):
                raise ValueError('Drift or invalid normal')
            if y==floor:
                if ny!=-1:
                    raise ValueError('Incorrect support normal')
                # Every sector contains a replica of the pole.
                contact+=int(k==0 or k>=6*sides)
        digest.update(bytes(v))
        hs.append(contact)
    if not (hs[0]==0<hs[1]<hs[2]):
        raise ValueError('Contact failed to grow')
    return dict(profile=name,vertices=n,contacts=hs,sha256=digest.hexdigest())


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    mode=parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--blood',type=Path)
    mode.add_argument('--lib',type=Path)
    args=parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        if args.lib:
            path=args.lib.resolve(strict=True)
        else:
            cwd=Path(tmp)/'cushion'
            cwd.mkdir()
            for src in (Path(__file__).resolve().parents[2]/'cushion').glob('*.blood'):
                shutil.copyfile(src,cwd/src.name)
            path=Path(tmp)/('model.dylib' if sys.platform=='darwin' else 'model.so')
            subprocess.run([args.blood.resolve(strict=True),'build','cushion','--emit','cdylib','-o','../'+path.name],
                           cwd=cwd,check=True,stdout=sys.stderr)
        api=ct.CDLL(str(path))
        t=perf_counter()
        print(json.dumps([sample(api,*p) for p in PROFILES],allow_nan=False))
        print(f'{perf_counter()-t:.4f} s',file=sys.stderr)


if __name__=='__main__':
    main()
