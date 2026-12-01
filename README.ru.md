# Dots Companion — macOS 3D Desktop Companion for OpenAI Dots

[English](README.md) | [Русский](README.ru.md)

![Dots Companion — macOS 3D Desktop Companion](docs/preview.png)

Плавающий 3D macOS-компаньон для **OpenAI Dots** поверх всех окон и пространств (`LSUIElement`, `NSPanel`, Apple Silicon `arm64`, macOS 14+, SceneKit + Metal PBR, 4× MSAA Retina).

- Бандл приложения: `Аля.app` (`guru.shd.alya.companion`)
- Исходники: `Sources/` (7 модулей, каждый < 1450 строк)
- Ресурсы маскота: `Аля.app/Contents/Resources/BotAssets/` (~60 KB, 100% оригинальный 3D-маскот, ноль сторонних ассетов)

---

## Структура репозитория

| Путь | Зачем нужен |
|---|---|
| `Sources/CompanionState.swift` | Модель состояния `Companion`, `GazeState`, протокол команд, таймеры, Pomodoro, история карточек. |
| `Sources/Bot3DEngine.swift` | Metal PBR 3D-сцена `Bot3DScene`, 4 скина и 4 цвета LED-глаз, 3D-пропы (`comet`, `coffee`, `skillet`), 24-кадровый кэш `Bot3DSnapshot` и `LiveGazeFace` (прямой вывод в `CALayer` мимо SwiftUI). |
| `Sources/MotionAndParticles.swift` | 14 базовых 60 fps 3D-анимаций, 6 фирменных трюков (`SignatureFace`), GPU-дыхание (`AmbientKeyframes`), частицы (`Confetti`, `PetHearts`), круговой жест поглаживания (`PetGestureDetector`), `OverlayView` и карточки (`Bubble`/`CardHost`). |
| `Sources/EdgeAndSystem.swift` | DND, детектор созвонов (`CoreAudio`), заряд батареи (`IOKit.ps`), системные звуки (`CardChime`), глобальные хоткеи (`GlobalHotKeyManager`), докинг к 4 краям экрана (`PetDock`, `PetPeekView`). |
| `Sources/Pomodoro.swift` | Полноценный Помодоро-движок (`PomodoroController`), конфиг периодов/перерывов/звуков, чтение/запись `companion-pomodoro.json` и отдельный плавающий `PomodoroHUDView`. |
| `Sources/CompanionDelegate.swift` | Жизненный цикл, `FloatingFigure`, иконка в menu bar (`NSStatusItem`), меню, `InboxWatcher`, слежение за курсором с энергосбережением `latencyCritical`, подписки на Apple Music / Spotify. |
| `Sources/MainAndSelfTest.swift` | Точка входа `@main struct AlyaApp` и встроенные автотесты `--self-test` (включая 300-кадровый бенчмарк 3D-рендера), `--retina-preview`, `--gaze-check`. |
| `Аля.app/Contents/Info.plist` | Метаданные бандла (`LSUIElement`, `CFBundleIdentifier`, версия/билд). |
| `Аля.app/Contents/Resources/` | Иконка `Alya.icns`, `avatar.png` и `BotAssets/` (`body-hi.heic`, `neutral-hi.heic` — 512×512 Retina с альфой). |
| `relay.mjs`, `relay-test.mjs` | Локальный Node.js HTTP-прототип релея (`/enqueue` + `/api/companion/v1/poll` с Bearer-токеном и rate-limit) и его 17 автотестов (`node relay-test.mjs`). |

> Бинарник `Аля.app/Contents/MacOS/AlyaCompanion`, `_CodeSignature/`, локальные `.rollback-*`, `OriginalAvatarResources/` и `OriginalRenderTest/` исключены через `.gitignore`.

---

## Управление и фичи

### Мышь и жесты
- **Слежение за курсором** — плавный 3D-поворот корпуса и сдвиг 3D-плоскости LED-глаз (`eyeNode`) без перезаливки текстур и без пересборки SwiftUI (`LiveGazeFace` -> `CALayer`). Когда курсор останавливается рядом дольше 0.65 с, `latencyCritical` автоматически снимается для экономии батареи.
- **Одиночный клик** (когда свободно стоит на экране) — случайная живая реакция (`wink`, `wave`, `hop`, `bow`, `eye_smile`, `pirouette`, `tilt`, `nod`, фирменные трюки).
- **Двойной клик** — открыть чат (`com.openai.codex`). По умолчанию открывается `https://chatgpt.com/`; свой конкретный URL чата задаётся локально через `UserDefaults`:
  ```bash
  defaults write guru.shd.alya.companion companion-chat-url "https://chatgpt.com/dots?id=..."
  ```
