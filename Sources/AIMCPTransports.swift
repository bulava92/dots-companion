import Foundation

// MARK: - Streamable HTTP Transport

actor AIMCPHTTPSession {
    private let protocolVersion = "2025-11-25"
    private var sessionIDs: [String: String] = [:]
    private var initializedServers: Set<String> = []

    func resetSession(for serverID: String) {
        sessionIDs.removeValue(forKey: serverID)
        initializedServers.remove(serverID)
    }

    func fetchCatalog(server: AIMCPServerConfig) async throws -> AIMCPServerCache {
        resetSession(for: server.id)
        let initInfo = try await initializeIfNeeded(server: server, force: true)
        var allTools: [AIMCPToolRecord] = []
        var cursor: String? = nil

        for _ in 0..<30 {
            var params: [String: Any] = [:]
            if let cursor, !cursor.isEmpty {
                params["cursor"] = cursor
            }
            let result = try await rpcCall(server: server, method: "tools/list", params: params, toolName: nil)
            if let rawTools = result["tools"] as? [[String: Any]] {
                allTools.append(contentsOf: Self.parseTools(rawTools))
            }
            if let next = result["nextCursor"] as? String, !next.isEmpty, next != cursor {
                cursor = next
            } else {
                break
            }
        }

        return AIMCPServerCache(
            tools: allTools,
            instructions: initInfo.instructions,
            serverInfoName: initInfo.serverName,
            serverInfoVersion: initInfo.serverVersion,
            fetchedAt: Date().timeIntervalSince1970
        )
    }

    func callTool(server: AIMCPServerConfig, toolName: String, arguments: [String: Any]) async throws -> String {
        _ = try? await initializeIfNeeded(server: server, force: false)
        do {
            let result = try await rpcCall(
                server: server,
                method: "tools/call",
                params: ["name": toolName, "arguments": arguments],
                toolName: toolName
            )
            return Self.formatToolResult(result)
        } catch AIMCPError.httpStatus(let code, _) where code == 400 || code == 404 {
            resetSession(for: server.id)
            _ = try? await initializeIfNeeded(server: server, force: true)
            let result = try await rpcCall(
                server: server,
                method: "tools/call",
                params: ["name": toolName, "arguments": arguments],
                toolName: toolName
            )
            return Self.formatToolResult(result)
        }
    }

    private func initializeIfNeeded(
        server: AIMCPServerConfig,
        force: Bool
    ) async throws -> (instructions: String, serverName: String, serverVersion: String) {
        if !force && initializedServers.contains(server.id) {
            return ("", "", "")
        }

        let initParams: [String: Any] = [
            "protocolVersion": protocolVersion,
            "capabilities": [String: Any](),
            "clientInfo": ["name": "dots-companion", "version": "1.0"]
        ]

        var instructions = ""
        var serverName = ""
        var serverVersion = ""

        do {
            let (json, httpResp) = try await rawRPC(
                server: server,
                id: 1,
                method: "initialize",
                params: initParams,
                toolName: nil,
                includeSession: false
            )
            if let sid = httpResp.value(forHTTPHeaderField: "Mcp-Session-Id"), !sid.isEmpty {
                sessionIDs[server.id] = sid
            }
            if let result = json["result"] as? [String: Any] {
                instructions = (result["instructions"] as? String) ?? ""
                if let info = result["serverInfo"] as? [String: Any] {
                    serverName = (info["name"] as? String) ?? ""
                    serverVersion = (info["version"] as? String) ?? ""
                }
            }
            if sessionIDs[server.id] != nil {
                try? await sendNotification(server: server, method: "notifications/initialized", params: [:])
            }
            initializedServers.insert(server.id)
        } catch {
            // Stateless servers (e.g. SHD discover-only gateways) may not require MCP initialize.
            if let (discover, _) = try? await rawRPC(
                server: server,
                id: 1,
                method: "server/discover",
                params: [:],
                toolName: nil,
                includeSession: false
            ), let result = discover["result"] as? [String: Any] {
                instructions = (result["instructions"] as? String) ?? ""
                if let info = result["serverInfo"] as? [String: Any] {
                    serverName = (info["name"] as? String) ?? ""
                    serverVersion = (info["version"] as? String) ?? ""
                }
                initializedServers.insert(server.id)
            } else if force {
                // Still proceed to tools/list so stateless servers work even without initialize/discover.
                initializedServers.insert(server.id)
            }
        }

        return (instructions, serverName, serverVersion)
    }

    private func rpcCall(
        server: AIMCPServerConfig,
        method: String,
        params: [String: Any],
        toolName: String?
    ) async throws -> [String: Any] {
        let reqID = Int.random(in: 2...999_999)
        let (json, httpResp) = try await rawRPC(
            server: server,
            id: reqID,
            method: method,
            params: params,
            toolName: toolName,
            includeSession: true
        )
        if let sid = httpResp.value(forHTTPHeaderField: "Mcp-Session-Id"), !sid.isEmpty {
            sessionIDs[server.id] = sid
        }
        if let err = json["error"] as? [String: Any] {
            let code = (err["code"] as? Int) ?? -32603
            let msg = (err["message"] as? String) ?? "Unknown MCP error"
            throw AIMCPError.rpcError(code, msg)
        }
        guard let result = json["result"] as? [String: Any] else {
            throw AIMCPError.invalidResponse(LT("Неожиданный формат ответа MCP"))
        }
        return result
    }

    private func sendNotification(server: AIMCPServerConfig, method: String, params: [String: Any]) async throws {
        let req = try buildRequest(
            server: server,
            body: ["jsonrpc": "2.0", "method": method, "params": params],
            method: method,
            toolName: nil,
            includeSession: true
        )
        let session = makeSession(for: req.url)
        defer { session.finishTasksAndInvalidate() }
        _ = try await session.data(for: req)
    }

    private func rawRPC(
        server: AIMCPServerConfig,
        id: Int,
        method: String,
        params: [String: Any],
        toolName: String?,
        includeSession: Bool
    ) async throws -> ([String: Any], HTTPURLResponse) {
        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "method": method,
            "params": params
        ]
        let req = try buildRequest(server: server, body: body, method: method, toolName: toolName, includeSession: includeSession)
        let session = makeSession(for: req.url)
        defer { session.finishTasksAndInvalidate() }

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw AIMCPError.invalidResponse(LT("Сервер не вернул HTTP-ответ"))
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw AIMCPError.httpStatus(http.statusCode, text)
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let json: [String: Any]
        if contentType.contains("text/event-stream") {
            json = try Self.parseSSEResponse(data: data, expectedID: id)
        } else if let direct = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            json = direct
        } else if let sse = try? Self.parseSSEResponse(data: data, expectedID: id) {
            json = sse
        } else {
            let raw = String(data: data, encoding: .utf8) ?? ""
            throw AIMCPError.invalidResponse(String(raw.prefix(200)))
        }
        return (json, http)
    }

    private func buildRequest(
        server: AIMCPServerConfig,
        body: [String: Any],
        method: String,
        toolName: String?,
        includeSession: Bool
    ) throws -> URLRequest {
        let rawURL = server.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: rawURL), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw AIMCPError.invalidURL(rawURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 35
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue(protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        req.setValue(method, forHTTPHeaderField: "Mcp-Method")
        if let toolName, !toolName.isEmpty {
            req.setValue(toolName, forHTTPHeaderField: "Mcp-Name")
        }
        var hasAuthHeader = false
        for (k, v) in server.headers {
            let key = k.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            if key.lowercased() == "authorization" { hasAuthHeader = true }
            req.setValue(v, forHTTPHeaderField: key)
        }
        let token = server.bearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hasAuthHeader && !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if includeSession, let sid = sessionIDs[server.id], !sid.isEmpty {
            req.setValue(sid, forHTTPHeaderField: "Mcp-Session-Id")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    private func makeSession(for url: URL?) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 35
        cfg.timeoutIntervalForResource = 65
        if let host = url?.host?.lowercased(), host == "127.0.0.1" || host == "localhost" || host == "::1" {
            cfg.connectionProxyDictionary = [:]
        }
        return URLSession(configuration: cfg)
    }

    static func parseSSEResponse(data: Data, expectedID: Int) throws -> [String: Any] {
        guard let text = String(data: data, encoding: .utf8) else {
            throw AIMCPError.invalidResponse("Empty SSE payload")
        }
        var lastCandidate: [String: Any]? = nil
        var dataLines: [String] = []

        func flushEvent() -> [String: Any]? {
            guard !dataLines.isEmpty else { return nil }
            let payload = dataLines.joined(separator: "\n")
            dataLines.removeAll(keepingCapacity: true)
            guard let bytes = payload.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any]
            else { return nil }
            if let objID = obj["id"] as? Int, objID == expectedID {
                return obj
            }
            if obj["result"] != nil || obj["error"] != nil {
                lastCandidate = obj
            }
            return nil
        }

        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.isEmpty {
                if let matched = flushEvent() { return matched }
                continue
            }
            if line.hasPrefix("data:") {
                let value = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if value != "[DONE]" {
                    dataLines.append(value)
                }
            }
        }
        if let matched = flushEvent() { return matched }
        if let lastCandidate { return lastCandidate }
        throw AIMCPError.invalidResponse("No JSON-RPC event in SSE stream")
    }

    static func parseTools(_ rawTools: [[String: Any]]) -> [AIMCPToolRecord] {
        rawTools.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty else { return nil }
            let desc = (item["description"] as? String) ?? ""
            let schemaObj = (item["inputSchema"] as? [String: Any])
                ?? (item["parameters"] as? [String: Any])
                ?? ["type": "object", "properties": [String: Any]()]
            let schemaData = (try? JSONSerialization.data(withJSONObject: schemaObj)) ?? Data("{\"type\":\"object\",\"properties\":{}}".utf8)
            return AIMCPToolRecord(name: name, description: desc, inputSchemaJSON: schemaData)
        }
    }

    static func formatToolResult(_ result: [String: Any]) -> String {
        let isError = (result["isError"] as? Bool) == true
        var chunks: [String] = []
        if let content = result["content"] as? [[String: Any]] {
            for item in content {
                let kind = (item["type"] as? String) ?? "text"
                if kind == "text", let t = item["text"] as? String, !t.isEmpty {
                    chunks.append(t)
                } else if kind == "resource", let res = item["resource"] as? [String: Any] {
                    if let t = res["text"] as? String, !t.isEmpty {
                        chunks.append(t)
                    } else if let uri = res["uri"] as? String {
                        chunks.append("[resource: \(uri)]")
                    }
                } else if kind == "image" {
                    let mime = (item["mimeType"] as? String) ?? "image"
                    chunks.append("[image: \(mime)]")
                } else if let data = try? JSONSerialization.data(withJSONObject: item),
                          let str = String(data: data, encoding: .utf8) {
                    chunks.append(str)
                }
            }
        } else if let structured = result["structuredContent"],
                  let data = try? JSONSerialization.data(withJSONObject: structured),
                  let str = String(data: data, encoding: .utf8) {
            chunks.append(str)
        } else if let data = try? JSONSerialization.data(withJSONObject: result),
                  let str = String(data: data, encoding: .utf8) {
            chunks.append(str)
        }
        let body = chunks.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = body.count > 12_000 ? String(body.prefix(12_000)) + "\n…(truncated)" : body
        if isError {
            return clipped.isEmpty ? "{\"ok\":false,\"error\":\"mcp_tool_error\"}" : "ERROR: \(clipped)"
        }
        return clipped.isEmpty ? "{\"ok\":true}" : clipped
    }
}

