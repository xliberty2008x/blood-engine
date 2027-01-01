#!/usr/bin/env bash
# Малі вхідні дані створюються тут. Виклик тільки з уже зібраним рушієм.
set -euo pipefail
: "${BLOOD:?Вкажи абсолютний шлях до Blood}"
: "${ENGINE_BIN:?Вкажи абсолютний шлях до blood-engine}"
test -x "$BLOOD" && test -x "$ENGINE_BIN" || exit 2
source_dir="$(cd "$(dirname "$0")" && pwd -P)"
out="${1:?Вкажи нову теку для результату}"
mkdir -- "$out"
case "$out" in -*) out="./$out";; esac
cd -- "$out"
mkdir meshframe example
cp "$source_dir"/*.blood meshframe/
cat > workspace.blood <<'DOC'
Workspace { toolchain: "0.0.23", members: ["meshframe","example"] }
DOC
cat > example/package.blood <<'DOC'
Package {
    name: "example"
    entry: "example.main"
    caps: [.Fs]
    deps: [Dep { name: "meshframe" }]
}
DOC
cat > example/main.blood <<'DOC'
namespace example

pub fn main() fails { meshframe.Problem, std.sys.IoError } {
    provide { std.sys.SystemFs } {
        let one = meshframe.Part {
            name: "leaf"
            positions: [0.0,0.0,0.0, 0.5,0.0,0.0, 0.0,0.25,0.0]
            normals: [0.0,0.0,1.0, 0.0,0.0,1.0, 0.0,0.0,1.0]
            indices: [0,1,2]
            colors: [0.04,0.1,0.6, 0.0,0.6,0.8, 0.1,0.9,0.5]
        }
        let two = meshframe.Part {
            name: "tile"
            positions: [0.5,0.25,0.0, 0.02,0.25,0.0, 0.5,0.01,0.0]
            normals: [0.0,0.0,1.0, 0.0,0.0,1.0, 0.0,0.0,1.0]
            indices: [0,1,2]
        }
        std.sys.Fs.write("frame.glb", meshframe.encode([one,two])?)?
    }
}
DOC
cat > scene.json <<'DOC'
{"format":"blood.scene/1","name":"triangle","source":{"glb":"frame.glb"},
 "materials":[{"id":"paint","roughness":0.6},{"id":"copper","color":"#d46d28"}],
 "bind":[{"nodes":"leaf","material":"paint"},{"nodes":"tile","material":"copper"}],
 "lights":[{"id":"lamp","at":[0.1,0.8,0.9],"color":"#ffffff","power":8,"kind":{"kind":"area","size":[0.6,0.6],"target":[0.25,0.125,0]}}],
 "cameras":[{"id":"front","eye":[0.25,0.125,0.7],"target":[0.25,0.125,0],"fov_deg":28}],
 "render":{"width":320,"height":180,"samples":16,"bounces":2,"ambient":"#ffffff","ambient_power":0.4}}
DOC
"$BLOOD" check
"$BLOOD" build example.main --release -o pack
./pack
"$ENGINE_BIN" check scene.json
"$ENGINE_BIN" render scene.json --camera front --noise --out view
test -s view/front.png
