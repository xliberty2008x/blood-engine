#!/usr/bin/env bash
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd -P)"
out="${1:?Вкажи нову теку}"
warp=dea7cd736284cfd2dd1ab1262f3d7c3cbfa01311
git -C "$src" cat-file -e "$warp^{tree}" || { echo "Потрібне дерево warp за README" >&2; exit 1; }
mkdir -- "$out"
mkdir -- "$out/warp" "$out/tether"
for file in package apply field precision tests; do
    git -C "$src" cat-file blob "$warp:$file.blood" > "$out/warp/$file.blood"
done
cp -- "$src/api/"*.blood "$out/tether/"
printf '%s\n' 'Workspace { toolchain: "0.0.23", members: ["warp","tether"] }' > "$out/workspace.blood"
