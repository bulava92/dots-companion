# Dots Companion — Cross-Platform 3D Desktop Companion (macOS & Windows)

[English](README.md) | [Русский](README.ru.md)

[![Dots Companion — 3D Desktop Companion](docs/preview.webp)](docs/Dots_Companion_Flyby_16x9.mp4)

A lightweight floating 3D desktop companion for **macOS** (`NSPanel`, Apple Silicon `arm64`, macOS 14+, SceneKit + Metal PBR) and **Windows 10/11** (Tauri v2 + Three.js PBR), with a native-style **Control Center**, built-in **AI Brain** (API + local subscription CLIs, voice PTT, Smart Drop, coding-agent hooks), **3D Pet Studio** (`pet.json` custom skins), optional **Dots / MCP** integration, cross-platform **Pet-to-Pet Link & Mini-Chat** (E2EE WebSocket relay + LAN P2P), and optional autonomous macOS **Lid Awake**, **MagSafe 3 LED**, and **Mac Gateway** utilities.

- macOS app bundle: `Dots Companion.app` (`guru.shd.alya.companion`, default display name: **Dots**, customizable in settings)
- Source code: `Sources/` (modular Swift files), `Daemon/` (macOS root helper), `windows/` (Tauri v2 + React + Three.js port), `relay/` (zero-dependency Node.js WebSocket relay), `mcp/` (zero-dependency Python 3 MCP server)
- Mascot assets: `Dots Companion.app/Contents/Resources/BotAssets/` (~60 KB, 100% original procedural 3D mascot, zero third-party assets)

---

## Screenshots

| Overview & Animations | Appearance & HDR (EDR) |
|---|---|
| ![Control Center — Overview](docs/screenshots/01-overview.webp) | ![Control Center — Appearance & HDR](docs/screenshots/02-appearance-hdr.webp) |

| 3D Pet Studio | Pomodoro & Focus Automation |
|---|---|
| ![3D Pet Studio](docs/screenshots/03-pet-studio.webp) | ![Control Center — Pomodoro](docs/screenshots/04-pomodoro.webp) |

<details>
<summary>More: Behavior, Night Visor & Modules</summary>

![Control Center — Behavior & System](docs/screenshots/05-behavior.webp)

</details>

---

## Repository Structure

