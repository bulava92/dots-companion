# Dots Companion — кроссплатформенный 3D-компаньон для рабочего стола (macOS и Windows)

[English](README.md) | [Русский](README.ru.md)

[![Dots Companion — 3D Desktop Companion](docs/preview.webp)](docs/Dots_Companion_Flyby_16x9.mp4)

Плавающий 3D- и **Live Portrait**-компаньон для **macOS** (`NSPanel`, Apple Silicon `arm64`, macOS 14+, SceneKit + Metal PBR + CoreML) и **Windows 10/11** (Tauri v2 + Three.js PBR), с нативной **Панелью управления**, встроенным модулем **«Нейросети»** (API + локальные CLI по подписке, встроенный MCP-клиент, **Full Computer Access**, голосовой ввод, Smart Drop, хуки кодинг-агентов), движком **живых портретов** (DP05 3D-параллакс глубины, 31 эмоция, речь Ditto CoreML, датчики положения Apple Silicon SPU), **3D-студией питомца** (кастомные скины `pet.json`), отключаемой интеграцией **Dots / MCP**, кроссплатформенной связью питомцев (**Pet Link / Мини-чат** с E2EE + LAN P2P) и опциональными автономными модулями **Lid Awake**, **MagSafe 3 LED** и **Шлюз Mac** на macOS.

- Бандл macOS: `Dots Companion.app` (`guru.shd.alya.companion`, имя по умолчанию — **Dots**, меняется в настройках)
- Исходники: `Sources/` (модульный Swift), `Daemon/` (системный помощник macOS), `windows/` (порт под Windows на Tauri v2 + React + Three.js), `relay/` (лёгкий WebSocket-релей на Node.js), `mcp/` (автономный MCP-сервер на Python 3)
- Ресурсы маскота: `Dots Companion.app/Contents/Resources/BotAssets/` (~60 KB, 100% оригинальный 3D-маскот, ноль сторонних ассетов)

---

## Структура репозитория

