# face · очі, повіки й губи

Шість незалежних розрахунків без стану. Підключення одне, `Dep { name: "face" }`, символи C мають префікси файлів.

| Що треба | Blood | C | Інструкція |
|---|---|---|---|
| Сітка ока й відкритої очниці | `orbit_grids` | `orbit_mesh` | [orbit](orbit.md) |
| Повіки, що ковзають по еліпсоїду й змикаються | `blink_surfaces`, `blink_fold`, `blink_visibility` | `blink_sweep`, `blink_sky` | [blink](blink.md) |
| Контур двох країв зі спільною лінією | `lidarc_rows`, `lidarc_taper` | `lidarc_sample` | [lidarc](lidarc.md) |
| Обидва ока дивляться в одну точку | `local_rays` | `fixation_local` | [fixation](fixation.md) |
| М’який край губ під час відкривання | `labial_fold`, `labial_rows` | `labial_sample` | [labial](labial.md) |
| Два краї змикаються без щілини | `seam_pairs` | `seam_close` | [seam](seam.md) |

Перевірка: `scripts/test.sh face`. Приклади: `examples/animal`, `examples/blink`, `examples/labial`, `examples/lidarc`.