| Path | Purpose |
|---|---|
| `Sources/CompanionState.swift` | `Companion` state model, `CompanionBranding` (customizable name & Dock icon setting), `GazeState`, inbox command protocol (including `speak`, `timer`, `dnd`, `magsafe`, and per-card `speak` override), timers, card history. |
| `Sources/Bot3DEngine.swift`, `Sources/Bot3DCustomGeometry.swift`, `Sources/Bot3DViews.swift` | Metal PBR 3D scene (`Bot3DScene`), 4 stock skins + dynamic custom geometry (`BotBodyMetrics`, over-ear headphones, sculpted ears, accessories, visor eye styles & radial blush), warm night visor mode, 3D props (`comet`, `coffee`, `skillet`), compact FIFO caches (`Bot3DSnapshot` & `visorCache`), `.memoryless` HDR MSAA on Apple Silicon, `BotBodyFace`, and `LiveGazeFace` (direct `CALayer` rendering with pose deduplication). |
| `Sources/CustomPets.swift`, `Sources/CustomPetRandomizer.swift`, `Sources/PetStudioViews.swift`, `Sources/PetStudioPartsView.swift` | `CustomPetSpec` / `CustomPetStore` (`pet.json` v2 schema with `mirror` parts, 8 presets, 8-archetype procedural randomizer, AI prompt template & clipboard JSON import) and 2-column interactive 360° **3D Pet Studio** with 3D parts editor. |
| `Sources/MotionAndParticles.swift` | 14 built-in 60 fps 3D motions, 6 signature tricks (`SignatureFace`), GPU ambient breathing (`AmbientKeyframes`), particles (`Confetti`, `PetHearts`), circular petting detector (`PetGestureDetector`), `OverlayView`, and smoked-glass notification cards (`Bubble`/`CardHost`). |
| `Sources/CardAndTimerStyle.swift` | Shared smoked-glass visor styling (`VisorGlass`), card header & hover action buttons (🔊/⏹ TTS, copy, close), entrance springs, and Pomodoro pulse ring. |
| `Sources/EdgeAndSystem.swift` | Do Not Disturb, active call/mic detection (`CoreAudio`), battery monitoring (`IOKit.ps`), system chimes (`CardChime`), global hotkeys (`GlobalHotKeyManager`), and 4-edge touch-only screen docking (`PetDock`, `PetPeekView`). |
| `Sources/Pomodoro.swift` | Full Pomodoro engine (`PomodoroController`), configurable work/break/long-break/periods/sounds, atomic `companion-pomodoro.json` state sync, and compact futuristic mini-visor `PomodoroHUDView`. |
| `Sources/QuickTimer.swift` | Quick countdown timer (`⌃⌥T`) with floating visor HUD, pause/resume/stop, custom presets, and MCP `timer` control. |
| `Sources/SmartBehaviors.swift` | Control Center **Behavior** tab (`BehaviorTabView`): night visor, auto-dock on calls, battery reactions, gaze toggle, edge docking, hotkeys, and system monitors. |
| `Sources/VoiceTTS.swift` | Optional Voice TTS engine (`VoiceTTSManager`) supporting OpenAI (`gpt-4o-mini-tts` / `tts-1` / `tts-1-hd`), Google Gemini TTS, and offline macOS `AVSpeechSynthesizer`, 24-entry audio cache, call/DND suppression, and **Voice & Sound** tab (`VoiceAndSoundTabView`). |
| `Sources/SystemUtilitiesBridge.swift` | Autonomous **Lid Awake** & **MagSafe 3 LED** engines (`IOKit` lid/power/thermal sensors, `CoreGraphics` external display check, native screen lock, weekly schedule engine, Unix socket daemon client, one-click helper/CLI installer). |
| `Sources/SystemMonitorsAndIntegrations.swift` | Global `CoreAudio` mic mute (`⌃⌥M` and optional single-click on pet while mic is active — sets both `Mute = 1` and `VolumeScalar = 0` with saved volume restore), Pomodoro ↔ Auto-DND & MagSafe LED sync, and event-driven system health monitor (`NWPathMonitor` network, VPN tunnel drop, macOS thermal state alerts). |
| `Sources/ControlCenterWindow.swift`, `Sources/NativeWindowStyle.swift`, `Sources/HoverStyle.swift`, `Sources/ControlCenterTabs.swift`, `Sources/CompanionMenus.swift` | Native macOS Control Center window (`NSSplitViewController` sidebar, `NSToolbar`, unified hover/button/picker design system `DotsHoverTokens`, live 3D mascot preview, Overview, AI Brain, Appearance & Custom Pets, Behavior, Voice & Sound, Pets, Pomodoro, Lid Awake, MagSafe LED, Mac Gateway tabs) and compact menu bar / context menus. |
| `Sources/AIBrainModels.swift`, `Sources/AIBrainClient.swift`, `Sources/AIOrchestrator.swift`, `Sources/AIBrainSection.swift`, `Sources/AIQuickAskPanel.swift`, `Sources/AIVoiceInput.swift`, `Sources/AIAgentHooks.swift` | Built-in **AI Brain**: 5 API providers (`DeepSeek`, `OpenAI` Responses API, `Google Gemini`, `Anthropic Claude`, `Custom/Ollama`) + 3 local CLI providers (`AGY`, `Claude Code`, `Codex`), per-task model routing, **Orchestrator Mode** (auto capability catalog + parallel specialist workers + synthesis), multi-turn **Ask Pixie** chat window (`⌃⌥Space`, conversation history, pin-on-top toggle, compact hover actions), clipboard assistant (`⌃⌥E`), Push-to-Talk voice input (`⌃⌥V`, Apple Speech + cloud `.wav` STT), Smart Drop (images/PDF/text), and 1-click Coding Agent Hooks. |
| `Sources/CursorShakeSummon.swift` | **Shake-to-Summon** cursor gesture (`CursorShakeDetector` & `CursorShakeSummonManager`): rapidly shake the cursor left-right to glide Pixie directly to your pointer even when hidden or edge-tucked. |
| `Sources/ControlCenterUtilitiesViews.swift` | Control Center tabs for **Lid Awake** and **MagSafe LED** (stylized MagSafe 3 LED preview, timers, Codex CLI profiles, diagnostics sheet). |
| `Sources/MacGatewaySection.swift` | Control Center **Mac Gateway** tab (`MacGatewayStore` / `MacGatewayTabView`): live `/health` & OpenAI Tunnel polling, interactive Apple Reminders list toggles, 8 read-only folder toggles, one-click install/rebuild/uninstall, and macOS TCC permission actions. |
| `Sources/ScheduleEditorSheet.swift` | Built-in SwiftUI weekly schedule editor sheet (day chips, midnight-crossing intervals, fallback actions) shared by Lid Awake and MagSafe LED. |
| `Sources/CompanionDelegate.swift` | App lifecycle, `FloatingFigure`, menu bar `NSStatusItem`, compact menu, `InboxWatcher`, low-power adaptive cursor gaze tracking (~28 Hz active / 420 ms idle, App Nap friendly, 24 fps ProMotion ambient cap), and Apple Music / Spotify listeners. |
| `Sources/AppUpdater.swift` | Automatic & manual update checker against GitHub Releases (`bulava92/dots-companion`), download progress bar, `ditto` extraction, quarantine removal, atomic `.app` swap & relaunch, and Control Center update badge/banner. |
| `Sources/Localization.swift` | Lightweight built-in **RU / EN** UI localization (`AppLanguage`: `Auto` / `Русский` / `English`, live SwiftUI updates without restart). |
| `Sources/MainAndSelfTest.swift` | `@main struct AlyaApp` entry point (respecting Dock icon policy) and built-in `--self-test` suite (300-frame 3D benchmark, Lid Awake/MagSafe policies, schedules, Pomodoro, DND, hotkeys). |
| `Daemon/` | Unified privileged helper (`dots-system-daemon.swift` + `SMCHelper.c/h`) serving `/var/run/dots-companion.sock` for `pmset disablesleep` and AppleSMC `ACLC` MagSafe LED control. |
| `gateway/` | Native Swift **DotsGateway** macOS MCP server (`DotsGateway.app`, `EventKitAdapter`, `MusicNative`, `ReminderCore`, `ReminderMapping`, `helper/reminderkit_tree.m`) exposing Apple Reminders, Apple Music, read-only files, diagnostics, and all 18 Dots Companion tools on `127.0.0.1:18766`. |
| `scripts/` | `install-daemon.sh`, `uninstall-daemon.sh`, `install-gateway.sh`, `uninstall-gateway.sh`, `dots-agent-hook.sh` (Claude Code / Codex CLI / universal coding-agent notifier), and CLI wrappers `dots-led` & `codex-led`. |
| `Sources/PetLink.swift`, `Sources/PetLinkLAN.swift`, `Sources/PetLinkGames.swift`, `Sources/PetChatWindow.swift`, `Sources/PetChatGamesView.swift`, `Sources/PetGameSounds.swift`, `Sources/PetQuickReply.swift` | Cross-platform **Pet Link** client (`URLSessionWebSocketTask`, LAN P2P direct delivery, `CryptoKit` AES-256-GCM E2EE), standalone **Pet Mini-Chat** window (chat, 4 real-time mini-games with tactile sounds, 9 reactions, visor cards, presence statuses, typing indicator, unread counter), and inline quick-reply input directly inside visor notification cards. |
| `relay/` | Zero-dependency Node.js WebSocket relay (`server.mjs`, `test.mjs`, `README.md`) for connecting pets across macOS and Windows. |
| `windows/` | Native Windows 10/11 port (Tauri v2 + Rust + React + Three.js PBR mascot & 3D Pet Studio, full **AI Brain** with API + local CLIs + hooks in `ai_brain.rs`, Shake-to-Summon, HDR mode, CSS GPU ambient breathing with 0-FPS idle WebGL, platform-aware GitHub Releases updater, native DWM dark-titlebar Control Center, standalone Pet Mini-Chat with mini-games & sounds, Pet Shelf). |
| `docs/CUSTOM_PETS.md`, `docs/MAC_GATEWAY.md` | Guides for the 3D Pet Studio (`pet.json` schema, AI import) and the native macOS **DotsGateway** MCP module. |
| `relay.mjs`, `relay-test.mjs` | Local Node.js HTTP relay prototype (`/enqueue` + `/api/companion/v1/poll` with Bearer auth and rate limiting) and its 17 tests (`node relay-test.mjs`). |

