#!/usr/bin/env bash
# Тільки вказані дерева. Копії не змінюють початкові пакети.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd -P)"
out="${1:?Вкажи нову теку для перевірки}"
mkdir -- "$out"
pin() {
    local key="$1" tree="$2" f
    git -C "$src" cat-file -e "$tree^{tree}" || { echo "Немає дерева $tree з README" >&2; exit 1; }
    mkdir -- "$out/$key"
    while read -r f; do
        [[ "$f" =~ ^[a-z0-9_]+\.blood$ ]] || continue
        git -C "$src" cat-file blob "$tree:$f" > "$out/$key/$f"
    done < <(git -C "$src" ls-tree --full-tree --name-only "$tree")
    test -s "$out/$key/package.blood"
}
pin rig 159b05e189aaa5ba962918e2fdb4e1bec7b5d1fb
pin clearance e20ec7e656528ba8dea4ceac2407faaeb057d677
pin travel 3d0f3b689f594fb9f4b4672620c916cfddfff3e0
pin conform 808ad65f2d6c365d0cfa8e1e08ecec444cf81489
pin footing c0bfc0db2e84bbf7aec81d34b576c59aed04263f
pin meshframe 4ace2d409045f4174b949c3ae0ae9862818dcf60
mkdir -- "$out/fitmesh"
cp -- "$src/api/"*.blood "$out/fitmesh/"
printf '%s\n' 'Workspace { toolchain: "0.0.23", members: ["rig","clearance","travel","conform","footing","meshframe","fitmesh"] }' > "$out/workspace.blood"
