"""Зібрати пакет Blood та експортувати анімовані очі за описом."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess as sp
import sys
import tempfile
from time import perf_counter

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--config", type=Path, default=HERE / "profiles.json")
    cli.add_argument("--blood", help="Шлях до компілятора замість scripts/setup.sh")
    cli.add_argument("--out", type=Path, help="Нова тека для файлів GLB")
    cli.add_argument("--test", action="store_true", help="Додатково прогнати вбудовані контрольні профілі")
    args = cli.parse_args()
    if not args.test and not args.out:
        cli.error("Вкажіть --out або --test")
    if args.out and (os.path.lexists(args.out) or not args.out.parent.is_dir()):
        cli.error("Оберіть нову назву теки у наявному каталозі")
    try:
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch).resolve()
            src = folder / "blink"
            start = perf_counter()
            src.mkdir()
            for f in (ROOT / "blink").glob("*.blood"):
                shutil.copyfile(f, src / f.name)
            lib = folder / ("blink.dylib" if sys.platform == "darwin" else "blink.so")
            cmd = ["build", "blink", "--emit", "cdylib", "-o", "../" + lib.name]
            if args.blood:
                cmd = [Path(shutil.which(args.blood) or args.blood).resolve(), *cmd]
            else:
                env = ('source "$1/scripts/env.sh"\nengine_toolchain\n'
                       'cd "$2"\nshift 2\nexec "$BLOOD" "$@"')
                cmd = ["bash", "-ec", env, "build", ROOT, src, *cmd]
            sp.run(cmd, cwd=src, check=True, stdout=sys.stderr)
            print(f"Збірка — {perf_counter()-start:.3f} с", file=sys.stderr)
            if args.test:
                sp.run([sys.executable, "-B", HERE / "test.py", "--lib", lib],
                       stdout=sys.stderr, check=True)
            if args.out:
                start = perf_counter()
                sp.run([sys.executable, "-B", HERE / "export.py", "--lib", lib,
                        "--config", args.config, "--out", args.out], check=True)
                print(f"Експорт — {perf_counter()-start:.3f} с", file=sys.stderr)
    except (OSError, sp.CalledProcessError) as exc:
        cli.error(str(exc))


if __name__ == "__main__":
    main()
