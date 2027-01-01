"""Builds balls_shot and balls_shot_v2 for WebAssembly and for this machine and compares the bytes of the same shots.
The JavaScript side is the one printed in web.md.
Needs Blood and Node. python3 balls/web_test.py"""
import ctypes, hashlib, json, os, pathlib, subprocess, sys, tempfile
HERE = pathlib.Path(__file__).resolve().parent
TABLE = [0, 0, 3, 1.5, .03, .17, .95, -1, 5e8, .008, .75, .2, 9.81, .2, .01, 10, .6, .1, 1.5, 0, 1, 0]
POCKETS = [0, 2, 0, .074, .035, -.05, 3, -1, 1.5, .083, .028, 0]
# Plain, hard with side spin, a jump, a steep curve, a slip of the tip.
STICKS = [[2, 1, 0, 0, 0, -1, 0, 0], [7, 1, .03, .008, .01, -1, 0, 0], [4, 1, .001, 0, 0, -1, .8, 0], [3, .9, .2, .012, 0, -1, 1.1, 0], [3, 1, 0, .017, -.004, -1, .1, .577]]
CENTERS = [.8, .03, .75, 1.8, .03, .75, 2.4, .03, .4, 2.4, .03, .461]
SHOTS = [dict(table=TABLE, pockets=POCKETS, centers=CENTERS, cue=0, stick=s, step=.02) for s in STICKS]

# Six pockets: the 36-number original and two 42-number v2 descriptions.
SIDE = [2, -1, 1.2, .1, .025, 0]
ROWS = [SIDE, [3, -1, 1.2, .1, .025, 0]] + [[x, z, 0, .074, .035, -.05] for x in (0, 1) for z in (2, 3)]
for version, extra in [(1, []), (2, [0]), (2, [.01])]:
    pockets = [x for row in ROWS for x in row + extra]
    SHOTS.append(dict(table=[0, 0, 2.4, 1.2, .03, .17, .95, -1, 0, 0, .75, .2, 10, .2, .01, 10, 0, 0, 0, 0, 0, 0],
                      pocketFormat=version, pockets=pockets, centers=[1.23, .03, .4], cue=0, stick=[1.4, 0, -1, 0, 0, -1, 0, 0], step=.008))

def build(out, *target):
    # Blood refuses a cache inside the checkout, which is where scripts/env.sh keeps it.
    env = {**os.environ, "BLOOD_CACHE_DIR": f"{os.path.dirname(out)}/cache"}
    subprocess.run(["blood", "build", "balls", *target, "--emit", "cdylib", "-o", out], cwd=HERE, env=env, check=True, stdout=subprocess.DEVNULL)

def native(path, shot):
    lib = ctypes.CDLL(path)
    call = lib.balls_shot_v2 if shot.get("pocketFormat") == 2 else lib.balls_shot
    call.restype = ctypes.c_uint32
    def array(values):
        return (ctypes.c_double * len(values))(*values)
    f, v, n = array([0.0] * (len(shot["centers"]) * 2 * 3002)), array([0.0] * 14 * 4000), (ctypes.c_uint32 * 2)()
    pair = lambda a: (a, ctypes.c_uint64(len(a)))
    ok = call(*pair(array(shot["table"])), *pair(array(shot["pockets"])), *pair(array(shot["centers"])), ctypes.c_uint32(0),
        *pair(array(shot["stick"])), ctypes.c_double(shot["step"]), *pair(f), *pair(v), *pair(n))
    assert ok == 1, ok
    if shot["pockets"][:6] == SIDE:
        z = .016457513 if shot.get("pocketFormat") == 2 and shot["pockets"][6] else .022360680
        assert v[2] == 4 and abs(v[7] - z) < 1e-9
    return [n[0], n[1], digest(bytes(f)[:n[0] * 2 * len(shot["centers"]) * 8]), digest(bytes(v)[:n[1] * 14 * 8])]

def digest(b):
    return hashlib.sha256(b).hexdigest()

NODE = """
import { readFileSync } from 'node:fs'; import { createHash } from 'node:crypto';
const [, , module, wasm, shots] = process.argv, { balls } = await import(module), shot = await balls(readFileSync(wasm));
const digest = a => createHash('sha256').update(new Uint8Array(a.buffer, a.byteOffset, a.byteLength)).digest('hex');
const cases = JSON.parse(shots);
for (const bad of [{pocketFormat: 3}, {pocketFormat: 2, pockets: cases.at(-3).pockets}]) {
  let message;
  try { shot({...cases[0], ...bad}); } catch (err) { message = err.message; }
  if (!message?.includes('pocketFormat')) throw new Error('invalid pocket format silently accepted');
}
console.log(JSON.stringify(cases.map(s => { const { count, frames, events } = shot(s); return [count, events.length / 14, digest(frames), digest(events)]; })));
"""

with tempfile.TemporaryDirectory() as tmp:
    wasm, lib, script, module = (f"{tmp}/{n}" for n in ("balls.wasm", "balls.so", "run.mjs", "balls.mjs"))
    text = (HERE / "web.md").read_text()
    pathlib.Path(module).write_text(next(b.split("```")[0] for b in text.split("```js\n")[1:] if "export async function balls" in b))
    build(wasm, "--target", "wasm32-unknown-unknown")
    build(lib)
    pathlib.Path(script).write_text(NODE)
    web = json.loads(subprocess.run(["node", script, module, wasm, json.dumps(SHOTS)], check=True, capture_output=True, text=True).stdout)
    here = [native(lib, s) for s in SHOTS]
    assert here[-3] == here[-2] and web[-3] == web[-2]
    for i, (a, b) in enumerate(zip(web, here)):
        print(f"shot {i}: {a[0]} frames, {a[1]} events, {'same bytes' if a == b else f'different: {a} {b}'}")
    print(f"{os.path.getsize(wasm)} bytes of WebAssembly")
    sys.exit(web != here)