// MARK: - Stdio Transport (Lazy Spawn + Auto-Idle Kill)

final class AIMCPStdioSession: @unchecked Sendable {
    let serverID: String
    private var config: AIMCPServerConfig
    private let onRunningChange: @Sendable (Bool) -> Void

    private let queue = DispatchQueue(label: "dots.mcp.stdio.session", qos: .userInitiated)
    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?
    private var stdoutBuffer = Data()
    private var stderrTail = ""
    private var nextID: Int = 1
    private var initialized: Bool = false
    private var cachedInstructions: String = ""
    private var cachedServerName: String = ""
    private var cachedServerVersion: String = ""
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var idleTimer: DispatchWorkItem?
    private let idleTimeoutSeconds: TimeInterval = 180

    init(config: AIMCPServerConfig, onRunningChange: @escaping @Sendable (Bool) -> Void) {
        self.serverID = config.id
        self.config = config
        self.onRunningChange = onRunningChange
    }

    deinit {
        stop()
    }

    func matches(_ other: AIMCPServerConfig) -> Bool {
        config.command == other.command
            && config.args == other.args
            && config.env == other.env
            && config.workingDirectory == other.workingDirectory
    }

    func fetchCatalog() async throws -> AIMCPServerCache {
        try await ensureInitialized()
        var allTools: [AIMCPToolRecord] = []
        var cursor: String? = nil

        for _ in 0..<30 {
            var params: [String: Any] = [:]
            if let cursor, !cursor.isEmpty { params["cursor"] = cursor }
            let result = try await sendRPC(method: "tools/list", params: params, timeout: 30)
            if let rawTools = result["tools"] as? [[String: Any]] {
                allTools.append(contentsOf: AIMCPHTTPSession.parseTools(rawTools))
            }
            if let next = result["nextCursor"] as? String, !next.isEmpty, next != cursor {
                cursor = next
            } else {
                break
            }
        }

        let meta = queue.sync { (cachedInstructions, cachedServerName, cachedServerVersion) }
        return AIMCPServerCache(
            tools: allTools,
            instructions: meta.0,
            serverInfoName: meta.1,
            serverInfoVersion: meta.2,
            fetchedAt: Date().timeIntervalSince1970
        )
    }

