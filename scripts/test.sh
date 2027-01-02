#!/usr/bin/env bash
# Everything that must hold before a change is reviewed. Needs no Studio, no GPU and no private
# scene. Prints one line per part; the log of a failed part follows it.
#   scripts/test.sh            all parts
#   scripts/test.sh studio     only the parts whose name contains the word
set -uo pipefail
source "$(dirname "$0")/env.sh"
only="${1:-}"
logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT
engine_packages && ( engine_toolchain; "$BLOOD" check blood-engine/* ) || exit 1

# Several parts run at once, so on a slow machine a test may take a minute.
blood_test() ( engine_toolchain; "$BLOOD" test --timeout 180 "$@" )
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
  "$REPO/scripts/build.sh" &&
    "$ENGINE_BIN" check "$scene" && "$ENGINE_BIN" export "$scene" --out "$out" && "$ENGINE_BIN" audit "$scene" --out "$out" &&
    python3 "$REPO/tests/studio/run.py" "$TOOLS/luau/luau" "$out" &&
    python3 "$REPO/tests/library_test.py" "$ENGINE_BIN" &&
    python3 "$REPO/examples/articulation/run.py" --out "$logs/articulation" &&
    python3 "$REPO/examples/quadruped/run.py" --out "$logs/quadruped" &&
    "$REPO/examples/press/run.sh" "$logs/press"
}

# The same shots in Node and in native code, byte for byte.
balls_web() ( engine_toolchain; PATH="$(dirname "$BLOOD"):$PATH" python3 "$REPO/balls/web_test.py" )

# The queue of frames and their size, in the build for a browser.
live_web() ( engine_toolchain; export BLOOD; python3 "$REPO/live/web_test.py" )

names=()
part() { # name command...
  [[ "$1" == *"$only"* ]] || return
  names+=("$1")
  # Each part writes down its own result: among this many processes Linux gives a finished part's
  # number to another one, and then bash no longer knows how the part ended.
  { ( "${@:2}" ) > "$logs/${#names[@]}.log" 2>&1; echo $? > "$logs/${#names[@]}.exit"; } &
}
# Each file with tests is a part, in every package of this repository. The compiler lists the tests,
# and they run by name: given a file, it would take whatever reaches that file, and refuse half of
# Bloodshot on the way.
( engine_toolchain; "$BLOOD" map blood-engine/* --kind test --names --all --json ) |
  python3 -c 'import json, sys; [print(t["file"], t["name"], sep="\t") for t in json.load(sys.stdin)]' > "$logs/tests" || exit 1
for package in "$ROOT"/blood-engine/*; do
  grep -q "^blood-engine/${package##*/}/" "$logs/tests" || { echo "the package ${package##*/} has no tests" >&2; exit 1; }
done
# On an empty cache several test runs at once race to create its folder, and the loser does not
# start. This one matches no test and creates it first.
blood_test blood-engine/engine/scene_tests.blood -k "no test has this name" > /dev/null 2>&1

part guard sh -c 'python3 "$0/scripts/guard.py" && python3 "$0/tests/guard_test.py"' "$REPO"
part blood-skill "$REPO/scripts/blood-skill.sh" --check
part packages python3 "$REPO/tests/packages_test.py"
part support-audit python3 "$REPO/tests/support_audit_test.py"
while IFS= read -r file; do
  name="${file#blood-engine/}"
  part "${name%.blood}" tests_in "$file"
done < <(cut -f1 "$logs/tests" | sort -u)
part patches blood_test src/geometry/io/mesh3d_extract_tests.blood src/geometry/mesh/decimate_tests.blood
# macOS denoises with Bloodshot's own code.
[[ "$MACHINE" == Linux* ]] && part denoiser denoiser
[[ "$MACHINE" == Linux* ]] && part live-frame "$REPO/live/ci.sh"
[[ "$MACHINE" == Linux* ]] && part balls-web balls_web
[[ "$MACHINE" == Linux* ]] && part live-web live_web
part example-studio example

((${#names[@]})) || { echo "no part is called $only" >&2; exit 2; }
wait
failed=0
for i in "${!names[@]}"; do
  log="$logs/$((i + 1)).log"
  if [[ "$(cat "$logs/$((i + 1)).exit" 2>/dev/null)" == 0 ]]; then
    echo "ok    ${names[$i]}  $(tail -n 1 "$log" | cut -c1-100)"
  else
    failed=1
    echo "FAIL  ${names[$i]}"
    tail -n 60 "$log"
  fi
done
exit $failed
