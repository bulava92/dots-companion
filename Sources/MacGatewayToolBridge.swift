import AppKit
import Foundation

/// Streamable HTTP MCP bridge from Pixie AI tools to local DotsGateway (127.0.0.1:18766)
/// plus scoped Finder open/reveal inside approved file-aliases.json roots.
final class MacGatewayToolBridge {
    static let shared = MacGatewayToolBridge()

    private let endpoint = URL(string: "http://127.0.0.1:18766/mcp")!
    private let protocolVersion = "2025-11-25"
    private var cachedSessionID: String?

    private init() {}

    private func readToken(_ fileName: String) -> String? {
        let url = CompanionRuntime.gatewayDir.appendingPathComponent(fileName)
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }

    private func buildRequest(body: [String: Any], sessionID: String? = nil) -> URLRequest? {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let rich = readToken("mcp-rich-token") ?? readToken("mcp-token") {
            req.setValue("Bearer \(rich)", forHTTPHeaderField: "Authorization")
        }
        if let files = readToken("mcp-files-token") {
            req.setValue("Bearer \(files)", forHTTPHeaderField: "X-Alya-Files-Authorization")
        }
        if let music = readToken("mcp-music-token") {
            req.setValue("Bearer \(music)", forHTTPHeaderField: "X-Alya-Music-Authorization")
        }
        if let sessionID {
            req.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
            req.setValue(protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return req
    }

    private func ensureSession(using session: URLSession) async -> String? {
        if let existing = cachedSessionID { return existing }
        let initBody: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": [
                "protocolVersion": protocolVersion,
                "capabilities": [String: Any](),
                "clientInfo": ["name": "dots-companion", "version": "1.0"]
            ]
        ]
        guard let initReq = buildRequest(body: initBody),
              let (_, resp) = try? await session.data(for: initReq),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let sid = http.value(forHTTPHeaderField: "Mcp-Session-Id"),
              !sid.isEmpty
        else { return nil }

        let notifBody: [String: Any] = [
            "jsonrpc": "2.0",
            "method": "notifications/initialized",
            "params": [String: Any]()
        ]
        if let notifReq = buildRequest(body: notifBody, sessionID: sid) {
            _ = try? await session.data(for: notifReq)
        }
        cachedSessionID = sid
        return sid
    }

    func callMCP(tool: String, arguments: [String: Any]) async -> String {
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }

