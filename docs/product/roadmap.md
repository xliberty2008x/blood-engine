# Дорожня карта

Задачі рушія зібрано в [епіку №11](https://github.com/xliberty2008x/blood-engine/issues/11), порядок, стан і готові розв’язувачі описано в [передачі №34](https://github.com/xliberty2008x/blood-engine/issues/34). Рушій росте від потреб сцени. Сцена показує, чого бракує, [прогалина](../agents/engine.md#прогалина-коли-рушію-чогось-бракує) стає задачею з перевіркою, рушій її закриває, сцену збирають знову.

| Крок | Результат | Коли зроблено |
| --- | --- | --- |
| **1 · Перший зріз** (зараз) | Опис сцени → кадр і пакет Roblox, усе перевірено числами | `scripts/test.sh` проходить із чистої машини, приватна кімната проходить `audit` |
| **2 · Фізика спокою** | Тверді речі стоять, м’які поверхні прогинаються, тканина лягає за власною вагою. Правило одне для всіх речей | Числа в [№31](https://github.com/xliberty2008x/blood-engine/issues/31), [№32](https://github.com/xliberty2008x/blood-engine/issues/32), [№26](https://github.com/xliberty2008x/blood-engine/issues/26) і [№33](https://github.com/xliberty2008x/blood-engine/issues/33) виходять |
| **3 · Поверхні зблизька, камера, ворс** | Волокна, дошки й ворс видно з кількох сантиметрів, камера має власну яскравість | [№23](https://github.com/xliberty2008x/blood-engine/issues/23), [№15](https://github.com/xliberty2008x/blood-engine/issues/15), [№24](https://github.com/xliberty2008x/blood-engine/issues/24), [№27](https://github.com/xliberty2008x/blood-engine/issues/27), [№28](https://github.com/xliberty2008x/blood-engine/issues/28), [№29](https://github.com/xliberty2008x/blood-engine/issues/29), [№25](https://github.com/xliberty2008x/blood-engine/issues/25) |
| **4 · Світло й колір у Studio** | Відкалібровані яскравість ламп, колір вершин на матеріалі та проєкція плитки, відбите світло в пакеті | Відкрита сцена з еталонними кольорами в Studio збігається з кадром у межах, які назве [№12](https://github.com/xliberty2008x/blood-engine/issues/12). Далі [№14](https://github.com/xliberty2008x/blood-engine/issues/14) і [№16](https://github.com/xliberty2008x/blood-engine/issues/16) |
| **5 · Рух** | Скелет, ваги й кліпи від опису до відео та Roblox | Поза на відкритому скелеті збігається з незалежним розрахунком ([№17](https://github.com/xliberty2008x/blood-engine/issues/17), схема даних у [№4](https://github.com/xliberty2008x/blood-engine/issues/4)) |
| **6 · Вода, пісок, повітря, частинки** | Явища великих рушіїв на готових розв’язувачах Bloodshot | Кожне явище звірено з формулою, законом збереження або виміром. Задачі ще створити |
| **7 · Дві істоти, камера й звук** | [Сценарій ROOM](capabilities/ROOM.md) | Критерії сценарію пройдено ([№10](https://github.com/xliberty2008x/blood-engine/issues/10)) |

Кроки 2, 3 і 4 можна вести паралельно. Окремо від усіх іде точна фізика куль ([№18](https://github.com/xliberty2008x/blood-engine/issues/18), [№30](https://github.com/xliberty2008x/blood-engine/issues/30)): однакові команди дають однаковий рух, повтор збігається байт у байт. Вона відкриває другу велику перевірку, гру з кулями. Строків не призначено.

## Відомі прогалини першого зрізу

- Речі, тканина й м’які поверхні не мають фізики ([№31](https://github.com/xliberty2008x/blood-engine/issues/31)).
- Тексель плитки близько 1,2 мм. Для камери на висоті кількох сантиметрів цього мало ([№15](https://github.com/xliberty2008x/blood-engine/issues/15), [№23](https://github.com/xliberty2008x/blood-engine/issues/23)).
- Рецепт дерева не вміє дощок підлоги ([№15](https://github.com/xliberty2008x/blood-engine/issues/15)).
- Дві поверхні в одному місці з різними кольорами мерехтять у грі, а `check` про це ще не каже ([№14](https://github.com/xliberty2008x/blood-engine/issues/14)).
- Roblox не отримує відбитого світла з прорахованого кадру ([№16](https://github.com/xliberty2008x/blood-engine/issues/16)).
- Моделі зі скелетом не читаються й не експортуються ([№17](https://github.com/xliberty2008x/blood-engine/issues/17)).
