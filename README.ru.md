# Dots Companion — кроссплатформенный 3D-компаньон для рабочего стола (macOS и Windows)

[English](README.md) | [Русский](README.ru.md)

[![Dots Companion — 3D Desktop Companion](docs/preview.webp)](docs/Dots_Companion_Flyby_16x9.mp4)

Плавающий 3D-компаньон для **macOS** (`NSPanel`, Apple Silicon `arm64`, macOS 14+, SceneKit + Metal PBR) и **Windows 10/11** (Tauri v2 + Three.js PBR), с нативной **Панелью управления**, встроенным модулем **«Нейросети»** (API + локальные CLI по подписке, голосовой ввод, Smart Drop, хуки кодинг-агентов), **3D-студией питомца** (кастомные скины `pet.json`), отключаемой интеграцией **Dots / MCP**, кроссплатформенной связью питомцев (**Pet Link / Мини-чат** с E2EE + LAN P2P) и опциональными автономными модулями **Lid Awake**, **MagSafe 3 LED** и **Шлюз Mac** на macOS.

- Бандл macOS: `Dots Companion.app` (`guru.shd.alya.companion`, имя по умолчанию — **Dots**, меняется в настройках)
- Исходники: `Sources/` (модульный Swift), `Daemon/` (системный помощник macOS), `windows/` (порт под Windows на Tauri v2 + React + Three.js), `relay/` (лёгкий WebSocket-релей на Node.js), `mcp/` (автономный MCP-сервер на Python 3)
- Ресурсы маскота: `Dots Companion.app/Contents/Resources/BotAssets/` (~60 KB, 100% оригинальный 3D-маскот, ноль сторонних ассетов)

---

## Структура репозитория