> Compiled binaries (`Dots Companion.app/Contents/MacOS/AlyaCompanion`, `_CodeSignature/`, local backups) are excluded via `.gitignore`.

---

## Control Center Window & Compact Menu

All settings live in a native macOS **Control Center** window (`⌘,` from the menu or clicking the app icon), keeping the menu bar and right-click menu clean with only frequently used actions (**Control Center**, **Open Chat**, **Show/Hide**, **Pomodoro**, **Lid Awake**, **MagSafe LED**, **Do Not Disturb**, **Last Card**, **Quit**).

### 1. Overview
- Live status tiles for **Dots**, **Pomodoro**, **Lid Awake**, and **MagSafe LED**.
- One-click buttons for all built-in animations and 6 signature 3D tricks.
- Recent card history with one-click reopen and clear.

### 2. Appearance, 3D Pet Studio, Behavior, Modules & Voice/Sound
- **Appearance**: live 3D `BotBodyFace` preview, 4 stock PBR chassis skins (`Obsidian`, `Ceramic`, `Copper`, `Smoked`), 4 LED eye colors (`Ice`, `Amber`, `Mint`, `Lavender`), **HDR mode** (macOS EDR `CAMetalLayer` `.rgba16Float` / `extendedLinearDisplayP3` and Windows Display-P3 boost, auto-dimmed in Night Visor), warm **Night Visor** mode, 5 sizes (`36`–`156`), custom companion name (defaults to **Dots**), **UI Language** (`Auto` / `Русский` / `English`), and independent **Dock Icon** / **Menu Bar Icon** toggles.
- **3D Pet Studio & Custom Skins (`pet.json`)** (macOS & Windows): interactive 360° turntable preview with camera angle presets, 4 body shapes (`classic`, `round`, `tall`, `chibi`), 9 ear/headgear styles (`classic`, `cat`, `bunny`, `fox`, `bear`, `antenna`, `headphones`, `horns`, `none`), 6 accessories (`none`, `halo`, `crown`, `bow`, `glasses`, `sprout`), 4 visor eye styles (`led`, `cat`, `dots`, `star`) + soft gradient blush, full PBR controls (`metalness`, `roughness`, `opacity`, finish presets), 8 curated presets, randomizer, and one-click **AI Prompt + Paste JSON** import (works with any AI subscription, no API keys needed). See [docs/CUSTOM_PETS.md](docs/CUSTOM_PETS.md).
- **Behavior & Modules**:
  - **Cursor Gaze**: radius mode (default) + optional **Follow Across Entire Screen** child toggle with smooth nonlinear clamp and CPU-friendly polling.
  - **Optional Dots / MCP**: disable to run as a fully standalone desktop companion (stops `companion-inbox.json` watcher, hides Dots chat & working indicators). Configurable chat launch mode (**App** vs **Website (Browser)**) on both macOS and Windows.
  - **Optional Lid Awake, MagSafe LED & Mac Gateway** (macOS): disable unused modules to hide their tabs/menus and stop background polling without altering system settings.
  - **4-Edge Docking**, **Auto-Dock on Calls**, **Click-to-Mute Mic on Calls**, **Battery Reactions**, **Music Reaction** (Apple Music / Spotify), **Global Hotkeys**, **Launch at Login**, **Do Not Disturb**, and **System Health Monitor**.
