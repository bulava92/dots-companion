import AppKit
import Foundation
import SwiftUI

enum AIProviderKind: String, CaseIterable, Codable, Identifiable {
    case deepseek
    case openai
    case gemini
    case claude
    case custom
    case agyCLI = "agy_cli"
    case claudeCLI = "claude_cli"
    case codexCLI = "codex_cli"

    var id: String { rawValue }

    var isCLI: Bool {
        switch self {
        case .agyCLI, .claudeCLI, .codexCLI: return true
        default: return false
        }
    }

    var cliBinaryName: String? {
        switch self {
        case .agyCLI: return "agy"
        case .claudeCLI: return "claude"
        case .codexCLI: return "codex"
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .openai: return "OpenAI (GPT)"
        case .gemini: return "Google Gemini"
        case .claude: return "Anthropic Claude"
        case .custom: return LT("Свой API / Ollama")
        case .agyCLI: return "Antigravity CLI (agy)"
        case .claudeCLI: return "Claude Code CLI"
        case .codexCLI: return "Codex CLI"
        }
    }

    var shortName: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .openai: return "GPT"
        case .gemini: return "Gemini"
        case .claude: return "Claude"
        case .custom: return "Custom"
        case .agyCLI: return "AGY CLI"
        case .claudeCLI: return "Claude CLI"
        case .codexCLI: return "Codex CLI"
        }
    }

    var symbol: String {
        switch self {
        case .deepseek: return "sparkles"
        case .openai: return "bolt.fill"
        case .gemini: return "wand.and.stars"
        case .claude: return "brain"
        case .custom: return "server.rack"
        case .agyCLI: return "terminal.fill"
        case .claudeCLI: return "chevron.left.forwardslash.chevron.right"
        case .codexCLI: return "apple.terminal"
        }
    }

    var accentColor: Color {
        switch self {
        case .deepseek: return Color(red: 0.30, green: 0.56, blue: 1.0)
        case .openai: return Color(red: 0.16, green: 0.78, blue: 0.62)
        case .gemini: return Color(red: 0.54, green: 0.45, blue: 1.0)
        case .claude: return Color(red: 0.90, green: 0.53, blue: 0.32)
        case .custom: return Color(red: 0.65, green: 0.70, blue: 0.78)
        case .agyCLI: return Color(red: 0.36, green: 0.78, blue: 1.0)
        case .claudeCLI: return Color(red: 0.95, green: 0.60, blue: 0.38)
        case .codexCLI: return Color(red: 0.25, green: 0.85, blue: 0.66)
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com/v1"
        case .openai: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .claude: return "https://api.anthropic.com/v1"
        case .custom: return "http://127.0.0.1:11434/v1"
        case .agyCLI, .claudeCLI, .codexCLI: return ""
        }
    }

    var envVarNames: [String] {
        switch self {
        case .deepseek: return ["DEEPSEEK_API_KEY"]
        case .openai: return ["OPENAI_API_KEY"]
        case .gemini: return ["GEMINI_API_KEY", "GOOGLE_API_KEY"]
        case .claude: return ["ANTHROPIC_API_KEY", "CLAUDE_API_KEY"]
        case .custom: return ["CUSTOM_LLM_API_KEY", "OPENROUTER_API_KEY"]
        case .agyCLI, .claudeCLI, .codexCLI: return []
        }
    }

    var externalConfigPaths: [String] {
        switch self {
        case .deepseek: return ["~/.config/deepseek/config.json"]
        case .openai: return ["~/.config/openai/config.json"]
        case .gemini: return ["~/.config/gemini/config.json"]
        case .claude: return ["~/.config/anthropic/config.json", "~/.config/claude/config.json"]
        case .custom, .agyCLI, .claudeCLI, .codexCLI: return []
        }
    }

    var builtInModels: [String] {
        switch self {
        case .deepseek:
            return ["deepseek-flash", "deepseek-v4-pro"]
        case .openai:
            return ["gpt-6-luna", "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra"]
        case .gemini:
            return ["gemini-3.8-flash", "gemini-3.5-flash-lite", "gemini-4-neon", "gemini-3.1-pro-preview"]
        case .claude:
            return ["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5", "claude-fable-5-2"]
        case .custom:
            return ["llama3.3", "qwen2.5:14b", "deepseek-r1:14b"]
        case .agyCLI:
            return [
                "gemini-4-neon-medium",
                "gemini-4-neon-high",
                "gemini-4-neon-xhigh",
                "gemini-4-hydrogen-medium",
                "gemini-4-carbon-high",
                "claude-sonnet-5-5-medium",
                "claude-opus-5-5-medium",
                "claude-opus-5-5-high"
            ]
        case .claudeCLI:
            return ["sonnet", "opus", "haiku", "claude-sonnet-5-5", "claude-opus-5-5", "claude-haiku-5-5", "claude-fable-5-2"]
        case .codexCLI:
            return ["default", "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra", "gpt-6-luna"]
        }
    }

    var defaultFastModel: String {
        switch self {
        case .agyCLI: return "gemini-4-hydrogen-medium"
        case .codexCLI: return "gpt-6.2-sol"
        default: return builtInModels.first ?? ""
        }
    }

    var defaultDeepModel: String {
        switch self {
        case .deepseek: return "deepseek-v4-pro"
        case .openai: return "gpt-6.2-astra"
        case .gemini: return "gemini-4-neon"
        case .claude: return "claude-opus-5-5"
        case .custom: return builtInModels.first ?? "llama3.3"
        case .agyCLI: return "gemini-4-neon-high"
        case .claudeCLI: return "claude-opus-5-5"
        case .codexCLI: return "gpt-6.2-astra"
        }
    }

    var requiresAPIKey: Bool {
        !isCLI && self != .custom
    }

    var supportsVision: Bool {
        true
    }
}