| Путь | Зачем нужен |
|---|---|
| `Sources/CompanionState.swift` | Модель состояния `Companion`, `CompanionBranding` (настраиваемое имя и иконка в Dock), `GazeState`, протокол команд (включая `speak`, `timer`, `dnd`, `magsafe` и флаг `speak` у `card`), таймеры, история карточек. |
| `Sources/Bot3DEngine.swift`, `Sources/Bot3DCustomGeometry.swift`, `Sources/Bot3DViews.swift` | Metal PBR 3D-сцена `Bot3DScene`, 4 базовых скина + кастомная 3D-геометрия (`BotBodyMetrics`, накладные наушники, скульптурные ушки, аксессуары, стили глаз и градиентный румянец), тёплый ночной визор, 3D-пропы (`comet`, `coffee`, `skillet`), компактные FIFO-кэши (`Bot3DSnapshot` и `visorCache`), `.memoryless` HDR MSAA на Apple Silicon, `BotBodyFace` и `LiveGazeFace` (прямой вывод в `CALayer` с дедупликацией позы). |
| `Sources/CustomPets.swift`, `Sources/CustomPetRandomizer.swift`, `Sources/PetStudioViews.swift`, `Sources/PetStudioPartsView.swift` | `CustomPetSpec` / `CustomPetStore` (хранение `pet.json` v2 с зеркальными деталями `mirror`, 8 готовых образов, генератор случайных питомцев по 8 архетипам, промпт для ИИ и импорт JSON) и интерактивная 360° **3D-студия питомца** с редактором 3D-деталей. |
| `Sources/MotionAndParticles.swift` | 14 базовых 60 fps 3D-анимаций, 6 фирменных трюков (`SignatureFace`), GPU-дыхание (`AmbientKeyframes`), частицы (`Confetti`, `PetHearts`), круговой жест поглаживания (`PetGestureDetector`), `OverlayView` и карточки (`Bubble`/`CardHost`). |
| `Sources/CardAndTimerStyle.swift` | Общий стиль дымчатого стекла визора (`VisorGlass`), шапка карточек и кнопки действий (🔊/⏹ озвучка, копирование, закрытие), пружинные появления и пульс-кольцо Помодоро. |
| `Sources/EdgeAndSystem.swift` | DND, детектор созвонов (`CoreAudio`), заряд батареи (`IOKit.ps`), системные звуки (`CardChime`), глобальные хоткеи (`GlobalHotKeyManager`), докинг к 4 краям экрана по касанию (`PetDock`, `PetPeekView`). |
| `Sources/Pomodoro.swift` | Полноценный Помодоро-движок (`PomodoroController`), конфиг периодов/перерывов/звуков, чтение/запись `companion-pomodoro.json` и компактный мини-визор `PomodoroHUDView`. |
| `Sources/QuickTimer.swift` | Быстрый таймер обратного отсчёта (`⌃⌥T`) с плавающим мини-визором, паузой/стопом, пресетами и управлением из MCP (`timer`). |
| `Sources/SmartBehaviors.swift` | Вкладка **Поведение** (`BehaviorTabView`): ночной визор, авто-док на созвонах, реакции на батарею, слежение за курсором, докинг у краёв, хоткеи и системные мониторы. |
| `Sources/VoiceTTS.swift` | Опциональная озвучка TTS (`VoiceTTSManager`: OpenAI `gpt-4o-mini-tts` / `tts-1` / `tts-1-hd`, Google Gemini TTS, встроенный офлайн macOS `AVSpeechSynthesizer`), кэш на 24 реплики, глушение на звонках/DND и вкладка **Звук и голос** (`VoiceAndSoundTabView`). |
| `Sources/SystemUtilitiesBridge.swift` | Автономные движки **Lid Awake** и **MagSafe 3 LED** (`IOKit`-датчики крышки/питания/нагрева, проверка внешнего монитора, нативная блокировка экрана, движок недельных расписаний, клиент Unix-сокета демона, установка помощника и CLI в 1 клик). |
| `Sources/SystemMonitorsAndIntegrations.swift` | Глобальный Mute микрофона через `CoreAudio` (`⌃⌥M`), связка Помодоро с авто-DND и MagSafe LED, событийный монитор перегрева, отключения VPN и потери сети (`NWPathMonitor`). |
| `Sources/ControlCenterWindow.swift`, `Sources/NativeWindowStyle.swift`, `Sources/HoverStyle.swift`, `Sources/ControlCenterTabs.swift`, `Sources/CompanionMenus.swift` | Нативное окно **Панели управления** (`NSSplitViewController` + `NSToolbar`, единая дизайн-система кнопок/списков/наведения `DotsHoverTokens`, живой 3D-превью маскота, вкладки Обзор, Нейросети, Внешность и свои питомцы, Поведение, Звук и голос, Питомцы, Помодоро, Lid Awake, MagSafe LED, Шлюз Mac) и компактные меню в строке меню / ПКМ. |
| `Sources/AIBrainModels.swift`, `Sources/AIBrainClient.swift`, `Sources/AIOrchestrator.swift`, `Sources/AIBrainSection.swift`, `Sources/AIQuickAskPanel.swift`, `Sources/AIVoiceInput.swift`, `Sources/AIAgentHooks.swift` | Встроенный модуль **«Нейросети»**: 5 API-провайдеров (`DeepSeek`, `OpenAI` Responses API, `Google Gemini`, `Anthropic Claude`, `Custom/Ollama`) + 3 локальных CLI по подписке (`AGY`, `Claude Code`, `Codex`), маршрутизация моделей по задачам, режим **«Оркестратор»** (автокаталог моделей по сильным сторонам + параллельные воркеры + сводка), многоходовый чат **«Спроси Пикси»** (`⌃⌥Space`, история диалога, булавка поверх окон, компактные действия), разбор буфера (`⌃⌥E`), голосовой ввод Push-to-Talk (`⌃⌥V`, Apple Speech + облачный `.wav` STT), Smart Drop (картинки/PDF/текст) и хуки кодинг-агентов в 1 клик. |
| `Sources/CursorShakeSummon.swift` | Жест **призыва к курсору** (`CursorShakeDetector` / `CursorShakeSummonManager`): быстро помаши курсором влево-вправо — Пикси плавно прилетит прямо к курсору, даже если была спрятана или у края экрана. |
| `Sources/ControlCenterUtilitiesViews.swift` | Вкладки Панели управления для **Lid Awake** и **MagSafe LED** (визуальный разъём MagSafe 3 с LED, таймеры, профили Codex CLI, окно диагностики). |
| `Sources/MacGatewaySection.swift` | Вкладка **Шлюз Mac** (`MacGatewayStore` / `MacGatewayTabView`): живой статус `DotsGateway.app` и OpenAI-туннеля, интерактивные переключатели списков Apple Напоминаний (Чтение/Запись), тумблеры 8 папок, установка/пересборка/удаление в один клик и кнопки прав macOS. |
| `Sources/ScheduleEditorSheet.swift` | Встроенный SwiftUI-редактор недельных расписаний (выбор дней недели, интервалы с переходом через полночь, действие вне интервалов) для Lid Awake и MagSafe LED. |
| `Sources/CompanionDelegate.swift` | Жизненный цикл, `FloatingFigure`, иконка в menu bar (`NSStatusItem`), компактное меню, `InboxWatcher`, плавное энергосберегающее слежение за курсором (50 Гц в движении / 420 мс в простое, без блокировки App Nap, ограничение 24 fps для ProMotion-дыхания), подписки на Apple Music / Spotify. |
| `Sources/MainAndSelfTest.swift` | Точка входа `@main struct AlyaApp` (с учётом настройки иконки в Dock) и автотесты `--self-test` (300-кадровый бенчмарк 3D-рендера, политики Lid Awake/MagSafe, расписания, Помодоро, DND, хоткеи). |
| `Daemon/` | Единый привилегированный помощник (`dots-system-daemon.swift` + `SMCHelper.c/h`) на `/var/run/dots-companion.sock` для `pmset disablesleep` и управления диодом MagSafe 3 через AppleSMC `ACLC`. |
| `gateway/` | Нативный Swift-шлюз **DotsGateway** (`DotsGateway.app`, `EventKitAdapter`, `MusicNative`, `ReminderCore`, `ReminderMapping`, `helper/reminderkit_tree.m`) — единый Streamable HTTP MCP-демон на `127.0.0.1:18766` для Apple Напоминаний, Apple Music, локальных файлов, диагностики и всех 18 команд Пикси. |
| `scripts/` | `install-daemon.sh`, `uninstall-daemon.sh`, `install-gateway.sh`, `uninstall-gateway.sh`, `dots-agent-hook.sh` (хук уведомлений для Claude Code, Codex CLI и любых скриптов) и CLI-обёртки `dots-led` / `codex-led`. |
| `Sources/PetLink.swift`, `Sources/PetLinkLAN.swift`, `Sources/PetLinkGames.swift`, `Sources/PetChatWindow.swift`, `Sources/PetChatGamesView.swift`, `Sources/PetGameSounds.swift`, `Sources/PetQuickReply.swift` | Кроссплатформенный клиент **Связи питомцев** (`URLSessionWebSocketTask`, прямой LAN P2P, `CryptoKit` AES-256-GCM E2EE), отдельное окно **«Мини-чат питомцев»** (чат, 4 мини-игры со звуками, 9 реакций, карточки, статусы, индикатор «печатает…», счётчик непрочитанных) и встроенное поле быстрого ответа прямо внутри карточки уведомления. |
| `relay/` | Лёгкий WebSocket-релей на Node.js без зависимостей (`server.mjs`, `test.mjs`, `README.md`) для связи питомцев между macOS и Windows. |
| `windows/` | Порт под Windows 10/11 (Tauri v2 + Rust + React + Three.js PBR-маскот и 3D-студия, полноценный модуль **«Нейросети»** с API + CLI + хуками в `ai_brain.rs`, призыв к курсору, HDR-режим, CSS GPU-дыхание с остановкой WebGL в простое, нативные окна Windows с тёмным DWM-заголовком, платформенный апдейтер GitHub Releases, отдельное окно мини-чата с играми и звуками, Кармашек). |
| `docs/CUSTOM_PETS.md`, `docs/MAC_GATEWAY.md` | Документация для 3D-студии питомцев (`pet.json`) и нативного модуля **Шлюз Mac (`DotsGateway.app`)**. |
| `relay.mjs`, `relay-test.mjs` | Локальный Node.js HTTP-прототип релея (`/enqueue` + `/api/companion/v1/poll` с Bearer-токеном и rate-limit) и его 17 автотестов (`node relay-test.mjs`). |

