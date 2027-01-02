#!/usr/bin/env bash
set -euo pipefail
src="$(cd -- "$(dirname "$0")" && pwd -P)"
out="${1:?Потрібна нова папка}"
tree=159b05e189aaa5ba962918e2fdb4e1bec7b5d1fb
git -C "$src" cat-file -e "$tree^{tree}" || { echo "Потрібне дерево rig $tree" >&2; exit 1; }
mkdir -- "$out"
mkdir -- "$out/rig" "$out/travel"
while read -r f; do
    [[ "$f" =~ ^[a-z0-9_]+\.blood$ ]] || continue
    git -C "$src" cat-file blob "$tree:$f" > "$out/rig/$f"
done < <(git -C "$src" ls-tree --full-tree --name-only "$tree")
test -s "$out/rig/package.blood"
cp -- "$src/api/"*.blood "$out/travel/"
printf '%s\n' 'Workspace { toolchain: "0.0.23", members: ["rig","travel"] }' > "$out/workspace.blood"
