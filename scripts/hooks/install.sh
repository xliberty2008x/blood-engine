#!/usr/bin/env bash
# Let the guard look at every commit before it is pushed. This writes into the clone's own settings
# only, and never switches off hooks that somebody already uses.
set -euo pipefail
cd "$(dirname "$0")/../.."
path="$(git config core.hooksPath || true)"
[[ "$path" == scripts/hooks ]] && exit 0
folder="$(git rev-parse --git-path hooks)"
used=""
for hook in "$folder"/*; do
  [[ -f "$hook" && -x "$hook" && "$hook" != *.sample ]] && used+=" ${hook##*/}"
done
if [[ -z "$path$used" ]]; then
  git config core.hooksPath scripts/hooks
  exit 0
fi
echo "warning: git takes its hooks from $folder, so nothing checks your commits before a push.${used:+ In use:$used.}" >&2
echo "  Call scripts/hooks/pre-push from there, or run: git config core.hooksPath scripts/hooks" >&2
