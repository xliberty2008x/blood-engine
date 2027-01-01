#!/usr/bin/env bash
# Compile the renderer against the public Blood FFI and assemble a single Metal unit.
set -euo pipefail
base="$(cd "$(dirname "$0")" && pwd)"
out="$(cd "${1:?Pass the build directory containing portrait.h and libPortrait.a}" && pwd)"
mkdir -p "$out/resources"
cd "$base"
"${PY:-python3}" -B - "$out/resources/Fur.metal" <<'PY'
import json,sys
from pathlib import Path
library=json.loads(Path("shaders.json").read_text())
assert len(library)==len(set(library))
Path(sys.argv[1]).write_bytes(b''.join(Path(f).read_bytes() for f in library))
PY
# Main.c is Objective-C++. Keep the language explicit for both the compiler and indexers.
xcrun clang++ -std=c++20 -O2 -fobjc-arc -fmodules-cache-path="$out/modules" -I"$out" \
    -x objective-c++ native/Main.c -x none "$out/libPortrait.a" \
    -framework Cocoa -framework Metal -framework MetalKit -framework QuartzCore \
    -o "$out/portrait"
