#!/usr/bin/env bash
# Copy every folder here that holds a package.blood into Bloodshot's workspace, where a package
# folder may not be a link. Change the package, not its copy: each build makes the copy anew. The
# names of the copies are written down. A copy goes when its package has gone from this repository,
# and a folder that is no copy is never touched.
set -euo pipefail
source "$(dirname "$0")/env.sh"
copies="$ROOT/.engine-packages"
[[ -f "$copies" ]] || echo engine > "$copies"
is_copy() { grep -qxF -- "$1" "$copies"; }

names=() members=""
for file in "$REPO"/*/package.blood; do
  name="$(basename "${file%/package.blood}")"
  [[ "$name" != private ]] || continue # Git does not see it, so nothing of it may reach a log.
  if [[ -e "$ROOT/$name" ]] && ! is_copy "$name"; then
    echo "$ROOT/$name is there already: give the package another name" >&2
    exit 2
  fi
  names+=("$name")
  members+="        \"$name\","$'\n'
done
while read -r name; do
  [[ -f "$REPO/$name/package.blood" ]] || rm -rf "${ROOT:?}/${name:?}"
done < "$copies"

list="$(while IFS= read -r line; do
  [[ "$line" == "    ]" ]] && printf '%s' "$members"
  name="${line#*\"}"
  is_copy "${name%\",}" || printf '%s\n' "$line"
done < "$ROOT/workspace.blood")"
printf '%s\n' "${names[@]}" > "$copies"
[[ "$list" == "$(cat "$ROOT/workspace.blood")" ]] || printf '%s\n' "$list" > "$ROOT/workspace.blood"
for name in "${names[@]}"; do
  rsync -a --delete --exclude assemble_text.blood "$REPO/$name/" "$ROOT/$name/"
done
