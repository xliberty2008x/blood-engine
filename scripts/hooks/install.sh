#!/usr/bin/env bash
# Let the guard look at every commit before it is pushed. This writes into the clone's own settings
# only, and never switches off hooks that somebody already uses.
set -euo pipefail
cd "$(dirname "$0")/../.."
path="$(git config core.hooksPath || true)"
[[ "$path" == scripts/hooks ]] && exit 0
used="$path"
for hook in "$(git rev-parse --git-path hooks)"/*; do
  [[ -f "$hook" && -x "$hook" && "$hook" != *.sample ]] && used=yes
done
if [[ -z "$used" ]]; then
  git config core.hooksPath scripts/hooks
  exit 0
fi
# Where they are is not printed: the path names a person's own folders, and logs get shared.
echo "warning: this clone has git hooks of its own, so nothing checks your commits before a push." >&2
echo "  Call scripts/hooks/pre-push from yours (git rev-parse --git-path hooks tells where they are)," >&2
echo "  or run: git config core.hooksPath scripts/hooks" >&2