| Путь | Зачем нужен |
|---|---|
| `Sources/App/` | Точка входа и `--self-test` (`MainAndSelfTest.swift`), жизненный цикл и слежение за курсором (`CompanionDelegate.swift`, `CompanionInteractions.swift`, `CompanionMenus.swift`), модель состояния и протокол inbox (`CompanionState.swift`), локализация RU/EN (`Localization.swift`), автообновление GitHub Releases (`AppUpdater.swift`), глобальные хоткеи (`HotKeyStore.swift`). |
| `Sources/Bot3D/` | Metal PBR 3D-сцена (`Bot3DEngine.swift`, `Bot3DTextures.swift`, `Bot3DViews.swift`, `Bot3DCustomGeometry.swift`, `Bot3DCustomPartsV2.swift`), кастомные питомцы (`CustomPets.swift`, `CustomPetRandomizer.swift`, `CustomPetShare.swift`), 3D-студия (`PetStudioViews.swift`, `PetStudioPartsView.swift`) и бейджи HDR/OLED (`HDRWarningBadge.swift`). |
| `Sources/Overlay/` | 3D-анимации и фирменные трюки (`MotionAndParticles.swift`), карточки уведомлений (`ResultCardView.swift`, `CardAndTimerStyle.swift`), 120 Гц физика броска (`PetFlingPhysics.swift`), жесты (`PetGestures.swift`), Кармашек и drag-and-drop (`PetDropAndShelf.swift`), призыв к курсору (`CursorShakeSummon.swift`). |
| `Sources/LivePortrait/` | Движок **Живого портрета** (`DP05` 11×7 ASTC + двунаправленный оптический поток, 31 эмоция, нейронные маски Apple Vision и 3D-параллакс, OKLab 3D LUT + sRGB, CoreML-бейкер и речь Ditto GPU / виземы). |
| `Sources/AIBrain/` | Модуль **«Нейросети»**: 5 API-провайдеров + 3 локальных CLI (`AIBrainModels.swift`, `AIBrainClient.swift`, `AIBrainTools.swift`, `AIBrainStreaming.swift`, `AIOrchestrator.swift`), MCP-клиент (`AIMCPClient.swift`, `AIMCPTransports.swift`, `AIMCPTabView.swift`), Full Computer Access (`LocalPowerTools.swift`), чат **«Спроси Пикси»** (`AIQuickAskPanel.swift`, `AIQuickAskController.swift`, `AIQuickAskHistory.swift`), история буфера (`ClipboardHistoryStore.swift`), настройки (`AIBrainSection.swift`) и хуки агентов (`AIAgentHooks.swift`). |
| `Sources/Voice/` | Озвучка TTS (`VoiceTTS.swift`, `VoiceTTSConfig.swift`, `VoiceTTSViews.swift` — ElevenLabs, OpenAI, Gemini, DeepSeek, macOS), голосовой ввод Push-to-Talk (`AIVoiceInput.swift`) и глобальная голосовая диктовка (`VoiceDictation.swift`, `⌃⌥D`). |
| `Sources/PetLink/` | Кроссплатформенная **Связь питомцев** (`PetLink.swift`, `PetLinkMessaging.swift`, `PetLinkRooms.swift`, `PetLinkLAN.swift`, `PetLinkFileStream.swift`, `PetLinkGames.swift`, `PetLinkMessageReactions.swift`), окно **«Мини-чат питомцев»** (`PetChatWindow.swift`, `PetChatHeaderView.swift`, `PetChatReactionsView.swift`, `PetChatQuickLook.swift`, `PetChatGames.swift`, `PetChatGamesView.swift`, `PetGameSounds.swift`) и быстрый ответ в карточке (`PetQuickReply.swift`). |
| `Sources/ControlCenter/` | Нативное окно **Панели управления** (`ControlCenterWindow.swift`, `ControlCenterComponents.swift`, `ControlCenterTabs.swift`, `ControlCenterUtilitiesViews.swift`, `SmartBehaviors.swift`, `ScheduleEditorSheet.swift`) и общие UI-компоненты (`NativeWindowStyle.swift`, `HoverStyle.swift`, `DestructiveConfirm.swift`). |
| `Sources/System/` | DND, докинг у краёв, мониторы звонков/видео/батареи (`EdgeAndSystem.swift`, `SystemMonitorsAndIntegrations.swift`), Lid Awake и MagSafe LED (`SystemUtilitiesBridge.swift`), Шлюз Mac (`MacGatewaySection.swift`, `MacGatewayToolBridge.swift`), датчики SPU MacBook (`MacMotionSensor.swift`), Календарь/Напоминания (`CalendarReminderMonitor.swift`), скриншоты в буфер (`ScreenshotClipboardWatcher.swift`), Помодоро (`Pomodoro.swift`), Быстрый таймер (`QuickTimer.swift`) и протирка клавиатуры (`CleanMode.swift`). |
| `Daemon/` | Единый привилегированный помощник (`dots-system-daemon.swift` + `SMCHelper.c/h`) на `/var/run/dots-companion.sock` для `pmset disablesleep` и управления диодом MagSafe 3 через AppleSMC `ACLC`. |
| `gateway/` | Нативный Swift-шлюз **DotsGateway** (`DotsGateway.app`, `EventKitAdapter`, `MusicNative`, `ReminderCore`, `ReminderMapping`, `helper/reminderkit_tree.m`) — единый Streamable HTTP MCP-демон на `127.0.0.1:18766` (**50 инструментов**: Apple Напоминания, Apple Календарь, Apple Music, Finder и локальные файлы, диагностика и команды Пикси, включая `companion_emotion`). |
| `scripts/` | `install-daemon.sh`, `uninstall-daemon.sh`, `install-gateway.sh`, `uninstall-gateway.sh`, `dots-agent-hook.sh` (хук уведомлений для Claude Code, Codex CLI и любых скриптов) и CLI-обёртки `dots-led` / `codex-led`. |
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

