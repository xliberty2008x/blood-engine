"""Зібрати три пакети Blood і вивести набір синтетичних 3D-зразків."""
import argparse
from contextlib import ExitStack
import os
from pathlib import Path
import shutil
import subprocess as sp
import sys
import tempfile
from time import perf_counter

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
PACKAGES = ("face", "groom", "fibre")


def prepare(dst):
    shutil.copytree(HERE / "animal", dst / "animal")
    for name in PACKAGES:
        shutil.copytree(ROOT / name, dst / name, ignore=shutil.ignore_patterns(".*"))
    (dst / "workspace.blood").write_text(
        'Workspace { members: ["face", "groom", "fibre", "animal"] }\n', encoding="utf-8")


def build(dst, compiler):
    lib = dst / ("animal.dylib" if sys.platform == "darwin" else "animal.so")
    cmd = ["build", "animal", "--emit", "cdylib", "-o", "./" + lib.name]
    if compiler:
        cmd = [str(Path(shutil.which(compiler) or compiler).resolve()), *cmd]
    else:
        cmd = ["bash", "-ec", 'source "$1/scripts/env.sh"\nengine_toolchain\n'
               'cd "$2"\nshift 2\nexec "$BLOOD" "$@"', "build", ROOT, dst, *cmd]
    sp.run(cmd, cwd=dst, stdout=sys.stderr, check=True)
    return lib


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--config", type=Path, default=HERE / "profiles.json")
    cli.add_argument("--blood", help="Власний компілятор замість збірки scripts/setup.sh")
    cli.add_argument("--test", action="store_true", help="Виконати тести на вбудованих профілях")
    cli.add_argument("--out", type=Path, help="Нова тека для OBJ та MTL")
    cli.add_argument("--lib-out", type=Path, help="Зберегти бібліотеку для повторних викликів")
    args = cli.parse_args()
    if not (args.out or args.test or args.lib_out):
        cli.error("Вкажіть --out, --test або --lib-out")
    for path in (args.out, args.lib_out):
        if path and not path.parent.is_dir():
            cli.error(f"Батьківська тека відсутня — {path.parent}")
        if path and os.path.lexists(path):
            cli.error(f"Шлях уже існує — {path}")
    if args.out and args.lib_out and args.out.resolve() == args.lib_out.resolve():
        cli.error("Для бібліотеки та результатів потрібні різні шляхи")
    try:
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch).resolve()
            start = perf_counter()
            prepare(folder)
            lib = build(folder, args.blood)
            print(f"Збірка бібліотеки — {perf_counter()-start:.3f} с", file=sys.stderr)
            if args.test:
                sp.run([sys.executable, "-B", HERE / "test.py", "--lib", lib],
                       check=True, stdout=sys.stderr)
            with ExitStack() as cleanup:
                if args.lib_out:
                    with lib.open("rb") as src, args.lib_out.open("xb") as dest:
                        cleanup.callback(args.lib_out.unlink, missing_ok=True)
                        shutil.copyfileobj(src, dest)
                if args.out:
                    start = perf_counter()
                    sp.run([sys.executable, "-B", HERE / "export.py", "--lib", lib,
                            "--config", args.config, "--out", args.out], check=True)
                    print(f"Експорт усіх профілів — {perf_counter()-start:.3f} с", file=sys.stderr)
                cleanup.pop_all()
    except (sp.CalledProcessError, OSError) as exc:
        cli.error(str(exc))


if __name__ == "__main__":
    main()
