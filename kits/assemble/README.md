# Від опису до MP4 з аудіодоріжкою

Виконуваний пакет Blood `assemble` для [#167](https://github.com/xliberty2008x/blood-engine/issues/167). Команда `build` передає параметри в [compose](../compose/) та записує результат. Штатний `scripts/blood-engine` виконує перевірку й рендеринг. Команда `join` передає готове відео й мікс у [soundfilm](../../soundfilm/).

## Збірка

Після `scripts/setup.sh` з кореня репозиторію:

~~~bash
kit="$(mktemp -d)"
(
  source scripts/env.sh
  engine_packages
  engine_toolchain
  "$BLOOD" build assemble.main -o "$kit/assemble"
)
~~~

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

У наявну теку записуються `model.glb`, `mix.wav`, `scene.json` і `report.json` із [числовими вимірами](../compose/README.md). Якщо профіль має `gait`, поруч буде `steps.json`: яка нога, коли відірвалась і стала, у секундах, та звідки й куди ступила, у метрах. Наявні однойменні файли перезаписуються. Під час помилки запису можливий неповний набір. Для наступного кроку перевіряйте код завершення. Зовнішні посилання сцени мають розв’язуватись відносно цієї теки. Вхідні документи та файли вважаються довіреними й уміщуються в оперативній пам’яті.

Дві команди готують `SURFACES.glb` для `build`. `forms PROFILE.json FORMS.jsonl NEW.glb` будує поверхні з [рядків JSON](../pattern/README.md), `rebind PROFILE.json INPUT.glb NEW.glb [SCALES.json]` переносить готову поверхню на [скелет з іншими пропорціями](../rebind/README.md). Обидві пишуть лише в новий файл.

Аргументи `join OUT.mp4 MIX.wav PART.mp4 ...`. Відео передавайте в потрібному порядку. Для кількох відрізків потрібні однакові параметри доріжки AVC і точний збіг сумарної тривалості з довжиною міксу. Зберігаються вихідні пакети AVC і додається безвтратний ALAC. Потрібен програвач з підтримкою ALAC. Докладні обмеження в [soundfilm](../../soundfilm/README.md).

Коди завершення — 0 за успіху, 2 за хибного виклику, 1 за помилки даних або вводу-виводу. Заголовок і декодування відліків написані за описом [WAVE PCM](https://www.mmsp.ece.mcgill.ca/Documents/AudioFormats/WAVE/WAVE.html).
