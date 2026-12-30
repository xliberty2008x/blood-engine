# shellcheck shell=bash
# Paths and compiler settings shared by the other scripts. Source it, do not run it.
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${BLOOD_ENGINE_WORK:-$REPO/.work}"
ROOT="$WORK/bloodshot"
TOOLS="$WORK/tools"
ENGINE_BIN="$ROOT/target/blood-engine"

# The path tracer on the processor gives the same frame on every machine, with or without a GPU.
export BLOODSHOT_TRACE="${BLOODSHOT_TRACE:-cpu}"
export FONTCONFIG_FILE="${FONTCONFIG_FILE:-$ROOT/scripts/fonts-linux.conf}"

# Compiler for `blood`. Call it only when something has to be compiled.
engine_toolchain() {
  export ROOT WINDOWS=0 BIN_SUFFIX="" WGPU_HOME="$TOOLS/wgpu" BLOOD_CC="$TOOLS/cc"
  cd "$ROOT"
  # shellcheck disable=SC1091
  source scripts/lib/wgpu.sh
  # shellcheck disable=SC1091
  source scripts/resolve-blood.sh
  export BLOOD_STD_STORE="${BLOOD_STD_STORE:-$ROOT/.blood/std-store}"
}
