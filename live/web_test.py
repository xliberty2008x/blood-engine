"""Builds WebAssembly and runs the code of web.md in Node: the queue against an imitated slow GPU and a 60 Hz screen,
the skeleton against the formula of an even turn.
Needs Blood and Node. python3 live/web_test.py"""
import json
import os
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
RUN = """
import { readFileSync } from 'node:fs';
const [, , module, wasm, rig] = process.argv, { pacer, skeleton } = await import(module);
// A frame costs fixed + pixels * scale^2. Without a limit the same GPU is told of every refresh.
async function play(limit, fixed, pixels, batch) {
  const p = await pacer(readFileSync(wasm), { scale: 1, limit: limit || 3 });
  let free = 0, late = 0, deepest = 0, drawn = 0;
  const ends = [];
  for (let i = 0; i < 1800; i++) {
    const now = 1e6 + i * 1000 / 60;
    const ready = ends.filter(f => f.end <= now);
    if (ready.length >= batch) for (const f of ready) { ends.shift(); if (limit) p.done(batch > 1 ? now : f.end); if (i > 1700) late = Math.max(late, f.end - f.at); }
    if (limit && !p.start(now)) continue;
    free = Math.max(free, now) + fixed + pixels * p.scale * p.scale;
    ends.push({ at: now, end: free }); drawn++;
    deepest = Math.max(deepest, ends.length);
  }
  return { late, deepest, drawn, scale: p.scale };
}
const p = await pacer(readFileSync(wasm), { limit: 1 });
const once = [p.start(5), p.start(6), p.done(9), p.done(9)];
p.start(10); p.reset(); once.push(p.start(11));

// Two joints, the second a metre along X. The first goes once around the vertical in 0.8 s, a key every quarter.
const turn = [0, 1, 2, 3, 4].flatMap(k => [0, 0, 0, 0, Math.sin(Math.PI * k / 4), 0, Math.cos(Math.PI * k / 4), 1, 1, 1, 1, 0, 0, 0, 0, 0, 1, 1, 1, 1]);
const body = { parents: [-1, 0], bind: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 1, 0, 0, -1, 0, 1, 0, 0, 0, 0, 1, 0],
  times: [5, 5.2, 5.4, 5.6, 5.8], keys: turn };
let off = 0;
for (const from of [undefined, 0.25]) {
  const move = await skeleton(readFileSync(rig), { ...body, from });
  for (const start of [0, 86400]) for (let i = 0; i < 97; i++) {
    const t = start + i / 60, a = 2 * Math.PI * (t + (from || 0)) / 0.8, c = Math.cos(a), s = Math.sin(a);
    const right = [c, 0, s, 0, 0, 1, 0, 0, -s, 0, c, 0], m = move(t);
    for (let k = 0; k < 24; k++) off = Math.max(off, Math.abs(m[k] - right[k % 12]));
  }
}
console.log(JSON.stringify({ off, free: await play(0, 20, 0, 1), limited: await play(2, 20, 0, 1), heavy: await play(2, 2, 25, 1), together: await play(3, 2, 25, 2), once }));
"""


def main():
    with tempfile.TemporaryDirectory() as tmp:
        # Blood refuses a cache inside the checkout, which is where scripts/env.sh keeps it.
        env = {**os.environ, "BLOOD_CACHE_DIR": f"{tmp}/cache"}
        run = Path(tmp) / "run.mjs"
        files = [f"{tmp}/{name}.wasm" for name in ("live", "rig")]
        for name, wasm in zip(("live", "rig"), files):
            subprocess.run([os.environ.get("BLOOD", "blood"), "build", name, "--target", "wasm32-unknown-unknown", "--emit", "cdylib",
                            "--opt", "z", "-o", wasm], cwd=HERE.parent / name, env=env, check=True, stdout=subprocess.DEVNULL)
        run.write_text(RUN)
        module = Path(tmp) / "web.mjs"
        blocks = (HERE / "web.md").read_text().split("```js\n")[1:]
        module.write_text("".join(b.split("```")[0] for b in blocks if "export async function" in b))
        out = json.loads(subprocess.run(["node", run, module, *files], check=True, capture_output=True, text=True).stdout)
        sizes = [os.path.getsize(wasm) for wasm in files]
    for name, row in out.items():
        print(name, row)
    assert out["once"] == [True, False, 4, -1, True]
    assert out["free"]["late"] > 1000 and out["free"]["deepest"] > 50
    assert out["limited"]["late"] <= 40.01 and out["limited"]["deepest"] == 2 and out["limited"]["scale"] == 1
    for name in ("heavy", "together"):
        assert 0.6 <= out[name]["scale"] <= 0.75 and out[name]["late"] < 40, name
    # A turn that is a metre wide, in metres.
    assert out["off"] < 1e-5
    print(f"{sizes[0]} and {sizes[1]} bytes of WebAssembly, the queue stays within its limit, the skeleton follows the formula")


if __name__ == "__main__":
    main()
