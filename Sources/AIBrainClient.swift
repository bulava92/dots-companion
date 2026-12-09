import AppKit
import Foundation
import PDFKit

enum AIBrainError: LocalizedError {
    case missingAPIKey(AIProviderKind)
    case invalidURL(String)
    case httpError(Int, String)
    case emptyResponse
    case invalidPayload(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let p):
            return L(
                "Не задан API-ключ для \(p.title). Открой Панель управления → Нейросети.",
                "API key is not configured for \(p.title). Open Control Center → AI Brain."
            )
        case .invalidURL(let url):
            return L("Некорректный адрес API: \(url)", "Invalid API URL: \(url)")
        case .httpError(let code, let body):
            let clipped = String(body.prefix(240))
            return "HTTP \(code): \(clipped)"
        case .emptyResponse:
            return L("Модель вернула пустой ответ.", "Model returned an empty response.")
        case .invalidPayload(let msg):
            return msg
        }
    }
}

struct AIFileAttachment {
    let filename: String
    let mimeType: String
    let data: Data?
    let extractedText: String?

    var isImage: Bool { mimeType.hasPrefix("image/") }
    var isPDF: Bool { mimeType == "application/pdf" }
}

struct AIChatTurn {
    let role: String // "user" or "assistant"
    let text: String
}

struct AIBrainResponse {
    let text: String
    let route: AIRouteBinding
    let toolSummaries: [String]
}

struct AIToolDefinition {
    let name: String
    let description: String
    let parameters: [String: Any]
}

struct AIToolCallRequest {
    let id: String
    let name: String
    let arguments: [String: Any]
}

struct AITurnOutcome {
    let text: String
    let toolCalls: [AIToolCallRequest]
    let rawAssistantMessage: [String: Any]
}

enum AIBrainAttachments {
    @MainActor
    static func build(from item: PetShelfItem) -> AIFileAttachment? {
        switch item.kind {
        case .image:
            guard let img = PetShelfStore.shared.image(for: item),
                  let jpeg = resizedJPEGData(from: img, maxDimension: 1280, quality: 0.82) else {
                return nil
            }
            return AIFileAttachment(
                filename: item.title.isEmpty ? "image.jpg" : item.title,
                mimeType: "image/jpeg",
                data: jpeg,
                extractedText: item.ocrText
            )
        case .text:
            return AIFileAttachment(
                filename: item.title,
                mimeType: "text/plain",
                data: nil,
                extractedText: item.text
            )
        case .url:
            let link = item.text ?? item.title
            return AIFileAttachment(
                filename: item.title,
                mimeType: "text/uri-list",
                data: nil,
                extractedText: "URL: \(link)"
            )
        case .file:
            guard let path = item.filePath else { return nil }
            return build(fromFileURL: URL(fileURLWithPath: path))
        }
    }

    static func build(fromFileURL url: URL) -> AIFileAttachment? {
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "gif", "bmp", "tiff"]
        if imageExts.contains(ext), let img = NSImage(contentsOf: url),
           let jpeg = resizedJPEGData(from: img, maxDimension: 1280, quality: 0.82) {
            return AIFileAttachment(filename: name, mimeType: "image/jpeg", data: jpeg, extractedText: nil)
        }
        if ext == "pdf" {
            let pdfDoc = PDFDocument(url: url)
            var pages: [String] = []
            if let pdfDoc {
                let limit = min(pdfDoc.pageCount, 20)
                for i in 0..<limit {
                    if let t = pdfDoc.page(at: i)?.string, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        pages.append("--- Page \(i + 1) ---\n\(t)")
                    }
                }
            }
            let joined = String(pages.joined(separator: "\n\n").prefix(28_000))
            let rawData: Data? = {
                guard let d = try? Data(contentsOf: url), d.count <= 4 * 1024 * 1024 else { return nil }
                return d
            }()
            return AIFileAttachment(
                filename: name,
                mimeType: "application/pdf",
                data: rawData,
                extractedText: joined.isEmpty ? nil : joined
            )
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int, size <= 512 * 1024,
           let raw = try? Data(contentsOf: url),
           let str = String(data: raw, encoding: .utf8) {
            let clipped = String(str.prefix(24_000))
            return AIFileAttachment(filename: name, mimeType: "text/plain", data: nil, extractedText: clipped)
        }
        return AIFileAttachment(
            filename: name,
            mimeType: "application/octet-stream",
            data: nil,
            extractedText: "File: \(name) (\(url.path))"
        )
    }

    static func resizedJPEGData(from image: NSImage, maxDimension: CGFloat, quality: CGFloat) -> Data? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        guard w > 0, h > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(w, h))
        let targetW = max(1, Int(round(w * scale)))
        let targetH = max(1, Int(round(h * scale)))

        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetW,
            pixelsHigh: targetH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let rep else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: cgImage, size: NSSize(width: targetW, height: targetH))
            .draw(in: NSRect(x: 0, y: 0, width: targetW, height: targetH))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }
}

@MainActor
final class AIToolExecutor {
    weak var delegate: CompanionDelegate?

    init(delegate: CompanionDelegate?) {
        self.delegate = delegate
    }

