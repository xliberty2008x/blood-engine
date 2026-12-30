#!/usr/bin/env python3
"""Copy the Blood packages of this repository into Bloodshot's workspace, where a package may be
neither a link nor outside the workspace: scripts/packages.py REPOSITORY WORKSPACE

A package is a folder in the root of the repository that holds a package.blood. The copies get a
folder of their own there, blood-engine, and nothing beside it is ever touched. Only what Git would
take is copied, so nothing of private/ reaches a build or a log. What was written is remembered by
its hash. Whatever else turns up in that folder is somebody's work: it is named, nothing is changed,
and the build stops.
"""
import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys

FOLDER = "blood-engine"
RECORD = ".blood-engine.json"
# Blood has no way to embed a file, so the Studio script becomes a constant.
SCRIPT, CONSTANT = "engine/assemble.luau", "engine/assemble_text.blood"
WRAP = 'namespace engine\n\n/// Generated from assemble.luau by scripts/packages.py.\npub const ASSEMBLE: str = r##"%s"##\n'


class Stop(Exception):
    """Something that the caller has to put right. The message never holds a path of this computer."""


def digest(data):
    return hashlib.sha256(data).hexdigest()


def sources(repo):
    """Every file of every package, by its path from the root of the repository."""
    git = subprocess.run(["git", "-C", repo, "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if git.returncode:
        raise Stop("Git cannot list the files of this repository: it has to be a clone")
    # A file that was deleted and not committed yet is still listed.
    names = sorted({n for n in os.fsdecode(git.stdout).split("\0") if n and os.path.lexists(repo / n)})
    packages = {n.split("/")[0] for n in names if re.fullmatch(r"[^/]+/package\.blood", n)}
    if not packages:
        raise Stop("no folder here holds a package.blood that Git knows")
    for name in sorted(packages):
        if not re.fullmatch("[a-z][a-z0-9_]*", name):
            raise Stop(f"{name!r}: name a package folder with a-z, 0-9 and _")
    files = {}
    for name in names:
        if name.split("/")[0] in packages:
            if (repo / name).is_symlink():
                raise Stop(f"{name} is a link: a package holds files only")
            files[name] = (repo / name).read_bytes()
    if SCRIPT in files:
        files[CONSTANT] = (WRAP % files[SCRIPT].decode()).encode()
    return files


def copy(repo, root):
    files = sources(repo)
    home, record = root / FOLDER, root / RECORD
    known = json.loads(record.read_text()) if record.exists() else {}
    have, strange = {}, []
    for path in sorted(home.rglob("*")):
        if path.name == ".DS_Store" or path.is_dir() and not path.is_symlink():
            continue
        name = path.relative_to(home).as_posix()
        have[name] = "a link" if path.is_symlink() else digest(path.read_bytes())
        if have[name] not in known.get(name, []):
            strange.append(name)
    if strange:
        raise Stop(f"Bloodshot's folder {FOLDER} is only for copies, and these were changed or added there: "
                   + ", ".join(strange[:8]) + (f" and {len(strange) - 8} more" if len(strange) > 8 else "")
                   + ". Move them into this repository, then delete that folder")

    new = {name: [digest(data)] for name, data in files.items()}
    if new == known and have.keys() == files.keys():
        return

    def write(path, data):
        spare = root / (RECORD + ".part")
        spare.write_bytes(data)
        os.replace(spare, path)

    # Old and new both count until the end, so a run cut short leaves nothing that the next one refuses.
    both = {name: known.get(name, []) + new.get(name, []) for name in {*known, *new}}
    write(record, json.dumps(both).encode())
    for name in have.keys() - files.keys():
        (home / name).unlink()
        for folder in list(pathlib.Path(name).parents)[:-1]:
            if not any((home / folder).iterdir()):
                (home / folder).rmdir()
    for name, data in files.items():
        if have.get(name) not in new[name]:
            (home / name).parent.mkdir(parents=True, exist_ok=True)
            write(home / name, data)
    write(record, json.dumps(new).encode())


if __name__ == "__main__":
    try:
        copy(*map(pathlib.Path, sys.argv[1:3]))
    except Stop as why:
        sys.exit(f"packages: {why}")
    except OSError as error:
        sys.exit(f"packages: {error.strerror}")
