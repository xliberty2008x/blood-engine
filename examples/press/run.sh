#!/usr/bin/env bash
# Одна збірка, два профілі й незалежні повтори від середини.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd -P)"
kit="${PRESS_KIT:-$src/../../kits/press}"
out="${1:?Вкажи нову теку для результату}"
case "$out" in -*) out="./$out";; esac
mkdir -- "$out"
bash "$kit/build.sh" "$out/build"
for name in arc wide; do
    dir="$out/$name"
    bash "$kit/run.sh" "$out/build" "$src/$name.json" "$dir"
    bash "$kit/run.sh" "$out/build" "$src/$name.json" "$dir-resumed" "$dir/resume.json"
    for part in "$dir-resumed"/{frame_*.glb,block_*.f32le,sample_*.json,time_*.csv,end.json}; do
        cmp "$part" "$dir/${part##*/}"
    done
    last=8
    samples=3308
    onset=1092
    if [[ "$name" == wide ]]; then
        last=9
        samples=6560
        onset=1134
    fi
    # В одному стереовідліку два f32. Обидві амплітуди мають точне представлення.
    test "$(wc -c < "$dir/control.f32le")" -eq "$((8*samples))"
    pulse="$(od -An -v -t x1 -j "$((8*onset))" -N 8 "$dir/control.f32le" | tr -d '[:space:]')"
    test "$pulse" = 0000803e0000003e
    cat "$dir-resumed"/block_*.f32le | cmp - "$dir-resumed/control.f32le"
    bash "$kit/render.sh" "$src/$name.scene.json" "$dir" side 4
    bash "$kit/render.sh" "$src/$name.scene.json" "$dir" top "$last"
done
if cmp -s "$out/arc/frame_4.glb" "$out/wide/frame_4.glb" || cmp -s "$out/arc/control.f32le" "$out/wide/control.f32le"; then
    echo 'Перевір відмінності двох профілів.' >&2
    exit 1
fi