- **Voice & Sound**: **14 chime presets** (Silent + 13 system/synthesized sounds: Pop, Tink, Glass, Purr, Ping, Hero, Submarine, Bottle, Blow, Morse, Frog, Funk, Basso) + optional **Voice TTS** (`OpenAI`, `Google Gemini`, or offline OS speech).
- **Auto-Updates (macOS & Windows)**: checks GitHub Releases automatically on launch and every 12 hours, plus manual check from the Control Center header or menu; downloads verified release assets (`DotsCompanion-macOS.zip` / `DotsCompanion-win-x64.exe` / `DotsCompanion-win-arm64.exe`) and installs with one click.

### 3. Pet-to-Pet Link & Standalone Mini-Chat (macOS ↔ Windows)
Connect two or more pets across macOS and Windows with no registration:
- **Settings in Control Center → Pets**: toggle on/off, custom WebSocket relay URL (`wss://` or LAN `ws://`), invite room code (`Generate` / `Copy`), and **AES-256-GCM E2EE** (enabled by default).
- **Standalone Mini-Chat Window** (opens via right-click on the pet → **Pet Mini-Chat…**, from the menu bar/tray, or from Control Center):
  - **Chat**: real-time messages with live **«typing…»** indicator (and `typing` mascot animation), **unread counter** in menus/sidebar, and **presence statuses** (`Free`, `Busy`, `On a call`, `Getting coffee`).
  - **Reactions**: 9 instant 3D animations (`Wink`, `Hearts`, `Wave`, `Hop`, `Pet`, `Sleep`, `Coffee`, `Comet`, `Confetti`) with optional caption.
  - **Cards**: send styled visor cards (`Note`, `Praise`, `Reminder`, `Important`) with live preview and optional TTS; incoming messages wake the pet with a hop/confetti + chime and support **inline Quick Reply** right on the desktop card.

