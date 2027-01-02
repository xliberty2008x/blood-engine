#!/usr/bin/env bash
# Лише закріплені дерева Git. Потрібні вихідні файли Blood.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd -P)"
out="${1:?Дай нову теку для перевірки}"
mkdir -- "$out"
install_module() {
    local dir="$1" tree="$2" name
    shift 2
    git -C "$src" cat-file -e "$tree^{tree}" || { echo "Потрібне дерево $dir з README" >&2; exit 1; }
    mkdir -- "$out/$dir"
    for name in package "$@"; do
        git -C "$src" cat-file blob "$tree:$name.blood" > "$out/$dir/$name.blood"
    done
}
install_module clearance e20ec7e656528ba8dea4ceac2407faaeb057d677 measure pair predicate project tests
install_module meshframe 4ace2d409045f4174b949c3ae0ae9862818dcf60 encode format tests
mkdir -- "$out/slip"
cp -- "$src/api/"*.blood "$out/slip/"
printf '%s\n' 'Workspace { toolchain: "0.0.23", members: ["clearance","meshframe","slip"] }' >"$out/workspace.blood"