    func callTool(toolName: String, arguments: [String: Any]) async throws -> String {
        try await ensureInitialized()
        let result = try await sendRPC(
            method: "tools/call",
            params: ["name": toolName, "arguments": arguments],
            timeout: 45
        )
        return AIMCPHTTPSession.formatToolResult(result)
    }

    func stop() {
        queue.async { [weak self] in
            self?.teardownLocked(error: AIMCPError.processExited(LT("Остановлен")))
        }
    }

    private func ensureInitialized() async throws {
        let alreadyReady = queue.sync { initialized && process?.isRunning == true }
        if alreadyReady {
            queue.async { [weak self] in self?.bumpIdleTimerLocked() }
            return
        }

        try await launchProcessIfNeeded()
        let result = try await sendRPC(
            method: "initialize",
            params: [
                "protocolVersion": "2025-11-25",
                "capabilities": [String: Any](),
                "clientInfo": ["name": "dots-companion", "version": "1.0"]
            ],
            timeout: 25
        )
        queue.sync {
            cachedInstructions = (result["instructions"] as? String) ?? ""
            if let info = result["serverInfo"] as? [String: Any] {
                cachedServerName = (info["name"] as? String) ?? ""
                cachedServerVersion = (info["version"] as? String) ?? ""
            }
            initialized = true
        }
        sendNotification(method: "notifications/initialized", params: [:])
    }

