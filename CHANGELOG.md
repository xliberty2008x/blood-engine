# Історія змін

## Unreleased

- 2026-12-30 · fix · Після рев’ю Astra: `audit` звіряє з описом сцени весь `package.json`, а не лише сітки, `max_error_mm` став твердою межею, світіння має колір поверхні, збірка в Studio не змінює місця, поки не звірить усе. [PR №19](https://github.com/xliberty2008x/blood-engine/pull/19).
- 2026-12-30 · docs · [Інструкція для змін](CONTRIBUTING.md), [сторож приватного](scripts/guard.py) перед push, [перевірки](.github/workflows/checks.yml) кожного PR і [правила гілок](.github/rulesets/main-and-staging.json). [DEC-003](docs/decisions/DEC-003.md).
- 2026-12-30 · feat · Перший зріз [рушія](docs/agents/engine.md): опис сцени, прорахований кадр, експорт у Roblox і незалежна перевірка пакета. Тканина просвічує, камера нахиляється вбік, 16 променів на піксель дають чистіший кадр, ніж раніше 64. Збирається на Linux і macOS. Є [правки до Bloodshot](vendor/bloodshot/README.md). [DEC-002](docs/decisions/DEC-002.md) знімає паузу в розробці. [PR №19](https://github.com/xliberty2008x/blood-engine/pull/19).
- 2026-12-30 · docs · Підготовлено [дослідження](docs/research/README.md), таблицю похибок, [межі роботи](docs/product/effective-mvp-contract.md) і [спринт 0](docs/operations/sprint-0.md). Перший запис документації, без випуску рушія.
