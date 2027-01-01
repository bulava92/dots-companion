import AppKit
import CryptoKit
import Foundation

// MARK: - Models

enum AIMCPTransport: String, Codable, CaseIterable, Identifiable {
    case http
    case stdio

    var id: String { rawValue }

    var title: String {
        switch self {
        case .http: return "HTTP"
        case .stdio: return "Stdio"
        }
    }

    var symbol: String {
        switch self {
        case .http: return "globe"
        case .stdio: return "terminal"
        }
    }
}

enum AIMCPToolMode: String, Codable, CaseIterable, Identifiable {
    case auto
    case direct
    case compact

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return LT("Авто (≤ 25 напрямую)")
        case .direct: return LT("Напрямую")
        case .compact: return LT("Компактно (поиск)")
        }
    }
}

struct AIMCPServerConfig: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString.lowercased()
    var name: String = ""
    var enabled: Bool = true
    var transport: AIMCPTransport = .http

    // HTTP (Streamable HTTP)
    var url: String = ""
    var bearerToken: String = ""
    var headers: [String: String] = [:]

    // Stdio (local process)
    var command: String = ""
    var args: [String] = []
    var env: [String: String] = [:]
    var workingDirectory: String = ""

    // Tool filtering & exposure
    var selectedToolsOnly: Bool = false
    var enabledTools: [String] = []
    var disabledTools: [String] = []
    var toolMode: AIMCPToolMode = .auto

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        switch transport {
        case .http:
            return URL(string: url)?.host ?? (url.isEmpty ? "MCP HTTP" : url)
        case .stdio:
            return command.isEmpty ? "MCP Stdio" : command
        }
    }

    var endpointSummary: String {
        switch transport {
        case .http:
            return url.trimmingCharacters(in: .whitespacesAndNewlines)
        case .stdio:
            let parts = ([command] + args).filter { !$0.isEmpty }
            return parts.joined(separator: " ")
        }
    }

    func isToolEnabled(_ toolName: String) -> Bool {
        if selectedToolsOnly {
            return enabledTools.contains(toolName)
        }
        return !disabledTools.contains(toolName)
    }

    mutating func setToolEnabled(_ toolName: String, enabled: Bool) {
        if selectedToolsOnly {
            if enabled {
                if !enabledTools.contains(toolName) { enabledTools.append(toolName) }
            } else {
                enabledTools.removeAll { $0 == toolName }
            }
        } else {
            if enabled {
                disabledTools.removeAll { $0 == toolName }
            } else if !disabledTools.contains(toolName) {
                disabledTools.append(toolName)
            }
        }
    }

    mutating func enableAllTools() {
        selectedToolsOnly = false
        disabledTools = []
        enabledTools = []
    }

    mutating func disableAllTools() {
        selectedToolsOnly = true
        enabledTools = []
        disabledTools = []
    }

    mutating func setTools(_ names: [String], enabled: Bool, allToolNames: [String]) {
        if selectedToolsOnly {
            var set = Set(enabledTools)
            if enabled {
                set.formUnion(names)
            } else {
                set.subtract(names)
            }
            enabledTools = Array(set).sorted()
        } else {
            var disabled = Set(disabledTools)
            if enabled {
                disabled.subtract(names)
            } else {
                disabled.formUnion(names)
            }
            if disabled.count >= allToolNames.count && !allToolNames.isEmpty {
                disableAllTools()
            } else {
                disabledTools = Array(disabled).sorted()
            }
        }
    }
}

struct AIMCPToolRecord: Codable, Identifiable, Equatable {
    var name: String
    var description: String
    var inputSchemaJSON: Data

    var id: String { name }

    var inputSchemaObject: [String: Any] {
        guard let raw = (try? JSONSerialization.jsonObject(with: inputSchemaJSON)) as? [String: Any] else {
            return ["type": "object", "properties": [String: Any]()]
        }
        return AIMCPManager.normalizeInputSchema(raw)
    }
}

struct AIMCPServerCache: Codable, Equatable {
    var tools: [AIMCPToolRecord] = []
    var instructions: String = ""
    var serverInfoName: String = ""
    var serverInfoVersion: String = ""
    var fetchedAt: TimeInterval = 0
}

struct AIMCPServerRuntimeStatus: Equatable {
    var isRefreshing: Bool = false
    var isStdioRunning: Bool = false
    var lastError: String? = nil
    var lastCheckedAt: TimeInterval? = nil
}