### 4. Pomodoro
- Live glowing progress ring, `Start / Stop`, `Pause / Resume`, `Next Phase`, and **Mini-Visor HUD** toggle.
- Configurable work (`15/20/25/30 min`), short break (`5/10/15 min`), periods (`2/3/4/6`), long break (`15/20/25/30 min`), and separate work/break chimes.
- **Focus Automation**: optional **Auto-DND** during focus work sessions (auto-clears on break/stop without overriding manual DND) and **MagSafe LED phase sync** (customizable LED modes for focus & break).
- Live state sync via `~/.config/dots-companion/companion-pomodoro.json` (`0600`, `%APPDATA%\dots-companion\companion-pomodoro.json` on Windows) and `kind: "pomodoro"` inbox commands.

### 5. Lid Awake (Autonomous, macOS)
Keep your MacBook running with the lid closed — no external app required:
- Permanent mode, quick temporary timers (`15m / 30m / 1h / 2h / 4h`), and custom duration input.
- Built-in **Weekly Schedule Editor** (midnight-crossing intervals, normal sleep / keep awake / 15 min on lid close / 1 h on lid close).
- Real-time `IOKit` sensors: AC vs battery, charge level, thermal state (`nominal`–`critical`), lid state (`AppleClamshellState`), and external display detection (`CoreGraphics`).
- Safety guards: AC-only mode, battery limit cutoff, thermal protection (`serious`/`critical` auto-pause), max timer cap, and lid-close actions (skip with external display, display sleep, native screen lock, sound + volume).

### 6. MagSafe 3 LED & Codex CLI (Autonomous, macOS)
Direct AppleSMC (`ACLC`) control for Apple Silicon MacBooks with MagSafe 3:
- All **8 LED modes**: `System`, `Off`, `Green`, `Orange`, `Flash`, `Slow Blink`, `Fast Blink`, `Blink & Off`.
- Temporary timers, built-in **Weekly Schedule Editor**, and automatic restoration on power connect/disconnect.
- **Codex CLI & Shell Indication** (`codex-led` / `dots-led`):
  - Configurable modes for **Working**, **Success** (with duration & notification), and **Error** (with duration & notification).
  - Supports concurrent terminal tasks without prematurely clearing the working LED.
  - Usage after installing CLI tools:
    ```bash
    codex-led exec "Fix the failing tests"
    dots-led run -- make build
    dots-led run --working blink-slow --success green --error blink-fast -- ./deploy.sh
    ```
  - Optional toggle to mirror the companion's `working` status to the MagSafe LED.

### 7. Mac Gateway (`DotsGateway.app`, macOS)
Native Swift Streamable HTTP MCP daemon (`guru.shd.dots.gateway` on `127.0.0.1:18766`) running as an isolated background helper (`~/.config/dots-companion/gateway/DotsGateway.app`, `LSUIElement = true`) so updating Dots Companion never resets macOS TCC permissions:
- **46 MCP tools** with independent per-scope Bearer tokens: **Apple Reminders** (read/write/subtasks/flags/tags/attachments & two-step confirmed deletion), **Apple Music** (status/play/pause/next in already-open Music.app), **Local Files** (read-only metadata/search/UTF-8 text in approved folders without hydrating iCloud files), **Mac Diagnostics** (CoreAudio output class & bounded event counts), and **all 18 Dots Companion tools**.
- **Control Center → Mac Gateway**: live daemon & OpenAI Tunnel (`guru.shd.dots.tunnel`) status, one-click install/rebuild/uninstall (`scripts/install-gateway.sh`), macOS permission buttons, live **Read/Write** toggles per Apple Reminders list, and live toggles for the 8 read-only folders.
- Full reference: [docs/MAC_GATEWAY.md](docs/MAC_GATEWAY.md).

