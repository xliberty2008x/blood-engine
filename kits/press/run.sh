#!/usr/bin/env bash
# Один виміряний профіль, той самий виконуваний файл для всіх вхідних даних.
set -euo pipefail
kit="$(cd "${1:?Дай теку збірки}" && pwd -P)"
input="${2:?Дай шлях до профілю JSON}"
out="${3:?Дай нову теку результату}"
test -x "$kit/presslab" && test -s "$input" || exit 2
case "$input" in /*) ;; *) input="$PWD/$input";; esac
[[ $# == 3 || $# == 4 ]] || exit 2
resume="${4:-}"
case "$resume" in ""|/*) ;; *) resume="$PWD/$resume";; esac
mkdir -- "$out"
cd -- "$out"
if [[ $# == 3 ]]; then
    "$kit/presslab" "$input"
else
    "$kit/presslab" "$input" "$resume"
fi
