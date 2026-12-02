# Max Camera Distance 11.4.1: офіційні онлайн-клієнти

Дата перевірки каталогу: **02.12.2026**. Ціль — актуальні офіційні клієнти,
які обслуговуються Blizzard/регіональним офіційним оператором.

## Матриця live

| Гілка | Версія | Interface | Регіони |
| --- | --- | --- | --- |
| Retail / Midnight | 12.1.7 | 120107 | US, EU, KR, TW, CN |
| Mists of Pandaria Classic | 5.5.4 | 50504 | US, EU, KR, TW, CN |
| Burning Crusade Classic Anniversary | 2.5.6 | 20506 | US, EU, KR, TW, CN |
| Classic Era / Hardcore / Season of Discovery client | 1.15.9 | 11509 | US, EU, KR, TW, CN |
| World of Warcraft: Forever | 1.60.1 | 16001 | US, EU, KR, TW, CN |
| Titan Reforged - Chrono (CN) | 3.80.2 | 38002 | CN |

US — Americas & Oceania; EU — Europe; KR — Korea; TW — Taiwan; CN — China.
Мова гри, місцезнаходження гравця та регіон ігрового сервісу — різні параметри.
Приклад: zhCN на EU залишається EU, а enUS на CN залишається CN.
Доступність конкретних режимів Era/Hardcore/SoD визначає оператор регіону.

Titan Reforged — окрема офіційна CN-гілка, а не декларація підтримки старих
приватних серверів Wrath 3.3.5. Її поточний ігровий TOC використовує 38002.
Forever залишається окремим офіційним продуктом з Interface 16001.
Додатковий тестовий Interface Retail PTR 12.2.0 / 120200 не позначає його live-релізом.

## Регіональні збірки

Blizzard може розгортати хотфікси поетапно. Станом на дату перевірки Forever
має build 71139 (версія 1.60.1, Interface 16001). Знімки build 02.12.2026 узято
з дзеркала Gethe/wow-ui-source (version.txt гілок live, classic, forever), бо
службу версій Blizzard не вдалося опитати; щотижнева CI-перевірка виявить
регіональні розходження. Аддон визначає поведінку через сімейство
клієнта й доступність API/CVar; конкретний номер build не є блокуванням.

`GetCurrentRegion` використовується для визначення регіону. За відсутності
читаного результату перевіряється `GetCurrentRegionName`, після чого залишається
UNKNOWN. Регіон не вгадується за мовою, назвами персонажів чи сервера.
В `/mcd status` відображаються ці дані, розпізнаний продукт та дата каталогу.
Статус стосується каталогу сумісних інтерфейсів, а не перевірки підключення до сервера.

Коди sg/xx у таблиці розповсюдження Retail не додаються як окремі регіони
ігрових акаунтів. Матриця акаунтів використовує US/EU/KR/TW/CN.

## Перевірки та межі

- 390 комбінацій продукту, регіону і мови: 338 заявлених та 52 негативні випадки Titan поза CN.
- 13 кодів мови: enUS, enGB, deDE, frFR, esES, esMX, ptBR, itIT, ruRU, koKR, zhCN, zhTW, ukUA.
- Повні сценарії налаштувань для поточних гілок із власним та бібліотечним сховищем профілів.
- Відсутні/захищені регіональні дані, регіональні build-відмінності та відокремлення PTR від live.
- Попередні перевірки AFK, зуму, таймерів, CVar, аур, груп, бібліотек і комплектності архіву.

Підтримка регіону не вимагає перекладу інтерфейсу аддона на кожну мову клієнта:
за відсутності власного перекладу використовується англійський fallback.
Шрифти успадковують сімейства гри. Перевірки не моделюють реальне відображення
кожного символу, taint і захищені фрейми. У самих ігрових клієнтах запуск
не проводився. Архівні адаптери перевіряються як захист від регресій;
їх наявність не розширює заявлену матрицю офіційних поточних продуктів.

## Оновлення каталогу

Джерело даних — `tools/official_clients.json`. Воно містить дату, продукти,
версії, Interface, регіони, знімок build та URL першоджерел.
`python3 tools/generate_tocs.py` генерує з нього `ClientSupport.lua` та TOC.
`--check` виявляє розходження. Дані завантажуються в аддоні локально;
мережеві запити під час гри не виконуються.

Після звірки нових версій слід оновити каталог і повторити `bash check_all.sh`.
Актуальний журнал комплектної збірки: `tests/COMPATIBILITY_RESULTS.txt`.

## Першоджерела

- Дані продуктів Blizzard: `https://us.version.battle.net/v2/products/<product>/versions`.
  Продукти: wow, wow_classic, wow_anniversary, wow_classic_era, wowf, wow_classic_titan.
- Поточні оновлення: https://worldofwarcraft.blizzard.com/en-us/content-update-notes
- Retail 12.1.5: https://worldofwarcraft.blizzard.com/en-us/news/24304162
- Знімки версій гілок: https://github.com/Gethe/wow-ui-source (version.txt)
- Поточні ігри за підпискою, включно з Forever: https://worldofwarcraft.blizzard.com/en-us/
- Офіційні Classic-продукти CN: https://wow.blizzard.cn/classic/home.html
- Офіційний Titan Reforged CN: https://wow.blizzard.cn/news/20260910/43790_1313526.html
- API регіону й мови: https://github.com/Gethe/wow-ui-source/blob/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/LocaleDocumentation.lua

Наявність запису в службі розповсюдження підтверджує опублікований клієнт;
список актуальних ігор додатково звірено з офіційними сторінками продуктів.
