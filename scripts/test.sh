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
# Given a source file, Blood picks every test that reaches it and refuses half of Bloodshot on the
# way. Given the names of the tests, it runs those.
tests_in() {
  local names=() name
  while IFS= read -r name; do names+=("$name"); done < <(
    awk '/^namespace / { space = $2 } /^test "/ { sub(/^test "/, ""); sub(/" *\{ *$/, ""); print space "." $0 }' "$1")
  blood_test "${names[@]}"
}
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
# On an empty cache several test runs at once race to create its folder, and the loser does not
# start. This one matches no test and creates it first.
blood_test engine/scene_tests.blood -k "no test has this name" > /dev/null 2>&1

part guard sh -c 'python3 "$0/scripts/guard.py" && python3 "$0/tests/guard_test.py"' "$REPO"
for file in "$REPO"/*/*.blood; do
  grep -q '^test "' "$file" || continue
  name="${file#"$REPO"/}" name="${name%.blood}" name="${name%_tests}" name="${name#engine/}"
  part "${name//\//-}" tests_in "$file"
done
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