### 8. Built-in AI Brain («Нейросети», macOS & Windows)
Turn Pixie into an instant desktop AI assistant without locking into a single vendor:
- **5 API Providers + 3 Local Subscription CLIs**: **DeepSeek**, **OpenAI** (native `/v1/responses` API with tool calling), **Google Gemini**, **Anthropic Claude**, **Custom / Ollama**, plus local **AGY CLI**, **Claude Code CLI**, and **Codex CLI** (live model discovery via `agy models` and `~/.codex/models_cache.json`). Auto-detects existing API keys from `~/.config/*/config.json` and environment variables.
- **Per-Task Model Routing**: set a default provider/model and optionally assign specialized models for **Quick Ask**, **Vision / Files**, **Clipboard**, and **Deep Reasoning**.
- **Ask Pixie Chat (`⌃⌥Space` / `Ctrl+Alt+Space`)**: standalone multi-turn AI chat window with sliding conversation memory across all API & CLI providers, smooth content-fitted height, optional Always-on-Top pin, New Chat reset, compact hover action icons (Copy / Speak / Pocket), and live tool calling — Pixie can start a Quick Timer, control Pomodoro, toggle DND or MagSafe LED (macOS), play animations, save answers to the Pocket Shelf, speak replies via TTS, or invoke `DotsGateway` (Reminders, Music, Files) on macOS.
- **Orchestrator Mode**: toggle **Orchestrator** directly in the Ask Pixie header — the lead model automatically inspects all connected models by strength (fast/cheap, vision/PDF, deep reasoning/coding CLIs), splits multi-part requests into parallel specialist subtasks, and synthesizes a verified answer with a collapsible **Worker trace**.
- **Clipboard Assistant (`⌃⌥E` / `Ctrl+Alt+E`)**: one-click Explain / Translate / Reply / Summarize for copied text.
- **Push-to-Talk Voice (`⌃⌥V` / `Ctrl+Alt+V`)**: local Apple Speech (macOS) / Web Speech (Windows), or cloud `.wav` transcription via OpenAI Transcribe / DeepSeek ASR.
- **Smart Drop & Pocket (`✨ AI`)**: drop images, PDFs, text, or links onto Pixie or click **AI** on any Pocket Shelf item for instant analysis.
- **Coding Agent Hooks**: 1-click install/uninstall for **Claude Code** (`~/.claude/settings.json`) and **Codex CLI** (`~/.codex/config.toml` with safe chaining over any existing `notify` hook), plus a universal CLI command (`scripts/dots-agent-hook.sh`) so Pixie celebrates finished tasks with confetti, visor cards, and MagSafe LED.

---

## Mouse, Gestures & Performance

- **Cursor Gaze Tracking**: smooth 50 Hz 3D head yaw/pitch and 3D LED eye-plane (`eyeNode`) via `LiveGazeFace` → `CALayer` with adaptive idle backoff (420 ms idle) and App Nap support.
- **Shake-to-Summon**: rapidly shake your cursor left-right (4 crisp swings in 0.65 s) — Pixie glides right next to your pointer with a playful hop, even if hidden (`⌃⌥H`) or tucked at a screen edge (toggleable in **Behavior**).
- **Single Click** — instant system microphone mute/unmute (`MUTE` ↔ `MIC`) when the microphone is active or muted (enabled by default, toggleable in **Voice & Sound**), otherwise a playful reaction; **Double Click** — open chat (`companion-chat-url` in `UserDefaults`, defaults to `https://chatgpt.com/`).
- **Circular Petting** — trace a smooth circle (~1.15 turns) for hearts, happy eyes, and a soft purr.
- **4-Edge Docking** — drag to any screen edge to tuck away; single click while docked opens chat immediately.
- **Low-Power Idle Performance**: macOS idles at **~0.0–0.5% CPU**, ~0 idle wakeups/sec, and **~50 MB** physical memory footprint (3D render ~0.4 ms/frame on Apple Silicon, `Darwin.poll` LAN discovery, `.memoryless` HDR MSAA, 24 fps ProMotion cap on ambient breathing); Windows moves ambient breathing to CSS GPU compositing and stops WebGL rendering completely while idle.

---

## Built-in MCP Server & Inbox Protocol

