#!/usr/bin/env bash
# Build the static renderer and the dynamic fixture binding from the same FFI package.
set -euo pipefail
if [[ $# != 1 ]]; then
    echo 'usage: bash examples/portrait/build-blood.sh OUTPUT_DIRECTORY' >&2
    exit 2
fi
here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$here/../.." && pwd -P)"
mkdir -p "$1"
out="$(cd "$1" && pwd -P)"
tmp="$(mktemp -d "$out/.compile.XXXXXXXX")"
trap 'rm -r -- "$tmp"' EXIT
export BLOOD_OFFLINE=1
export BLOOD_CACHE_DIR="${BLOOD_CACHE_DIR:-$tmp/cache}"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$tmp/modules}"
# Resolve the pinned compiler and its matching store exactly as the engine
# does. The resolver changes directory, so resolve input and output first.
# shellcheck source=../../scripts/env.sh
source "$repo/scripts/env.sh"
if [[ -f "$ROOT/scripts/resolve-blood.sh" ]]; then
    engine_toolchain
    compiler="$BLOOD"
else
    # A standalone release is sufficient for the offline fixture. No checkout
    # of Bloodshot is required when the caller supplies the tools directly.
    compiler="${BLOOD_BIN:-blood}"
fi
if ! compiler="$(command -v "$compiler")"; then
    echo 'portrait.compiler: run scripts/setup.sh or specify BLOOD_BIN with its std-store.' >&2
    exit 2
fi
compiler="$(cd "$(dirname "$compiler")" && pwd -P)/$(basename "$compiler")"
"$compiler" --version

mkdir "$tmp/src"
cp "$here"/core/*.blood "$tmp/src/"

# A single runtime owns the FFI error channel. Merge only the selected translation
# units into one namespace, preserving the @export names of shared packages.
units=(
    aperture/pupil azimuth/profile bendarc/bend blink/fold blink/sky blink/sweep bulk/bulk
    canopy/drag canopy/response capillary/bridge cushion/shape digits/solve drape/beam
    drive/drive fibre/scatter fixation/aim fleece/field flexure/bend glint/arc glint/panel
    groom/fibers groom/spring groom/strand inertial/reaction labial/fold lens/optics
    lidarc/curve loadlag/load mantle/offset mote/mote muscle/activation orbit/socket
    photometry/response pile/contact pulse/envelope reed/profile refract/interface
    relief/normal rig/anchors rig/curve rig/cursor rig/pose rimarc/arc rings/contact
    rings/grid rings/tests sculpt/brush seam/pair seatspan/offset seatspan/offset_tests
    skylobe/cap subpixel/filter sweep/sweep tuft/contact twist/support twostream/layer
    vellus/ribbon weave/pull wetfilm/film
    curlspan/strip sectionfan/profile sectionfan/profile_tests
)
for unit in "${units[@]}"; do
    module="${unit%/*}"
    file="$repo/$unit.blood"
    if [[ ! -d "$repo/$module" && -f "$here/kernels/$unit.blood" ]]; then
        file="$here/kernels/$unit.blood"
    fi
    if ! grep -qx "namespace $module" "$file"; then
        echo "portrait.source: check repository revision for $unit.blood" >&2
        exit 1
    fi
    sed "s/^namespace $module$/namespace portrait/" "$file" > "$tmp/src/${module}_${unit#*/}.blood"
done
# Activation needs one scalar predicate, but not the muscle mesh generator.
{
    echo 'namespace portrait'
    grep '^priv fn positive(' "$repo/muscle/muscle.blood"
} > "$tmp/src/positive.blood"

cd "$tmp/src"
"$compiler" check
"$compiler" lint
"$compiler" test
"$compiler" build portrait --emit cdylib --emit-header ../dynamic.h -o ../libPortrait.dylib
"$compiler" build portrait --emit staticlib --emit-header ../portrait.h -o ../libPortrait.a
cd "$out"
mv "$tmp"/{portrait.h,libPortrait.a,libPortrait.dylib} .
