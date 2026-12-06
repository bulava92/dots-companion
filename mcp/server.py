#!/usr/bin/env python3
r"""Standalone zero-dependency MCP server for Dots Companion (macOS & Windows).

Supports:
  - stdio transport (default) for Claude Desktop, Cursor, Windsurf, Codex CLI, Claude Code, Antigravity
  - Streamable HTTP transport (`--http 127.0.0.1:8765`, optional `--token`) for remote MCP clients

Commands are written atomically (mode 0600 on POSIX, <= 4096 bytes) to:
  - macOS/Linux: ~/.config/dots-companion/companion-inbox.json
  - Windows:     %APPDATA%\dots-companion\companion-inbox.json
  (or $DOTS_COMPANION_RUNTIME_DIR)
"""

from __future__ import annotations

import argparse
import hmac
import json
import os
from pathlib import Path
import stat
import sys
import tempfile
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SERVER_NAME = "dots-companion"
SERVER_VERSION = "0.5.6"
SUPPORTED_PROTOCOLS = ("2025-03-26", "2024-11-05")

def default_runtime_dir() -> Path:
    if os.name == "nt":
        appdata = os.environ.get("APPDATA", "").strip()
        if appdata:
            return Path(appdata) / "dots-companion"
        return Path.home() / "AppData" / "Roaming" / "dots-companion"
    return Path.home() / ".config" / "dots-companion"


DEFAULT_RUNTIME_DIR = default_runtime_dir()
LEGACY_GATEWAY_DIR = Path.home() / "Developer" / "AlyaGateway" / ".runtime"

IS_WINDOWS = os.name == "nt"

BASE_OPS = {
    "companion_show_card": "card",
    "companion_wink": "wink",
    "companion_confetti": "confetti",
    "companion_show": "show",
    "companion_hide": "hide",
    "companion_animate": "animation",
    "companion_speak": "speak",
    "companion_pomodoro": "pomodoro",
    "companion_timer": "timer",
    "companion_dnd": "dnd",
    "companion_magsafe": "magsafe",
}

def active_ops() -> dict[str, str]:
    if os.name == "nt":
        return {k: v for k, v in BASE_OPS.items() if k != "companion_magsafe"}
    return dict(BASE_OPS)

OPS = BASE_OPS

UUID_SCHEMA = {
    "type": "string",
    "format": "uuid",
    "description": "Optional UUID for idempotency; generated automatically if omitted.",
}

MOTIONS = (
    "inspect", "typing", "painting", "thinking", "wave", "nod", "hop", "bow",
    "double_blink", "tilt", "eye_smile", "pirouette", "backflip",
    "skillet", "comet", "doze", "heart", "music", "coffee",
)
STYLES = ("note", "praise", "reminder", "important", "result")
POMODORO_ACTIONS = ("start", "stop", "pause", "resume", "skip", "config")
TIMER_ACTIONS = ("start", "stop", "pause", "resume")
DND_ACTIONS = ("on", "off")
MAGSAFE_MODES = ("system", "off", "green", "orange", "flash", "blink-slow", "blink-fast", "blink-off")


def _bad_text(s: object, limit: int, allow_newlines: bool = True) -> bool:
    if type(s) is not str or not s.strip() or len(s) > limit:
        return True
    allowed = "\n\t" if allow_newlines else ""
    return any((ord(c) < 32 and c not in allowed) or 0xD800 <= ord(c) <= 0xDFFF or ord(c) == 127 for c in s)


def _valid_int(v: object, lo: int, hi: int) -> bool:
    return type(v) is int and lo <= v <= hi


