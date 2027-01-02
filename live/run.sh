#!/usr/bin/env bash
# Build only this package. Keep native dependencies and output out of the source tree.
set -euo pipefail
if [[ "${1:-}" == --scene && $# -ge 2 && "$2" != /* ]]; then
    set -- --scene "$PWD/$2" "${@:3}"
fi
cd "$(dirname "$0")"
out="$PWD/../.work/live"
mkdir -p "$out"
case "$(uname -sm)" in
    "Linux x86_64")
        platform=linux-x86_64
        cc=${CC:-clang-19}
        flags=(-x c)
        library=librig.so
        hash=95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a
        ;;
    "Darwin arm64")
        platform=macos-aarch64
        cc=${CC:-clang}
        flags=(-x objective-c -fobjc-arc -framework AppKit -framework QuartzCore)
        library=librig.dylib
        hash=a5797a37b1adf720bcd5dcffb291edbbd5b7b14be0a3874c28e6393a655a7a3e
        ;;
    *) echo '{"code":"platform","at":"host","message":"Виберіть Linux x86_64 або macOS arm64."}' >&2; exit 1 ;;
esac
archive="$out/wgpu-$platform-release.zip"
if [[ ! -f "$archive" ]]; then
    curl -fsSL --retry 3 "https://github.com/gfx-rs/wgpu-native/releases/download/v29.0.1.1/${archive##*/}" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
if command -v sha256sum >/dev/null; then sum=(sha256sum); else sum=(shasum -a 256); fi
if [[ "$("${sum[@]}" < "$archive" | cut -d' ' -f1)" != "$hash" ]]; then
    echo '{"code":"hash","at":"wgpu-native","message":"Видаліть пошкоджений ZIP з .work/live й повторіть."}' >&2
    exit 1
fi
unzip -qo "$archive" -d "$out/wgpu"
"${BLOOD:-blood}" build live --emit staticlib -o "$out/liblive.a" --emit-header "$out/live.h"
# Two static libraries of Blood bring the same runtime twice, so the neighbour with the skeleton is a shared one.
(cd ../rig && "${BLOOD:-blood}" build rig --emit cdylib -o "$out/$library" --emit-header "$out/rig.h")
"$cc" -std=c23 -O2 -Wall -Wextra -Werror -Wno-unused-parameter \
    -I"$out/wgpu/include" -I"$out" "${flags[@]}" frame.c -x none "$out/liblive.a" \
    -L"$out" -L"$out/wgpu/lib" "-Wl,-rpath,$out" "-Wl,-rpath,$out/wgpu/lib" -lrig -lwgpu_native -lm -o "$out/live"
cd "$out"
exec ./live "$@"