- **Размеры** — симметричная шкала с шагом 30 pt: `36` (Крошечная), `66` (Маленькая), `96` (Обычная), `126` (Крупная), `156` (Огромная).
- **Перетаскивание** — свободно перемещается по всем мониторам с маятниковым наклоном по инерции и мягким отскоком при отпускании.
- **Прятки у края** — если поднести фигурку к любому из 4 краёв экрана, она прячется за край (сохраняя текущий скин и цвет глаз) и выглядывает при наведении. **Когда она у края, одиночный клик сразу открывает чат.**
- **Погладить** — обвести курсором плавный круг (~1.15 оборота) вокруг или поверх фигурки: сердечки, довольная эмоция и тихое мурчание (быстрая тряска влево-вправо игнорируется).
- **Правый клик** — контекстное меню.

### Внешность, Pomodoro и системные реакции
- **Внешность** (подменю):
  - 4 PBR-скина корпуса: `Обсидиан` (матовый тёмный), `Керамика` (белый матовый), `Медь` (тёмный + медный титан), `Дымчатое стекло` (полупрозрачный с внутренним ядром).
  - 4 цвета LED-глаз: `Лёд`, `Янтарь`, `Мята`, `Лаванда`.
- **Помодоро** (подменю + компактный мини-визор HUD):
  - Время работы: `15 / 20 / 25 / 30 мин`, короткий перерыв: `5 / 10 / 15 мин`, количество периодов: `2 / 3 / 4 / 6`, большой перерыв: `15 / 20 / 25 / 30 мин`.
  - Отдельные звуки для работы и перерыва (любой из 6 системных звуков).
  - Кнопки `Старт / Стоп`, `Пауза / Продолжить`, `Следующий этап` и переключатель `Показывать таймер`.
  - Футуристичный мини-визор под фигуркой (часы + индикаторы периодов снизу, кнопки паузы/стопа всплывают поверх при наведении): оформление и цвет LED-цифр автоматически подстраиваются под выбранную «Внешность». Остаётся на экране и плавно перелетает за Алей, **даже когда она прячется за любой из 4 краёв экрана**.
  - Полное управление и чтение состояния ассистентом через `kind: "pomodoro"` в `companion-inbox.json` и файл состояния `~/Developer/AlyaGateway/.runtime/companion-pomodoro.json` (`0600`).
- **Индикаторы на визоре**:
  - Заряд батареи `<= 15%` (`IOKit.ps`) — сонные глаза, красное кольцо и метка `LOW`.
  - Активный созвон / микрофон — красное кольцо и метка `MIC`.
- **Реакция на музыку** (опционально, переключается в меню): слушает уведомления Apple Music и Spotify, плавно входит и выходит из ритма с эквалайзером на визоре, не перебиваясь фоновыми idle-эффектами.

### Глобальные хоткеи
Работают из любого приложения без запроса прав Accessibility (через Carbon `RegisterEventHotKey`), отключаются в меню:
- **`⌃⌥A`** — открыть чат.
- **`⌃⌥H`** — показать / спрятать Алю.

### Строка меню и «Не беспокоить»
- Иконка в menu bar (`NSStatusItem`) меняет вид при DND (`moon.zzz.fill`), в работе (`ellipsis.circle`) и приглушается, если фигурка спрятана.
- **Не беспокоить**: Выкл / 30 минут / 1 час / До отмены.
- **Тихо на созвонах**: автоматически подавляет карточки и звуки, если активен микрофон (`CoreAudio`) или в фокусе Zoom / FaceTime / Teams / Webex.
- **Тихо в ChatGPT**: подавляет карточки, когда в фокусе `com.openai.codex`.

### Карточки и история
- 5 стилей карточек в оформлении дымчатого стекла с LED-точкой в цвет глаз фигурки и плавным появлением: `note`, `praise`, `reminder`, `important`, `result` (для `result` с `filename` из `~/Downloads` кнопка открывает файл в Finder, иначе — чат).
- Кнопка **копирования текста** (`doc.on.doc`) прямо на карточке (не закрывает карточку).
- **История карточек**: последние 10 карточек сохраняются в `UserDefaults` (`card-history-v1`) и открываются из меню.
- 6 системных звуков уведомления (`Без звука`, `Щелчок`, `Колокольчик`, `Стекло`, `Мурчание`, `Сигнал`).

