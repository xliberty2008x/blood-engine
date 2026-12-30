# shellcheck shell=bash disable=SC2034
# Paths and settings shared by the other scripts. Source it, do not run it.
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${BLOOD_ENGINE_WORK:-$REPO/.work}"
ROOT="$WORK/bloodshot"
TOOLS="$WORK/tools"
ENGINE_BIN="$ROOT/target/blood-engine"
MACHINE="$(uname -sm)"

# Downloads, builds and caches stay in $WORK, so deleting that one folder removes all of them.
export BLOOD_CACHE_DIR="${BLOOD_CACHE_DIR:-$WORK/cache/blood}"
export BLOODSHOT_METAL_CACHE="${BLOODSHOT_METAL_CACHE:-$WORK/cache/metal}"

# Linux traces on the processor, so a machine without a graphics card gives the same rays. macOS
# always traces with Metal.
export BLOODSHOT_TRACE="${BLOODSHOT_TRACE:-cpu}"
# Open Image Denoise. Any other value brings back the tracer's own filter, which needs more rays.
export BLOODSHOT_DENOISE="${BLOODSHOT_DENOISE:-oidn}"
if [[ "$MACHINE" == Darwin* ]]; then oidn=libOpenImageDenoise.dylib; else oidn=libOpenImageDenoise.so.2; fi
export BLOODSHOT_OIDN_LIB="${BLOODSHOT_OIDN_LIB:-$TOOLS/oidn/lib/$oidn}"
export FONTCONFIG_FILE="${FONTCONFIG_FILE:-$ROOT/scripts/fonts-linux.conf}"

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi | cut -d' ' -f1; }
# The pinned Bloodshot and our patches as one value. A working copy carries the value it was made for.
bloodshot_stamp() { sha256 <(cat "$REPO"/vendor/bloodshot/PIN "$REPO"/vendor/bloodshot/patches/*.patch); }

# Bring the packages of this repository into the workspace. Call it before anything is compiled.
engine_packages() {
  [[ "$(cat "$ROOT/.engine-stamp" 2>/dev/null)" == "$(bloodshot_stamp)" ]] || { echo "run scripts/setup.sh first" >&2; return 2; }
  python3 "$REPO/scripts/packages.py" "$REPO" "$ROOT"
}

# Compiler for `blood`. Call it only when something has to be compiled.
engine_toolchain() {
  export ROOT WINDOWS=0 BIN_SUFFIX=""
  cd "$ROOT" || exit
  if [[ "$MACHINE" == Linux* ]]; then
    export WGPU_HOME="$TOOLS/wgpu" BLOOD_CC="$TOOLS/cc"
    # shellcheck disable=SC1091
    source scripts/lib/wgpu.sh
  fi
  # shellcheck disable=SC1091
  source scripts/resolve-blood.sh
  export BLOOD_STD_STORE="${BLOOD_STD_STORE:-$ROOT/.blood/std-store}"
}
