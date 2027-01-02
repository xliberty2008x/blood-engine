# Живий кадр у браузері

Два шматки готового коду: [розмір кадру й черга](#розмір-кадру-й-черга) і [персонаж зі скелетом](#персонаж-зі-скелетом).

## Розмір кадру й черга

[pace.blood](pace.blood) вибирає розмір наступного кадру й не дає кадрам накопичуватися перед відеокартою.

```sh
cd live
blood build live --target wasm32-unknown-unknown --emit cdylib --opt z -o live.wasm
```

`pace.mjs` це код нижче, скопіюй його до себе. Імпортів модуль не має.

```js
// The size of the next frame and the limit on frames that wait for the GPU, for a renderer in the browser.
// bytes is live.wasm: blood build live --target wasm32-unknown-unknown --emit cdylib --opt z -o live.wasm
// First scale: 1 for a computer, 0.7 for a phone. Budget: milliseconds for one frame. Limit: frames in the queue, 1 to 3.
export async function pacer(bytes, { scale = 1, budget = 1000 / 60, limit = 2 } = {}) {
  const { instance: { exports: e } } = await WebAssembly.instantiate(bytes);
  e.__wasm_call_ctors?.();
  const PACE = 11, QUEUE = 5;
  const queue = e.blood_alloc(QUEUE * 8 + PACE * 4, 16) >>> 0, pace = queue + QUEUE * 8;
  const reset = first => {
    new Float64Array(e.memory.buffer, queue, QUEUE).fill(0);
    new Float32Array(e.memory.buffer, pace, PACE).fill(0)[0] = scale = first;
  };
  reset(scale);
  return {
    // Share of the full side to draw the next frame with.
    get scale() { return scale; },
    // Ask at every refresh, before anything is recorded. False: the GPU is behind, draw nothing this time.
    start(now = performance.now()) { return e.live_start(queue, QUEUE, now, limit) === 1; },
    // Call when the frame is finished: queue.submit(...); queue.onSubmittedWorkDone().then(() => p.done()).
    // Returns the milliseconds of its own work, without the time it stood behind another frame.
    done(now = performance.now()) {
      const ms = e.live_done(queue, QUEUE, now);
      if (ms >= 0) scale = e.live_pace(pace, PACE, ms, budget);
      return ms;
    },
    // After the device was lost: its frames will never finish.
    reset: () => reset(scale),
  };
}
```

У циклі малювання:

```js
const p = await pacer(await (await fetch('live.wasm')).arrayBuffer(), { scale: 0.7, limit: 2 });
function frame() {
  requestAnimationFrame(frame);
  if (!p.start()) return;
  draw(p.scale); // розмір текстури кадру, далі запис команд і queue.submit
  device.queue.onSubmittedWorkDone().then(() => p.done());
}
```

### Навіщо межа

Повільна відеокарта не зупиняє браузер: він далі надсилає кадри, вони стають у чергу, і картинка відповідає на палець дедалі пізніше, хоча лічильник кадрів високий. За проміжком між кадрами цього не видно. Межа 1 дає найменшу затримку, 2 дозволяє готувати кадр, поки малюється попередній, більше 3 не буває.

Від початку кадру до його завершення в черзі минає кілька кадрів, тому цей час не підходить для вибору розміру. `done` віддає власну роботу кадру: від його початку або від завершення попереднього, що пізніше. Якщо браузер повідомляє про два-три кадри разом, середнє лишається правильним. Час із `timestamp-query` у `live_pace` не передавай: він міряє окремі проходи, а не весь кадр, і може бути значно меншим за справжній. Тоді розмір росте, хоча пристрій не встигає.

Розмір стартує з того, що дано: для телефону 0,7. Межа часу 16,7 мс, для екрана на 120 кадрів/с дай 8,3.

## Персонаж зі скелетом

Матриці рахує [`rig`](../rig/README.md), сітку згинає [skin.wgsl](skin.wgsl).

```sh
cd rig
blood build rig --target wasm32-unknown-unknown --emit cdylib --opt z -o rig.wasm
```

```js
// The skeleton of one body, whose clip goes round and round. bytes is rig.wasm, the arrays and from are those of `bodies`.
// Returns move(seconds): the matrices of skin.wgsl at that moment, 48 bytes a joint. Copy them before the next call.
export async function skeleton(bytes, { parents, bind, times, keys, from = 0 }) {
  const { instance: { exports: e } } = await WebAssembly.instantiate(bytes);
  e.__wasm_call_ctors?.();
  const room = (Type, n) => [e.blood_alloc(n * Type.BYTES_PER_ELEMENT, 16) >>> 0, n];
  const view = (Type, place) => new Type(e.memory.buffer, ...place);
  const put = (Type, values) => { const place = room(Type, values.length); view(Type, place).set(values); return place; };
  const body = [put(Int32Array, parents), put(Float32Array, bind), put(Float32Array, keys)].flat();
  // rig counts whole microseconds: a long run stays as exact as its beginning.
  const tick = seconds => BigInt(Math.round(seconds * 1e6));
  const ticks = put(BigUint64Array, Array.from(times, tick)), first = tick(from);
  const pair = room(BigUint64Array, 2), share = room(Float32Array, 1);
  const world = room(Float32Array, bind.length), matrices = room(Float32Array, bind.length);
  return seconds => {
    e.rig_cycle(...ticks, first + tick(seconds), ...pair, ...share);
    const code = e.rig_pose(...body, ...view(BigUint64Array, pair), view(Float32Array, share)[0], ...world, ...matrices);
    if (code !== 1) throw new Error(`rig_pose: ${code}`);
    return view(Float32Array, matrices);
  };
}
```

`bones` це uniform-буфер на 128 суглобів, 6144 байти. Вагам і номерам суглобів досить `unorm8x4` і `uint8x4`, по чотири байти на вершину. Чотири ваги мають давати разом 255.

```js
const move = await skeleton(await (await fetch('rig.wasm')).arrayBuffer(), body);
// Щокадру, до запису команд:
device.queue.writeBuffer(bones, 0, move(performance.now() / 1000));
// У проході, після звичайних сіток:
pass.setPipeline(bent); // точка входу vs_bent
pass.setBindGroup(1, group); // bones у прив’язці 0
pass.setVertexBuffer(5, weights); // атрибут 7
pass.setVertexBuffer(6, joints); // атрибут 8
pass.drawIndexed(count);
```

## Перевірка

`python3 live/web_test.py` збирає обидва модулі й проганяє цей код у Node. Чергу й розмір перевіряє уявна відеокарта й екран на 60 кадрів/с: без межі 20-мілісекундний кадр за 30 с відстає на 5 с, з межею 2 щонайбільше на 40 мс. Рівний оберт персонажа звіряється з формулою, також на стику й через добу. У справжньому браузері й на телефоні ще не запускали.