    func toolDefinitions(includeGateway: Bool) -> [AIToolDefinition] {
        var defs: [AIToolDefinition] = [
            AIToolDefinition(
                name: "pixie_quick_timer",
                description: "Start, pause, resume, or cancel a quick countdown timer on Dots Companion.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["start", "pause", "resume", "cancel"]],
                        "seconds": ["type": "integer", "description": "Duration in seconds (required for start, 5..86400)"],
                        "label": ["type": "string", "description": "Optional short timer label"]
                    ],
                    "required": ["action"]
                ]
            ),
            AIToolDefinition(
                name: "pixie_pomodoro",
                description: "Control the Pomodoro focus timer.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["start", "pause", "resume", "stop", "skip", "status"]],
                        "work_minutes": ["type": "integer"],
                        "break_minutes": ["type": "integer"]
                    ],
                    "required": ["action"]
                ]
            ),
            AIToolDefinition(
                name: "pixie_dnd",
                description: "Enable or disable Do Not Disturb mode on Dots Companion.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["on", "off"]],
                        "minutes": ["type": "integer", "description": "Optional duration in minutes (0 = until disabled)"]
                    ],
                    "required": ["action"]
                ]
            ),
            AIToolDefinition(
                name: "pixie_magsafe",
                description: "Control MacBook MagSafe 3 LED indicator mode (macOS).",
                parameters: [
                    "type": "object",
                    "properties": [
                        "mode": ["type": "string", "enum": ["system", "off", "green", "orange", "blink-slow", "blink-fast"]],
                        "minutes": ["type": "integer", "description": "Optional duration in minutes"]
                    ],
                    "required": ["mode"]
                ]
            ),
            AIToolDefinition(
                name: "pixie_animate",
                description: "Play a 3D mascot emotion or animation.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "effect": ["type": "string", "enum": ["wink", "confetti", "hearts", "party", "hop", "nod", "spin", "dance", "stretch", "sleep", "hug"]]
                    ],
                    "required": ["effect"]
                ]
            ),
            AIToolDefinition(
                name: "pixie_shelf_save",
                description: "Save a text note or URL into Dots Companion Pocket (Shelf).",
                parameters: [
                    "type": "object",
                    "properties": [
                        "text": ["type": "string"],
                        "url": ["type": "string"]
                    ]
                ]
            ),
            AIToolDefinition(
                name: "pixie_speak",
                description: "Speak a short phrase aloud via Dots Companion TTS.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "text": ["type": "string"]
                    ],
                    "required": ["text"]
                ]
            )
        ]

        let gatewayAvailable = MacGatewayStore.shared.snapshot.runningCount > 0
            || FileManager.default.fileExists(atPath: CompanionRuntime.gatewayDir.appendingPathComponent("env").path)
        if includeGateway && gatewayAvailable {
            defs.append(contentsOf: [
                AIToolDefinition(
                    name: "mac_reminders_list",
                    description: "List active Apple Reminders on this Mac via DotsGateway.",
                    parameters: [
                        "type": "object",
                        "properties": [
                            "list_name": ["type": "string", "description": "Optional list name filter"],
                            "limit": ["type": "integer", "description": "Max items (default 15)"]
                        ]
                    ]
                ),
                AIToolDefinition(
                    name: "mac_reminders_create",
                    description: "Create a new Apple Reminder on this Mac via DotsGateway.",
                    parameters: [
                        "type": "object",
                        "properties": [
                            "title": ["type": "string"],
                            "list_name": ["type": "string", "description": "Optional target Reminders list name"],
                            "notes": ["type": "string"],
                            "due_iso": ["type": "string", "description": "Optional ISO-8601 due date/time"]
                        ],
                        "required": ["title"]
                    ]
                ),
                AIToolDefinition(
                    name: "mac_music",
                    description: "Check status or control Apple Music playback on this Mac.",
                    parameters: [
                        "type": "object",
                        "properties": [
                            "action": ["type": "string", "enum": ["status", "play", "pause", "next", "previous"]],
                            "query": ["type": "string", "description": "Optional track/artist/playlist to play"]
                        ],
                        "required": ["action"]
                    ]
                ),
                AIToolDefinition(
                    name: "mac_files_find",
                    description: "Search files by filename inside allowed read-only folders on this Mac.",
                    parameters: [
                        "type": "object",
                        "properties": [
                            "root": ["type": "string", "enum": ["downloads", "documents", "desktop", "pictures", "developer", "icloud"]],
                            "query": ["type": "string"]
                        ],
                        "required": ["root", "query"]
                    ]
                )
            ])
        }
        return defs
    }

    func execute(_ call: AIToolCallRequest) async -> (output: String, summary: String) {
        let args = call.arguments
        switch call.name {
        case "pixie_quick_timer":
            let action = (args["action"] as? String ?? "start").lowercased()
            let qt = QuickTimerManager.shared.controller
            if action == "start" {
                let secs = max(5, min(86400, (args["seconds"] as? Int) ?? 60))
                let label = args["label"] as? String
                qt.start(seconds: secs, label: label)
                if let delegate { QuickTimerManager.shared.syncHUD(for: delegate) }
                let labelDesc = label.map { " (\($0))" } ?? ""
                return ("{\"ok\":true,\"seconds\":\(secs)}", L("Таймер \(formatShortDuration(secs))\(labelDesc)", "Timer \(formatShortDuration(secs))\(labelDesc)"))
            } else if action == "pause" {
                if qt.isActive && !qt.paused { qt.togglePause() }
                if let delegate { QuickTimerManager.shared.syncHUD(for: delegate) }
                return ("{\"ok\":true}", LT("Таймер на паузе"))
            } else if action == "resume" {
                if qt.isActive && qt.paused { qt.togglePause() }
                if let delegate { QuickTimerManager.shared.syncHUD(for: delegate) }
                return ("{\"ok\":true}", LT("Таймер продолжен"))
            } else {
                qt.stop()
                if let delegate { QuickTimerManager.shared.syncHUD(for: delegate) }
                return ("{\"ok\":true}", LT("Таймер отменён"))
            }

        case "pixie_pomodoro":
            let action = (args["action"] as? String ?? "status").lowercased()
            guard let pomo = delegate?.figure.pomodoro else { return ("{\"ok\":false}", "Pomodoro unavailable") }
            if let wm = args["work_minutes"] as? Int, (5...120).contains(wm) { pomo.config.workMinutes = wm }
            if let bm = args["break_minutes"] as? Int, (1...60).contains(bm) { pomo.config.breakMinutes = bm }
            switch action {
            case "start": pomo.start(); return ("{\"ok\":true,\"phase\":\"work\"}", LT("Помодоро запущен"))
            case "pause": pomo.pause(); return ("{\"ok\":true,\"paused\":true}", LT("Помодоро на паузе"))
            case "resume": pomo.resume(); return ("{\"ok\":true,\"paused\":false}", LT("Помодоро продолжен"))
            case "stop": pomo.stop(); return ("{\"ok\":true,\"stopped\":true}", LT("Помодоро остановлен"))
            case "skip": pomo.skipPhase(); return ("{\"ok\":true,\"skipped\":true}", LT("Фаза Помодоро пропущена"))
            default:
                return ("{\"active\":\(pomo.isActive),\"phase\":\"\(pomo.phase.rawValue)\",\"remainingSeconds\":\(pomo.remainingSeconds)}", LT("Статус Помодоро"))
            }

        case "pixie_dnd":
            let action = (args["action"] as? String ?? "on").lowercased()
            if action == "off" {
                delegate?.applyDNDFromUI(until: 0)
                return ("{\"ok\":true,\"dnd\":false}", LT("Не беспокоить выкл"))
            } else {
                let mins = (args["minutes"] as? Int) ?? 0
                let until = mins > 0 ? Date().timeIntervalSince1970 + Double(mins * 60) : -1
                delegate?.applyDNDFromUI(until: until)
                let desc = mins > 0 ? L("Не беспокоить на \(mins) мин", "DND for \(mins)m") : LT("Не беспокоить вкл")
                return ("{\"ok\":true,\"dnd\":true,\"minutes\":\(mins)}", desc)
            }

        case "pixie_magsafe":
            let raw = (args["mode"] as? String ?? "system").lowercased()
            let mins = args["minutes"] as? Int
            if let mode = MagSafeLEDMode(rawValue: raw) {
                if let mins, mins > 0 {
                    delegate?.systemUtilities.magSafeSetTemporary(seconds: mins * 60, mode: mode)
                } else {
                    delegate?.systemUtilities.magSafeSetMode(mode)
                }
                return ("{\"ok\":true,\"mode\":\"\(mode.rawValue)\"}", "MagSafe LED → \(mode.rawValue)")
            }
            return ("{\"ok\":false,\"error\":\"unknown mode\"}", "MagSafe error")

        case "pixie_animate":
            let raw = (args["effect"] as? String ?? "wink").lowercased()
            let effect = Effect(rawValue: raw) ?? .wink
            delegate?.figure.act(Command(id: UUID(), kind: effect, text: nil, expiresAt: Date().timeIntervalSince1970 + 10))
            return ("{\"ok\":true,\"effect\":\"\(effect.rawValue)\"}", L("Эмоция: \(effect.rawValue)", "Animation: \(effect.rawValue)"))

        case "pixie_shelf_save":
            if let urlStr = args["url"] as? String, let url = URL(string: urlStr) {
                PetShelfStore.shared.addURL(url)
                return ("{\"ok\":true,\"saved\":\"url\"}", LT("Сохранено в Полку"))
            }
            if let text = args["text"] as? String, !text.isEmpty {
                PetShelfStore.shared.addText(text)
                return ("{\"ok\":true,\"saved\":\"text\"}", LT("Заметка в Полке"))
            }
            return ("{\"ok\":false}", "Nothing to save")

        case "pixie_speak":
            if let text = args["text"] as? String, !text.isEmpty {
                VoiceTTSManager.shared.speak(text, automatic: false, requireAutoSpeak: false)
                return ("{\"ok\":true}", LT("Озвучено"))
            }
            return ("{\"ok\":false}", "Empty text")

        case "mac_reminders_list":
            var toolArgs: [String: Any] = ["status": "open", "limit": (args["limit"] as? Int) ?? 15]
            if let listName = args["list_name"] as? String, !listName.isEmpty { toolArgs["list_name"] = listName }
            let out = await callGatewayMCP(tool: "reminders_list", arguments: toolArgs, scope: "reminders")
            return (out, LT("Проверила Напоминания"))

        case "mac_reminders_create":
            let title = args["title"] as? String ?? ""
            var toolArgs: [String: Any] = ["title": title]
            if let listName = args["list_name"] as? String, !listName.isEmpty { toolArgs["list_name"] = listName }
            if let notes = args["notes"] as? String, !notes.isEmpty { toolArgs["notes"] = notes }
            if let due = args["due_iso"] as? String, !due.isEmpty { toolArgs["due_iso"] = due }
            let out = await callGatewayMCP(tool: "reminders_create", arguments: toolArgs, scope: "reminders")
            return (out, L("Напоминание: \(title)", "Reminder: \(title)"))

        case "mac_music":
            let action = (args["action"] as? String ?? "status").lowercased()
            let mcpTool: String
            var toolArgs: [String: Any] = [:]
            switch action {
            case "play":
                if let q = args["query"] as? String, !q.isEmpty {
                    mcpTool = "music_play"
                    toolArgs["query"] = q
                } else {
                    mcpTool = "music_playback"
                    toolArgs["action"] = "play"
                }
            case "pause": mcpTool = "music_playback"; toolArgs["action"] = "pause"
            case "next": mcpTool = "music_playback"; toolArgs["action"] = "next"
            case "previous": mcpTool = "music_playback"; toolArgs["action"] = "previous"
            default: mcpTool = "music_status"
            }
            let out = await callGatewayMCP(tool: mcpTool, arguments: toolArgs, scope: "music")
            return (out, "Apple Music (\(action))")

        case "mac_files_find":
            let root = args["root"] as? String ?? "downloads"
            let query = args["query"] as? String ?? ""
            let out = await callGatewayMCP(tool: "file_find", arguments: ["root": root, "query": query, "limit": 12], scope: "files")
            return (out, L("Поиск в \(root)", "Search in \(root)"))

        default:
            return ("{\"ok\":false,\"error\":\"unknown tool\"}", call.name)
        }
    }

    private func formatShortDuration(_ seconds: Int) -> String {
        if seconds >= 3600 {
            let h = seconds / 3600
            let m = (seconds % 3600) / 60
            return m > 0 ? "\(h)ч \(m)м" : "\(h)ч"
        }
        if seconds >= 60 {
            return "\(seconds / 60)м"
        }
        return "\(seconds)с"
    }

    private func callGatewayMCP(tool: String, arguments: [String: Any], scope: String) async -> String {
        let env = Self.loadGatewayEnv()
        guard let url = URL(string: "http://127.0.0.1:18766/mcp") else { return "{\"ok\":false}" }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = env["MCP_BEARER_TOKEN"], !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if scope == "music", let t = env["MCP_MUSIC_BEARER_TOKEN"], !t.isEmpty {
            req.setValue("Bearer \(t)", forHTTPHeaderField: "X-Alya-Music-Authorization")
        } else if scope == "files", let t = env["MCP_FILES_BEARER_TOKEN"], !t.isEmpty {
            req.setValue("Bearer \(t)", forHTTPHeaderField: "X-Alya-Files-Authorization")
        }
        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": ["name": tool, "arguments": arguments]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, _) = try await session.data(for: req)
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let res = obj["result"] as? [String: Any],
               let content = res["content"] as? [[String: Any]],
               let text = content.first?["text"] as? String {
                return String(text.prefix(4000))
            }
            return String(data: data, encoding: .utf8).map { String($0.prefix(2000)) } ?? "{\"ok\":false}"
        } catch {
            return "{\"ok\":false,\"error\":\"\(error.localizedDescription)\"}"
        }
    }

    private static func loadGatewayEnv() -> [String: String] {
        let url = CompanionRuntime.gatewayDir.appendingPathComponent("env")
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var out: [String: String] = [:]
        for line in content.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let k = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            var v = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if (v.hasPrefix("\"") && v.hasSuffix("\"")) || (v.hasPrefix("'") && v.hasSuffix("'")) {
                v = String(v.dropFirst().dropLast())
            }
            out[k] = v
        }
        return out
    }
}

