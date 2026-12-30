#!/usr/bin/env bash
# Everything that must hold before a change is reviewed. Needs no Studio, no GPU and no private
# scene. Prints one line per part; the log of a failed part follows it.
#   scripts/test.sh            all parts
#   scripts/test.sh studio     only the parts whose name contains the word
set -uo pipefail
source "$(dirname "$0")/env.sh"
only="${1:-}"
"$REPO/scripts/build.sh" || exit 1
logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT

blood_test() ( engine_toolchain; "$BLOOD" test "$@" )
denoiser() {
  local cc=(clang-19 -std=c23 -Wall -Werror -Wno-unused-function -I "$ROOT/src/linux" -I "$ROOT/src/linux/trace" -I "$ROOT/src/gpu")
  "${cc[@]}" -DSTUB -shared -fPIC "$REPO/tests/oidn_test.c" -o "$logs/stub.so" &&
    "${cc[@]}" "$REPO/tests/oidn_test.c" -o "$logs/oidn" -pthread && BLOODSHOT_OIDN_LIB="$logs/stub.so" "$logs/oidn"
}
example() {
  local scene="$REPO/examples/workbench/scene.json" out="$logs/workbench"
  "$ENGINE_BIN" check "$scene" && "$ENGINE_BIN" export "$scene" --out "$out" && "$ENGINE_BIN" audit "$scene" --out "$out" &&
    python3 "$REPO/tests/studio/run.py" "$TOOLS/luau/luau" "$out"
}

names=() pids=()
part() { # name command...
  [[ "$1" == *"$only"* ]] || return
  names+=("$1")
  ( "${@:2}" ) > "$logs/$1.log" 2>&1 &
  pids+=($!)
}
part guard sh -c 'python3 "$0/scripts/guard.py" && python3 "$0/tests/guard_test.py"' "$REPO"
part scene blood_test engine/scene_tests.blood
part shape blood_test engine/shape_tests.blood
part package blood_test engine/package_tests.blood
part frame blood_test engine/frame_tests.blood
part patches blood_test src/geometry/io/mesh3d_extract_tests.blood src/geometry/mesh/decimate_tests.blood
# macOS denoises with Bloodshot's own code.
[[ "$MACHINE" == Linux* ]] && part denoiser denoiser
part example-studio example

((${#names[@]})) || { echo "no part is called $only" >&2; exit 2; }
failed=0
for i in "${!names[@]}"; do
  if wait "${pids[$i]}"; then
    echo "ok    ${names[$i]}  $(tail -n 1 "$logs/${names[$i]}.log" | cut -c1-100)"
  else
    failed=1
    echo "FAIL  ${names[$i]}"
    tail -n 60 "$logs/${names[$i]}.log"
  fi
done
exit $failed
