"""Compare a wet surface and a diffuse fibre under the same spherical source."""
import argparse
import ctypes as C
import json
from math import cos, isfinite, pi
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def check(api, radius, distance, spread):
    sample = api.skylobe_sample
    block = [C.POINTER(C.c_float), C.c_size_t]
    sample.argtypes = block + block
    sample.restype = C.c_int32

    def turn(scale, blur):
        # View and source are coaxial. The reflected ray rotates twice as fast.
        angle = [i*pi/240 for i in range(121)]
        s = radius*scale/(distance*scale)
        rows = [(s, cos(t), cos(2*t), blur) for t in angle]
        data = (C.c_float*(4*len(rows)))(*(x for row in rows for x in row))
        output = (C.c_float*(2*len(rows)))()
        if sample(data, len(data), output, len(output)) != 1:
            raise ValueError("Invalid sample")
        if not all(isfinite(x) and 0 <= x <= 1 for x in output):
            raise ValueError("Invalid response")
        return output[::2], output[1::2]

    diffuse, wet = turn(1, spread)
    other, sharp = turn(100, 0)
    if diffuse != other or (diffuse, wet) != turn(100, spread):
        raise ValueError("Unexpected dependence on units or material")
    if not 0 < diffuse[-1] < diffuse[0] or abs(diffuse[0]-(radius/distance)**2) > 1.e-6:
        raise ValueError("Incorrect projected area")
    if not (sharp[0] == 1 and sharp[-1] == 0):
        raise ValueError("Missing reflected source")
    if not sum(x > 0 for x in wet) > sum(x > 0 for x in sharp):
        raise ValueError("No soft edge")
    return dict(ratio=radius/distance, spread=spread, samples=len(wet),
                normal=diffuse[0], grazing=diffuse[-1], peak=wet[0],
                last_lit=max(i for i, x in enumerate(wet) if x > 0))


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
            base = Path(__file__).resolve().parents[2]/'skylobe'
            work = Path(tmp)/'skylobe'
            work.mkdir()
            for file in base.glob('*.blood'):
                shutil.copyfile(file, work/file.name)
            path = work.parent/('skylobe.dylib' if sys.platform=='darwin' else 'skylobe.so')
            subprocess.run([args.blood.resolve(strict=True), 'build', 'skylobe', '--emit', 'cdylib',
                            '-o', '../'+path.name], cwd=work, stdout=sys.stderr, check=True)
        api = C.CDLL(str(path))
        profiles = [(.05,.4,.22), (.12,.24,.1), (.2,.25,.32)]
        print(json.dumps([check(api,*profile) for profile in profiles], allow_nan=False))


if __name__ == '__main__':
    main()
