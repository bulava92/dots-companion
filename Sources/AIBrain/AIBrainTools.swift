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
    private var mcpExposure: AIMCPToolExposure = .empty

    var mcpSystemPromptFragment: String { mcpExposure.systemPromptFragment }

    init(delegate: CompanionDelegate?) {
        self.delegate = delegate
    }

    func toolDefinitions(includeGateway: Bool) -> [AIToolDefinition] {
        var defs: [AIToolDefinition] = [
            AIToolDefinition(
                name: "pixie_quick_timer",
                description: "Manage multiple concurrent countdown timers on Dots Companion (up to 6). Use action=start to add a new timer alongside existing ones, list to inspect active timers, or pause/resume/cancel (optionally targeting a specific timer by label or all=true).",
                parameters: [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["start", "pause", "resume", "cancel", "list"]],
                        "seconds": ["type": "integer", "description": "Duration in seconds (required for start, 5..86400)"],
                        "label": ["type": "string", "description": "Optional short timer label (for start, or substring filter for pause/resume/cancel)"],
                        "all": ["type": "boolean", "description": "Optional true to pause/resume/cancel all active timers"]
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

        if AIConfigStore.shared.config.computerAccessMode.isFullAccess {
            defs.append(contentsOf: LocalPowerTools.toolDefinitions())
        }
        let gatewayAvailable = MacGatewayStore.shared.snapshot.runningCount > 0
            || FileManager.default.fileExists(atPath: CompanionRuntime.gatewayDir.appendingPathComponent("mcp-rich-token").path)
            || FileManager.default.fileExists(atPath: CompanionRuntime.gatewayDir.appendingPathComponent("mcp-token").path)
        if includeGateway && gatewayAvailable {
            defs.append(contentsOf: MacGatewayToolBridge.toolDefinitions())
        }
        let reserved = Set(defs.map(\.name))
        mcpExposure = AIMCPManager.shared.buildToolExposure(reservedNames: reserved)
        defs.append(contentsOf: mcpExposure.definitions)
        return defs
    }

    func execute(_ call: AIToolCallRequest) async -> (output: String, summary: String) {
        let args = call.arguments
        switch call.name {
        case "pixie_quick_timer":
            let action = (args["action"] as? String ?? "start").lowercased()
            let qt = QuickTimerManager.shared.controller
            let label = args["label"] as? String
            let applyAll = (args["all"] as? Bool) ?? false
            if action == "start" {
                let secs = max(5, min(86400, (args["seconds"] as? Int) ?? 60))
                qt.start(seconds: secs, label: label)
                if let delegate { QuickTimerManager.shared.syncHUD(for: delegate) }
                let labelDesc = (label?.isEmpty == false) ? " (\(label!))" : ""
                return ("{\"ok\":true,\"seconds\":\(secs),\"active_count\":\(qt.activeCount)}", L("Таймер \(formatShortDuration(secs))\(labelDesc)", "Timer \(formatShortDuration(secs))\(labelDesc)"))
            } else if action == "list" || action == "status" {
                let list = qt.items.map { item -> [String: Any] in
                    [
                        "label": item.label ?? "",
                        "remaining_seconds": item.remainingSeconds,
                        "formatted": item.formattedTime,
                        "paused": item.paused,
                        "finished": item.isFinished
                    ]
                }
                let data = (try? JSONSerialization.data(withJSONObject: ["ok": true, "count": list.count, "timers": list])) ?? Data("{\"ok\":true,\"count\":0}".utf8)
                let out = String(data: data, encoding: .utf8) ?? "{\"ok\":true}"
                return (out, L("Таймеры: \(list.count)", "Timers: \(list.count)"))
            } else if action == "pause" {
                let n = qt.setPaused(true, matching: label, all: applyAll)
                if let delegate { QuickTimerManager.shared.syncHUD(for: delegate) }
                return ("{\"ok\":true,\"changed\":\(n)}", LT("Таймер на паузе"))
            } else if action == "resume" {
                let n = qt.setPaused(false, matching: label, all: applyAll)
                if let delegate { QuickTimerManager.shared.syncHUD(for: delegate) }
                return ("{\"ok\":true,\"changed\":\(n)}", LT("Таймер продолжен"))
            } else {
                let n = qt.stopMatching(query: label, all: applyAll)
                if let delegate { QuickTimerManager.shared.syncHUD(for: delegate) }
                return ("{\"ok\":true,\"removed\":\(n)}", applyAll ? LT("Все таймеры отменены") : LT("Таймер отменён"))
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
                delegate?.applyDND(until: 0)
                return ("{\"ok\":true,\"dnd\":false}", LT("Не беспокоить выкл"))
            } else {
                let mins = (args["minutes"] as? Int) ?? 0
                let until = mins > 0 ? Date().timeIntervalSince1970 + Double(mins * 60) : -1
                delegate?.applyDND(until: until)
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

        default:
            if let powerRes = await LocalPowerTools.shared.executeTool(call, mode: AIConfigStore.shared.config.computerAccessMode) {
                return powerRes
            }
            if let gwRes = await MacGatewayToolBridge.shared.executeTool(call) {
                return gwRes
            }
            if let mcpRes = await AIMCPManager.shared.executeTool(call: call, exposure: mcpExposure) {
                return mcpRes
            }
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
}