> Бинарник `Dots Companion.app/Contents/MacOS/AlyaCompanion`, `_CodeSignature/` и локальные бэкапы исключены через `.gitignore`.

---

## Панель управления и компактное меню

Все настройки собраны в нативном окне **«Панель управления»** (`⌘,` в меню или повторный клик по иконке приложения). В строке меню и ПКМ по фигурке остались только самые частые действия: **Панель управления…**, **Открыть чат**, **Показать / Спрятать**, **Помодоро**, **Lid Awake**, **MagSafe LED**, **Не беспокоить**, **Последняя карточка** и **Выйти**.

### 1. Обзор
- Живые плитки статуса **Dots**, **Помодоро**, **Lid Awake** и **MagSafe LED**.
- Кнопки запуска всех анимаций и 6 фирменных 3D-трюков.
- История последних 10 карточек с повторным открытием в один клик.

### 2. Внешность, 3D-студия, Поведение, Модули и Звук/голос
- **Внешность**: живой 3D-превью `BotBodyFace`, 4 базовых PBR-скина корпуса (`Обсидиан + Титан`, `Матовая керамика`, `Тёмная медь`, `Дымчатый прозрачный`), 4 цвета LED-глаз (`Ледяной белый`, `Янтарный`, `Мятный`, `Лавандовый`), тёплый **ночной визор**, 5 размеров (`36`–`156`), своё имя компаньона (по умолчанию **Dots**) и независимые переключатели иконки в Dock и строке меню.
- **3D-студия и свои питомцы (`pet.json`)** (macOS и Windows): интерактивный 360°-подиум с кнопками ракурсов, 4 формы корпуса (`classic`, `round`, `tall`, `chibi`), 9 стилей ушек и наушников (`classic`, `cat`, `bunny`, `fox`, `bear`, `antenna`, `headphones`, `horns`, `none`), 6 аксессуаров (`none`, `halo`, `crown`, `bow`, `glasses`, `sprout`), 4 стиля глаз (`led`, `cat`, `dots`, `star`) + градиентный румянец, полные PBR-настройки фактуры (`metalness`, `roughness`, `opacity`, пресеты материалов), 8 готовых образов, рандомайзер и кнопка **«Промпт для ИИ» + «Вставить из буфера»** (работает через любую ИИ-подписку без API-ключей). Подробнее — в [docs/CUSTOM_PETS.md](docs/CUSTOM_PETS.md).
- **Поведение и модули**:
  - **Слежение за курсором**: стандартный радиус вокруг питомца + дочерняя настройка **«Следить по всему экрану»** с плавным нелинейным ограничением углов и щадящей частотой опроса.
  - **Опциональный Dots / MCP**: при отключении останавливает чтение `companion-inbox.json` и скрывает чат/статус Dots, превращая питомца в полностью автономного компаньона. Настраиваемый способ открытия чата (**Приложение** или **Сайт (браузер)**) на macOS и Windows.
  - **Опциональные Lid Awake, MagSafe LED и Шлюз Mac** (macOS): отключённые модули полностью скрываются из меню и сайдбара и не опрашиваются в фоне, не трогая системные настройки.
  - Прятки у 4 краёв экрана, авто-док на созвонах, реакции на батарею и музыку, глобальные хоткеи, автозапуск, **Не беспокоить** и **Монитор системы**.