def tool_schemas() -> list[dict]:
    descriptions = {
        "card": "Show a short plain-text notification card on the user's desktop. For a result card, use style=result. Optional filename is a single existing file name in Downloads (clicking reveals it in Finder / File Explorer).",
        "wink": "Animate a wink on the desktop companion.",
        "confetti": "Play a short confetti burst on the user's desktop.",
        "show": "Show the desktop companion figurine on screen.",
        "hide": "Hide the desktop companion figurine.",
        "animation": "Play a named companion animation: inspect, typing, painting, thinking, wave, nod, hop, bow, double_blink, tilt, eye_smile, pirouette, backflip, skillet, comet, doze, heart, music, or coffee.",
        "speak": "Speak a short phrase aloud via the companion's configured TTS voice. Plays only when Voice TTS is enabled in Control Center and respects calls/DND.",
        "pomodoro": "Control the companion's Pomodoro timer (start, stop, pause, resume, skip phase, or update work/break durations and period count).",
        "timer": "Start, pause, resume, or stop a quick countdown timer HUD on the user's desktop.",
        "dnd": "Enable or disable the companion's Do Not Disturb mode (optionally for N minutes; omit minutes for until-cancelled).",
        "magsafe": "Set the MacBook MagSafe 3 LED mode (macOS only; system, off, green, orange, flash, blink-slow, blink-fast, blink-off), optionally as a temporary override for N minutes.",
    }
    tools: list[dict] = []
    for name, kind in active_ops().items():
        fields: dict[str, dict] = {"requestID": UUID_SCHEMA}
        required: list[str] = []
        if kind == "card":
            fields["text"] = {"type": "string", "minLength": 1, "maxLength": 240}
            fields["style"] = {"type": "string", "enum": list(STYLES)}
            fields["filename"] = {
                "type": "string",
                "minLength": 1,
                "maxLength": 240,
                "description": "Only with style=result; basename in Downloads, no path separators.",
            }
            fields["speak"] = {
                "type": "boolean",
                "description": "Optional. true speaks the card aloud (when TTS is enabled), false suppresses auto-speak; omit to follow Control Center's auto-speak setting.",
            }
            required.append("text")
        elif kind == "animation":
            fields["effect"] = {"type": "string", "enum": list(MOTIONS)}
            required.append("effect")
        elif kind == "speak":
            fields["text"] = {"type": "string", "minLength": 1, "maxLength": 400}
            fields["instructions"] = {
                "type": "string",
                "minLength": 1,
                "maxLength": 240,
                "description": "Optional tone/style instructions for cloud TTS.",
            }
            required.append("text")
        elif kind == "pomodoro":
            fields["action"] = {"type": "string", "enum": list(POMODORO_ACTIONS)}
            fields["workMinutes"] = {"type": "integer", "minimum": 1, "maximum": 180}
            fields["breakMinutes"] = {"type": "integer", "minimum": 1, "maximum": 60}
            fields["longBreakMinutes"] = {"type": "integer", "minimum": 1, "maximum": 90}
            fields["periods"] = {"type": "integer", "minimum": 1, "maximum": 12}
            fields["showTimer"] = {"type": "boolean"}
        elif kind == "timer":
            fields["action"] = {"type": "string", "enum": list(TIMER_ACTIONS)}
            fields["seconds"] = {
                "type": "integer",
                "minimum": 5,
                "maximum": 43200,
                "description": "Required when action=start.",
            }
            fields["label"] = {
                "type": "string",
                "minLength": 1,
                "maxLength": 60,
                "description": "Optional short label when action=start.",
            }
            required.append("action")
        elif kind == "dnd":
            fields["action"] = {"type": "string", "enum": list(DND_ACTIONS)}
            fields["minutes"] = {
                "type": "integer",
                "minimum": 1,
                "maximum": 1440,
                "description": "Optional duration when action=on; omit for indefinite DND.",
            }
            required.append("action")
        elif kind == "magsafe":
            fields["mode"] = {"type": "string", "enum": list(MAGSAFE_MODES)}
            fields["minutes"] = {
                "type": "integer",
                "minimum": 1,
                "maximum": 1440,
                "description": "Optional temporary duration in minutes; omit for persistent mode.",
            }
            required.append("mode")
        tools.append({
            "name": name,
            "description": descriptions[kind] + " The result confirms queueing, not display.",
            "inputSchema": {
                "type": "object",
                "properties": fields,
                "required": required,
                "additionalProperties": False,
            },
            "annotations": {
                "readOnlyHint": False,
                "destructiveHint": False,
                "openWorldHint": False,
                "idempotentHint": True,
            },
        })

    tools.append({
        "name": "companion_status",
        "description": "Read the companion's latest delivery receipt and Pomodoro state from the local runtime directory.",
        "inputSchema": {
            "type": "object",
            "properties": {},
            "additionalProperties": False,
        },
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
            "openWorldHint": False,
            "idempotentHint": True,
        },
    })
    tools.append({
        "name": "companion_save_pet",
        "description": "Save a custom pet skin JSON (<runtime_dir>/pets/<id>.json) for Dots Companion so the user can switch or generate custom pets via any AI subscription.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "id": {"type": "string", "description": "Slug id (latin letters, digits, - or _)"},
                "name": {"type": "string", "description": "Display name of the custom pet"},
                "accessory": {"type": "string", "enum": ["none", "halo", "crown", "bow", "glasses", "sprout"], "description": "Optional head/face accessory"},
                "body": {"type": "object", "description": "{shape: classic|round|tall|chibi, color, trimColor, metalness, roughness, opacity}"},
                "ears": {"type": "object", "description": "{style: classic|cat|bunny|fox|bear|antenna|headphones|horns|none, scale}"},
                "visor": {"type": "object", "description": "{eyeColor, eyeGlow, eyeStyle: led|cat|dots|star, blush}"},
            },
            "required": ["id", "name", "body", "ears", "visor"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    })
    return tools


