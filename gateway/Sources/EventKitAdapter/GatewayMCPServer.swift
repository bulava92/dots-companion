import EventKit
import Foundation
import ReminderCore

struct GatewaySession {
    let version: String
    var initialized: Bool
    var expiresAt: TimeInterval
    let scopes: Set<String>
}

final class GatewayMCPServer {
    static let versions = ["2025-11-25", "2025-03-26"]
    static let sessionTimeout: TimeInterval = 900

    private let runtimeDir: URL
    private let treeEngine: ReminderTreeEngine
    private let companionEngine: CompanionEngine
    private let sessionLock = NSLock()
    private var sessions: [String: GatewaySession] = [:]

    init(runtimeDir: URL) {
        self.runtimeDir = runtimeDir
        self.treeEngine = ReminderTreeEngine(runtimeDir: runtimeDir)
        self.companionEngine = CompanionEngine(companionDir: GatewayFiles.companionDir(from: runtimeDir))
    }

    private func loadTokens() -> [String: String] {
        let names = [
            "base": "mcp-token",
            "rich": "mcp-rich-token",
            "music": "mcp-music-token",
            "files": "mcp-files-token",
            "diagnostics": "mcp-diagnostics-token",
            "chat_delete": "mcp-chat-delete-token",
            "companion": "mcp-companion-token"
        ]
        var out: [String: String] = [:]
        for (key, file) in names {
            if let tok = GatewayFiles.readPrivateToken(at: runtimeDir.appendingPathComponent(file)) {
                out[key] = tok
            }
        }
        return out
    }

