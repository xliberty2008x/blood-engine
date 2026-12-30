#!/usr/bin/env python3
"""Refuse what must never reach this public repository.

usage: scripts/guard.py              every tracked file
       scripts/guard.py BASE [HEAD]  the commits that BASE does not have: messages, authors and every
                                     version of every file, for a deleted file stays in the history

Words of your own private projects go into private/words.txt, one per line. Git ignores that folder.
Prints one line per problem. Exit code: 0 clean, 1 problems, 2 wrong call.
"""
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = {".blood", ".c", ".csv", ".gitignore", ".h", ".json", ".luau", ".md", ".metal", ".patch", ".py", ".sh", ".wgsl", ".yml"}
NAMES = {"LICENSE", "PIN", "blood-engine", "pre-push"}
IMAGE = {".jpg", ".png"}
LIMIT = 1024 * 1024
TEXT = [
    ("a path on somebody's computer", r"/Users/[A-Za-z0-9._-]+/|/home/(?!runner/)[A-Za-z0-9._-]+/|[A-Za-z]:\\Users\\"),
    ("an email address", r"(?!git@)\b[A-Za-z0-9._%+-]+@(?!(?:users\.noreply\.)?github\.com|anthropic\.com|example\.)[A-Za-z0-9-]+(?:\.[A-Za-z]{2,})+\b"),
    ("a private key", r"-----BEGIN [A-Z ]*PRIVATE KEY"),
    ("an access key", r"\bgh[pousr]_[A-Za-z0-9]{30}|\bgithub_pat_\w{30}|\bsk-[A-Za-z0-9_-]{24}|\bAKIA[0-9A-Z]{16}|\bAIza[\w-]{35}|_\|WARNING:-DO-NOT-SHARE"),
    ("invisible or direction-changing characters", "[\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff\U000e0000-\U000e007f]"),
]


def git(*args, data=None):
    return subprocess.run(["git", "-C", str(ROOT), *args], input=data, stdout=subprocess.PIPE, check=True).stdout


def tracked():
    for line in git("ls-files", "-sz").decode().split("\0")[:-1]:
        meta, path = line.split("\t", 1)
        mode, blob, _ = meta.split()
        yield mode, blob, path


def changed(commits):
    seen = set()
    for commit in commits:
        fields = git("diff-tree", "-r", "-m", "-z", "--root", "--no-commit-id", "--diff-filter=d", commit).decode().split("\0")
        for meta, path in zip(fields[::2], fields[1::2]):
            row = (meta.split()[1], meta.split()[3], path)
            if row not in seen:
                seen.add(row)
                yield row


def metadata(data):
    """Names of the metadata blocks of a JPEG or PNG. Cameras write place and time there."""
    found, at = [], 0
    if data[:2] == b"\xff\xd8":
        at = 2
        while data[at : at + 1] == b"\xff" and data[at + 1] != 0xDA:
            size = int.from_bytes(data[at + 2 : at + 4], "big")
            if data[at + 1] in (0xE1, 0xED, 0xFE):
                found.append({0xE1: "Exif or XMP", 0xED: "IPTC", 0xFE: "comment"}[data[at + 1]])
            at += 2 + size
    elif data[:8] == b"\x89PNG\r\n\x1a\n":
        at = 8
        while at + 8 <= len(data):
            size, kind = int.from_bytes(data[at : at + 4], "big"), data[at + 4 : at + 8]
            if kind in (b"tEXt", b"zTXt", b"iTXt", b"eXIf"):
                found.append(kind.decode())
            at += 12 + size
    else:
        found.append("not a JPEG or PNG inside")
    return found


def patterns(words):
    return TEXT + [("a private word", "(?i:" + re.escape(w) + ")") for w in words]


def scan(text, words, where=None):
    for what, pattern in patterns(words):
        hit = re.search(pattern, text)
        if hit:
            # The text itself is not printed: the log of a check is public too.
            yield f"{what} in {where or 'line ' + str(text.count(chr(10), 0, hit.start()) + 1)}"


def shown(path, words):
    """The path as it may stand in a public log."""
    for _, pattern in patterns(words):
        path = re.sub(pattern, "***", path)
    return path


def problems(mode, path, data, words):
    name = pathlib.PurePosixPath(path)
    suffix = name.suffix or (name.name if name.name.startswith(".") else "")
    yield from scan(path, words, "the name of the file")
    if mode in ("120000", "160000"):
        yield "links and submodules are not allowed"
        return
    if len(data) > LIMIT:
        yield f"{len(data) // 1024} KB is over the limit of {LIMIT // 1024} KB"
    if suffix in IMAGE and name.parts[0] in ("examples", "docs"):
        for kind in metadata(data):
            yield f"image metadata: {kind}"
        return
    if suffix not in SOURCE and name.name not in NAMES:
        yield "this kind of file is not allowed: only source text, and images under examples/ or docs/"
        return
    try:
        text = data.decode()
    except UnicodeDecodeError:
        yield "not UTF-8 text"
        return
    if "\0" in text:
        yield "binary data in a text file"
    yield from scan(text, words)


def main():
    if len(sys.argv) > 3 or "-h" in sys.argv or "--help" in sys.argv:
        print(__doc__, file=sys.stderr)
        return 2
    own = ROOT / "private" / "words.txt"
    words = [w.strip() for w in own.read_text().splitlines() if w.strip()] if own.exists() else []
    found = []
    commits = []
    if len(sys.argv) > 1:
        head = sys.argv[2] if len(sys.argv) == 3 else "HEAD"
        commits = git("rev-list", f"{sys.argv[1]}..{head}").decode().split()
        for commit in commits:
            text = git("log", "-1", "--format=%an %ae %cn %ce%n%B", commit).decode()
            found += [f"commit {commit[:9]}: {p}" for p in scan(text, words)]
    rows = list(changed(commits) if len(sys.argv) > 1 else tracked())
    for mode, blob, path in rows:
        data = b"" if mode == "160000" else git("cat-file", "blob", blob)
        found += [f"{shown(path, words)}: {p}" for p in problems(mode, path, data, words)]
    for line in found:
        print(line)
    note = "" if words else ", no private/words.txt"
    print(f"guard: {len(rows)} files, {len(commits)} commits, {len(found)} problems{note}")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
