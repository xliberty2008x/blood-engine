"""Compare width factors with the area-based scalar reference."""
import argparse
import ctypes as C
import json
from math import hypot, isfinite
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def profile(sample, freedom, limit):
    # Dyadic values keep the C inputs identical to the reference inputs.
    ratios = [i/128 for i in range(1, 161)]
    values = [x for r in ratios for x in (r, freedom, limit)]
    rows = (C.c_float*len(values))(*values)
    out = (C.c_float*len(ratios))(*([float('nan')]*len(ratios)))
    if sample(rows, len(rows), out, len(out)) != 1:
        raise ValueError('bulk_sample')
    errors = []
    for i, (r, width) in enumerate(zip(ratios, out)):
        # Ideal width for area conservation at fixed length is 1/r.
        extra = max(0., 1/r - 1)
        expected = 1 + freedom*extra/hypot(1., extra/(limit-1))
        if not isfinite(width) or not 1 <= width <= limit:
            raise ValueError(('width', i, width))
        if (i and width > out[i-1]) or (r >= 1 and width != 1):
            raise ValueError(('order', i, width))
        if r < 1 and r*width > 1+1e-6:
            raise ValueError(('area', i, r*width))
        errors.append(abs(width-expected))
    if max(errors) >= 1e-6:
        raise ValueError(('error', max(errors)))
    return dict(freedom=freedom, limit=limit, samples=len(ratios),
                half_width_factor=out[63], half_area_fraction=.5*out[63],
                max_error=max(errors))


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
            work = Path(tmp)/'bend'
            work.mkdir()
            for file in (Path(__file__).resolve().parents[2]/'bend').glob('*.blood'):
                shutil.copyfile(file, work/file.name)
            path = work.parent/('bulk.dylib' if sys.platform == 'darwin' else 'bulk.so')
            subprocess.run([args.blood.resolve(strict=True), 'build', 'bend', '--emit', 'cdylib',
                            '-o', '../'+path.name], cwd=work, env=dict(os.environ, BLOOD_OFFLINE='1'),
                           stdout=sys.stderr, check=True)
        sample = C.CDLL(str(path)).bulk_sample
        sample.argtypes = [C.POINTER(C.c_float), C.c_size_t]*2
        sample.restype = C.c_int32
        profiles = [(0., 1.5), (.375, 1.25), (1., 2.)]
        print(json.dumps([profile(sample, *p) for p in profiles], indent=2))


if __name__ == '__main__':
    main()
