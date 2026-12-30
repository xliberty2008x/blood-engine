#!/usr/bin/env bash
# Use the compiler selected by scripts/setup.sh, running the standalone package.
set -euo pipefail
source "$(dirname "$0")/../scripts/env.sh"
engine_toolchain
export BLOOD
cd "$REPO/live"
# The standalone compiler refuses a cache inside its own checkout.
unset BLOOD_CACHE_DIR
icd=(/usr/share/vulkan/icd.d/lvp*.json)
[[ -f "${icd[0]}" ]] || { echo "Install mesa-vulkan-drivers for lavapipe" >&2; exit 1; }
export VK_DRIVER_FILES="${icd[0]}"
./run.sh
python3 verify.py