def validate_command(name: str, args: dict | None) -> dict:
    kind = OPS.get(name)
    if not kind:
        raise ValueError(f"Unknown tool: {name}")
    if args is None:
        args = {}
    if type(args) is not dict:
        raise ValueError("Arguments must be an object")

    raw_id = args.get("requestID")
    if raw_id is None:
        ident = str(uuid.uuid4())
    else:
        if type(raw_id) is not str or len(raw_id) != 36:
            raise ValueError("requestID must be a canonical UUID")
        try:
            if str(uuid.UUID(raw_id)) != raw_id:
                raise ValueError("requestID must be a canonical lowercase UUID")
        except ValueError as exc:
            raise ValueError("requestID must be a valid UUID") from exc
        ident = raw_id

    clean_keys = set(args.keys()) - {"requestID"}

    if kind == "card":
        if not {"text"} <= clean_keys <= {"text", "style", "filename", "speak"} or args.get("style", "note") not in STYLES:
            raise ValueError("Invalid arguments for companion_show_card")
        if "filename" in args:
            f = args["filename"]
            if (
                args.get("style") != "result"
                or type(f) is not str
                or not f
                or f.startswith(".")
                or any(c in f for c in ("/", "\\", ":"))
                or any(ord(c) < 32 or 127 <= ord(c) < 160 or 0xD800 <= ord(c) <= 0xDFFF for c in f)
                or len(f.encode("utf-8")) > 240
            ):
                raise ValueError("Invalid filename (must be a plain basename with style=result)")
        if "speak" in args and type(args["speak"]) is not bool:
            raise ValueError("speak must be a boolean")
        text = args["text"]
        if _bad_text(text, 240):
            raise ValueError("text must be 1..240 printable characters")
        out = {"id": ident, "kind": "card", "text": text, "style": args.get("style", "note")}
        if "filename" in args:
            out["filename"] = args["filename"]
        if "speak" in args:
            out["speak"] = args["speak"]
        return out

    if kind == "animation":
        if clean_keys != {"effect"} or args["effect"] not in MOTIONS:
            raise ValueError("effect must be one of the supported animations")
        return {"id": ident, "kind": args["effect"]}

    if kind == "speak":
        if not {"text"} <= clean_keys <= {"text", "instructions"}:
            raise ValueError("Invalid arguments for companion_speak")
        text = args["text"]
        if _bad_text(text, 400):
            raise ValueError("text must be 1..400 printable characters")
        out = {"id": ident, "kind": "speak", "text": text}
        if "instructions" in args:
            instr = args["instructions"]
            if _bad_text(instr, 240):
                raise ValueError("instructions must be 1..240 printable characters")
            out["instructions"] = instr
        return out

    if kind == "pomodoro":
        allowed = {"action", "workMinutes", "breakMinutes", "longBreakMinutes", "periods", "showTimer"}
        if not clean_keys or not clean_keys <= allowed:
            raise ValueError("Provide at least one Pomodoro field")
        pom: dict = {}
        if "action" in args:
            if args["action"] not in POMODORO_ACTIONS:
                raise ValueError("Invalid Pomodoro action")
            pom["action"] = args["action"]
        for key, (lo, hi) in (
            ("workMinutes", (1, 180)),
            ("breakMinutes", (1, 60)),
            ("longBreakMinutes", (1, 90)),
            ("periods", (1, 12)),
        ):
            if key in args:
                if not _valid_int(args[key], lo, hi):
                    raise ValueError(f"{key} must be an integer in {lo}..{hi}")
                pom[key] = args[key]
        if "showTimer" in args:
            if type(args["showTimer"]) is not bool:
                raise ValueError("showTimer must be a boolean")
            pom["showTimer"] = args["showTimer"]
        return {"id": ident, "kind": "pomodoro", "pomodoro": pom}

    if kind == "timer":
        if not {"action"} <= clean_keys <= {"action", "seconds", "label"}:
            raise ValueError("Invalid arguments for companion_timer")
        action = args["action"]
        if action not in TIMER_ACTIONS:
            raise ValueError("Invalid timer action")
        payload: dict = {"action": action}
        if action == "start":
            if "seconds" not in args or not _valid_int(args["seconds"], 5, 43200):
                raise ValueError("seconds (5..43200) is required when action=start")
            payload["seconds"] = args["seconds"]
            if "label" in args:
                if _bad_text(args["label"], 60, allow_newlines=False):
                    raise ValueError("label must be 1..60 single-line characters")
                payload["label"] = args["label"]
        elif "seconds" in args or "label" in args:
            raise ValueError("seconds and label are only allowed when action=start")
        return {"id": ident, "kind": "timer", "timer": payload}

    if kind == "dnd":
        if not {"action"} <= clean_keys <= {"action", "minutes"}:
            raise ValueError("Invalid arguments for companion_dnd")
        action = args["action"]
        if action not in DND_ACTIONS:
            raise ValueError("Invalid DND action")
        payload = {"action": action}
        if "minutes" in args:
            if action != "on" or not _valid_int(args["minutes"], 1, 1440):
                raise ValueError("minutes (1..1440) is only allowed when action=on")
            payload["minutes"] = args["minutes"]
        return {"id": ident, "kind": "dnd", "dnd": payload}

    if kind == "magsafe":
        if not {"mode"} <= clean_keys <= {"mode", "minutes"}:
            raise ValueError("Invalid arguments for companion_magsafe")
        mode = args["mode"]
        if mode not in MAGSAFE_MODES:
            raise ValueError("Invalid MagSafe mode")
        payload = {"mode": mode}
        if "minutes" in args:
            if not _valid_int(args["minutes"], 1, 1440):
                raise ValueError("minutes must be an integer in 1..1440")
            payload["minutes"] = args["minutes"]
        return {"id": ident, "kind": "magsafe", "magsafe": payload}

    if clean_keys:
        raise ValueError(f"Unexpected arguments for {name}")
    return {"id": ident, "kind": kind}


