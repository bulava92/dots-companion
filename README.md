# Dots Companion — macOS 3D Desktop Companion for OpenAI Dots

[English](README.md) | [Русский](README.ru.md)

![Dots Companion — macOS 3D Desktop Companion](docs/preview.png)

A lightweight floating 3D macOS desktop companion for **OpenAI Dots** that lives above all windows and Spaces (`LSUIElement`, `NSPanel`, Apple Silicon `arm64`, macOS 14+, SceneKit + Metal PBR, 4× MSAA Retina).

- App bundle: `Аля.app` (`guru.shd.alya.companion`)
- Source code: `Sources/` (7 modular Swift files, each under 1,450 lines)
- Mascot assets: `Аля.app/Contents/Resources/BotAssets/` (~60 KB, 100% original procedural 3D mascot, zero third-party assets)

---

## Repository Structure

| Path | Purpose |
|---|---|
| `Sources/CompanionState.swift` | `Companion` state model, `GazeState`, inbox command protocol, timers, card history. |
| `Sources/Bot3DEngine.swift` | Metal PBR 3D scene (`Bot3DScene`), 4 chassis skins, 4 LED eye colors, 3D props (`comet`, `coffee`, `skillet`), 24-entry LRU `Bot3DSnapshot` cache, and `LiveGazeFace` (direct `CALayer` rendering bypassing SwiftUI). |
| `Sources/MotionAndParticles.swift` | 14 built-in 60 fps 3D motions, 6 signature tricks (`SignatureFace`), GPU ambient breathing (`AmbientKeyframes`), particles (`Confetti`, `PetHearts`), circular petting detector (`PetGestureDetector`), `OverlayView`, and smoked-glass notification cards (`Bubble`/`CardHost`). |
| `Sources/EdgeAndSystem.swift` | Do Not Disturb, active call/mic detection (`CoreAudio`), battery monitoring (`IOKit.ps`), system chimes (`CardChime`), global hotkeys (`GlobalHotKeyManager`), and 4-edge screen docking (`PetDock`, `PetPeekView`). |
| `Sources/Pomodoro.swift` | Full Pomodoro engine (`PomodoroController`), configurable work/break/long-break/periods/sounds, atomic `companion-pomodoro.json` state sync, and compact futuristic mini-visor `PomodoroHUDView`. |
| `Sources/CompanionDelegate.swift` | App lifecycle, `FloatingFigure`, menu bar `NSStatusItem`, context menu, `InboxWatcher`, cursor gaze tracking with `latencyCritical` battery saving, and Apple Music / Spotify listeners. |
| `Sources/MainAndSelfTest.swift` | `@main struct AlyaApp` entry point and built-in `--self-test` suite (including a 300-frame 3D gaze benchmark), `--retina-preview`, and `--gaze-check`. |
| `Аля.app/Contents/Info.plist` | Bundle metadata (`LSUIElement`, `CFBundleIdentifier`, version/build). |
| `Аля.app/Contents/Resources/` | App icon (`Alya.icns`), `avatar.png`, and `BotAssets/` (`body-hi.heic`, `neutral-hi.heic` — 512×512 Retina with alpha). |
| `relay.mjs`, `relay-test.mjs` | Local Node.js HTTP relay prototype (`/enqueue` + `/api/companion/v1/poll` with Bearer auth and rate limiting) and its 17 tests (`node relay-test.mjs`). |

> Compiled binary `Аля.app/Contents/MacOS/AlyaCompanion`, `_CodeSignature/`, and local backup folders are excluded via `.gitignore`.

---

## Controls & Features

