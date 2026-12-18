# Mac Gateway (`DotsGateway.app`)

**DotsGateway** is a native Swift macOS background daemon and Streamable HTTP MCP server integrated into **Dots Companion**. It exposes Apple Reminders, Apple Music, read-only local files, bounded Mac diagnostics, and the full Dots Companion toolset over loopback `127.0.0.1:18766` (and optionally to ChatGPT through a private OpenAI Tunnel).

## Why `DotsGateway.app` Is a Separate Helper Bundle

- **Stable macOS TCC identity (`guru.shd.dots.gateway`):** Rebuilding or updating `Dots Companion.app` with an ad-hoc signature never invalidates macOS permissions (Full Access to Reminders, Folders, Music Automation) granted to `DotsGateway.app`.
- **Single native Swift process (`LSUIElement = true`):** Runs silently in the background via LaunchAgent `guru.shd.dots.gateway` with zero Python runtime dependencies, zero Dock icon, and single-digit-millisecond in-process execution.
- **Strict blast-radius isolation:** Only `DotsGateway.app` holds OS permissions for Reminders, folders, and Music; `Dots Companion.app` itself has no direct access to those resources and manages the helper through Control Center.

## Architecture

```
ChatGPT / MCP Client
  └─ (optional) guru.shd.dots.tunnel  (tunnel-client, health: 127.0.0.1:18767/healthz)
       └─ guru.shd.dots.gateway       (DotsGateway.app --serve --port 18766)
            ├─ POST/DELETE /mcp       (Streamable HTTP MCP 2025-11-25 / 2025-03-26)
            ├─ GET /health            (loopback status & calendars for Control Center)
            ├─ EventKit + Contents/Helpers/reminderkit-tree  (Reminders & subtasks)
            ├─ MusicNative            (Apple Music in already-open Music.app)
            ├─ NativeFiles            (read-only approved folder aliases, no iCloud fetch)
            ├─ AudioOutput + log(1)   (CoreAudio class & bounded event counts)
            └─ ~/.config/dots-companion/companion-inbox.json (19 Dots Companion tools)
```

## Runtime Directory & Credentials

All runtime state lives privately in `~/.config/dots-companion/gateway/` (`0700`, files `0600`):

| File | Purpose |
|---|---|
| `DotsGateway.app` | Signed native Swift helper bundle (includes `Contents/Helpers/reminderkit-tree`) |
| `mcp-token` | Read-only basic Reminders Bearer token (`Authorization`) |
| `mcp-rich-token` | Extended Reminders read/write Bearer token (`Authorization`) |
| `mcp-music-token` | Scoped Apple Music header (`X-Alya-Music-Authorization`) |
| `mcp-files-token` | Scoped read-only Files header (`X-Alya-Files-Authorization`) |
| `mcp-diagnostics-token` | Scoped Mac Diagnostics header (`X-Alya-Diagnostics-Authorization`) |
| `mcp-chat-delete-token` | Scoped two-step Reminders delete header (`X-Alya-Chat-Delete-Authorization`) |
| `mcp-companion-token` | Scoped Dots Companion header (`X-Alya-Companion-Authorization`) |
| `rich-read-lists.json`, `write-lists.json`, `chat-delete-lists.json` | Approved Apple Reminders calendar UUID allowlists (reloaded live without restart) |
| `file-aliases.json` | Approved folder aliases (`documents`, `desktop`, `downloads`, `pictures`, `music`, `movies`, `developer`, `icloud`) — reloaded live |
| `native-receipts/`, `native-music-receipts/` | Idempotency & mutation receipt journals (`UUIDv4`) |
| `openai-tunnel/profile.yaml` | Optional private OpenAI `tunnel-client` profile |

## MCP Tool Catalog (47 Tools)

- **Reminders (basic, 3):** `reminders_health`, `reminders_list`, `reminders_read`.
- **Reminders (rich, 10):** `reminders_lists`, `reminders_list_page`, `reminders_get_details`, `reminders_search`, `reminders_create`, `reminders_update`, `reminders_complete`, `reminders_resume`, `reminders_move`, `reminders_tree` (subtasks via `parentID`, flags, tags, URL & file attachment metadata via `reminderkit-tree` reconciled against EventKit).
- **Reminders (two-step deletion, 4):** `reminders_prepare_chat_delete`, `reminders_confirm_chat_delete`, `reminders_prepare_tree_delete`, `reminders_confirm_tree_delete` (5-minute challenge, snapshot verification, leaf-to-root removal).
- **Apple Music (4):** `music_status`, `music_play`, `music_pause`, `music_next` (only in already-open `Music.app`, never launches Music or changes volume).
- **Local Files (read-only, 5):** `file_metadata`, `file_find`, `file_search`, `file_search_all`, `file_read_text` (local UTF-8 text up to 48 KiB, blocks secrets/packages/dotfiles, sets `IOPOL_MATERIALIZE_DATALESS_FILES_OFF` so cloud-only iCloud files are never downloaded).
- **Mac Diagnostics (2):** `diagnostics_audio_output` (transport class only, no device name), `diagnostics_recent_events` (aggregated event counters over `5m`/`15m`, zero raw log lines).
- **Dots Companion (19):** `companion_show_card`, `companion_wink`, `companion_confetti`, `companion_show`, `companion_hide`, `companion_animate`, `companion_emotion` (Live Portrait only, e.g. `kiss` / `airKiss`), `companion_speak`, `companion_pomodoro`, `companion_timer`, `companion_dnd`, `companion_magsafe`, `companion_select_pet`, `companion_shelf`, `companion_petlink`, `companion_clean_mode`, `companion_status`, `companion_list_pets`, `companion_save_pet`.

## Install, Manage & Uninstall

Install or rebuild from **Control Center → Mac Gateway**, or from Terminal:

```zsh
./scripts/install-gateway.sh
./scripts/uninstall-gateway.sh
```

Inside **Control Center → Mac Gateway**, you can:
- View live status of `guru.shd.dots.gateway` (`18766`) and `guru.shd.dots.tunnel` (`18767`), restart services, rebuild or uninstall the helper, and copy the MCP URL.
- Grant macOS **Reminders Full Access** and **Music Automation** for `DotsGateway.app` in one click.
- Toggle **Read / Write** access for individual Apple Reminders lists and toggle any of the 8 read-only folders — changes apply live without restarting the gateway.
- Hide or show the module in **Control Center → Behavior → Modules**.