- **Звук и голос**: **14 звуковых пресетов** (Без звука + 13 звуков: Щелчок, Колокольчик, Стекло, Мурчание, Сигнал, Триумф, Глубина, Бутылочка, Ветерок, Морзе, Квак, Фанк, Бас) + опциональная **озвучка TTS** (`OpenAI`, `Google Gemini` или офлайн-голос системы).

### 3. Связь питомцев и отдельное окно «Мини-чат питомцев» (macOS ↔ Windows)
Общение питомцев на разных компьютерах без регистрации:
- **Настройки в Панели управления → Питомцы**: включение/выключение, URL WebSocket-релея (`wss://` через интернет или локальный `ws://`), код комнаты (`Новый` / `Копировать`) и сквозное шифрование **E2EE (`AES-256-GCM`)**.
- **Отдельное окно «Мини-чат питомцев»** (открывается по ПКМ на питомце → **«Мини-чат питомцев…»**, из меню-бара/трея или из Панели управления):
  - **Чат**: переписка с индикатором **«печатает…»** (и анимацией `typing` у питомца), **счётчиком непрочитанных** в меню/сайдбаре и **статусами присутствия** (`Свободен`, `Занят`, `На созвоне`, `Ушёл за кофе`).
  - **Реакции**: 9 3D-анимаций (`Подмигнуть`, `Сердечки`, `Помахать`, `Попрыгать`, `Погладить`, `Сон`, `Кофе`, `Комета`, `Конфетти`) с опциональной подписью.
  - **Карточки**: отправка карточек (`Заметка`, `Похвала`, `Напоминание`, `Важно`) с живым превью и опциональной озвучкой; при входящем сообщении питомец заметно подпрыгивает (или запускает конфетти), играет звук и показывает карточку с **быстрым ответом прямо на рабочем столе**.

