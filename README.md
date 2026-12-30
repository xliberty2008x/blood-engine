# Blood Engine

**Рушій, яким користуються агенти.** Одна сцена у JSON дає два результати: фотореалістичний кадр із прорахованим світлом і перевірений пакет для Roblox. Написаний мовою Blood на основі Bloodshot.

![Навчальна сцена: верстак із вазою, кулею та ящиком](examples/workbench/bench.jpg)

*[Вигадана сцена](examples/workbench/scene.json) без жодної готової моделі чи фототекстури. Кадр прораховано рушієм.*

```sh
scripts/setup.sh --install
scripts/blood-engine render examples/workbench/scene.json --out out --samples 16
```

> **Перший зріз.** Працюють опис сцени, кадр, експорт і перевірка пакета. Анімації, фізики та запуску в самій Studio ще немає. [Що далі](docs/product/roadmap.md) · [Як користуватися](docs/agents/engine.md) · [Чому так побудовано](docs/decisions/DEC-002.md)

## Питання, з якого все почалося

**Чи може один і той самий отвір бути шляхом для малого персонажа і перешкодою для великого?** На цій простій сцені пропонуємо перевірити майбутній 3D-рушій на Blood. Камера має пройти під перешкодою, лапи втримати опору, а звук підказати, де зупинився інший персонаж.

[Дослідження](docs/research/README.md) · [Епік спринту](https://github.com/xliberty2008x/blood-engine/issues/1) · [Уся черга](https://github.com/xliberty2008x/blood-engine/issues?q=is%3Aissue%20label%3Achristmas-factory) · [Координація](https://github.com/xliberty2008x/blood-engine/issues/2) · [Дорожня карта](docs/product/roadmap.md)

## Що вже відомо

У попередньому локальному програвачі Blood обчислював пози й деформацію сітки, Metal відображав персонажа з хутром, а час звуку визначав фазу руху. На одному скелеті перевірили **22 рухи та 1 688 ключових поз**. Найбільша абсолютна похибка елемента матриці склала **0,000038314** за порога **0,00015**.

[Як працював програвач](docs/research/blood-metal.md) · [CSV з результатами](docs/research/pose-errors.csv) · [Звірка підрахунків](docs/verification/README.md)

Взаємодію керованих персонажів, камери й просторового звуку в одній сцені ще треба перевірити. Стабільні 60 кадрів/с на Apple M3 Pro — запропонований орієнтир.

## З чого почати

| Якщо цікавить | Відкрити |
| --- | --- |
| Що побачить гравець | [Перша сцена](docs/product/capabilities/ROOM.md) |
| Як побудовано рушій | [Архітектура](docs/architecture/README.md) |
| Що погоджено й які питання відкриті | [Стан продукту](docs/product/README.md) та [рішення](docs/decisions/index.md) |
| Як вести задачу та перевірку | [Порядок роботи](AGENTS.md) і [спринт 0](docs/operations/sprint-0.md) |

Blood Engine — робоча назва незалежного проєкту. [Blood](https://github.com/anomalyco/blood) і [Bloodshot](https://github.com/anomalyco/bloodshot) є окремими проєктами.

## Ліцензія

Код і документи цього репозиторію поширюються за [ліцензією MIT](LICENSE). Правки до Bloodshot мають [ліцензію його авторів](vendor/bloodshot/LICENSE), теж MIT. Інструменти, які завантажує `scripts/setup.sh`, мають власні ліцензії.
