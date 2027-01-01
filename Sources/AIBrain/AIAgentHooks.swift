import Foundation

@MainActor
final class AIAgentHooksManager: ObservableObject {
    static let shared = AIAgentHooksManager()

    @Published private(set) var hookScriptInstalled: Bool = false
    @Published private(set) var claudeInstalled: Bool = false
    @Published private(set) var codexInstalled: Bool = false
    @Published private(set) var codexHasForeignNotify: Bool = false
    @Published var lastActionMessage: String = ""
    @Published var lastActionIsError: Bool = false

    static var hooksDir: URL {
        CompanionRuntime.primaryDir.appendingPathComponent("hooks")
    }

    static var hookScriptURL: URL {
        hooksDir.appendingPathComponent("dots-agent-hook.sh")
    }

    static var codexChainScriptURL: URL {
        hooksDir.appendingPathComponent("dots-codex-notify-chain.sh")
    }

    static var codexPrevNotifyBackupURL: URL {
        hooksDir.appendingPathComponent("codex-prev-notify.txt")
    }

    static var claudeSettingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/settings.json")
    }

    static var codexConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/config.toml")
    }

    private init() {
        refreshStatus()
    }

    func refreshStatus() {
        hookScriptInstalled = FileManager.default.isExecutableFile(atPath: Self.hookScriptURL.path)
        claudeInstalled = checkClaudeHookInstalled()
        let codex = checkCodexHookStatus()
        codexInstalled = codex.installed
        codexHasForeignNotify = codex.foreign
    }

    @discardableResult
    func ensureHookScriptInstalled() -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: Self.hooksDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let scriptText = Self.resolveScriptSource()
            try scriptText.write(to: Self.hookScriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Self.hookScriptURL.path)
            hookScriptInstalled = true
            return true
        } catch {
            lastActionMessage = error.localizedDescription
            lastActionIsError = true
            return false
        }
    }

    // MARK: - Claude Code (~/.claude/settings.json)

    func installClaudeHooks() {
        guard ensureHookScriptInstalled() else { return }
        let url = Self.claudeSettingsURL
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var root: [String: Any] = [:]
            if let data = try? Data(contentsOf: url),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                root = obj
                try? data.write(to: url.appendingPathExtension("dots-backup"), options: .atomic)
            }
            var hooks = root["hooks"] as? [String: Any] ?? [:]
            let cmd = Self.hookScriptURL.path

            for eventName in ["Stop", "Notification"] {
                var entries = hooks[eventName] as? [[String: Any]] ?? []
                entries.removeAll { Self.claudeEntryContainsDotsHook($0) }
                entries.append([
                    "matcher": "",
                    "hooks": [
                        [
                            "type": "command",
                            "command": cmd
                        ]
                    ]
                ])
                hooks[eventName] = entries
            }
            root["hooks"] = hooks
            let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try out.write(to: url, options: .atomic)
            lastActionIsError = false
            lastActionMessage = LT("Хуки Claude Code (Stop + Notification) установлены.")
            refreshStatus()
        } catch {
            lastActionIsError = true
            lastActionMessage = error.localizedDescription
        }
    }

    func uninstallClaudeHooks() {
        let url = Self.claudeSettingsURL
        guard let data = try? Data(contentsOf: url),
              var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var hooks = root["hooks"] as? [String: Any] else {
            refreshStatus()
            return
        }
        for eventName in ["Stop", "Notification", "PermissionRequest"] {
            if var entries = hooks[eventName] as? [[String: Any]] {
                entries.removeAll { Self.claudeEntryContainsDotsHook($0) }
                if entries.isEmpty {
                    hooks.removeValue(forKey: eventName)
                } else {
                    hooks[eventName] = entries
                }
            }
        }
        if hooks.isEmpty {
            root.removeValue(forKey: "hooks")
        } else {
            root["hooks"] = hooks
        }
        do {
            let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try out.write(to: url, options: .atomic)
            lastActionIsError = false
            lastActionMessage = LT("Хуки Claude Code удалены.")
            refreshStatus()
        } catch {
            lastActionIsError = true
            lastActionMessage = error.localizedDescription
        }
    }

    // MARK: - Codex CLI (~/.codex/config.toml)

    func installCodexHook() {
        guard ensureHookScriptInstalled() else { return }
        let url = Self.codexConfigURL
        let fm = FileManager.default
        let directLine = "notify = [\"\(Self.hookScriptURL.path)\"]"

        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            if existing.contains("dots-agent-hook.sh") || existing.contains("dots-codex-notify-chain.sh") {
                lastActionIsError = false
                lastActionMessage = LT("Хук Codex CLI уже установлен.")
                refreshStatus()
                return
            }
            let lines = existing.components(separatedBy: "\n")
            if let existingIdx = lines.firstIndex(where: {
                let t = $0.trimmingCharacters(in: .whitespaces)
                return t.hasPrefix("notify ") || t.hasPrefix("notify=")
            }) {
                // Chain existing notify command safely so e.g. Codex Computer Use keeps working alongside Pixie
                let originalLine = lines[existingIdx]
                try? existing.write(to: url.appendingPathExtension("dots-backup"), atomically: true, encoding: .utf8)
                try originalLine.write(to: Self.codexPrevNotifyBackupURL, atomically: true, encoding: .utf8)
                let chainScript = Self.buildCodexChainScript(originalNotifyLine: originalLine)
                try chainScript.write(to: Self.codexChainScriptURL, atomically: true, encoding: .utf8)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Self.codexChainScriptURL.path)

                var updated = lines
                updated[existingIdx] = "notify = [\"\(Self.codexChainScriptURL.path)\"]"
                try (updated.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
                lastActionIsError = false
                lastActionMessage = LT("Хук Codex CLI установлен цепочкой (прежний notify сохранён и работает).")
                refreshStatus()
                return
            }
            if !existing.isEmpty {
                try? existing.write(to: url.appendingPathExtension("dots-backup"), atomically: true, encoding: .utf8)
            }
            var updatedLines: [String] = []
            var inserted = false
            for line in lines {
                let t = line.trimmingCharacters(in: .whitespaces)
                if !inserted && t.hasPrefix("[") {
                    updatedLines.append(directLine)
                    updatedLines.append("")
                    inserted = true
                }
                updatedLines.append(line)
            }
            if !inserted {
                if !existing.isEmpty && !existing.hasSuffix("\n") {
                    updatedLines.append("")
                }
                updatedLines.append(directLine)
            }
            let out = updatedLines.joined(separator: "\n") + "\n"
            try out.write(to: url, atomically: true, encoding: .utf8)
            lastActionIsError = false
            lastActionMessage = LT("Хук Codex CLI установлен в ~/.codex/config.toml.")
            refreshStatus()
        } catch {
            lastActionIsError = true
            lastActionMessage = error.localizedDescription
        }
    }

    func uninstallCodexHook() {
        let url = Self.codexConfigURL
        guard let existing = try? String(contentsOf: url, encoding: .utf8) else {
            refreshStatus()
            return
        }
        let prevLine = (try? String(contentsOf: Self.codexPrevNotifyBackupURL, encoding: .utf8))?
            .trimmingCharacters(in: .newlines)
        var outLines: [String] = []
        for line in existing.components(separatedBy: "\n") {
            if line.contains("dots-codex-notify-chain.sh") {
                if let prevLine, !prevLine.isEmpty {
                    outLines.append(prevLine)
                }
            } else if line.contains("dots-agent-hook.sh") {
                continue
            } else {
                outLines.append(line)
            }
        }
        do {
            try outLines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(at: Self.codexChainScriptURL)
            try? FileManager.default.removeItem(at: Self.codexPrevNotifyBackupURL)
            lastActionIsError = false
            lastActionMessage = LT("Хук Codex CLI удалён.")
            refreshStatus()
        } catch {
            lastActionIsError = true
            lastActionMessage = error.localizedDescription
        }
    }

    private static func buildCodexChainScript(originalNotifyLine: String) -> String {
        let escapedLine = originalNotifyLine.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return """
#!/usr/bin/env python3
import ast, subprocess, sys

ORIG_LINE = "\(escapedLine)"
DOTS_HOOK = "\(Self.hookScriptURL.path)"

def parse_orig():
    eq = ORIG_LINE.find("=")
    if eq < 0:
        return []
    rhs = ORIG_LINE[eq + 1:].strip()
    try:
        val = ast.literal_eval(rhs)
        if isinstance(val, list):
            return [str(x) for x in val]
    except Exception:
        pass
    return []

args = sys.argv[1:]
orig_cmd = parse_orig()
if orig_cmd:
    try:
        subprocess.Popen(orig_cmd + args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass
try:
    subprocess.run([DOTS_HOOK] + args, check=False)
except Exception:
    pass
"""
    }

    // MARK: - Test & Snippets

    func sendTestHook() {
        guard ensureHookScriptInstalled() else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = [
            "python3",
            Self.hookScriptURL.path,
            "--agent", "Coding Agent",
            "--event", "done",
            "--message", LT("Сборка и тесты прошли успешно — можно смотреть результат!")
        ]
        do {
            try proc.run()
            lastActionIsError = false
            lastActionMessage = LT("Тестовое событие отправлено Пикси!")
        } catch {
            lastActionIsError = true
            lastActionMessage = error.localizedDescription
        }
    }

    var universalCLISnippet: String {
        "\"\(Self.hookScriptURL.path)\" --agent \"Antigravity\" --event done --message \"Задача готова\""
    }

    var codexNotifySnippet: String {
        "notify = [\"\(Self.hookScriptURL.path)\"]"
    }

    // MARK: - Helpers

    private func checkClaudeHookInstalled() -> Bool {
        guard let data = try? Data(contentsOf: Self.claudeSettingsURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else {
            return false
        }
        for key in ["Stop", "Notification"] {
            if let entries = hooks[key] as? [[String: Any]],
               entries.contains(where: { Self.claudeEntryContainsDotsHook($0) }) {
                return true
            }
        }
        return false
    }

    private static func claudeEntryContainsDotsHook(_ entry: [String: Any]) -> Bool {
        if let list = entry["hooks"] as? [[String: Any]] {
            return list.contains { ($0["command"] as? String)?.contains("dots-agent-hook.sh") == true }
        }
        return false
    }

    private func checkCodexHookStatus() -> (installed: Bool, foreign: Bool) {
        guard let text = try? String(contentsOf: Self.codexConfigURL, encoding: .utf8) else {
            return (false, false)
        }
        if text.contains("dots-agent-hook.sh") || text.contains("dots-codex-notify-chain.sh") {
            return (true, false)
        }
        let hasOther = text.components(separatedBy: "\n").contains { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("notify ") || t.hasPrefix("notify=")
        }
        return (false, hasOther)
    }

    private static func resolveScriptSource() -> String {
        // Prefer bundled helper if present, else repo scripts/, else embedded fallback
        let bundleHelper = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/dots-agent-hook.sh")
        if let s = try? String(contentsOf: bundleHelper, encoding: .utf8), !s.isEmpty {
            return s
        }
        let repoScript = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("scripts/dots-agent-hook.sh")
        if let s = try? String(contentsOf: repoScript, encoding: .utf8), !s.isEmpty {
            return s
        }
        return embeddedHookScript
    }

    private static let embeddedHookScript = """
#!/usr/bin/env python3
import argparse, json, os, select, socket, sys, tempfile, time, uuid

RUNTIME_DIR = os.path.expanduser(os.environ.get("DOTS_COMPANION_RUNTIME_DIR", "~/.config/dots-companion"))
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
        s.sendall(f"led {mode}\\n".encode("utf-8"))
        s.recv(128)
        s.close()
        if seconds > 0 and mode != "system":
            if os.fork() == 0:
                try:
                    os.setsid()
                    time.sleep(seconds)
                    s2 = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                    s2.settimeout(0.8)
                    s2.connect(DAEMON_SOCK)
                    s2.sendall(b"led system\\n")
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
        try: os.unlink(tmp_path)
        except OSError: pass

def read_stdin_json():
    try:
        if sys.stdin.isatty(): return None
        r, _, _ = select.select([sys.stdin], [], [], 0.05)
        if not r: return None
        raw = sys.stdin.read().strip()
        return json.loads(raw) if raw else None
    except Exception:
        return None

def main():
    p = argparse.ArgumentParser()
    p.add_argument("--agent", default="")
    p.add_argument("--event", default="")
    p.add_argument("--title", default="")
    p.add_argument("--message", default="")
    p.add_argument("--no-magsafe", action="store_true")
    p.add_argument("positional", nargs="*")
    a = p.parse_args()
    cfg = load_ai_config()
    if cfg.get("agentHooksEnabled") is False: return 0
    agent, event, msg, proj = a.agent.strip(), a.event.strip().lower(), a.message.strip(), ""
    if a.positional and not msg:
        raw = a.positional[0].strip()
        if raw.startswith("{"):
            try:
                d = json.loads(raw)
                agent = agent or "Codex"
                ev = str(d.get("type", "")).lower()
                event = event or ("done" if "complete" in ev else "attention" if "input" in ev else "done")
                cwd = str(d.get("cwd", "") or "")
                proj = os.path.basename(cwd.rstrip("/")) if cwd else ""
                msg = str(d.get("last-assistant-message") or d.get("message") or "").strip()
            except Exception:
                msg = raw
        else:
            msg = " ".join(a.positional)
    if not msg and not event:
        sd = read_stdin_json()
        if isinstance(sd, dict):
            agent = agent or "Claude Code"
            he = str(sd.get("hook_event_name", "")).lower()
            cwd = str(sd.get("cwd", "") or "")
            proj = os.path.basename(cwd.rstrip("/")) if cwd else ""
            event = "done" if he == "stop" else "attention" if he in ("notification", "permissionrequest") else "done"
            msg = str(sd.get("last_assistant_message") or sd.get("message") or ("Задача завершена" if event == "done" else "Ждёт твоего ответа")).strip()
    agent = agent or "Agent"
    event = event or "done"
    prefix = a.title.strip() or (f"{agent} · {proj}" if proj else agent)
    clean = " ".join((msg or "Готово").split())
    if len(clean) > 220: clean = clean[:217] + "…"
    now = time.time()
    style, eff, led = ("important", "hop", "blink-fast") if event == "error" else ("reminder", "wink", "blink-slow") if event == "attention" else ("result", "confetti", "green")
    write_inbox([{"id": str(uuid.uuid4()), "kind": eff, "expiresAt": now + 12}, {"id": str(uuid.uuid4()), "kind": "card", "text": f"{prefix}\\n{clean}", "style": style, "expiresAt": now + 45}])
    if not a.no_magsafe and cfg.get("agentHooksMagSafe", True):
        pulse_magsafe(led, seconds=4)
    return 0

if __name__ == "__main__":
    sys.exit(main())
"""
}
