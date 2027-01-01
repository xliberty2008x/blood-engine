"""Builds the package for WebAssembly and runs the code of web.md against an imitated slow GPU and a 60 Hz screen.
Needs Blood and Node. python3 live/web_test.py"""
import json
import os
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
RUN = """
import { readFileSync } from 'node:fs';
const [, , module, wasm] = process.argv, { pacer } = await import(module);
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
console.log(JSON.stringify({ free: await play(0, 20, 0, 1), limited: await play(2, 20, 0, 1), heavy: await play(2, 2, 25, 1), together: await play(3, 2, 25, 2), once }));
"""


def main():
    with tempfile.TemporaryDirectory() as tmp:
        # Blood refuses a cache inside the checkout, which is where scripts/env.sh keeps it.
        env = {**os.environ, "BLOOD_CACHE_DIR": f"{tmp}/cache"}
        wasm, run = f"{tmp}/live.wasm", Path(tmp) / "run.mjs"
        subprocess.run([os.environ.get("BLOOD", "blood"), "build", "live", "--target", "wasm32-unknown-unknown", "--emit", "cdylib",
                        "--opt", "z", "-o", wasm], cwd=HERE, env=env, check=True, stdout=subprocess.DEVNULL)
        run.write_text(RUN)
        module = Path(tmp) / "pace.mjs"
        blocks = (HERE / "web.md").read_text().split("```js\n")[1:]
        module.write_text(next(b.split("```")[0] for b in blocks if "export async function pacer" in b))
        out = json.loads(subprocess.run(["node", run, module, wasm], check=True, capture_output=True, text=True).stdout)
        size = os.path.getsize(wasm)
    for name, row in out.items():
        print(name, row)
    assert out["once"] == [True, False, 4, -1, True]
    assert out["free"]["late"] > 1000 and out["free"]["deepest"] > 50
    assert out["limited"]["late"] <= 40.01 and out["limited"]["deepest"] == 2 and out["limited"]["scale"] == 1
    for name in ("heavy", "together"):
        assert 0.6 <= out[name]["scale"] <= 0.75 and out[name]["late"] < 40, name
    print(f"{size} bytes of WebAssembly, the queue stays within its limit")


if __name__ == "__main__":
    main()
