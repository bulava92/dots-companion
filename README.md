# Аля — macOS Desktop Companion

Плавающий macOS-компаньон поверх всех окон и пространств (`LSUIElement`, `NSPanel`, Apple Silicon `arm64`, macOS 14+).

- Приложение: `~/Developer/AlyaCompanion/Аля.app` (`guru.shd.alya.companion`)
- Исходник: `~/Developer/AlyaCompanion/AlyaCompanion.swift`
- Retina-атласы анимаций: `Аля.app/Contents/Resources/RecordedMotion/`

---

## Структура репозитория

| Путь | Зачем нужен |
|---|---|
| `AlyaCompanion.swift` | Весь исходный код macOS-приложения (SwiftUI + AppKit + Core Animation + CoreAudio + Carbon). |
| `Аля.app/Contents/Info.plist` | Метаданные бандла (`LSUIElement`, `CFBundleIdentifier`, версия/билд). |
| `Аля.app/Contents/Resources/` | Иконка `Alya.icns`, запасной `avatar.png` и папка `RecordedMotion/` с 14 Retina HEIC-атласами (с альфой) и `manifest.json`. |
| `relay.mjs`, `relay-test.mjs` | Локальный Node.js HTTP-прототип релея (`/enqueue` + `/api/companion/v1/poll` с Bearer-токеном и rate-limit) и его 17 автотестов (`node relay-test.mjs`). |

> Бинарник `Аля.app/Contents/MacOS/AlyaCompanion`, `_CodeSignature/`, локальные `.rollback-*`, `OriginalAvatarResources/` и `OriginalRenderTest/` исключены через `.gitignore`.

### Архитектура `AlyaCompanion.swift`
- **`Companion`** — `@MainActor` модель состояния (текущая карточка, активный клип/трюк, статус `working`, флаги ховера/перетаскивания/поглаживания).
- **`InboxWatcher`** — `DispatchSource`-наблюдатель за `~/Developer/AlyaGateway/.runtime` и `companion-inbox.json` с перепривязкой при атомарной замене файла и квитанциями `companion-displayed.json`.
- **`MotionFrames` / `ExpressionFrames` / `RecordedFrame`** — загрузка и LRU-кэш Retina-атласов (макс. 2 клипа, TTL 20 сек), предзагрузка 3 отдельных кадров мимики (`wink`, `smile`, `sleepy`) и выравнивание масштаба клипов к `neutral-hi.png`.
- **`AmbientKeyframes`** — GPU-дыхание и покачивание через аддитивные `CABasicAnimation` на слое окна с автопаузой при сне/блокировке/перекрытии.
- **`SignatureFace` / `Confetti` / `PetHearts`** — 60 fps процедурные трюки и частицы на `Canvas` + `TimelineView`.
- **`PetDock` / `NativeEdgeCanvas` / `PetPeekHost`** — докинг ко всем 4 краям экрана с плавным выездом и 1-клик открытием чата.
- **`Bubble` / `CardHost`** — карточки-уведомления с кнопкой копирования, переходом в Finder/чат и историей последних 10 карточек.
- **`GlobalHotKeyManager`** — глобальные хоткеи `⌃⌥A` и `⌃⌥H` через Carbon `RegisterEventHotKey`.
- **`CompanionDelegate`** — жизненный цикл, окна `FloatingFigure`, иконка `NSStatusItem`, меню, DND/детектор созвонов (CoreAudio), `PetGestureDetector` и встроенный `--self-test`.

---

## Управление и фичи

### Мышь и жесты
- **Одиночный клик** (когда свободно стоит на экране) — случайная живая реакция (`wink`, `wave`, `hop`, `bow`, `eye_smile`, `pirouette`, `tilt`, `nod`, фирменные трюки).
- **Двойной клик** — открыть чат (`com.openai.codex`). По умолчанию открывается `https://chatgpt.com/`; свой конкретный URL чата задаётся локально через `UserDefaults`:
  ```bash
  defaults write guru.shd.alya.companion companion-chat-url "https://chatgpt.com/dots?id=..."
  ```