enum AITaskRole: String, CaseIterable, Codable, Identifiable {
    case quickAsk
    case vision
    case clipboard
    case deep

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quickAsk: return LT("Быстрый запрос и действия")
        case .vision: return LT("Файлы, картинки и скрины")
        case .clipboard: return LT("Текст и буфер обмена")
        case .deep: return LT("Сложные задачи («Глубже»)")
        }
    }

    var subtitle: String {
        switch self {
        case .quickAsk: return LT("Спроси Пикси, голос и вызов инструментов (таймеры, Напоминания, музыка)")
        case .vision: return LT("Умный дроп на питомца и кнопка ✨ в Полке")
        case .clipboard: return LT("Хоткей ⌃⌥E: объяснить, перевести или набросать ответ")
        case .deep: return LT("Когда включён тумблер «Глубже» в окне запроса")
        }
    }

    var symbol: String {
        switch self {
        case .quickAsk: return "bolt.horizontal.circle"
        case .vision: return "photo.on.rectangle.angled"
        case .clipboard: return "doc.text.magnifyingglass"
        case .deep: return "brain.head.profile"
        }
    }
}

enum AISTTProvider: String, CaseIterable, Codable, Identifiable {
    case appleSpeech
    case openai
    case deepseek

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleSpeech: return LT("Apple Speech (локально, бесплатно)")
        case .openai: return "OpenAI Whisper / Transcribe"
        case .deepseek: return "DeepSeek ASR"
        }
    }
}

struct AIProviderSettings: Codable, Equatable {
    var apiKey: String = ""
    var baseURL: String = ""
    var fetchedModels: [String] = []
}

struct AIRouteBinding: Codable, Equatable {
    var provider: AIProviderKind
    var model: String
}

enum AIComputerAccessMode: String, CaseIterable, Codable, Identifiable {
    case restricted
    case confirmDangerous
    case unrestricted

    var id: String { rawValue }

