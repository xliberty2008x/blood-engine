#!/usr/bin/env python3
"""The guard must name every kind of private or unsafe file, and leave ordinary work alone. Its hook
must not push out the hooks that a clone already has."""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

SCRIPTS = pathlib.Path(__file__).resolve().parent.parent / "scripts"
GUARD = SCRIPTS / "guard.py"
JPEG = b"\xff\xd8\xff\xe0\x00\x04ab"
PNG = b"\x89PNG\r\n\x1a\n"
# Written in halves, so the guard does not trip over its own test.
BAD = {
    "a.md": ("somebody's computer", b"see /Us" b"ers/anna/room"),
    "b.md": ("email address", b"write to anna@" b"mail.org"),
    "c.json": ("access key", b"gh" b"p_" + b"a" * 36),
    "d.sh": ("private key", b"-----BEGIN RSA PRIV" b"ATE KEY-----"),
    "e.blood": ("invisible", "run\u200b this".encode()),
    "f.py": ("private word", b"the Secret" b"House plan"),
    "g.md": ("not UTF-8", b"\xff\xfe\x00"),
    "h.csv": ("over the limit", b"1," * 600_000),
    "room.glb": ("kind of file", b"glTF"),
    "docs/clip.mp4": ("kind of file", b"\x00"),
    "bench.jpg": ("kind of file", JPEG),
    "docs/photo.jpg": ("Exif", JPEG + b"\xff\xe1\x00\x04ab\xff\xda"),
    "docs/secrethouse.png": ("private word", PNG + b"\x00\x00\x00\x01IDATx\x00\x00\x00\x00"),
    "docs/shot.png": ("tEXt", PNG + b"\x00\x00\x00\x01tEXtx\x00\x00\x00\x00"),
    "docs/fake.png": ("not a JPEG", b"GIF89a"),
}
GOOD = {
    "engine/a.blood": "/// Кадр і світло.\nnamespace engine\n".encode(),
    "README.md": b"git@github.com and noreply@anthropic.com are fine\n",
    "docs/ok.jpg": JPEG + b"\xff\xda",
    "docs/ok.png": PNG + b"\x00\x00\x00\x01IDATx\x00\x00\x00\x00",
}


def main():
    with tempfile.TemporaryDirectory() as tmp:
        root = pathlib.Path(tmp)

        def git(*args):
            who = ["-c", "user.name=t", "-c", "user.email=t@users.noreply.github.com", "-c", "core.hooksPath=/dev/null"]
            subprocess.run(["git", "-C", tmp, *who, *args], check=True, stdout=subprocess.DEVNULL)

        def guard(*args):
            run = subprocess.run([sys.executable, str(root / "scripts" / "guard.py"), *args], stdout=subprocess.PIPE, text=True)
            return run.returncode, run.stdout

        def put(files):
            for path, data in files.items():
                (root / path).parent.mkdir(parents=True, exist_ok=True)
                (root / path).write_bytes(data)

        git("init", "-q", "-b", "main")
        put({**GOOD, "private/words.txt": b"secrethouse\n", ".gitignore": b"/private/\n"})
        (root / "scripts").mkdir()
        shutil.copy(GUARD, root / "scripts" / "guard.py")
        git("add", "-A")
        git("commit", "-q", "-m", "start")
        git("tag", "base")
        assert guard() == (0, "guard: 6 files, 0 commits, 0 problems\n"), guard()

        put({path: data for path, (_, data) in BAD.items()})
        (root / "link.md").symlink_to("README.md")
        git("add", "-A")
        git("commit", "-q", "-m", "about SECRET" "HOUSE")
        want = {**{path: what for path, (what, _) in BAD.items()}, "link.md": "links"}
        for args in ((), ("base",)):
            code, out = guard(*args)
            lines = out.splitlines()
            assert code == 1, out
            assert "secrethouse" not in out.lower(), "the guard gives away what it hides"
            for path, what in want.items():
                named = path.replace("secrethouse", "***")
                assert any(line.startswith(f"{named}: ") and what in line for line in lines), (args, path, what, out)
        assert any(line.startswith("commit ") and "private word" in line for line in lines), out

        git("rm", "-q", "-r", *want)
        git("commit", "-q", "-m", "clean up")
        assert guard()[0] == 0
        assert guard("base")[0] == 1, "a deleted file is still in the history"
        assert guard("base", "base") == (0, "guard: 0 files, 0 commits, 0 problems\n")
    hooks()
    print(f"ok {len(want) + 1} kinds of problems named")


def hooks():
    env = {**os.environ, "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"}
    for own, path in ((False, ""), (True, ""), (False, "elsewhere")):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)

            def run(*args):
                return subprocess.run(args, cwd=tmp, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

            run("git", "init", "-q")
            shutil.copytree(SCRIPTS / "hooks", root / "scripts" / "hooks")
            if path:
                run("git", "config", "core.hooksPath", path)
            if own:
                mine = root / ".git" / "hooks" / "pre-commit"
                mine.parent.mkdir(exist_ok=True)
                mine.write_text("#!/bin/sh\n")
                mine.chmod(0o755)
            for _ in range(2):
                done = run(str(root / "scripts" / "hooks" / "install.sh"))
                now = run("git", "config", "core.hooksPath").stdout.strip()
                assert done.returncode == 0, done.stderr
                if own or path:
                    assert now == path and "nothing checks your commits" in done.stderr, (now, done.stderr)
                    assert not any(x in done.stderr for x in (tmp, "pre-commit", "elsewhere")), done.stderr
                else:
                    assert now == "scripts/hooks" and not done.stderr, (now, done.stderr)


if __name__ == "__main__":
    main()
