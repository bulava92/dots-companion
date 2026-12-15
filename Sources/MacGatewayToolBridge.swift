import AppKit
import Foundation

/// Streamable HTTP MCP bridge from Pixie AI tools to local DotsGateway (127.0.0.1:18766)
/// covering Apple Reminders (full CRUD/complete/move/delete), Apple Music, scoped Mac files,
/// audio diagnostics, and scoped Finder open/reveal inside approved file-aliases.json roots.
final class MacGatewayToolBridge {
    static let shared = MacGatewayToolBridge()

    private let endpoint = URL(string: "http://127.0.0.1:18766/mcp")!
    private let protocolVersion = "2025-11-25"
    private var cachedSessionID: String?

    private init() {}

    // MARK: - Tool Definitions & Dispatch

    static func toolDefinitions() -> [AIToolDefinition] {
        let roots = ["downloads", "documents", "desktop", "pictures", "music", "movies", "developer", "icloud"]
        return [
            AIToolDefinition(
                name: "mac_reminders_list",
                description: "List or search Apple Reminders on this Mac via DotsGateway. Returns list names and items with id, title, due, completed status.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "list_name": ["type": "string", "description": "Optional list name filter (omitted = all approved lists when searching, or default list)"],
                        "query": ["type": "string", "description": "Optional title search substring across approved lists"],
                        "limit": ["type": "integer", "description": "Max items per list (default 25, max 100)"]
                    ]
                ]
            ),
            AIToolDefinition(
                name: "mac_reminders_create",
                description: "Create a new Apple Reminder on this Mac via DotsGateway. Pass due_iso (ISO-8601 date or date-time) to schedule with notification alarm.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string"],
                        "list_name": ["type": "string", "description": "Optional target Reminders list name"],
                        "notes": ["type": "string"],
                        "due_iso": ["type": "string", "description": "Optional ISO-8601 due date (YYYY-MM-DD) or date-time (YYYY-MM-DDTHH:MM:SS or with timezone)"],
                        "priority": ["type": "integer", "description": "Optional priority 0..9 (1=high, 5=medium, 9=low)"]
                    ],
                    "required": ["title"]
                ]
            ),
            AIToolDefinition(
                name: "mac_reminders_complete",
                description: "Mark an Apple Reminder completed (or uncomplete/resume it if completed=false). Identify it by title_query (fuzzy substring match) or exact reminder_id.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "title_query": ["type": "string", "description": "Title or substring of the reminder to mark completed"],
                        "reminder_id": ["type": "string", "description": "Optional exact reminder ID from mac_reminders_list"],
                        "list_name": ["type": "string", "description": "Optional Reminders list name filter"],
                        "completed": ["type": "boolean", "description": "true to mark completed (default), false to resume/uncomplete"]
                    ]
                ]
            ),
            AIToolDefinition(
                name: "mac_reminders_update",
                description: "Update an existing Apple Reminder (rename, reschedule due_iso, clear due, edit/clear notes, change priority). Identify by title_query or reminder_id.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "title_query": ["type": "string", "description": "Current title or substring of the reminder to update"],
                        "reminder_id": ["type": "string", "description": "Optional exact reminder ID"],
                        "list_name": ["type": "string", "description": "Optional Reminders list name filter"],
                        "new_title": ["type": "string", "description": "New reminder title"],
                        "due_iso": ["type": "string", "description": "New ISO-8601 due date or date-time"],
                        "clear_due": ["type": "boolean", "description": "Set true to clear existing due date"],
                        "notes": ["type": "string", "description": "New notes text"],
                        "clear_notes": ["type": "boolean", "description": "Set true to clear existing notes"],
                        "priority": ["type": "integer", "description": "Optional priority 0..9"]
                    ]
                ]
            ),
            AIToolDefinition(
                name: "mac_reminders_move",
                description: "Move a standalone Apple Reminder to another writable Reminders list.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "title_query": ["type": "string", "description": "Title or substring of the reminder to move"],
                        "reminder_id": ["type": "string", "description": "Optional exact reminder ID"],
                        "list_name": ["type": "string", "description": "Optional source list name"],
                        "destination_list": ["type": "string", "description": "Target list name or ID"]
                    ],
                    "required": ["destination_list"]
                ]
            ),
            AIToolDefinition(
                name: "mac_reminders_delete",
                description: "Permanently delete a standalone Apple Reminder. Use ONLY when the user explicitly asks to delete/remove a reminder.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "title_query": ["type": "string", "description": "Title or substring of the reminder to delete"],
                        "reminder_id": ["type": "string", "description": "Optional exact reminder ID"],
                        "list_name": ["type": "string", "description": "Optional Reminders list name filter"]
                    ]
                ]
            ),
            AIToolDefinition(
                name: "mac_music",
                description: "Check status or control Apple Music playback on this Mac.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["status", "play", "pause", "next"]]
                    ],
                    "required": ["action"]
                ]
            ),
            AIToolDefinition(
                name: "mac_files_find",
                description: "Recursively search files and folders by name inside allowed folders on this Mac. Returns relative paths (folders end with /). Use root=\"all\" to search all allowed folders at once.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "root": ["type": "string", "enum": ["all"] + roots],
                        "query": ["type": "string"]
                    ],
                    "required": ["query"]
                ]
            ),
            AIToolDefinition(
                name: "mac_file_read",
                description: "Read a small local UTF-8 text file (up to 48 KiB) inside an approved folder on this Mac.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "root": ["type": "string", "enum": roots],
                        "path": ["type": "string", "description": "Relative file path inside root (from mac_files_find)"]
                    ],
                    "required": ["root", "path"]
                ]
            ),
            AIToolDefinition(
                name: "mac_file_metadata",
                description: "Read metadata (size, timestamps, local/iCloud status) for a file or folder inside an approved root.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "root": ["type": "string", "enum": roots],
                        "path": ["type": "string", "description": "Relative path inside root"]
                    ],
                    "required": ["root", "path"]
                ]
            ),
            AIToolDefinition(
                name: "mac_open_path",
                description: "Open a folder in Finder (or open/reveal a file) inside an allowed folder on this Mac. Pass the alias as root and the relative path returned by mac_files_find (or omit path to open the root folder itself).",
                parameters: [
                    "type": "object",
                    "properties": [
                        "root": ["type": "string", "enum": roots],
                        "path": ["type": "string", "description": "Relative path inside root (optional)"],
                        "reveal": ["type": "boolean", "description": "If true, reveal a file in Finder instead of opening it"]
                    ],
                    "required": ["root"]
                ]
            ),
            AIToolDefinition(
                name: "mac_diagnostics",
                description: "Read Mac audio output category or recent Music/audio diagnostic events via DotsGateway.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "kind": ["type": "string", "enum": ["audio_output", "recent_events"]],
                        "topic": ["type": "string", "enum": ["music", "audio", "music_network"]],
                        "window": ["type": "string", "enum": ["5m", "15m"]]
                    ],
                    "required": ["kind"]
                ]
            )
        ]
    }

    @MainActor
    func executeTool(_ call: AIToolCallRequest) async -> (output: String, summary: String)? {
        let args = call.arguments
        switch call.name {
        case "mac_reminders_list":
            let out = await remindersList(
                listName: args["list_name"] as? String,
                query: args["query"] as? String,
                limit: (args["limit"] as? Int) ?? 25
            )
            return (out, LT("Проверила Напоминания"))

        case "mac_reminders_create":
            let title = args["title"] as? String ?? ""
            let out = await remindersCreate(
                title: title,
                listName: args["list_name"] as? String,
                notes: args["notes"] as? String,
                dueISO: args["due_iso"] as? String,
                priority: args["priority"] as? Int
            )
            return (out, L("Напоминание: \(title)", "Reminder: \(title)"))

        case "mac_reminders_complete":
            let completed = (args["completed"] as? Bool) ?? true
            let query = args["title_query"] as? String
            let out = await remindersSetCompleted(
                titleQuery: query,
                reminderID: args["reminder_id"] as? String,
                listName: args["list_name"] as? String,
                completed: completed
            )
            let label = completed
                ? L("Выполнено: \(query ?? "напоминание")", "Completed: \(query ?? "reminder")")
                : L("Возобновлено: \(query ?? "напоминание")", "Resumed: \(query ?? "reminder")")
            return (out, label)

        case "mac_reminders_update":
            let query = args["title_query"] as? String
            let out = await remindersUpdate(
                titleQuery: query,
                reminderID: args["reminder_id"] as? String,
                listName: args["list_name"] as? String,
                newTitle: args["new_title"] as? String,
                dueISO: args["due_iso"] as? String,
                clearDue: (args["clear_due"] as? Bool) == true,
                notes: args["notes"] as? String,
                clearNotes: (args["clear_notes"] as? Bool) == true,
                priority: args["priority"] as? Int
            )
            return (out, L("Обновила напоминание", "Updated reminder"))

        case "mac_reminders_move":
            let dest = args["destination_list"] as? String ?? ""
            let out = await remindersMove(
                titleQuery: args["title_query"] as? String,
                reminderID: args["reminder_id"] as? String,
                listName: args["list_name"] as? String,
                destinationList: dest
            )
            return (out, L("Переместила напоминание → \(dest)", "Moved reminder → \(dest)"))

        case "mac_reminders_delete":
            let query = args["title_query"] as? String
            let out = await remindersDelete(
                titleQuery: query,
                reminderID: args["reminder_id"] as? String,
                listName: args["list_name"] as? String
            )
            return (out, L("Удалила напоминание", "Deleted reminder"))

        case "mac_music":
            let action = (args["action"] as? String ?? "status").lowercased()
            let out = await musicControl(action: action)
            return (out, "Apple Music (\(action))")

        case "mac_files_find":
            let root = (args["root"] as? String)?.lowercased() ?? "all"
            let query = args["query"] as? String ?? ""
            let out = await findFiles(root: root, query: query)
            let label = root == "all" ? LT("Поиск по файлам") : L("Поиск в \(root)", "Search in \(root)")
            return (out, label)

        case "mac_file_read":
            let root = (args["root"] as? String ?? "").lowercased()
            let path = args["path"] as? String ?? ""
            let out = await readTextFile(root: root, path: path)
            return (out, L("Прочитала файл: \(URL(fileURLWithPath: path).lastPathComponent)", "Read file: \(URL(fileURLWithPath: path).lastPathComponent)"))

        case "mac_file_metadata":
            let root = (args["root"] as? String ?? "").lowercased()
            let path = args["path"] as? String ?? ""
            let out = await fileMetadata(root: root, path: path)
            return (out, L("Инфо о файле: \(URL(fileURLWithPath: path).lastPathComponent)", "File info: \(URL(fileURLWithPath: path).lastPathComponent)"))

        case "mac_open_path":
            let root = args["root"] as? String ?? ""
            let path = args["path"] as? String
            let reveal = (args["reveal"] as? Bool) ?? false
            return openInFinder(root: root, relativePath: path, reveal: reveal)

        case "mac_diagnostics":
            let kind = (args["kind"] as? String ?? "audio_output").lowercased()
            let out = await diagnostics(
                kind: kind,
                topic: args["topic"] as? String,
                window: args["window"] as? String
            )
            return (out, L("Диагностика Mac", "Mac diagnostics"))

        default:
            return nil
        }
    }

    // MARK: - Streamable HTTP MCP Client

    private func readToken(_ fileName: String) -> String? {
        let url = CompanionRuntime.gatewayDir.appendingPathComponent(fileName)
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 20
        return URLSession(configuration: cfg)
    }

    private func buildRequest(body: [String: Any], sessionID: String? = nil) -> URLRequest? {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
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
        if let diag = readToken("mcp-diagnostics-token") {
            req.setValue("Bearer \(diag)", forHTTPHeaderField: "X-Alya-Diagnostics-Authorization")
        }
        if let del = readToken("mcp-chat-delete-token") {
            req.setValue("Bearer \(del)", forHTTPHeaderField: "X-Alya-Chat-Delete-Authorization")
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
                    return String(text.prefix(10_000))
                }
                return String(data: data, encoding: .utf8).map { String($0.prefix(4000)) } ?? "{\"ok\":false}"
            } catch {
                cachedSessionID = nil
                if attempt == 0 { continue }
                return "{\"ok\":false,\"error\":\"\(error.localizedDescription)\"}"
            }
        }
        return "{\"ok\":false,\"error\":\"gateway_call_failed\"}"
    }

    // MARK: - Reminders Helpers

    private struct ResolvedReminder {
        let listID: String
        let reminderID: String
        let revision: String
        let title: String
    }

    private enum ReminderLookupResult {
        case found(ResolvedReminder)
        case failed(String)
    }

    private func parseJSONObject(_ raw: String) -> [String: Any]? {
        guard let data = raw.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func extractReminderLists(from raw: String) -> [[String: Any]]? {
        guard let obj = parseJSONObject(raw) else { return nil }
        if let lists = obj["lists"] as? [[String: Any]] { return lists }
        if let payload = obj["data"] as? [String: Any],
           let lists = payload["lists"] as? [[String: Any]] { return lists }
        return nil
    }

    private func annotateGatewayPermissionError(_ raw: String) -> String {
        guard raw.contains("permissionRequired") else { return raw }
        return "{\"ok\":false,\"error\":\"permissionRequired\",\"app\":\"DotsGateway.app\",\"hint\":\"Grant Reminders access to DotsGateway.app (not Dots Companion) in System Settings -> Privacy & Security -> Reminders, then retry.\",\"raw\":\(raw)}"
    }

    private func parseDueObject(from dueISO: String?) -> (due: [String: Any], hasTime: Bool)? {
        guard let raw = dueISO?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let tzid = TimeZone.current.identifier

        if raw.count == 10, raw.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
            return (["kind": "date", "date": raw], false)
        }

        let isoWithFrac = ISO8601DateFormatter()
        isoWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]
        if let date = isoWithFrac.date(from: raw) ?? isoPlain.date(from: raw) {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = .current
            let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            if let y = c.year, let m = c.month, let d = c.day, let h = c.hour, let min = c.minute, let s = c.second {
                let dStr = String(format: "%04d-%02d-%02d", y, m, d)
                let tStr = String(format: "%02d:%02d:%02d", h, min, s)
                return (["kind": "local", "date": dStr, "time": tStr, "tzid": tzid], true)
            }
        }

        let normalized = raw.replacingOccurrences(of: " ", with: "T")
        let parts = normalized.split(separator: "T", maxSplits: 1).map(String.init)
        if parts.count == 2,
           parts[0].range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
            let timeRaw = String(parts[1].prefix(8))
            if timeRaw.range(of: #"^\d{2}:\d{2}:\d{2}$"#, options: .regularExpression) != nil {
                return (["kind": "local", "date": parts[0], "time": timeRaw, "tzid": tzid], true)
            }
            if timeRaw.count >= 5,
               String(timeRaw.prefix(5)).range(of: #"^\d{2}:\d{2}$"#, options: .regularExpression) != nil {
                return (["kind": "local", "date": parts[0], "time": "\(timeRaw.prefix(5)):00", "tzid": tzid], true)
            }
        }
        return nil
    }

    private func resolveReminder(
        titleQuery: String?,
        reminderID: String?,
        listName: String?,
        requireWritable: Bool,
        preferUncompleted: Bool? = nil
    ) async -> ReminderLookupResult {
        let listsRaw = await callMCP(tool: "reminders_lists", arguments: ["requestID": UUID().uuidString.lowercased()])
        guard let allLists = extractReminderLists(from: listsRaw) else {
            return .failed(annotateGatewayPermissionError(listsRaw))
        }
        var candidates = requireWritable ? allLists.filter { ($0["writable"] as? Bool) == true } : allLists
        if let wanted = listName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !wanted.isEmpty {
            let filtered = candidates.filter {
                ($0["title"] as? String ?? "").lowercased().contains(wanted)
                || ($0["id"] as? String ?? "").lowercased() == wanted
            }
            if !filtered.isEmpty { candidates = filtered }
        }
        guard !candidates.isEmpty else {
            return .failed("{\"ok\":false,\"error\":\"no_matching_reminder_list\"}")
        }

        let cleanID = reminderID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanQuery = titleQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if cleanID.isEmpty && cleanQuery.isEmpty {
            return .failed("{\"ok\":false,\"error\":\"provide_title_query_or_reminder_id\"}")
        }

        var scored: [(score: Int, item: ResolvedReminder)] = []
        let queryLower = cleanQuery.lowercased()
        let queryTokens = queryLower.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 2 }

        for list in candidates {
            guard let listID = (list["id"] as? String) ?? (list["listID"] as? String) else { continue }

            // Direct exact-ID lookup if reminderID is provided
            if !cleanID.isEmpty {
                let detRaw = await callMCP(tool: "reminders_get_details", arguments: [
                    "requestID": UUID().uuidString.lowercased(),
                    "listID": listID,
                    "reminderID": cleanID
                ])
                if let obj = parseJSONObject(detRaw),
                   let item = (obj["item"] as? [String: Any]) ?? ((obj["items"] as? [[String: Any]])?.first),
                   let rev = item["revision"] as? String, !rev.isEmpty {
                    let title = (item["title"] as? String) ?? ""
                    return .found(ResolvedReminder(listID: listID, reminderID: cleanID, revision: rev, title: title))
                }
                continue
            }

            // Search by title in this list (first exact substring via reminders_search, then fallback scan of page)
            var rawItems: [[String: Any]] = []
            let searchRaw = await callMCP(tool: "reminders_search", arguments: [
                "requestID": UUID().uuidString.lowercased(),
                "listID": listID,
                "query": cleanQuery,
                "limit": 50
            ])
            if let obj = parseJSONObject(searchRaw), let items = obj["items"] as? [[String: Any]], !items.isEmpty {
                rawItems = items
            } else {
                let pageRaw = await callMCP(tool: "reminders_list_page", arguments: [
                    "requestID": UUID().uuidString.lowercased(),
                    "listID": listID,
                    "limit": 100
                ])
                if let obj = parseJSONObject(pageRaw), let items = obj["items"] as? [[String: Any]] {
                    rawItems = items
                }
            }

            for item in rawItems {
                guard let id = item["id"] as? String,
                      let rev = item["revision"] as? String, !rev.isEmpty else { continue }
                let title = (item["title"] as? String) ?? ""
                let titleLower = title.lowercased()
                let isDone = (item["completed"] as? Bool) ?? (item["isCompleted"] as? Bool) ?? (item["completedEpoch"] != nil)

                var score = 0
                if titleLower == queryLower { score += 50 }
                else if titleLower.contains(queryLower) { score += 25 }
                else if !queryTokens.isEmpty {
                    let hits = queryTokens.filter { titleLower.contains($0) }.count
                    if hits > 0 { score += hits * 8 }
                }
                guard score > 0 else { continue }
                if let wantOpen = preferUncompleted {
                    if wantOpen && !isDone { score += 10 }
                    else if !wantOpen && isDone { score += 10 }
                }
                scored.append((score, ResolvedReminder(listID: listID, reminderID: id, revision: rev, title: title)))
            }
        }

        if let best = scored.max(by: { $0.score < $1.score })?.item {
            return .found(best)
        }
        return .failed("{\"ok\":false,\"error\":\"reminder_not_found\",\"query\":\"\(cleanQuery)\"}")
    }

    // MARK: - High-Level Reminders Actions

    func remindersList(listName: String?, query: String? = nil, limit: Int) async -> String {
        let listsRaw = await callMCP(tool: "reminders_lists", arguments: ["requestID": UUID().uuidString.lowercased()])
        guard let lists = extractReminderLists(from: listsRaw), !lists.isEmpty else {
            return annotateGatewayPermissionError(listsRaw)
        }
        let cleanQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let clampedLimit = max(1, min(100, limit))

        var targets = lists
        if let wanted = listName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !wanted.isEmpty {
            let matched = lists.filter { ($0["title"] as? String ?? "").lowercased().contains(wanted) }
            if !matched.isEmpty { targets = matched }
        } else if cleanQuery.isEmpty {
            targets = [lists[0]]
        }

        if targets.count == 1, let listID = (targets[0]["id"] as? String) ?? (targets[0]["listID"] as? String) {
            let toolName = cleanQuery.isEmpty ? "reminders_list_page" : "reminders_search"
            var args: [String: Any] = [
                "requestID": UUID().uuidString.lowercased(),
                "listID": listID,
                "limit": clampedLimit
            ]
            if !cleanQuery.isEmpty { args["query"] = cleanQuery }
            let res = await callMCP(tool: toolName, arguments: args)
            return annotateGatewayPermissionError(res)
        }

        var combined: [[String: Any]] = []
        for list in targets {
            guard let listID = (list["id"] as? String) ?? (list["listID"] as? String) else { continue }
            let toolName = cleanQuery.isEmpty ? "reminders_list_page" : "reminders_search"
            var args: [String: Any] = [
                "requestID": UUID().uuidString.lowercased(),
                "listID": listID,
                "limit": clampedLimit
            ]
            if !cleanQuery.isEmpty { args["query"] = cleanQuery }
            let raw = await callMCP(tool: toolName, arguments: args)
            if let obj = parseJSONObject(raw), let items = obj["items"] as? [[String: Any]] {
                for var item in items {
                    item["listTitle"] = list["title"]
                    combined.append(item)
                }
            }
        }
        let summary: [String: Any] = [
            "ok": true,
            "lists": lists.map { ["id": $0["id"] ?? "", "title": $0["title"] ?? "", "writable": $0["writable"] ?? false] },
            "items": combined
        ]
        if let data = try? JSONSerialization.data(withJSONObject: summary),
           let str = String(data: data, encoding: .utf8) {
            return String(str.prefix(10_000))
        }
        return listsRaw
    }

    func remindersCreate(
        title: String,
        listName: String?,
        notes: String?,
        dueISO: String? = nil,
        priority: Int? = nil
    ) async -> String {
        let listsRaw = await callMCP(tool: "reminders_lists", arguments: ["requestID": UUID().uuidString.lowercased()])
        guard let lists = extractReminderLists(from: listsRaw) else {
            return annotateGatewayPermissionError(listsRaw)
        }
        let writable = lists.filter { ($0["writable"] as? Bool) == true }
        let target: [String: Any]?
        if let wanted = listName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !wanted.isEmpty {
            target = writable.first(where: { ($0["title"] as? String ?? "").lowercased().contains(wanted) }) ?? writable.first
        } else {
            target = writable.first
        }
        guard let listID = (target?["id"] as? String) ?? (target?["listID"] as? String) else {
            return "{\"ok\":false,\"error\":\"no_writable_reminder_list\",\"hint\":\"Approve at least one writable Reminders list in Control Center -> Mac Gateway.\"}"
        }
        var args: [String: Any] = [
            "requestID": UUID().uuidString.lowercased(),
            "listID": listID,
            "title": title
        ]
        if let notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args["notes"] = notes
        }
        if let parsedDue = parseDueObject(from: dueISO) {
            args["due"] = parsedDue.due
            if parsedDue.hasTime {
                args["alarms"] = [["kind": "relative", "offsetSeconds": 0]]
            }
        }
        if let priority, (0...9).contains(priority) {
            args["priority"] = priority
        }
        let res = await callMCP(tool: "reminders_create", arguments: args)
        return annotateGatewayPermissionError(res)
    }

    func remindersSetCompleted(
        titleQuery: String?,
        reminderID: String?,
        listName: String?,
        completed: Bool
    ) async -> String {
        let resolved = await resolveReminder(
            titleQuery: titleQuery,
            reminderID: reminderID,
            listName: listName,
            requireWritable: true,
            preferUncompleted: completed
        )
        switch resolved {
        case .failed(let err):
            return err
        case .found(let r):
            let toolName = completed ? "reminders_complete" : "reminders_resume"
            let res = await callMCP(tool: toolName, arguments: [
                "requestID": UUID().uuidString.lowercased(),
                "listID": r.listID,
                "reminderID": r.reminderID,
                "revision": r.revision
            ])
            return annotateGatewayPermissionError(res)
        }
    }

    func remindersUpdate(
        titleQuery: String?,
        reminderID: String?,
        listName: String?,
        newTitle: String?,
        dueISO: String?,
        clearDue: Bool,
        notes: String?,
        clearNotes: Bool,
        priority: Int?
    ) async -> String {
        let resolved = await resolveReminder(
            titleQuery: titleQuery,
            reminderID: reminderID,
            listName: listName,
            requireWritable: true,
            preferUncompleted: true
        )
        switch resolved {
        case .failed(let err):
            return err
        case .found(let r):
            var args: [String: Any] = [
                "requestID": UUID().uuidString.lowercased(),
                "listID": r.listID,
                "reminderID": r.reminderID,
                "revision": r.revision
            ]
            if let newTitle, !newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                args["title"] = newTitle
            }
            if clearDue {
                args["clearDue"] = true
            } else if let parsedDue = parseDueObject(from: dueISO) {
                args["due"] = parsedDue.due
                if parsedDue.hasTime {
                    args["alarms"] = [["kind": "relative", "offsetSeconds": 0]]
                }
            }
            if clearNotes {
                args["clearNotes"] = true
            } else if let notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                args["notes"] = notes
            }
            if let priority, (0...9).contains(priority) {
                args["priority"] = priority
            }
            let res = await callMCP(tool: "reminders_update", arguments: args)
            return annotateGatewayPermissionError(res)
        }
    }

    func remindersMove(
        titleQuery: String?,
        reminderID: String?,
        listName: String?,
        destinationList: String
    ) async -> String {
        let listsRaw = await callMCP(tool: "reminders_lists", arguments: ["requestID": UUID().uuidString.lowercased()])
        guard let allLists = extractReminderLists(from: listsRaw) else {
            return annotateGatewayPermissionError(listsRaw)
        }
        let needle = destinationList.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let writable = allLists.filter { ($0["writable"] as? Bool) == true }
        guard let destObj = writable.first(where: {
            ($0["title"] as? String ?? "").lowercased().contains(needle)
            || ($0["id"] as? String ?? "").lowercased() == needle
        }), let destID = (destObj["id"] as? String) ?? (destObj["listID"] as? String) else {
            return "{\"ok\":false,\"error\":\"destination_list_not_found\"}"
        }

        let resolved = await resolveReminder(
            titleQuery: titleQuery,
            reminderID: reminderID,
            listName: listName,
            requireWritable: true
        )
        switch resolved {
        case .failed(let err):
            return err
        case .found(let r):
            let res = await callMCP(tool: "reminders_move", arguments: [
                "requestID": UUID().uuidString.lowercased(),
                "listID": r.listID,
                "reminderID": r.reminderID,
                "revision": r.revision,
                "destinationListID": destID
            ])
            return annotateGatewayPermissionError(res)
        }
    }

    func remindersDelete(
        titleQuery: String?,
        reminderID: String?,
        listName: String?
    ) async -> String {
        let resolved = await resolveReminder(
            titleQuery: titleQuery,
            reminderID: reminderID,
            listName: listName,
            requireWritable: true
        )
        switch resolved {
        case .failed(let err):
            return err
        case .found(let r):
            let prepRaw = await callMCP(tool: "reminders_prepare_tree_delete", arguments: [
                "requestID": UUID().uuidString.lowercased(),
                "listID": r.listID,
                "reminderID": r.reminderID,
                "revision": r.revision,
                "expectedTitle": r.title,
                "scope": "standalone_only"
            ])
            guard let prepObj = parseJSONObject(prepRaw),
                  let challengeID = prepObj["challengeID"] as? String, !challengeID.isEmpty else {
                return annotateGatewayPermissionError(prepRaw)
            }
            let confRaw = await callMCP(tool: "reminders_confirm_tree_delete", arguments: [
                "challengeID": challengeID,
                "ownerConfirmed": true,
                "acknowledgeUnverifiedRecovery": true
            ])
            return annotateGatewayPermissionError(confRaw)
        }
    }

    // MARK: - Music, Files & Diagnostics

    func findFiles(root: String?, query: String) async -> String {
        let rid = UUID().uuidString.lowercased()
        let trimmedRoot = (root ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmedRoot.isEmpty || trimmedRoot == "all" {
            return await callMCP(tool: "file_search_all", arguments: ["requestID": rid, "query": query])
        }
        return await callMCP(tool: "file_search", arguments: ["requestID": rid, "alias": trimmedRoot, "query": query])
    }

    func readTextFile(root: String, path: String) async -> String {
        await callMCP(tool: "file_read_text", arguments: [
            "requestID": UUID().uuidString.lowercased(),
            "alias": root.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            "path": path.trimmingCharacters(in: .whitespacesAndNewlines)
        ])
    }

    func fileMetadata(root: String, path: String) async -> String {
        await callMCP(tool: "file_metadata", arguments: [
            "requestID": UUID().uuidString.lowercased(),
            "alias": root.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            "path": path.trimmingCharacters(in: .whitespacesAndNewlines)
        ])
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

    func diagnostics(kind: String, topic: String?, window: String?) async -> String {
        let rid = UUID().uuidString.lowercased()
        if kind == "recent_events" {
            return await callMCP(tool: "diagnostics_recent_events", arguments: [
                "requestID": rid,
                "topic": topic ?? "audio",
                "window": window ?? "15m"
            ])
        }
        return await callMCP(tool: "diagnostics_audio_output", arguments: ["requestID": rid])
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
