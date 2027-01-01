#!/usr/bin/env bash
# All outputs other than the requested film, frame or timing report are temporary.
set -euo pipefail
base="$(cd "$(dirname "$0")" && pwd)"
export PY="${PY:-python3}" PYTHONDONTWRITEBYTECODE=1
if [[ $# == 0 || "$1" == --help || "$1" == -h ]]; then
    echo "--check  Build the fixture, check the camera and run Metal regressions"
    "$PY" -B "$base/film.py" --help
    exit 0
fi
[[ "$(uname -s)" == Darwin ]] || { echo "The portrait renderer requires macOS and Metal." >&2; exit 2; }
for tool in xcrun ffmpeg ffprobe; do
    command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 2; }
done
"$PY" -B -c 'import numpy, PIL'
work="$(mktemp -d "${TMPDIR:-/tmp}/portrait.XXXXXXXX")"
cleanup() { rm -r -- "$work"; test ! -e "$work"; }
trap cleanup EXIT
export TMPDIR="$work/"
bash "$base/build-blood.sh" "$work"
bash "$base/build-host.sh" "$work"
"$PY" -B "$base/fixture.py" "$work/resources" --lib "$work/libPortrait.dylib"
if [[ "$1" == --check ]]; then
    "$PY" -B "$base/film.py" --self-test
    "$PY" -B "$base/fixture.py" --check --lib "$work/libPortrait.dylib"
    "$PY" -B "$base/probe.py" "$work/portrait" "$work/resources"
    exit 0
fi
"$PY" -B "$base/film.py" --app "$work/portrait" --resources "$work/resources" "$@"
