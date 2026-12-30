#!/usr/bin/env bash
# From a clean Linux machine to a working engine. Safe to run again: finished steps are skipped.
#   scripts/setup.sh             report missing system packages and stop
#   scripts/setup.sh --install   install them with apt-get first
set -euo pipefail
source "$(dirname "$0")/env.sh"

WGPU_VERSION=v29.0.1.1
WGPU_SHA256=95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a
LUAU_VERSION=0.751
LUAU_SHA256=5078ded062b0fbc9a9250974b4bcaa6cd10886c24ca4cefa75ef6ab6bd4af1e9

PACKAGES=(clang-19 lld-19 rsync unzip curl git python3 glslc ffmpeg
  libavcodec-dev libavformat-dev libavutil-dev libswscale-dev libavfilter-dev libswresample-dev
  libharfbuzz-dev libfribidi-dev libexif-dev libglu1-mesa-dev libicu-dev libwayland-dev libxcb1-dev
  libxkbcommon-dev libxkbcommon-x11-dev libfontconfig-dev libfreetype-dev libcairo2-dev libpng-dev
  zlib1g-dev libvulkan-dev mesa-vulkan-drivers fonts-noto-core fonts-dejavu fonts-liberation)

if [[ "$(uname -sm)" != "Linux x86_64" ]]; then
  echo "setup.sh is written for Linux x86_64 and was not tried on $(uname -sm)" >&2
  exit 2
fi

missing=()
for p in "${PACKAGES[@]}"; do
  dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "ok installed" || missing+=("$p")
done
if ((${#missing[@]})); then
  if [[ "${1:-}" != "--install" ]]; then
    echo "missing packages: ${missing[*]}" >&2
    echo "run scripts/setup.sh --install to install them with apt-get" >&2
    exit 2
  fi
  sudo=(); [[ "$(id -u)" == 0 ]] || sudo=(sudo)
  "${sudo[@]}" apt-get update -qq
  "${sudo[@]}" apt-get install -y -qq "${missing[@]}"
fi

# Download one release archive, check its hash, unpack it into its own folder.
fetch() { # url sha256 folder
  [[ -f "$3/.done" ]] && return
  rm -rf "$3"; mkdir -p "$3"
  curl -fsSL --retry 4 -o "$3/archive.zip" "$1"
  echo "$2  $3/archive.zip" | sha256sum --check --quiet
  unzip -q "$3/archive.zip" -d "$3"
  rm "$3/archive.zip"; touch "$3/.done"
}
mkdir -p "$TOOLS"
fetch "https://github.com/gfx-rs/wgpu-native/releases/download/$WGPU_VERSION/wgpu-linux-x86_64-release.zip" "$WGPU_SHA256" "$TOOLS/wgpu"
fetch "https://github.com/luau-lang/luau/releases/download/$LUAU_VERSION/luau-ubuntu.zip" "$LUAU_SHA256" "$TOOLS/luau"

# Clang 18 has no #embed. FFmpeg 6 on Ubuntu 24.04 declares two callbacks without `const`.
cat > "$TOOLS/cc" <<'CC'
#!/bin/sh
exec clang-19 -Wno-incompatible-function-pointer-types "$@"
CC
chmod +x "$TOOLS/cc"

# The pinned Bloodshot with our patches on top. A changed pin or patch starts it afresh.
stamp="$(cat "$REPO"/vendor/bloodshot/PIN "$REPO"/vendor/bloodshot/patches/*.patch | sha256sum | cut -d' ' -f1)"
if [[ "$(cat "$ROOT/.engine-stamp" 2>/dev/null)" != "$stamp" ]]; then
  if [[ ! -d "$ROOT/.git" ]]; then
    git init -q "$ROOT"
    git -C "$ROOT" remote add origin https://github.com/anomalyco/bloodshot
  fi
  git -C "$ROOT" fetch -q --depth 1 origin "$(cat "$REPO/vendor/bloodshot/PIN")"
  git -C "$ROOT" checkout -q --force --detach FETCH_HEAD
  git -C "$ROOT" clean -q -fd -- src tools
  for p in "$REPO"/vendor/bloodshot/patches/*.patch; do git -C "$ROOT" apply "$p"; done
  echo "$stamp" > "$ROOT/.engine-stamp"
fi
"$ROOT/scripts/install-toolchain.sh"
"$REPO/scripts/build.sh"