        for attempt in 0..<2 {
            guard let sid = await ensureSession(using: session) else {
                return "{\"ok\":false,\"error\":\"gateway_unavailable\"}"
            }
            let body: [String: Any] = [
                "jsonrpc": "2.0",
                "id": 2 + attempt,
                "method": "tools/call",
                "params": ["name": tool, "arguments": arguments]
            ]
            guard let req = buildRequest(body: body, sessionID: sid) else {
                return "{\"ok\":false,\"error\":\"invalid_request\"}"
            }
            do {
                let (data, resp) = try await session.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode == 400 || http.statusCode == 404 {
                    cachedSessionID = nil
                    if attempt == 0 { continue }
                }
                if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let res = obj["result"] as? [String: Any],
                   let content = res["content"] as? [[String: Any]],
                   let text = content.first?["text"] as? String {
                    return String(text.prefix(4000))
                }
                return String(data: data, encoding: .utf8).map { String($0.prefix(2000)) } ?? "{\"ok\":false}"
            } catch {
                cachedSessionID = nil
                if attempt == 0 { continue }
                return "{\"ok\":false,\"error\":\"\(error.localizedDescription)\"}"
            }
        }
        return "{\"ok\":false,\"error\":\"gateway_call_failed\"}"
    }

    // MARK: - High-level Mac tool actions

    func findFiles(root: String?, query: String) async -> String {
        let rid = UUID().uuidString.lowercased()
        let trimmedRoot = (root ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmedRoot.isEmpty || trimmedRoot == "all" {
            return await callMCP(tool: "file_search_all", arguments: ["requestID": rid, "query": query])
        }
        return await callMCP(tool: "file_search", arguments: ["requestID": rid, "alias": trimmedRoot, "query": query])
    }

    func musicControl(action: String) async -> String {
        let rid = UUID().uuidString.lowercased()
        let toolName: String
        switch action.lowercased() {
        case "play": toolName = "music_play"
        case "pause": toolName = "music_pause"
        case "next": toolName = "music_next"
        default: toolName = "music_status"
        }
        return await callMCP(tool: toolName, arguments: ["requestID": rid])
    }

    func remindersList(listName: String?, limit: Int) async -> String {
        let listsRaw = await callMCP(tool: "reminders_lists", arguments: ["requestID": UUID().uuidString.lowercased()])
        guard let data = listsRaw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = obj["data"] as? [String: Any],
              let lists = payload["lists"] as? [[String: Any]],
              !lists.isEmpty
        else {
            return listsRaw
        }
        let target: [String: Any]
        if let wanted = listName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !wanted.isEmpty,
           let matched = lists.first(where: { ($0["title"] as? String ?? "").lowercased().contains(wanted) }) {
            target = matched
        } else {
            target = lists[0]
        }
        guard let listID = target["listID"] as? String else { return listsRaw }
        return await callMCP(tool: "reminders_list_page", arguments: [
            "requestID": UUID().uuidString.lowercased(),
            "listID": listID,
            "limit": max(1, min(100, limit))
        ])
    }

    func remindersCreate(title: String, listName: String?, notes: String?) async -> String {
        let listsRaw = await callMCP(tool: "reminders_lists", arguments: ["requestID": UUID().uuidString.lowercased()])
        guard let data = listsRaw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = obj["data"] as? [String: Any],
              let lists = payload["lists"] as? [[String: Any]]
        else {
            return listsRaw
        }
        let writable = lists.filter { ($0["writable"] as? Bool) == true }
        let target: [String: Any]?
        if let wanted = listName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !wanted.isEmpty {
            target = writable.first(where: { ($0["title"] as? String ?? "").lowercased().contains(wanted) }) ?? writable.first
        } else {
            target = writable.first
        }
        guard let listID = target?["listID"] as? String else {
            return "{\"ok\":false,\"error\":\"no_writable_reminder_list\"}"
        }
        var args: [String: Any] = [
            "requestID": UUID().uuidString.lowercased(),
            "listID": listID,
            "title": title
        ]
        if let notes, !notes.isEmpty { args["notes"] = notes }
        return await callMCP(tool: "reminders_create", arguments: args)
    }

    func loadApprovedFileAliases() -> [String: String] {
        let url = CompanionRuntime.gatewayDir.appendingPathComponent("file-aliases.json")
        guard let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return map
    }

    @MainActor
    func openInFinder(root: String, relativePath: String?, reveal: Bool) -> (output: String, summary: String) {
        let key = root.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let aliases = loadApprovedFileAliases()
        guard let basePath = aliases[key] else {
            return ("{\"ok\":false,\"error\":\"root_not_approved\"}", L("Папка \(key) не разрешена", "Folder \(key) not approved"))
        }
        let baseURL = URL(fileURLWithPath: basePath).resolvingSymlinksInPath().standardizedFileURL
        let rawRel = (relativePath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        let targetURL: URL
        if rawRel.isEmpty {
            targetURL = baseURL
        } else {
            let parts = rawRel.split(separator: "/").map(String.init)
            if parts.contains("..") || parts.contains(".") || rawRel.contains("\0") {
                return ("{\"ok\":false,\"error\":\"invalid_path\"}", LT("Недопустимый путь"))
            }
            targetURL = baseURL.appendingPathComponent(rawRel).resolvingSymlinksInPath().standardizedFileURL
        }

        let basePrefix = baseURL.path.hasSuffix("/") ? baseURL.path : baseURL.path + "/"
        guard targetURL.path == baseURL.path || targetURL.path.hasPrefix(basePrefix) else {
            return ("{\"ok\":false,\"error\":\"outside_approved_root\"}", LT("Путь вне разрешённой папки"))
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: targetURL.path, isDirectory: &isDir) else {
            return ("{\"ok\":false,\"error\":\"not_found\",\"path\":\"\(rawRel)\"}", LT("Путь не найден"))
        }

        let displayName = targetURL.lastPathComponent
        if reveal && !isDir.boolValue {
            NSWorkspace.shared.activateFileViewerSelecting([targetURL])
            return ("{\"ok\":true,\"revealed\":\"\(targetURL.path)\"}", L("Показала в Finder: \(displayName)", "Revealed in Finder: \(displayName)"))
        }
        let opened = NSWorkspace.shared.open(targetURL)
        if opened {
            return ("{\"ok\":true,\"opened\":\"\(targetURL.path)\"}", L("Открыла: \(displayName)", "Opened: \(displayName)"))
        }
        return ("{\"ok\":false,\"error\":\"open_failed\"}", L("Не удалось открыть \(displayName)", "Failed to open \(displayName)"))
    }
}
