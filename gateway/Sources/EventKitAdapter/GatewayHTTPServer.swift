import Darwin
import Foundation

struct GatewayHTTPRequest {
    let method: String
    let path: String
    let headers: [String: [String]] // lowercased header name -> all values
    let body: Data

    func values(for name: String) -> [String] {
        headers[name.lowercased()] ?? []
    }
}

struct GatewayHTTPResponse {
    let status: Int
    var headers: [(String, String)] = []
    var body: Data = Data()

    static func json(_ status: Int, _ object: Any, extraHeaders: [(String, String)] = []) -> GatewayHTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data("{}".utf8)
        var hdrs = [("Content-Type", "application/json")]
        hdrs.append(contentsOf: extraHeaders)
        return GatewayHTTPResponse(status: status, headers: hdrs, body: data)
    }

    static func empty(_ status: Int, extraHeaders: [(String, String)] = []) -> GatewayHTTPResponse {
        GatewayHTTPResponse(status: status, headers: extraHeaders, body: Data())
    }
}

final class GatewayHTTPServer {
    private let port: UInt16
    private let maxBodyBytes: Int = 32_768
    private var listenFD: Int32 = -1
    private let handler: (GatewayHTTPRequest) async -> GatewayHTTPResponse

    init(port: UInt16, handler: @escaping (GatewayHTTPRequest) async -> GatewayHTTPResponse) {
        self.port = port
        self.handler = handler
    }

    func start() throws {
        signal(SIGPIPE, SIG_IGN)
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            Darwin.close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EADDRINUSE)
        }
        guard Darwin.listen(fd, 64) == 0 else {
            Darwin.close(fd)
            throw POSIXError(.EIO)
        }
        self.listenFD = fd

        let acceptQueue = DispatchQueue(label: "guru.shd.dots.gateway.accept", qos: .userInitiated)
        let workerQueue = DispatchQueue(label: "guru.shd.dots.gateway.worker", qos: .userInitiated, attributes: .concurrent)

        acceptQueue.async { [weak self] in
            guard let self else { return }
            while self.listenFD >= 0 {
                var peer = sockaddr_in()
                var peerLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let clientFD = withUnsafeMutablePointer(to: &peer) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.accept(self.listenFD, $0, &peerLen)
                    }
                }
                if clientFD < 0 {
                    if errno == EINTR { continue }
                    break
                }
                let isLoopback = peer.sin_addr.s_addr == inet_addr("127.0.0.1")
                workerQueue.async {
                    self.serveClient(clientFD, isLoopback: isLoopback)
                }
            }
        }
    }

    func stop() {
        if listenFD >= 0 {
            Darwin.close(listenFD)
            listenFD = -1
        }
    }

    private func serveClient(_ fd: Int32, isLoopback: Bool) {
        defer { Darwin.close(fd) }
        var tv = timeval(tv_sec: 15, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        guard isLoopback else {
            writeResponse(fd, .json(403, ["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32600, "message": "Forbidden"]]))
            return
        }

        guard let request = readRequest(fd) else {
            writeResponse(fd, .json(400, ["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32600, "message": "Invalid request"]]))
            return
        }

        let allowedHosts: Set<String> = ["127.0.0.1:\(port)", "localhost:\(port)"]
        let hosts = request.values(for: "host")
        if hosts.count != 1 || !allowedHosts.contains(hosts[0])
            || !request.values(for: "origin").isEmpty
            || !request.values(for: "transfer-encoding").isEmpty
        {
            writeResponse(fd, .json(403, ["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32600, "message": "Forbidden"]]))
            return
        }

        let sem = DispatchSemaphore(value: 0)
        var outResponse: GatewayHTTPResponse = .empty(500)
        Task {
            outResponse = await self.handler(request)
            sem.signal()
        }
        sem.wait()
        writeResponse(fd, outResponse)
    }

    private func readRequest(_ fd: Int32) -> GatewayHTTPRequest? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let headerLimit = 16_384
        var headerEnd: Range<Data.Index>? = nil
        let separator = Data("\r\n\r\n".utf8)

        while headerEnd == nil {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { return nil }
            buffer.append(contentsOf: chunk[0..<n])
            headerEnd = buffer.range(of: separator)
            if headerEnd == nil && buffer.count > headerLimit { return nil }
        }

        guard let sepRange = headerEnd else { return nil }
        let headerData = buffer[..<sepRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let method = String(parts[0])
        let rawPath = String(parts[1])
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath

        var headers: [String: [String]] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key, default: []].append(val)
        }

        let lenValues = headers["content-length"] ?? []
        var expectedLen = 0
        if !lenValues.isEmpty {
            guard lenValues.count == 1,
                  let parsed = Int(lenValues[0]),
                  parsed >= 0, parsed <= maxBodyBytes
            else { return nil }
            expectedLen = parsed
        }

        var body = Data(buffer[sepRange.upperBound...])
        if body.count > expectedLen {
            body = body.prefix(expectedLen)
        }
        while body.count < expectedLen {
            let need = min(chunk.count, expectedLen - body.count)
            let n = Darwin.read(fd, &chunk, need)
            if n <= 0 { return nil }
            body.append(contentsOf: chunk[0..<n])
        }

        return GatewayHTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private func writeResponse(_ fd: Int32, _ response: GatewayHTTPResponse) {
        let reason: String
        switch response.status {
        case 200: reason = "OK"
        case 202: reason = "Accepted"
        case 204: reason = "No Content"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 403: reason = "Forbidden"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        case 406: reason = "Not Acceptable"
        case 503: reason = "Service Unavailable"
        default: reason = "Error"
        }
        var head = "HTTP/1.1 \(response.status) \(reason)\r\n"
        head += "Server: DotsGateway\r\n"
        for (k, v) in response.headers {
            head += "\(k): \(v)\r\n"
        }
        head += "Cache-Control: no-store\r\n"
        head += "X-Content-Type-Options: nosniff\r\n"
        head += "Connection: close\r\n"
        head += "Content-Length: \(response.body.count)\r\n\r\n"

        var out = Data(head.utf8)
        out.append(response.body)
        out.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var sent = 0
            while sent < out.count {
                let n = Darwin.write(fd, base.advanced(by: sent), out.count - sent)
                if n <= 0 { break }
                sent += n
            }
        }
    }
}