### Mouse & Gestures
- **Cursor Gaze Tracking** — smooth 3D head yaw/pitch and 3D LED eye-plane tracking (`eyeNode`) with zero texture re-uploads and zero SwiftUI body re-evaluations (`LiveGazeFace` → `CALayer`). Automatically releases `latencyCritical` after 0.65 s of cursor stillness to save battery.
- **Single Click** (when free on screen) — random playful reaction (`wink`, `wave`, `hop`, `bow`, `eye_smile`, `pirouette`, `tilt`, `nod`, signature tricks).
- **Double Click** — open **OpenAI Dots** / ChatGPT (`com.openai.codex`). Defaults to `https://chatgpt.com/`; set your personal Dots chat URL locally via `UserDefaults`:
  ```bash
  defaults write guru.shd.alya.companion companion-chat-url "https://chatgpt.com/dots?id=..."
  ```
- **5 Sizes** — symmetrical 30 pt scale: `36` (Tiny), `66` (Small), `96` (Normal), `126` (Large), `156` (Huge).
- **Drag & Drop** — freely draggable across all displays with velocity-driven pendulum tilt and soft landing bounce.
- **Edge Docking** — drag near any of the 4 screen edges to tuck the mascot away (preserving current skin & eye color); hover to peek out. **While docked at an edge, a single click immediately opens chat.**
- **Circular Petting** — trace a smooth circle (~1.15 turns) around or over the mascot for floating hearts, happy eyes, and a soft purr (rapid left-right cursor shakes are ignored).
- **Right Click** — full context menu.

### Appearance, Pomodoro & System Reactions
- **Appearance** submenu:
  - 4 PBR chassis skins: `Obsidian` (matte dark + titanium), `Ceramic` (matte white), `Copper` (dark espresso + brushed copper), `Smoked` (translucent smoked glass with internal core).
  - 4 LED eye colors: `Ice`, `Amber`, `Mint`, `Lavender`.
- **Pomodoro** (submenu + compact futuristic mini-visor HUD):
  - Work duration: `15 / 20 / 25 / 30 min`, short break: `5 / 10 / 15 min`, work periods: `2 / 3 / 4 / 6`, long break: `15 / 20 / 25 / 30 min`.
  - Separate system sounds for work start and break start (6 built-in chimes).
  - `Start / Stop`, `Pause / Resume`, `Next Phase`, and `Show Timer` toggle.
  - Compact futuristic mini-visor under the mascot (glowing LED clock + period indicators below; hover reveals Pause/Stop overlay without expanding). Automatically matches the selected skin and LED eye color, stays visible even when docked at a screen edge, and glides smoothly with the mascot.
  - Full assistant control & state inspection via `kind: "pomodoro"` in `companion-inbox.json` and live state file `~/Developer/AlyaGateway/.runtime/companion-pomodoro.json` (`0600`).
- **Visor Status Indicators**:
  - Low battery (`<= 15%` via `IOKit.ps`) — sleepy eyes, red top ring, `LOW` readout.
  - Active call / microphone — red top ring, `MIC` readout.
- **Music Reaction** (optional menu toggle): listens to Apple Music and Spotify playback notifications, easing smoothly in and out of an equalizer groove without being interrupted by idle animations.

### Global Hotkeys
Work from any app without requiring Accessibility permissions (Carbon `RegisterEventHotKey`), toggleable in the menu:
- **`⌃⌥A`** — open chat.
- **`⌃⌥H`** — show / hide companion.

### Menu Bar & Do Not Disturb
- Menu bar icon (`NSStatusItem`) reflects DND (`moon.zzz.fill`), working status (`ellipsis.circle`), and dims when hidden.
- **Do Not Disturb**: Off / 30 min / 1 hour / Until cancelled.
- **Quiet on Calls**: suppresses cards and chimes when the microphone is active (`CoreAudio`) or Zoom / FaceTime / Teams / Webex is frontmost.
- **Quiet in ChatGPT**: suppresses cards while `com.openai.codex` is active.

### Cards & History
- 5 smoked-glass card styles with a glowing LED status dot matching the mascot's eye color and smooth fade-in: `note`, `praise`, `reminder`, `important`, `result` (`result` with a `~/Downloads` `filename` opens Finder; otherwise opens chat).
- One-click **Copy** button (`doc.on.doc`) directly on the card.
- **Card History**: last 10 cards persisted in `UserDefaults` (`card-history-v1`) and reopenable from the menu.
- 6 system notification chimes (`Silent`, `Pop`, `Tink`, `Glass`, `Purr`, `Ping`).