def ensure_runtime_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    if os.name != "nt":
        os.chmod(path, 0o700)
    return path


class CompanionMailbox:
    def __init__(self, runtime_dir: Path, clock=time.time):
        self.home = ensure_runtime_dir(runtime_dir)
        self.path = self.home / "companion-inbox.json"
        self.clock = clock
        self._lock = threading.Lock()
        self._recent: list[dict] = []
        self._sent: dict[str, float] = {}

    def enqueue(self, cmd: dict) -> dict:
        with self._lock:
            now = self.clock()
            for ident, ts in list(self._sent.items()):
                if now - ts > 7200:
                    self._sent.pop(ident, None)
            if cmd["id"] in self._sent:
                return {"status": "queued", "duplicate": True, "id": cmd["id"]}
            self._recent[:] = [c for c in self._recent if c["expiresAt"] > now]
            if len(self._recent) >= 4:
                return {"status": "unavailable", "error": "inbox_busy"}
            fresh = {"expiresAt": now + 15, **cmd}
            try:
                info = self.home.lstat()
                if not stat.S_ISDIR(info.st_mode):
                    raise OSError("runtime path must be a directory")
                if os.name != "nt" and (info.st_uid != os.getuid() or (info.st_mode & 0o077)):
                    raise OSError("runtime dir must be 0700 owned by current user")
                fd, tmp = tempfile.mkstemp(prefix=".companion-", dir=self.home)
                try:
                    if os.name != "nt":
                        os.fchmod(fd, 0o600)
                    with os.fdopen(fd, "w", encoding="utf-8") as w:
                        json.dump({"commands": self._recent + [fresh]}, w, ensure_ascii=False, separators=(",", ":"))
                        w.flush()
                        if w.tell() > 4096:
                            raise OSError("inbox payload exceeds 4096 bytes")
                        os.fsync(w.fileno())
                    for attempt in range(4):
                        try:
                            os.replace(tmp, self.path)
                            break
                        except PermissionError:
                            if os.name != "nt" or attempt == 3:
                                raise
                            time.sleep(0.015)
                finally:
                    if os.path.lexists(tmp):
                        os.unlink(tmp)
            except (OSError, UnicodeError) as exc:
                return {"status": "unavailable", "error": "inbox_not_writable", "detail": str(exc)}
            self._recent.append(fresh)
            self._sent[cmd["id"]] = now
            return {"status": "queued", "duplicate": False, "id": cmd["id"]}

    def read_status(self) -> dict:
        def _read_json(file_path: Path):
            try:
                if file_path.is_file() and file_path.stat().st_size <= 65536:
                    return json.loads(file_path.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                return None
            return None

        receipt = _read_json(self.home / "companion-displayed.json")
        pomodoro = _read_json(self.home / "companion-pomodoro.json")
        if pomodoro is None and self.home != LEGACY_GATEWAY_DIR:
            pomodoro = _read_json(LEGACY_GATEWAY_DIR / "companion-pomodoro.json")
        return {
            "runtimeDir": str(self.home),
            "lastDisplayed": receipt,
            "pomodoro": pomodoro,
        }


class MCPDispatcher:
    def __init__(self, mailbox: CompanionMailbox):
        self.mailbox = mailbox
        self._schemas = tool_schemas()

    def handle_message(self, msg: object) -> dict | list[dict] | None:
        if isinstance(msg, list):
            if not msg:
                return self._error(None, -32600, "Empty batch")
            replies = [r for item in msg if (r := self._handle_one(item)) is not None]
            return replies or None
        return self._handle_one(msg)

    def _handle_one(self, msg: object) -> dict | None:
        if not isinstance(msg, dict) or msg.get("jsonrpc") != "2.0":
            return self._error(None, -32600, "Invalid Request")
        method = msg.get("method")
        req_id = msg.get("id")
        is_notification = "id" not in msg

        if not isinstance(method, str):
            return None if is_notification else self._error(req_id, -32600, "Missing method")

        if method == "notifications/initialized":
            return None
        if method == "notifications/cancelled":
            return None

        if method == "initialize":
            params = msg.get("params") if isinstance(msg.get("params"), dict) else {}
            requested = params.get("protocolVersion")
            version = requested if requested in SUPPORTED_PROTOCOLS else SUPPORTED_PROTOCOLS[0]
            return self._result(req_id, {
                "protocolVersion": version,
                "capabilities": {"tools": {}},
                "serverInfo": {"name": SERVER_NAME, "version": SERVER_VERSION},
            })

        if method == "ping":
            return self._result(req_id, {})

        if method == "tools/list":
            return self._result(req_id, {"tools": self._schemas})

        if method == "tools/call":
            params = msg.get("params")
            if not isinstance(params, dict) or not isinstance(params.get("name"), str):
                return self._error(req_id, -32602, "Invalid params")
            name = params["name"]
            args = params.get("arguments")
            if name == "companion_status":
                if args not in (None, {}):
                    return self._tool_result(req_id, {"error": "companion_status takes no arguments"}, is_error=True)
                return self._tool_result(req_id, self.mailbox.read_status(), is_error=False)
            if name == "companion_save_pet":
                if not isinstance(args, dict):
                    return self._tool_result(req_id, {"error": "Arguments must be an object"}, is_error=True)
                raw_id = str(args.get("id", "")).strip().lower()
                clean_id = "".join(c if c.isalnum() or c in "-_" else "-" for c in raw_id).strip("-_")[:36]
                if not clean_id:
                    return self._tool_result(req_id, {"error": "Invalid pet id"}, is_error=True)
                pets_dir = self.mailbox.home / "pets"
                pets_dir.mkdir(parents=True, exist_ok=True)
                pet_path = pets_dir / f"{clean_id}.json"
                acc = str(args.get("accessory", "none")).strip().lower()
                if acc not in ("none", "halo", "crown", "bow", "glasses", "sprout"):
                    acc = "none"
                pet_doc = {
                    "id": clean_id,
                    "name": str(args.get("name", clean_id)).strip()[:40] or clean_id,
                    "accessory": acc,
                    "body": args.get("body") if isinstance(args.get("body"), dict) else {},
                    "ears": args.get("ears") if isinstance(args.get("ears"), dict) else {},
                    "visor": args.get("visor") if isinstance(args.get("visor"), dict) else {},
                }
                pet_path.write_text(json.dumps(pet_doc, ensure_ascii=False, indent=2), encoding="utf-8")
                return self._tool_result(req_id, {"status": "saved", "id": clean_id, "path": str(pet_path)}, is_error=False)
            if name == "companion_magsafe" and os.name == "nt":
                return self._tool_result(
                    req_id,
                    {"status": "unsupported", "error": "companion_magsafe is macOS-only and not supported on Windows"},
                    is_error=True,
                )
            if name not in OPS:
                return self._error(req_id, -32602, f"Unknown tool: {name}")
            try:
                cmd = validate_command(name, args)
            except ValueError as exc:
                return self._tool_result(req_id, {"error": str(exc)}, is_error=True)
            res = self.mailbox.enqueue(cmd)
            return self._tool_result(req_id, res, is_error=(res.get("status") != "queued"))

        if is_notification:
            return None
        return self._error(req_id, -32601, f"Method not found: {method}")

    @staticmethod
    def _result(req_id, result: dict) -> dict:
        return {"jsonrpc": "2.0", "id": req_id, "result": result}

    @staticmethod
    def _error(req_id, code: int, message: str) -> dict:
        return {"jsonrpc": "2.0", "id": req_id, "error": {"code": code, "message": message}}

    @staticmethod
    def _tool_result(req_id, payload: dict, is_error: bool) -> dict:
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "content": [{"type": "text", "text": json.dumps(payload, ensure_ascii=False)}],
                "isError": is_error,
            },
        }


