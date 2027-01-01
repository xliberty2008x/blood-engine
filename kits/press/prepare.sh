#!/usr/bin/env bash
# Тільки наявні об’єкти Git, без мережі та без запуску сторонніх скриптів.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd -P)"
out="${1:?Вкажи нову робочу теку}"
mkdir -- "$out"
while IFS=, read -r name tree; do
    if [[ "$name,$tree" == "package,tree" ]]; then continue; fi
    [[ "$name" =~ ^[a-z]+$ && "$tree" =~ ^[0-9a-f]{40}$ ]] || exit 2
    git -C "$src" cat-file -e "$tree^{tree}" || { echo "Немає $name на $tree" >&2; exit 1; }
    mkdir -- "$out/$name"
    while read -r file; do
        [[ "$file" =~ ^[a-z0-9_]+\.blood$ ]] || continue
        git -C "$src" cat-file blob "$tree:$file" > "$out/$name/$file"
    done < <(git -C "$src" ls-tree --full-tree --name-only "$tree")
    test -s "$out/$name/package.blood"
done < "$src/pins.csv"
cp -- "$src/workspace.blood" "$out/"
mkdir -- "$out/press" "$out/driver"
cp -- "$src/api/"*.blood "$out/press/"
cp -- "$src/driver/"*.blood "$out/driver/"