    var isFullAccess: Bool { self != .restricted }

    var maxToolSteps: Int { isFullAccess ? 16 : 8 }

    var title: String {
        switch self {
        case .restricted: return LT("Ограниченный (Шлюз + MCP)")
        case .confirmDangerous: return LT("Полный (подтверждать опасное)")
        case .unrestricted: return LT("Без ограничений (всё сразу)")
        }
    }

    var shortBadge: String {
        switch self {
        case .restricted: return LT("Огр.")
        case .confirmDangerous: return LT("Полный")
        case .unrestricted: return LT("Всё")
        }
    }

    var subtitle: String {
        switch self {
        case .restricted:
            return LT("Только встроенные команды Пикси, Шлюз Mac (одобренные папки) и подключённые MCP-серверы")
        case .confirmDangerous:
            return LT("Shell, любые файлы, AppleScript, запуск приложений и экран. Опасные команды (удаление, sudo, системные пути) спрашивают разрешение")
        case .unrestricted:
            return LT("Полный доступ к Mac без подтверждений — любые команды, файлы и скрипты выполняются сразу")
        }
    }

    var symbol: String {
        switch self {
        case .restricted: return "lock.shield"
        case .confirmDangerous: return "bolt.shield.fill"
        case .unrestricted: return "flame.fill"
        }
    }

    var tint: Color {
        switch self {
        case .restricted: return .secondary
        case .confirmDangerous: return .orange
        case .unrestricted: return .red
        }
    }
}

struct AIBrainConfig: Codable, Equatable {
    var providers: [String: AIProviderSettings] = [:]
    var defaultRoute: AIRouteBinding = AIRouteBinding(provider: .deepseek, model: "deepseek-flash")
    var taskRoutes: [String: AIRouteBinding] = [:]
    var sttProvider: AISTTProvider = .appleSpeech
    var sttLocale: String = "ru-RU"
    var autoSpeakReplies: Bool = false
    var autoSpeakVoiceQueries: Bool = true
    var smartDropAutoAnalyze: Bool = false
    var enableGatewayTools: Bool = true
    var computerAccessMode: AIComputerAccessMode = .restricted
    var customSystemPrompt: String = ""
    var agentHooksEnabled: Bool = true
    var agentHooksMagSafe: Bool = true
    var agentHooksSound: Bool = true

    init() {}

    private enum CodingKeys: String, CodingKey {
        case providers, defaultRoute, taskRoutes, sttProvider, sttLocale
        case autoSpeakReplies, autoSpeakVoiceQueries, smartDropAutoAnalyze
        case enableGatewayTools, computerAccessMode, customSystemPrompt
        case agentHooksEnabled, agentHooksMagSafe, agentHooksSound
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        providers = try c.decodeIfPresent([String: AIProviderSettings].self, forKey: .providers) ?? [:]
        defaultRoute = try c.decodeIfPresent(AIRouteBinding.self, forKey: .defaultRoute) ?? AIRouteBinding(provider: .deepseek, model: "deepseek-flash")
        taskRoutes = try c.decodeIfPresent([String: AIRouteBinding].self, forKey: .taskRoutes) ?? [:]
        sttProvider = try c.decodeIfPresent(AISTTProvider.self, forKey: .sttProvider) ?? .appleSpeech
        sttLocale = try c.decodeIfPresent(String.self, forKey: .sttLocale) ?? "ru-RU"
        autoSpeakReplies = try c.decodeIfPresent(Bool.self, forKey: .autoSpeakReplies) ?? false
        autoSpeakVoiceQueries = try c.decodeIfPresent(Bool.self, forKey: .autoSpeakVoiceQueries) ?? true
        smartDropAutoAnalyze = try c.decodeIfPresent(Bool.self, forKey: .smartDropAutoAnalyze) ?? false
        enableGatewayTools = try c.decodeIfPresent(Bool.self, forKey: .enableGatewayTools) ?? true
        computerAccessMode = try c.decodeIfPresent(AIComputerAccessMode.self, forKey: .computerAccessMode) ?? .restricted
        customSystemPrompt = try c.decodeIfPresent(String.self, forKey: .customSystemPrompt) ?? ""
        agentHooksEnabled = try c.decodeIfPresent(Bool.self, forKey: .agentHooksEnabled) ?? true
        agentHooksMagSafe = try c.decodeIfPresent(Bool.self, forKey: .agentHooksMagSafe) ?? true
        agentHooksSound = try c.decodeIfPresent(Bool.self, forKey: .agentHooksSound) ?? true
    }
}

