#!/usr/bin/env python3
"""Copy the Blood packages of this repository into Bloodshot's workspace, where a package may be
neither a link nor outside the workspace: scripts/packages.py REPOSITORY WORKSPACE

A package is a folder that holds a package.blood, in the root of the repository or in kits/. Both
kinds land side by side, so a name may be used once. The copies get a folder of their own there, blood-engine, and nothing beside it is ever touched. Only what Git would
take is copied, so nothing of private/ reaches a build or a log. What was written is remembered by
its hash. Whatever else turns up in that folder is somebody's work: it is named, nothing is changed,
and the build stops.
"""
import fcntl
import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys

FOLDER = "blood-engine"
KITS = "kits/"
RECORD = ".blood-engine.json"
# Blood has no way to embed a file, so the Studio script becomes a constant.
SCRIPT, CONSTANT = "engine/assemble.luau", "engine/assemble_text.blood"
WRAP = b'namespace engine\n\n/// Generated from assemble.luau by scripts/packages.py.\npub const ASSEMBLE: str = r##"%s"##\n'


class Stop(Exception):
    """Something that the caller has to put right. The message never holds a path of this computer."""


def digest(data):
    return hashlib.sha256(data).hexdigest()


def sources(repo):
    """Every file of every package, by its path in the folder of the copies."""
    git = subprocess.run(["git", "-C", repo, "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if git.returncode:
        raise Stop("Git cannot list the files of this repository: it has to be a clone")
    # A file that Git knows may be gone by now, or be a folder.
    listed = {n for n in os.fsdecode(git.stdout).split("\0") if n}
    names = sorted(n for n in listed if (repo / n).is_symlink() or (repo / n).is_file())
    places = {n: n.removeprefix(KITS) for n in names}
    packages = {p.split("/")[0] for p in places.values() if re.fullmatch(r"[^/]+/package\.blood", p)}
    if not packages:
        raise Stop("no folder here holds a package.blood that Git knows")
    for name in sorted(packages):
        if not re.fullmatch("[a-z][a-z0-9_]*", name):
            raise Stop(f"{name!r}: name a package folder with a-z, 0-9 and _")
        if all(any(n.startswith(f"{root}{name}/") for n in names) for root in ("", KITS)):
            raise Stop(f"{name} is both in the root and in {KITS}: give one of them another name")
    files = {}
    for name in names:
        if places[name].split("/")[0] in packages:
            if (repo / name).is_symlink():
                raise Stop(f"{name} is a link: a package holds files only")
            files[places[name]] = (repo / name).read_bytes()
    if SCRIPT in files:
        files[CONSTANT] = WRAP % files[SCRIPT]
    return files


def remembered(record):
    """The hashes that every written file may have. A record that is lost or spoiled knows nothing."""
    try:
        return {name: list(hashes) for name, hashes in json.loads(record.read_bytes()).items()}
    except (FileNotFoundError, ValueError, AttributeError, TypeError):
        return {}


def copy(repo, root):
    files = sources(repo)
    home, record = root / FOLDER, root / RECORD
    known = remembered(record)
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

    for name in have.keys() - files.keys():
        (home / name).unlink()
    # Every folder left is a package to the compiler, and Finder drops a file of its own into some.
    for folder in sorted((p for p in home.rglob("*") if p.is_dir()), reverse=True):
        rest = list(folder.iterdir())
        if all(p.name == ".DS_Store" for p in rest):
            for path in rest:
                path.unlink()
            folder.rmdir()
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
    for name, data in files.items():
        if have.get(name) not in new[name]:
            (home / name).parent.mkdir(parents=True, exist_ok=True)
            write(home / name, data)
    write(record, json.dumps(new).encode())


if __name__ == "__main__":
    repository, workspace = map(pathlib.Path, sys.argv[1:3])
    try:
        # A build and the tests may start together. The lock lasts until this program ends.
        fcntl.flock(os.open(workspace, os.O_RDONLY), fcntl.LOCK_EX)
        copy(repository, workspace)
    except Stop as why:
        sys.exit(f"packages: {why}")
    except OSError as error:
        sys.exit(f"packages: {os.path.basename(error.filename or '')}: {error.strerror}")