    private func authenticate(_ req: GatewayHTTPRequest) -> (Set<String>?, GatewayHTTPResponse?) {
        let tokens = loadTokens()
        let authHeaders = req.values(for: "authorization")
        guard authHeaders.count == 1 else {
            return (nil, .empty(401, extraHeaders: [("WWW-Authenticate", #"Bearer realm="dots-gateway""#)]))
        }
        let primary = authHeaders[0]
        var scopes: Set<String> = []
        if let rich = tokens["rich"], GatewayFiles.ctEqual(primary, "Bearer " + rich) {
            scopes.insert("rich")
        } else if let chat = tokens["chat_delete"], GatewayFiles.ctEqual(primary, "Bearer " + chat) {
            scopes.insert("chat_delete")
        } else if let base = tokens["base"], GatewayFiles.ctEqual(primary, "Bearer " + base) {
            scopes.insert("base")
        } else {
            return (nil, .empty(401, extraHeaders: [("WWW-Authenticate", #"Bearer realm="dots-gateway""#)]))
        }

        let extraHeaderMap: [(String, String, String)] = [
            ("x-alya-chat-delete-authorization", "chat_delete", "chat-delete-local"),
            ("x-alya-music-authorization", "music", "music-local"),
            ("x-alya-files-authorization", "files", "feature-local"),
            ("x-alya-diagnostics-authorization", "diagnostics", "feature-local"),
            ("x-alya-companion-authorization", "companion", "feature-local")
        ]
        for (headerName, scopeKey, realm) in extraHeaderMap {
            let vals = req.values(for: headerName)
            if vals.isEmpty { continue }
            guard scopes.contains("rich"),
                  vals.count == 1,
                  let expected = tokens[scopeKey],
                  GatewayFiles.ctEqual(vals[0], "Bearer " + expected)
            else {
                return (nil, .empty(401, extraHeaders: [("WWW-Authenticate", #"Bearer realm="\#(realm)""#)]))
            }
            scopes.insert(scopeKey)
        }
        return (scopes, nil)
    }

    @MainActor
    func handle(_ req: GatewayHTTPRequest) async -> GatewayHTTPResponse {
        // Loopback-only operational health endpoint for Dots Companion UI (no secret values)
        if req.method == "GET" && req.path == "/health" {
            return .json(200, buildHealthPayload())
        }

        let (maybeScopes, authErr) = authenticate(req)
        if let authErr { return authErr }
        guard let scopes = maybeScopes else { return .empty(401) }

        guard req.path == "/mcp" else {
            return .json(404, rpcError(nil, -32601, "Not found"))
        }

        if req.method == "GET" {
            guard validateSession(req, scopes: scopes) != nil else {
                let hasSid = !req.values(for: "mcp-session-id").isEmpty
                return .json(hasSid ? 404 : 400, rpcError(nil, -32600, "Session required"))
            }
            return .empty(405, extraHeaders: [("Allow", "POST, DELETE")])
        }

        if req.method == "DELETE" {
            guard let (sid, _) = validateSession(req, scopes: scopes) else {
                let hasSid = !req.values(for: "mcp-session-id").isEmpty
                return .json(hasSid ? 404 : 400, rpcError(nil, -32600, "Session required"))
            }
            sessionLock.withLock {
                _ = sessions.removeValue(forKey: sid)
            }
            return .empty(204)
        }

        guard req.method == "POST" else {
            return .empty(405, extraHeaders: [("Allow", "POST, DELETE")])
        }

        let accepts = Set(req.values(for: "accept").flatMap { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() } })
        guard accepts.contains("application/json") && accepts.contains("text/event-stream") else {
            return .json(406, rpcError(nil, -32600, "Expected MCP Accept types"))
        }

        let ct = req.values(for: "content-type")
        guard ct.count == 1,
              ct[0].lowercased().split(separator: ";").first?.trimmingCharacters(in: .whitespaces) == "application/json",
              !req.body.isEmpty
        else {
            return .json(400, rpcError(nil, -32600, "Invalid body"))
        }

        guard let msg = try? JSONSerialization.jsonObject(with: req.body) as? [String: Any],
              (msg["jsonrpc"] as? String) == "2.0",
              let method = msg["method"] as? String
        else {
            return .json(400, rpcError(nil, -32700, "Parse error"))
        }

        let hasID = msg.keys.contains("id")
        let ident: Any? = msg["id"]
        let params = (msg["params"] as? [String: Any]) ?? [:]

        if method == "initialize" {
            guard hasID,
                  req.values(for: "mcp-session-id").isEmpty,
                  let requestedVersion = params["protocolVersion"] as? String,
                  params["capabilities"] is [String: Any],
                  params["clientInfo"] is [String: Any]
            else {
                return .json(400, rpcError(ident, -32600, "Invalid initialization"))
            }
            let chosen = Self.versions.contains(requestedVersion) ? requestedVersion : Self.versions[0]
            let now = Date().timeIntervalSince1970
            let sid = UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let accepted = sessionLock.withLock { () -> Bool in
                sessions = sessions.filter { $0.value.expiresAt > now }
                guard sessions.count < 32 else { return false }
                sessions[sid] = GatewaySession(version: chosen, initialized: false, expiresAt: now + Self.sessionTimeout, scopes: scopes)
                return true
            }
            if !accepted {
                return .json(503, rpcError(ident, -32000, "Local session limit"))
            }

            return .json(200, rpcResult(ident, [
                "protocolVersion": chosen,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "dots-gateway", "version": "0.7.0"]
            ]), extraHeaders: [("Mcp-Session-Id", sid)])
        }

        guard let (sid, session) = validateSession(req, scopes: scopes) else {
            let hasSid = !req.values(for: "mcp-session-id").isEmpty
            return .json(hasSid ? 404 : 400, rpcError(ident, -32600, "Session required"))
        }

        if !hasID {
            if method == "notifications/initialized" {
                sessionLock.withLock {
                    if var s = sessions[sid] {
                        s.initialized = true
                        s.expiresAt = Date().timeIntervalSince1970 + Self.sessionTimeout
                        sessions[sid] = s
                    }
                }
            }
            return .empty(202)
        }

        if method == "ping" {
            return .json(200, rpcResult(ident, [:]))
        }
        guard session.initialized else {
            return .json(200, rpcError(ident, -32002, "Initialize session first"))
        }

        if method == "tools/list" {
            if params["cursor"] != nil && !(params["cursor"] is NSNull) {
                return .json(200, rpcError(ident, -32602, "Invalid cursor"))
            }
            return .json(200, rpcResult(ident, ["tools": buildToolsList(for: scopes)]))
        }

        guard method == "tools/call", let toolName = params["name"] as? String else {
            return .json(200, rpcError(ident, -32601, "Method not found"))
        }

        let toolArgs = (params["arguments"] as? [String: Any]) ?? [:]
        let (payload, isError) = await dispatchTool(sessionID: sid, scopes: scopes, name: toolName, args: toolArgs)
        let text = (try? String(data: JSONSerialization.data(withJSONObject: payload, options: []), encoding: .utf8)) ?? "{}"
        return .json(200, rpcResult(ident, [
            "content": [["type": "text", "text": text]],
            "structuredContent": payload,
            "isError": isError
        ]))
    }

    private func validateSession(_ req: GatewayHTTPRequest, scopes: Set<String>) -> (String, GatewaySession)? {
        let now = Date().timeIntervalSince1970
        sessionLock.lock()
        defer { sessionLock.unlock() }
        sessions = sessions.filter { $0.value.expiresAt > now }
        let sids = req.values(for: "mcp-session-id")
        guard sids.count == 1, var s = sessions[sids[0]], s.scopes == scopes else { return nil }
        let proto = req.values(for: "mcp-protocol-version")
        if !proto.isEmpty && proto != [s.version] { return nil }
        s.expiresAt = now + Self.sessionTimeout
        sessions[sids[0]] = s
        return (sids[0], s)
    }

    private func buildToolsList(for scopes: Set<String>) -> [[String: Any]] {
        if scopes.contains("chat_delete") && !scopes.contains("rich") {
            return GatewayToolSchemas.deleteTools()
        }
        var out: [[String: Any]] = []
        if scopes.contains("chat_delete") {
            out.append(contentsOf: GatewayToolSchemas.deleteTools())
        }
        out.append(contentsOf: GatewayToolSchemas.basicReminderTools())
        if scopes.contains("rich") {
            out.append(contentsOf: GatewayToolSchemas.richReminderTools(includeTree: treeEngine.helperURL != nil))
            out.append(contentsOf: GatewayToolSchemas.calendarTools())
        }
        if scopes.contains("music") {
            out.append(contentsOf: GatewayToolSchemas.musicTools())
        }
        if scopes.contains("diagnostics") {
            out.append(contentsOf: GatewayToolSchemas.diagnosticsTools())
        }
        if scopes.contains("files") {
            out.append(contentsOf: GatewayToolSchemas.fileTools())
        }
        if scopes.contains("companion") {
            out.append(contentsOf: GatewayToolSchemas.companionTools())
        }
        return out
    }

    @MainActor
    private func dispatchTool(sessionID: String, scopes: Set<String>, name: String, args: [String: Any]) async -> ([String: Any], Bool) {
        let readLists = GatewayFiles.readAllowlist(at: runtimeDir.appendingPathComponent("rich-read-lists.json"))
        let writeLists = GatewayFiles.readAllowlist(at: runtimeDir.appendingPathComponent("write-lists.json"))
        let deleteLists = GatewayFiles.readAllowlist(at: runtimeDir.appendingPathComponent("chat-delete-lists.json"))
        let basicLists = GatewayFiles.readAllowlist(at: runtimeDir.appendingPathComponent("lists.json"))

        // 1. Basic read-only reminder tools
        if name == "reminders_health" {
            return (["status": "listening", "remoteWrites": false, "remindersAccessVerified": false], false)
        }
        if name == "reminders_list" || name == "reminders_read" {
            guard let listID = args["listID"] as? String else { return (["status": "rejected", "error": "invalid_arguments"], true) }
            guard basicLists.contains(listID) else { return (["status": "rejected", "error": "list_not_allowed"], true) }
            var cmd: [String: Any] = ["requestID": UUID().uuidString.lowercased(), "operation": name == "reminders_list" ? "list" : "read", "listID": listID]
            if let limit = args["limit"] as? Int { cmd["limit"] = limit }
            if let rid = args["reminderID"] as? String { cmd["reminderID"] = rid }
            guard let raw = try? JSONSerialization.data(withJSONObject: cmd) else { return (["status": "unavailable", "error": "invalid_arguments"], true) }
            let res = await RichNative.handle(raw: raw, readScope: basicLists, writeScope: [], runtime: runtimeDir)
            let ok = (res["status"] as? String) == "read"
            return (res, !ok)
        }

        // 2. Two-step delete tools
        if scopes.contains("chat_delete") {
            if name == "reminders_prepare_chat_delete" || name == "reminders_prepare_tree_delete" {
                guard let listID = args["listID"] as? String,
                      let reminderID = args["reminderID"] as? String,
                      let revision = args["revision"] as? String,
                      let expectedTitle = args["expectedTitle"] as? String
                else { return (["status": "rejected_before_effect", "error": "invalid_arguments"], true) }
                let scope = name == "reminders_prepare_chat_delete" ? "standalone_only" : ((args["scope"] as? String) ?? "standalone_only")
                return await treeEngine.prepareDelete(
                    sessionID: sessionID, listID: listID, reminderID: reminderID,
                    revision: revision, expectedTitle: expectedTitle, scope: scope,
                    readScope: readLists, writeScope: writeLists, deleteScope: deleteLists
                )
            }
            if name == "reminders_confirm_chat_delete" || name == "reminders_confirm_tree_delete" {
                guard let chID = args["challengeID"] as? String,
                      (args["ownerConfirmed"] as? Bool) == true,
                      (args["acknowledgeUnverifiedRecovery"] as? Bool) == true
                else { return (["status": "rejected_before_effect", "error": "confirmation_required"], true) }
                return await treeEngine.confirmDelete(
                    sessionID: sessionID, challengeID: chID,
                    readScope: readLists, writeScope: writeLists, deleteScope: deleteLists
                )
            }
        }

        // 3. Reminder tree
        if scopes.contains("rich") && name == "reminders_tree" {
            guard let listID = args["listID"] as? String else { return (["status": "unavailable", "error": "invalid_arguments"], true) }
            let (items, err) = await treeEngine.snapshot(listID: listID, readScope: readLists, writeScope: writeLists)
            if let err { return (["status": "unavailable", "error": err], true) }
            let outItems: [[String: Any]]
            if let rid = args["reminderID"] as? String {
                guard let sub = treeEngine.subtree(items: items, rootID: rid) else {
                    return (["status": "unavailable", "error": "not_found"], true)
                }
                outItems = sub
            } else {
                outItems = items.keys.sorted().compactMap { items[$0] }
            }
            return (["status": "read", "listID": listID, "items": outItems], false)
        }

        // 4. Rich reminder tools
        let richOpMap: [String: String] = [
            "reminders_lists": "catalog",
            "reminders_list_page": "list",
            "reminders_get_details": "read",
            "reminders_search": "search",
            "reminders_create": "create",
            "reminders_update": "update",
            "reminders_complete": "complete",
            "reminders_resume": "resume",
            "reminders_move": "move"
        ]
        if scopes.contains("rich"), let op = richOpMap[name] {
            var cmd = args
            cmd["operation"] = op
            if op == "catalog" { cmd["listID"] = "__catalog__" }
            if op == "move" {
                guard let listID = cmd["listID"] as? String,
                      let destID = cmd["destinationListID"] as? String,
                      let rid = cmd["reminderID"] as? String,
                      let rev = cmd["revision"] as? String,
                      writeLists.contains(listID), writeLists.contains(destID),
                      await treeEngine.isStandalone(listID: listID, reminderID: rid, revision: rev, readScope: readLists, writeScope: writeLists)
                else {
                    return (["status": "rejected", "error": "standalone_unverified"], true)
                }
            }
            guard let raw = try? JSONSerialization.data(withJSONObject: cmd) else {
                return (["status": "rejected", "error": "invalid_arguments"], true)
            }
            let res = await RichNative.handle(raw: raw, readScope: readLists, writeScope: writeLists, runtime: runtimeDir)
            let st = res["status"] as? String ?? ""
            return (res, !(st == "read" || st == "confirmed_local" || st == "deleted_local"))
        }

        // 4b. Apple Calendar
        if scopes.contains("rich") && name.hasPrefix("calendar_") {
            return CalendarNative.handle(name: name, args: args)
        }

        // 5. Apple Music
        if scopes.contains("music") && name.hasPrefix("music_") {
            let op = String(name.dropFirst("music_".count))
            var cmd = args
            cmd["operation"] = op
            guard let raw = try? JSONSerialization.data(withJSONObject: cmd),
                  let res = MusicNativeEntry.handle(raw: raw, runtime: runtimeDir)
            else {
                return (["status": "unavailable", "error": "invalid_arguments"], true)
            }
            let st = res["status"] as? String ?? ""
            return (res, !(st == "read" || st == "confirmed_local"))
        }

        // 6. Local Files
        if scopes.contains("files") && name.hasPrefix("file_") {
            var cmd = args
            cmd["operation"] = name
            if name == "file_search_all" { cmd["alias"] = "all" }
            guard let raw = try? JSONSerialization.data(withJSONObject: cmd) else {
                return (["status": "rejected", "error": "invalid_arguments"], true)
            }
            let res = NativeFiles.handle(data: raw, runtime: runtimeDir)
            return (res, (res["status"] as? String) != "read")
        }

        // 7. Diagnostics
        if scopes.contains("diagnostics") && name.hasPrefix("diagnostics_") {
            let rid = (args["requestID"] as? String) ?? UUID().uuidString.lowercased()
            if name == "diagnostics_audio_output" {
                return (["requestID": rid, "status": "read", "data": AudioOutputEntry.snapshot()], false)
            }
            if name == "diagnostics_recent_events",
               let topic = args["topic"] as? String,
               let window = args["window"] as? String,
               let data = DiagnosticsEngine.recentEvents(topic: topic, window: window)
            {
                return (["requestID": rid, "status": "read", "data": data], false)
            }
            return (["requestID": rid, "status": "rejected", "error": "invalid_arguments"], true)
        }

        // 8. Dots Companion (18 tools)
        if scopes.contains("companion") && name.hasPrefix("companion_") {
            return companionEngine.handle(name: name, args: args)
        }

        return (["error": "Tool not found or unauthorized: \(name)"], true)
    }

    @MainActor
    private func buildHealthPayload() -> [String: Any] {
        let tokens = loadTokens()
        let authStatus = EKEventStore.authorizationStatus(for: .reminder)
        let accessString: String
        switch authStatus {
        case .fullAccess: accessString = "fullAccess"
        case .notDetermined: accessString = "notDetermined"
        case .denied: accessString = "denied"
        case .restricted: accessString = "restricted"
        case .writeOnly: accessString = "writeOnly"
        @unknown default: accessString = "unknown"
        }

        let readLists = GatewayFiles.readAllowlist(at: runtimeDir.appendingPathComponent("rich-read-lists.json"))
        let writeLists = GatewayFiles.readAllowlist(at: runtimeDir.appendingPathComponent("write-lists.json"))
        let deleteLists = GatewayFiles.readAllowlist(at: runtimeDir.appendingPathComponent("chat-delete-lists.json"))

        var calendars: [[String: Any]] = []
        if authStatus == .fullAccess {
            let store = EKEventStore()
            calendars = store.calendars(for: .reminder)
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                .map { cal in
                    [
                        "id": cal.calendarIdentifier,
                        "title": cal.title,
                        "source": cal.source.title,
                        "allowsModifications": cal.allowsContentModifications,
                        "readAllowed": readLists.contains(cal.calendarIdentifier),
                        "writeAllowed": writeLists.contains(cal.calendarIdentifier),
                        "deleteAllowed": deleteLists.contains(cal.calendarIdentifier)
                    ]
                }
        }

        let allScopes = Set(tokens.keys)
        let calStatus = CalendarNative.authStatusString()
        let eventCalsCount = EKEventStore.authorizationStatus(for: .event) == .fullAccess
            ? EKEventStore().calendars(for: .event).count
            : 0
        return [
            "status": "listening",
            "engine": "swift-native",
            "version": "0.7.0",
            "pid": Int(getpid()),
            "runtimeDir": runtimeDir.path,
            "remindersAccess": accessString,
            "calendarAccess": calStatus,
            "eventCalendarsCount": eventCalsCount,
            "reminderKitHelper": treeEngine.helperURL != nil,
            "toolsCount": buildToolsList(for: allScopes).count,
            "scopes": [
                "remindersRead": readLists.count,
                "remindersWrite": writeLists.count,
                "remindersDelete": deleteLists.count,
                "calendar": calStatus == "fullAccess",
                "music": tokens["music"] != nil,
                "files": tokens["files"] != nil,
                "diagnostics": tokens["diagnostics"] != nil,
                "companion": tokens["companion"] != nil
            ],
            "calendars": calendars
        ]
    }

    private func rpcResult(_ id: Any?, _ result: Any) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": result]
    }

    private func rpcError(_ id: Any?, _ code: Int, _ message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]]
    }
}
