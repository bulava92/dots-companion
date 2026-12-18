import AppKit
import CoreGraphics
import Foundation

/// Full Computer Access tools for Pixie on macOS.
/// Only exposed when `AIConfigStore.shared.config.computerAccessMode.isFullAccess == true`.
final class LocalPowerTools: Sendable {
    static let shared = LocalPowerTools()
    private init() {}

    static let toolNames: Set<String> = [
        "mac_shell",
        "mac_fs_read",
        "mac_fs_write",
        "mac_applescript",
        "mac_open",
        "mac_screen_info"
    ]

    static func toolDefinitions() -> [AIToolDefinition] {
        [
            AIToolDefinition(
                name: "mac_shell",
                description: "Run a zsh command on this Mac (/bin/zsh -lc). Supports cwd and timeout_seconds (1..120, default 30). Output is truncated to 24 KB.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "command": ["type": "string", "description": "Shell command to execute in /bin/zsh -lc"],
                        "cwd": ["type": "string", "description": "Optional working directory (supports ~, default home)"],
                        "timeout_seconds": ["type": "integer", "description": "Optional timeout in seconds (1..120, default 30)"]
                    ],
                    "required": ["command"]
                ]
            ),
            AIToolDefinition(
                name: "mac_fs_read",
                description: "Read any text file on this Mac without folder restrictions (supports ~). Optionally slice by 1-based start_line/end_line.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "File path (absolute or starting with ~)"],
                        "start_line": ["type": "integer", "description": "Optional 1-based start line"],
                        "end_line": ["type": "integer", "description": "Optional 1-based end line (inclusive)"]
                    ],
                    "required": ["path"]
                ]
            ),
            AIToolDefinition(
                name: "mac_fs_write",
                description: "Create, overwrite, or append to any text file on this Mac (creates parent directories if needed).",
                parameters: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "File path (absolute or starting with ~)"],
                        "content": ["type": "string", "description": "Text content to write"],
                        "append": ["type": "boolean", "description": "If true, append instead of overwriting (default false)"]
                    ],
                    "required": ["path", "content"]
                ]
            ),
            AIToolDefinition(
                name: "mac_applescript",
                description: "Execute AppleScript via /usr/bin/osascript to control macOS apps, windows, browser tabs, volume, Finder, etc.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "script": ["type": "string", "description": "AppleScript source code"],
                        "timeout_seconds": ["type": "integer", "description": "Optional timeout in seconds (1..60, default 20)"]
                    ],
                    "required": ["script"]
                ]
            ),
            AIToolDefinition(
                name: "mac_open",
                description: "Open any macOS application, file, folder, or URL via /usr/bin/open.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "target": ["type": "string", "description": "File path, URL, or application name"],
                        "app": ["type": "string", "description": "Optional application name to open the target with (-a)"]
                    ],
                    "required": ["target"]
                ]
            ),
            AIToolDefinition(
                name: "mac_screen_info",
                description: "Inspect frontmost app, visible window titles, optional clipboard text, and optionally save a screenshot to capture_path.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "include_clipboard": ["type": "boolean", "description": "Include clipboard text preview (default true)"],
                        "capture_path": ["type": "string", "description": "Optional PNG path to save a screenshot via screencapture -x"]
                    ]
                ]
            )
        ]
    }

    static var systemPromptFragment: String {
        """
        FULL COMPUTER ACCESS IS ENABLED. You have direct macOS power tools:
        - mac_shell: run any zsh command (files, git, scripts, processes, network, brew, python/node, system tools)
        - mac_fs_read / mac_fs_write: read and edit any file on disk without folder limits
        - mac_applescript: control any macOS application, windows, browsers, volume, Finder
        - mac_open: launch apps, open files or URLs
        - mac_screen_info: inspect active app, open windows, clipboard, or capture screenshot
        Use these tools directly to complete multi-step tasks on the user's Mac instead of saying you lack access.
        If a tool returns denied_by_user=true, respect the user's refusal immediately and do not try to work around it.
        """
    }

    // MARK: - Execution Dispatch

    func executeTool(
        _ call: AIToolCallRequest,
        mode: AIComputerAccessMode
    ) async -> (output: String, summary: String)? {
        guard Self.toolNames.contains(call.name) else { return nil }
        guard mode.isFullAccess else {
            return (
                encodeJSON(["ok": false, "error": "Full computer access is disabled in Settings → AI Brain."]),
                L("Доступ к Mac отключён", "Mac access disabled")
            )
        }

        if mode == .confirmDangerous, let danger = dangerAssessment(for: call) {
            let approved = await requestUserApproval(
                toolName: call.name,
                reason: danger.reason,
                preview: danger.preview
            )
            if !approved {
                return (
                    encodeJSON([
                        "ok": false,
                        "denied_by_user": true,
                        "error": "User denied sensitive action: \(danger.reason)"
                    ]),
                    L("Отклонено пользователем: \(call.name)", "Denied by user: \(call.name)")
                )
            }
        }

        switch call.name {
        case "mac_shell":
            return await executeShell(call.arguments)
        case "mac_fs_read":
            return await executeFileRead(call.arguments)
        case "mac_fs_write":
            return await executeFileWrite(call.arguments)
        case "mac_applescript":
            return await executeAppleScript(call.arguments)
        case "mac_open":
            return await executeOpen(call.arguments)
        case "mac_screen_info":
            return await executeScreenInfo(call.arguments)
        default:
            return nil
        }
    }

    // MARK: - Sensitive Action Detection & Confirmation

    private struct DangerAssessment {
        let reason: String
        let preview: String
    }

    private func dangerAssessment(for call: AIToolCallRequest) -> DangerAssessment? {
        let args = call.arguments
        switch call.name {
        case "mac_shell":
            let cmd = (args["command"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = cmd.lowercased()
            let rules: [(pattern: String, ru: String, en: String)] = [
                (#"\b(sudo|su|doas)\b"#, "Повышение привилегий (sudo/su)", "Privilege escalation (sudo/su)"),
                (#"\brm\s+[^\n]*(-[a-z]*[rf]|--recursive|--force)"#, "Рекурсивное или принудительное удаление (rm)", "Recursive or forced deletion (rm)"),
                (#"\b(rm|rmdir|unlink|srm)\b"#, "Удаление файлов", "File deletion"),
                (#"\b(diskutil|dd|mkfs|fdisk|shutdown|reboot|halt|csrutil|spctl|launchctl|dscl)\b"#, "Системная / административная команда", "System / administrative command"),
                (#"\b(killall|pkill)\b|\bkill\s+-9\b"#, "Принудительное завершение процессов", "Force-terminating processes"),
                (#"\b(chmod|chown|xattr)\b"#, "Изменение прав доступа файлов", "Changing file permissions"),
                (#"\bdefaults\s+(write|delete)\b"#, "Изменение системных настроек (defaults)", "Modifying system preferences (defaults)"),
                (#"\|\s*(sh|zsh|bash)\b|\beval\b"#, "Выполнение скачанного или динамического скрипта", "Executing piped or dynamic script"),
                (#"\bgit\s+(push|reset\s+--hard|clean\s+-[a-z]*f|checkout\s+--)\b"#, "Потенциально необратимая операция Git", "Potentially destructive Git operation"),
                (#"(>>?|\btee\b)\s*[^\n]*(/etc/|/system/|/library/|/usr/|/var/|/applications/|~/.ssh|~/.aws|~/.gnupg|\.env\b)"#, "Запись в системный или чувствительный путь", "Writing to a system or sensitive path"),
                (#"(/etc/|/system/|/library/|~/.ssh|~/.aws|~/.gnupg|keychain)"#, "Обращение к системным или секретным файлам", "Accessing system or credential files")
            ]
            for rule in rules {
                if lower.range(of: rule.pattern, options: .regularExpression) != nil {
                    return DangerAssessment(reason: L(rule.ru, rule.en), preview: clipPreview(cmd))
                }
            }
            return nil

        case "mac_fs_write":
            let rawPath = (args["path"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let expanded = expandPath(rawPath)
            let append = (args["append"] as? Bool) ?? false
            if isSensitiveOrSystemPath(expanded) {
                return DangerAssessment(
                    reason: L("Запись в системный или чувствительный файл", "Writing to a system or sensitive file"),
                    preview: expanded
                )
            }
            if !append && FileManager.default.fileExists(atPath: expanded) {
                if let attrs = try? FileManager.default.attributesOfItem(atPath: expanded),
                   let size = attrs[.size] as? NSNumber, size.intValue > 0 {
                    return DangerAssessment(
                        reason: L("Перезапись существующего файла", "Overwriting an existing file"),
                        preview: expanded
                    )
                }
            }
            return nil

        case "mac_fs_read":
            let rawPath = (args["path"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let expanded = expandPath(rawPath)
            let lower = expanded.lowercased()
            if lower.contains("/.ssh/") || lower.contains("/.aws/") || lower.contains("/.gnupg/")
                || lower.hasSuffix("/.env") || lower.contains("keychain") {
                return DangerAssessment(
                    reason: L("Чтение файла с ключами или секретами", "Reading a credentials or secrets file"),
                    preview: expanded
                )
            }
            return nil

        case "mac_applescript":
            let script = (args["script"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = script.lowercased()
            let triggers = ["do shell script", "delete ", "empty trash", "shut down", "restart", "quit", "keystroke"]
            if triggers.contains(where: { lower.contains($0) }) {
                return DangerAssessment(
                    reason: L("AppleScript с управляющим или деструктивным действием", "AppleScript with control or destructive action"),
                    preview: clipPreview(script)
                )
            }
            return nil

        default:
            return nil
        }
    }

    private func isSensitiveOrSystemPath(_ path: String) -> Bool {
        let lower = path.lowercased()
        let systemPrefixes = ["/system/", "/library/", "/etc/", "/usr/", "/var/", "/bin/", "/sbin/", "/applications/"]
        if systemPrefixes.contains(where: { lower.hasPrefix($0) }) { return true }
        let sensitiveTokens = ["/.ssh/", "/.aws/", "/.gnupg/", "/.zshrc", "/.bashrc", "/.bash_profile", "/.zprofile", "/.env", "keychain"]
        return sensitiveTokens.contains(where: { lower.contains($0) })
    }

    private func clipPreview(_ text: String, maxLen: Int = 360) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= maxLen { return trimmed }
        return String(trimmed.prefix(maxLen)) + "…"
    }

    @MainActor
    private func requestUserApproval(toolName: String, reason: String, preview: String) async -> Bool {
        await withCheckedContinuation { cont in
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L("Пикси запрашивает опасное действие", "Pixie requests a sensitive action")
                alert.informativeText = L(
                    "Инструмент: \(toolName)\nПричина: \(reason)\n\nРазрешить выполнение?",
                    "Tool: \(toolName)\nReason: \(reason)\n\nAllow execution?"
                )

                let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: 84))
                scroll.hasVerticalScroller = true
                scroll.borderType = .bezelBorder
                let tv = NSTextView(frame: scroll.bounds)
                tv.isEditable = false
                tv.isSelectable = true
                tv.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
                tv.string = preview
                tv.backgroundColor = NSColor.textBackgroundColor
                scroll.documentView = tv
                alert.accessoryView = scroll

                alert.addButton(withTitle: L("Разрешить", "Allow"))
                alert.addButton(withTitle: L("Отмена", "Deny"))
                alert.window.level = .floating
                let response = alert.runModal()
                cont.resume(returning: response == .alertFirstButtonReturn)
            }
        }
    }

    // MARK: - Tool Implementations

    private func executeShell(_ args: [String: Any]) async -> (output: String, summary: String) {
        let command = (args["command"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else {
            return (encodeJSON(["ok": false, "error": "Empty command"]), "mac_shell error")
        }
        let cwd = (args["cwd"] as? String).map(expandPath)
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        let timeout = Double(max(1, min(120, (args["timeout_seconds"] as? Int) ?? 30)))

        let res = await runSubprocess(
            executable: "/bin/zsh",
            arguments: ["-lc", command],
            cwd: cwd,
            timeoutSeconds: timeout
        )
        let (outClipped, outTrunc) = clipOutput(res.stdout, maxBytes: 24 * 1024)
        let (errClipped, errTrunc) = clipOutput(res.stderr, maxBytes: 8 * 1024)
        let payload: [String: Any] = [
            "ok": res.exitCode == 0 && !res.timedOut,
            "exit_code": Int(res.exitCode),
            "timed_out": res.timedOut,
            "stdout": outClipped,
            "stderr": errClipped,
            "truncated": outTrunc || errTrunc
        ]
        let shortCmd = clipPreview(command.replacingOccurrences(of: "\n", with: " "), maxLen: 42)
        return (encodeJSON(payload), "zsh: \(shortCmd)")
    }

    private func executeFileRead(_ args: [String: Any]) async -> (output: String, summary: String) {
        let rawPath = (args["path"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPath.isEmpty else {
            return (encodeJSON(["ok": false, "error": "Missing path"]), "mac_fs_read error")
        }
        let path = expandPath(rawPath)
        let startLine = args["start_line"] as? Int
        let endLine = args["end_line"] as? Int

        let result: [String: Any] = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let url = URL(fileURLWithPath: path)
                guard FileManager.default.fileExists(atPath: path) else {
                    cont.resume(returning: ["ok": false, "error": "File not found: \(path)"])
                    return
                }
                do {
                    let data = try Data(contentsOf: url)
                    guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                        cont.resume(returning: ["ok": false, "error": "File is binary or unsupported encoding", "bytes": data.count])
                        return
                    }
                    let lines = text.components(separatedBy: .newlines)
                    let totalLines = lines.count
                    let content: String
                    if let s = startLine {
                        let lo = max(1, s) - 1
                        let hi = min(totalLines, max(lo + 1, endLine ?? totalLines))
                        content = lo < hi ? lines[lo..<hi].joined(separator: "\n") : ""
                    } else {
                        content = text
                    }
                    let (clipped, truncated) = self.clipOutput(content, maxBytes: 24 * 1024)
                    cont.resume(returning: [
                        "ok": true,
                        "path": path,
                        "total_lines": totalLines,
                        "truncated": truncated,
                        "content": clipped
                    ])
                } catch {
                    cont.resume(returning: ["ok": false, "error": error.localizedDescription])
                }
            }
        }
        let name = URL(fileURLWithPath: path).lastPathComponent
        return (encodeJSON(result), L("Прочитала \(name)", "Read \(name)"))
    }

    private func executeFileWrite(_ args: [String: Any]) async -> (output: String, summary: String) {
        let rawPath = (args["path"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPath.isEmpty else {
            return (encodeJSON(["ok": false, "error": "Missing path"]), "mac_fs_write error")
        }
        let content = args["content"] as? String ?? ""
        let append = (args["append"] as? Bool) ?? false
        let path = expandPath(rawPath)

        let result: [String: Any] = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let url = URL(fileURLWithPath: path)
                do {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let data = Data(content.utf8)
                    if append && FileManager.default.fileExists(atPath: path) {
                        let handle = try FileHandle(forWritingTo: url)
                        defer { try? handle.close() }
                        try handle.seekToEnd()
                        try handle.write(contentsOf: data)
                    } else {
                        try data.write(to: url, options: .atomic)
                    }
                    cont.resume(returning: [
                        "ok": true,
                        "path": path,
                        "bytes_written": data.count,
                        "append": append
                    ])
                } catch {
                    cont.resume(returning: ["ok": false, "error": error.localizedDescription])
                }
            }
        }
        let name = URL(fileURLWithPath: path).lastPathComponent
        return (encodeJSON(result), L("Записала \(name)", "Wrote \(name)"))
    }

    private func executeAppleScript(_ args: [String: Any]) async -> (output: String, summary: String) {
        let script = (args["script"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !script.isEmpty else {
            return (encodeJSON(["ok": false, "error": "Empty AppleScript"]), "mac_applescript error")
        }
        let timeout = Double(max(1, min(60, (args["timeout_seconds"] as? Int) ?? 20)))
        let res = await runSubprocess(
            executable: "/usr/bin/osascript",
            arguments: ["-e", script],
            cwd: FileManager.default.homeDirectoryForCurrentUser.path,
            timeoutSeconds: timeout
        )
        let (outClipped, _) = clipOutput(res.stdout, maxBytes: 16 * 1024)
        let (errClipped, _) = clipOutput(res.stderr, maxBytes: 8 * 1024)
        return (
            encodeJSON([
                "ok": res.exitCode == 0 && !res.timedOut,
                "exit_code": Int(res.exitCode),
                "timed_out": res.timedOut,
                "stdout": outClipped,
                "stderr": errClipped
            ]),
            "AppleScript"
        )
    }

    private func executeOpen(_ args: [String: Any]) async -> (output: String, summary: String) {
        let rawTarget = (args["target"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawTarget.isEmpty else {
            return (encodeJSON(["ok": false, "error": "Missing target"]), "mac_open error")
        }
        let appName = (args["app"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var openArgs: [String] = []
        if let appName, !appName.isEmpty {
            openArgs.append(contentsOf: ["-a", appName])
        }
        if rawTarget.contains("://") {
            openArgs.append(rawTarget)
        } else {
            let expanded = expandPath(rawTarget)
            if FileManager.default.fileExists(atPath: expanded) {
                openArgs.append(expanded)
            } else if appName == nil || appName!.isEmpty {
                openArgs.append(contentsOf: ["-a", rawTarget])
            } else {
                openArgs.append(expanded)
            }
        }
        let res = await runSubprocess(
            executable: "/usr/bin/open",
            arguments: openArgs,
            cwd: FileManager.default.homeDirectoryForCurrentUser.path,
            timeoutSeconds: 15
        )
        return (
            encodeJSON([
                "ok": res.exitCode == 0 && !res.timedOut,
                "exit_code": Int(res.exitCode),
                "stderr": res.stderr
            ]),
            L("Открыла \(rawTarget)", "Opened \(rawTarget)")
        )
    }

    private func executeScreenInfo(_ args: [String: Any]) async -> (output: String, summary: String) {
        let includeClipboard = (args["include_clipboard"] as? Bool) ?? true
        let capturePath = (args["capture_path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let info: [String: Any] = await MainActor.run {
            var dict: [String: Any] = ["ok": true]
            if let front = NSWorkspace.shared.frontmostApplication {
                dict["frontmost_app"] = [
                    "name": front.localizedName ?? "",
                    "bundle_id": front.bundleIdentifier ?? "",
                    "pid": Int(front.processIdentifier)
                ]
            }
            var windows: [[String: Any]] = []
            if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
                for w in list {
                    let layer = (w[kCGWindowLayer as String] as? Int) ?? 1
                    guard layer == 0 else { continue }
                    let owner = (w[kCGWindowOwnerName as String] as? String) ?? ""
                    let title = (w[kCGWindowName as String] as? String) ?? ""
                    if !owner.isEmpty {
                        windows.append(["app": owner, "title": title])
                        if windows.count >= 20 { break }
                    }
                }
            }
            dict["visible_windows"] = windows
            if includeClipboard, let clip = NSPasteboard.general.string(forType: .string) {
                dict["clipboard"] = String(clip.prefix(4000))
            }
            return dict
        }

        var merged = info
        if let capturePath, !capturePath.isEmpty {
            let expanded = expandPath(capturePath)
            let url = URL(fileURLWithPath: expanded)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let capRes = await runSubprocess(
                executable: "/usr/sbin/screencapture",
                arguments: ["-x", expanded],
                cwd: FileManager.default.homeDirectoryForCurrentUser.path,
                timeoutSeconds: 15
            )
            merged["capture_ok"] = capRes.exitCode == 0 && !capRes.timedOut
            merged["capture_path"] = expanded
            if !capRes.stderr.isEmpty {
                merged["capture_stderr"] = capRes.stderr
            }
        }
        return (encodeJSON(merged), L("Проверила экран", "Inspected screen"))
    }

    // MARK: - Subprocess & Helpers

    private struct SubprocessResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
        let timedOut: Bool
    }

    private func runSubprocess(
        executable: String,
        arguments: [String],
        cwd: String,
        timeoutSeconds: Double
    ) async -> SubprocessResult {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                if FileManager.default.fileExists(atPath: cwd) {
                    proc.currentDirectoryURL = URL(fileURLWithPath: cwd)
                }

                var env = ProcessInfo.processInfo.environment
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                let extraPath = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                if let existing = env["PATH"], !existing.isEmpty {
                    env["PATH"] = "\(extraPath):\(existing)"
                } else {
                    env["PATH"] = extraPath
                }
                proc.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                proc.standardInput = FileHandle.nullDevice

                var outData = Data()
                var errData = Data()
                let readGroup = DispatchGroup()

                do {
                    try proc.run()
                } catch {
                    cont.resume(returning: SubprocessResult(exitCode: -1, stdout: "", stderr: error.localizedDescription, timedOut: false))
                    return
                }

                readGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    readGroup.leave()
                }
                readGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    readGroup.leave()
                }

                let waitGroup = DispatchGroup()
                waitGroup.enter()
                proc.terminationHandler = { _ in waitGroup.leave() }

                var timedOut = false
                if waitGroup.wait(timeout: .now() + timeoutSeconds) == .timedOut {
                    timedOut = true
                    proc.terminate()
                    if waitGroup.wait(timeout: .now() + 0.6) == .timedOut {
                        kill(proc.processIdentifier, SIGKILL)
                        _ = waitGroup.wait(timeout: .now() + 0.5)
                    }
                }
                _ = readGroup.wait(timeout: .now() + 2.0)

                let stdout = String(data: outData, encoding: .utf8) ?? ""
                let stderr = String(data: errData, encoding: .utf8) ?? ""
                cont.resume(returning: SubprocessResult(
                    exitCode: timedOut ? -1 : proc.terminationStatus,
                    stdout: stdout,
                    stderr: stderr,
                    timedOut: timedOut
                ))
            }
        }
    }

    private func expandPath(_ raw: String) -> String {
        (raw as NSString).expandingTildeInPath
    }

    private func clipOutput(_ text: String, maxBytes: Int) -> (String, Bool) {
        let data = Data(text.utf8)
        if data.count <= maxBytes { return (text, false) }
        let prefixData = data.prefix(maxBytes)
        let clipped = String(decoding: prefixData, as: UTF8.self)
        return (clipped + "\n…[truncated]", true)
    }

    private func encodeJSON(_ obj: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let str = String(data: data, encoding: .utf8) else {
            return "{\"ok\":false,\"error\":\"json_encode_failed\"}"
        }
        return str
    }
}