### 2. Внешность, Живой портрет, 3D-студия, Поведение, Модули и Звук/голос
- **Внешность**: живой 3D-превью `BotBodyFace` (2×2 SSAA поверх 4× MSAA, 1.52× overscan на macOS), 4 базовых PBR-скина корпуса (`Обсидиан + Титан`, `Матовая керамика`, `Тёмная медь`, `Дымчатый прозрачный`), 4 цвета LED-глаз (`Ледяной белый`, `Янтарный`, `Мятный`, `Лавандовый`), **HDR-режим** и персональное **HDR-свечение глаз** с предупреждениями для OLED, тёплый **ночной визор**, 5 размеров (`36`–`156`), своё имя компаньона (по умолчанию **Dots**), язык интерфейса (`Auto` / `Русский` / `English`) и независимые переключатели иконки в Dock и строке меню.
- **Живой портрет (macOS, Apple Silicon)**: превращает любое фото в живой 60 fps медальон прямо на рабочем столе:
  - **Движок DP05 и 31 эмоция**: сетка 11×7 ASTC с двунаправленным оптическим потоком (включая оптический поток реакций), стрим эмоций по требованию (−70% VRAM), плавное слежение взглядом за курсором, естественное моргание, инерция плеч и волос и 31 эмоция с запуском из интерфейса, «Нейросетей» или MCP (`companion_emotion` / `companion_portrait`).
  - **Многослойный 3D-параллакс глубины**: нейронные маски Apple Vision по всем 77 позам, достроенная фоновая подложка и мягкая гауссова тень глубины — портрет объёмно отделяется от фона при поворотах головы.
  - **Цветокоррекция OKLab 3D LUT и честный sRGB**: корректный sRGB-вывод `CAMetalLayer`, 33³ OKLab 3D LUT, деликатный shadow lift и мягкое плечо в светах без клиппинга кожи.
  - **Датчик положения и угла крышки MacBook (Apple Silicon SPU)**: прямое чтение акселерометра, гироскопа (50 Гц) и датчика угла крышки (30 Гц) из `AppleSPUHIDDriver` без `sudo` и демона — наклон MacBook или движение крышки сдвигают 3D-параллакс, тянут волосы по гравитации, реагируют на встряску и приветствуют при открытии крышки (отключается в настройках портрета).
  - **Речь Ditto CoreML и липсинк**: движок речи Ditto CoreML на GPU с загрузкой моделей по требованию и немедленной выгрузкой при возврате к 3D Пикси, синхронизация движений головы/бровей/взгляда по фразам, DP-выравнивание, компенсация задержки вывода CoreAudio и точная синхронизация ElevenLabs `/with-timestamps`.
- **3D-студия и свои питомцы (`pet.json`)** (macOS и Windows): интерактивный 360°-подиум с кнопками ракурсов, 4 формы корпуса (`classic`, `round`, `tall`, `chibi`), объёмные «надутые» 3D-формы (`Сердце`, `Звезда`, `Полумесяц`), 9 стилей ушек и наушников, 6 аксессуаров, 4 стиля глаз + градиентный румянец, HDR по деталям и глазам, полные PBR-настройки, живые 3D-превью на карточках скинов, отправка 3D-карточки скина в комнату PetLink (E2EE) в один клик, 8 готовых образов, рандомайзер и импорт JSON по промпту для ИИ. Подробнее — в [docs/CUSTOM_PETS.md](docs/CUSTOM_PETS.md).
- **Поведение и модули**:
  - **Слежение за курсором**: стандартный радиус вокруг питомца + дочерняя настройка **«Следить по всему экрану»** с плавным нелинейным ограничением углов и щадящей частотой опроса.
  - **Опциональный Dots / MCP**: при отключении останавливает чтение `companion-inbox.json` и скрывает чат/статус Dots, превращая питомца в полностью автономного компаньона. Настраиваемый способ открытия чата (**Приложение** или **Сайт (браузер)**) на macOS и Windows.
  - **Опциональные Lid Awake, MagSafe LED и Шлюз Mac** (macOS): отключённые модули полностью скрываются из меню и сайдбара и не опрашиваются в фоне, не трогая системные настройки.
  - Прятки у 4 краёв экрана, **120 Гц физика броска**, **скрытие при полноэкранном видео** (с учётом чёлки macOS и на Windows), **автокопирование скриншотов в буфер**, авто-док на созвонах, реакции на батарею и музыку, **настраиваемые глобальные хоткеи**, автозапуск, **Не беспокоить** и **Монитор системы**.
- **Звук и голос**: **14 звуковых пресетов** (Без звука + 13 звуков) + опциональная **озвучка TTS** (**ElevenLabs** с `/with-timestamps` и сквозной просодией, **OpenAI**, **Google Gemini**, **DeepSeek TTS** или офлайн-голос системы) со стримингом по предложениям и компенсацией задержки CoreAudio.
- **Автообновления (macOS и Windows)**: автоматическая проверка GitHub Releases при запуске и раз в 12 часов + ручная проверка из шапки Панели управления или меню; скачивает актуальный релиз (`DotsCompanion-macOS.zip` / `DotsCompanion-win-x64.exe` / `DotsCompanion-win-arm64.exe`) и обновляет приложение в один клик.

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
- **50 MCP-инструментов** с раздельными Bearer-токенами на скоуп: **Apple Напоминания** (чтение/запись, подзадачи/флаги/теги/вложения и двухшаговое удаление), **Apple Календарь** (список, создание и обновление событий), **Apple Music** (статус, пауза, плей и следующий трек в открытом Music.app), **Локальные файлы и Finder** (только чтение в разрешённых папках без докачки iCloud-файлов), **Диагностика Mac** (класс аудиовыхода и агрегированные счётчики событий без сырых логов) и **команды Dots Companion** (включая `companion_emotion` для всех 31 эмоций Живого портрета).
- **Панель управления → Шлюз Mac**: живой статус демона и OpenAI-туннеля (`guru.shd.dots.tunnel`), установка/пересборка/удаление в один клик (`scripts/install-gateway.sh`), кнопки запроса прав macOS, живые переключатели **Чтение / Запись** по спискам Apple Напоминаний и тумблеры 8 папок.
- Подробная документация: [docs/MAC_GATEWAY.md](docs/MAC_GATEWAY.md).

