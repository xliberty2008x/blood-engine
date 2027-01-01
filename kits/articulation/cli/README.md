# Від опису до MP4 з аудіодоріжкою

Виконуваний пакет Blood `assemble` для [#167](https://github.com/xliberty2008x/blood-engine/issues/167). Команда `build` передає параметри в [compose](../compose/) та записує результат. Штатний `scripts/blood-engine` виконує перевірку й рендеринг. Команда `join` передає готове відео й мікс у [soundfilm](../../../soundfilm/).

## Збірка

Після налаштування репозиторію з доступними комітами [залежностей](packages.json) виконайте з його кореня. Розташування результату виберіть у новій теці.

~~~bash
set -eo pipefail
kit="$(mktemp -d)"
git show 54ab8f5db977bf920a6736078b5b2712c2efac27:kits/articulation/lib/workspace.py |
  python3 - kits/articulation/cli/packages.json --out "$kit/work"
(
  source scripts/env.sh
  engine_toolchain
  cd "$kit/work"
  "$BLOOD" check assemble
  "$BLOOD" test assemble
  "$BLOOD" test assemble --release
  "$BLOOD" build assemble.main -o "$kit/assemble"
)
~~~

На інтегрованій гілці замініть конвеєр `git show … | python3 -` одним викликом `python3 kits/articulation/lib/workspace.py kits/articulation/cli/packages.json --out "$kit/work"`. Кеш Blood має лежати поза тимчасовою текою.

## Робота

Для документа з камерою Eye, 12 кадрами при 12 кадрах/с і моделлю за шляхом `model.glb`:

~~~bash
mkdir "$kit/shot"
"$kit/assemble" build document.json "$kit/shot"
scripts/blood-engine check "$kit/shot/scene.json" --from 0/12 --to 12/12 --fps 12
scripts/blood-engine render "$kit/shot/scene.json" --camera Eye --time 4/12 --out "$kit/still"
scripts/blood-engine film "$kit/shot/scene.json" --camera Eye --from 0/12 --to 12/12 --fps 12 --frames --out "$kit/film"
"$kit/assemble" join "$kit/shot/out.mp4" "$kit/shot/mix.wav" "$kit/film/Eye.mp4"
~~~

Аргументи `build DOCUMENT.json EXISTING_FOLDER [SURFACES.glb|- [STEREO.wav ...]]`. Профіль із процедурною геометрією й вбудованими імпульсами потребує лише перших двох. За наявності окремих записів і відсутності GLB поставте `-` у третій позиції. Номери джерел у `take` починаються з нуля в порядку аргументів. Частота кожного джерела відповідає `clock.rate`. Однаковий формат для входів і міксу — PCM16 LE, стерео, канонічний заголовок RIFF/WAVE з 44 байтів без додаткових блоків, 1–65 535 Гц.

У наявну теку записуються `model.glb`, `mix.wav`, `scene.json` і `report.json` із [числовими вимірами](../compose/README.md). Наявні однойменні файли перезаписуються. Під час помилки запису можливий неповний набір. Для наступного кроку перевіряйте код завершення. Зовнішні посилання сцени мають розв’язуватись відносно цієї теки. Вхідні документи та файли вважаються довіреними й уміщуються в оперативній пам’яті.

Аргументи `join OUT.mp4 MIX.wav PART.mp4 ...`. Відео передавайте в потрібному порядку. Для кількох відрізків потрібні однакові параметри доріжки AVC і точний збіг сумарної тривалості з довжиною міксу. Зберігаються вихідні пакети AVC і додається безвтратний ALAC. Потрібен програвач з підтримкою ALAC. Докладні обмеження в [soundfilm](../../../soundfilm/README.md).

Коди завершення — 0 за успіху, 2 за хибного виклику, 1 за помилки даних або вводу-виводу. Заголовок і декодування відліків написані за описом [WAVE PCM](https://www.mmsp.ece.mcgill.ca/Documents/AudioFormats/WAVE/WAVE.html).
