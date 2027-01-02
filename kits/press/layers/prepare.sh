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
install_module tuft 3b3ddfb8d47926f13e5b57f14941119e5c3d0b35 contact
install_module capillary a6da9cf811d736bdb5352f554ab1e834c906c9e0 bridge
install_module pile 35a0ba410ee0d36cbdb862f0bc3fb71281f6f5d6 contact
install_module mantle 980396c85651928816879a992862465fbf84d2fd offset
install_module canopy 043a28b94fdac305de474a11e15b7f2a7fbc8854 drag response
install_module filament 9d5a68038bcd6caaad65015f83fb8cf086d96101 step pairs tests
install_module tipmesh 5d6c94410853ff4dab65e29efb6803d4bcfac23a basis mesh predicate tests
install_module bristle 7de413309bc3c34089d3fb84d1ab6e8d6953ce4b grow locate tests
install_module meshframe 4ace2d409045f4174b949c3ae0ae9862818dcf60 encode format tests
install_module facebind 8ec9cc5479b028d3342f3b1b48d2d4167f643904 bind tests
install_module warp dea7cd736284cfd2dd1ab1262f3d7c3cbfa01311 apply field precision tests
install_module tether e6c6b6852ee98df05423b7eca69df56d05e2858f plan ffi tests
mkdir -- "$out/layers"
cp -- "$src/api/"*.blood "$out/layers/"
printf '%s\n' 'Workspace { toolchain: "0.0.23", members: ["tuft","capillary","pile","mantle","canopy","filament","tipmesh","bristle","meshframe","facebind","warp","tether","layers"] }' >"$out/workspace.blood"
