#!/usr/bin/env python3
"""
Dots Companion coding-agent notification hook.
Supports:
  - Claude Code hooks (reads JSON from stdin: Stop / Notification / PermissionRequest)
  - Codex CLI notify hook (reads JSON from argv[1])
  - Universal CLI usage:
      dots-agent-hook.sh --agent "Antigravity" --event done --message "Tests passed"
"""
import argparse
import json
import os
import select
import socket
import sys
import tempfile
import time
import uuid

RUNTIME_DIR = os.path.expanduser(
    os.environ.get("DOTS_COMPANION_RUNTIME_DIR", "~/.config/dots-companion")
)
INBOX_PATH = os.path.join(RUNTIME_DIR, "companion-inbox.json")
AI_CONFIG_PATH = os.path.join(RUNTIME_DIR, "ai-config.json")
DAEMON_SOCK = "/var/run/dots-companion.sock"


def load_ai_config():
    try:
        with open(AI_CONFIG_PATH, "r", encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


def pulse_magsafe(mode, seconds=4):
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.8)
        s.connect(DAEMON_SOCK)
        s.sendall(f"led {mode}\n".encode("utf-8"))
        s.recv(128)
        s.close()
        if seconds > 0 and mode != "system":
            pid = os.fork()
            if pid == 0:
                try:
                    os.setsid()
                    time.sleep(seconds)
                    s2 = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                    s2.settimeout(0.8)
                    s2.connect(DAEMON_SOCK)
                    s2.sendall(b"led system\n")
                    s2.close()
                except Exception:
                    pass
                os._exit(0)
    except Exception:
        pass


def write_inbox(commands):
    os.makedirs(RUNTIME_DIR, mode=0o700, exist_ok=True)
    payload = json.dumps({"commands": commands}, ensure_ascii=False, indent=2)
    fd, tmp_path = tempfile.mkstemp(prefix=".inbox-", suffix=".tmp", dir=RUNTIME_DIR)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(payload)
        os.chmod(tmp_path, 0o600)
        os.replace(tmp_path, INBOX_PATH)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass


def read_stdin_json():
    try:
        if sys.stdin.isatty():
            return None
        r, _, _ = select.select([sys.stdin], [], [], 0.05)
        if not r:
            return None
        raw = sys.stdin.read().strip()
        if not raw:
            return None
        return json.loads(raw)
    except Exception:
        return None


def main():
    parser = argparse.ArgumentParser(add_help=True)
    parser.add_argument("--agent", default="")
    parser.add_argument("--event", default="")
    parser.add_argument("--title", default="")
    parser.add_argument("--message", default="")
    parser.add_argument("--no-magsafe", action="store_true")
    parser.add_argument("positional", nargs="*")
    args = parser.parse_args()

    cfg = load_ai_config()
    if cfg.get("agentHooksEnabled") is False:
        return 0

    agent = args.agent.strip()
    event = args.event.strip().lower()
    message = args.message.strip()
    project = ""

    # 1. Codex CLI notify passes a single JSON string as positional arg
    if args.positional and not message:
        raw_arg = args.positional[0].strip()
        if raw_arg.startswith("{"):
            try:
                data = json.loads(raw_arg)
                agent = agent or "Codex"
                ev_type = str(data.get("type", "")).lower()
                if "complete" in ev_type or "done" in ev_type:
                    event = event or "done"
                elif "input" in ev_type or "ask" in ev_type:
                    event = event or "attention"
                elif "error" in ev_type or "fail" in ev_type:
                    event = event or "error"
                cwd = str(data.get("cwd", "") or "")
                project = os.path.basename(cwd.rstrip("/")) if cwd else ""
                last_msg = str(
                    data.get("last-assistant-message")
                    or data.get("message")
                    or ""
                ).strip()
                if last_msg:
                    message = last_msg
            except Exception:
                message = raw_arg
        else:
            message = " ".join(args.positional)

    # 2. Claude Code passes JSON via stdin
    if not message and not event:
        stdin_data = read_stdin_json()
        if isinstance(stdin_data, dict):
            agent = agent or "Claude Code"
            hook_ev = str(stdin_data.get("hook_event_name", "")).lower()
            cwd = str(stdin_data.get("cwd", "") or "")
            project = os.path.basename(cwd.rstrip("/")) if cwd else ""
            if hook_ev == "stop":
                event = "done"
                message = str(
                    stdin_data.get("last_assistant_message")
                    or stdin_data.get("message")
                    or "Задача завершена"
                ).strip()
            elif hook_ev in ("notification", "permissionrequest"):
                event = "attention"
                message = str(
                    stdin_data.get("message")
                    or stdin_data.get("title")
                    or "Ждёт твоего ответа"
                ).strip()
            else:
                event = "done"
                message = str(stdin_data.get("message") or hook_ev or "Готово").strip()

    agent = agent or "Agent"
    event = event or "done"
    title_prefix = args.title.strip() or (f"{agent} · {project}" if project else agent)

    if not message:
        if event == "attention":
            message = "Ждёт твоего ответа"
        elif event == "error":
            message = "Остановился с ошибкой"
        else:
            message = "Задача выполнена"

    # Keep card concise and crisp
    clean_msg = " ".join(message.split())
    if len(clean_msg) > 220:
        clean_msg = clean_msg[:217] + "…"
    card_text = f"{title_prefix}\n{clean_msg}"

    now = time.time()
    if event == "error":
        style = "important"
        effect = "hop"
        led_mode = "blink-fast"
    elif event == "attention":
        style = "reminder"
        effect = "wink"
        led_mode = "blink-slow"
    else:
        style = "result"
        effect = "confetti"
        led_mode = "green"

    commands = [
        {
            "id": str(uuid.uuid4()),
            "kind": effect,
            "expiresAt": now + 12,
        },
        {
            "id": str(uuid.uuid4()),
            "kind": "card",
            "text": card_text,
            "style": style,
            "expiresAt": now + 45,
        },
    ]
    write_inbox(commands)

    if not args.no_magsafe and cfg.get("agentHooksMagSafe", True):
        pulse_magsafe(led_mode, seconds=4)

    return 0


if __name__ == "__main__":
    sys.exit(main())
