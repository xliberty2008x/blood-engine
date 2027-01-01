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
  return ({ table, pockets = [], pocketFormat = 1, centers, cue = 0, stick, step }) => {
    if (pocketFormat !== 1 && pocketFormat !== 2) throw new Error('pocketFormat must be 1 or 2');
    const name = pocketFormat === 2 ? 'balls_shot_v2' : 'balls_shot';
    if (typeof e[name] !== 'function') throw new Error(`WASM missing ${name} for pocketFormat ${pocketFormat}`);
    const stride = pocketFormat === 2 ? 7 : 6;
    if (pockets.length % stride) throw new Error(`pocketFormat ${pocketFormat} needs ${stride} numbers per pocket`);
    const input = [...table, ...pockets, ...centers, ...stick];
    const seen = centers.length * 2 * (Math.ceil(seconds / step) + 2), told = moments * 14;
    const need = (input.length + seen + told + 1) * BYTES;
    if (need > size) { room = e.blood_alloc(need, 16) >>> 0; size = need; }
    new Float64Array(e.memory.buffer, room, input.length).set(input);
    let at = room;
    const array = length => { const here = [at, length]; at += length * BYTES; return here; };
    const [t, p, c, s, f, v] = [table.length, pockets.length, centers.length, stick.length, seen, told].map(array);
    const answer = e[name](...t, ...p, ...c, cue, ...s, step, ...f, ...v, at, 2);
    if (answer !== 1) throw new Error(answer === 2 ? 'raise seconds or moments' : `${name} refused the input`);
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
| `pockets`, по 6 або 7 | Борт, другий борт або −1, місце вздовж борту, ширина, глибина, нахил. Другий борт −1 дає `Side`, інакше `Corner`, а місце не читається. Сьоме число у версії 2 — радіус заокруглення в метрах для обох губок |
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

Формат задає виклик. `balls_shot` (у JS типово `pocketFormat: 1`) завжди читає по шість чисел. `balls_shot_v2` (`pocketFormat: 2`) має ті самі аргументи, але читає по сім чисел. Наприклад, для однієї лузи `pockets: [2, -1, 1.2, 0.1, 0.025, 0, 0.01]`. Нуль у сьомій колонці залишає гостру губку. Для шести луз це 36 і 42 числа відповідно. 42 числа в першій версії завжди описують сім луз. Онови обгортку разом із модулем перед переходом на другу версію. Обгортка вище відхиляє відсутній експорт, невідому версію або неповний рядок.

Відповідь 1 означає, що в `sizes` лежить кількість кадрів і подій. За 2 масиви замалі, за 0 вхід хибний. Що саме хибне, каже `Shot.play` з рідного коду.

## Перевірка

`python3 balls/web_test.py` збирає обидві версії й порівнює байти кадрів і подій. До п’яти базових ударів додано один удар на столі із шістьма лузами в трьох варіантах — 36 чисел першої версії, 42 із нульовим радіусом і 42 із радіусом 10 мм другої версії. Перші два мають збігатися побайтно, у третьому змінюється точка дотику. Сумісність перевіряємо відносно #116. Для ударів із давніших версій висота носика може змінити траєкторію навіть без заокруглення.

## Сила в довжинах столу

Якщо силу міряєш шляхом кулі до зупинки, рахуй його за подіями виду 1: сума відстаней між точками дотику та залишок до зупинки. Сума за кадрами губить по кілька сантиметрів на кожному розвороті.
