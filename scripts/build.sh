#!/usr/bin/env bash
# Type-check and build the engine from this repository's sources.
set -euo pipefail
source "$(dirname "$0")/env.sh"
[[ -f "$ROOT/.engine-stamp" ]] || { echo "run scripts/setup.sh first" >&2; exit 2; }

text="$(mktemp)"
trap 'rm -f "$text"' EXIT

# Every folder here that holds a package.blood joins Bloodshot's workspace. A package folder may not
# be a link, so the sources are copied. A copy whose package is gone from this repository goes too.
theirs() { [[ -n "$(git -C "$ROOT" ls-files -- "$1" | head -n 1)" ]]; }
for file in "$ROOT"/*/package.blood; do
  name="$(basename "${file%/package.blood}")"
  [[ -f "$REPO/$name/package.blood" ]] || theirs "$name" || rm -r "${ROOT:?}/$name"
done
packages=() members=""
for file in "$REPO"/*/package.blood; do
  name="$(basename "${file%/package.blood}")"
  if theirs "$name"; then echo "Bloodshot has a folder $name of its own: give the package another name" >&2; exit 2; fi
  rsync -a --delete --exclude assemble_text.blood "$REPO/$name/" "$ROOT/$name/"
  packages+=("$name")
  members+="        \"$name\","$'\n'
done
git -C "$ROOT" show "$(cat "$REPO/vendor/bloodshot/PIN"):workspace.blood" | while IFS= read -r line; do
  [[ "$line" == "    ]" ]] && printf '%s' "$members"
  printf '%s\n' "$line"
done > "$text"
cmp -s "$text" "$ROOT/workspace.blood" || cp "$text" "$ROOT/workspace.blood"

# Blood has no way to embed a file, so the Studio script becomes a constant.
{
  printf 'namespace engine\n\n/// Generated from assemble.luau by scripts/build.sh.\npub const ASSEMBLE: str = r##"'
  cat "$REPO/engine/assemble.luau"
  printf '"##\n'
} > "$text"
cmp -s "$text" "$ROOT/engine/assemble_text.blood" || cp "$text" "$ROOT/engine/assemble_text.blood"

engine_toolchain
"$BLOOD" check "${packages[@]}"
"$BLOOD" build engine.main -o target/blood-engine
