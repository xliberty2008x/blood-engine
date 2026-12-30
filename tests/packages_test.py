#!/usr/bin/env python3
"""The build copies the packages of this repository into Bloodshot's folder. It must take away its own
copies only: whatever else lies there may be somebody's work."""
import pathlib
import shutil
import subprocess
import tempfile

SCRIPTS = pathlib.Path(__file__).resolve().parent.parent / "scripts"
MEMBERS = ["pkg/abi", "src", "tools"]


def package(folder, text="own"):
    folder.mkdir(parents=True)
    (folder / "package.blood").write_text(f"Package {{ name: {folder.name} }}\n")
    (folder / "code.blood").write_text(text)


def main():
    with tempfile.TemporaryDirectory() as tmp:
        repo = pathlib.Path(tmp)
        shot = repo / ".work" / "bloodshot"
        package(repo / "engine")
        package(shot / "tools", "Bloodshot's")
        package(shot / "engine", "an older copy")
        workspace = shot / "workspace.blood"
        rows = "".join(f'        "{m}",\n' for m in MEMBERS)
        workspace.write_text(f"Workspace {{\n    members: [\n{rows}    ]\n}}\n")
        (repo / "scripts").mkdir()
        for name in ("env.sh", "packages.sh"):
            shutil.copy(SCRIPTS / name, repo / "scripts")

        def run():
            return subprocess.run([repo / "scripts" / "packages.sh"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

        def holds(*own):
            done = run()
            assert done.returncode == 0, done.stderr
            assert workspace.read_text().split("members: [\n")[1] == "".join(
                f'        "{m}",\n' for m in [*MEMBERS, *own]) + "    ]\n}\n", workspace.read_text()
            for name in own:
                assert (shot / name / "code.blood").read_text() == "own", name

        holds("engine")
        package(repo / "private", "a private scene")
        holds("engine")
        assert not (shot / "private").exists(), "a private folder was copied"
        package(repo / "rig")
        holds("engine", "rig")
        shutil.rmtree(repo / "rig")
        package(shot / "draft", "somebody's work")
        holds("engine")
        assert not (shot / "rig").exists(), "a copy stays although its package has gone"

        for taken, text in (("tools", "Bloodshot's"), ("draft", "somebody's work")):
            package(repo / taken)
            before = workspace.read_text()
            done = run()
            assert done.returncode == 2 and "another name" in done.stderr, (taken, done)
            assert (shot / taken / "code.blood").read_text() == text, taken
            assert workspace.read_text() == before
            shutil.rmtree(repo / taken)
        holds("engine")
    print("ok copies come and go, the rest stays")


if __name__ == "__main__":
    main()
