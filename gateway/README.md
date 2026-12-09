# DotsGateway (macOS Native Module)

`DotsGateway.app` is the native Swift background helper and Streamable HTTP MCP server for **Dots Companion on macOS**.

## Architecture

- **Single native Swift daemon (`guru.shd.dots.gateway`)** listening on `127.0.0.1:18766`:
  - `POST /mcp` & `DELETE /mcp` — Streamable HTTP MCP (`2025-11-25`, `2025-03-26`) with independent per-scope Bearer tokens.
  - `GET /health` — loopback-only operational status for Dots Companion Control Center.
  - **Apple Reminders** (`EventKit` + embedded `Contents/Helpers/reminderkit-tree` for subtasks, flags, tags, attachments, and two-step confirmed deletion).
  - **Apple Music** (`MusicNative` — status, play, pause, next track in already-open `Music.app`).
  - **Local Files** (`NativeFiles` — read-only metadata, search, and UTF-8 text up to 48 KiB strictly inside approved folder aliases; never hydrates iCloud files).
  - **Mac Diagnostics** (`CoreAudio` output class + bounded aggregated event counts without raw log lines).
  - **Dots Companion MCP** — all 18 companion tools delivered atomically to `~/.config/dots-companion/companion-inbox.json`.
- **Optional OpenAI Tunnel (`guru.shd.dots.tunnel`)** — `tunnel-client` forwarding remote ChatGPT MCP calls to `127.0.0.1:18766/mcp`.
- **Runtime directory:** `~/.config/dots-companion/gateway` (mode `0700`, private tokens `0600`). Because `DotsGateway.app` lives separately from `Dots Companion.app`, rebuilding Dots Companion never resets macOS TCC permissions.

## Install / Uninstall

```zsh
./scripts/install-gateway.sh
./scripts/uninstall-gateway.sh
```
