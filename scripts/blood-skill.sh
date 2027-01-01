#!/usr/bin/env bash
# The rules of the Blood language for agents, .agents/skills/blood, as the pinned compiler brings them.
#   scripts/blood-skill.sh           replace them with those of the compiler. Run scripts/setup.sh first
#   scripts/blood-skill.sh --check   change nothing, fail when they belong to another compiler
set -euo pipefail
source "$(dirname "$0")/env.sh"
skill="$REPO/.agents/skills/blood"
version="$(sed -n 's/^ *toolchain: "\(.*\)".*/\1/p' "$ROOT/workspace.blood")"
commit="$(tr -d '[:space:]' < "$ROOT/scripts/BLOOD_SHA")"
bin="$ROOT/.toolchain/blood-$version-${commit:0:9}/bin"
[[ -n "$version" && -f "$bin/share/skill/SKILL.md" ]] || { echo "no skill next to the compiler: run scripts/setup.sh first" >&2; exit 2; }

fresh="$(mktemp -d)"
trap 'rm -rf "$fresh"' EXIT
cp -R "$bin/share/skill/SKILL.md" "$bin/share/skill/references" "$bin/LICENSE" "$fresh/"
{
  cat <<DOC
# Походження Blood skill

Незмінена копія skill, який лежить поруч із компілятором у випуску [Blood v$version](https://github.com/anomalyco/blood/releases/tag/v$version), upstream commit \`$commit\`. MIT: [LICENSE](LICENSE). Файли в цій теці пише \`scripts/blood-skill.sh\`, руками їх не редагують. Виконуй лише потрібні для задачі команди; інсталяція рушія й перевірки за AGENTS.md, CONTRIBUTING.md і scripts/setup.sh мають першість. Якщо функції не вистачає, перевір \`blood guide packages\` та \`blood map --sig\` у закріпленій версії. Новіші навички або команди не вважай сумісними без перевірки. Upstream [приклади](https://github.com/anomalyco/blood/tree/$commit/skills/blood/examples) доступні за фіксованим комітом.

SHA-256 файлів (точний вміст):

| Файл | SHA-256 |
| --- | --- |
DOC
  (cd "$fresh" && find . -type f ! -name SOURCES.md | LC_ALL=C sort | while IFS= read -r file; do
    echo "| \`${file#./}\` | \`$(sha256 "$file")\` |"
  done)
} > "$fresh.md"
mv "$fresh.md" "$fresh/SOURCES.md"

if [[ "${1:-}" == --check ]]; then
  diff -rq "$skill" "$fresh" > /dev/null || { echo "the Blood skill is not the one of Blood $version: run scripts/blood-skill.sh" >&2; exit 1; }
  echo "Blood $version"
else
  rm -rf "$skill"
  mkdir -p "$skill"
  cp -R "$fresh/." "$skill/"
fi
