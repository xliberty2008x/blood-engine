# Удар одним викликом: WebAssembly і C

`balls_shot` рахує `Shot.play` і складає все у масиви, які дає той, хто викликає. Окремого формату чи JSON немає. Числа в SI, система права, Y догори, як у [shot.md](shot.md) і [flight.md](flight.md).

```sh
cd balls
blood build balls --target wasm32-unknown-unknown --emit cdylib --opt z -o balls.wasm
```

```js
import { balls } from './balls.mjs';
const shot = await balls(await readFile('balls.wasm'));
const { count, frames, events } = shot({
  table: [0, 0, 3, 1.5, 0.03, 0.17, 0.95, -1, 0, 0, 0.75, 0.2, 9.81, 0.2, 0.01, 10, 0, 0, 0, 0, 0, 0],
  centers: [0.8, 0.03, 0.75, 1.8, 0.03, 0.75], cue: 0,
  stick: [2, 1, 0, 0, 0, -1, 0, 0], step: 1 / 30
});
```

Імпортів модуль не має. `balls.mjs` це код нижче, скопіюй його до себе: він копіює масиви туди й назад і тримає місце на 60 с кадрів та 20 000 подій, більше задай другим аргументом.

```js
const BYTES = 8;

export async function balls(bytes, { seconds = 60, moments = 20000 } = {}) {
  const { instance: { exports: e } } = await WebAssembly.instantiate(bytes);
  e.__wasm_call_ctors?.();
  let room = 0, size = 0;
  return ({ table, pockets = [], centers, cue = 0, stick, step }) => {
    const input = [...table, ...pockets, ...centers, ...stick];
    const seen = centers.length * 2 * (Math.ceil(seconds / step) + 2), told = moments * 14;
    const need = (input.length + seen + told + 1) * BYTES;
    if (need > size) { room = e.blood_alloc(need, 16) >>> 0; size = need; }
    new Float64Array(e.memory.buffer, room, input.length).set(input);
    let at = room;
    const array = length => { const here = [at, length]; at += length * BYTES; return here; };
    const [t, p, c, s, f, v] = [table.length, pockets.length, centers.length, stick.length, seen, told].map(array);
    const answer = e.balls_shot(...t, ...p, ...c, cue, ...s, step, ...f, ...v, at, 2);
    if (answer !== 1) throw new Error(answer === 2 ? 'raise seconds or moments' : 'balls_shot refused the input');
    const [count, n] = new Uint32Array(e.memory.buffer, at, 2);
    // Copies: the next call writes over the same place.
    return { count, frames: new Float64Array(e.memory.buffer, f[0], count * 2 * centers.length).slice(),
      events: new Float64Array(e.memory.buffer, v[0], n * 14).slice() };
  };
}
```

| Масив | Числа по порядку |
| --- | --- |
| `table`, 22 | Початок x z, розмір x z. Радіус, маса, відскок куль, тертя куль (менше нуля: закон `Alciatore`), жорсткість дотику. Висота гуми над центром, відскок і тертя борту. g, ковзання, кочення, згасання обертання. `bounce`, `hop`. Точка x z і нормаль x z лінії перетину, нульова нормаль: лінії немає |
| `pockets`, по 6 | Борт, другий борт або −1, місце вздовж борту, ширина, глибина, нахил. Другий борт −1 дає `Side`, інакше `Corner`, а місце не читається |
| `centers`, по 3 | Центр xyz кожної кулі. `cue` це номер битка з нуля |
| `stick`, 8 | Швидкість кия, напрям x z, точка удару праворуч і вгору в метрах, межа зсуву в метрах (менше нуля: без межі), нахил у радіанах, тертя наклейки (нуль: не зісковзує) |
| `frames`, по 6 | Для кожного кадру й кожної кулі центр xyz та обертання xyz. Кадр n має час n·step |
| `events`, по 14 | Час, куля, вид, два числа виду, далі 9 чисел стану кулі перед подією |

| Вид | Подія | Перше число | Друге число |
| --- | --- | --- | --- |
| 0 | Куля об кулю | Друга куля | |
| 1 | Борт | Борт | |
| 2 | Перетин лінії | 1 або −1 | |
| 3 | Зупинка | | |
| 4 | Губка | Луза | Сторона |
| 5 | Впала в лузу | Луза | |
| 6 | Приземлення | | |
| 7 | За бортом | Борт | |

Відповідь 1 означає, що в `sizes` лежить кількість кадрів і подій. За 2 масиви замалі, за 0 вхід хибний. Що саме хибне, каже `Shot.play` з рідного коду.

## Перевірка

`python3 balls/web_test.py` збирає обидві версії, рахує пʼять ударів (рівний, сильний із боковим, стрибок, масе, зісковзування) і порівнює байти. На Linux x86-64 і Node 22 вони однакові. macOS та інші процесори ще не перевірено.

## Сила в довжинах столу

Якщо силу міряєш шляхом кулі до зупинки, рахуй його за подіями виду 1: сума відстаней між точками дотику та залишок до зупинки. Сума за кадрами губить по кілька сантиметрів на кожному розвороті.