### 4. Помодоро
- Живой неоновый прогресс-ринг, `Старт / Стоп`, `Пауза / Продолжить`, `Дальше` и переключатель мини-визора у фигурки.
- Настройка длительности работы (`15/20/25/30 мин`), перерыва (`5/10/15 мин`), периодов (`2/3/4/6`), большого перерыва (`15/20/25/30 мин`) и раздельных звуков работы и перерыва.
- **Автоматизация фокуса**: опциональный **Авто-DND** во время работы (снимается на перерыве/стопе, не трогая ручной DND) и **подсветка MagSafe LED** по фазе (отдельные режимы на фокус и перерыв).
- Синхронизация состояния в `~/.config/dots-companion/companion-pomodoro.json` (`0600`, на Windows — `%APPDATA%\dots-companion\companion-pomodoro.json`) и управление через inbox `kind: "pomodoro"`.

### 5. Lid Awake (автономный, macOS)
Работа MacBook с закрытой крышкой без сторонних приложений:
- Постоянный режим, быстрые таймеры (`15м / 30м / 1ч / 2ч / 4ч`) и ввод произвольной длительности в минутах.
- Встроенный **редактор недельного расписания** (интервалы с переходом через полночь, режимы: штатный сон, удерживать активным, 15 мин / 1 час при закрытии крышки).
- Живые `IOKit`-датчики: питание (AC / батарея), заряд, тепловой уровень (`nominal`–`critical`), состояние крышки (`AppleClamshellState`) и внешний монитор (`CoreGraphics`).
- Защита: только при питании (AC), порог заряда батареи, защита от перегрева (`serious`/`critical`), лимит таймера и действия при закрытии крышки (пропуск при внешнем мониторе, выключение экрана, нативная блокировка, звук + громкость).

