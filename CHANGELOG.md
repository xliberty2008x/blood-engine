# Історія змін

## Unreleased

- 2027-01-01 · feat · [Поперечний переріз](sectionfan/README.md) гнучкої смуги розширюється й вигинається зі збереженням площі в неперервній моделі. [Задача №252](https://github.com/xliberty2008x/blood-engine/issues/252).

- 2027-01-01 · feat · [Пакет `cloth`](cloth/README.md): тканина висить на карнизі складками, лягає на речі з гострими краями й на саму себе, збирається під стрічкою й завмирає, бо нитки труться одна об одну. Гнеться так, як виміряно на справжніх тканинах, не розтягується й ні крізь що не проходить. Товста вишивка, заокруглений край чи стінка без товщини її не чіпляють, а затиснута чи надто натягнута тканина сама спиняє розрахунок. Смужка над краєм столу, ланцюг і схил звірені з формулами. [Задача №32](https://github.com/xliberty2008x/blood-engine/issues/32).
- 2027-01-01 · feat · [Пакет `contact`](contact/README.md): які площини точка біля нерухомих речей не може перетнути, зокрема тонких і незамкнених, і де в них гострі ребра. Замкнена річ знає свій зовнішній бік, тож точка зсередини виходить назовні найкоротшим шляхом. Дві речі, що рухаються як ціле, знають, де вони торкаються одна одної. `collide` віддає всі грані в межах радіуса (`near`) та близькі пари граней двох сіток (`pairs`). Основа для тканини й твердих тіл. [Задача №32](https://github.com/xliberty2008x/blood-engine/issues/32), [задача №33](https://github.com/xliberty2008x/blood-engine/issues/33).
- 2026-12-31 · feat · [Відбиття й пропускання світла в розсіювальному шарі](twostream/README.md). [Задача №25](https://github.com/xliberty2008x/blood-engine/issues/25).
- 2026-12-31 · feat · [Спільний фокус](fixation/README.md) для кількох рухомих очей, камер або датчиків, із перевіркою відновлення напрямків після повороту.
- 2026-12-31 · feat · [Напрямок ворсу](weave/README.md) на вихідній поверхні за дотичною до деформованого трикутника. [Задача №25](https://github.com/xliberty2008x/blood-engine/issues/25).

- 2026-12-31 · feat · [Нормаль мікрорельєфу](relief/README.md) за двома похідними висоти враховує розтяг, перекіс і віддзеркалення поверхні. [Задача №23](https://github.com/xliberty2008x/blood-engine/issues/23).
- 2026-12-31 · feat · [Парні краї](seam/README.md) змикаються на спільній лінії без перетину в контрольних перерізах. [Задача №148](https://github.com/xliberty2008x/blood-engine/issues/148).
- 2026-12-31 · feat · [Профіль пружного стрижня](reed/README.md) дає напрямки ланок за природним вигином і розподіленим навантаженням. [Задача №150](https://github.com/xliberty2008x/blood-engine/issues/150).
- 2026-12-31 · feat · [Посадка ока в параметричній очниці](orbit/README.md). [Задача №152](https://github.com/xliberty2008x/blood-engine/issues/152).
- 2026-12-31 · feat · [Поперечне розсіювання світла на волокні](azimuth/README.md). [Задача №25](https://github.com/xliberty2008x/blood-engine/issues/25).
- 2026-12-31 · feat · [Побудова очниці та пасом за профілем](examples/animal/README.md) з експортом OBJ і MTL. [Задача №155](https://github.com/xliberty2008x/blood-engine/issues/155).
- 2026-12-31 · feat · [Парні повіки на еліпсоїді](blink/README.md) і [приклад з анімованим GLB](examples/blink/README.md). [Задача №162](https://github.com/xliberty2008x/blood-engine/issues/162).

- 2026-12-31 · fix · [Імпорт GLB](rigglb/README.md) зберігає нормалі цільових форм на сітці, підвішеній до суглоба, навіть за нерівномірного масштабу й віддзеркалення. [Задача №168](https://github.com/xliberty2008x/blood-engine/issues/168).
- 2026-12-31 · feat · [Дуга в куті щілини та частка відбитого світла під рухомим краєм](glint/README.md). [№171](https://github.com/xliberty2008x/blood-engine/issues/171).
- 2026-12-31 · feat · [Короткі волокна на рухомій поверхні](vellus/README.md), спільний нахил пасом, вихід із підшерстя і покриття пікселя в Blood та Metal. Задача [#172](https://github.com/xliberty2008x/blood-engine/issues/172).
- 2026-12-31 · feat · [Плавні профілі вздовж лінії контакту](lidarc/README.md) і [три приклади змикання](examples/lidarc/run.py). [#175](https://github.com/xliberty2008x/blood-engine/issues/175).
- 2026-12-31 · feat · [М’яка опора](cushion/README.md) з розрахунком поверхні, нормалей під час стискання та мікрорельєфу. Задача [#176](https://github.com/xliberty2008x/blood-engine/issues/176).
- 2026-12-31 · feat · [Розподіл опори й згин пальців](digits/README.md) за точками контакту. Задача [#179](https://github.com/xliberty2008x/blood-engine/issues/179).
- 2026-12-31 · feat · [Короткий ворс біля опори](pile/README.md) згинається уздовж площини й зберігає довжину. Задача [#180](https://github.com/xliberty2008x/blood-engine/issues/180).
- 2026-12-31 · feat · [Згладжування стрічок](subpixel/README.md) переходить від центра пікселя до вибірок MSAA за радіусом. Задача [#183](https://github.com/xliberty2008x/blood-engine/issues/183).
- feat · [Реакція опори за рухом центра мас](inertial/README.md). Задача [#187](https://github.com/xliberty2008x/blood-engine/issues/187).
- feat · [Пластичний рух країв губ під час розкривання щелепи](labial/README.md). Задача [#185](https://github.com/xliberty2008x/blood-engine/issues/185).
- feat · [Просторова неоднорідність ворсу за матеріальними координатами](fleece/README.md). Задача [#186](https://github.com/xliberty2008x/blood-engine/issues/186).
- feat · [Згин пасма під дією ваги та інерції](drape/README.md). Задача [#191](https://github.com/xliberty2008x/blood-engine/issues/191).

- 2026-12-31 · feat · [Зсув зовнішнього шару](mantle/README.md) окремо вздовж поверхні та по нормалі з плавним обмеженням відстані. Задача [#192](https://github.com/xliberty2008x/blood-engine/issues/192).
- 2026-12-31 · feat · [Опір і контакт волокон](canopy/README.md) під час повороту та після зупинки, перевірка на трьох профілях. [Задача №195](https://github.com/xliberty2008x/blood-engine/issues/195).
- 2026-12-31 · feat · [Спільне сферичне джерело](skylobe/README.md) освітлює волокна й відбивається у вологій плівці. [Задача №198](https://github.com/xliberty2008x/blood-engine/issues/198).
- feat · [Скручування м’якого шару](twist/README.md) між двома рухомими опорами. Задача [#200](https://github.com/xliberty2008x/blood-engine/issues/200).

- 2027-01-01 · feat · [Просторовий згин](bendarc/README.md) одночасно враховує дві компоненти кривини й переносить переріз без осьового скручування. [Задача №204](https://github.com/xliberty2008x/blood-engine/issues/204).
- 2027-01-01 · feat · [Пружний відгук](loadlag/README.md) під змінним навантаженням для відкритого руху та усталеного циклу. [Задача №206](https://github.com/xliberty2008x/blood-engine/issues/206).
- 2027-01-01 · feat · [Поперечне розширення](bulk/README.md) гнучкої смуги залежно від стискання та свободи ковзання. [Задача №234](https://github.com/xliberty2008x/blood-engine/issues/234).

- 2027-01-01 · feat · [Заокруглення краю](rimarc/README.md) лишає середину перерізу плоскою і плавно загинає обидва краї. [Задача №240](https://github.com/xliberty2008x/blood-engine/issues/240).
- 2027-01-01 · feat · [Вільна частина смуги](seatspan/README.md) визначає допустиме бічне зміщення за краєм опори. [Задача №243](https://github.com/xliberty2008x/blood-engine/issues/243).

- 2026-12-31 · fix · Кулі, що торкаються точно, розходяться після ковзного удару за кілька подій, а не зустрічаються в ту саму мить без кінця. Задача [#18](https://github.com/xliberty2008x/blood-engine/issues/18)
- 2026-12-31 · feat · [Зісковзування наклейки](balls/cue.md#зісковзування-наклейки): за конусом тертя куля йде вбік і слабше. [Задача №18](https://github.com/xliberty2008x/blood-engine/issues/18).
- 2026-12-31 · feat · [Удар одним викликом](balls/web.md) для WebAssembly і C: масиви того, хто викликає, без окремого формату. [Задача №30](https://github.com/xliberty2008x/blood-engine/issues/30).
- 2026-12-31 · feat · [Кулі в повітрі](balls/flight.md): нахил кия, стрибок, масе, удар куль на різній висоті, відскок від борту вгору й виліт за стіл. [Задача №18](https://github.com/xliberty2008x/blood-engine/issues/18).
- 2026-12-31 · fix · [Тіні наживо](live/README.md#мякі-тіні) серед понад 8 куль: лишаються найближчі, а не перші у списку. Повний список більше не зупиняє малювання на процесорі.
- 2026-12-31 · feat · [Форми шкіри з файлу](docs/agents/engine.md#рух): м’язи, що випинаються, кліпання й міміка з morph targets у GLB грають разом із кліпом і переходять у наступний. Файл може дати форму повністю або лише рядками, що змінилися, з нормалями або без. Задачі [№17](https://github.com/xliberty2008x/blood-engine/issues/17) і [№43](https://github.com/xliberty2008x/blood-engine/issues/43).
- 2026-12-30 · feat · [Лапи тримають землю](docs/agents/engine.md#рух): на старті, на повороті, у зупинці й поки один кліп переходить в інший лапа, що стоїть, лишається на місці, а нога над нею згинається. Де нога не дістає, лапа робить короткий крок, а в бігу трохи раніше відривається. Довжина кроку тепер точна: лапи, що піднімаються чи опускаються, її не змінюють. `check` міряє ковзання лап, каже, з якої по яку секунду воно триває, і попереджає, коли модель іде боком. [Задача №17](https://github.com/xliberty2008x/blood-engine/issues/17).
- 2026-12-31 · feat · [Контакт сусідніх ворсинок і дія рідинного містка](tuft/README.md). [Задача №25](https://github.com/xliberty2008x/blood-engine/issues/25).
- 2026-12-31 · feat · [Перший контакт рухомих частинок зі сферами за крок](sweep/README.md). [Задача №42](https://github.com/xliberty2008x/blood-engine/issues/42).
- 2026-12-31 · feat · [Баланс рідини на поверхні після влучання частинок](wetfilm/README.md). [Задача №42](https://github.com/xliberty2008x/blood-engine/issues/42).
- 2026-12-31 · feat · [Експозиція і плавна тональна крива за двома точками](photometry/README.md). [Задача №29](https://github.com/xliberty2008x/blood-engine/issues/29).
- 2026-12-31 · feat · [Вибірки круглої апертури та проєкція на спільну фокальну площину](aperture/README.md). [Задача №29](https://github.com/xliberty2008x/blood-engine/issues/29).
- 2026-12-31 · feat · [Заломлення променя та перетин з площиною](refract/README.md). [Задача №47](https://github.com/xliberty2008x/blood-engine/issues/47).
- 2026-12-31 · feat · [Світло на волокні та два поздовжні відблиски](fibre/README.md). [Задача №25](https://github.com/xliberty2008x/blood-engine/issues/25).
- 2026-12-31 · feat · [Рівновага мокрого волокна й напрямної](capillary/README.md). [Задача №25](https://github.com/xliberty2008x/blood-engine/issues/25).
- 2026-12-31 · feat · [Згин за дугою з перенесенням нормалей](flexure/README.md). [Задача №37](https://github.com/xliberty2008x/blood-engine/issues/37).

- 2026-12-30 · feat · Команда `film` малює [відео зі сцени](docs/agents/engine.md#рух), а з `--frames` лишає й окремі кадри. Кожен такий самий, як намальований окремо. `check --to` проглядає фільм без малювання. [Задача №53](https://github.com/xliberty2008x/blood-engine/issues/53).
- 2026-12-31 · feat · [Відображення в лаку](live/README.md#відображення-в-лаку): лампа, сусідні кулі й стіл, формулою, без карт і шуму. Краї лампи на гладкому лаку тепер збігаються з еталоном. [Задача №49](https://github.com/xliberty2008x/blood-engine/issues/49).
- 2026-12-31 · feat · [М’які тіні наживо](live/README.md#мякі-тіні) від прямокутної лампи: кулі й коробки закривають її частково, без карти тіней і шуму. [Задача №48](https://github.com/xliberty2008x/blood-engine/issues/48).
- 2026-12-30 · feat · [Світло прямокутної лампи наживо](live/README.md#світло-лампи): матове, лак і метал із шорсткістю рахує один шейдер без текстур, таблиць і шуму. Освітленість, ширина відблиску та яскравість куль звірені з `reference/`. Поруч із кадром пишеться лінійне світло `light.f32`. [Задача №47](https://github.com/xliberty2008x/blood-engine/issues/47).
- 2026-12-30 · feat · [Рух у сцені](docs/agents/engine.md#рух): моделі зі скелетом грають свої кліпи (`play`), а моделі, предмети, лампи й камери мають шлях у часі (`moves`). Лапа, що стоїть, не ковзає, поворот на місці лишається, річ можна взяти в лапу. `--time` показує будь-яку мить у кадрі, пакеті й `audit`, а `check` називає ковзання, ривки й поспіх без перегляду відео. Задачі [№17](https://github.com/xliberty2008x/blood-engine/issues/17) і [№53](https://github.com/xliberty2008x/blood-engine/issues/53).
- 2026-12-30 · feat · Скелет із GLB приходить з усім, що треба для кадру: імена суглобів, поверхні з іменами вузлів і матеріалів, UV, кольори вершин. Сітки, підвішені до суглоба, як-от очі, більше не зникають мовчки. Нова `rig.mix` переводить одну позу в іншу. [Задача №17](https://github.com/xliberty2008x/blood-engine/issues/17).
- 2026-12-30 · feat · Кілька готових моделей в одній сцені: розділ `models`, у кожної свій файл, місце, кут і розмір. Повторений файл читається й спрощується один раз, а старі сцени дають ті самі байти. [Задача №70](https://github.com/xliberty2008x/blood-engine/issues/70).
- 2026-12-30 · docs · Репозиторій має [ліцензію MIT](LICENSE). [DEC-004](docs/decisions/DEC-004.md).
- 2026-12-30 · fix · Після семи рев’ю Astra: `audit` звіряє з описом сцени весь `package.json` та відмовляє файлам, які Studio прочитала б інакше. `max_error_mm` став твердою межею в кожній вершині й посередині кожного трикутника. Світіння має колір поверхні. Збірка в Studio після будь-якої відмови лишає моделі, матеріали та світло такими, як були. Новий пакет Blood у корені репозиторію сам потрапляє до збірки й тестів. Збірка й повторне встановлення не втрачають чужої роботи в копії Bloodshot. [PR №19](https://github.com/xliberty2008x/blood-engine/pull/19).
- 2026-12-30 · docs · [Інструкція для змін](CONTRIBUTING.md), [сторож приватного](scripts/guard.py) перед push, [перевірки](.github/workflows/checks.yml) кожного PR і [правила гілок](.github/rulesets/main-and-staging.json). [DEC-003](docs/decisions/DEC-003.md).
- 2026-12-30 · feat · Перший зріз [рушія](docs/agents/engine.md): опис сцени, прорахований кадр, експорт у Roblox і незалежна перевірка пакета. Тканина просвічує, камера нахиляється вбік, 16 променів на піксель дають чистіший кадр, ніж раніше 64. Збирається на Linux і macOS. Є [правки до Bloodshot](vendor/bloodshot/README.md). [DEC-002](docs/decisions/DEC-002.md) знімає паузу в розробці. [PR №19](https://github.com/xliberty2008x/blood-engine/pull/19).
- 2026-12-30 · docs · Підготовлено [дослідження](docs/research/README.md), таблицю похибок, [межі роботи](docs/product/effective-mvp-contract.md) і [спринт 0](docs/operations/sprint-0.md). Перший запис документації, без випуску рушія.