### 8. Встроенный модуль «Нейросети» (macOS и Windows)
Пикси работает как мгновенный ИИ-помощник прямо на рабочем столе без привязки к одному провайдеру:
- **5 API-провайдеров + 3 локальных CLI по подписке**: **DeepSeek**, **OpenAI** (нативный `/v1/responses` API с tool calling), **Google Gemini**, **Anthropic Claude**, **Custom / Ollama**, а также локальные **AGY CLI**, **Claude Code CLI** и **Codex CLI** (живая подгрузка моделей из `agy models` и `~/.codex/models_cache.json`). Автоматически находит API-ключи в `~/.config/*/config.json` и переменных окружения.
- **Маршрутизация моделей по задачам**: базовая модель + отдельные модели для **быстрого вопроса**, **картинок / файлов (Vision)**, **буфера обмена** и **сложных рассуждений**.
- **Чат «Спроси Пикси» (`⌃⌥Space` / `Ctrl+Alt+Space`)**: независимое стриминг-окно ИИ-диалога с Markdown, Vision и мультифайлами (перетаскивание/вставка), сохранённой историей диалогов, булавкой «Поверх всех окон», сбросом «Новый чат», компактными иконками действий (Копировать / Озвучить / В Полку), встроенным **MCP-клиентом** (подключение любых внешних `stdio` и HTTP MCP-серверов) и живыми инструментами — Пикси может поставить быстрый таймер, запустить Помодоро, включить DND или MagSafe LED (macOS), проиграть анимацию или эмоцию, сохранить ответ в Кармашек, озвучить голосом или дёрнуть `DotsGateway` (Напоминания, Календарь, Музыка, Файлы) на macOS.
- **Режим Full Computer Access (опционально, macOS и Windows)**: по отдельному тумблеру в «Нейросетях» даёт «Спроси Пикси» локальные инструменты управления компьютером (файлы, команды, приложения).
- **Режим «Оркестратор»**: включается тумблером прямо в шапке «Спроси Пикси» — ведущая модель сама оценивает каталог подключённых моделей по сильным сторонам (быстрые/дешёвые, Vision/PDF, сильные/кодинг-CLI), раскладывает составные задачи на параллельных воркеров и собирает проверенный итог со сворачиваемым **«Ходом работы»**.
- **Помощник и история буфера (`⌃⌥E` / `Ctrl+Alt+E`)**: в один клик «Объясни», «Переведи», «Ответь» или «Сожми» для скопированного текста, плюс закрепление важных записей буфера.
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

В комплекте с Dots Companion идёт автономный MCP-сервер на Python 3 без внешних зависимостей — [mcp/server.py](mcp/server.py) (20 инструментов на macOS и 19 на Windows: карточки, озвучка TTS, анимации, выбор и 31 эмоция Живого портрета, Помодоро, быстрый таймер, DND, сохранение/выбор кастомного скина `pet.json`, PetLink, Кармашек, Чистый режим, MagSafe LED только для macOS, видимость и статус). Поддерживаются **stdio** (по умолчанию — Claude Desktop, Cursor, Windsurf, Claude Code, Codex CLI, Antigravity) и **Streamable HTTP** (`--http 127.0.0.1:8765`, опционально `--token`).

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

# 2. Сборка и подпись приложения (подписывайте сертификатом Apple Development, чтобы macOS не сбрасывал права TCC, либо `-` для ad-hoc)
swiftc -O -j $(sysctl -n hw.ncpu) -parse-as-library -target arm64-apple-macosx14.0 \
  -framework AppKit -framework AVFoundation -framework AudioToolbox -framework SwiftUI -framework Combine \
  -framework ImageIO -framework ServiceManagement -framework QuartzCore \
  -framework CoreAudio -framework CoreImage -framework CoreML -framework Carbon -framework SceneKit \
  -framework Metal -framework MetalKit -framework IOKit -framework Network \
  -framework Vision -framework QuickLookUI -framework Speech -framework PDFKit \
  -framework UniformTypeIdentifiers \
  Sources/*/*.swift -o "Dots Companion.app/Contents/MacOS/AlyaCompanion"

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
