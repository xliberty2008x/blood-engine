#!/usr/bin/env bash
# Type-check and build the engine from this repository's sources.
set -euo pipefail
source "$(dirname "$0")/env.sh"
[[ -f "$ROOT/.engine-stamp" ]] || { echo "run scripts/setup.sh first" >&2; exit 2; }

"$REPO/scripts/packages.sh"
# Blood has no way to embed a file, so the Studio script becomes a constant.
text="$(mktemp)"
trap 'rm -f "$text"' EXIT
{
  printf 'namespace engine\n\n/// Generated from assemble.luau by scripts/build.sh.\npub const ASSEMBLE: str = r##"'
  cat "$REPO/engine/assemble.luau"
  printf '"##\n'
} > "$text"
cmp -s "$text" "$ROOT/engine/assemble_text.blood" || cp "$text" "$ROOT/engine/assemble_text.blood"

engine_toolchain
# shellcheck disable=SC2046
"$BLOOD" check $(cat .engine-packages)
"$BLOOD" build engine.main -o target/blood-engine
