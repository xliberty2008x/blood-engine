#!/usr/bin/env python3
"""The packages of this repository are copied into a folder of Bloodshot. Nothing that Git ignores may
get there, and nothing that somebody else left there may be lost."""
import fcntl
import importlib.util
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
from unittest import mock

PACKAGES = pathlib.Path(__file__).resolve().parent.parent / "scripts" / "packages.py"
ENGINE = {"engine/package.blood": "engine", "engine/a.blood": "one", "engine/assemble.luau": "print(1)"}
RIG = {"rig/package.blood": "rig", "rig/deep/one more.blood": "two"}


def main():
    # A test may itself run inside a hook, which points Git at another repository.
    for name in [n for n in os.environ if n.startswith("GIT_")]:
        del os.environ[name]
    with tempfile.TemporaryDirectory() as tmp:
        repo, shot = pathlib.Path(tmp, "repo"), pathlib.Path(tmp, "shot")
        home = shot / "blood-engine"
        # Bloodshot may have packages with the same names: they are its own.
        theirs = {"workspace.blood": "members", "engine/package.blood": "theirs", "tools/a.blood": "theirs"}

        def put(root, files):
            for name, text in files.items():
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_text(text)

        def tree(root):
            return {p.relative_to(root).as_posix(): p.read_text() for p in root.rglob("*") if p.is_file()}

        command = [sys.executable, PACKAGES, repo, shot]

        def run():
            done = subprocess.run(command, stderr=subprocess.PIPE, text=True)
            assert tmp not in done.stderr, done.stderr
            return done

        def copied(files):
            done = run()
            assert done.returncode == 0, done.stderr
            have = tree(home)
            assert "print(1)" in have.pop("engine/assemble_text.blood")
            assert have == files, have
            assert {n: t for n, t in tree(shot).items() if n in theirs} == theirs

        def refused(why):
            before = tree(shot)
            done = run()
            assert done.returncode == 1 and why in done.stderr, (why, done)
            assert tree(shot) == before, why

        subprocess.run(["git", "init", "-q", repo], check=True)
        subprocess.run(["git", "-C", repo, "config", "core.ignorecase", "true"], check=True)
        put(shot, theirs)
        refused("no folder here holds a package.blood")
        put(repo, {**ENGINE, ".gitignore": "/private/\n", "notes/a.md": "", "private/package.blood": "", "private/plan_tests.blood": ""})
        copied(ENGINE)
        # On a Mac this is the same folder, for Git at least.
        (repo / "private").rename(repo / "Private")
        copied(ENGINE)

        put(repo, RIG)
        # Git still lists what was added to it once and then deleted.
        subprocess.run(["git", "-C", repo, "add", "rig"], check=True)
        untouched = (home / "engine/a.blood").stat().st_mtime_ns
        copied({**ENGINE, **RIG})
        assert (home / "engine/a.blood").stat().st_mtime_ns == untouched
        put(repo, {"engine/a.blood": "changed"})
        (repo / "engine/b.blood").write_text("new")
        shutil.rmtree(repo / "rig/deep")
        copied({**ENGINE, "engine/a.blood": "changed", "engine/b.blood": "new", "rig/package.blood": "rig"})
        # Finder drops this file into every folder that somebody looks into.
        put(home, {"rig/.DS_Store": ""})
        shutil.rmtree(repo / "rig")
        (repo / "engine/b.blood").unlink()
        put(repo, ENGINE)
        copied(ENGINE)
        assert not (home / "rig").exists()
        # A former version left such a folder behind.
        put(home, {"rig/deep/.DS_Store": ""})
        copied(ENGINE)
        assert not (home / "rig").exists()

        # A file becomes a folder of the same name, and a file again.
        put(repo, {"engine/kit": "file"})
        subprocess.run(["git", "-C", repo, "add", "engine/kit"], check=True)
        copied({**ENGINE, "engine/kit": "file"})
        (repo / "engine/kit").unlink()
        put(repo, {"engine/kit/a.blood": "in it"})
        copied({**ENGINE, "engine/kit/a.blood": "in it"})
        shutil.rmtree(repo / "engine/kit")
        put(repo, {"engine/kit": "file"})
        copied({**ENGINE, "engine/kit": "file"})
        (repo / "engine/kit").unlink()
        # The compiler names the byte that is wrong, so the copy goes through.
        (repo / "engine/assemble.luau").write_bytes(b"\xff")
        assert run().returncode == 0
        put(repo, ENGINE)
        copied(ENGINE)

        # Of two at once the second waits. Neither sees a half of the other's work.
        put(repo, {"engine/a.blood": "two at once"})
        before, lock = tree(shot), os.open(shot, os.O_RDONLY)
        fcntl.flock(lock, fcntl.LOCK_EX)
        second = subprocess.Popen(command)
        try:
            second.wait(1)
        except subprocess.TimeoutExpired:
            pass
        assert second.returncode is None and tree(shot) == before
        os.close(lock)
        assert second.wait() == 0
        copied({**ENGINE, "engine/a.blood": "two at once"})
        put(repo, ENGINE)
        copied(ENGINE)

        # Work that was done in the copy by mistake, a package from elsewhere, a lost and a broken record.
        put(home, {"engine/a.blood": "by hand"})
        put(repo, {"engine/a.blood": "newer"})
        refused("engine/a.blood")
        put(home, {"engine/a.blood": "one"})
        put(home, {"other/package.blood": "theirs"})
        refused("other/package.blood")
        shutil.rmtree(home / "other")
        (shot / ".blood-engine.json").rename(shot / "aside")
        refused("engine/a.blood")
        for spoiled in ("{", "[]", "null", '{"engine/a.blood": null}', '{"engine/a.blood": 1}'):
            put(shot, {".blood-engine.json": spoiled})
            refused("engine/a.blood")
        (shot / "aside").rename(shot / ".blood-engine.json")
        put(repo, ENGINE)
        copied(ENGINE)

        for name in ("src ", "My-Rig"):
            put(repo, {f"{name}/package.blood": "odd"})
            refused("a-z, 0-9 and _")
            shutil.rmtree(repo / name)
        # A package of kits/ lands beside the others, and its name is free there or nothing is copied.
        put(repo, {"kits/README.md": "", "kits/rig/package.blood": "rig", "kits/rig/deep/a.blood": "two"})
        copied({**ENGINE, "rig/package.blood": "rig", "rig/deep/a.blood": "two"})
        put(repo, {"rig/package.blood": "other"})
        refused("rig is both in the root and in kits/")
        shutil.rmtree(repo / "rig")
        shutil.rmtree(repo / "kits")
        copied(ENGINE)
        (repo / "engine/link.blood").symlink_to(repo / "notes/a.md")
        refused("engine/link.blood is a link")
        (repo / "engine/link.blood").unlink()

        # Cut short after any step, the next run finishes the work.
        spec = importlib.util.spec_from_file_location("packages", PACKAGES)
        packages = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(packages)
        replace = os.replace
        for steps in range(8):
            put(repo, {**RIG, "engine/a.blood": f"cut after {steps}"})
            left = iter(range(steps))

            def tired(*args):
                if next(left, None) is None:
                    raise InterruptedError
                replace(*args)
            with mock.patch("os.replace", tired):
                try:
                    packages.copy(repo, shot)
                except InterruptedError:
                    pass
            copied({**ENGINE, **RIG, "engine/a.blood": f"cut after {steps}"})
            shutil.rmtree(repo / "rig")
            put(repo, ENGINE)
            copied(ENGINE)
    print("ok only our own copies change, and nothing that Git ignores is copied")


if __name__ == "__main__":
    main()
