# Зважені групи поверхонь із JSON Lines

[Контекст #167](https://github.com/xliberty2008x/blood-engine/issues/167#issuecomment-8272203787). `pattern` читає впорядковані команди моделювання й записує GLB у позі спокою. `compose` читає його разом із тим самим профілем для побудови руху. Так зберігається порядок примітивів, навіть коли вони різних типів. Координати у метрах, у просторі скелета в стані спокою. Входи не містять масиву трикутників.

## Перевірка

Після `scripts/setup.sh` з кореня репозиторію, маючи об'єкти Git з [packages.json](packages.json), виконайте

~~~bash
set -euo pipefail
tmp="$(mktemp -d)"
if [[ -f kits/articulation/lib/workspace.py ]]; then
    python3 kits/articulation/lib/workspace.py kits/articulation/pattern/packages.json --out "$tmp/work"
else
    git show 54ab8f5db977bf920a6736078b5b2712c2efac27:kits/articulation/lib/workspace.py |
        python3 - kits/articulation/pattern/packages.json --out "$tmp/work"
fi
(
    source scripts/env.sh
    engine_toolchain
    cd "$tmp/work"
    "$BLOOD" check pattern
    "$BLOOD" test pattern
    "$BLOOD" test pattern --release
    "$BLOOD" check patternio
    "$BLOOD" build patternio.main -o "$tmp/pattern"
)
~~~

Лише оболонка `patternio` запитує дозволи командного рядка та файлової системи. Додаток може напряму викликати `pattern.build(profile, text)?` і передати байти результату `compose.build_with(profile, bytes, inputs)?`.

## Зразок на двох профілях

У зведеному дереві візьміть [форму](sample.json) і готову програму `assemble` після [перевірки профілів A та B](../../../examples/articulation/README.md). Виконайте обидва блоки в одній сесії Bash. Змінна `PAIR` може вказувати іншу теку з готовою програмою. Додайте в обидва документи ті самі три призначення матеріалів і використайте на них один файл форм. Код нижче тільки готує дані. Положення, орієнтацію і прив'язки обчислює Blood.

~~~bash
pair="${PAIR:-../pair}"
python3 - kits/articulation/pattern/sample.json >"$tmp/forms.jsonl" <<'PY'
import json,sys
for op in json.load(open(sys.argv[1])):
    print(json.dumps(op,separators=(",",":")))
PY
for key in a b; do
    d="$tmp/$key"
    mkdir "$d"
    python3 - "examples/articulation/$key.json" "$d/input.json" <<'PY'
from pathlib import Path
import json,sys
source,target=map(Path,sys.argv[1:])
doc=json.loads(source.read_text())
doc["profile"]["reuse"]=[
    {"surface":0,"name":"Trim","roughness":0.48},
    {"surface":1,"name":"Rail","roughness":0.29,"metallic":0.21},
    {"surface":2,"name":"Tips","roughness":0.62}]
doc["scene"]["bind"]+=[
    {"nodes":"Unit/Shell/Trim","material":"Coat"},
    {"nodes":"Unit/Shell/Rail","material":"Axis"},
    {"nodes":"Unit/Shell/Tips","material":"Tip"}]
target.write_text(json.dumps(doc)+"\n")
PY
    "$tmp/pattern" "$d/input.json" "$tmp/forms.jsonl" "$d/shape.glb"
    "$pair/assemble" build "$d/input.json" "$d" "$d/shape.glb"
    scripts/blood-engine check "$d/scene.json"
done
~~~

Далі працюють звичайні `render`, `film` та `assemble join` із прикладу. На кожному профілі з'являться 12 смуг по 4 рядки з 5 точок, 12 жилок по 4 кільця з 6 точок і 24 волокна по 5 точок. Разом 648 додаткових вершин. Видалення рядка `end` або одного з трьох матеріалів має спричинити відмову. Якщо вихідний файл вже існує, CLI відмовляє.

## Формат

Документ профілю сумісний із [compose](../compose/README.md). Розділ `profile.reuse` перелічує назву, покриття та номер кожного вихідного матеріалу. Номери від нуля без повторів і пропусків. При збиранні анімації порядок відображення визначає сам список. `pattern` читає лише скелет, опори, назви й матеріали. Рух, звук і вміст сцени застосовуються на наступних кроках.

Кожен непорожній рядок JSONL містить один об'єкт. Структури для запису з Blood є у [draw.blood](draw.blood), зразки застосування у [тестах](tests.blood). Кольори в лінійному RGB задаються через `x,y,z`. `skin` задає індекс першого суглоба `a`, за потреби другий `b` та його вагу `w` від нуля до одиниці.

| `kind` | Дані |
| --- | --- |
| `oval` | `center, size, paint, skin, sides, steps` і, за потреби, `rotation, contrast, gradient`. Центр абсолютний. |
| `pipe` | `value` має тип `compose.Pipe` з окремими кольорами та вагами перерізів. |
| `ribbon` | Три точки `a,b,c`, нормаль `normal`, початкова півширина `width`, `paint, skin` і множник ширини `taper`. |
| `grid` | `value` має тип [Patch](patch.blood) з `cols, rows` та `samples` у порядку рядків. |
| `blade` | `value` має тип [lamina.Blade](../lamina/README.md). |
| `row` | `value` має тип [Series](series.blood). Одна детальна смуга `blade` використовується `count` разів. |
| `end` | Закінчити непорожню групу. Послідовно записати основну поверхню, жилки та волокна. Порожні додаткові буфери пропускаються. Кожному записаному потрібен матеріал. |

Для сітки кожне значення містить точку `p`, `color, skin, u, t`. Типово `rings` обчислює нормалі. Кільцеві прапорці `flags` мають біти 1 і 2 для полюсів та 4 для зворотної орієнтації. Якщо `automatic=false`, надайте одиничні `n`. Для відкритої сітки задайте `open=true, automatic=false`. Тоді можна вибрати `flags=4` і циклічно переставити другу трійку поля через `rotate=true`. Діагональ спільна для обох орієнтацій. `strokes` передає [sculpt](../../../sculpt/) дев'ятки чисел для деформації позицій та нормалей.

Для ряду початок напрямної задає зміщення від суглоба `skin.a`. `spacing` додає зміщення за номером копії. `advance=true` посуває перший суглоб на один з кожною копією. Для закріплення на поверхні використайте `layer` та `surface` типу `compose.Mount`. Початок і напрями тоді локальні щодо дотичної, напряму вниз і нормалі, а положення враховує центр, поворот і розміри вибраного овалу. Прив'язки залишаються явними. Для простих одноколірних смуг є окремий тип `compose.Row`.

`Draw` записує свої команди через `std.json`. Після `d.end()` отримайте весь текст через `d.text()`. Для окремих груп можна також викликати `Group.apply` й передати утворені буфери до `Mesh.finish`. Після помилки відкиньте групу. Перевірки не гарантують відсутності самоперетинів і достатньої пам'яті для довільних розмірів. Підбирайте густину покриття й крок за формою. Автоматичного розподілу ваг або вибору кількості деталей немає.
