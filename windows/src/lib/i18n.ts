import { useCallback, useEffect, useState } from "react";

export type UiLanguage = "auto" | "ru" | "en";

const STORAGE_KEY = "dots.uiLanguage";
const LANG_EVENT = "dots-lang-change";

export function getUiLanguage(): UiLanguage {
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (raw === "ru" || raw === "en" || raw === "auto") return raw;
  } catch {
    // ignore storage errors
  }
  return "auto";
}

export function setUiLanguage(lang: UiLanguage): void {
  try {
    window.localStorage.setItem(STORAGE_KEY, lang);
  } catch {
    // ignore storage errors
  }
  window.dispatchEvent(new Event(LANG_EVENT));
}

export function isEnglishUi(lang?: UiLanguage): boolean {
  const effective = lang ?? getUiLanguage();
  if (effective === "en") return true;
  if (effective === "ru") return false;
  return !(navigator.language || "").toLowerCase().startsWith("ru");
}

export const RU_TO_EN: Record<string, string> = {
  // Skins
  "Обсидиан + Титан": "Obsidian + Titanium",
  "Матовая керамика": "Matte Ceramic",
  "Тёмная медь": "Dark Copper",
  "Дымчатый прозрачный": "Smoked Clear",

  // Eye colors
  "Ледяной белый": "Ice White",
  "Янтарный": "Amber",
  "Мятный": "Mint",
  "Лавандовый": "Lavender",

  // Sizes
  "Крошечная": "Tiny",
  "Маленькая": "Small",
  "Обычная": "Medium",
  "Крупная": "Large",
  "Огромная": "Huge",
  "Гигантская": "Giant",

  // Chimes
  "Без звука": "Silent",
  "Щелчок": "Pop",
  "Колокольчик": "Tink",
  "Стекло": "Glass",
  "Мурчание": "Purr",
  "Сигнал": "Ping",
  "Триумф": "Hero",
  "Глубина": "Submarine",
  "Бутылочка": "Bottle",
  "Ветерок": "Blow",
  "Морзе": "Morse",
  "Квак": "Frog",
  "Фанк": "Funk",
  "Бас": "Basso",

  // Card styles
  "ЗДОРОВО": "GREAT",
  "НАПОМИНАНИЕ": "REMINDER",
  "ВАЖНО": "IMPORTANT",
  "ГОТОВО": "DONE",
  "Заметка": "Note",
  "Похвала": "Praise",
  "Напоминание": "Reminder",
  "Важно": "Important",

  // Animations & tricks
  "Подмигнуть": "Wink",
  "Помахать": "Wave",
  "Подпрыгнуть": "Hop",
  "Попрыгать": "Hop",
  "Пируэт": "Pirouette",
  "Сальто": "Backflip",
  "Конфетти": "Confetti",
  "Блин в полёте": "Flying Pancake",
  "Карманная комета": "Pocket Comet",
  "Клюнуть носом": "Nod Off",
  "Воздушный поцелуй": "Blow a Kiss",
  "В наушниках": "Headphones",
  "Кофе-брейк": "Coffee Break",
  "Сердечки": "Hearts",
  "Погладить": "Pet",
  "Сон": "Sleep",
  "Кофе": "Coffee",
  "Комета": "Comet",

  // Pet statuses
  "На связи": "Available",
  "В делах": "Busy",
  "На созвоне": "In a Call",
  "Созвон": "Call",
  "На кофе": "Coffee break",

  // Built-in custom pets
  "Лунная принцесса": "Moon Princess",
  "Кибер-котик": "Cyber Cat",
  "Сакура-кролик": "Sakura Bunny",
  "Ледяной лис": "Ice Fox",
  "Неон-DJ": "Neon DJ",
  "Золотой король": "Golden King",
  "Дымчатый бесёнок": "Smoky Imp",
  "Матча-мишка": "Matcha Bear",
  "Индиго-хакер": "Indigo Hacker",
  "Мой питомец": "My Pet",

  // Common window & button labels
  "Закрыть": "Close",
  "Свернуть": "Minimize",
  "Развернуть": "Maximize",
  "Скрыть": "Dismiss",
  "Очистить": "Clear",
  "Сброс": "Reset",
  "Отмена": "Cancel",
  "Копировать": "Copy",
  "Скопировано": "Copied",
  "Открыть": "Open",
  "Удалить": "Delete",
  "Отправить": "Send",
  "Повторить": "Retry",
  "Настройки": "Settings",
  "Подключить": "Connect",
  "Подключиться": "Connect",
  "Отключиться": "Disconnect",
  "Создать": "Create",
  "Выбрать…": "Browse…",
  "Выкл": "Off",
  "Ошибка": "Error",
  "Подключение…": "Connecting…",
  "Подключено": "Connected",
  "Отключено": "Disconnected",
  "Оффлайн": "Offline",
  "Все": "All",
  "Ты": "You",
  "Чат": "Chat",
  "Реакции": "Reactions",
  "Карточка": "Card",
  "Текст": "Text",
  "Картинка": "Image",
  "Питомец": "Pet",
  "Пауза": "Pause",
  "Продолжить": "Resume",
  "Остановить": "Stop",
  "Дальше": "Next",
  "Запустить": "Start",
  "Старт / Стоп": "Start / Stop",
  "В работе": "Working",
  "Панель управления": "Control Center",

  // Control Center navigation & overview
  "Загрузка настроек…": "Loading settings…",
  "Обзор": "Overview",
  "На экране": "Visible",
  "Скрыт": "Hidden",
  "Внешность": "Appearance",
  "Поведение": "Behavior",
  "Автономно": "Standalone",
  "Звук и голос": "Sound & Voice",
  "Тихо": "Quiet",
  "Помодоро": "Pomodoro",
  "Питомцы": "Pets",
  "Открыть чат с Dots": "Open Dots Chat",
  "Статусы, анимации и последние карточки в одном месте":
    "Status, animations, and recent cards in one place",
  "Быстрый таймер": "Quick Timer",
  "Приложение": "App",
  "Браузер": "Browser",
  "Выключен": "Off",
  "Анимации и фирменные трюки": "Animations & Signature Tricks",
  "Карточек пока не было": "No cards yet",

  // Appearance tab
  "Живое 3D-превью скина, LED-глаза, размер и имя":
    "Live 3D skin preview, LED eyes, size, and name",
  "Нажми, чтобы сменить эмоцию": "Click to cycle mood",
  "Скин корпуса и размер": "Body Skin & Size",
  "HDR-режим": "HDR Mode",
  "Яркость HDR": "HDR Intensity",
  "Поверх всех окон": "Always on Top",
  "Открепить окно": "Unpin Window",
  "Усиленное свечение глаз, акцентов и бликов металла (и Display P3, если экран поддерживает); ночью приглушается":
    "Enhanced eye glow, accents, and metallic highlights (with Display P3 when supported); dims at night",
  "Имя и отображение": "Name & Display",
  "Имя компаньона": "Companion Name",
  "Язык интерфейса": "Interface Language",

  // Custom Pet Section
  "Керамика": "Ceramic",
  "Перламутр": "Pearl",
  "Металл": "Metal",
  "Глянец": "Gloss",
  "Стекло ": "Glass",
  "Спереди": "Front",
  "Сбоку": "Side",
  "Сзади": "Back",
  "Конструктор и свои питомцы": "Pet Studio & Custom Pets",
  "Создай питомца вручную с 3D-превью или вставь JSON из ChatGPT / Claude / Gemini по подписке":
    "Build a pet manually with live 3D preview or paste JSON from ChatGPT / Claude / Gemini",
  "Конструктор": "Studio",
  "Промпт скопирован!": "Prompt copied!",
  "Промпт для ИИ": "AI Prompt",
  "В буфере не найден валидный pet.json": "No valid pet.json found in clipboard",
  "Вставить из буфера": "Paste from Clipboard",
  "Сбросить на базовый": "Reset to Default",
  "Пока нет сохранённых питомцев — открой «Конструктор» или вставь JSON из ИИ.":
    "No saved pets yet — open Studio or paste JSON from AI.",
  "3D-студия питомца": "3D Pet Studio",
  "Название питомца": "Pet name",
  "Корпус: Обычный": "Body: Classic",
  "Корпус: Шар": "Body: Round",
  "Корпус: Вытянутый": "Body: Tall",
  "Корпус: Чиби": "Body: Chibi",
  "Корпус: Жемчуг": "Body: Pearl",
  "Ушки: Обычные": "Ears: Classic",
  "Ушки: Кошачьи": "Ears: Cat",
  "Ушки: Кроличьи": "Ears: Bunny",
  "Ушки: Лисьи": "Ears: Fox",
  "Ушки: Мишка": "Ears: Bear",
  "Ушки: Антенны": "Ears: Antennas",
  "Наушники": "Headphones",
  "Рожки": "Horns",
  "Без ушек": "No Ears",
  "Аксессуар: Нет": "Accessory: None",
  "Аксессуар: Нимб": "Accessory: Halo",
  "Аксессуар: Корона": "Accessory: Crown",
  "Аксессуар: Бантик": "Accessory: Bow",
  "Аксессуар: Очки": "Accessory: Glasses",
  "Аксессуар: Росток": "Accessory: Sprout",
  "Аксессуары": "Accessories",
  "Нимб": "Halo",
  "Корона": "Crown",
  "Тиара": "Tiara",
  "Бантик": "Bow",
  "Очки": "Glasses",
  "Росток": "Sprout",
  "Крылья": "Wings",
  "Ручки: Классика": "Arms: Classic",
  "Ручки: Свето-поды": "Arms: Glow Pods",
  "Ручки: Лапки": "Arms: Paws",
  "Лоб: Нет": "Forehead: None",
  "Лоб: Полумесяц": "Forehead: Crescent",
  "Лоб: Звезда": "Forehead: Star",
  "Лоб: Кристалл": "Forehead: Gem",
  "Лоб: Сердечко": "Forehead: Heart",
  "Светится": "Glow",
  "Наряд: Нет": "Outfit: None",
  "Наряд: Шифоновый шарф": "Outfit: Chiffon Scarf",
  "Наряд: Бабочка": "Outfit: Bow Tie",
  "Наряд: Ошейник": "Outfit: Collar",
  "Наряд: Брошь": "Outfit: Brooch",
  "Брошка: Нет": "Pin: None",
  "Брошка: Звезда": "Pin: Star",
  "Брошка: Сердце": "Pin: Heart",
  "Брошка: Луна": "Pin: Moon",
  "Внутри ушек": "Inner Ears",
  "Глаза: LED": "Eyes: LED",
  "Глаза: Кошачьи": "Eyes: Cat",
  "Глаза: Точки": "Eyes: Dots",
  "Глаза: Звёзды": "Eyes: Stars",
  "Румянец": "Blush",
  "Корпус": "Body",
  "Акцент": "Accent",
  "Глаза": "Eyes",
  "Свечение": "Glow",
  "Сохранить и применить": "Save & Apply",
  "Обычный": "Neutral",
  "Радость": "Happy",
  "Подмиг": "Wink",
  "Сердца": "Hearts",
  "Скопировать JSON": "Copy JSON",
  "JSON скопирован!": "JSON copied!",
  "Вставить JSON": "Paste JSON",
  "JSON вставлен!": "JSON pasted!",
  "Некорректный JSON": "Invalid JSON",
  "3D-детали": "3D Parts",
  "+ Звезда (орбита)": "+ Star (Orbit)",
  "+ Парные бантики": "+ Twin Bows",
  "+ Хвостик": "+ Tail",
  "+ Сердечко": "+ Heart",
  "+ Кольцо": "+ Ring",
  "+ Сфера": "+ Sphere",
  "Нет 3D-деталей — добавь пресет выше или вставь JSON из ИИ.":
    "No 3D parts yet — add a preset above or paste JSON from AI.",
  "Зеркальная пара": "Mirror pair",
  "Дублировать": "Duplicate",
  "Сфера": "Sphere",
  "Капсула": "Capsule",
  "Цилиндр": "Cylinder",
  "Конус": "Cone",
  "Кольцо": "Torus",
  "Куб": "Box",
  "Звезда": "Star",
  "Сердце": "Heart",
  "Полумесяц": "Crescent",
  "Голова": "Head",
  "Спина": "Back",
  "Левая рука": "Left Arm",
  "Правая рука": "Right Arm",
  "Орбита": "Orbit",
  "Без анимации": "No Animation",
  "Парение": "Float",
  "Качание": "Sway",
  "Вращение": "Spin",
  "Пульсация": "Pulse",
  "Форма": "Shape",
  "Крепление": "Attach",
  "Анимация": "Animation",
  "Цвет": "Color",
  "Позиция": "Position",
  "Масштаб": "Scale",
  "Общий": "Uniform",
  "Поворот (°)": "Rotation (°)",
  "Прозрачность": "Opacity",
  "Металличность": "Metalness",
  "Шероховатость": "Roughness",

  // Behavior & System tab
  "Поведение и система": "Behavior & System",
  "Слежение за курсором, модули, чат и хоткеи Windows":
    "Cursor tracking, modules, chat, and Windows hotkeys",
  "Умное поведение": "Smart Behavior",
  "Слежение за курсором": "Cursor Tracking",
  "Следить по всему экрану": "Track Across Entire Screen",
  "Ночной режим визора (23:00–07:00)": "Night Visor Mode (23:00–07:00)",
  "Реакции на низкий заряд батареи (≤ 15%)": "Low Battery Reactions (≤ 15%)",
  "Модули и интеграции": "Modules & Integrations",
  "Отключи Dots / MCP, чтобы питомец работал полностью автономно":
    "Disable Dots / MCP to run the pet completely standalone",
  "Интеграция Dots / MCP (inbox и чат)": "Dots / MCP Integration (inbox & chat)",
  "Открывать чат через": "Open chat via",
  "Сайт (браузер)": "Website (Browser)",
  "URL чата": "Chat URL",
  "Путь к приложению (опционально — автопоиск ChatGPT/Codex)":
    "App path (optional — auto-detects ChatGPT/Codex)",
  "Папка протокола MCP": "MCP Protocol Folder",
  "Связь питомцев (Pet Link / Мини-чат)": "Pet Link / Mini-Chat",
  "Управление и система": "Controls & System",
  "Запускать при входе в Windows": "Launch at Windows Startup",
  "Глобальные горячие клавиши": "Global Hotkeys",
  "Показать / спрятать": "Show / Hide",
  "Спрятать питомца": "Hide pet",
  "Показать питомца": "Show pet",

  // Smart Features Card
  "Умные реакции и парковка": "Smart Reactions & Docking",
  "Края экрана, музыка, сеть/VPN и фокус-автоматизация":
    "Screen edges, music, network/VPN, and focus automation",
  "Парковка к краям экрана (4-Edge Docking)": "4-Edge Screen Docking",
  "Перетащи к краю — спрячется, выглядывая краешком; наведи курсор — вернётся":
    "Drag to an edge to tuck away with a peek; hover to bring back",
  "Авто-парковка во время звонка": "Auto-Dock During Calls",
  "Прячется к краю экрана при активном микрофоне, возвращается после звонка":
    "Tucks to the screen edge when microphone is active, returns after the call",
  "Прятаться при полноэкранном видео": "Hide During Fullscreen Video",
  "Полностью скрывается в полноэкранном плеере или браузере со звуком и возвращается при выходе":
    "Fully hides in fullscreen media players or browsers with audio and reappears on exit",
  "Реакция на музыку (SMTC)": "Music Reaction (SMTC)",
  "Надевает наушники и качается в такт при воспроизведении музыки на ПК":
    "Puts on headphones and grooves along when music plays on PC",
  "Мониторинг сети и VPN": "Network & VPN Monitor",
  "Предупреждает карточкой при обрыве интернета или VPN-туннеля":
    "Shows an alert card if internet or VPN tunnel drops",
  "Авто-DND во время работы Помодоро": "Auto-DND During Pomodoro",
  "Включает «Не беспокоить» на фокус-сессию и снимает на перерыве":
    "Enables Do Not Disturb during focus sessions and clears it on breaks",

  // Sound & Voice tab
  "Озвучка карточек (OpenAI, Gemini, Windows), сигналы и «Не беспокоить»":
    "Card speech (OpenAI, Gemini, Windows), chimes, and Do Not Disturb",
  "Озвучка (TTS)": "Voice (TTS)",
  "Включить озвучку голосом": "Enable Voice Speech",
  "Озвучивать карточки автоматически": "Speak Cards Automatically",
  "Провайдер": "Provider",
  "Голос (например coral / Aoede)": "Voice (e.g. coral / Aoede)",
  "Звук карточек и «Не беспокоить»": "Card Chime & Do Not Disturb",
  "30 мин": "30 min",
  "1 час": "1 hour",
  "До отмены": "Until Off",
  "Тихо во время режима «Не беспокоить»": "Mute During Do Not Disturb",
  "Клик по питомцу мьютит микрофон": "Click Pet to Mute Microphone",

  // Pomodoro tab
  "Фокус-сессии, мини-визор у фигурки и раздельные звуки":
    "Focus sessions, mini-visor HUD, and separate transition chimes",
  "Фокус": "Focus",
  "Перерыв": "Break",
  "Отдых": "Long Break",
  "Показывать мини-визор у фигурки": "Show Mini-Visor Next to Pet",
  "Длительности и периоды": "Durations & Periods",
  "Работа": "Work",
  "Периодов до отдыха": "Periods Before Long Break",
  "Большой перерыв": "Long Break",
  "Звуки переходов": "Transition Chimes",
  "Начало работы": "Work Start",

  // Pets / Pet Link tab
  "Питомцы / Мини-чат": "Pets / Mini-Chat",
  "Связь питомцев macOS ↔ Windows: реакции, карточки и мини-чат":
    "macOS ↔ Windows pet link: reactions, cards, and mini-chat",
  "Подключение к комнате": "Room Connection",
  "Без регистрации — общий код комнаты и опциональное E2EE (AES-256-GCM)":
    "No sign-up — shared room code and optional E2EE (AES-256-GCM)",
  "Включить связь питомцев": "Enable Pet Link",
  "Имя в чате (опционально)": "Chat Display Name (optional)",
  "Папка загрузок": "Downloads Folder",
  "Загрузки\\Dots Companion": "Downloads\\Dots Companion",
  "Relay URL (ws:// или wss://)": "Relay URL (ws:// or wss://)",
  "Код комнаты / инвайт": "Room Code / Invite",
  "Шифрование E2EE (AES-256-GCM из кода комнаты)":
    "E2EE Encryption (AES-256-GCM from room code)",
  "Окно мини-чата": "Mini-Chat Window",
  "Отдельное компактное окно для переписки, отправки анимаций и карточек":
    "Compact standalone window for messaging, animations, and cards",
  "Открыть мини-чат питомцев": "Open Pet Mini-Chat",
  "Также доступно по ПКМ на питомце": "Also available via right-click on the pet",

  // Notification Card
  "Остановить озвучку": "Stop Speaking",
  "Озвучить": "Speak",
  "Показать в Explorer": "Show in Explorer",
  "Показать в Проводнике": "Show in Explorer",
  "Открыть чат": "Open Chat",
  "Быстрый ответ…": "Quick reply…",
  "Открыть мини-чат": "Open Mini-Chat",

  // Timer HUDs
  "5м": "5m",
  "10м": "10m",
  "15м": "15m",
  "30м": "30m",
  "БЫСТРЫЙ ТАЙМЕР": "QUICK TIMER",
  "15м кофе или 19:30 созвон": "15m coffee or 19:30 call",
  "ТАЙМЕР": "TIMER",
  "ВРЕМЯ ВЫШЛО": "TIME'S UP",
  "ПАУЗА": "PAUSED",
  "ФОКУС": "FOCUS",
  "ПЕРЕРЫВ": "BREAK",
  "ОТДЫХ": "REST",
  "Быстрый таймер завершён!": "Quick timer finished!",

  // Update Banner
  "Проверка обновлений…": "Checking for updates…",
  "Проверка…": "Checking…",
  "Актуально ✓": "Up to date ✓",
  "Ошибка — повторить": "Error — retry",
  "Обновления приложения": "App Updates",
  "Установлена актуальная версия": "Latest version installed",
  "Установлена последняя версия. Нажми, чтобы проверить снова.":
    "You're on the latest version. Click to check again.",
  "Проверить обновления": "Check for Updates",
  "Новая версия Dots Companion готова к установке":
    "A new version of Dots Companion is ready to install",
  "Релиз": "Release",
  "Обновить": "Update",
  "Приложение закроется автоматически после запуска установщика":
    "The app will close automatically once the installer starts",
  "Не удалось обновить": "Update failed",

  // Pet Chat Window
  "Мини-чат": "Mini-Chat",
  "Твой статус для собеседника": "Your status for peers",
  "Очистить историю чата": "Clear chat history",
  "Настройки комнаты и сервера": "Room & server settings",
  "Отправлять всем в комнате": "Send to everyone in the room",
  "Снять личный выбор (писать всем)": "Clear direct target (send to all)",
  "Нет подключения к комнате": "Not connected to room",
  "Связь питомцев выключена": "Pet Link is disabled",
  "Сообщений пока нет": "No messages yet",
  "Напиши привет или отправь быструю реакцию ниже":
    "Say hi or send a quick reaction below",
  "лично": "direct",
  "реакция": "reaction",
  "карточка": "card",
  "Удалить сообщение": "Delete message",
  "Написать всем… (@имя для лички)": "Message everyone… (@name for DM)",
  "Написать питомцу…": "Message pet…",
  "Анимация у другого питомца": "Animate Remote Pet",
  "Сразу проиграется на экране собеседника": "Plays immediately on peer's screen",
  "Короткая подпись (необязательно)": "Short caption (optional)",
  "Отправить карточку": "Send Card",
  "Прилетит в визор-пузырь с твоим именем и кнопкой «Ответить»":
    "Arrives as a visor bubble with your name and a Reply button",
  "Заголовок (опционально)": "Title (optional)",
  "Текст карточки…": "Card text…",
  "Стиль": "Style",
  "Озвучить карточку у получателя": "Speak card on recipient's device",

  // Pet Shelf Window
  "Кармашек": "Pocket Shelf",
  "Очистить кармашек": "Clear pocket",
  "Дроп на питомца (быстро — сюда, удержать 0.85с — в чат) или Ctrl+V при наведении":
    "Drop on pet (quick — here, hold 0.85s — to chat) or Ctrl+V on hover",
  "Кармашек пуст": "Pocket is empty",
  "Перетащи картинку, файл, папку, ссылку или текст прямо на питомца — или наведи курсор и нажми Ctrl+V.":
    "Drag an image, file, folder, link, or text onto the pet — or hover and press Ctrl+V.",
  "Изображение · нажми OCR, чтобы вытащить текст": "Image · click OCR to extract text",
  "✓ Готово": "✓ Copied",
  "OCR текст": "OCR Text",
  "Читаю…": "Reading…",
  "✓ Ушло!": "✓ Sent!",
  "В чат": "To Chat",

  // Overlay Drop & Mute / Smart Monitors / PetLink errors
  "В кармашек": "To Pocket",
  "Скриншот из буфера": "Clipboard Screenshot",
  "Прислал картинку (сохранена в папку загрузок)":
    "Sent an image (saved to Downloads folder)",
  "Интернет восстановлен": "Internet connection restored",
  "Пропало подключение к интернету": "Internet connection lost",
  "VPN-туннель отключился": "VPN tunnel disconnected",
  "Укажи код комнаты": "Enter a room code",
  "URL должен начинаться с ws:// или wss://": "URL must start with ws:// or wss://",
  "Не удалось открыть WebSocket": "Failed to open WebSocket",
  "Нет подключения к Pet Link": "Not connected to Pet Link",
  "Обрыв связи при старте передачи": "Connection dropped when starting transfer",
  "сейчас": "just now",

  // Pet Click & Hold Gestures
  "Действия по клику": "Click & Hold Gestures",
  "Назначь действия на клики, удержание и нажатие по карточке":
    "Assign actions to clicks, long press, and card taps",
  "1 клик": "Single click",
  "2 клика": "Double click",
  "3 клика": "Triple click",
  "Удерживание": "Long press",
  "Клик по карточке открывает чат": "Click card to open chat",
  "Ничего": "None",
  "Реакция / анимация": "Reaction / animation",
  "Чат с ИИ": "AI Chat",
  "Мини-чат (Pet Link)": "Mini Chat (Pet Link)",
  "Помодоро (старт/пауза)": "Pomodoro (start/pause)",

  // PetLink Multi-Room & Security
  "Основная": "Main",
  "Общая": "General",
  "Комната": "Room",
  "Комнаты": "Rooms",
  "Подключение": "Connection",
  "Несколько комнат онлайн одновременно, E2EE (AES-256-GCM + PBKDF2) и отдельный мини-чат":
    "Multiple rooms online at once, E2EE (AES-256-GCM + PBKDF2), and standalone mini-chat",
  "Используется незашифрованный ws:// для внешнего сервера — лучше wss://":
    "Unencrypted ws:// is used for a remote server — wss:// is recommended",
  "Шифрование E2EE (AES-256-GCM + PBKDF2)": "E2EE Encryption (AES-256-GCM + PBKDF2)",
  "Все комнаты из списка держатся онлайн одновременно; переключение мгновенное":
    "All saved rooms stay online simultaneously; switching is instant",
  "Название комнаты": "Room name",
  "Код": "Code",
  "Короткий код легко подобрать — лучше 8+ символов или «Код»":
    "Short code is easy to guess — use 8+ chars or click \"Code\"",
  "Добавить": "Add",
  "Добавить комнату": "Add Room",
  "Общая комната": "Public Room",
  "Код активной комнаты": "Active room code",
  "Новый": "New",
  "Короткий код комнаты легко подобрать — рекомендуется 12 символов":
    "Short room code is easy to guess — 12 characters recommended",
  "Общая комната: автоприём файлов ограничен 2 МБ для безопасности":
    "Public room: auto-receiving files is capped at 2 MB for safety",
  "публичная": "public",
  "без кода": "no code",
  "Удалить комнату": "Delete room",
  "Переключить комнату": "Switch room",
  "Пароль (опционально)": "Password (optional)",
  "игра": "game",
  "Мини-игры": "Mini-games",
  "Мини-игры в чате": "Chat Mini-Games",
  "Крестики-нолики": "Tic-Tac-Toe",
  "3 фишки · без ничьих": "3 pieces · no draws",
  "Камень-ножницы-бумага": "Rock-Paper-Scissors",
  "Тайный выбор · счёт": "Secret pick · score",
  "Колесо / монетка": "Wheel / Coin Flip",
  "Колесо выбора": "Choice Wheel",
  "Орёл-решка или 2–6 вариантов": "Coin flip or 2–6 options",
  "Мини-морской бой": "Mini-Battleship",
  "Поле 6×6 · 4 корабля": "6×6 grid · 4 ships",
  "Монетка": "Coin",
  "Колесо": "Wheel",
  "Орёл": "Heads",
  "Решка": "Tails",
  "Подбросит монетку (Орёл / Решка) для обоих участников": "Flips a coin (Heads / Tails) for both players",
  "Пицца": "Pizza",
  "Суши": "Sushi",
  "Бургер": "Burger",
  "Вариант": "Option",
  "Добавить вариант": "Add option",
  "Подбросить монетку": "Flip coin",
  "Крутить колесо": "Spin wheel",
  "Подбросить ещё": "Flip again",
  "Крутить ещё": "Spin again",
  "Крутится…": "Spinning…",
  "Выпало:": "Result:",
  "Раунд": "Round",
  "Соперник": "Opponent",
  "соперника": "opponent",
  "Твой ход": "Your turn",
  "Ход": "Turn:",
  "Победа! 🎉": "You won! 🎉",
  "Победа:": "Winner:",
  "Ничья! 🤝": "Draw! 🤝",
  "Реванш": "Rematch",
  "Ещё раунд": "Next round",
  "Камень": "Rock",
  "Ножницы": "Scissors",
  "Бумага": "Paper",
  "Выбрано ✓": "Picked ✓",
  "Готово ✓": "Picked ✓",
  "Твой выбор": "Your pick",
  "Думает…": "Thinking…",
  "Сделай тайный выбор": "Make a secret pick",
  "Ждём выбор соперника…": "Waiting for opponent…",
  "Расстановка": "Setup",
  "Победа! ⚓": "Victory! ⚓",
  "Случайный": "Random",
  "Действия чата": "Chat actions",
  "Настройки…": "Settings…",
  "Напрямую по локальной сети (LAN P2P)": "Direct over local network (LAN P2P)",
  "Обновления ↻": "Updates ↻",
  "Ошибка ↻": "Error ↻",
  "Твой залп!": "Your shot!",
  "Ход соперника…": "Opponent's turn…",
  "Мой флот (3, 2, 2, 1)": "My fleet (3, 2, 2, 1)",
  "Поле соперника": "Enemy sea",
  "Мой флот": "My fleet",
  "Перемешать": "Shuffle",
  "Готово": "Ready",
  "Ждём готовности соперника…": "Waiting for opponent to be ready…",
  "Попадание даёт доп. ход": "Hit grants an extra turn",
  "Ожидание выстрела соперника…": "Waiting for opponent's shot…",
  "Нейросети": "AI Brain",
  "ИИ": "AI",
  "Мозг Пикси (AI)": "Pixie AI Brain",
  "DeepSeek, OpenAI, Gemini, Claude и локальные модели + голос, умный дроп и хуки": "DeepSeek, OpenAI, Gemini, Claude & local models + voice, smart drop & hooks",
  "Добавь API-ключ любого провайдера ниже или укажи локальный Ollama": "Add an API key for any provider below or point to local Ollama",
  "Спроси Пикси (Ctrl+Alt+Space)": "Ask Pixie (Ctrl+Alt+Space)",
  "Голосом (Ctrl+Alt+V)": "Voice (Ctrl+Alt+V)",
  "Буфер (Ctrl+Alt+E)": "Clipboard (Ctrl+Alt+E)",
  "Провайдеры и API-ключи": "Providers & API Keys",
  "Провайдеры (API и CLI-подписки)": "Providers (API & CLI Subscriptions)",
  "API-ключи хранятся в %APPDATA%\\dots-companion\\ai-config.json, а AGY / Claude / Codex CLI работают по твоим подпискам без ключей": "API keys are stored in %APPDATA%\\dots-companion\\ai-config.json, while AGY / Claude / Codex CLI use your subscriptions with no API keys",
  "CLI найден": "CLI found",
  "CLI не найден": "CLI not found",
  "Путь": "Path",
  "Позвать Пикси встряхиванием курсора": "Summon Pixie by shaking cursor",
  "Быстро помаши мышкой влево-вправо — Пикси прилетит к курсору, даже если была спрятана": "Quickly shake the mouse left-right to summon Pixie to your cursor, even when hidden",
  "Скриншоты сразу в буфер обмена": "Screenshots straight to clipboard",
  "Автоматически копировать новые скриншоты из Pictures\\Screenshots в буфер (для Win+PrtSc и др.)": "Automatically copy new screenshots from Pictures\\Screenshots to clipboard (for Win+PrtSc, etc.)",
  "Удалять файл скриншота после копирования": "Delete screenshot file after copying",
  "Убирать сохранённый файл с диска, как только картинка попала в буфер": "Remove the saved file from disk once the image is in the clipboard",
  "Оркестратор": "Orchestrator",
  "Модели": "Models",
  "Новый чат": "New chat",
  "Напиши продолжение…": "Continue the conversation…",
  "Воркер": "Worker",
  "Воркеры": "Workers",
  "Ход работы": "Worker trace",
  "планирует подзадачи…": "planning subtasks…",
  "отвечает напрямую…": "answering directly…",
  "собирает итог…": "synthesizing answer…",
  "Задача решена напрямую без делегирования": "Solved directly without delegation",
  "Ключи хранятся локально в %APPDATA%\\dots-companion\\ai-config.json или подхватываются из ENV / ~/.config": "Keys are stored locally in %APPDATA%\\dots-companion\\ai-config.json or auto-detected from ENV / ~/.config",
  "Ключ сохранён": "Key saved",
  "Нет ключа": "No key",
  "API-ключ (оставь пустым для авто-поиска в ENV / ~/.config)": "API key (leave blank to auto-detect from ENV / ~/.config)",
  "Показать": "Show",
  "Сохранить": "Save",
  "Сохранено": "Saved",
  "Проверяю…": "Checking…",
  "Проверить и обновить модели": "Test & Fetch Models",
  "Подключено! Найдено моделей:": "Connected! Models found:",
  "Очистить ключ": "Clear Key",
  "Какую модель для чего использовать": "Model Routing by Task",
  "Задай основную модель и при желании назначь отдельные модели под быстрые команды, файлы, буфер и сложный режим": "Choose a default model and optionally override per task (quick actions, vision/files, clipboard, deep mode)",
  "Модель по умолчанию": "Default Model",
  "Быстрый запрос и действия": "Quick Ask & Actions",
  "Спроси Пикси, голос и вызов инструментов (таймеры, Помодоро, Полка)": "Ask Pixie, voice input, and tool calling (timers, Pomodoro, Pocket)",
  "Файлы, картинки и скрины": "Files, Images & Screenshots",
  "Умный дроп на питомца и кнопка ✨ в Полке": "Smart drop onto mascot and ✨ button in Pocket",
  "Текст и буфер обмена": "Text & Clipboard",
  "Хоткей Ctrl+Alt+E: объяснить, перевести или набросать ответ": "Hotkey Ctrl+Alt+E: explain, translate, or draft a reply",
  "Сложные задачи («Глубже»)": "Complex Tasks (Deep Mode)",
  "Когда включён тумблер «Глубже» в окне запроса": "When the Deep toggle is enabled in Quick Ask",
  "Пресет": "Preset",
  "ID модели": "Model ID",
  "Авто": "Auto",
  "Голос и Умный дроп": "Voice & Smart Drop",
  "Распознавание речи (Ctrl+Alt+V) и авто-разбор файлов, брошенных на питомца": "Speech recognition (Ctrl+Alt+V) and auto-analysis of files dropped on mascot",
  "Распознавание речи (STT)": "Speech Recognition (STT)",
  "Встроенное (Windows / Web Speech)": "Built-in (Windows / Web Speech)",
  "Язык распознавания": "Recognition Language",
  "Озвучивать ответы на голосовые запросы": "Speak replies to voice requests",
  "Озвучивать вообще все ответы Пикси": "Speak all Pixie AI replies aloud",
  "Авто-разбор при дропе файла на питомца": "Auto-analyze files dropped on mascot",
  "Если выключено — файлы тихо падают в Полку, а разобрать можно кнопкой ✨ или Alt-дропом": "When off, dropped files go to Pocket quietly; analyze via ✨ button",
  "Дополнительный промпт / стиль общения Пикси (необязательно)": "Custom system prompt / Pixie style (optional)",
  "Например: отвечай максимально кратко, на ты, без воды": "e.g. reply concisely, friendly tone, no filler",
  "Хуки кодинг-агентов": "Coding Agent Hooks",
  "Пикси подпрыгивает и показывает карточку, когда Claude Code, Codex или Antigravity закончили задачу или ждут ответа": "Pixie hops and shows a card when Claude Code, Codex, or Antigravity finishes or needs input",
  "Принимать уведомления от хуков агентов": "Accept coding agent hook notifications",
  "Есть другой notify — установится цепочкой без потери старого": "Existing notify detected — will chain without breaking it",
  "Хуки Claude Code (Stop + Notification) установлены.": "Claude Code hooks (Stop + Notification) installed.",
  "Хуки Claude Code удалены.": "Claude Code hooks removed.",
  "Хук Codex CLI установлен.": "Codex CLI hook installed.",
  "Хук Codex CLI удалён.": "Codex CLI hook removed.",
  "Antigravity / Cursor / любые скрипты": "Antigravity / Cursor / custom scripts",
  "Проверить уведомление": "Send Test Notification",
  "Тестовое событие отправлено Пикси!": "Test notification sent to Pixie!",
  "Настроить": "Configure",
  "Авто по задаче": "Auto by task",
  "Глубже": "Deep",
  "Настройки нейросетей": "AI Brain Settings",
  "Буфер обмена": "Clipboard",
  "Буфер обмена пуст.": "Clipboard is empty.",
  "Объяснить": "Explain",
  "Перевести": "Translate",
  "Ответить": "Reply",
  "Кратко": "Summarize",
  "Суть": "Summary",
  "Перевод": "Translate",
  "Спроси Пикси или дай команду (таймер, помодоро, заметка)…": "Ask Pixie or give a command (timer, pomodoro, note)…",
  "Голосовой ввод (Ctrl+Alt+V)": "Voice input (Ctrl+Alt+V)",
  "Слушаю… нажми ■ чтобы отправить": "Listening… click ■ to send",
  "Думаю…": "Thinking…",
  "Думает": "Thinking with",
  "Распознаю речь…": "Transcribing speech…",
  "В Полку": "To Pocket",
  "Встроенное распознавание речи недоступно — выбери OpenAI или DeepSeek ASR в Настройках → Нейросети.": "Built-in speech recognition unavailable — choose OpenAI or DeepSeek ASR in Settings → AI Brain.",
  "Ошибка распознавания речи": "Speech recognition error",
  "Микрофон недоступен в этом окне.": "Microphone is unavailable in this window.",
  "Нет доступа к микрофону": "Microphone access denied",
};

export function t(ru: string, en?: string): string {
  if (!isEnglishUi()) return ru;
  return en ?? RU_TO_EN[ru] ?? ru;
}

export function useUiLanguage() {
  const [language, setLanguageState] = useState<UiLanguage>(() => getUiLanguage());

  useEffect(() => {
    const sync = () => setLanguageState(getUiLanguage());
    const onStorage = (e: StorageEvent) => {
      if (e.key === null || e.key === STORAGE_KEY) sync();
    };
    window.addEventListener(LANG_EVENT, sync);
    window.addEventListener("storage", onStorage);
    return () => {
      window.removeEventListener(LANG_EVENT, sync);
      window.removeEventListener("storage", onStorage);
    };
  }, []);

  const setLanguage = useCallback((lang: UiLanguage) => {
    setUiLanguage(lang);
    setLanguageState(lang);
  }, []);

  const isEnglish = isEnglishUi(language);
  const tr = useCallback(
    (ru: string, en?: string) => (isEnglish ? (en ?? RU_TO_EN[ru] ?? ru) : ru),
    [isEnglish]
  );

  return { language, setLanguage, isEnglish, t: tr };
}
