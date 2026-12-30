# Історія змін

## Unreleased

- 2026-12-30 · feat · Кілька готових моделей в одній сцені: розділ `models`, у кожної свій файл, місце, кут і розмір. Повторений файл читається й спрощується один раз, а старі сцени дають ті самі байти. [Задача №70](https://github.com/xliberty2008x/blood-engine/issues/70).
- 2026-12-30 · docs · Репозиторій має [ліцензію MIT](LICENSE). [DEC-004](docs/decisions/DEC-004.md).
- 2026-12-30 · fix · Після семи рев’ю Astra: `audit` звіряє з описом сцени весь `package.json` та відмовляє файлам, які Studio прочитала б інакше. `max_error_mm` став твердою межею в кожній вершині й посередині кожного трикутника. Світіння має колір поверхні. Збірка в Studio після будь-якої відмови лишає моделі, матеріали та світло такими, як були. Новий пакет Blood у корені репозиторію сам потрапляє до збірки й тестів. Збірка й повторне встановлення не втрачають чужої роботи в копії Bloodshot. [PR №19](https://github.com/xliberty2008x/blood-engine/pull/19).
- 2026-12-30 · docs · [Інструкція для змін](CONTRIBUTING.md), [сторож приватного](scripts/guard.py) перед push, [перевірки](.github/workflows/checks.yml) кожного PR і [правила гілок](.github/rulesets/main-and-staging.json). [DEC-003](docs/decisions/DEC-003.md).
- 2026-12-30 · feat · Перший зріз [рушія](docs/agents/engine.md): опис сцени, прорахований кадр, експорт у Roblox і незалежна перевірка пакета. Тканина просвічує, камера нахиляється вбік, 16 променів на піксель дають чистіший кадр, ніж раніше 64. Збирається на Linux і macOS. Є [правки до Bloodshot](vendor/bloodshot/README.md). [DEC-002](docs/decisions/DEC-002.md) знімає паузу в розробці. [PR №19](https://github.com/xliberty2008x/blood-engine/pull/19).
- 2026-12-30 · docs · Підготовлено [дослідження](docs/research/README.md), таблицю похибок, [межі роботи](docs/product/effective-mvp-contract.md) і [спринт 0](docs/operations/sprint-0.md). Перший запис документації, без випуску рушія.