enum AIKeySource: Equatable {
    case stored
    case configFile(String)
    case environment(String)
    case none

    var badgeText: String {
        switch self {
        case .stored: return LT("Ключ сохранён")
        case .configFile(let p): return L("Из \(p)", "From \(p)")
        case .environment(let v): return "ENV \(v)"
        case .none: return LT("Нет ключа")
        }
    }

    var isConfigured: Bool {
        if case .none = self { return false }
        return true
    }
}

enum AIQuickContext: Equatable {
    case plain
    case clipboard(text: String, sourceLabel: String)
    case shelfItem(PetShelfItem)
}

struct AIHistoryEntry: Identifiable, Equatable {
    let id = UUID()
    let prompt: String
    let reply: String
    let routeLabel: String
    let toolSummaries: [String]
    let at: Date
}

@MainActor
final class AIConfigStore: ObservableObject {
    static let shared = AIConfigStore()

    @Published var config: AIBrainConfig = AIBrainConfig()
    @Published var history: [AIHistoryEntry] = []
    private var externalKeyCache: [AIProviderKind: (key: String, source: AIKeySource)] = [:]
    private var cliBinaryCache: [AIProviderKind: String] = [:]

    static var configURL: URL {
        CompanionRuntime.primaryDir.appendingPathComponent("ai-config.json")
    }

    private init() {
        refreshExternalKeysCache()
        refreshCLIBinaryCache()
        load()
        pickSensibleDefaultIfUnconfigured()
    }

    func refreshCLIBinaryCache() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let envPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        let searchDirs = [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.bun/bin"
        ] + envPaths

