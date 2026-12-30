#!/usr/bin/env bash
# Build only this package. Keep native dependencies and output out of the source tree.
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/../.work/live"
mkdir -p "$out"
case "$(uname -sm)" in
    "Linux x86_64")
        platform=linux-x86_64
        hash=95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a
        ;;
    "Darwin arm64")
        platform=macos-aarch64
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
blood build live --emit staticlib -o "$out/liblive.a" --emit-header "$out/live.h"
"${CC:-cc}" -std=c17 -O2 -Wall -Wextra -Werror -Wno-unused-parameter \
    -I"$out/wgpu/include" -I"$out" frame.c "$out/liblive.a" \
    -L"$out/wgpu/lib" "-Wl,-rpath,$out/wgpu/lib" -lwgpu_native -lm -o "$out/live"
cd "$out"
exec ./live "$@"
