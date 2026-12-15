import Foundation

// MARK: - SSE Streaming Engine for AIBrainClient (with full Tool Calling support)

extension AIBrainClient {
    struct StreamTurnResult {
        var text: String = ""
        var openAIToolCalls: [[String: Any]] = []
        var responsesId: String? = nil
        var responsesFunctionCalls: [[String: Any]] = []
        var claudeBlocks: [[String: Any]] = []
        var geminiParts: [[String: Any]] = []
        var geminiFunctionCalls: [[String: Any]] = []
    }

    private func makeStreamSession(for url: URL) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 90
        cfg.timeoutIntervalForResource = 180
        if let host = url.host?.lowercased(), host == "127.0.0.1" || host == "localhost" || host == "::1" {
            cfg.connectionProxyDictionary = [:]
        }
        return URLSession(configuration: cfg)
    }

    private func streamSSE(
        url: URL,
        headers: [String: String],
        body: [String: Any],
        onEvent: (_ eventName: String?, _ data: String) async -> Void
    ) async throws {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let session = makeStreamSession(for: url)
        defer { session.finishTasksAndInvalidate() }

        let (bytes, response) = try await session.bytes(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            var errBuf = Data()
            for try await b in bytes {
                errBuf.append(b)
                if errBuf.count >= 4096 { break }
            }
            throw AIBrainError.httpError(code, String(data: errBuf, encoding: .utf8) ?? "")
        }

        var currentEvent: String? = nil
        var dataLines: [String] = []
        var lineBuffer = Data()

        func flushEvent() async {
            guard !dataLines.isEmpty else {
                currentEvent = nil
                return
            }
            let payload = dataLines.joined(separator: "\n")
            let ev = currentEvent
            currentEvent = nil
            dataLines.removeAll(keepingCapacity: true)
            await onEvent(ev, payload)
        }

        for try await byte in bytes {
            if byte == 0x0A { // '\n'
                if lineBuffer.last == 0x0D { lineBuffer.removeLast() } // strip '\r'
                let line = String(data: lineBuffer, encoding: .utf8) ?? ""
                lineBuffer.removeAll(keepingCapacity: true)
                if line.isEmpty {
                    await flushEvent()
                } else if line.hasPrefix(":") {
                    continue
                } else if line.hasPrefix("event:") {
                    currentEvent = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("data:") {
                    var value = String(line.dropFirst(5))
                    if value.hasPrefix(" ") { value.removeFirst() }
                    dataLines.append(value)
                }
            } else {
                lineBuffer.append(byte)
            }
        }
        if !lineBuffer.isEmpty {
            if lineBuffer.last == 0x0D { lineBuffer.removeLast() }
            let line = String(data: lineBuffer, encoding: .utf8) ?? ""
            if line.hasPrefix("data:") {
                var value = String(line.dropFirst(5))
                if value.hasPrefix(" ") { value.removeFirst() }
                dataLines.append(value)
            }
        }
        await flushEvent()
    }

    // MARK: - 1. OpenAI Responses API Stream

    func streamOpenAIResponsesStep(
        url: URL,
        headers: [String: String],
        payload: [String: Any],
        onTextDelta: (@MainActor (String) -> Void)?
    ) async throws -> StreamTurnResult {
        var reqBody = payload
        reqBody["stream"] = true
        var result = StreamTurnResult()
        var fnCallsById: [String: [String: Any]] = [:]
        var fnCallOrder: [String] = []

        try await streamSSE(url: url, headers: headers, body: reqBody) { eventName, data in
            guard data != "[DONE]",
                  let raw = data.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return }
            let kind = (obj["type"] as? String) ?? eventName ?? ""
            switch kind {
            case "response.created":
                if let resp = obj["response"] as? [String: Any], let id = resp["id"] as? String {
                    result.responsesId = id
                }
            case "response.output_text.delta":
                if let delta = obj["delta"] as? String, !delta.isEmpty {
                    result.text += delta
                    if let onTextDelta { await onTextDelta(delta) }
                }
            case "response.output_item.done":
                if let item = obj["item"] as? [String: Any], (item["type"] as? String) == "function_call" {
                    let cid = (item["call_id"] as? String) ?? (item["id"] as? String) ?? UUID().uuidString
                    if fnCallsById[cid] == nil { fnCallOrder.append(cid) }
                    fnCallsById[cid] = item
                }
            case "response.completed":
                if let resp = obj["response"] as? [String: Any] {
                    if let id = resp["id"] as? String { result.responsesId = id }
                    if let output = resp["output"] as? [[String: Any]] {
                        for item in output {
                            let itemType = item["type"] as? String ?? ""
                            if itemType == "function_call" {
                                let cid = (item["call_id"] as? String) ?? (item["id"] as? String) ?? UUID().uuidString
                                if fnCallsById[cid] == nil { fnCallOrder.append(cid) }
                                fnCallsById[cid] = item
                            } else if itemType == "message", result.text.isEmpty,
                                      let content = item["content"] as? [[String: Any]] {
                                let joined = content.compactMap { $0["text"] as? String }.joined(separator: "\n")
                                if !joined.isEmpty {
                                    result.text = joined
                                    if let onTextDelta { await onTextDelta(joined) }
                                }
                            }
                        }
                    }
                }
            default:
                break
            }
        }
        result.responsesFunctionCalls = fnCallOrder.compactMap { fnCallsById[$0] }
        return result
    }

    // MARK: - 2. OpenAI-Compatible Chat Completions Stream (DeepSeek, Custom / Ollama)

    func streamOpenAIChatStep(
        url: URL,
        headers: [String: String],
        payload: [String: Any],
        onTextDelta: (@MainActor (String) -> Void)?
    ) async throws -> StreamTurnResult {
        var reqBody = payload
        reqBody["stream"] = true
        var result = StreamTurnResult()

        struct PartialTC {
            var id: String = ""
            var name: String = ""
            var arguments: String = ""
        }
        var partials: [Int: PartialTC] = [:]

        try await streamSSE(url: url, headers: headers, body: reqBody) { _, data in
            guard data != "[DONE]",
                  let raw = data.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let delta = first["delta"] as? [String: Any] else { return }

            if let textChunk = delta["content"] as? String, !textChunk.isEmpty {
                result.text += textChunk
                if let onTextDelta { await onTextDelta(textChunk) }
            }
            if let tcs = delta["tool_calls"] as? [[String: Any]] {
                for tc in tcs {
                    let idx = (tc["index"] as? Int) ?? 0
                    var entry = partials[idx] ?? PartialTC()
                    if let id = tc["id"] as? String, !id.isEmpty { entry.id = id }
                    if let fn = tc["function"] as? [String: Any] {
                        if let name = fn["name"] as? String, !name.isEmpty { entry.name += name }
                        if let args = fn["arguments"] as? String, !args.isEmpty { entry.arguments += args }
                    }
                    partials[idx] = entry
                }
            }
        }

        for idx in partials.keys.sorted() {
            guard let p = partials[idx], !p.name.isEmpty else { continue }
            result.openAIToolCalls.append([
                "id": p.id.isEmpty ? UUID().uuidString : p.id,
                "type": "function",
                "function": [
                    "name": p.name,
                    "arguments": p.arguments.isEmpty ? "{}" : p.arguments
                ]
            ])
        }
        return result
    }

    // MARK: - 3. Anthropic Claude Messages API Stream

    func streamClaudeStep(
        url: URL,
        headers: [String: String],
        payload: [String: Any],
        onTextDelta: (@MainActor (String) -> Void)?
    ) async throws -> StreamTurnResult {
        var reqBody = payload
        reqBody["stream"] = true
        var result = StreamTurnResult()

        struct PartialBlock {
            let type: String
            var id: String = ""
            var name: String = ""
            var text: String = ""
            var inputJSON: String = ""
        }
        var blocksByIndex: [Int: PartialBlock] = [:]

        try await streamSSE(url: url, headers: headers, body: reqBody) { eventName, data in
            guard data != "[DONE]",
                  let raw = data.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return }
            let kind = (obj["type"] as? String) ?? eventName ?? ""
            switch kind {
            case "content_block_start":
                let idx = (obj["index"] as? Int) ?? blocksByIndex.count
                if let cb = obj["content_block"] as? [String: Any], let bType = cb["type"] as? String {
                    var pb = PartialBlock(type: bType)
                    pb.id = (cb["id"] as? String) ?? ""
                    pb.name = (cb["name"] as? String) ?? ""
                    pb.text = (cb["text"] as? String) ?? ""
                    blocksByIndex[idx] = pb
                    if bType == "text", !pb.text.isEmpty {
                        result.text += pb.text
                        if let onTextDelta { await onTextDelta(pb.text) }
                    }
                }
            case "content_block_delta":
                let idx = (obj["index"] as? Int) ?? 0
                guard var pb = blocksByIndex[idx],
                      let delta = obj["delta"] as? [String: Any],
                      let dType = delta["type"] as? String else { return }
                if dType == "text_delta", let chunk = delta["text"] as? String, !chunk.isEmpty {
                    pb.text += chunk
                    blocksByIndex[idx] = pb
                    result.text += chunk
                    if let onTextDelta { await onTextDelta(chunk) }
                } else if dType == "input_json_delta", let chunk = delta["partial_json"] as? String {
                    pb.inputJSON += chunk
                    blocksByIndex[idx] = pb
                }
            default:
                break
            }
        }

        for idx in blocksByIndex.keys.sorted() {
            guard let pb = blocksByIndex[idx] else { continue }
            if pb.type == "text" {
                result.claudeBlocks.append(["type": "text", "text": pb.text])
            } else if pb.type == "tool_use" {
                let inputObj: [String: Any] = {
                    guard !pb.inputJSON.isEmpty,
                          let d = pb.inputJSON.data(using: .utf8),
                          let parsed = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
                    return parsed
                }()
                result.claudeBlocks.append([
                    "type": "tool_use",
                    "id": pb.id.isEmpty ? UUID().uuidString : pb.id,
                    "name": pb.name,
                    "input": inputObj
                ])
            }
        }
        return result
    }

    // MARK: - 4. Google Gemini Stream

    func streamGeminiStep(
        url: URL,
        payload: [String: Any],
        onTextDelta: (@MainActor (String) -> Void)?
    ) async throws -> StreamTurnResult {
        var result = StreamTurnResult()

        try await streamSSE(url: url, headers: ["Content-Type": "application/json"], body: payload) { _, data in
            guard data != "[DONE]",
                  let raw = data.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
                  let candidates = obj["candidates"] as? [[String: Any]],
                  let first = candidates.first,
                  let content = first["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else { return }

            for part in parts {
                if let text = part["text"] as? String, !text.isEmpty {
                    result.text += text
                    if let onTextDelta { await onTextDelta(text) }
                }
                if let fc = part["functionCall"] as? [String: Any] {
                    result.geminiFunctionCalls.append(fc)
                }
                result.geminiParts.append(part)
            }
        }
        return result
    }
}