Dots Companion ships with a zero-dependency Python 3 MCP server in [mcp/server.py](mcp/server.py) (13 tools on macOS, 12 on Windows: cards, TTS speech, animations, Pomodoro, quick timer, DND, custom pet `pet.json` saving, macOS-only MagSafe LED, visibility, and status). It supports **stdio** (default — Claude Desktop, Cursor, Windsurf, Claude Code, Codex CLI, Antigravity) and **Streamable HTTP** (`--http 127.0.0.1:8765`, optional `--token`).

Quick `mcp.json` / `claude_desktop_config.json` snippet:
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
Full setup instructions and tool list: [mcp/README.md](mcp/README.md).

Under the hood, commands are delivered via `DispatchSource.makeFileSystemObjectSource` (zero polling):
- Default runtime dir: `~/.config/dots-companion/` (`0700`, created automatically; override with `DOTS_COMPANION_RUNTIME_DIR`; legacy `~/Developer/AlyaGateway/.runtime/` is also watched)
- Inbox: `companion-inbox.json` (`0600`, `<= 4096` bytes, max 4 commands, TTL `0 < ttl <= 120` s)
- Receipt: `companion-displayed.json`
- Pomodoro state: `companion-pomodoro.json`

Supported `kind`: `card` (optional `style`, `filename` for `result`, and `speak: true | false` to force or suppress TTS for that card), `speak` (standalone TTS phrase with optional `instructions`), `working`, `idle`, `pomodoro`, `timer`, `dnd`, `magsafe`, `show`, `hide`, and all 20 animations (`wink`, `confetti`, `inspect`, `typing`, `painting`, `thinking`, `wave`, `nod`, `hop`, `bow`, `double_blink`, `tilt`, `eye_smile`, `pirouette`, `backflip`, `skillet`, `comet`, `doze`, `heart`, `music`, `coffee`).

---

## Build, Install Daemon & Test

```bash
git clone https://github.com/bulava92/dots-companion.git
cd dots-companion

# 1. Build the unified privileged helper (bundled inside the app)
mkdir -p "Dots Companion.app/Contents/Helpers"
clang -O2 -target arm64-apple-macosx14.0 -c Daemon/SMCHelper.c -o /tmp/dots-smc-helper.o
swiftc -O -target arm64-apple-macosx14.0 \
  -import-objc-header Daemon/SMCHelper.h \
  Daemon/dots-system-daemon.swift /tmp/dots-smc-helper.o \
  -framework IOKit -framework Foundation \
  -o "Dots Companion.app/Contents/Helpers/dots-companion-daemon"
rm -f /tmp/dots-smc-helper.o
cp scripts/dots-led scripts/codex-led "Dots Companion.app/Contents/Helpers/"

# 2. Build & ad-hoc sign the app
swiftc -O -parse-as-library -target arm64-apple-macosx14.0 \
  -framework AppKit -framework AVFoundation -framework SwiftUI -framework Combine \
  -framework ImageIO -framework ServiceManagement -framework QuartzCore \
  -framework CoreAudio -framework Carbon -framework SceneKit \
  -framework Metal -framework MetalKit -framework IOKit -framework Network \
  -framework Vision -framework QuickLookUI -framework Speech -framework PDFKit \
  Sources/*.swift -o "Dots Companion.app/Contents/MacOS/AlyaCompanion"

codesign --force --deep --sign - "Dots Companion.app"

# 3. Run full self-test
"./Dots Companion.app/Contents/MacOS/AlyaCompanion" --self-test

# 4. (Optional) Build & install the native Mac Gateway helper (DotsGateway.app)
./scripts/install-gateway.sh
```

Install the autonomous system helper & CLI tools (`dots-companion-daemon`, `dots-led`, `codex-led`) either **in one click** inside **Control Center → Lid Awake / MagSafe LED**, or from Terminal:
```bash
zsh ./scripts/install-daemon.sh
# To uninstall the helper and restore normal sleep:
zsh ./scripts/uninstall-daemon.sh
```

### Building on Windows (10/11, Local Tauri v2 Build)

Requires **Node.js 20+**, **Rust** (`rustup`), and **Microsoft Edge WebView2**:
```powershell
cd windows
npm install
npm run tauri -- build --bundles nsis
```
The NSIS installer is written to `windows/src-tauri/target/release/bundle/nsis/`.

---

## License

Licensed under the **MIT License** — see [LICENSE](LICENSE). Free to use, modify, and distribute with attribution (`Copyright (c) 2026 Mark Kats (@bulava92)`).
