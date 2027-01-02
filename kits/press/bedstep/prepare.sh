#!/usr/bin/env bash
# Один пакет від #147, лише за локально доступним деревом Git.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd -P)"
tree=37ce8374ba4c6df0a9f460c32624c532e76c38c1
out="${1:?Дай нову теку для перевірки}"
git -C "$src" cat-file -e "$tree^{tree}" || { echo "Потрібен sand з #147" >&2; exit 1; }
mkdir -- "$out"
mkdir -- "$out/sand" "$out/bedstep"
for name in package surface tests; do
    git -C "$src" cat-file blob "$tree:$name.blood" > "$out/sand/$name.blood"
done
cp -- "$src/api/"*.blood "$out/bedstep/"
printf '%s\n' 'Workspace { toolchain: "0.0.23", members: ["sand","bedstep"] }' > "$out/workspace.blood"