- **Размеры** — симметричная шкала с шагом 30 pt: `36` (Крошечная), `66` (Маленькая), `96` (Обычная), `126` (Крупная).
- **Перетаскивание** — свободно перемещается по всем мониторам с маятниковым наклоном по инерции и мягким отскоком при отпускании.
- **Прятки у края** — если поднести фигурку к любому из 4 краёв экрана, она прячется за край и выглядывает при наведении. **Когда она у края, одиночный клик по ней (или по выглядывающему хвостику) сразу открывает чат.**
- **Погладить** — быстро поводить курсором туда-сюда по фигурке: сердечки, довольная эмоция и тихое мурчание (если не включён DND и не идёт созвон).
- **Правый клик** — контекстное меню.

### Глобальные хоткеи
Работают из любого приложения без запроса прав Accessibility (через Carbon `RegisterEventHotKey`), отключаются в меню:
- **`⌃⌥A`** — открыть чат.
- **`⌃⌥H`** — показать / спрятать Алю.

### Строка меню и «Не беспокоить»
- Иконка в menu bar (`NSStatusItem`) меняет вид при DND (`moon.zzz.fill`), в работе (`ellipsis.circle`) и приглушается, если фигурка спрятана.
- **Не беспокоить**: Выкл / 30 минут / 1 час / До отмены.
- **Тихо на созвонах**: автоматически подавляет карточки и звуки, если активен микрофон (CoreAudio `kAudioDevicePropertyDeviceIsRunningSomewhere`) или в фокусе Zoom / FaceTime / Teams / Webex.
- **Тихо в ChatGPT**: подавляет карточки, когда в фокусе `com.openai.codex`.

### Карточки и история
- 5 стилей карточек: `note`, `praise`, `reminder`, `important`, `result` (для `result` с `filename` из `~/Downloads` кнопка открывает файл в Finder, иначе — чат).
- Кнопка **копирования текста** (`doc.on.doc`) прямо на карточке (не закрывает карточку).
- **История карточек**: последние 10 карточек сохраняются в `UserDefaults` (`card-history-v1`) и открываются из меню.
- 6 системных звуков уведомления (`Без звука`, `Щелчок`, `Колокольчик`, `Стекло`, `Мурчание`, `Сигнал`).

### Анимации и производительность
- **GPU-дыхание**: покачивание и дыхание работают через аддитивный Core Animation на слое окна (~0.0–0.2% CPU в покое, ~14 MB RAM) и ставятся на паузу при блокировке/сне экрана, перекрытии окна или `Reduce Motion`.
- **14 записанных Retina-клипов** (`24 fps` с плавным перетеканием кадров на 60 Гц, масштабом под позу покоя и автоочищаемым кэшем до 2 клипов / 20 сек): `wink`, `inspect`, `typing`, `painting`, `thinking`, `wave`, `nod`, `hop`, `bow`, `double_blink`, `tilt`, `eye_smile`, `pirouette`, `backflip`.
- **6 фирменных трюков** (60 fps `Canvas` + настоящая мимика из Retina-кадров): `skillet` («Блин в полёте»), `comet` («Карманная комета»), `doze` («Клюнула носом»), `heart` («Воздушный поцелуй»), `music` («В наушниках»), `coffee` («Кофе-брейк»). Все доступны в подменю **«Анимации»**.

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
- **Видимость**: `show`, `hide`.
- **Анимации**: `wink`, `confetti`, `inspect`, `typing`, `painting`, `thinking`, `wave`, `nod`, `hop`, `bow`, `double_blink`, `tilt`, `eye_smile`, `pirouette`, `backflip`, `skillet`, `comet`, `doze`, `heart`, `music`, `coffee`.

---

## Сборка, подпись и проверка

```bash
cd ~/Developer/AlyaCompanion

swiftc -O -parse-as-library -target arm64-apple-macosx14.0 \
  -framework AppKit -framework SwiftUI -framework Combine \
  -framework ImageIO -framework ServiceManagement -framework QuartzCore \
  -framework CoreAudio -framework Carbon \
  AlyaCompanion.swift -o Аля.app/Contents/MacOS/AlyaCompanion

codesign --force --deep --sign - Аля.app
```

Встроенные флаги CLI:
```bash
# Полный self-test (валидация команд, геометрия, 744 Retina-кадра, кэш, DND, хоткеи)
~/Developer/AlyaCompanion/Аля.app/Contents/MacOS/AlyaCompanion --self-test

# Статус автозапуска (SMAppService)
~/Developer/AlyaCompanion/Аля.app/Contents/MacOS/AlyaCompanion --login-item-status
```

Перезапуск после сборки:
```bash
pkill -x AlyaCompanion; sleep 0.4; open ~/Developer/AlyaCompanion/Аля.app
```