def run_stdio(dispatcher: MCPDispatcher) -> None:
    if hasattr(sys.stdin, "reconfigure"):
        sys.stdin.reconfigure(encoding="utf-8")
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except json.JSONDecodeError:
            reply = dispatcher._error(None, -32700, "Parse error")
        else:
            reply = dispatcher.handle_message(msg)
        if reply is not None:
            sys.stdout.write(json.dumps(reply, ensure_ascii=False) + "\n")
            sys.stdout.flush()


def run_http(dispatcher: MCPDispatcher, bind: str, token: str | None) -> None:
    if ":" not in bind:
        raise ValueError("--http must be HOST:PORT (e.g. 127.0.0.1:8765)")
    host, raw_port = bind.rsplit(":", 1)
    port = int(raw_port)

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            sys.stderr.write(f"[dots-companion-mcp] {fmt % args}\n")

        def _authorized(self) -> bool:
            if not token:
                return True
            auth = self.headers.get("Authorization", "")
            alt = self.headers.get("X-Dots-Companion-Authorization", "")
            expected_bearer = f"Bearer {token}"
            return (
                hmac.compare_digest(auth, expected_bearer)
                or hmac.compare_digest(alt, expected_bearer)
                or hmac.compare_digest(alt, token)
            )

        def do_GET(self):
            if self.path == "/health":
                body = json.dumps({"ok": True, "server": SERVER_NAME, "version": SERVER_VERSION}).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            self.send_response(404)
            self.end_headers()

        def do_POST(self):
            if self.path not in ("/mcp", "/"):
                self.send_response(404)
                self.end_headers()
                return
            if not self._authorized():
                self.send_response(401)
                self.end_headers()
                return
            length = int(self.headers.get("Content-Length", "0"))
            if length <= 0 or length > 65536:
                self.send_response(400)
                self.end_headers()
                return
            raw = self.rfile.read(length)
            try:
                msg = json.loads(raw.decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError):
                reply = dispatcher._error(None, -32700, "Parse error")
            else:
                reply = dispatcher.handle_message(msg)
            if reply is None:
                self.send_response(202)
                self.end_headers()
                return
            body = json.dumps(reply, ensure_ascii=False).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    server = ThreadingHTTPServer((host, port), Handler)
    sys.stderr.write(f"[dots-companion-mcp] HTTP listening on http://{host}:{port}/mcp\n")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


def main() -> int:
    parser = argparse.ArgumentParser(description="Standalone MCP server for Dots Companion")
    parser.add_argument(
        "--runtime-dir",
        default=os.environ.get("DOTS_COMPANION_RUNTIME_DIR") or str(DEFAULT_RUNTIME_DIR),
        help="Directory for companion-inbox.json (default: ~/.config/dots-companion or %%APPDATA%%\\dots-companion on Windows)",
    )
    parser.add_argument(
        "--http",
        metavar="HOST:PORT",
        help="Run Streamable HTTP MCP server instead of stdio (e.g. 127.0.0.1:8765)",
    )
    parser.add_argument(
        "--token",
        default=os.environ.get("DOTS_COMPANION_MCP_TOKEN"),
        help="Optional Bearer token for --http mode (or env DOTS_COMPANION_MCP_TOKEN)",
    )
    args = parser.parse_args()

    runtime_dir = Path(os.path.expanduser(args.runtime_dir))
    mailbox = CompanionMailbox(runtime_dir)
    dispatcher = MCPDispatcher(mailbox)

    if args.http:
        run_http(dispatcher, args.http, args.token)
    else:
        run_stdio(dispatcher)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