### 6. MagSafe 3 LED и Codex CLI (автономный, macOS)
Прямое управление индикатором MagSafe 3 через AppleSMC (`ACLC`) на Apple Silicon:
- Все **8 режимов LED**: `Штатный`, `Выключен`, `Зелёный`, `Оранжевый`, `Вспышка`, `Медл. мигание`, `Быстр. мигание`, `Мигнуть и выкл`.
- Временные таймеры, встроенный **редактор недельного расписания** и автоматическое восстановление режима при подключении питания.
- **Индикация Codex CLI и терминальных команд** (`codex-led` / `dots-led`):
  - Настройка режимов для **Работы**, **Успеха** (с длительностью и уведомлением) и **Ошибки** (с длительностью и уведомлением).
  - Поддержка нескольких параллельных команд (рабочий LED держится до завершения последней задачи).
  - Примеры после установки CLI:
    ```bash
    codex-led exec "Fix the failing tests"
    dots-led run -- make build
    dots-led run --working blink-slow --success green --error blink-fast -- ./deploy.sh
    ```
  - Опциональный переключатель дублирования статуса «В работе» компаньона на MagSafe LED.

### 7. Шлюз Mac (`DotsGateway.app`, macOS)
Нативный Swift Streamable HTTP MCP-демон (`guru.shd.dots.gateway` на `127.0.0.1:18766`), работающий отдельным фоновым хелпером (`~/.config/dots-companion/gateway/DotsGateway.app`, `LSUIElement = true`), чтобы пересборка и обновления Dots Companion не сбрасывали системные права macOS:
- **46 MCP-инструментов** с раздельными Bearer-токенами на скоуп: **Apple Напоминания** (чтение/запись, подзадачи/флаги/теги/вложения и двухшаговое удаление), **Apple Music** (статус, пауза, плей и следующий трек в открытом Music.app), **Локальные файлы** (только чтение в разрешённых папках без докачки iCloud-файлов), **Диагностика Mac** (класс аудиовыхода и агрегированные счётчики событий без сырых логов) и **все 18 команд Dots Companion**.
- **Панель управления → Шлюз Mac**: живой статус демона и OpenAI-туннеля (`guru.shd.dots.tunnel`), установка/пересборка/удаление в один клик (`scripts/install-gateway.sh`), кнопки запроса прав macOS, живые переключатели **Чтение / Запись** по спискам Apple Напоминаний и тумблеры 8 папок.
- Подробная документация: [docs/MAC_GATEWAY.md](docs/MAC_GATEWAY.md).

### 8. Встроенный модуль «Нейросети» (macOS и Windows)
Пикси работает как мгновенный ИИ-помощник прямо на рабочем столе без привязки к одному провайдеру:
- **5 API-провайдеров + 3 локальных CLI по подписке**: **DeepSeek**, **OpenAI** (нативный `/v1/responses` API с tool calling), **Google Gemini**, **Anthropic Claude**, **Custom / Ollama**, а также локальные **AGY CLI**, **Claude Code CLI** и **Codex CLI** (живая подгрузка моделей из `agy models` и `~/.codex/models_cache.json`). Автоматически находит API-ключи в `~/.config/*/config.json` и переменных окружения.
- **Маршрутизация моделей по задачам**: базовая модель + отдельные модели для **быстрого вопроса**, **картинок / файлов (Vision)**, **буфера обмена** и **сложных рассуждений**.
- **Чат «Спроси Пикси» (`⌃⌥Space` / `Ctrl+Alt+Space`)**: независимое окно ИИ-диалога с памятью контекста по всем API и CLI-провайдерам, плавной высотой по контенту, булавкой «Поверх всех окон», сбросом «Новый чат», компактными иконками действий (Копировать / Озвучить / В Полку) и живыми инструментами — Пикси может поставить быстрый таймер, запустить Помодоро, включить DND или MagSafe LED (macOS), проиграть анимацию, сохранить ответ в Кармашек, озвучить голосом или дёрнуть `DotsGateway` (Напоминания, Музыка, Файлы) на macOS.
- **Режим «Оркестратор»**: включается тумблером прямо в шапке «Спроси Пикси» — ведущая модель сама оценивает каталог подключённых моделей по сильным сторонам (быстрые/дешёвые, Vision/PDF, сильные/кодинг-CLI), раскладывает составные задачи на параллельных воркеров и собирает проверенный итог со сворачиваемым **«Ходом работы»**.
- **Помощник по буферу (`⌃⌥E` / `Ctrl+Alt+E`)**: в один клик «Объясни», «Переведи», «Ответь» или «Сожми» для скопированного текста.
- **Голосовой ввод Push-to-Talk (`⌃⌥V` / `Ctrl+Alt+V`)**: локальное распознавание Apple Speech (macOS) / Web Speech (Windows) или облачная расшифровка `.wav` через OpenAI Transcribe / DeepSeek ASR.
- **Smart Drop и Кармашек (`✨ ИИ`)**: перетащи картинку, PDF, текст или ссылку на Пикси либо нажми **ИИ** на любом элементе в Кармашке для мгновенного разбора.
- **Хуки кодинг-агентов**: установка/удаление в один клик для **Claude Code** (`~/.claude/settings.json`) и **Codex CLI** (`~/.codex/config.toml` с бережной цепочкой поверх существующего `notify`), плюс универсальная CLI-команда (`scripts/dots-agent-hook.sh`) — по завершении задачи Пикси запускает конфетти, показывает карточку и подсвечивает MagSafe LED.

