#!/usr/bin/env bash
# Вхід — сцена з source.glb = frame.glb, створені поверхні та ідентифікатор камери.
set -euo pipefail
: "${ENGINE_BIN:?Вкажи абсолютний шлях до blood-engine}"
scene="${1:?Вкажи файл сцени}"
frames="${2:?Вкажи результат run.sh}"
camera="${3:?Вкажи камеру}"
test -x "$ENGINE_BIN" && test -s "$scene" && test -d "$frames" || exit 2
shift 3
one() {
    local i="$1" dir time
    [[ "$i" =~ ^(0|[1-9][0-9]*)$ ]] || exit 2
    dir="$frames/show-$i"
    time="$(cat -- "$frames/time_$i.csv")"
    [[ "$time" =~ ^[0-9]+/[1-9][0-9]*$ ]] || exit 2
    mkdir -- "$dir"
    cp -- "$frames/frame_$i.glb" "$dir/frame.glb"
    cp -- "$scene" "$dir/scene.json"
    "$ENGINE_BIN" check "$dir/scene.json" --time "$time"
    "$ENGINE_BIN" render "$dir/scene.json" --time "$time" --camera "$camera" --out "$dir/view"
    test -s "$dir/view/$camera.png"
}
if (( $# )); then
    for i in "$@"; do one "$i"; done
else
    for path in "$frames"/frame_*.glb; do
        i="${path##*/frame_}"
        one "${i%.glb}"
    done
fi
