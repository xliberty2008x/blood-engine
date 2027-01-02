# bend · згин, скручування й край гнучкої смуги

Сім незалежних розрахунків без стану для вух, коміра, стрічки чи іншої м’якої деталі. Підключення одне, `Dep { name: "bend" }`, у C усі символи з однієї бібліотеки.

| Що треба | Blood | C | Інструкція |
|---|---|---|---|
| Зігнути смугу за дугою разом із нормалями | `bend_slice` | `flexure_bend` | [flexure](flexure.md) |
| Згин одразу у двох напрямках без скручування | `bendarc_point`, `bendarc_rows` | `bendarc_map` | [bendarc](bendarc.md) |
| Скрутити шар між двома рухомими опорами | `twist_sample_rows`, `twist_rotate_rows` | `twist_sample`, `twist_rotate` | [twist](twist.md) |
| Запізнення й погойдування під змінним навантаженням | `loadlag_track` | `loadlag_sample` | [loadlag](loadlag.md) |
| Ширина, коли деталь стиснуто | `bulk_scale`, `bulk_rows` | `bulk_sample` | [bulk](bulk.md) |
| Загнуті краї при плоскій середині | `rimarc_point`, `rimarc_rows` | `rimarc_sample` | [rimarc](rimarc.md) |
| Бічний хід за краєм опори | `seatspan_offset`, `seatspan_rows` | `seatspan_sample` | [seatspan](seatspan.md) |

Перевірка: `(cd bend && blood test)`. Синтетичні приклади лежать в `examples/` під іменами розрахунків.