### Animations & Performance
- **GPU Ambient Breathing**: additive Core Animation on the window layer (~0.1% idle CPU, ~33–45 MB RAM), auto-paused on screen lock/sleep, window occlusion, or Reduce Motion.
- **3D Rendering**: ~0.4–0.5 ms/frame on Apple Silicon with 4× MSAA and Retina supersampling (`256 / 320 / 384 px`), guarded by a 300-frame benchmark in `--self-test` (`< 2.0 ms/frame`) + 24-entry LRU `Bot3DSnapshot` cache.
- **14 Built-in 60 fps 3D Motions**: `wink`, `inspect`, `typing`, `painting`, `thinking`, `wave`, `nod`, `hop`, `bow`, `double_blink`, `tilt`, `eye_smile`, `pirouette`, `backflip`.
- **6 Signature Tricks** (with real 3D props inside `Bot3DScene` for `comet`, `coffee`, `skillet`): `skillet`, `comet`, `doze`, `heart`, `music`, `coffee`.

---

## Assistant Inbox Protocol

Watched via `DispatchSource.makeFileSystemObjectSource` (zero polling):
- Inbox file: `~/Developer/AlyaGateway/.runtime/companion-inbox.json`
- Display receipt: `~/Developer/AlyaGateway/.runtime/companion-displayed.json`
- Pomodoro live state: `~/Developer/AlyaGateway/.runtime/companion-pomodoro.json`

Security checks on `companion-inbox.json`:
- regular file (`!symlink`, `nlink == 1`) owned by the current user;
- permissions strictly `0600`;
- size `<= 4096` bytes, max 4 commands per envelope;
- `expiresAt` Unix timestamp in seconds with TTL `> 0` and `<= 120` s.

Example payload:
```json
{
  "commands": [
    {
      "id": "550e8400-e29b-41d4-a716-446655440000",
      "kind": "card",
      "text": "Build complete.",
      "style": "result",
      "filename": "archive.zip",
      "expiresAt": 1796146000
    }
  ]
}
```

Supported `kind` values:
- **Card**: `card` (`text` up to 240 chars, optional `style`: `note | praise | reminder | important | result`, optional `filename` only for `style: "result"`).
- **Working status**: `working` (optional `text` up to 80 chars; auto-clears on `idle`, `hide`, `result` card, or after 30 min), `idle`.
- **Pomodoro**: `pomodoro` with `pomodoro: { action?: "start"|"stop"|"pause"|"resume"|"skip"|"config", workMinutes?, breakMinutes?, longBreakMinutes?, periods?, showTimer?, workSound?, breakSound? }`.
- **Visibility**: `show`, `hide`.
- **Animations**: `wink`, `confetti`, `inspect`, `typing`, `painting`, `thinking`, `wave`, `nod`, `hop`, `bow`, `double_blink`, `tilt`, `eye_smile`, `pirouette`, `backflip`, `skillet`, `comet`, `doze`, `heart`, `music`, `coffee`.

---

## Build, Sign & Test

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

Built-in CLI flags:
```bash
# Full self-test (command validation, geometry, 300-frame 3D benchmark, LRU cache, circular petting, Pomodoro, DND, hotkeys)
./Аля.app/Contents/MacOS/AlyaCompanion --self-test

# Login item status (SMAppService)
./Аля.app/Contents/MacOS/AlyaCompanion --login-item-status
```

Restart after building:
```bash
pkill -x AlyaCompanion; sleep 0.4; open ./Аля.app
```

---

## License

Licensed under the **MIT License** — see [LICENSE](LICENSE). Free to use, modify, and distribute with attribution (`Copyright (c) 2026 Mark Kats (@bulava92)`).