        var found: [AIProviderKind: String] = [:]
        for provider in AIProviderKind.allCases where provider.isCLI {
            guard let binName = provider.cliBinaryName else { continue }
            for dir in searchDirs {
                let candidate = "\(dir)/\(binName)"
                if fm.isExecutableFile(atPath: candidate) {
                    found[provider] = candidate
                    break
                }
            }
        }
        cliBinaryCache = found
    }

    func resolveCLIBinary(for provider: AIProviderKind) -> String? {
        guard provider.isCLI else { return nil }
        let custom = settings(for: provider).baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            let expanded = (custom as NSString).expandingTildeInPath
            if FileManager.default.isExecutableFile(atPath: expanded) {
                return expanded
            }
        }
        return cliBinaryCache[provider]
    }

    func refreshExternalKeysCache() {
        var next: [AIProviderKind: (key: String, source: AIKeySource)] = [:]
        for provider in AIProviderKind.allCases {
            var found: (String, AIKeySource)?
            for path in provider.externalConfigPaths {
                let expanded = (path as NSString).expandingTildeInPath
                if let data = try? Data(contentsOf: URL(fileURLWithPath: expanded)),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    for keyName in ["api_key", "apiKey", "key", "token"] {
                        if let val = obj[keyName] as? String {
                            let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                found = (trimmed, .configFile(path))
                                break
                            }
                        }
                    }
                }
                if found != nil { break }
            }
            if found == nil {
                for envName in provider.envVarNames {
                    if let val = ProcessInfo.processInfo.environment[envName]?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !val.isEmpty {
                        found = (val, .environment(envName))
                        break
                    }
                }
            }
            if let found { next[provider] = found }
        }
        externalKeyCache = next
    }

    func load() {
        guard let data = try? Data(contentsOf: Self.configURL),
              let decoded = try? JSONDecoder().decode(AIBrainConfig.self, from: data) else {
            return
        }
        config = decoded
    }

    func save() {
        let dir = CompanionRuntime.primaryDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(config) else { return }
        let url = Self.configURL
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func settings(for provider: AIProviderKind) -> AIProviderSettings {
        config.providers[provider.rawValue] ?? AIProviderSettings()
    }

    func updateSettings(for provider: AIProviderKind, _ mutate: (inout AIProviderSettings) -> Void) {
        var s = settings(for: provider)
        mutate(&s)
        config.providers[provider.rawValue] = s
        save()
    }

    func effectiveBaseURL(for provider: AIProviderKind) -> String {
        let custom = settings(for: provider).baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = custom.isEmpty ? provider.defaultBaseURL : custom
        return raw.hasSuffix("/") ? String(raw.dropLast()) : raw
    }

    func resolveAPIKey(for provider: AIProviderKind) -> (key: String?, source: AIKeySource) {
        let stored = settings(for: provider).apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stored.isEmpty {
            return (stored, .stored)
        }
        if let cached = externalKeyCache[provider] {
            return (cached.key, cached.source)
        }
        return (nil, .none)
    }

    func isProviderReady(_ provider: AIProviderKind) -> Bool {
        if provider.isCLI {
            return resolveCLIBinary(for: provider) != nil
        }
        if !provider.requiresAPIKey {
            return !effectiveBaseURL(for: provider).isEmpty
        }
        return resolveAPIKey(for: provider).source.isConfigured
    }

    var anyProviderReady: Bool {
        AIProviderKind.allCases.contains { provider in
            if provider == .custom {
                let s = settings(for: .custom)
                return !s.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !s.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return isProviderReady(provider)
        }
    }

    func availableModels(for provider: AIProviderKind) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for m in provider.builtInModels + settings(for: provider).fetchedModels {
            let clean = m.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty, seen.insert(clean).inserted {
                result.append(clean)
            }
        }
        return result
    }

    func routeOverride(for role: AITaskRole) -> AIRouteBinding? {
        config.taskRoutes[role.rawValue]
    }

    func setRouteOverride(_ binding: AIRouteBinding?, for role: AITaskRole) {
        if let binding {
            config.taskRoutes[role.rawValue] = binding
        } else {
            config.taskRoutes.removeValue(forKey: role.rawValue)
        }
        save()
    }

    func resolvedRoute(for role: AITaskRole) -> AIRouteBinding {
        if let override = config.taskRoutes[role.rawValue],
           !override.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return override
        }
        if role == .deep {
            let p = config.defaultRoute.provider
            return AIRouteBinding(provider: p, model: p.defaultDeepModel)
        }
        return config.defaultRoute
    }

    func recordHistory(prompt: String, reply: String, route: AIRouteBinding, toolSummaries: [String]) {
        let entry = AIHistoryEntry(
            prompt: prompt,
            reply: reply,
            routeLabel: "\(route.provider.shortName) · \(route.model)",
            toolSummaries: toolSummaries,
            at: Date()
        )
        history.insert(entry, at: 0)
        if history.count > 20 {
            history = Array(history.prefix(20))
        }
    }

    private func pickSensibleDefaultIfUnconfigured() {
        // If no stored config file exists yet, default to whichever provider already has a key on this Mac.
        guard !FileManager.default.fileExists(atPath: Self.configURL.path) else { return }
        for provider in [AIProviderKind.deepseek, .gemini, .openai, .claude] {
            if isProviderReady(provider) {
                config.defaultRoute = AIRouteBinding(provider: provider, model: provider.defaultFastModel)
                return
            }
        }
    }
}
