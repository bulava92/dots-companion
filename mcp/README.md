# Dots Companion MCP Server

Zero-dependency Python 3 MCP server for controlling **Dots Companion** (macOS `Dots Companion.app` & Windows Tauri app) from any MCP-compatible AI client (Claude Desktop, Cursor, Windsurf, Claude Code, Codex CLI, Antigravity, or remote clients via Streamable HTTP).

## How it works

The server validates tool calls and writes atomic `0600` JSON commands into:

- **macOS / Linux**: `~/.config/dots-companion/companion-inbox.json` (default, created automatically with `0700` permissions)
- **Windows**: `%APPDATA%\dots-companion\companion-inbox.json`
- or a custom directory via `--runtime-dir` / `DOTS_COMPANION_RUNTIME_DIR`

Dots Companion on macOS watches both `~/.config/dots-companion/companion-inbox.json` and `~/Developer/AlyaGateway/.runtime/companion-inbox.json` (legacy gateway path) automatically.

## Available Tools (18 on macOS / 17 on Windows)

| Tool | Purpose |
| --- | --- |
| `companion_show_card` | Show a notification card (`text`, `style?`, `filename?`, `speak?`) |
| `companion_speak` | Speak a phrase aloud via configured TTS (`text`, `instructions?`) |
| `companion_animate` | Play one of 19 named animations (`effect`) |
| `companion_wink` | Wink animation |
| `companion_confetti` | Confetti burst |
| `companion_show` / `companion_hide` | Show or hide the mascot |
| `companion_pomodoro` | Control Pomodoro timer (`action?`, `workMinutes?`, `breakMinutes?`, `longBreakMinutes?`, `periods?`, `showTimer?`) |
| `companion_timer` | Quick countdown timer (`action`, `seconds?`, `label?`) |
| `companion_dnd` | Toggle Do Not Disturb (`action`, `minutes?`) |
| `companion_magsafe` | Set MagSafe 3 LED mode (`mode`, `minutes?`) — **macOS only** (omitted on Windows and returns `isError: true`) |
| `companion_save_pet` | Save a v2 custom `pet.json` skin (PBR, `accessories`, `forehead`, `outfit`, `arms`, `parts` with `mirror`/animations) into `<runtime_dir>/pets/<id>.json` and optionally activate it immediately |
| `companion_list_pets` | List saved custom pets (`id`, `name`, `partsCount`) |
| `companion_select_pet` | Switch active custom pet (`id`), reset to stock (`""`), generate a random pet (`random: true`), or change stock `skin`/`eyeColor` |
| `companion_shelf` | Save a text note (`text`) or link (`url`) with optional `title` into Pocket (Shelf) |
| `companion_petlink` | Send a mini-chat message (`message`), reaction (`reaction`), or card (`card`) via PetLink |
| `companion_clean_mode` | Start screen-cleaning lock mode (`seconds?` 10..120, default 30) |
| `companion_status` | Read last delivery receipt, Pomodoro state, and saved custom pets (read-only) |

## Quick Setup (stdio)

Replace `/path/to/dots-companion` with the actual path to this repository.

### Claude Desktop (`~/Library/Application Support/Claude/claude_desktop_config.json`)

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

### Cursor / Windsurf / Antigravity (`mcp.json`)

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

### Claude Code

```bash
claude mcp add dots-companion -- python3 /path/to/dots-companion/mcp/server.py
```

## Remote Mode (Streamable HTTP)

For remote clients (e.g. via Tailscale or Cloudflare Tunnel):

```bash
DOTS_COMPANION_MCP_TOKEN="your-secret-token" \
  python3 /path/to/dots-companion/mcp/server.py --http 127.0.0.1:8765
```

Send JSON-RPC `POST` requests to `http://127.0.0.1:8765/mcp` with `Authorization: Bearer <token>` (health check: `GET /health`).
