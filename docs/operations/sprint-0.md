# Спринт 0 · Christmas Factory

**Паузу знято 30 грудня 2026** [рішенням DEC-002](../decisions/DEC-002.md). Картки нижче лишаються переліком питань. На №3 це рішення вже відповідає, решта чекають своєї черги в [дорожній карті](../product/roadmap.md).

[Епік №1](https://github.com/xliberty2008x/blood-engine/issues/1) · [Координація №2](https://github.com/xliberty2008x/blood-engine/issues/2) · [Усі картки спринту](https://github.com/xliberty2008x/blood-engine/issues?q=is%3Aissue%20label%3Achristmas-factory)

| Рішення | Що перевірити до погодження | Матеріал |
| --- | --- | --- |
| [№3 · Ядро](https://github.com/xliberty2008x/blood-engine/issues/3) | Де закінчується Blood і починається платформна частина | [Варіанти](../architecture/README.md) |
| [№4 · Анімація](https://github.com/xliberty2008x/blood-engine/issues/4) | Як незалежно звірити позу на новому скелеті | [Математика руху](../research/motion.md) |
| [№5 · Рендеринг](https://github.com/xliberty2008x/blood-engine/issues/5) | Як відокремити час показу, тіні та хутро | [Виведення на GPU](../research/blood-metal.md) |
| [№6 · Звук](https://github.com/xliberty2008x/blood-engine/issues/6) | Що задає час у тиші й за двох джерел | [Синхронізація](../research/audio.md) |
| [№7 · Світ](https://github.com/xliberty2008x/blood-engine/issues/7) | Як розрізнити помилку масштабу й зіткнення | [Прохід](../research/world.md) |
| [№8 · Взаємодія](https://github.com/xliberty2008x/blood-engine/issues/8) | Які спостереження об’єднують рішення №3–7 | [ROOM](../product/capabilities/ROOM.md) |
| [№9 · Процеси](https://github.com/xliberty2008x/blood-engine/issues/9) | Що можна повторити з чистої копії та на обладнанні | [Докази](../verification/README.md) |

### Як читати картки

Мітка `christmas-factory` об’єднує епік, координацію та сім підзадач. На дошці спринту показані тільки підзадачі. Ручне поле **Етап** проходить шлях від «Ідеї» через «Погодження», «Готово до роботи», «В роботі», «Перевірка» до «Готово». Важливість задає **Пріоритет**. **Напрям** визначає основну область роботи, **Категорія** — тип результату. Опис задачі зберігає початкові значення, дошка показує поточні.

Формат спринту відділяє зібрані факти від рішення власника. [Епік пілота](https://github.com/xliberty2008x/blood-engine/issues/10) чекає завершення підготовки й окремого дозволу. Якщо рішення відкладено, зафіксувати відкриті питання без запуску задач.