---

## Мышь, жесты и производительность

- **Слежение за курсором**: плавный 50 Гц 3D-поворот корпуса и сдвиг 3D-глаз (`eyeNode`) через `LiveGazeFace` → `CALayer` с адаптивным уходом в 420 мс в простое и полноценной поддержкой App Nap.
- **Призыв к курсору**: 4 резких взмаха курсором влево-вправо за 0.65 с — Пикси с лёгким наклоном прилетает прямо к курсору и радостно подпрыгивает, даже если была спрятана (`⌃⌥H`) или убрана за край экрана (переключается в **Поведении**).
- **Одиночный клик** — мгновенный mute/unmute микрофона во время звонка или живая реакция; **двойной клик** — открыть чат (`companion-chat-url` в `UserDefaults`, по умолчанию `https://chatgpt.com/`).
- **Поглаживание** — плавный круг (~1.15 оборота) вокруг фигурки для сердечек и мурчания.
- **Прятки у 4 краёв экрана** — подвести к краю, чтобы спрятать; одиночный клик у края сразу открывает чат.
- **Энергоэффективность в простое**: на macOS — **~0.0–0.5% CPU**, ~0 лишних пробуждений в секунду и **~50 МБ** памяти (`footprint`; 3D-рендер ~0.4 мс/кадр на Apple Silicon, `Darwin.poll` в LAN-обнаружении, `.memoryless` HDR MSAA, 24 fps лимит для фонового дыхания на ProMotion); на Windows фоновое дыхание перенесено на CSS GPU-композитор с полной остановкой WebGL-рендера в простое.

---

## Встроенный MCP-сервер и протокол Inbox

В комплекте с Dots Companion идёт автономный MCP-сервер на Python 3 без внешних зависимостей — [mcp/server.py](mcp/server.py) (13 инструментов на macOS и 12 на Windows: карточки, озвучка TTS, анимации, Помодоро, быстрый таймер, DND, сохранение кастомного скина `pet.json`, MagSafe LED только для macOS, видимость и статус). Поддерживаются **stdio** (по умолчанию — Claude Desktop, Cursor, Windsurf, Claude Code, Codex CLI, Antigravity) и **Streamable HTTP** (`--http 127.0.0.1:8765`, опционально `--token`).

Минимальный конфиг для `mcp.json` / `claude_desktop_config.json`:
```json
{
  "mcpServers": {
    "dots-companion": {
      "command": "python3",
      "args": ["/path/to/dots-companion/mcp/server.py"]
    }
  }
}
```
Подробная настройка и список инструментов: [mcp/README.md](mcp/README.md).

