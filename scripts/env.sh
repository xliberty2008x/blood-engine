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
