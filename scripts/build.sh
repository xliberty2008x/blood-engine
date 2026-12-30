#!/usr/bin/env bash
# Build the engine from the sources in this repository: .work/bloodshot/target/blood-engine
set -euo pipefail
source "$(dirname "$0")/env.sh"
engine_packages
engine_toolchain
"$BLOOD" check blood-engine/*
"$BLOOD" build engine.main -o target/blood-engine