Под капотом команды доставляются через `DispatchSource.makeFileSystemObjectSource` (без поллинга):
- Стандартная директория: `~/.config/dots-companion/` (`0700`, создаётся автоматически; переопределяется через `DOTS_COMPANION_RUNTIME_DIR`; legacy-путь `~/Developer/AlyaGateway/.runtime/` также слушается)
- Входящий файл: `companion-inbox.json` (`0600`, `<= 4096` байт, до 4 команд, TTL `0 < ttl <= 120` сек)
- Квитанция: `companion-displayed.json`
- Состояние Помодоро: `companion-pomodoro.json`

Поддерживаемые `kind`: `card` (опционально `style`, `filename` для `result` и `speak: true | false` для принудительной озвучки или тихого показа), `speak` (озвучка фразы с опциональными `instructions`), `working`, `idle`, `pomodoro`, `timer`, `dnd`, `magsafe`, `show`, `hide` и все 20 анимаций (`wink`, `confetti`, `inspect`, `typing`, `painting`, `thinking`, `wave`, `nod`, `hop`, `bow`, `double_blink`, `tilt`, `eye_smile`, `pirouette`, `backflip`, `skillet`, `comet`, `doze`, `heart`, `music`, `coffee`).

---

## Сборка, установка помощника и проверка

```bash
git clone https://github.com/bulava92/dots-companion.git
cd dots-companion

# 1. Сборка единого системного помощника (вшивается в бандл)
mkdir -p "Dots Companion.app/Contents/Helpers"
clang -O2 -target arm64-apple-macosx14.0 -c Daemon/SMCHelper.c -o /tmp/dots-smc-helper.o
swiftc -O -target arm64-apple-macosx14.0 \
  -import-objc-header Daemon/SMCHelper.h \
  Daemon/dots-system-daemon.swift /tmp/dots-smc-helper.o \
  -framework IOKit -framework Foundation \
  -o "Dots Companion.app/Contents/Helpers/dots-companion-daemon"
rm -f /tmp/dots-smc-helper.o
cp scripts/dots-led scripts/codex-led "Dots Companion.app/Contents/Helpers/"

# 2. Сборка и ad-hoc подпись приложения
swiftc -O -parse-as-library -target arm64-apple-macosx14.0 \
  -framework AppKit -framework AVFoundation -framework SwiftUI -framework Combine \
  -framework ImageIO -framework ServiceManagement -framework QuartzCore \
  -framework CoreAudio -framework Carbon -framework SceneKit \
  -framework Metal -framework MetalKit -framework IOKit -framework Network \
  -framework Vision -framework QuickLookUI -framework Speech -framework PDFKit \
  Sources/*.swift -o "Dots Companion.app/Contents/MacOS/AlyaCompanion"

codesign --force --deep --sign - "Dots Companion.app"

# 3. Полный self-test
"./Dots Companion.app/Contents/MacOS/AlyaCompanion" --self-test

# 4. (Опционально) Сборка и установка нативного шлюза DotsGateway.app
./scripts/install-gateway.sh
```

Установка автономного системного помощника и CLI (`dots-companion-daemon`, `dots-led`, `codex-led`) — либо **в один клик** внутри **Панели управления → Lid Awake / MagSafe LED**, либо из терминала:
```bash
zsh ./scripts/install-daemon.sh
# Удаление помощника и возврат штатного сна:
zsh ./scripts/uninstall-daemon.sh
```

### Локальная сборка под Windows (10/11, Tauri v2)

Требуются **Node.js 20+**, **Rust** (`rustup`) и **Microsoft Edge WebView2**:
```powershell
cd windows
npm install
npm run tauri -- build --bundles nsis
```
Готовый NSIS-установщик собирается в `windows/src-tauri/target/release/bundle/nsis/`.

---

## Лицензия

Проект распространяется под лицензией **MIT** — см. [LICENSE](LICENSE). Можно свободно пользоваться, изменять и публиковать свои версии с сохранением упоминания автора (`Copyright (c) 2026 Mark Kats (@bulava92)`).
