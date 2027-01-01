#!/usr/bin/env bash
# From a clean Linux x86_64 or macOS arm64 machine to a working engine. Safe to run again:
# finished steps are skipped.
#   scripts/setup.sh             report missing system packages and stop
#   scripts/setup.sh --install   on Linux, install them with apt-get first
set -euo pipefail
source "$(dirname "$0")/env.sh"

# Download one release archive, check its hash, unpack it into its own folder.
fetch() { # url sha256 folder
  [[ "$(cat "$3/.done" 2>/dev/null)" == "$2" ]] && return
  rm -rf "$3"; mkdir -p "$3"
  local file="$3/${1##*/}"
  curl -fsSL --retry 4 -o "$file" "$1"
  [[ "$(sha256 "$file")" == "$2" ]] || { echo "wrong hash: $1" >&2; exit 1; }
  case "$file" in
    *.zip) unzip -q "$file" -d "$3" ;;
    *) tar -xzf "$file" -C "$3" --strip-components 1 ;;
  esac
  rm "$file"; echo "$2" > "$3/.done"
}
LUAU=https://github.com/luau-lang/luau/releases/download/0.751
OIDN=https://github.com/RenderKit/oidn/releases/download/v2.5.1

linux() {
  local packages=(clang-19 lld-19 rsync unzip curl git python3 glslc ffmpeg
    libavcodec-dev libavformat-dev libavutil-dev libswscale-dev libavfilter-dev libswresample-dev
    libharfbuzz-dev libfribidi-dev libexif-dev libglu1-mesa-dev libicu-dev libwayland-dev libxcb1-dev
    libxkbcommon-dev libxkbcommon-x11-dev libfontconfig-dev libfreetype-dev libcairo2-dev libpng-dev
    zlib1g-dev libvulkan-dev mesa-vulkan-drivers fonts-noto-core fonts-dejavu fonts-liberation)
  local missing=() p
  for p in "${packages[@]}"; do
    [[ "$(dpkg-query -W -f='${Status}' "$p" 2>/dev/null)" == *"ok installed" ]] || missing+=("$p")
  done
  if ((${#missing[@]})); then
    if [[ "${1:-}" != "--install" ]]; then
      echo "missing packages: ${missing[*]}" >&2
      echo "run scripts/setup.sh --install to install them with apt-get" >&2
      exit 2
    fi
    local sudo=(); [[ "$(id -u)" == 0 ]] || sudo=(sudo)
    "${sudo[@]}" apt-get update -qq
    "${sudo[@]}" apt-get install -y -qq "${missing[@]}"
  fi
  fetch https://github.com/gfx-rs/wgpu-native/releases/download/v29.0.1.1/wgpu-linux-x86_64-release.zip \
    95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a "$TOOLS/wgpu"
  fetch "$LUAU/luau-ubuntu.zip" 5078ded062b0fbc9a9250974b4bcaa6cd10886c24ca4cefa75ef6ab6bd4af1e9 "$TOOLS/luau"
  fetch "$OIDN/oidn-2.5.1.x86_64.linux.tar.gz" 743c3e2aff8c220d5d70fe6cb970fb3d36f2702d2693c61d1d148e404cf37cd6 "$TOOLS/oidn"
  # Clang 18 has no #embed. FFmpeg 6 on Ubuntu 24.04 declares two callbacks without `const`.
  printf '#!/bin/sh\nexec clang-19 -Wno-incompatible-function-pointer-types "$@"\n' > "$TOOLS/cc"
  chmod +x "$TOOLS/cc"
}

# Nothing is installed into the system here. Apple's command line tools have to be there already.
macos() {
  local probe embeds=0
  probe="$(mktemp -d)"
  printf abc > "$probe/three.bin"
  printf 'const char d[] = {\n#embed "three.bin"\n};\nint main(void) { return sizeof d != 3; }\n' > "$probe/main.c"
  { clang -std=c23 "$probe/main.c" -o "$probe/main" && "$probe/main"; } 2>/dev/null && embeds=1
  rm -r "$probe"
  ((embeds)) || { echo "clang with C23 #embed is missing: update Xcode or its command line tools" >&2; exit 2; }
  fetch "$LUAU/luau-macos.zip" 446153455a46a700fd7edecb3b73df98e773735d4fb8fee7bc50c6af308d7091 "$TOOLS/luau"
  fetch "$OIDN/oidn-2.5.1.arm64.macos.tar.gz" 98e0aca8e7ab69e9f4f0191582a500fd8b0d9085d68662f18ab6469e934a6efd "$TOOLS/oidn"
}

mkdir -p "$TOOLS"
# Two at once would write into the same files. The lock lasts until this script ends.
exec 9> "$WORK/setup.lock"
if command -v flock >/dev/null; then flock 9; else python3 -c 'import fcntl; fcntl.flock(9, fcntl.LOCK_EX)'; fi

if git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then "$REPO/scripts/hooks/install.sh"; fi

case "$MACHINE" in
  "Linux x86_64") linux "$@" ;;
  "Darwin arm64") macos ;;
  *) echo "setup.sh knows Linux x86_64 and macOS arm64, and this is $MACHINE" >&2; exit 2 ;;
esac

# The pinned Bloodshot and our patches, a commit each, on a new branch of the working copy. Git
# refuses to overwrite what somebody changed there and did not commit, and names those files.
stamp="$(bloodshot_stamp)"
if [[ "$(cat "$ROOT/.engine-stamp" 2>/dev/null)" != "$stamp" ]]; then
  if [[ ! -d "$ROOT/.git" ]]; then
    git init -q "$ROOT"
    git -C "$ROOT" remote add origin https://github.com/anomalyco/bloodshot
  fi
  git -C "$ROOT" fetch -q --depth 1 origin "$(cat "$REPO/vendor/bloodshot/PIN")"
  commit="$(git -C "$ROOT" rev-parse FETCH_HEAD)"
  # An index of their own keeps the files of the working copy out of these commits.
  export GIT_INDEX_FILE="$ROOT/.git/engine-index"
  git -C "$ROOT" read-tree "$commit"
  for p in "$REPO"/vendor/bloodshot/patches/*.patch; do
    git -C "$ROOT" apply --cached "$p"
    tree="$(git -C "$ROOT" write-tree)"
    commit="$(git -C "$ROOT" -c user.name=setup -c user.email=setup@localhost \
      commit-tree -p "$commit" -m "$(basename "$p" .patch)" "$tree")"
  done
  unset GIT_INDEX_FILE
  git -C "$ROOT" checkout --no-overwrite-ignore -b "engine-$(date +%Y%m%d)-${commit:0:8}" "$commit" || {
    echo "Bloodshot's working copy has unsaved work. Commit it there, or delete that copy if none of it is yours, then run scripts/setup.sh again" >&2
    exit 1
  }
  echo "$stamp" > "$ROOT/.engine-stamp"
fi
# `pkg` is a copy of the packages of one compiler. The installer keeps the copy that it finds, or stops when
# the next compiler has more of them, so the copy of another compiler makes way first.
blood="$(tr -d '[:space:]' < "$ROOT/scripts/BLOOD_SHA")"
of="$ROOT/.toolchain/pkg-of"
if [[ -d "$ROOT/pkg" && "$(cat "$of" 2>/dev/null)" != "$blood" ]]; then
  mkdir -p "$ROOT/.toolchain"
  mv "$ROOT/pkg" "$(mktemp -d "$ROOT/.toolchain/pkg-before.XXXXXX")/"
fi
"$ROOT/scripts/install-toolchain.sh"
echo "$blood" > "$of"
"$REPO/scripts/build.sh"
