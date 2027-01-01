#!/usr/bin/env bash
# Від чисел до кадру: examples/snow/run.sh НОВА_ТЕКА [КАМЕРА]. Рушій має бути вже зібраний (scripts/build.sh).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
out="${1:?Вкажи нову теку для результату}"
camera="${2:-walk}"
mkdir -- "$out"
out="$(cd -- "$out" && pwd -P)"
source "$here/../../scripts/env.sh"
engine_toolchain
cp -R "$here/snow" "$REPO/sand" "$REPO/meshframe" "$here/scene.json" "$out/"
cd "$out"
echo 'Workspace { toolchain: "0.0.23", members: ["snow", "sand", "meshframe"] }' > workspace.blood
"$BLOOD" build snow.main --release -o pack
./pack
"$ENGINE_BIN" check scene.json
"$ENGINE_BIN" render scene.json --camera "$camera" --out view
