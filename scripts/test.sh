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
tests_in() { # file
  local names=() name
  while IFS= read -r name; do names+=("$name"); done < <(awk -F'\t' -v file="$1" '$1 == file { print $2 }' "$logs/tests")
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
  ( "${@:2}" ) > "$logs/${#names[@]}.log" 2>&1 &
  pids+=($!)
}
# Each file with tests is a part, in every package of this repository. The compiler lists the tests,
# and they run by name: given a file, it would take whatever reaches that file, and refuse half of
# Bloodshot on the way.
# shellcheck disable=SC2046
( engine_toolchain; "$BLOOD" map $(cat .engine-packages) --kind test --names --all --json ) |
  python3 -c 'import json, sys; [print(t["file"], t["name"], sep="\t") for t in json.load(sys.stdin)]' > "$logs/tests" || exit 1
while read -r name; do
  grep -q "^$name/" "$logs/tests" || { echo "the package $name has no tests" >&2; exit 1; }
done < "$ROOT/.engine-packages"
# On an empty cache several test runs at once race to create its folder, and the loser does not
# start. This one matches no test and creates it first.
blood_test engine/scene_tests.blood -k "no test has this name" > /dev/null 2>&1

part guard sh -c 'python3 "$0/scripts/guard.py" && python3 "$0/tests/guard_test.py"' "$REPO"
part packages python3 "$REPO/tests/packages_test.py"
for file in $(cut -f1 "$logs/tests" | sort -u); do
  part "${file%.blood}" tests_in "$file"
done
part patches blood_test src/geometry/io/mesh3d_extract_tests.blood src/geometry/mesh/decimate_tests.blood
# macOS denoises with Bloodshot's own code.
[[ "$MACHINE" == Linux* ]] && part denoiser denoiser
part example-studio example

((${#names[@]})) || { echo "no part is called $only" >&2; exit 2; }
failed=0
for i in "${!names[@]}"; do
  log="$logs/$((i + 1)).log"
  if wait "${pids[$i]}"; then
    echo "ok    ${names[$i]}  $(tail -n 1 "$log" | cut -c1-100)"
  else
    failed=1
    echo "FAIL  ${names[$i]}"
    tail -n 60 "$log"
  fi
done
exit $failed
