local addonName, ns = ...
local LibStub = _G.LibStub
ns.LocaleData = ns.LocaleData or {}
local L = {}
ns.LocaleData["ukUA"] = L

local AceLocale = LibStub and LibStub("AceLocale-3.0", true)
local AceTable = AceLocale and AceLocale:NewLocale(addonName, "ukUA")

-- ============================================================================
-- Загальні
-- ============================================================================
L["GENERAL_SETTINGS"] = "Загальні налаштування"
L["VERSION_PREFIX"] = "Версія: "

L["MAX_ZOOM_FACTOR"] = "Максимальна дистанція камери"
L["MAX_ZOOM_FACTOR_DESC"] = "Встановлює абсолютну максимальну дистанцію камери (у ярдах), яку може використовувати клієнт гри."

L["MOVE_VIEW_DISTANCE"] = "Швидкість кроку колеса"
L["MOVE_VIEW_DISTANCE_DESC"] = "Наскільки швидко один крок колеса миші чи клавіша зуму рухає камеру (cameraDistanceMoveSpeed). Лише на клієнтах, де цей параметр ще є."

L["ZOOM_TRANSITION"] = "Час переходу Smart Zoom"
L["ZOOM_TRANSITION_DESC"] = "Час у секундах для автоматичних переходів Smart Zoom між станами |cffff5555бій|r, |cff66ccffмаунт|r, AFK, Dragonrace та звичайним станом. Це не керує ручним зумом колесиком."

L["YAW_MOVE_SPEED"] = "Швидкість горизонтального обертання"
L["YAW_MOVE_SPEED_DESC"] = "Регулює швидкість горизонтального обертання камери (Yaw) під час повороту мишею."

L["PITCH_MOVE_SPEED"] = "Швидкість вертикального обертання"
L["PITCH_MOVE_SPEED_DESC"] = "Регулює швидкість вертикального обертання камери (Pitch) під час погляду вгору або вниз."

-- UI / Профіль
L["WARNING_TEXT"] = "|cffffd100Увага:|r цей адон розширює ліміт дистанції камери за межі стандартного повзунка Blizzard, щоб покращити огляд у рейдах, підземеллях і PvP."

L["RELOAD_BUTTON"] = "Перезавантажити UI"
L["RELOAD_BUTTON_DESC"] = "Перезавантажує інтерфейс для застосування критичних змін."

L["RESET_BUTTON"] = "Скинути до стандартних"
L["RESET_BUTTON_DESC"] = "Скидає всі параметри поточного профілю до значень за замовчуванням."

L["SETTINGS_CHANGED"] = "Параметри камери оновлено."
L["SETTINGS_RESET"] = "Профіль скинуто до стандартних значень."
L["DB_NOT_READY"] = "База даних ще не ініціалізована."

-- Minimap
L["SHOW_MINIMAP_BUTTON"] = "Показувати кнопку біля мінікарти"
L["SHOW_MINIMAP_BUTTON_DESC"] = "Вмикає або вимикає іконку адона біля мінікарти."

-- Загальні стани
L["ENABLED"] = "|cff00ff00Увімкнено|r"
L["DISABLED"] = "|cffff0000Вимкнено|r"

-- ============================================================================
-- Smart Zoom (Бій і маунт)
-- ============================================================================
L["COMBAT_SETTINGS"] = "Бойова камера"
L["COMBAT_SETTINGS_WARNING"] = "|cffffd100Логіка системи:|r дистанція камери автоматично змінюється залежно від вашого стану.\n\n|cffffd100Пріоритет:|r |cffff5555Бій|r  >  Телепорт  >  Вікно NPC  >  Плавання  >  |cff66ccffМаунт|r  >  Рибалка  >  Місце  >  |cffffffffЗвичайний|r"

-- Бій
L["AUTO_ZOOM_COMBAT"] = "Автозум у бою"
L["AUTO_ZOOM_COMBAT_DESC"] = "Автоматично віддаляє камеру до заданої дистанції під час входу в бій. |cffff5555Найвищий пріоритет.|r"

L["MAX_COMBAT_ZOOM_FACTOR"] = "Бойова дистанція"
L["MAX_COMBAT_ZOOM_FACTOR_DESC"] = "Цільова дистанція камери, коли ви |cffff5555перебуваєте в бою|r."

L["MIN_COMBAT_ZOOM_FACTOR"] = "Звичайна дистанція"
L["MIN_COMBAT_ZOOM_FACTOR_DESC"] = "Цільова дистанція камери, коли ви |cffffffffпоза боєм|r і |cff66ccffне на маунті|r."

-- Зони
L["ZONES_HEADER"] = "Бойові зони"
L["ZONES_DESC"] = "Виберіть зони, де адон буде |cff00ff00примусово використовувати бойовий зум|r.\n|cff888888Вимкніть окремі зони, якщо хочете м’якшу поведінку камери.|r"

L["ZONE_PARTY"] = "Підземелля"
L["ZONE_RAID"] = "Рейди"
L["ZONE_ARENA"] = "Арени"
L["ZONE_BG"] = "Поля бою"
L["ZONE_SCENARIO"] = "Сценарії / Delves"

L["ZONE_WORLD"] = "Бій у відкритому світі"
L["ZONE_WORLD_DESC"] = "Віддаляє камеру для |cffff5555будь-якого бою|r у відкритому світі. |cffffd100Попередження:|r під час квестингу може відчуватись занадто агресивно."

L["ZONE_WORLD_BOSS"] = "Світові боси / події"
L["ZONE_WORLD_BOSS_DESC"] = "Віддаляє камеру лише під час боїв із босами у відкритому світі (IsEncounterInProgress)."

-- Маунт / Подорожі
L["MOUNT_SETTINGS_HEADER"] = "Маунти й транспорт"
L["AUTO_MOUNT_ZOOM"] = "Автозум на маунті"
L["AUTO_MOUNT_ZOOM_DESC"] = "Автоматично віддаляє камеру, коли ви на маунті або у формі пересування (Druid/Shaman/Evoker). Працює лише |cffffffffпоза боєм|r."

L["MOUNT_ZOOM_FACTOR"] = "Дистанція на маунті"
L["MOUNT_ZOOM_FACTOR_DESC"] = "Цільова дистанція камери під час їзди верхи або пересування."

