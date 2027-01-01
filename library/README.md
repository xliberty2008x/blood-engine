# Стандартна бібліотека

Готові речі, які сцена ставить одним рядком. Кожна — файл `blood.piece/1`, [як персонаж чи місце](../docs/agents/engine.md#персонаж-і-місце-з-файлу). Перелік із версіями — [`index.json`](index.json).

```json
"use": [
  {"id": "seat", "file": "library/stool.json", "at": [1, 0, 0]},
  {"id": "pine", "file": "library/pine.json", "at": [-4, 0, -7], "set": {"height": 7}}
]
```

Шлях у `file` рахується від файлу сцени. Низ речі стоїть на `at`, метри. Приклад з усіма речами — [`examples/library/scene.json`](../examples/library/scene.json).

![Стіл, два табурети й дві вази](../examples/library/shelf.jpg)

![Сосна перед зимовим гаєм](../examples/library/wide.jpg)

## Речі та вибір

| Річ | Що можна вибрати в `set` |
| --- | --- |
| `table` | `width`, `depth`, `height` у метрах, `color` |
| `stool` | `height`, `radius` у метрах, `color` |
| `vase` | `height` у метрах, `color`, `gloss` (0.03 дзеркальна, 0.9 матова) |
| `pine` | `height` 3–25 м, `snow` 0–1, `seed` |
| `grove` | `width`, `depth` ділянки в метрах, `snow`, `seed`. Середина ділянки в `at` |

Межі й значення за замовчуванням записані в самому файлі в `params`. `pine` і `grove` не повертаються й не масштабуються: розмір задають `height`, `width` і `depth`. Земля й сніг на ній — у сцені, не в речі. Для них прийде окреме поле `snow`.

## Як додати річ

1. Додавай лише те, що вже добре виглядає в кадрі. Тут усе вигадане: репозиторій публічний, персонажі та приватні речі живуть поза ним.
2. Файл `library/<назва>.json` з `format`, `name`, `version`, `about` і, де є вибір, `params`. У полі замість числа чи рядка пиши `"=height / 2"`: дозволені `+ - * /`, дужки й назви з `params`. `needs.bounces` каже, скільки відбиттів потрібно речі.
3. Додай річ у `examples/library/scene.json`, подивись кадр і онови картинки.
4. `python3 tests/library_test.py .work/bloodshot/target/blood-engine --update` перевіряє, що річ стає в будь-якому місці та з крайніми значеннями, і записує її в `index.json`. Зміна файлу без нової `version` не проходить.