### Анимации и производительность
- **GPU-дыхание**: покачивание и дыхание работают через аддитивный Core Animation на слое окна (~0.1% CPU в покое, ~33–45 MB RAM) и ставятся на паузу при блокировке/сне экрана, перекрытии окна или `Reduce Motion`.
- **3D-рендер**: ~0.5 ms/кадр на Apple Silicon (проверяется 300-кадровым бенчмарком в `--self-test` с порогом `< 2.0 ms/кадр`) + 24-кадровый LRU-кэш `Bot3DSnapshot`.
- **14 базовых 60 fps 3D-анимаций**: `wink`, `inspect`, `typing`, `painting`, `thinking`, `wave`, `nod`, `hop`, `bow`, `double_blink`, `tilt`, `eye_smile`, `pirouette`, `backflip`.
- **6 фирменных трюков** (с реальными 3D-пропами в `Bot3DScene` для `comet`, `coffee`, `skillet`): `skillet` («Блин в полёте»), `comet` («Карманная комета»), `doze` («Клюнула носом»), `heart` («Воздушный поцелуй»), `music` («В наушниках»), `coffee` («Кофе-брейк»).

---

## Протокол входящих команд (Inbox)

Приложение следит за файлом через `DispatchSource.makeFileSystemObjectSource` (без поллинга):
- Входящий файл: `~/Developer/AlyaGateway/.runtime/companion-inbox.json`
- Квитанция: `~/Developer/AlyaGateway/.runtime/companion-displayed.json`

Требования безопасности к `companion-inbox.json`:
- обычный файл (`!symlink`, `nlink == 1`), владелец — текущий пользователь;
- права строго `0600`;
- размер `<= 4096` байт, не более 4 команд в `commands`;
- `expiresAt` — Unix timestamp в секундах, TTL от `> 0` до `<= 120` сек.

Формат JSON:
```json
{
  "commands": [
    {
      "id": "550e8400-e29b-41d4-a716-446655440000",
      "kind": "card",
      "text": "Сборка готова.",
      "style": "result",
      "filename": "archive.zip",
      "expiresAt": 1796146000
    }
  ]
}
```

Поддерживаемые `kind`:
- **Карточка**: `card` (`text` до 240 символов, опционально `style`: `note | praise | reminder | important | result`, опционально `filename` только при `style: "result"`).
- **Статус «В работе»**: `working` (опционально `text` до 80 символов для подписи под фигуркой; автосброс при `idle`, `hide`, `card` со стилем `result` или через 30 минут), `idle`.
- **Помодоро**: `pomodoro` с объектом `pomodoro: { action?: "start"|"stop"|"pause"|"resume"|"skip"|"config", workMinutes?, breakMinutes?, longBreakMinutes?, periods?, showTimer?, workSound?, breakSound? }`. Текущее состояние и настройки автоматически сохраняются в `~/Developer/AlyaGateway/.runtime/companion-pomodoro.json`.
- **Видимость**: `show`, `hide`.
- **Анимации**: `wink`, `confetti`, `inspect`, `typing`, `painting`, `thinking`, `wave`, `nod`, `hop`, `bow`, `double_blink`, `tilt`, `eye_smile`, `pirouette`, `backflip`, `skillet`, `comet`, `doze`, `heart`, `music`, `coffee`.

---

## Сборка, подпись и проверка

```bash
git clone https://github.com/bulava92/dots-companion.git
cd dots-companion

swiftc -O -parse-as-library -target arm64-apple-macosx14.0 \
  -framework AppKit -framework SwiftUI -framework Combine \
  -framework ImageIO -framework ServiceManagement -framework QuartzCore \
  -framework CoreAudio -framework Carbon -framework SceneKit \
  -framework Metal -framework IOKit \
  Sources/*.swift -o Аля.app/Contents/MacOS/AlyaCompanion

codesign --force --deep --sign - Аля.app
```

Встроенные флаги CLI:
```bash
# Полный self-test (валидация команд, геометрия, 300-кадровый 3D-бенчмарк, LRU-кэш, круговое поглаживание, Помодоро, DND, хоткеи)
./Аля.app/Contents/MacOS/AlyaCompanion --self-test

# Статус автозапуска (SMAppService)
./Аля.app/Contents/MacOS/AlyaCompanion --login-item-status
```

Перезапуск после сборки:
```bash
pkill -x AlyaCompanion; sleep 0.4; open ./Аля.app
```

---

## Лицензия

Проект распространяется под лицензией **MIT** — см. [LICENSE](LICENSE). Можно свободно пользоваться, изменять и публиковать свои версии с сохранением упоминания автора (`Copyright (c) 2026 Mark Kats (@bulava92)`).

