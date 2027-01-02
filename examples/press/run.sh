#!/usr/bin/env bash
# Два профілі однією програмою: рух, слід, звук, повтор від середини й чотири кадри.
#   examples/press/run.sh НОВА_ТЕКА
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
out="${1:?Вкажи нову теку для результату}"
mkdir -- "$out"
out="$(cd "$out" && pwd -P)"
source "$here/../../scripts/env.sh"
engine_packages
( engine_toolchain; "$BLOOD" build presslab.main -o "$out/presslab" )

draw() { # profile frame camera
    local dir="$out/$1/show-$2"
    mkdir -- "$dir"
    cp -- "$out/$1/frame_$2.glb" "$dir/frame.glb"
    cp -- "$here/$1.scene.json" "$dir/scene.json"
    "$ENGINE_BIN" render "$dir/scene.json" --time "$(cat "$out/$1/time_$2.csv")" --camera "$3" --out "$dir/view" > "$dir/log.json"
    test -s "$dir/view/$3.png"
}

for name in arc wide; do
    dir="$out/$name"
    mkdir -- "$dir" "$dir-resumed"
    ( cd "$dir" && "$out/presslab" "$here/$name.json" )
    ( cd "$dir-resumed" && "$out/presslab" "$here/$name.json" "$dir/resume.json" )
    for part in "$dir-resumed"/{frame_*.glb,block_*.f32le,sample_*.json,time_*.csv,end.json}; do
        cmp "$part" "$dir/${part##*/}"
    done
    last=8 samples=3308 onset=1092
    if [[ "$name" == wide ]]; then last=9 samples=6560 onset=1134; fi
    # В одному стереовідліку два f32. Обидві амплітуди мають точне представлення.
    test "$(wc -c < "$dir/control.f32le")" -eq "$((8*samples))"
    pulse="$(od -An -v -t x1 -j "$((8*onset))" -N 8 "$dir/control.f32le" | tr -d '[:space:]')"
    test "$pulse" = 0000803e0000003e
    cat "$dir-resumed"/block_*.f32le | cmp - "$dir-resumed/control.f32le"
    draw "$name" 4 side
    draw "$name" "$last" top
done
echo "ok $out"