-- Затримка
L["DISMOUNT_DELAY"] = "Затримка повернення після маунта"
L["DISMOUNT_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції після виходу з маунта або форми пересування."

-- Повідомлення Functions.lua
L["SMART_ZOOM_MSG"] = "Smart Zoom: стан=%s, ціль=%.1f ярдів"
L["SMART_ZOOM_DISABLED_MSG"] = "Smart Zoom вимкнено. Використовуються ручні параметри максимальної дистанції."

-- ============================================================================
-- Додатково
-- ============================================================================
L["ADVANCED_SETTINGS"] = "Додаткові налаштування"

L["REDUCE_UNEXPECTED_MOVEMENT"] = "Згладжувати ривки камери"
L["REDUCE_UNEXPECTED_MOVEMENT_DESC"] = "Зменшує ривки камери, коли вона стикається з рельєфом або об’єктами (Зменшити неочікувані рухи, Smart Pivot)."

L["INDIRECT_VISIBILITY"] = "Зменшене зіткнення камери"
L["INDIRECT_VISIBILITY_DESC"] = "Вмикає поведінку Blizzard зі зменшеним зіткненням камери. Це глобальний параметр клієнта і він діє всюди."
L["INDIRECT_OFFSET"] = "Чутливість зіткнення"
L["INDIRECT_OFFSET_DESC"] = "Керує чутливістю Blizzard до зменшеного зіткнення камери. |cff66ccff0.0|r — мінімум, |cffff555510.0|r — максимум. Стандарт адона береться безпосередньо з поточного клієнта гри. Вищі значення допускають більше перекриття до того, як камера почне наближатися."
L["COLLISION_HEADER"] = "Зіткнення камери"
L["COLLISION_DESC"] = "Загальна поведінка зіткнення камери. Ці параметри |cffffd100глобальні|r й застосовуються всюди, а не лише в бойових контекстах."
L["COLLISION_SUMMARY_TEXT"] = "|cff66ccffЗменшене зіткнення камери:|r %s\n|cff66ccffЧутливість зіткнення:|r %s\n|cff66ccffСилует при перекритті:|r %s\n|cff66ccffЗменшення неочікуваних рухів:|r %s\n|cff888888Ці параметри глобальні й застосовуються всюди.|r"
L["VISUAL_UTILITY_HEADER"] = "Візуальні утиліти"

L["RESAMPLE_ALWAYS_SHARPEN"] = "Підвищити різкість зображення (FSR)"
L["RESAMPLE_ALWAYS_SHARPEN_DESC"] = "Примусово застосовує фільтр різкості (FidelityFX), роблячи зображення чіткішим навіть без апскейлу."
L["RESAMPLE_SHARPEN_MODE_DESC"] = "Глобальне налаштування графіки (ResampleAlwaysSharpen) для всіх персонажів. «Налаштування гри» ніколи його не записує, тож пресети графіки Blizzard та UI-пакети зберігають контроль. Поточне значення гри: %s."

L["SOFT_TARGET_INTERACT"] = "Іконки взаємодії з об’єктами"
L["SOFT_TARGET_INTERACT_DESC"] = "Іконки над травами, рудою, поштовими скриньками, порталами й NPC (Soft Target). Допомагають помітити об’єкт і навести на нього."
L["SOFT_TARGET_ICONS_MODE_DESC"] = "Іконки над травами, рудою, поштовими скриньками, порталами й NPC (Soft Target). Керує глобальним параметром SoftTargetIconGameObject для всіх персонажів і аддонів. «За налаштуванням гри» ніколи його не змінює, тож аддони збирання ресурсів, як-от NodeSight, можуть керувати ним самі. Поточне значення гри: %s."
L["SOFT_TARGET_ICONS_MODE_GAME"] = "За налаштуванням гри (не змінювати)"
L["SOFT_TARGET_ICONS_MODE_ON"] = "Завжди увімкнено"
L["SOFT_TARGET_ICONS_MODE_OFF"] = "Завжди вимкнено"
L["SOFT_TARGET_ICONS_LEGACY"] = "Попередні версії MCD зберегли: %s."

-- ============================================================================
-- Додаткові функції
-- ============================================================================
L["EXTRA_FEATURES"] = "Додаткові функції"

-- Трекер квестів
L["UNTRACK_QUESTS_BUTTON"] = "Зняти відстеження з усіх квестів"
L["UNTRACK_QUESTS_DESC"] = "Миттєво прибирає всі квести з трекера завдань, щоб зменшити візуальне перевантаження."
L["QUEST_TRACKER_EMPTY"] = "Трекер квестів уже порожній."
L["QUEST_TRACKER_CLEARED"] = "Припинено відстеження %d квестів."

-- ActionCam
L["ACTION_CAM_HEADER"] = "Action Cam"
L["ACTION_CAM_DESC"] = "Вмикає приховані параметри Blizzard ActionCam для сучаснішого RPG-відчуття камери."

L["ACTION_CAM_SHOULDER_NAME"] = "Вигляд через плече"
L["ACTION_CAM_SHOULDER_DESC"] = "Зміщує камеру трохи вбік (test_cameraOverShoulder). Містить Smart Offset, який м’яко повертає центр під час сильного наближення."

L["ACTION_CAM_PITCH_NAME"] = "Динамічний нахил"
L["ACTION_CAM_PITCH_DESC"] = "Змінює кут камери залежно від руху персонажа (test_cameraDynamicPitch)."

L["CONFLICT_FIX_MSG"] = "ActionCam: вимкнено «Тримати персонажа по центру», щоб запобігти тремтінню камери."

-- AFK
L["AFK_MODE_HEADER"] = "AFK режим"
L["AFK_MODE_DESC_SAFE"] = "|cff00ff00Безпечний режим:|r якщо UI приховано, натискання |cffffd100ESC|r миттєво поверне інтерфейс і виведе з AFK-режиму."
L["AFK_MODE_ENABLE"] = "Обертання камери в AFK"
L["AFK_MODE_ENABLE_DESC"] = "Автоматично віддаляє й обертає камеру в AFK. Використовує безпечні перевірки стану та не перезаписує ваш CVar швидкості yaw."
L["AFK_HIDE_UI_NAME"] = "Ховати UI в AFK-режимі"
L["AFK_HIDE_UI_DESC"] = "Приховує весь інтерфейс для кінематографічного AFK-режиму. |cffffd100ESC|r безпечно повертає його без очікування скидання AFK-прапорця."
L["AFK_ZOOM_ENABLE_NAME"] = "Змінювати зум в AFK"
L["AFK_ZOOM_ENABLE_DESC"] = "Використовує вибрану відстань в AFK та відновлює попередній зум після виходу з режиму."
L["AFK_ZOOM_DISTANCE_NAME"] = "Відстань камери в AFK"
L["AFK_ZOOM_DISTANCE_DESC"] = "Менші значення наближають камеру до персонажа. Після виходу з AFK відновлюється попередній зум."
L["AFK_DELAY_NAME"] = "Затримка запуску"
L["AFK_DELAY_DESC"] = "Скільки секунд чекати після того, як гра позначить вас AFK, перед запуском кінематографічного режиму."
L["AFK_DIRECTION_NAME"] = "Напрямок обертання"
L["AFK_DIRECTION_DESC"] = "Визначає напрямок обертання камери в AFK-режимі."
L["AFK_DIRECTION_LEFT"] = "Ліворуч"
L["AFK_DIRECTION_RIGHT"] = "Праворуч"
L["AFK_SPEED_NAME"] = "Швидкість обертання"
L["AFK_SPEED_DESC"] = "Нормалізована швидкість MoveView для AFK-обертання. Менші значення дають спокійніший рух."
L["AFK_SKIP_MOUNTED_NAME"] = "Не запускати на маунті"
L["AFK_SKIP_MOUNTED_DESC"] = "Не дозволяє запускати AFK-режим, поки персонаж сидить на маунті."
L["AFK_SKIP_FLYING_NAME"] = "Не запускати під час польоту"
L["AFK_SKIP_FLYING_DESC"] = "Не дозволяє запускати AFK-режим, поки персонаж летить."
L["AFK_RESUME_AFTER_COMBAT_NAME"] = "Відновлювати після бою"
L["AFK_RESUME_AFTER_COMBAT_DESC"] = "Якщо бій перервав AFK-режим, він знову ввімкнеться після завершення бою, якщо ви все ще AFK."

L["AFK_ENTER_MSG"] = "AFK режим: увімкнено (кінематографічне обертання)."
L["AFK_EXIT_MSG"] = "AFK режим: вимкнено (інтерфейс і камера відновлені)."

-- ============================================================================
-- Команди / Допомога
-- ============================================================================

L["ZOOM_SET_MESSAGE"] = "Зум встановлено на %s (%.1f ярдів)"

-- ============================================================================
-- Хуки / Системні повідомлення
-- ============================================================================
L["HOOK_DISABLED_BY_ADDON"] = "|cffff0000Вимкнено MaxCameraDistance|r"
L["HOOK_MOUSE_SPEED_DESC"] = "Швидкість огляду мишею керується окремо в налаштуваннях адона:"
L["HOOK_MOUSE_SPEED_PATH"] = "/mcd config -> Загальні налаштування"




-- ============================================================================
-- Застосовано налаштування / Пресети
-- ============================================================================
L["SETTINGS_APPLIED_FULL"] = "|cff00ff00Застосовано|r — дистанція: %.1f |cff888888(перехід %.2fs)|r"


-- ============================================================================
-- Заголовки / категорії UI
-- ============================================================================
L["COMBAT_HEADER"] = "Бій"
L["ZONE_CATEGORY_PVP"] = "PvP"
L["ZONE_CATEGORY_PVE"] = "PvE"
L["ZONE_ZOOM_FACTOR"] = "Дистанція для зон"
L["ZONE_ZOOM_FACTOR_DESC"] = "Цільова дистанція камери в увімкнених рейдах, підземеллях, аренах, полях бою або сценаріях. Дає змогу тримати меншу бойову дистанцію в інших місцях."
L["DELAY_HEADER"] = "Повернення після бою"
L["DELAY_HEADER_DESC"] = "Віддалення в бою відбувається миттєво. Повернення до |cffffffffзвичайного стану|r затримується залежно від контексту, щоб уникнути смикання камери."

L["ACTION_CAM_SHOULDER_IN_COMBAT_NAME"] = "Камера через плече в бою"
L["ACTION_CAM_SHOULDER_IN_COMBAT_DESC"] = "Увімкнути камеру через плече під час бою."
L["ACTION_CAM_SHOULDER_OUT_OF_COMBAT_NAME"] = "Камера через плече поза боєм"
L["ACTION_CAM_SHOULDER_OUT_OF_COMBAT_DESC"] = "Увімкнути камеру через плече поза боєм."

L["WORLD_COMBAT_ZOOM_FACTOR"] = "Дистанція бою у відкритому світі"
L["WORLD_COMBAT_ZOOM_FACTOR_DESC"] = "Цільова дистанція камери, коли ви в бою у відкритому світі."
L["PARTY_COMBAT_ZOOM_FACTOR"] = "Дистанція бою в групі"
L["PARTY_COMBAT_ZOOM_FACTOR_DESC"] = "Цільова дистанція камери, коли ви в бою в групі, підземеллі, delve або іншому контенті для малої групи."
L["RAID_COMBAT_ZOOM_FACTOR"] = "Дистанція бою в рейді"
L["RAID_COMBAT_ZOOM_FACTOR_DESC"] = "Цільова дистанція камери, коли ви в бою в рейді або іншому контенті для великої групи."
L["GROUP_COMBAT_ZOOM_FACTOR"] = "Дистанція бою в рейді / групі"
L["GROUP_COMBAT_ZOOM_FACTOR_DESC"] = "Цільова дистанція камери, коли ви в бою в групі, підземеллі, рейді або іншому груповому контенті."
L["PVP_COMBAT_ZOOM_FACTOR"] = "Дистанція бою в PvP"
L["PVP_COMBAT_ZOOM_FACTOR_DESC"] = "Цільова дистанція камери, коли ви в бою в PvP-контенті."

L["PROFILES"] = "Профілі"
L["PROFILES_MISSING_LIB_DESC"] = "AceDBOptions-3.0 не знайдено, тому розширене керування профілями недоступне."

L["ZONE_CONTEXT_HEADER"] = "Правила контексту"
L["ZONE_CONTEXT_DESC"] = "Ці перемикачі визначають, чи мають бої в групі, рейді, на полі бою, арені та в сценаріях використовувати власний пресет, чи повертатися до дистанції бою у відкритому світі."
L["ZONE_PARTY_DESC"] = "Використовувати дистанцію бою для групи в підземеллях і груповому контенті. Якщо вимкнути, буде використано дистанцію бою у відкритому світі."
L["ZONE_RAID_DESC"] = "Використовувати дистанцію бою для рейду в рейдовому контенті. Якщо вимкнути, буде використано дистанцію бою у відкритому світі."
L["ZONE_ARENA_DESC"] = "Використовувати дистанцію бою для PvP на аренах. Якщо вимкнути, буде використано дистанцію бою у відкритому світі."
L["ZONE_BG_DESC"] = "Використовувати дистанцію бою для PvP на полях бою. Якщо вимкнути, буде використано дистанцію бою у відкритому світі."
L["ZONE_SCENARIO_DESC"] = "Використовувати дистанцію бою для групи в сценаріях і delves. Якщо вимкнути, буде використано дистанцію бою у відкритому світі."

-- ============================================================================
-- Live Status
-- ============================================================================
L["STATUS_HEADER"] = "Живий статус"
L["STATUS_DESC"] = "Показує поточне рішення системи для зуму та причину, чому було вибрано саме його."
L["STATUS_UNAVAILABLE"] = "Живий статус зараз недоступний."
L["STATUS_ZOOM_STATE"] = "Стан зуму"
L["STATUS_CONTEXT"] = "Підсумковий контекст"
L["STATUS_RAW_CONTEXT"] = "Сирий контекст"
L["STATUS_ZONE_SOURCE"] = "Джерело зони"
L["STATUS_TARGET_DISTANCE"] = "Цільова дистанція"
L["STATUS_COLLISION_ENABLED"] = "Зменшене зіткнення камери"
L["STATUS_COLLISION_OFFSET"] = "Чутливість зіткнення"
L["STATUS_SMART_PIVOT"] = "Зменшення неочікуваних рухів"
L["STATUS_WORLD_FALLBACK"] = "Використовується fallback світу"
L["STATUS_REASON_FLAGS"] = "Прапорці причин"
L["STATUS_ZONE_FLAGS"] = "Прапорці зон"
L["STATUS_YES"] = "Так"
L["STATUS_NO"] = "Ні"
L["STATUS_STATE_NONE"] = "Немає"
L["STATUS_STATE_MOUNT"] = "Маунт"
L["STATUS_STATE_COMBAT"] = "Бій"
L["STATUS_CONTEXT_WORLD"] = "Світ"
L["STATUS_CONTEXT_PARTY"] = "Група"
L["STATUS_CONTEXT_RAID"] = "Рейд"
L["STATUS_CONTEXT_PVP"] = "PvP"
L["STATUS_ZONE_SOURCE_WORLD"] = "Світ"
L["STATUS_ZONE_SOURCE_PARTY"] = "Група"
L["STATUS_ZONE_SOURCE_RAID"] = "Рейд"
L["STATUS_ZONE_SOURCE_ARENA"] = "Арена"
L["STATUS_ZONE_SOURCE_BG"] = "Поле бою"
L["STATUS_ZONE_SOURCE_SCENARIO"] = "Сценарій / Delve"

L["STATUS_REASON_PLAYER"] = "Гравець"
L["STATUS_REASON_GROUP"] = "Група"
L["STATUS_REASON_ENCOUNTER"] = "Сутичка з босом"
L["STATUS_GROUP_INCOMPLETE"] = "дані неповні"
L["SUMMARY_SOLO"] = "Соло"
L["SUMMARY_PARTY"] = "Група %d"
L["SUMMARY_RAID"] = "Рейд %d"
L["SUMMARY_WORLD"] = "Відкритий світ"
L["SUMMARY_YOU_IN"] = "Ви в бою"
L["SUMMARY_YOU_OUT"] = "Ви поза боєм"
L["SUMMARY_ALLY_IN"] = "Союзник у бою"
L["SUMMARY_ALLY_NONE"] = "Серед доступних союзників бій не виявлено"
L["SUMMARY_ALLY_INCOMPLETE"] = "Дані союзників неповні"
L["SUMMARY_ENCOUNTER"] = "Триває сутичка з босом"
L["SUMMARY_THREAT"] = "Бойова камера через загрозу"
L["SUMMARY_TRIGGER_OFF"] = "(тригер вимкнено)"
L["SUMMARY_CAMERA"] = "Режим — %s. Джерело — «%s»"
L["SUMMARY_FRESH"] = "свіжа оцінка: %s"
L["SUMMARY_RETURN"] = "Повернення через %.1f с"
L["STATUS_LAST_DECISION"] = "Останнє рішення камери: %s (%s), %.1f с тому"
L["STATUS_REASON_THREAT"] = "Загроза"
L["STATUS_REASON_MOUNTED"] = "На маунті"
L["STATUS_REASON_WORLD_BOSS"] = "Світовий бос"

-- ============================================================================
-- Пресети
-- ============================================================================
L["PRESET_SETTINGS"] = "Пресети"
L["PRESET_SECTION_HEADER"] = "Пресети дистанції"
L["PRESET_SECTION_DESC"] = "Пресети перетворюють вибір високого рівня на реальні дистанції. Якщо вибрано будь-який пресет, окрім |cffffd100Ручний|r, відповідний повзунок буде |cffff5555заблоковано|r автоматично."
L["PRESET_MANUAL_GROUP_HEADER"] = "Ручний / Звичайний"
L["PRESET_COMBAT_GROUP_HEADER"] = "Бойові пресети"
L["PRESET_MOUNT_GROUP_HEADER"] = "Маунт / Пересування"
L["PRESET_MANUAL"] = "Ручний"
L["PRESET_CLIENT_DEFAULT"] = "Стандарт гри"
L["PRESET_CLOSE"] = "Близько"
L["PRESET_BALANCED"] = "Збалансовано"
L["PRESET_FAR"] = "Далеко"
L["PRESET_MAX"] = "Максимум"
L["PRESET_STATUS_UNAVAILABLE"] = "Статус пресетів недоступний."
L["PRESET_STATUS_MANUAL"] = "Увімкнено ручне керування. Значення повзунка: %.1f ярдів."
L["PRESET_STATUS_LOCKED"] = "Пресет: %s. Ефективна дистанція: %.1f ярдів. Відповідний ручний повзунок заблоковано, доки ви не повернетеся до режиму «Ручний»."
L["PRESET_UNKNOWN"] = "Невідомо"
L["MANUAL_SECTION_HEADER"] = "Ручні параметри камери"
L["MANUAL_SECTION_DESC"] = "Ручні параметри доступні лише тоді, коли відповідний пресет встановлено в режим |cffffd100Ручний|r."
L["MANUAL_COMBAT_HEADER"] = "Ручні дистанції"
L["MANUAL_COMBAT_DESC"] = "Ці повзунки використовуються лише тоді, коли відповідний пресет встановлено в режим «Ручний»."
L["MANUAL_MAX_PRESET"] = "Пресет дистанції"
L["NORMAL_ZOOM_PRESET"] = "Пресет звичайної дистанції"
L["WORLD_COMBAT_PRESET"] = "Пресет бою у відкритому світі"
L["PARTY_COMBAT_PRESET"] = "Пресет бою в групі"
L["RAID_COMBAT_PRESET"] = "Пресет бою в рейді"
L["PVP_COMBAT_PRESET"] = "Пресет бою в PvP"
L["MOUNT_ZOOM_PRESET"] = "Пресет дистанції на маунті"

L["STATUS_DISTANCE_SOURCE"] = "Джерело дистанції"

-- ============================================================================
-- Статус і налагодження
-- ============================================================================
L["DEBUG_SETTINGS"] = "Статус і налагодження"
L["DEBUG_LOGGING_HEADER"] = "Логування в чат"
L["ENABLE_DEBUG_LOGGING"] = "Увімкнути логування"
L["ENABLE_DEBUG_LOGGING_DESC"] = "Виводить у чат налагоджувальну інформацію про зміни станів |cffff5555(бій/маунт/AFK)|r та оновлення CVar."
L["DEBUG_LOGGING_DESC"] = "Ці опції керують тим, що буде виводитися в чат. Блок |cffffd100Живий статус|r вище доступний завжди, навіть якщо логування вимкнено."
L["COMBAT_TRIGGER_HEADER"] = "Тригери бою"
L["COMBAT_TRIGGER_DESC"] = "Виберіть, які події можуть активувати бойовий зум."
L["COMBAT_TRIGGER_PLAYER"] = "Зум, коли я входжу в бій"
L["COMBAT_TRIGGER_PLAYER_DESC"] = "Активує бойовий зум, коли ваш персонаж входить у бій."
L["COMBAT_TRIGGER_GROUP"] = "Зум, коли група або рейд входить у бій"
L["COMBAT_TRIGGER_GROUP_DESC"] = "Активує бойовий зум, коли ваша група або рейд веде бій, навіть якщо ви ще не увійшли в нього напряму. Активна сутичка з рейдовим босом теж враховується. Союзники поза радіусом або в іншій зоні можуть не повідомляти про бій."
L["COMBAT_TRIGGER_THREAT"] = "Також вмикати при загрозі"
L["COMBAT_TRIGGER_THREAT_DESC"] = "Активує бойовий зум, коли у вас є загроза, навіть якщо звичайний бойовий прапорець ще не встиг стабілізуватися."
L["COMBAT_TRIGGER_ENCOUNTER"] = "Зум під час сутичок із босами"
L["COMBAT_TRIGGER_ENCOUNTER_DESC"] = "Активна сутичка з босом вмикає бойову камеру: у рейді разом із груповим тригером, надворі (світові боси) самостійно, навіть якщо ви й союзники ще не в бою."
L["STATUS_TRIGGER_RULES"] = "Правила тригерів"
L["STATUS_ACTIVE_TRIGGERS"] = "Активні тригери"

L["WORLD_COMBAT_RETURN_DELAY"] = "Затримка повернення у світі"
L["WORLD_COMBAT_RETURN_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції після завершення бою у відкритому світі."
L["PARTY_COMBAT_RETURN_DELAY"] = "Затримка повернення в групі"
L["PARTY_COMBAT_RETURN_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції після завершення бою в групі або підземеллі."
L["RAID_COMBAT_RETURN_DELAY"] = "Затримка повернення в рейді"
L["RAID_COMBAT_RETURN_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції після завершення бою в рейді."
L["STATUS_RETURN_DELAYS"] = "Затримки повернення"
L["STATUS_PENDING_RETURN"] = "Очікуване повернення"
L["STATUS_PENDING_RETURN_NONE"] = "Немає відкладеного повернення."
L["STATUS_PENDING_RETURN_ACTIVE"] = "%s: %s, залишилось %.1fс (усього %.1fс)."
L["STATUS_RETURN_KIND_COMBAT"] = "Повернення після бою"
L["STATUS_RETURN_KIND_MOUNT"] = "Повернення після маунта"

L["OCCLUDED_SILHOUETTE_PLAYER"] = "Показувати силует при перекритті"
L["OCCLUDED_SILHOUETTE_PLAYER_DESC"] = "Вмикає силует персонажа Blizzard, коли вашого героя перекривають об’єкти. Це глобальний параметр клієнта і він діє всюди."
L["STATUS_SILHOUETTE"] = "Силует при перекритті"
L["HOOK_SILHOUETTE_DESC"] = "Видимість силуету персонажа керується в налаштуваннях адона:"
L["HOOK_SILHOUETTE_PATH"] = "/mcd config -> Додаткові налаштування -> Візуальні утиліти"
L["HOOK_SILHOUETTE_LABEL_OBSTRUCTED"] = "Показувати силует при перекритті"
L["HOOK_SILHOUETTE_LABEL_OBSCURED"] = "Показувати силует при затіненні"

L["MOUNT_ZOOM_MODE_NAME"] = "Режим зуму на маунті"
L["MOUNT_ZOOM_MODE_DESC"] = "Виберіть, чи має автозум на маунті працювати для всіх маунтів і форм пересування, лише для літаючих маунтів, лише для Skyriding або лише для форм пересування."
L["MOUNT_ZOOM_MODE_ALL"] = "Усі маунти та форми пересування"
L["MOUNT_ZOOM_MODE_FLYING"] = "Лише літаючі маунти"
L["MOUNT_ZOOM_MODE_SKYRIDING"] = "Лише Skyriding"
L["MOUNT_ZOOM_MODE_FORMS"] = "Лише форми пересування"
L["DRAGON_RACE_FP_NAME"] = "Від першої особи під час гонок Dragonriding"
L["DRAGON_RACE_FP_DESC"] = "Тимчасово перемикає камеру в режим від першої особи, коли активна аура гонки Dragonriding, а після завершення повертає керування Smart Zoom."
L["STATUS_MOUNT_MODE"] = "Режим зуму на маунті"
L["STATUS_TRAVEL_SIGNALS"] = "Сигнали пересування"
L["STATUS_MOUNT_ZOOM_ACTIVE"] = "Зум на маунті активний"
L["STATUS_FLYING_MOUNT"] = "Літаючий маунт"
L["STATUS_SKYRIDING"] = "Skyriding"
L["STATUS_DRAGON_RACE"] = "Гонка Dragonriding"
L["STATUS_DRAGON_RACE_FP"] = "Перша особа в гонці"

L["ZOOM_RESTORE_SETTING"] = "Поведінка відновлення зуму"
L["ZOOM_RESTORE_SETTING_DESC"] = "Керує тим, як Smart Zoom відновлює раніше використане значення зуму. |cffffd100Ніколи|r = завжди використовувати налаштовані цілі. |cffffd100Адаптивно|r = відновлювати останній зум лише при поверненні в стан, з якого ви щойно прийшли. |cffffd100Завжди|r = завжди намагатися використати останній збережений зум цього стану, якщо він не виходить за межі ліміту."
L["ZOOM_RESTORE_NEVER"] = "Ніколи"
L["ZOOM_RESTORE_ADAPTIVE"] = "Адаптивно"
L["ZOOM_RESTORE_ALWAYS"] = "Завжди"
L["RESPECT_MANUAL_STATE_ZOOM"] = "Поважати ручний зум у smart-станах"
L["RESPECT_MANUAL_STATE_ZOOM_DESC"] = "Коли Smart Zoom активний для маунта або бою, ручний зум колесом миші зберігається до зміни стану, а не скидається при кожному оновленні."
L["SMART_ZOOM_LIMITS_MAX"] = "Обмежувати макс. дистанцію дистанцією активності"
L["SMART_ZOOM_LIMITS_MAX_DESC"] = "Вимкнено (рекомендовано): Smart Zoom лише переміщує камеру; максимальна дистанція лишається вашою «Макс. дистанцією», тож ви завжди можете відзумитись, а інші аддони чи налаштування гри можуть її змінювати. Увімкнено: максимальна дистанція слідує за дистанцією кожної активності (попередня поведінка)."
L["STATUS_DYNAMIC_BEHAVIOR"] = "Динамічна поведінка"

L["LANGUAGE_SETTING"] = "Мова адона"
L["LANGUAGE_SETTING_DESC"] = "Виберіть мову аддона. Варіант |cffffd100Мова клієнта|r використовує мову гри. Нова мова застосовується одразу; список аддонів гри та назви клавіш оновляться після /reload."
L["LANGUAGE_CLIENT_DEFAULT"] = "Мова клієнта"
L["ADDON_TITLE"] = "Max Camera Distance"
L["MINIMAP_TOOLTIP_OPEN_SETTINGS"] = "Натисніть, щоб відкрити налаштування"

-- Додаткові ключі налагодження/логування
L["DEBUG_LEVEL"] = "Рівень логування"
L["DEBUG_LEVEL_DESC"] = "Визначає мінімальний рівень повідомлень, які будуть виводитися в чат."
L["DEBUG_LEVEL_ERROR"] = "Помилки"
L["DEBUG_LEVEL_WARNING"] = "Попередження"
L["DEBUG_LEVEL_INFO"] = "Інформація"
L["DEBUG_LEVEL_DEBUG"] = "Налагодження"

-- Runtime diagnostics and slash commands
L["CMD_USAGE"] = 'Використання: /mcd config | autozoom [on|off] | automount [on|off] | peek | preset [next|prev] | comfort [on|off] | shoulder [toggle|swap|center|config] | status | perf [reset] | gamepad [cvars] | deps | fastzoom | slowzoom | reset | debug on | debug off'
L["STATUS_STATE_AFK"] = 'AFK'
L["STATUS_STATE_DRAGONRACE_FIRST_PERSON"] = 'Перша особа у гонці'
L["STATUS_STATE_NORMAL"] = 'Звичайний'
L["STATUS_STATE_MANUAL"] = 'Ручний'
L["STATUS_RUNTIME_GUARDS"] = 'Runtime-захист'
L["STATUS_ACTIONCAM_SHOULDER"] = 'ActionCam плече'
L["STATUS_DYNAMIC_PITCH"] = 'Динамічний нахил'


-- Normal Distance baseline header
L["NORMAL_DISTANCE_HEADER"] = "Звичайна дистанція"
L["NORMAL_DISTANCE_HEADER_DESC"] = "Дистанція, до якої камера повертається, коли ви не в бою і не на маунті. Кожна активність нижче — це відхилення від цього базового значення."


-- Adaptive combat return delay
L["ADAPTIVE_RETURN"] = "Адаптивна затримка повернення"
L["ADAPTIVE_RETURN_DESC"] = "Поки ви продовжуєте пулити, камера вимірює тривалість пауз між мобами і чекає рівно стільки, щоб їх перекрити, замість наближатися і одразу віддалятися на кожному пулі. Щойно ви зупиняєтесь, вона сама повертається до вашої налаштованої затримки."
L["ADAPTIVE_RETURN_MAX"] = "Стеля адаптивної затримки"
L["ADAPTIVE_RETURN_MAX_DESC"] = "Найбільше значення, до якого може зрости адаптивна затримка. Ваша налаштована затримка для активності лишається нижньою межею."


-- Per-activity combat contexts (PvE / PvP split)
L["CONTEXT_GROUP_NEUTRAL"] = "Поза активностями"
L["CONTEXT_GROUP_PVP"] = "PvP-активності"
L["CONTEXT_GROUP_PVE"] = "PvE-активності"
L["CONTEXT_WORLD"] = "Відкритий світ"
L["CONTEXT_WORLD_PVP"] = "World PvP"
L["CONTEXT_ARENA"] = "Арена"
L["CONTEXT_BATTLEGROUND"] = "Поле бою"
L["CONTEXT_DUNGEON"] = "Підземелля"
L["CONTEXT_MYTHIC_PLUS"] = "Mythic+"
L["CONTEXT_RAID"] = "Рейд"
L["CONTEXT_SCENARIO"] = "Сценарії та Delve"
L["CONTEXT_WORLD_DESC"] = "Дистанція у бою у відкритому світі поза будь-якою активністю."
L["CONTEXT_WORLD_PVP_DESC"] = "Дистанція просто неба, коли ви позначені для PvP або активний режим війни."
L["CONTEXT_ARENA_DESC"] = "Дистанція на аренах."
L["CONTEXT_BATTLEGROUND_DESC"] = "Дистанція на полях бою та рейтингових полях бою."
L["CONTEXT_DUNGEON_DESC"] = "Дистанція у звичайних, героїчних та міфічних підземеллях."
L["CONTEXT_MYTHIC_PLUS_DESC"] = "Дистанція під час активного проходження ключа Mythic+."
L["CONTEXT_RAID_DESC"] = "Дистанція у рейдах та проти світових босів."
L["CONTEXT_SCENARIO_DESC"] = "Дистанція у сценаріях, Delve та інших інстансованих активностях."
L["CONTEXT_WORLD_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції після бою у відкритому світі."
L["CONTEXT_WORLD_PVP_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції після бою у world PvP."
L["CONTEXT_ARENA_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції після бою на арені."
L["CONTEXT_BATTLEGROUND_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції після бою на полі бою."
L["CONTEXT_DUNGEON_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції після бою у підземеллі."
L["CONTEXT_MYTHIC_PLUS_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції після бою у Mythic+."
L["CONTEXT_RAID_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції після рейдового бою."
L["CONTEXT_SCENARIO_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції після бою у сценарії або Delve."
L["WORLD_PVP_ZOOM"] = "Вважати World PvP окремою активністю"
L["WORLD_PVP_ZOOM_DESC"] = "Коли увімкнено, позначення для PvP або активний режим війни просто неба використовує дистанцію World PvP замість дистанції відкритого світу. Вимкніть, якщо ви позначені постійно і хочете єдину дистанцію для відкритого світу."

-- Reactive Zoom (ported from DynamicCam)
L["REACTIVE_ZOOM_HEADER"] = "Реактивний зум"
L["REACTIVE_ZOOM_DESC"] = "Колесо миші проходить більшу відстань, поки ви його крутите, замість фіксованого кроку на кожен клац. За мотивами Reactive Zoom з DynamicCam."
L["REACTIVE_ZOOM"] = "Реактивний зум колеса"
L["REACTIVE_ZOOM_TOGGLE_DESC"] = "Замінює фіксовані кроки зуму клієнта на пришвидшений плавний зум."
L["REACTIVE_ZOOM_ALWAYS"] = "Додаткові кроки (завжди)"
L["REACTIVE_ZOOM_ALWAYS_DESC"] = "Додається до кожного клацу колеса. Підвищте, щоб один клац проходив далі."
L["REACTIVE_ZOOM_EXTRA"] = "Додаткові кроки (під час прокрутки)"
L["REACTIVE_ZOOM_EXTRA_DESC"] = "Додається зверху, коли камера ще не наздогнала ціль. Саме це робить швидку прокрутку набагато довшою за повільні клаци."
L["REACTIVE_ZOOM_THRESHOLD"] = "Поріг виявлення прокрутки"
L["REACTIVE_ZOOM_THRESHOLD_DESC"] = "Наскільки камера має відставати, перш ніж увімкнуться додаткові кроки. Менше — реагує швидше."
L["REACTIVE_ZOOM_MAX_TIME"] = "Максимальний час зуму"
L["REACTIVE_ZOOM_MAX_TIME_DESC"] = "Верхня межа тривалості одного плавного зуму. Менше — різкіше, більше — плавніше."
L["CAMERA_ZOOM_SPEED"] = "Швидкість анімації зуму"
L["CAMERA_ZOOM_SPEED_DESC"] = "Наскільки швидко камера рухається під час зуму (cameraZoomSpeed Blizzard, раніше «Швидкість зуму клієнта»). Реактивний зум використовує його, щоб розрахувати тривалість зуму."
L["REACTIVE_ZOOM_EASING"] = "Крива зуму"
L["REACTIVE_ZOOM_EASING_DESC"] = "Як плавний зум розподілений у часі. Криві Out стартують одразу і сповільнюються біля цілі — на колесі це відчувається найвідгукливіше."
L["REACTIVE_ZOOM_EASING_OUTQUAD"] = "Відгукливо (Out Quad)"
L["REACTIVE_ZOOM_EASING_OUTCUBIC"] = "Дуже відгукливо (Out Cubic)"
L["REACTIVE_ZOOM_EASING_INOUTQUAD"] = "Плавно (In-Out Quad)"
L["REACTIVE_ZOOM_EASING_LINEAR"] = "Рівномірно (Linear)"

-- Об’ємний туман лише для WoW: Forever
L["FOREVER_FOG_HEADER"] = "WoW: Forever — Об’ємний туман"
L["FOREVER_FOG_DESC"] = "Налаштування графіки лише для Forever. Значення за замовчуванням зчитуються безпосередньо з клієнта гри; зміни одразу записуються у відповідні CVar."
L["FOREVER_FOG_OVERRIDE"] = "Керувати об'ємним туманом"
L["FOREVER_FOG_OVERRIDE_DESC"] = "За замовчуванням вимкнено: туманом керують налаштування графіки гри. Після ввімкнення адон спершу зчитує поточні значення туману (картинка не змінюється), а потім застосовує три параметри нижче."
L["FOREVER_VOLUME_FOG"] = "Об’ємний туман"
L["FOREVER_VOLUME_FOG_DESC"] = "Керує volumeFog. 0 = вимкнено, 1 = увімкнено. Значення гри за замовчуванням: %s."
L["FOREVER_VOLUME_FOG_INTERIOR"] = "Об’ємний туман у приміщеннях"
L["FOREVER_VOLUME_FOG_INTERIOR_DESC"] = "Керує volumeFogInterior для приміщень і підземель. 0 = вимкнено, 1 = увімкнено. Значення гри за замовчуванням: %s."
L["FOREVER_VOLUME_FOG_LEVEL"] = "Якість об’ємного туману"
L["FOREVER_VOLUME_FOG_LEVEL_DESC"] = "Керує volumeFogLevel. Підтримувані значення: від 0 до 3. Значення гри за замовчуванням: %d."
L["FOREVER_VOLUME_FOG_LEVEL_0"] = "0 — Мінімум"
L["FOREVER_VOLUME_FOG_LEVEL_1"] = "1 — Рівень 1"
L["FOREVER_VOLUME_FOG_LEVEL_2"] = "2 — Рівень 2"
L["FOREVER_VOLUME_FOG_LEVEL_3"] = "3 — Максимум"

-- Розширене оточення лише для WoW: Forever
L["FOREVER_ENVIRONMENT_HEADER"] = "WoW: Forever — Розширене оточення"
L["FOREVER_ENVIRONMENT_DESC"] = "Пряме керування CVar наземної рослинності поза межами звичайних графічних повзунків. Повзунок Blizzard «Щільність наземних об’єктів» може перезаписувати ці значення; адон синхронізує зовнішні зміни в профіль, а не конфліктує з клієнтом."
L["FOREVER_GROUND_EFFECT_OVERRIDE"] = "Керувати розширеною рослинністю"
L["FOREVER_GROUND_EFFECT_OVERRIDE_DESC"] = "За замовчуванням вимкнено. Під час першого ввімкнення адон зчитує поточні raw-значення клієнта, тому сама активація не змінює картинку, а потім керує трьома параметрами нижче. Після вимкнення керування всі три CVar скидаються до стандартних значень Forever."
L["FOREVER_RESET_DEFAULT"] = "Скинути"
L["FOREVER_RESET_DEFAULT_DESC"] = "Скинути цей параметр до вбудованого значення за замовчуванням клієнта Forever."
L["FOREVER_GROUND_EFFECT_DENSITY"] = "Щільність рослинності"
L["FOREVER_GROUND_EFFECT_DENSITY_DESC"] = "Прямий CVar groundEffectDensity. Діапазон: 16-256. Значення гри за замовчуванням: %d."
L["FOREVER_GROUND_EFFECT_DIST"] = "Дистанція рослинності"
L["FOREVER_GROUND_EFFECT_DIST_DESC"] = "Прямий CVar groundEffectDist. Діапазон: 32-600. Значення вище стандартного пресету Ground Clutter збільшують дистанцію промальовування трави, квітів, каміння та інших наземних деталей. Значення гри за замовчуванням: %d."
L["FOREVER_GROUND_EFFECT_FADE"] = "Дистанція згасання рослинності"
L["FOREVER_GROUND_EFFECT_FADE_DESC"] = "Прямий CVar groundEffectFade. Практичний діапазон у налаштуванні: 0-600. Значення, близьке до groundEffectDist, зменшує передчасне зникнення рослинності. Значення гри за замовчуванням: %d."

-- ============================================================================
-- Налаштування зсуву плеча (ActionCam)
-- ============================================================================
L["ACTION_CAM_SHOULDER_OFFSET_NAME"] = "Зсув камери за плече"
L["ACTION_CAM_SHOULDER_OFFSET_DESC"] = "Наскільки камера зміщена від центральної лінії персонажа (test_cameraOverShoulder). Більші значення дають виразніший вигляд з-за плеча; від'ємні переносять камеру на інше плече. Значення адона за замовчуванням: 1.0."
L["ACTION_CAM_SHOULDER_RESET"] = "Скинути"
L["ACTION_CAM_SHOULDER_RESET_DESC"] = "Повернути зсув плеча до стандартного значення адона 1.0."
L["ACTION_CAM_SHOULDER_COMPENSATION_NAME"] = "Компенсувати розмір моделі"
L["ACTION_CAM_SHOULDER_COMPENSATION_DESC"] = "Blizzard масштабує зсув плеча за шириною поточної моделі, тому одне й те саме значення виглядає по-різному на таврені, гномі, у формі друїда чи на маунті. Залиште увімкненим для однакового зсуву скрізь; вимкніть, щоб надсилати значення в CVar без змін."
L["ACTION_CAM_SHOULDER_FADE_NAME"] = "Центрувати при наближенні"
L["ACTION_CAM_SHOULDER_FADE_DESC"] = "Плавно повертає зсув до центру під час наближення, щоб лутання та взаємодія лишалися націленими на персонажа. Вимкніть для сталого зсуву на будь-якій відстані."
L["ACTION_CAM_SHOULDER_FADE_END_NAME"] = "Повне центрування нижче"
L["ACTION_CAM_SHOULDER_FADE_END_DESC"] = "Відстань камери в ярдах, на якій зсув стає нульовим."
L["ACTION_CAM_SHOULDER_FADE_START_NAME"] = "Повний зсув вище"
L["ACTION_CAM_SHOULDER_FADE_START_DESC"] = "Відстань камери в ярдах, на якій зсув досягає повного значення. Має бути більшою за відстань центрування."

-- ============================================================================
-- Геймпад
-- ============================================================================
L["GAMEPAD_HEADER"] = "Геймпад"
L["GAMEPAD_DESC_ACTIVE"] = "Forever Gamepad UI (Alpha) увімкнено. Action Camera налаштовується першою нижче; параметри CVar лише для геймпада показуються тільки тоді, коли Blizzard ще не додала їх у власні налаштування."
L["GAMEPAD_DESC_INACTIVE"] = "Forever Gamepad UI (Alpha) вимкнено. Перевизначення адона не застосовуються, а керовані CVar повертаються до стандартних значень клієнта, доки цей режим не буде ввімкнено."
L["GAMEPAD_MANAGE_SPEED_NAME"] = "Керувати швидкістю камери геймпада"
L["GAMEPAD_MANAGE_SPEED_DESC"] = "Дозволяє адону задавати GamePadCameraYawSpeed та GamePadCameraPitchSpeed. За замовчуванням вимкнено, щоб адон не перелаштовував ваш контролер без запиту. Після вимкнення обидва CVar повертаються до стандартних значень клієнта."
L["GAMEPAD_YAW_MULTIPLIER_NAME"] = "Горизонтальна швидкість геймпада"
L["GAMEPAD_YAW_MULTIPLIER_DESC"] = "Множник до стандартної швидкості повороту геймпада в клієнті. Зберігається саме як множник, а не абсолютне число, тому лишається коректним, якщо Blizzard змінить стандартні значення."
L["GAMEPAD_PITCH_MULTIPLIER_NAME"] = "Вертикальна швидкість геймпада"
L["GAMEPAD_PITCH_MULTIPLIER_DESC"] = "Множник до стандартної швидкості нахилу геймпада в клієнті."
L["GAMEPAD_SPEED_RESOLVED"] = "Підсумкове значення:"
L["GAMEPAD_SPEED_CLIENT_DEFAULT"] = "стандарт клієнта"
L["GAMEPAD_FACE_MOVEMENT_NAME"] = "Вимикати поворот за рухом разом із камерою за плече"
L["GAMEPAD_FACE_MOVEMENT_DESC"] = "Тимчасово вимикає поворот персонажа за напрямком руху, коли активна камера через плече. Сучасні клієнти використовують GamePadFaceMovementMaxAngle / Combat; старий GamePadFaceMovement лишається fallback. Початкові значення відновлюються після вимкнення плечової камери."
L["GAMEPAD_WARN_NO_CAMERA_STICK"] = "|cffff5555Камері геймпада не призначено жодного стіка (GamePadCameraStick дорівнює 0), тому клієнт узагалі не надсилає введення камери. Призначте стік у Налаштування > Геймпад.|r"
L["GAMEPAD_WARN_STICK_COLLISION"] = "|cffffcc00Камера геймпада ділить фізичний стік із рухом або курсором. Введення камери буде млявим, доки їх не розділити.|r"
L["GAMEPAD_SPEED_HEADER"] = "Швидкість камери"
L["GAMEPAD_ACTIONCAM_HEADER"] = "Action Camera"
L["GAMEPAD_ACTIONCAM_DESC"] = "Action Camera — перший шар камери для режиму геймпада у Forever. Плечова камера та Dynamic Pitch визначаються раніше за сумісність руху геймпада й додаткові швидкості."
L["GAMEPAD_ACTIONCAM_INACTIVE"] = "|cffffcc00Action Camera призупинена, доки у клієнті Forever не ввімкнено Enable Gamepad UI (Alpha).|r"
L["GAMEPAD_ACTIONCAM_BLOCKED_CENTERED"] = "|cffff5555Action Camera заблокована параметром CameraKeepCharacterCentered. MCD вимикає його перед застосуванням плечової камери/Dynamic Pitch і відновлює ваше початкове значення, коли Action Camera більше не потрібна.|r"
L["GAMEPAD_ACTIONCAM_BLOCKED_REDUCE"] = "|cffff5555Плечову камеру блокує CameraReduceUnexpectedMovement. MCD вимикає його перед застосуванням плечового зсуву та відновлює ваше початкове значення після вимкнення.|r"
L["GAMEPAD_ACTIONCAM_BLOCKED_GENERIC"] = "|cffff5555Сумісність Action Camera ще не готова (%s). Плечова камера/Dynamic Pitch утримуються на нулі, доки блокування не буде усунуто.|r"
L["GAMEPAD_PANEL_HEADER"] = "Ця панель"
L["GAMEPAD_AUTO_OPEN_NAME"] = "Відкривати цю панель після ввімкнення геймпада"
L["GAMEPAD_AUTO_OPEN_DESC"] = "Показує цю панель, коли геймпад стає активним уперше на цьому персонажі, щоб налаштування камери для нього не лишалися прихованими. Ніколи не відкривається в бою й не відкривається вдруге, доки ви не ввімкнете цей параметр знову."
L["GAMEPAD_SPEED_IN_GAME_UI"] = "|cff88ff88Швидкість камери вже є у власних налаштуваннях геймпада в грі, тому тут вона не дублюється.|r"
L["GAMEPAD_ADVANCED_HEADER"] = "Немає в налаштуваннях гри"
L["GAMEPAD_ADVANCED_DESC"] = "CVar камери, які існують в API, але не мають окремого елемента керування в ігровій панелі геймпада. Якщо Blizzard додасть якийсь із них, він зникне звідси автоматично."
L["GAMEPAD_ADVANCED_OVERRIDE_NAME"] = "Керувати цими параметрами"
L["GAMEPAD_ADVANCED_OVERRIDE_DESC"] = "Вимкнено за замовчуванням. Ці API-only значення починаються з вбудованих стандартних значень клієнта. Увімкнення керування спочатку застосовує дефолти; вимкнення повертає ті самі дефолти клієнта."
L["GAMEPAD_PUSH_CAMERA_NAME"] = "Поворот камери курсором біля краю"
L["GAMEPAD_PUSH_CAMERA_DESC"] = "GamePadCursorPushCamera: наскільки швидко камера повертається, коли курсор геймпада досягає краю вікна. 0 повністю вимикає цей поворот."
L["GAMEPAD_TANK_TURN_NAME"] = "Швидкість «танкового» повороту"
L["GAMEPAD_TANK_TURN_DESC"] = "GamePadTankTurnSpeed: за ненульового значення персонаж повертається на місці, як танк, замість стрейфу. 0 лишає стандартний рух."

if AceTable then
    for key, value in pairs(L) do
        AceTable[key] = value
    end
end

L["GAMEPAD_ACTIONCAM_COMPAT_HEADER"] = "Сумісність із геймпадом"

L["GAMEPAD_ACTIONCAM_COMPAT_DESC"] = "На деяких конфігураціях рух персонажа з геймпада може конфліктувати з плечовою камерою. Ця сумісність застосовується лише тоді, коли Action Camera справді потребує плечового зсуву."

-- ActionCam ownership / controller bindings
L["ACTION_CAM_SHOULDER_SWAP"] = "Змінити плече"
L["ACTION_CAM_SHOULDER_SWAP_DESC"] = "Дзеркально перенести поточний зсув камери на інше плече."
L["ACTION_CAM_SHOULDER_CENTER"] = "По центру"
L["ACTION_CAM_SHOULDER_CENTER_DESC"] = "Встановити зсув камери в нуль, не вимикаючи ActionCam."
L["BINDING_HEADER_MAXCAMDISTANCE"] = "Max Camera Distance"
L["BINDING_TOGGLE_SHOULDER"] = "Перемкнути камеру через плече для поточного стану"
L["BINDING_SWAP_SHOULDER"] = "Змінити сторону плеча"
L["BINDING_CENTER_SHOULDER"] = "Центрувати камеру через плече"
L["BINDING_OPEN_CAMERA_SETTINGS"] = "Відкрити налаштування камери"
L["BINDING_PEEK"] = "Огляд на максимальній дистанції (утримувати)"
L["BINDING_TOGGLE_COMBAT_ZOOM"] = "Перемкнути бойовий зум"
L["BINDING_TOGGLE_MOUNT_ZOOM"] = "Перемкнути зум на маунті"
L["COMFORT_APPLY"] = "Комфортний режим (заколисування)"
L["COMFORT_APPLY_DESC"] = "Одна кнопка: зменшує неочікуваний рух камери, вимикає камеру з-за плеча й динамічний нахил, прибирає тряску камери та екрана, вимикає повноекранні ефекти скайрайдингу. Тряска й ефекти скайрайдингу лишаються налаштуваннями гри; «Повернути» відновлює попередні значення."
L["COMFORT_RESTORE"] = "Повернути налаштування, що були до комфортного режиму"
L["COMFORT_RESTORE_DESC"] = "Відновлює тряску, ефекти скайрайдингу та параметри камери, які були до застосування комфортного режиму."
L["MSG_COMFORT_APPLIED"] = "Комфортний режим застосовано: змінено %d параметрів, пропущено %d (немає в цьому клієнті або заблоковано в бою)."
L["MSG_COMFORT_PENDING"] = "Залишилося відновити параметрів: %d. Попередні значення збережено. Повтори /mcd comfort off."
L["UI_PROFILE_CHANGED"] = "Активний профіль змінився. Дію скасовано."
L["MSG_COMFORT_RESTORED"] = "Налаштування, що були до комфортного режиму, відновлено."
L["MSG_COMFORT_NOTHING"] = "Комфортний режим не застосовано; нічого відновлювати."
L["STATUS_STATE_INDOOR"] = "У приміщенні"
L["STATUS_RETURN_KIND_INDOOR"] = "Повернення після приміщення"
L["MOUNT_ZOOM_ON_TAXI"] = "Дистанція маунта під час польоту на таксі"
L["MOUNT_ZOOM_ON_TAXI_DESC"] = "Камера віддаляється до дистанції маунта, поки ви летите маршрутом польотів, і повертається після приземлення."
L["MOUNT_ZOOM_IN_VEHICLE"] = "Дистанція маунта в транспорті"
L["MOUNT_ZOOM_IN_VEHICLE_DESC"] = "Камера віддаляється до дистанції маунта, поки ви керуєте транспортом або їдете в ньому. Деякий транспорт має власну камеру гри, і тоді діє вона."
L["INDOOR_HEADER"] = "Приміщення"
L["INDOOR_ZOOM"] = "Окрема дистанція в приміщенні"
L["INDOOR_ZOOM_DESC"] = "Поза боєм камера наближається в печерах і будівлях, щоб не впиратися в стіни. Потрібен увімкнений бойовий зум або зум на маунті."
L["INDOOR_ZOOM_FACTOR"] = "Дистанція в приміщенні"
L["INDOOR_ZOOM_FACTOR_DESC"] = "Дистанція камери в приміщенні поза боєм."
L["INDOOR_ZOOM_IN_INSTANCES"] = "Також у підземеллях і рейдах"
L["INDOOR_ZOOM_IN_INSTANCES_DESC"] = "Вимкнено: дистанція в приміщенні діє лише у відкритому світі. Увімкнено: також у закритих частинах підземель між пулами."
L["INDOOR_RETURN_DELAY"] = "Затримка повернення після приміщення"
L["INDOOR_RETURN_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції, коли ви виходите назовні. Не дає камері смикатися, коли ви йдете вздовж дверного прорізу."
L["STATUS_STATE_INTERACTION"] = "Розмова з NPC"
L["UI_PLACES_PAGE"] = "Місця та NPC"
L["INTERACTION_HEADER"] = "Розмова з NPC"
L["INTERACTION_ZOOM"] = "Наближати камеру під час розмови з NPC"
L["INTERACTION_ZOOM_DESC"] = "Поки відкрите вікно торговця, квесту, банку, пошти, аукціону тощо, камера наближається; після закриття повертається попередній зум. Бій завжди має пріоритет. Потрібен бойовий зум або зум на маунті."
L["INTERACTION_ZOOM_FACTOR"] = "Дистанція під час розмови з NPC"
L["INTERACTION_ZOOM_FACTOR_DESC"] = "Дистанція камери, поки відкрите вікно NPC."
L["STATUS_STATE_HOUSE"] = "Будинок"
L["HOUSE_HEADER"] = "Житло"
L["HOUSE_ZOOM"] = "Окрема дистанція всередині будинку"
L["HOUSE_ZOOM_DESC"] = "Поза боєм в інтер'єрі будинку діє власна дистанція камери. Поки відкритий редактор будинку, Smart Zoom завжди стає на паузу й не чіпає камеру редактора. Потрібен бойовий зум або зум на маунті."
L["HOUSE_ZOOM_FACTOR"] = "Дистанція в будинку"
L["HOUSE_ZOOM_FACTOR_DESC"] = "Дистанція камери в інтер'єрі будинку поза боєм."
L["STATUS_STATE_CITY"] = "Місто / таверна"
L["CITY_HEADER"] = "Міста й таверни"
L["CITY_ZOOM"] = "Окрема дистанція в містах і тавернах"
L["CITY_ZOOM_DESC"] = "Поза боєм у зоні відпочинку (столиці й таверни) діє власна дистанція камери. Там, де діють «Приміщення» або дистанція будинку, вони мають пріоритет. Потрібен бойовий зум або зум на маунті."
L["CITY_ZOOM_FACTOR"] = "Дистанція в місті"
L["CITY_ZOOM_FACTOR_DESC"] = "Дистанція камери в містах і тавернах поза боєм."
L["BINDING_NEXT_PRESET"] = "Наступний пресет дистанції"
L["BINDING_PREV_PRESET"] = "Попередній пресет дистанції"
L["MSG_PRESET_USAGE"] = "Використання: /mcd preset [next|prev|close|balanced|far|max|default|manual]"
L["MSG_PRESET_UNAVAILABLE"] = "Для поточної ситуації пресетів дистанції немає (приміщення, будинок, місто, NPC, AFK)."
L["MSG_PRESET_CHANGED"] = "Пресет «%s»: %s"
L["CITY_RETURN_DELAY"] = "Затримка повернення після міста"
L["CITY_RETURN_DELAY_DESC"] = "Затримка перед поверненням до звичайної дистанції, коли ви виходите із зони відпочинку, щоб камера не смикалася на її межі."
L["STATUS_RETURN_KIND_CITY"] = "Повернення після міста"
L["STATUS_RETURN_KIND_INTERACTION"] = "Повернення після вікна NPC"
L["UI_CASTS_PAGE"] = "Телепорт, рибалка, плавання"
L["TELEPORT_HEADER"] = "Камінь повернення і телепорти"
L["TELEPORT_ZOOM"] = "Окрема дистанція під час телепорту"
L["TELEPORT_ZOOM_DESC"] = "Поки ви використовуєте камінь повернення чи телепорт, камера переходить на свою дистанцію рівно за час касту — і приходить туди саме в мить телепорту. Перерваний каст повертає камеру. Бій завжди має пріоритет. Потрібен бойовий зум або зум на маунті."
L["TELEPORT_ZOOM_FACTOR"] = "Дистанція телепорту"
L["TELEPORT_ZOOM_FACTOR_DESC"] = "Дистанція, на яку камера переходить під час касту."
L["FISHING_HEADER"] = "Рибалка"
L["FISHING_ZOOM"] = "Окрема дистанція під час рибалки"
L["FISHING_ZOOM_DESC"] = "Поки ви рибалите, камера тримає свою дистанцію; після того як вудку витягнуто, вона чекає затримку повернення, тож новий закид не рухає камеру. Бій завжди має пріоритет. Потрібен бойовий зум або зум на маунті."
L["FISHING_ZOOM_FACTOR"] = "Дистанція рибалки"
L["FISHING_ZOOM_FACTOR_DESC"] = "Дистанція камери під час рибалки."
L["FISHING_RETURN_DELAY"] = "Затримка після рибалки"
L["FISHING_RETURN_DELAY_DESC"] = "Скільки камера чекає після рибалки, перш ніж повернутись, щоб можна було закинути знову."
L["STATUS_STATE_TELEPORT"] = "Телепорт"
L["STATUS_STATE_FISHING"] = "Рибалка"
L["STATUS_RETURN_KIND_FISHING"] = "Повернення після рибалки"
L["SWIM_HEADER"] = "Плавання"
L["SWIM_ZOOM"] = "Окрема дистанція під час плавання"
L["SWIM_ZOOM_DESC"] = "Поки ви пливете — пішки чи на водному маунті — камера тримає свою дистанцію; після виходу з води вона чекає затримку повернення, тож гойдання на поверхні не смикає камеру. Вікна NPC і бій мають пріоритет. Потрібен бойовий зум або зум на маунті."
L["SWIM_ZOOM_FACTOR"] = "Дистанція плавання"
L["SWIM_ZOOM_FACTOR_DESC"] = "Дистанція камери під час плавання."
L["SWIM_RETURN_DELAY"] = "Затримка після плавання"
L["SWIM_RETURN_DELAY_DESC"] = "Скільки камера чекає після виходу з води, перш ніж повернутись."
L["STATUS_STATE_SWIMMING"] = "Плавання"
L["STATUS_RETURN_KIND_SWIMMING"] = "Повернення після плавання"
L["UI_SPEC_PROFILES"] = "Профіль за спеціалізацією"
L["UI_SPEC_PROFILES_ENABLE"] = "Перемикати профіль разом зі спеціалізацією"
L["UI_SPEC_PROFILES_ENABLE_DESC"] = "Після зміни спеціалізації (або групи талантів при подвійній спеціалізації) вмикається вибраний для неї профіль. Зберігається для кожного персонажа окремо; без вибору профіль не змінюється."
L["UI_SPEC_SLOT"] = "Група талантів %d"
L["UI_SPEC_PROFILE_NONE"] = "Не перемикати"
L["MSG_SPEC_PROFILE"] = "Профіль для цієї спеціалізації: %s."

-- Native settings window
L["UI_OVERVIEW"] = "Огляд"
L["UI_OVERVIEW_DESC"] = "Основні налаштування камери в одному місці. Решта параметрів доступна у вкладках ліворуч. Зміни застосовуються одразу."
L["UI_APPLY_FAILED"] = "Не вдалося застосувати параметр. Технічну помилку виведено в чат."
L["UI_QUICK_ACTIONS"] = "Швидкі дії"
L["UI_RESULT_COUNT"] = "Параметрів: %d"
L["UI_SEARCH"] = "Пошук налаштувань…"
L["UI_SEARCH_RESULTS"] = "Результати пошуку"
L["UI_NO_RESULTS"] = "Немає відповідних налаштувань для цього клієнта."
L["UI_HELP_TITLE"] = "Налаштування камери"
L["UI_HELP_DESC"] = "Наведіть курсор на параметр, щоб побачити пояснення. Зміни діють одразу."
L["UI_DISABLED"] = "Цей параметр недоступний у поточному режимі."
L["UI_CURRENT_PROFILE"] = "Профіль"
L["UI_SELECT_PROFILE"] = "Вибрати профіль"
L["UI_NEW_PROFILE"] = "Назва нового профілю"
L["UI_NEW_PROFILE_DESC"] = "Створити профіль та перейти до нього. Назва — від 1 до 80 байтів. Наявна назва відкриє відповідний профіль."
L["UI_COPY_PROFILE"] = "Копіювати налаштування з"
L["UI_COPY_PROFILE_DESC"] = "Замінити налаштування поточного профілю параметрами вибраного."
L["UI_DELETE_PROFILE"] = "Видалити профіль"
L["UI_CONFIRM"] = "Підтвердити"
L["UI_CANCEL"] = "Скасувати"
L["UI_CONFIRM_DESC"] = "Це змінить або видалить збережені налаштування."
L["UI_INVALID"] = "Некоректне значення. Перевірте введені дані."
L["UI_SELECT"] = "Вибрати…"
L["UI_CREATE"] = "Створити"
L["UI_CLOSE"] = "Закрити"
L["UI_DISTANCE"] = "Дистанція"

L["UI_ACTIVITY_PRESET"] = "Пресет дистанції"
L["UI_RETURN_DELAY"] = "Затримка повернення (секунди)"
L["UI_FOREVER_GRAPHICS"] = "Графіка Forever"

L["UI_YARDS"] = "ярди"
L["UI_YARDS_SHORT"] = "ярд."
L["CONTEXT_SCENARIO_CLASSIC"] = "Сценарії"

-- /mcd perf
L["PERF_HEADER"] = "Лічильники роботи за останні %.0f с"
L["PERF_HINT"] = "Виконайте /mcd perf reset перед ключем чи пулом, а після нього — /mcd perf."
L["PERF_RESET"] = "Лічильники скинуто."
L["PERF_RESET_BUTTON"] = "Скинути лічильники"
L["PERF_EVENTS"] = "Оброблені події"
L["PERF_UNITFLAGS"] = "Отримано UNIT_FLAGS"
L["PERF_CAMERAPASSES"] = "Рішення камери"
L["PERF_CAMERAANIMATIONS"] = "Анімації камери"
L["PERF_ROSTERSCANS"] = "Перевірки групи"
L["PERF_MEMBERREADS"] = "Читання бою учасників"
L["PERF_GROUPPOLLS"] = "Опитування групового бою"
L["PERF_CVARWRITES"] = "Записи CVar"
L["PERF_UIREBUILDS"] = "Перебудови налаштувань"
L["PERF_UISTATUSUPDATES"] = "Оновлення статусу вікна"
L["SUMMARY_ALLY_UNAVAILABLE_INSTANCE"] = "У цьому інстансі бій союзників не читається; сутички з босами й далі вмикають бойову камеру"
L["SUMMARY_ALLY_UNAVAILABLE"] = "Бій союзників зараз не читається"
L["PERF_SECRETREADS"] = "Секретні (нечитабельні) значення"
L["UI_ACTIVITY_DISTANCES"] = "Дистанції: світ і PvE"
L["UI_WHEEL_PAGE"] = "Колесо миші й зум"
L["UI_WORLD_PAGE"] = "Світ і вигляд"
L["UI_QUESTS_HEADER"] = "Завдання"
L["UI_PVP_DISTANCES"] = "Дистанції: PvP"

-- Quick start and page reset
L["QUICK_START_HEADER"] = "Швидкий старт"
L["QUICK_START_DESC"] = "Застосуйте готове налаштування під свій стиль гри. Змінюються лише бойові тригери, зум на маунті й кілька пов’язаних перемикачів; ваші дистанції лишаються."
L["QUICK_START_HEALER"] = "Лікар або підтримка"
L["QUICK_START_HEALER_DESC"] = "Бойова камера, коли бій починаєте ви, група, загроза або сутичка з босом; адаптивне повернення; зум на маунті."
L["QUICK_START_MELEE"] = "Танк або ближній бій"
L["QUICK_START_MELEE_DESC"] = "Бойова камера від вашого бою, загрози й сутичок із босами, але не від союзників; адаптивне повернення; зум на маунті."
L["QUICK_START_GATHERER"] = "Збирач ресурсів"
L["QUICK_START_GATHERER_DESC"] = "Без бойового зуму, зум на маунті ввімкнено, іконки об’єктів лишаються грі та аддонам збирання, як-от NodeSight."
L["QUICK_START_MINIMAL"] = "Мінімальний"
L["QUICK_START_MINIMAL_DESC"] = "Лише збільшена дистанція камери: без розумного зуму, реактивного зуму, плечової камери й режиму AFK."
L["QUICK_START_APPLIED"] = "Застосовано швидкий старт: %s."
L["UI_RESET_PAGE"] = "Скинути цю сторінку"
L["UI_RESET_PAGE_DESC"] = "Повертає значення за замовчуванням лише для налаштувань цієї сторінки. Інші сторінки й профілі не змінюються."
L["RELOAD_HINT"] = "Введіть /reload, щоб перезавантажити інтерфейс."
L["LANGUAGE_CHANGED"] = "Мову змінено. Список аддонів гри та назви клавіш оновляться після /reload."

-- Chat replies to /mcd commands
L["MSG_QUEST_API_MISSING"] = "API відстеження завдань недоступне в цьому клієнті."
L["MSG_ZOOM_SPEED_REPAIRED"] = "Швидкість зуму камери залишилася %s після перерваного переходу; відновлено %s."
L["MSG_SETTINGS_NOT_READY"] = "Помилка: налаштування ще не готові. Скористайтеся /mcd status для діагностики."
L["MSG_AUTO_COMBAT_ZOOM"] = "Автоматичний бойовий зум"
L["MSG_AUTO_MOUNT_ZOOM"] = "Автоматичний зум на маунті"
L["MSG_SHOULDER_CONTEXT"] = "Плечова камера (поточна ситуація)"
L["MSG_SHOULDER_OFFSET"] = "Зсув плеча: %.2f"
L["MSG_USAGE_SHOULDER"] = "Використання: /mcd shoulder toggle | swap | center | config"
L["MSG_CVAR_CONFLICT"] = "Інший аддон постійно змінює %s. MCD тимчасово перестав його перезаписувати."
L["MSG_GAMEPAD_STATUS"] = "Стан геймпада:"
L["MSG_GAMEPAD_CVARS_HINT"] = " - введіть |cffffff00/mcd gamepad cvars|r, щоб побачити всі CVar геймпада цього клієнта."
L["MSG_FAST_ZOOM"] = "Швидкий ручний зум увімкнено."
L["MSG_SLOW_ZOOM"] = "Повільний ручний зум увімкнено."
L["MSG_RESET_UNAVAILABLE"] = "Помилка: скидання профілю недоступне."
L["MSG_DEBUG_LOGGING"] = "Журнал налагодження"
L["MSG_USAGE_DEBUG"] = "Використання: /mcd debug on | debug off"
L["UI_OPEN"] = "Відкрити"
L["UI_FEATURE_OFF"] = "Цю функцію вимкнено. Увімкніть її, щоб користуватися налаштуваннями нижче."
L["UI_WHEEL_HINT"] = "Shift + коліщатко змінює значення повзунка. Коліщатко без Shift прокручує сторінку."
L["UI_CAT_CAMERA"] = "Камера"
L["UI_CAT_AUTOMATION"] = "Автоматизація"
L["UI_CAT_COMBAT"] = "Бій"
L["UI_CAT_SITUATIONS"] = "Ситуації"
L["UI_CAT_SYSTEM"] = "Профілі та система"
