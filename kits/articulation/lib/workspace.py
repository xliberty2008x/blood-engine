"""Stage exactly the requested Blood packages without changing a checkout or using a network."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

REPO = Path(subprocess.check_output(['git', 'rev-parse', '--show-toplevel'], text=True).strip())


def git(*args, required=True):
    p = subprocess.run(['git', '-C', REPO, *args], stdout=subprocess.PIPE,
                       stderr=None if required else subprocess.DEVNULL, check=required)
    return p.stdout


def stage(out, packages):
    """packages maps a Blood namespace to a local directory or [commit, tree, directory]."""
    out = Path(out)
    out.mkdir(parents=True, exist_ok=False)
    for name, ref in packages.items():
        if not re.fullmatch('[a-z][a-z0-9_]*', name):
            raise ValueError(name)
        dst = out / name
        dst.mkdir()
        if isinstance(ref, str):
            directory = (REPO / ref).resolve()
            directory.relative_to(REPO)
            for file in directory.glob('*.blood'):
                (dst / file.name).write_bytes(file.read_bytes())
        else:
            commit, tree, folder = ref
            if not all(re.fullmatch('[0-9a-f]{40}', x) for x in [commit, tree]):
                raise ValueError(name)
            if not re.fullmatch(r'[a-z][a-z0-9_/]*', folder):
                raise ValueError(folder)
            for revision in ('HEAD', commit):
                source = revision + ':' + folder
                if git('rev-parse', '--verify', source, required=False).decode().strip() == tree:
                    break
            else:
                raise ValueError(f'{name}: fetch {commit} or use the pinned integrated checkout')
            for file in git('ls-tree', '--name-only', tree).decode().splitlines():
                if re.fullmatch(r'[A-Za-z0-9_]+\.blood', file):
                    (dst / file).write_bytes(git('show', tree + ':' + file))
        if not (dst / 'package.blood').is_file():
            raise ValueError(f'missing package.blood in {name}')
    (out / 'workspace.blood').write_text('Workspace { toolchain: "0.0.23", members: ' +
                                        json.dumps(list(packages)) + ' }\n')


def blood():
    if os.environ.get('BLOOD'):
        return str(Path(os.environ['BLOOD']).resolve())
    cmd = 'set -e; source scripts/env.sh; engine_toolchain >&2; printf "%s" "$BLOOD"'
    return subprocess.check_output(['bash', '-c', cmd], cwd=REPO, text=True)


def verify(packages, name):
    tool = blood()
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / 'author'
        stage(out, packages)
        for op in ['check', 'test']:
            subprocess.run([tool, op, name], cwd=out, check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('packages', type=Path, nargs='?', default=Path(__file__).with_name('packages.json'))
    parser.add_argument('--out', type=Path, help='stage the workspace here without compiling')
    opts = parser.parse_args()
    requested = json.loads(opts.packages.read_text())
    if opts.out:
        stage(opts.out, requested)
    else:
        verify(requested, list(requested)[-1])
