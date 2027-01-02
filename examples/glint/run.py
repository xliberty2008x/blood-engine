"""Independent, synthetic sections through a moving aperture, using only the optics package."""
from array import array
import argparse
import ctypes as ct
from hashlib import sha256
import json
import math
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import perf_counter

ROOT = Path(__file__).resolve().parents[2]
# Angular panel coordinates, lengths in units of one half-opening.
PROFILES = [
    ("round", .55, .42, .10, .0),
    ("lean", .35, .26, -.08, .19),
    ("high", .67, .49, .01, -.08),
]


def batch(fn, numbers, width, count):
    if len(numbers) % width:
        raise ValueError("Incomplete sample")
    n = len(numbers)//width
    values = (ct.c_float * len(numbers)).from_buffer(numbers)
    out = (ct.c_float * (count*n))()
    fn.argtypes = [ct.POINTER(ct.c_float), ct.c_size_t]*2
    fn.restype = ct.c_int32
    code = fn(values, len(values), out, len(out))
    if code != 1:
        raise ValueError(f"{fn.__name__}: {code}")
    return out


def sample(lib, name, height, radius, rise, tilt):
    columns = array('f')
    xaxis = [i/96-1 for i in range(193)]
    for x in xaxis:
        w = math.sqrt(1-x*x)
        rail = tilt*x
        columns.extend(((1+x)/.65, rail-.8*w*height, rail+w*height, rail, radius, rise))
    edges = batch(lib.glint_corner, columns, 6, 2)
    for j, x in enumerate(xaxis):
        lo, hi = edges[2*j:2*j+2]
        if lo > hi or lo > tilt*x+1.e-6 or hi < tilt*x-1.e-6:
            raise ValueError("Broken contact rail")
    totals = []
    diagram = bytearray()
    for closure in (0.,.35,.67,.9,1.):
        rows = array('f')
        for k in range(81):
            y = (40-k)/52
            for j, x in enumerate(xaxis):
                lower, upper = edges[2*j:2*j+2]
                low = lower*(1-closure)+tilt*x*closure
                high = upper*(1-closure)+tilt*x*closure
                below, above = (y-low, high-y) if low < y < high else (0.,0.)
                # Reflection from a convex probe. The direction normal to the
                # aperture is Q.z=1. The vertical ray component is .32+t.
                rows.extend((1.6*x+.21,1.6*y-.32,.29,.21,.09,.11,below,above,.32,1.,0.,.32,1.))
        light = batch(lib.glint_scan, rows, 13, 1)
        if any(not (0 <= v <= 1) for v in light):
            raise ValueError("Invalid light fraction")
        totals.append(round(sum(light),5))
        diagram.extend(round(255*v) for v in light)
    if totals[0] <= 0 or totals[-1] or any(a<b for a,b in zip(totals,totals[1:])):
        raise ValueError("A closing aperture must not reveal more of the panel")
    return dict(profile=name, sums=totals, sha256=sha256(diagram).hexdigest()), diagram


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    entry = cli.add_mutually_exclusive_group()
    entry.add_argument("--blood", type=Path, help="Compiler instead of scripts/setup.sh")
    entry.add_argument("--lib", type=Path, help="Check the same API in a consumer library")
    cli.add_argument("--out",type=Path,help="Optional new PGM file with three columns and five rows")
    args = cli.parse_args()
    with TemporaryDirectory() as tmp:
        if args.lib:
            path = args.lib.resolve(strict=True)
        else:
            src = Path(tmp)/"optics"
            src.mkdir()
            for file in (ROOT/'optics').glob('*.blood'):
                shutil.copyfile(file,src/file.name)
            path = Path(tmp)/('glint.dylib' if sys.platform=='darwin' else 'glint.so')
            flags = ['build','optics','--emit','cdylib','-o','../'+path.name]
            if args.blood:
                cmd = [args.blood.resolve(strict=True),*flags]
            else:
                script = 'source "$1/scripts/env.sh"; engine_toolchain; cd "$2"; shift 2; exec "$BLOOD" "$@"'
                cmd = ['bash','-ec',script,'compile',ROOT,src,*flags]
            subprocess.run(cmd,cwd=src,check=True,stdout=sys.stderr)
        api = ct.CDLL(str(path))
        start = perf_counter()
        result = [sample(api,*p) for p in PROFILES]
        elapsed = perf_counter()-start
        if args.out:
            with args.out.open('xb') as f:
                f.write(b'P5\n579 405\n255\n')
                for line in range(405):
                    for _,image in result:
                        f.write(image[193*line:193*(line+1)])
        print(json.dumps([record for record,_ in result]))
        print(f"{elapsed:.3f} s",file=sys.stderr)


if __name__ == '__main__':
    main()