struct AIMCPToolExposure {
    static let empty = AIMCPToolExposure(
        definitions: [],
        directLookup: [:],
        compactServerIDs: [],
        systemPromptFragment: ""
    )

    let definitions: [AIToolDefinition]
    let directLookup: [String: (serverID: String, toolName: String)]
    let compactServerIDs: [String]
    let systemPromptFragment: String
}

enum AIMCPError: LocalizedError {
    case invalidURL(String)
    case httpStatus(Int, String)
    case rpcError(Int, String)
    case invalidResponse(String)
    case processLaunchFailed(String)
    case processExited(String)
    case timedOut(String)
    case serverNotFound(String)
    case toolDisabled(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return L("Некорректный URL: \(raw)", "Invalid URL: \(raw)")
        case .httpStatus(let code, let body):
            let clipped = String(body.prefix(180)).trimmingCharacters(in: .whitespacesAndNewlines)
            return clipped.isEmpty ? "HTTP \(code)" : "HTTP \(code): \(clipped)"
        case .rpcError(let code, let msg):
            return "MCP \(code): \(msg)"
        case .invalidResponse(let detail):
            return detail
        case .processLaunchFailed(let detail):
            return L("Не удалось запустить процесс: \(detail)", "Failed to launch process: \(detail)")
        case .processExited(let detail):
            return L("Процесс завершился: \(detail)", "Process exited: \(detail)")
        case .timedOut(let detail):
            return L("Таймаут MCP: \(detail)", "MCP timed out: \(detail)")
        case .serverNotFound(let name):
            return L("MCP-сервер не найден: \(name)", "MCP server not found: \(name)")
        case .toolDisabled(let name):
            return L("Инструмент отключён: \(name)", "Tool is disabled: \(name)")
        }
    }
}

// MARK: - JSON Importer

enum AIMCPConfigImporter {
    static func parse(_ rawText: String) throws -> [AIMCPServerConfig] {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            throw AIMCPError.invalidResponse(LT("Вставь JSON с настройками MCP"))
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIMCPError.invalidResponse(LT("Ожидается JSON-объект"))
        }

        if let map = (root["mcpServers"] as? [String: Any]) ?? (root["servers"] as? [String: Any]) {
            return parseServerMap(map)
        }
        if root["url"] != nil || root["serverUrl"] != nil || root["httpUrl"] != nil || root["command"] != nil {
            let name = (root["name"] as? String) ?? ""
            if let single = parseSingle(name: name, dict: root) {
                return [single]
            }
        }
        let parsed = parseServerMap(root)
        guard !parsed.isEmpty else {
            throw AIMCPError.invalidResponse(LT("Не найдено ни одного MCP-сервера в JSON"))
        }
        return parsed
    }

    private static func parseServerMap(_ map: [String: Any]) -> [AIMCPServerConfig] {
        var result: [AIMCPServerConfig] = []
        for key in map.keys.sorted() {
            guard let dict = map[key] as? [String: Any] else { continue }
            if let cfg = parseSingle(name: key, dict: dict) {
                result.append(cfg)
            }
        }
        return result
    }

    private static func parseSingle(name: String, dict: [String: Any]) -> AIMCPServerConfig? {
        let rawURL = (dict["url"] as? String)
            ?? (dict["serverUrl"] as? String)
            ?? (dict["httpUrl"] as? String)
            ?? (dict["endpoint"] as? String)
        let rawCommand = dict["command"] as? String

        var cfg = AIMCPServerConfig()
        cfg.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.enabled = (dict["disabled"] as? Bool) == true ? false : ((dict["enabled"] as? Bool) ?? true)

        if let rawURL, !rawURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cfg.transport = .http
            cfg.url = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
            var headers: [String: String] = [:]
            if let rawHeaders = dict["headers"] as? [String: Any] {
                for (k, v) in rawHeaders {
                    let val = "\(v)"
                    if k.lowercased() == "authorization", val.lowercased().hasPrefix("bearer ") {
                        cfg.bearerToken = String(val.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
                    } else {
                        headers[k] = val
                    }
                }
            }
            if let tok = (dict["bearerToken"] as? String) ?? (dict["token"] as? String), !tok.isEmpty {
                cfg.bearerToken = tok.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            cfg.headers = headers
            return cfg
        }

        if let rawCommand, !rawCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cfg.transport = .stdio
            cfg.command = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            if let args = dict["args"] as? [Any] {
                cfg.args = args.map { "\($0)" }
            }
            if let rawEnv = dict["env"] as? [String: Any] {
                var env: [String: String] = [:]
                for (k, v) in rawEnv { env[k] = "\(v)" }
                cfg.env = env
            }
            cfg.workingDirectory = (dict["cwd"] as? String) ?? (dict["workingDirectory"] as? String) ?? ""
            return cfg
        }

        return nil
    }
}

