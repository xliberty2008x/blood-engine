#!/usr/bin/env bash
# Той самий персонаж у двох місцях: examples/pieces/run.sh НОВА_ТЕКА [СЦЕНА] [КАМЕРА]
# СЦЕНА: in-room або in-park, без неї обидві. Рушій має бути вже зібраний (scripts/build.sh).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
out="${1:?Вкажи нову теку для результату}"
scenes=("${2:-in-room}")
[[ $# -lt 2 ]] && scenes+=(in-park)
camera="${3:-near}"
mkdir -- "$out"
out="$(cd -- "$out" && pwd -P)"
source "$here/../../scripts/env.sh"
engine_toolchain
cp "$here"/*.json "$out/"
mkdir "$out/build"
cp -R "$here/cub" "$REPO/skinclip" "$out/build/"
cd "$out/build"
echo 'Workspace { members: ["cub", "skinclip"] }' > workspace.blood
"$BLOOD" build cub.main --release -o pack
./pack ../cub.glb
cd "$out"
for scene in "${scenes[@]}"; do
  "$ENGINE_BIN" check "$scene.json"
  "$ENGINE_BIN" render "$scene.json" --camera "$camera" --out "view/$scene"
done
