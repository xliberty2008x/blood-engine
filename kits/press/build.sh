#!/usr/bin/env bash
# Збери один раз для всіх профілів у новій теці.
set -euo pipefail
: "${BLOOD:?Вкажи абсолютний шлях до Blood}"
test -x "$BLOOD" || exit 2
src="$(cd "$(dirname "$0")" && pwd -P)"
out="${1:?Вкажи нову теку збірки}"
case "$out" in -*) out="./$out";; esac
bash "$src/prepare.sh" "$out"
cd -- "$out"
"$BLOOD" check
"$BLOOD" test press
"$BLOOD" test press --release
"$BLOOD" build driver.main --release -o presslab
