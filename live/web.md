# Розмір кадру й черга в браузері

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

## Навіщо межа

Повільна відеокарта не зупиняє браузер: він далі надсилає кадри, вони стають у чергу, і картинка відповідає на палець дедалі пізніше, хоча лічильник кадрів високий. За проміжком між кадрами цього не видно. Межа 1 дає найменшу затримку, 2 дозволяє готувати кадр, поки малюється попередній, більше 3 не буває.

Від початку кадру до його завершення в черзі минає кілька кадрів, тому цей час не підходить для вибору розміру. `done` віддає власну роботу кадру: від його початку або від завершення попереднього, що пізніше. Якщо браузер повідомляє про два-три кадри разом, середнє лишається правильним. Час із `timestamp-query` у `live_pace` не передавай: він міряє окремі проходи, а не весь кадр, і може бути значно меншим за справжній. Тоді розмір росте, хоча пристрій не встигає.

Розмір стартує з того, що дано: для телефону 0,7. Межа часу 16,7 мс, для екрана на 120 кадрів/с дай 8,3.

## Перевірка

`python3 live/web_test.py` збирає модуль і проганяє цей код у Node проти уявної відеокарти й екрана на 60 кадрів/с. Без межі 20-мілісекундний кадр за 30 с відстає на 5 с, з межею 2 щонайбільше на 40 мс. У справжньому браузері й на телефоні ще не запускали.