final class AIBrainClient {
    static let shared = AIBrainClient()
    private init() {}

    private func makeSession(for url: URL) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 90
        if let host = url.host?.lowercased(), host == "127.0.0.1" || host == "localhost" || host == "::1" {
            cfg.connectionProxyDictionary = [:]
        }
        return URLSession(configuration: cfg)
    }

    func fetchModels(provider: AIProviderKind, baseURL: String, apiKey: String?) async throws -> [String] {
        let trimmedBase = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        switch provider {
        case .deepseek, .openai, .custom:
            guard let url = URL(string: "\(trimmedBase)/models") else { throw AIBrainError.invalidURL(trimmedBase) }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            if let apiKey, !apiKey.isEmpty {
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            let session = makeSession(for: url)
            defer { session.finishTasksAndInvalidate() }
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                throw AIBrainError.httpError(code, String(data: data, encoding: .utf8) ?? "")
            }
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let items = json?["data"] as? [[String: Any]] ?? []
            let rawIDs = items.compactMap { $0["id"] as? String }
            if provider == .openai {
                let skip = ["embedding", "tts", "whisper", "transcribe", "realtime", "audio", "image", "moderation", "dall-e", "sora", "babbage", "davinci", "live-"]
                return rawIDs.filter { id in
                    let low = id.lowercased()
                    return !skip.contains(where: { low.contains($0) })
                }.sorted()
            }
            return rawIDs.sorted()

        case .claude:
            guard let apiKey, !apiKey.isEmpty else { throw AIBrainError.missingAPIKey(.claude) }
            guard let url = URL(string: "\(trimmedBase)/models") else { throw AIBrainError.invalidURL(trimmedBase) }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let session = makeSession(for: url)
            defer { session.finishTasksAndInvalidate() }
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                throw AIBrainError.httpError(code, String(data: data, encoding: .utf8) ?? "")
            }
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let items = json?["data"] as? [[String: Any]] ?? []
            return items.compactMap { $0["id"] as? String }

        case .gemini:
            guard let apiKey, !apiKey.isEmpty else { throw AIBrainError.missingAPIKey(.gemini) }
            guard var comps = URLComponents(string: "\(trimmedBase)/models") else { throw AIBrainError.invalidURL(trimmedBase) }
            comps.queryItems = [URLQueryItem(name: "key", value: apiKey)]
            guard let url = comps.url else { throw AIBrainError.invalidURL(trimmedBase) }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            let session = makeSession(for: url)
            defer { session.finishTasksAndInvalidate() }
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                throw AIBrainError.httpError(code, String(data: data, encoding: .utf8) ?? "")
            }
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let items = json?["models"] as? [[String: Any]] ?? []
            let skipGemini = ["tts", "image", "embedding", "transcribe", "robotics", "computer-use", "aqa", "nano-banana"]
            return items.compactMap { item -> String? in
                guard let methods = item["supportedGenerationMethods"] as? [String],
                      methods.contains("generateContent"),
                      let name = item["name"] as? String else { return nil }
                let id = name.replacingOccurrences(of: "models/", with: "")
                let low = id.lowercased()
                guard low.contains("gemini"), !skipGemini.contains(where: { low.contains($0) }) else { return nil }
                return id
            }

        case .agyCLI, .claudeCLI, .codexCLI:
            return try await fetchCLIModels(provider: provider, customBinary: baseURL)
        }
    }

    private func fetchCLIModels(provider: AIProviderKind, customBinary: String) async throws -> [String] {
        let binPath = await MainActor.run { () -> String? in
            if !customBinary.isEmpty {
                let exp = (customBinary as NSString).expandingTildeInPath
                if FileManager.default.isExecutableFile(atPath: exp) { return exp }
            }
            return AIConfigStore.shared.resolveCLIBinary(for: provider)
        }
        guard let binPath else {
            throw AIBrainError.invalidPayload(L("Бинарник \(provider.cliBinaryName ?? "") не найден на этом Mac.", "\(provider.cliBinaryName ?? "CLI") binary not found on this Mac."))
        }
        switch provider {
        case .agyCLI:
            let res = try await runProcess(executable: binPath, args: ["models"], timeoutSeconds: 20)
            guard res.exitCode == 0 else {
                throw AIBrainError.invalidPayload(res.stderr.isEmpty ? res.stdout : res.stderr)
            }
            let ids = res.stdout
                .components(separatedBy: .newlines)
                .compactMap { line -> String? in
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, !trimmed.lowercased().hasPrefix("fetching") else { return nil }
                    let firstCol = trimmed.split(whereSeparator: { $0 == "\t" || $0 == " " }).first.map(String.init) ?? ""
                    guard firstCol.contains("-") else { return nil }
                    return firstCol
                }
            return ids.isEmpty ? provider.builtInModels : ids

        case .claudeCLI:
            let res = try await runProcess(executable: binPath, args: ["--version"], timeoutSeconds: 10)
            guard res.exitCode == 0 else {
                throw AIBrainError.invalidPayload(res.stderr.isEmpty ? "CLI check failed" : res.stderr)
            }
            return provider.builtInModels

        case .codexCLI:
            let res = try await runProcess(executable: binPath, args: ["--version"], timeoutSeconds: 10)
            guard res.exitCode == 0 else {
                throw AIBrainError.invalidPayload(res.stderr.isEmpty ? "CLI check failed" : res.stderr)
            }
            let cacheURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".codex/models_cache.json")
            if let data = try? Data(contentsOf: cacheURL),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let models = obj["models"] as? [[String: Any]] {
                let slugs = models.compactMap { ($0["slug"] as? String) ?? ($0["id"] as? String) }
                    .filter { !$0.isEmpty && $0 != "codex-auto-review" && $0 != "gpt-reserve" }
                if !slugs.isEmpty { return ["default"] + slugs }
            }
            return provider.builtInModels

        default:
            return provider.builtInModels
        }
    }

    @MainActor
    func ask(
        prompt: String,
        role: AITaskRole,
        routeOverride: AIRouteBinding? = nil,
        attachment: AIFileAttachment? = nil,
        history: [AIChatTurn] = [],
        enableTools: Bool = true,
        delegate: CompanionDelegate? = nil,
        systemPromptExtra: String? = nil,
        onStatus: ((String) -> Void)? = nil
    ) async throws -> AIBrainResponse {
        let store = AIConfigStore.shared
        let route = routeOverride ?? store.resolvedRoute(for: role)
        let provider = route.provider
        let baseURL = store.effectiveBaseURL(for: provider)
        let resolvedKey = store.resolveAPIKey(for: provider).key
        if provider.requiresAPIKey && (resolvedKey == nil || resolvedKey!.isEmpty) {
            throw AIBrainError.missingAPIKey(provider)
        }

        let executor = AIToolExecutor(delegate: delegate)
        let tools = enableTools ? executor.toolDefinitions(includeGateway: store.config.enableGatewayTools) : []

        var systemPrompt = buildSystemPrompt(custom: store.config.customSystemPrompt, hasTools: !tools.isEmpty)
        if let extra = systemPromptExtra?.trimmingCharacters(in: .whitespacesAndNewlines), !extra.isEmpty {
            systemPrompt += "\n\n" + extra
        }
        var userText = prompt
        if let attachment, let extracted = attachment.extractedText, !extracted.isEmpty {
            userText += "\n\n[\(attachment.filename)]\n\(extracted)"
        }
        let trimmedHistory = Self.normalizeHistory(history)

        switch provider {
        case .deepseek, .custom:
            return try await runOpenAIChatLoop(
                route: route, baseURL: baseURL, apiKey: resolvedKey,
                systemPrompt: systemPrompt, history: trimmedHistory, userText: userText, attachment: attachment,
                tools: tools, executor: executor, onStatus: onStatus
            )
        case .openai:
            return try await runOpenAIResponsesLoop(
                route: route, baseURL: baseURL, apiKey: resolvedKey ?? "",
                systemPrompt: systemPrompt, history: trimmedHistory, userText: userText, attachment: attachment,
                tools: tools, executor: executor, onStatus: onStatus
            )
        case .claude:
            return try await runClaudeLoop(
                route: route, baseURL: baseURL, apiKey: resolvedKey ?? "",
                systemPrompt: systemPrompt, history: trimmedHistory, userText: userText, attachment: attachment,
                tools: tools, executor: executor, onStatus: onStatus
            )
        case .gemini:
            return try await runGeminiLoop(
                route: route, baseURL: baseURL, apiKey: resolvedKey ?? "",
                systemPrompt: systemPrompt, history: trimmedHistory, userText: userText, attachment: attachment,
                tools: tools, executor: executor, onStatus: onStatus
            )
        case .agyCLI, .claudeCLI, .codexCLI:
            return try await runCLIProvider(
                route: route,
                systemPrompt: systemPrompt,
                history: trimmedHistory,
                userText: userText,
                attachment: attachment,
                tools: tools,
                executor: executor,
                onStatus: onStatus
            )
        }
    }

    private static func normalizeHistory(_ raw: [AIChatTurn]) -> [AIChatTurn] {
        var merged: [AIChatTurn] = []
        for item in raw.suffix(16) {
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let clipped = String(text.prefix(4000))
            let role = item.role == "assistant" ? "assistant" : "user"
            if merged.isEmpty && role == "assistant" { continue }
            if let last = merged.last, last.role == role {
                merged[merged.count - 1] = AIChatTurn(role: role, text: last.text + "\n\n" + clipped)
            } else {
                merged.append(AIChatTurn(role: role, text: clipped))
            }
        }
        return merged
    }

    // MARK: - Local Subscription CLIs (AGY / Claude Code / Codex)

    @MainActor
    private func runCLIProvider(
        route: AIRouteBinding,
        systemPrompt: String,
        history: [AIChatTurn],
        userText: String,
        attachment: AIFileAttachment?,
        tools: [AIToolDefinition],
        executor: AIToolExecutor,
        onStatus: ((String) -> Void)?
    ) async throws -> AIBrainResponse {
        let provider = route.provider
        guard let binPath = AIConfigStore.shared.resolveCLIBinary(for: provider) else {
            throw AIBrainError.invalidPayload(L(
                "CLI \(provider.cliBinaryName ?? "") не найден. Установи его или укажи путь в Настройках → Нейросети.",
                "\(provider.cliBinaryName ?? "CLI") binary not found. Install it or set its path in Settings → AI Brain."
            ))
        }

        var tempFiles: [URL] = []
        defer {
            for f in tempFiles { try? FileManager.default.removeItem(at: f) }
        }

        var imagePath: String? = nil
        if let attachment, attachment.isImage, let data = attachment.data {
            let tmpImg = FileManager.default.temporaryDirectory
                .appendingPathComponent("dots-cli-img-\(UUID().uuidString).jpg")
            try? data.write(to: tmpImg)
            tempFiles.append(tmpImg)
            imagePath = tmpImg.path
        }

        var promptParts = [
            "SYSTEM INSTRUCTIONS:\n\(systemPrompt)"
        ]
        if !tools.isEmpty {
            let toolNames = tools.map { "- \($0.name): \($0.description)" }.joined(separator: "\n")
            promptParts.append("""
            If the user asks to perform one of these Dots Companion actions, append a JSON block at the very end of your reply wrapped in ```pixie-actions ... ``` as an array of {"name":"...","arguments":{...}} objects:
            \(toolNames)
            """)
        }
        if let imagePath, provider != .codexCLI {
            promptParts.append("Attached image file path: \(imagePath)")
        }
        if !history.isEmpty {
            let transcript = history.map { ($0.role == "assistant" ? "Assistant: " : "User: ") + $0.text }.joined(separator: "\n")
            promptParts.append("CONVERSATION HISTORY:\n\(transcript)")
        }
        promptParts.append("USER REQUEST:\n\(userText)")
        let combinedPrompt = promptParts.joined(separator: "\n\n")

        let model = route.model.trimmingCharacters(in: .whitespacesAndNewlines)
        var args: [String] = []
        var codexOutputURL: URL? = nil

        switch provider {
        case .agyCLI:
            args = ["-p", combinedPrompt, "--output-format", "text", "--disable-slash-commands", "--print-timeout", "90s"]
            if !model.isEmpty && model != "default" {
                args.append(contentsOf: ["--model", model])
            }
        case .claudeCLI:
            args = ["-p", combinedPrompt, "--output-format", "text", "--no-session-persistence"]
            if !model.isEmpty && model != "default" {
                args.append(contentsOf: ["--model", model])
            }
        case .codexCLI:
            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("dots-codex-out-\(UUID().uuidString).txt")
            codexOutputURL = outURL
            tempFiles.append(outURL)
            args = ["exec", "--skip-git-repo-check", "--color", "never", "-o", outURL.path]
            if !model.isEmpty && model != "default" {
                args.append(contentsOf: ["-m", model])
            }
            if let imagePath {
                args.append(contentsOf: ["-i", imagePath])
            }
            args.append(combinedPrompt)
        default:
            break
        }

        let procRes = try await runProcess(executable: binPath, args: args, timeoutSeconds: 95)
        let rawOutput: String
        if let codexOutputURL, let fileText = try? String(contentsOf: codexOutputURL, encoding: .utf8), !fileText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawOutput = fileText
        } else {
            rawOutput = procRes.stdout
        }

        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if procRes.exitCode != 0 && trimmed.isEmpty {
            let errText = procRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AIBrainError.invalidPayload(errText.isEmpty ? "CLI exited with code \(procRes.exitCode)" : String(errText.prefix(280)))
        }
        guard !trimmed.isEmpty else {
            throw AIBrainError.emptyResponse
        }

        let (cleanText, summaries) = await extractAndRunCLIActions(from: trimmed, executor: executor, onStatus: onStatus)
        let final = cleanText.isEmpty ? summaries.joined(separator: " · ") : cleanText
        return AIBrainResponse(text: final, route: route, toolSummaries: summaries)
    }

    @MainActor
    private func extractAndRunCLIActions(
        from rawText: String,
        executor: AIToolExecutor,
        onStatus: ((String) -> Void)?
    ) async -> (String, [String]) {
        let pattern = #"```pixie-actions\s*([\s\S]*?)```"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: rawText, range: NSRange(rawText.startIndex..., in: rawText)),
              let jsonRange = Range(match.range(at: 1), in: rawText),
              let fullRange = Range(match.range(at: 0), in: rawText) else {
            return (rawText, [])
        }
        let jsonStr = String(rawText[jsonRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        var cleaned = rawText
        cleaned.removeSubrange(fullRange)
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        var summaries: [String] = []
        if let data = jsonStr.data(using: .utf8),
           let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for item in items {
                guard let name = item["name"] as? String, !name.isEmpty else { continue }
                let args = item["arguments"] as? [String: Any] ?? [:]
                onStatus?(L("Выполняю: \(name)…", "Running: \(name)…"))
                let res = await executor.execute(AIToolCallRequest(id: UUID().uuidString, name: name, arguments: args))
                summaries.append(res.summary)
            }
        }
        return (cleaned, summaries)
    }

    private func runProcess(executable: String, args: [String], timeoutSeconds: Double) async throws -> (exitCode: Int32, stdout: String, stderr: String) {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = args
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                var env = ProcessInfo.processInfo.environment
                let extraPath = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                env["PATH"] = (env["PATH"].map { "\(extraPath):\($0)" }) ?? extraPath
                proc.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                proc.standardInput = FileHandle.nullDevice

                do {
                    try proc.run()
                } catch {
                    cont.resume(throwing: error)
                    return
                }

                let deadline = DispatchTime.now() + timeoutSeconds
                let group = DispatchGroup()
                group.enter()
                proc.terminationHandler = { _ in group.leave() }

                if group.wait(timeout: deadline) == .timedOut {
                    proc.terminate()
                    cont.resume(throwing: AIBrainError.invalidPayload(L("CLI не ответил за \(Int(timeoutSeconds)) сек.", "CLI timed out after \(Int(timeoutSeconds))s.")))
                    return
                }

                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let stdout = String(data: outData, encoding: .utf8) ?? ""
                let stderr = String(data: errData, encoding: .utf8) ?? ""
                cont.resume(returning: (proc.terminationStatus, stdout, stderr))
            }
        }
    }

    private func buildSystemPrompt(custom: String, hasTools: Bool) -> String {
        let lang = AppLocalization.isEnglishNow ? "English" : "Russian"
        let df = ISO8601DateFormatter()
        df.timeZone = .current
        var parts = [
            "You are Pixie (Dots Companion), a concise, warm, capable desktop companion living on the user's Mac.",
            "Reply in \(lang) unless the user writes in another language. Keep answers crisp and directly readable in a compact floating card (prefer 1–5 short lines unless detailed explanation is asked).",
            "Current local time: \(df.string(from: Date()))."
        ]
        if hasTools {
            parts.append("Use available tools whenever the user asks to set timers, Pomodoro, DND, MagSafe LED, animations, save to Pocket, check/create Apple Reminders, control Apple Music, or search Mac files. After executing a tool, confirm briefly.")
        }
        let extra = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            parts.append(extra)
        }
        return parts.joined(separator: "\n")
    }

    // MARK: - OpenAI Responses API (/v1/responses — supports GPT-6/GPT-5 + tools + vision)

    @MainActor
    private func runOpenAIResponsesLoop(
        route: AIRouteBinding,
        baseURL: String,
        apiKey: String,
        systemPrompt: String,
        history: [AIChatTurn],
        userText: String,
        attachment: AIFileAttachment?,
        tools: [AIToolDefinition],
        executor: AIToolExecutor,
        onStatus: ((String) -> Void)?
    ) async throws -> AIBrainResponse {
        guard let url = URL(string: "\(baseURL)/responses") else {
            throw AIBrainError.invalidURL(baseURL)
        }

        var userParts: [[String: Any]] = [
            ["type": "input_text", "text": userText]
        ]
        if let attachment, attachment.isImage, let imgData = attachment.data {
            let b64 = imgData.base64EncodedString()
            userParts.append([
                "type": "input_image",
                "image_url": "data:\(attachment.mimeType);base64,\(b64)"
            ])
        }

        var nextInput: [[String: Any]] = history.map { ["role": $0.role, "content": $0.text] }
        nextInput.append(["role": "user", "content": userParts])
        var previousResponseId: String? = nil

        let respTools: [[String: Any]] = tools.map { t in
            [
                "type": "function",
                "name": t.name,
                "description": t.description,
                "parameters": t.parameters
            ]
        }

        var toolSummaries: [String] = []
        for step in 0..<5 {
            var payload: [String: Any] = [
                "model": route.model,
                "instructions": systemPrompt,
                "input": nextInput
            ]
            if let prevId = previousResponseId {
                payload["previous_response_id"] = prevId
            }
            if !respTools.isEmpty {
                payload["tools"] = respTools
            }

            let data = try await postJSON(url: url, headers: openAIHeaders(apiKey), body: payload)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let output = json["output"] as? [[String: Any]] else {
                throw AIBrainError.invalidPayload("Unexpected OpenAI Responses API format.")
            }
            previousResponseId = json["id"] as? String

            var textParts: [String] = []
            var fnCalls: [[String: Any]] = []
            for item in output {
                let kind = item["type"] as? String ?? ""
                if kind == "function_call" {
                    fnCalls.append(item)
                } else if kind == "message", let content = item["content"] as? [[String: Any]] {
                    for part in content {
                        if let t = part["text"] as? String, !t.isEmpty {
                            textParts.append(t)
                        }
                    }
                }
            }

            if fnCalls.isEmpty || step == 4 {
                let final = textParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !final.isEmpty {
                    return AIBrainResponse(text: final, route: route, toolSummaries: toolSummaries)
                }
                if !toolSummaries.isEmpty {
                    return AIBrainResponse(text: toolSummaries.joined(separator: " · "), route: route, toolSummaries: toolSummaries)
                }
                throw AIBrainError.emptyResponse
            }

            var callOutputs: [[String: Any]] = []
            for fc in fnCalls {
                let callId = fc["call_id"] as? String ?? UUID().uuidString
                let name = fc["name"] as? String ?? ""
                let rawArgs = fc["arguments"] as? String ?? "{}"
                let parsedArgs = (try? JSONSerialization.jsonObject(with: Data(rawArgs.utf8)) as? [String: Any]) ?? [:]
                onStatus?(L("Выполняю: \(name)…", "Running: \(name)…"))
                let res = await executor.execute(AIToolCallRequest(id: callId, name: name, arguments: parsedArgs))
                toolSummaries.append(res.summary)
                callOutputs.append([
                    "type": "function_call_output",
                    "call_id": callId,
                    "output": res.output
                ])
            }
            nextInput = callOutputs
        }
        throw AIBrainError.emptyResponse
    }

    // MARK: - OpenAI-Compatible Chat Completions (DeepSeek, Custom / Ollama)

    @MainActor
    private func runOpenAIChatLoop(
        route: AIRouteBinding,
        baseURL: String,
        apiKey: String?,
        systemPrompt: String,
        history: [AIChatTurn],
        userText: String,
        attachment: AIFileAttachment?,
        tools: [AIToolDefinition],
        executor: AIToolExecutor,
        onStatus: ((String) -> Void)?
    ) async throws -> AIBrainResponse {
        guard let url = URL(string: "\(baseURL)/chat/completions") else {
            throw AIBrainError.invalidURL(baseURL)
        }

        let userContent: Any
        if let attachment, attachment.isImage, let imgData = attachment.data {
            let b64 = imgData.base64EncodedString()
            userContent = [
                ["type": "text", "text": userText],
                ["type": "image_url", "image_url": ["url": "data:\(attachment.mimeType);base64,\(b64)"]]
            ]
        } else {
            userContent = userText
        }

        var messages: [[String: Any]] = [["role": "system", "content": systemPrompt]]
        for turn in history {
            messages.append(["role": turn.role, "content": turn.text])
        }
        messages.append(["role": "user", "content": userContent])

        let openAITools: [[String: Any]] = tools.map { t in
            [
                "type": "function",
                "function": [
                    "name": t.name,
                    "description": t.description,
                    "parameters": t.parameters
                ]
            ]
        }

        var toolSummaries: [String] = []
        for step in 0..<5 {
            var payload: [String: Any] = [
                "model": route.model,
                "messages": messages
            ]
            if !openAITools.isEmpty {
                payload["tools"] = openAITools
                payload["tool_choice"] = "auto"
            }

            let data = try await postJSON(url: url, headers: openAIHeaders(apiKey), body: payload)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let msg = first["message"] as? [String: Any] else {
                throw AIBrainError.invalidPayload("Unexpected OpenAI-compatible response format.")
            }

            let text = extractOpenAIText(msg["content"])
            let rawToolCalls = msg["tool_calls"] as? [[String: Any]] ?? []
            if rawToolCalls.isEmpty || step == 4 {
                let final = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !final.isEmpty {
                    return AIBrainResponse(text: final, route: route, toolSummaries: toolSummaries)
                }
                if !toolSummaries.isEmpty {
                    return AIBrainResponse(text: toolSummaries.joined(separator: " · "), route: route, toolSummaries: toolSummaries)
                }
                throw AIBrainError.emptyResponse
            }

            messages.append(msg)
            for tc in rawToolCalls {
                let callId = tc["id"] as? String ?? UUID().uuidString
                let fn = tc["function"] as? [String: Any] ?? [:]
                let name = fn["name"] as? String ?? ""
                let rawArgs = fn["arguments"] as? String ?? "{}"
                let parsedArgs = (try? JSONSerialization.jsonObject(with: Data(rawArgs.utf8)) as? [String: Any]) ?? [:]
                onStatus?(L("Выполняю: \(name)…", "Running: \(name)…"))
                let res = await executor.execute(AIToolCallRequest(id: callId, name: name, arguments: parsedArgs))
                toolSummaries.append(res.summary)
                messages.append([
                    "role": "tool",
                    "tool_call_id": callId,
                    "content": res.output
                ])
            }
        }
        throw AIBrainError.emptyResponse
    }

    private func openAIHeaders(_ apiKey: String?) -> [String: String] {
        var h = ["Content-Type": "application/json"]
        if let apiKey, !apiKey.isEmpty { h["Authorization"] = "Bearer \(apiKey)" }
        return h
    }

    private func extractOpenAIText(_ content: Any?) -> String {
        if let s = content as? String { return s }
        if let arr = content as? [[String: Any]] {
            return arr.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        return ""
    }

    // MARK: - Anthropic Claude Messages API

    @MainActor
    private func runClaudeLoop(
        route: AIRouteBinding,
        baseURL: String,
        apiKey: String,
        systemPrompt: String,
        history: [AIChatTurn],
        userText: String,
        attachment: AIFileAttachment?,
        tools: [AIToolDefinition],
        executor: AIToolExecutor,
        onStatus: ((String) -> Void)?
    ) async throws -> AIBrainResponse {
        guard let url = URL(string: "\(baseURL)/messages") else {
            throw AIBrainError.invalidURL(baseURL)
        }

        var userBlocks: [[String: Any]] = []
        if let attachment, attachment.isImage, let imgData = attachment.data {
            userBlocks.append([
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": attachment.mimeType,
                    "data": imgData.base64EncodedString()
                ]
            ])
        }
        userBlocks.append(["type": "text", "text": userText])

        var messages: [[String: Any]] = []
        for turn in history {
            messages.append(["role": turn.role, "content": [["type": "text", "text": turn.text]]])
        }
        if let last = messages.last, (last["role"] as? String) == "user",
           var prevBlocks = last["content"] as? [[String: Any]] {
            prevBlocks.append(contentsOf: userBlocks)
            messages[messages.count - 1] = ["role": "user", "content": prevBlocks]
        } else {
            messages.append(["role": "user", "content": userBlocks])
        }

        let claudeTools: [[String: Any]] = tools.map { t in
            [
                "name": t.name,
                "description": t.description,
                "input_schema": t.parameters
            ]
        }

        let headers = [
            "Content-Type": "application/json",
            "x-api-key": apiKey,
            "anthropic-version": "2023-06-01"
        ]

        var toolSummaries: [String] = []
        for step in 0..<5 {
            var payload: [String: Any] = [
                "model": route.model,
                "max_tokens": 1200,
                "system": systemPrompt,
                "messages": messages
            ]
            if !claudeTools.isEmpty {
                payload["tools"] = claudeTools
            }

            let data = try await postJSON(url: url, headers: headers, body: payload)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let blocks = json["content"] as? [[String: Any]] else {
                throw AIBrainError.invalidPayload("Unexpected Anthropic response format.")
            }

            let textParts = blocks.compactMap { ($0["type"] as? String) == "text" ? ($0["text"] as? String) : nil }
            let toolUses = blocks.filter { ($0["type"] as? String) == "tool_use" }

            if toolUses.isEmpty || step == 4 {
                let final = textParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !final.isEmpty {
                    return AIBrainResponse(text: final, route: route, toolSummaries: toolSummaries)
                }
                if !toolSummaries.isEmpty {
                    return AIBrainResponse(text: toolSummaries.joined(separator: " · "), route: route, toolSummaries: toolSummaries)
                }
                throw AIBrainError.emptyResponse
            }

            messages.append(["role": "assistant", "content": blocks])
            var toolResultBlocks: [[String: Any]] = []
            for tu in toolUses {
                let callId = tu["id"] as? String ?? UUID().uuidString
                let name = tu["name"] as? String ?? ""
                let input = tu["input"] as? [String: Any] ?? [:]
                onStatus?(L("Выполняю: \(name)…", "Running: \(name)…"))
                let res = await executor.execute(AIToolCallRequest(id: callId, name: name, arguments: input))
                toolSummaries.append(res.summary)
                toolResultBlocks.append([
                    "type": "tool_result",
                    "tool_use_id": callId,
                    "content": res.output
                ])
            }
            messages.append(["role": "user", "content": toolResultBlocks])
        }
        throw AIBrainError.emptyResponse
    }

    // MARK: - Google Gemini REST API

    @MainActor
    private func runGeminiLoop(
        route: AIRouteBinding,
        baseURL: String,
        apiKey: String,
        systemPrompt: String,
        history: [AIChatTurn],
        userText: String,
        attachment: AIFileAttachment?,
        tools: [AIToolDefinition],
        executor: AIToolExecutor,
        onStatus: ((String) -> Void)?
    ) async throws -> AIBrainResponse {
        let modelEscaped = route.model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? route.model
        guard var comps = URLComponents(string: "\(baseURL)/models/\(modelEscaped):generateContent") else {
            throw AIBrainError.invalidURL(baseURL)
        }
        comps.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let url = comps.url else { throw AIBrainError.invalidURL(baseURL) }

        var userParts: [[String: Any]] = []
        if let attachment, let rawData = attachment.data, (attachment.isImage || attachment.isPDF) {
            userParts.append([
                "inlineData": [
                    "mimeType": attachment.mimeType,
                    "data": rawData.base64EncodedString()
                ]
            ])
        }
        userParts.append(["text": userText])

        var contents: [[String: Any]] = []
        for turn in history {
            let role = turn.role == "assistant" ? "model" : "user"
            contents.append(["role": role, "parts": [["text": turn.text]]])
        }
        if let last = contents.last, (last["role"] as? String) == "user",
           var prevParts = last["parts"] as? [[String: Any]] {
            prevParts.append(contentsOf: userParts)
            contents[contents.count - 1] = ["role": "user", "parts": prevParts]
        } else {
            contents.append(["role": "user", "parts": userParts])
        }

        let declarations: [[String: Any]] = tools.map { t in
            [
                "name": t.name,
                "description": t.description,
                "parameters": t.parameters
            ]
        }

        var toolSummaries: [String] = []
        for step in 0..<5 {
            var payload: [String: Any] = [
                "systemInstruction": ["parts": [["text": systemPrompt]]],
                "contents": contents
            ]
            if !declarations.isEmpty {
                payload["tools"] = [["functionDeclarations": declarations]]
            }

            let data = try await postJSON(url: url, headers: ["Content-Type": "application/json"], body: payload)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = json["candidates"] as? [[String: Any]],
                  let first = candidates.first,
                  let content = first["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else {
                throw AIBrainError.invalidPayload("Unexpected Gemini response format.")
            }

            let textParts = parts.compactMap { $0["text"] as? String }
            let fnCalls = parts.compactMap { $0["functionCall"] as? [String: Any] }

            if fnCalls.isEmpty || step == 4 {
                let final = textParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !final.isEmpty {
                    return AIBrainResponse(text: final, route: route, toolSummaries: toolSummaries)
                }
                if !toolSummaries.isEmpty {
                    return AIBrainResponse(text: toolSummaries.joined(separator: " · "), route: route, toolSummaries: toolSummaries)
                }
                throw AIBrainError.emptyResponse
            }

            contents.append(["role": "model", "parts": parts])
            var responseParts: [[String: Any]] = []
            for fc in fnCalls {
                let name = fc["name"] as? String ?? ""
                let args = fc["args"] as? [String: Any] ?? [:]
                onStatus?(L("Выполняю: \(name)…", "Running: \(name)…"))
                let res = await executor.execute(AIToolCallRequest(id: UUID().uuidString, name: name, arguments: args))
                toolSummaries.append(res.summary)
                responseParts.append([
                    "functionResponse": [
                        "name": name,
                        "response": ["result": res.output]
                    ]
                ])
            }
            contents.append(["role": "user", "parts": responseParts])
        }
        throw AIBrainError.emptyResponse
    }

    private func postJSON(url: URL, headers: [String: String], body: [String: Any]) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let session = makeSession(for: url)
        defer { session.finishTasksAndInvalidate() }
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw AIBrainError.httpError(code, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }
}
