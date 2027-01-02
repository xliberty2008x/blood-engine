# optics · світло на дрібній поверхні

Чотири незалежні розрахунки для рендера чи шейдера. Підключення одне, `Dep { name: "optics" }`, символи C мають префікси файлів.

| Що треба | Blood | C | Інструкція |
|---|---|---|---|
| Нахилити нормаль за висотою фактури | `relief_normals` | `relief_normal` | [relief](relief.md) |
| Побачити площину крізь прозорий ковпак | лише через C | `refract_plane` | [refract](refract.md) |
| Відблиск прямокутного джерела крізь щілину | `glint_arc`, `glint_panel`, `glint_band` | `glint_corner`, `glint_filter`, `glint_scan` | [glint](glint.md), є `glint.metal` |
| Кругле джерело на матовому й вологому | `skylobe_diffuse`, `skylobe_reflection`, `skylobe_rows` | `skylobe_sample` | [skylobe](skylobe.md), є `skylobe.metal` |

Перевірка: `(cd optics && blood test)`, приклади `examples/glint` і `examples/skylobe`.