// MARK: - Manager

@MainActor
final class AIMCPManager: ObservableObject {
    static let shared = AIMCPManager()
    static let autoCompactThreshold = 25
    static let globalDirectToolCap = 80

    @Published var servers: [AIMCPServerConfig] = []
    @Published var caches: [String: AIMCPServerCache] = [:]
    @Published var runtimeStatus: [String: AIMCPServerRuntimeStatus] = [:]

    private let httpSession = AIMCPHTTPSession()
    private var stdioSessions: [String: AIMCPStdioSession] = [:]
    private var termObserver: NSObjectProtocol?

    static var serversURL: URL {
        CompanionRuntime.primaryDir.appendingPathComponent("mcp-servers.json")
    }

    static var cacheURL: URL {
        CompanionRuntime.primaryDir.appendingPathComponent("mcp-tools-cache.json")
    }

    private init() {
        loadFromDisk()
        termObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stopAllStdioSessions()
            }
        }
    }

    var enabledServerCount: Int {
        servers.filter(\.enabled).count
    }

    var activeStdioCount: Int {
        runtimeStatus.values.filter(\.isStdioRunning).count
    }

    func status(for serverID: String) -> AIMCPServerRuntimeStatus {
        runtimeStatus[serverID] ?? AIMCPServerRuntimeStatus()
    }

    func cache(for serverID: String) -> AIMCPServerCache {
        caches[serverID] ?? AIMCPServerCache()
    }

    func enabledTools(for server: AIMCPServerConfig) -> [AIMCPToolRecord] {
        let all = caches[server.id]?.tools ?? []
        return all.filter { server.isToolEnabled($0.name) }
    }

    func isEffectiveCompact(for server: AIMCPServerConfig) -> Bool {
        switch server.toolMode {
        case .direct: return false
        case .compact: return true
        case .auto: return enabledTools(for: server).count > Self.autoCompactThreshold
        }
    }

    // MARK: - CRUD & Persistence

    func upsertServer(_ config: AIMCPServerConfig) {
        var cleaned = config
        if cleaned.id.isEmpty { cleaned.id = UUID().uuidString.lowercased() }
        if let idx = servers.firstIndex(where: { $0.id == cleaned.id }) {
            let old = servers[idx]
            servers[idx] = cleaned
            if old.transport == .stdio && (!cleaned.enabled || old.command != cleaned.command || old.args != cleaned.args || old.env != cleaned.env) {
                stopStdio(serverID: cleaned.id)
            }
            if old.transport == .http && (old.url != cleaned.url || old.bearerToken != cleaned.bearerToken || old.headers != cleaned.headers) {
                let id = cleaned.id
                Task { await httpSession.resetSession(for: id) }
            }
        } else {
            servers.append(cleaned)
        }
        saveServers()
    }

    func deleteServer(id: String) {
        stopStdio(serverID: id)
        Task { await httpSession.resetSession(for: id) }
        servers.removeAll { $0.id == id }
        caches.removeValue(forKey: id)
        runtimeStatus.removeValue(forKey: id)
        saveServers()
        saveCaches()
    }

    func setServerEnabled(id: String, enabled: Bool) {
        guard let idx = servers.firstIndex(where: { $0.id == id }) else { return }
        servers[idx].enabled = enabled
        if !enabled {
            stopStdio(serverID: id)
        }
        saveServers()
    }

    func updateServer(_ id: String, mutate: (inout AIMCPServerConfig) -> Void) {
        guard let idx = servers.firstIndex(where: { $0.id == id }) else { return }
        mutate(&servers[idx])
        saveServers()
    }

    func importServers(fromJSON text: String) throws -> [AIMCPServerConfig] {
        let imported = try AIMCPConfigImporter.parse(text)
        var addedOrUpdated: [AIMCPServerConfig] = []
        for incoming in imported {
            if let existingIdx = servers.firstIndex(where: { $0.displayName.lowercased() == incoming.displayName.lowercased() }) {
                var merged = incoming
                merged.id = servers[existingIdx].id
                merged.selectedToolsOnly = servers[existingIdx].selectedToolsOnly
                merged.enabledTools = servers[existingIdx].enabledTools
                merged.disabledTools = servers[existingIdx].disabledTools
                merged.toolMode = servers[existingIdx].toolMode
                servers[existingIdx] = merged
                addedOrUpdated.append(merged)
            } else {
                servers.append(incoming)
                addedOrUpdated.append(incoming)
            }
        }
        saveServers()
        return addedOrUpdated
    }

    private func loadFromDisk() {
        if let data = try? Data(contentsOf: Self.serversURL),
           let loaded = try? JSONDecoder().decode([AIMCPServerConfig].self, from: data) {
            servers = loaded
        }
        if let data = try? Data(contentsOf: Self.cacheURL),
           let loaded = try? JSONDecoder().decode([String: AIMCPServerCache].self, from: data) {
            caches = loaded
        }
    }

    private func saveServers() {
        writeProtectedJSON(servers, to: Self.serversURL)
    }

    private func saveCaches() {
        writeProtectedJSON(caches, to: Self.cacheURL)
    }

    private func writeProtectedJSON<T: Encodable>(_ value: T, to url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: - Refresh & Lifecycle

    func refreshTools(for serverID: String) async {
        guard let server = servers.first(where: { $0.id == serverID }) else { return }
        var st = status(for: serverID)
        st.isRefreshing = true
        st.lastError = nil
        runtimeStatus[serverID] = st

        do {
            let catalog: AIMCPServerCache
            switch server.transport {
            case .http:
                catalog = try await httpSession.fetchCatalog(server: server)
            case .stdio:
                let session = stdioSession(for: server)
                catalog = try await session.fetchCatalog()
                // Don't leave a stdio process alive if the server is disabled.
                if !server.enabled {
                    stopStdio(serverID: serverID)
                }
            }
            caches[serverID] = catalog
            saveCaches()
            var done = status(for: serverID)
            done.isRefreshing = false
            done.lastError = nil
            done.lastCheckedAt = Date().timeIntervalSince1970
            runtimeStatus[serverID] = done
        } catch {
            var failed = status(for: serverID)
            failed.isRefreshing = false
            failed.lastError = error.localizedDescription
            failed.lastCheckedAt = Date().timeIntervalSince1970
            runtimeStatus[serverID] = failed
        }
    }

    func stopStdio(serverID: String) {
        if let existing = stdioSessions.removeValue(forKey: serverID) {
            existing.stop()
        }
        var st = status(for: serverID)
        if st.isStdioRunning {
            st.isStdioRunning = false
            runtimeStatus[serverID] = st
        }
    }

    func stopAllStdioSessions() {
        let sessions = stdioSessions
        stdioSessions.removeAll()
        for (id, session) in sessions {
            session.stop()
            var st = status(for: id)
            st.isStdioRunning = false
            runtimeStatus[id] = st
        }
    }

    private func stdioSession(for server: AIMCPServerConfig) -> AIMCPStdioSession {
        if let existing = stdioSessions[server.id], existing.matches(server) {
            return existing
        }
        if let old = stdioSessions.removeValue(forKey: server.id) {
            old.stop()
        }
        let serverID = server.id
        let session = AIMCPStdioSession(config: server) { [weak self] running in
            Task { @MainActor [weak self] in
                guard let self else { return }
                var st = self.status(for: serverID)
                st.isStdioRunning = running
                self.runtimeStatus[serverID] = st
            }
        }
        stdioSessions[server.id] = session
        return session
    }

    // MARK: - LLM Tool Exposure & Execution

    func buildToolExposure(reservedNames: Set<String> = []) -> AIMCPToolExposure {
        let activeServers = servers.filter(\.enabled)
        guard !activeServers.isEmpty else { return .empty }

        var definitions: [AIToolDefinition] = []
        var directLookup: [String: (serverID: String, toolName: String)] = [:]
        var usedNames = reservedNames
        usedNames.insert("mcp_find_tools")
        usedNames.insert("mcp_run_tool")

        var compactServerIDs: [String] = []
        var serverLines: [String] = []
        var instructionBlocks: [String] = []

        for server in activeServers {
            let tools = enabledTools(for: server)
            guard !tools.isEmpty else { continue }

            let wantsCompact = isEffectiveCompact(for: server)
            let wouldExceedCap = (definitions.count + tools.count) > Self.globalDirectToolCap
            let useCompact = wantsCompact || wouldExceedCap

            if useCompact {
                compactServerIDs.append(server.id)
                serverLines.append("- \(server.displayName) (\(tools.count) tools; discover with mcp_find_tools and execute with mcp_run_tool)")
            } else {
                for tool in tools {
                    let exposedName = Self.allocateExposedName(
                        rawTool: tool.name,
                        serverSlug: server.displayName,
                        usedNames: &usedNames
                    )
                    directLookup[exposedName] = (server.id, tool.name)
                    let desc = tool.description.trimmingCharacters(in: .whitespacesAndNewlines)
                    let fullDesc = desc.isEmpty
                        ? "[\(server.displayName)] \(tool.name)"
                        : "[\(server.displayName)] \(String(desc.prefix(400)))"
                    definitions.append(AIToolDefinition(
                        name: exposedName,
                        description: fullDesc,
                        parameters: tool.inputSchemaObject
                    ))
                }
                serverLines.append("- \(server.displayName) (\(tools.count) direct tools)")
            }

            if let inst = caches[server.id]?.instructions.trimmingCharacters(in: .whitespacesAndNewlines), !inst.isEmpty {
                instructionBlocks.append("[\(server.displayName) MCP instructions]\n\(String(inst.prefix(1200)))")
            }
        }

        if !compactServerIDs.isEmpty {
            definitions.append(AIToolDefinition(
                name: "mcp_find_tools",
                description: "Search connected MCP servers for tools by keyword or intent. Returns exact server name, tool_name, description, and input_schema to pass into mcp_run_tool.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Keywords describing the needed operation"],
                        "server": ["type": "string", "description": "Optional MCP server name filter"],
                        "limit": ["type": "integer", "description": "Max results (default 8, max 20)"]
                    ],
                    "required": ["query"]
                ]
            ))
            definitions.append(AIToolDefinition(
                name: "mcp_run_tool",
                description: "Execute a tool on a connected MCP server discovered via mcp_find_tools.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "server": ["type": "string", "description": "Exact MCP server name"],
                        "tool_name": ["type": "string", "description": "Exact MCP tool name"],
                        "arguments": ["type": "object", "description": "JSON arguments matching the tool's input_schema"]
                    ],
                    "required": ["server", "tool_name"]
                ]
            ))
        }

        guard !definitions.isEmpty else { return .empty }

        var promptParts: [String] = []
        promptParts.append("Connected user MCP servers:\n" + serverLines.joined(separator: "\n"))
        if !instructionBlocks.isEmpty {
            promptParts.append(instructionBlocks.joined(separator: "\n\n"))
        }

        return AIMCPToolExposure(
            definitions: definitions,
            directLookup: directLookup,
            compactServerIDs: compactServerIDs,
            systemPromptFragment: promptParts.joined(separator: "\n\n")
        )
    }

    func executeTool(call: AIToolCallRequest, exposure: AIMCPToolExposure) async -> (output: String, summary: String)? {
        if call.name == "mcp_find_tools" {
            let query = (call.arguments["query"] as? String) ?? ""
            let serverFilter = (call.arguments["server"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let limit = max(1, min(20, (call.arguments["limit"] as? Int) ?? 8))
            let output = searchCachedTools(query: query, serverFilter: serverFilter, limit: limit)
            return (output, L("MCP поиск: \(query)", "MCP search: \(query)"))
        }

        if call.name == "mcp_run_tool" {
            let serverRef = ((call.arguments["server"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let toolName = ((call.arguments["tool_name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let args = (call.arguments["arguments"] as? [String: Any]) ?? [:]
            guard let server = resolveEnabledServer(matching: serverRef, toolName: toolName) else {
                let err = "{\"ok\":false,\"error\":\"server_not_found\",\"server\":\"\(serverRef)\"}"
                return (err, "MCP: \(toolName)")
            }
            return await invoke(server: server, toolName: toolName, arguments: args)
        }

        if let target = exposure.directLookup[call.name],
           let server = servers.first(where: { $0.id == target.serverID && $0.enabled }) {
            return await invoke(server: server, toolName: target.toolName, arguments: call.arguments)
        }

        return nil
    }

    private func invoke(server: AIMCPServerConfig, toolName: String, arguments: [String: Any]) async -> (output: String, summary: String) {
        guard server.isToolEnabled(toolName) else {
            return ("{\"ok\":false,\"error\":\"tool_disabled\"}", "\(server.displayName) · \(toolName)")
        }
        do {
            let output: String
            switch server.transport {
            case .http:
                output = try await httpSession.callTool(server: server, toolName: toolName, arguments: arguments)
            case .stdio:
                let session = stdioSession(for: server)
                output = try await session.callTool(toolName: toolName, arguments: arguments)
            }
            var st = status(for: server.id)
            st.lastError = nil
            runtimeStatus[server.id] = st
            return (output, "\(server.displayName) · \(toolName)")
        } catch {
            var st = status(for: server.id)
            st.lastError = error.localizedDescription
            runtimeStatus[server.id] = st
            return ("{\"ok\":false,\"error\":\(Self.jsonQuote(error.localizedDescription))}", "\(server.displayName) · \(toolName) !")
        }
    }

    private func resolveEnabledServer(matching ref: String, toolName: String) -> AIMCPServerConfig? {
        let enabled = servers.filter(\.enabled)
        if !ref.isEmpty {
            let needle = ref.lowercased()
            if let exact = enabled.first(where: { $0.id.lowercased() == needle || $0.displayName.lowercased() == needle }) {
                return exact
            }
            if let partial = enabled.first(where: { $0.displayName.lowercased().contains(needle) }) {
                return partial
            }
        }
        return enabled.first { server in
            enabledTools(for: server).contains(where: { $0.name == toolName })
        }
    }

    private func searchCachedTools(query: String, serverFilter: String?, limit: Int) -> String {
        let tokens = query
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber && $0 != "_" && $0 != "-" }
            .map(String.init)
            .filter { !$0.isEmpty }

        struct ScoredMatch {
            let score: Int
            let serverName: String
            let tool: AIMCPToolRecord
        }

        var matches: [ScoredMatch] = []
        let needleServer = serverFilter?.lowercased() ?? ""

        for server in servers where server.enabled {
            if !needleServer.isEmpty && !server.displayName.lowercased().contains(needleServer) && server.id.lowercased() != needleServer {
                continue
            }
            for tool in enabledTools(for: server) {
                let nameLower = tool.name.lowercased()
                let descLower = tool.description.lowercased()
                if tokens.isEmpty {
                    matches.append(ScoredMatch(score: 1, serverName: server.displayName, tool: tool))
                    continue
                }
                var score = 0
                for tok in tokens {
                    if nameLower == tok { score += 12 }
                    else if nameLower.contains(tok) { score += 6 }
                    if descLower.contains(tok) { score += 2 }
                }
                if score > 0 {
                    matches.append(ScoredMatch(score: score, serverName: server.displayName, tool: tool))
                }
            }
        }

        matches.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.tool.name < rhs.tool.name
        }

        let top = matches.prefix(limit).map { item -> [String: Any] in
            [
                "server": item.serverName,
                "tool_name": item.tool.name,
                "description": String(item.tool.description.prefix(320)),
                "input_schema": item.tool.inputSchemaObject
            ]
        }
        let payload: [String: Any] = [
            "total_matches": matches.count,
            "tools": top
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8)
        else { return "{\"tools\":[]}" }
        return String(text.prefix(12_000))
    }

    // MARK: - Schema Normalization & Gemini Sanitization

    nonisolated static func normalizeInputSchema(_ raw: [String: Any]) -> [String: Any] {
        var out = raw
        if (out["type"] as? String) == nil {
            out["type"] = "object"
        }
        if (out["type"] as? String) == "object" && out["properties"] == nil {
            out["properties"] = [String: Any]()
        }
        return out
    }

    nonisolated static func sanitizeSchemaForGemini(_ schema: [String: Any]) -> [String: Any] {
        let disallowed: Set<String> = [
            "$schema", "$id", "$ref", "$defs", "definitions",
            "additionalProperties", "default", "title", "examples",
            "minLength", "maxLength", "minimum", "maximum",
            "exclusiveMinimum", "exclusiveMaximum", "multipleOf",
            "pattern", "format", "uniqueItems", "minItems", "maxItems",
            "minProperties", "maxProperties", "const", "propertyNames"
        ]
        var out: [String: Any] = [:]

        for (key, value) in schema {
            if disallowed.contains(key) { continue }
            if key == "type" {
                if let arr = value as? [String] {
                    let nonNull = arr.filter { $0 != "null" }
                    out["type"] = nonNull.first ?? "string"
                    if arr.contains("null") { out["nullable"] = true }
                } else {
                    out["type"] = value
                }
            } else if key == "properties", let props = value as? [String: Any] {
                var cleanProps: [String: Any] = [:]
                for (propName, propVal) in props {
                    if let sub = propVal as? [String: Any] {
                        cleanProps[propName] = sanitizeSchemaForGemini(sub)
                    }
                }
                out["properties"] = cleanProps
            } else if key == "items", let sub = value as? [String: Any] {
                out["items"] = sanitizeSchemaForGemini(sub)
            } else if key == "anyOf" || key == "oneOf" || key == "allOf", let variants = value as? [[String: Any]] {
                let nonNull = variants.first { ($0["type"] as? String) != "null" } ?? variants.first
                if let nonNull {
                    for (sk, sv) in sanitizeSchemaForGemini(nonNull) where out[sk] == nil {
                        out[sk] = sv
                    }
                }
                if variants.contains(where: { ($0["type"] as? String) == "null" }) {
                    out["nullable"] = true
                }
            } else if key == "enum", let vals = value as? [Any] {
                let strings = vals.compactMap { $0 as? String }
                if !strings.isEmpty {
                    out["enum"] = strings
                }
            } else {
                out[key] = value
            }
        }

        if let constStr = schema["const"] as? String, out["enum"] == nil {
            out["enum"] = [constStr]
            if out["type"] == nil { out["type"] = "string" }
        } else if let constBool = schema["const"] as? Bool, out["type"] == nil {
            out["type"] = "boolean"
            let extra = "Must be \(constBool)."
            let desc = (out["description"] as? String) ?? ""
            out["description"] = desc.isEmpty ? extra : "\(desc) \(extra)"
        }

        if out["type"] == nil {
            out["type"] = out["properties"] != nil ? "object" : "string"
        }

        if (out["type"] as? String) == "object" {
            let props = (out["properties"] as? [String: Any]) ?? [:]
            if let req = out["required"] as? [String] {
                let validReq = req.filter { props[$0] != nil }
                if validReq.isEmpty {
                    out.removeValue(forKey: "required")
                } else {
                    out["required"] = validReq
                }
            }
            if props.isEmpty {
                out.removeValue(forKey: "properties")
            }
        }

        return out
    }

    private static func allocateExposedName(rawTool: String, serverSlug: String, usedNames: inout Set<String>) -> String {
        let cleanRaw = sanitizeIdentifier(rawTool)
        if !cleanRaw.isEmpty && cleanRaw.count <= 64 && !usedNames.contains(cleanRaw) {
            usedNames.insert(cleanRaw)
            return cleanRaw
        }
        let slug = sanitizeIdentifier(serverSlug).prefix(18)
        let base = "mcp_\(slug.isEmpty ? "srv" : String(slug))_\(cleanRaw.isEmpty ? "tool" : cleanRaw)"
        if base.count <= 64 && !usedNames.contains(base) {
            usedNames.insert(base)
            return base
        }
        let digest = SHA256.hash(data: Data("\(serverSlug)::\(rawTool)".utf8))
        let hash = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        let trimmed = String(base.prefix(55))
        let finalName = "\(trimmed)_\(hash)"
        usedNames.insert(finalName)
        return finalName
    }

    private static func sanitizeIdentifier(_ raw: String) -> String {
        let mapped = raw.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            let isAZ = (65...90).contains(v) || (97...122).contains(v)
            let isNum = (48...57).contains(v)
            if isAZ || isNum || scalar == "_" || scalar == "-" {
                return Character(scalar)
            }
            return "_"
        }
        return String(mapped).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }

    private static func jsonQuote(_ raw: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [raw]),
              let arrStr = String(data: data, encoding: .utf8),
              arrStr.count >= 2
        else { return "\"error\"" }
        return String(arrStr.dropFirst().dropLast())
    }
}