    private func launchProcessIfNeeded() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async { [weak self] in
                guard let self else {
                    cont.resume(throwing: AIMCPError.processExited("Session released"))
                    return
                }
                if self.process?.isRunning == true {
                    self.bumpIdleTimerLocked()
                    cont.resume()
                    return
                }

                let rawCmd = self.config.command.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawCmd.isEmpty else {
                    cont.resume(throwing: AIMCPError.processLaunchFailed(LT("Не указана команда")))
                    return
                }

                let extendedPath = Self.buildExtendedPATH()
                let resolvedPath = Self.resolveExecutable(rawCmd, searchPath: extendedPath)

                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: resolvedPath)
                proc.arguments = self.config.args

                var env = ProcessInfo.processInfo.environment
                env["PATH"] = extendedPath
                for (k, v) in self.config.env { env[k] = v }
                proc.environment = env

                let cwd = self.config.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cwd.isEmpty {
                    let expanded = (cwd as NSString).expandingTildeInPath
                    proc.currentDirectoryURL = URL(fileURLWithPath: expanded)
                }

                let inPipe = Pipe()
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardInput = inPipe
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                self.stdoutBuffer.removeAll(keepingCapacity: false)
                self.stderrTail = ""
                self.initialized = false

                outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                    let chunk = handle.availableData
                    guard let self else { return }
                    self.queue.async {
                        if chunk.isEmpty {
                            handle.readabilityHandler = nil
                            return
                        }
                        self.handleStdoutChunkLocked(chunk)
                    }
                }

                errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                    let chunk = handle.availableData
                    guard let self else { return }
                    self.queue.async {
                        if chunk.isEmpty {
                            handle.readabilityHandler = nil
                            return
                        }
                        if let text = String(data: chunk, encoding: .utf8) {
                            self.stderrTail += text
                            if self.stderrTail.count > 2000 {
                                self.stderrTail = String(self.stderrTail.suffix(2000))
                            }
                        }
                    }
                }

                proc.terminationHandler = { [weak self] finished in
                    guard let self else { return }
                    self.queue.async {
                        guard self.process === finished else { return }
                        let tail = self.stderrTail.trimmingCharacters(in: .whitespacesAndNewlines)
                        let detail = tail.isEmpty ? "exit \(finished.terminationStatus)" : String(tail.suffix(220))
                        self.teardownLocked(error: AIMCPError.processExited(detail))
                    }
                }

                do {
                    try proc.run()
                    self.process = proc
                    self.stdinPipe = inPipe
                    self.stdoutPipe = outPipe
                    self.stderrPipe = errPipe
                    self.bumpIdleTimerLocked()
                    self.onRunningChange(true)
                    cont.resume()
                } catch {
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    cont.resume(throwing: AIMCPError.processLaunchFailed(error.localizedDescription))
                }
            }
        }
    }

    private func sendNotification(method: String, params: [String: Any]) {
        queue.async { [weak self] in
            guard let self, let writer = self.stdinPipe?.fileHandleForWriting else { return }
            let payload: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
            guard var data = try? JSONSerialization.data(withJSONObject: payload) else { return }
            data.append(0x0A)
            try? writer.write(contentsOf: data)
            self.bumpIdleTimerLocked()
        }
    }

    private func sendRPC(method: String, params: [String: Any], timeout: TimeInterval) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[String: Any], Error>) in
            queue.async { [weak self] in
                guard let self else {
                    cont.resume(throwing: AIMCPError.processExited("Session released"))
                    return
                }
                guard self.process?.isRunning == true, let writer = self.stdinPipe?.fileHandleForWriting else {
                    cont.resume(throwing: AIMCPError.processExited(LT("Процесс не запущен")))
                    return
                }
                let id = self.nextID
                self.nextID += 1
                let payload: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": id,
                    "method": method,
                    "params": params
                ]
                guard var data = try? JSONSerialization.data(withJSONObject: payload) else {
                    cont.resume(throwing: AIMCPError.invalidResponse("Failed to encode JSON-RPC"))
                    return
                }
                data.append(0x0A)
                self.pending[id] = cont
                self.bumpIdleTimerLocked()

                do {
                    try writer.write(contentsOf: data)
                } catch {
                    self.pending.removeValue(forKey: id)
                    cont.resume(throwing: AIMCPError.processExited(error.localizedDescription))
                    return
                }

                self.queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    guard let self, let timedOutCont = self.pending.removeValue(forKey: id) else { return }
                    timedOutCont.resume(throwing: AIMCPError.timedOut("\(method) (\(Int(timeout))s)"))
                }
            }
        }
    }

    private func handleStdoutChunkLocked(_ chunk: Data) {
        stdoutBuffer.append(chunk)
        while let newlineIdx = stdoutBuffer.firstIndex(of: 0x0A) {
            let lineData = stdoutBuffer.subdata(in: stdoutBuffer.startIndex..<newlineIdx)
            stdoutBuffer.removeSubrange(stdoutBuffer.startIndex...newlineIdx)
            guard !lineData.isEmpty,
                  let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                  let id = obj["id"] as? Int,
                  let cont = pending.removeValue(forKey: id)
            else { continue }

            bumpIdleTimerLocked()
            if let err = obj["error"] as? [String: Any] {
                let code = (err["code"] as? Int) ?? -32603
                let msg = (err["message"] as? String) ?? "Unknown MCP error"
                cont.resume(throwing: AIMCPError.rpcError(code, msg))
            } else if let result = obj["result"] as? [String: Any] {
                cont.resume(returning: result)
            } else {
                cont.resume(returning: [:])
            }
        }
    }

    private func bumpIdleTimerLocked() {
        idleTimer?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.teardownLocked(error: AIMCPError.processExited("Idle timeout"))
        }
        idleTimer = item
        queue.asyncAfter(deadline: .now() + idleTimeoutSeconds, execute: item)
    }

    private func teardownLocked(error: Error) {
        idleTimer?.cancel()
        idleTimer = nil
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        stderrPipe?.fileHandleForReading.readabilityHandler = nil
        let hadProcess = process != nil
        if let proc = process {
            process = nil
            if proc.isRunning {
                proc.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
                    if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
                }
            }
        }
        stdinPipe = nil
        stdoutPipe = nil
        stderrPipe = nil
        stdoutBuffer.removeAll(keepingCapacity: false)
        initialized = false

        let waiters = pending
        pending.removeAll()
        for (_, cont) in waiters {
            cont.resume(throwing: error)
        }
        if hadProcess {
            onRunningChange(false)
        }
    }

    private static func buildExtendedPATH() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var dirs: [String] = [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "\(home)/.bun/bin",
            "\(home)/.cargo/bin",
            "\(home)/.volta/bin",
            "\(home)/.npm-global/bin"
        ]
        // Include newest NVM node bin if present
        let nvmRoot = "\(home)/.nvm/versions/node"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvmRoot) {
            for v in versions.sorted().reversed() {
                dirs.append("\(nvmRoot)/\(v)/bin")
            }
        }
        if let inherited = ProcessInfo.processInfo.environment["PATH"], !inherited.isEmpty {
            dirs.append(contentsOf: inherited.split(separator: ":").map(String.init))
        }
        dirs.append(contentsOf: ["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
        var seen = Set<String>()
        return dirs.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
    }

    private static func resolveExecutable(_ command: String, searchPath: String) -> String {
        let expanded = (command as NSString).expandingTildeInPath
        if expanded.contains("/") { return expanded }
        let fm = FileManager.default
        for dir in searchPath.split(separator: ":") {
            let candidate = "\(dir)/\(expanded)"
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return expanded
    }
}

