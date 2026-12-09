import Darwin
import Foundation
import Network

struct PetLinkLANPeer: Equatable {
    let peerId: String
    let name: String
    let platform: String
    let endpoint: NWEndpoint

    static func == (lhs: PetLinkLANPeer, rhs: PetLinkLANPeer) -> Bool {
        lhs.peerId == rhs.peerId && lhs.name == rhs.name && lhs.platform == rhs.platform
    }
}

/// Zero-dependency LAN P2P transport for Pet Link using Apple Network.framework (Bonjour + TCP).
/// Messages use the exact same AES-256-GCM E2EE envelope as the WebSocket relay,
/// framed with a 4-byte big-endian length header.
@MainActor
final class PetLinkLANTransport {
    nonisolated static let serviceType = "_dots-petlink._tcp"
    nonisolated static let udpDiscoveryPort: UInt16 = 41877
    nonisolated static let maxPayloadBytes = 36 * 1024 * 1024 // 36 MB direct LAN limit (~25 MB file after base64)

    private let queue = DispatchQueue(label: "guru.shd.alya.petlink.lan", qos: .utility)
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var udpRunning = false
    private var udpStopFlag: OnceFlag?
    private var bonjourPeers: [String: PetLinkLANPeer] = [:]
    private var udpPeers: [String: (peer: PetLinkLANPeer, seenAt: Date)] = [:]
    private var activeRoomTag: String = ""
    private var myPeerId: String = ""
    private var myDisplayName: String = "Dots"
    private(set) var discoveredPeers: [String: PetLinkLANPeer] = [:]

    var onPeersChanged: (([String: PetLinkLANPeer]) -> Void)?
    var onIncomingEnvelope: (([String: Any]) -> Void)?

    func start(roomTag: String, peerId: String, displayName: String) {
        stop()
        let cleanTag = String(roomTag.prefix(16))
        guard !cleanTag.isEmpty, !peerId.isEmpty else { return }
        activeRoomTag = cleanTag
        myPeerId = peerId
        myDisplayName = String(displayName.prefix(32))

        // 1. Start TCP listener advertised via Bonjour (+ cross-platform UDP beacon once port is ready)
        let stopFlag = OnceFlag()
        udpStopFlag = stopFlag
        do {
            let params = NWParameters.tcp
            params.includePeerToPeer = true
            let tcpListener = try NWListener(using: params)
            var txt = NWTXTRecord()
            txt["r"] = cleanTag
            txt["p"] = peerId
            txt["n"] = myDisplayName
            txt["pl"] = "macos"
            tcpListener.service = NWListener.Service(
                name: "dots-\(String(peerId.prefix(8)))",
                type: Self.serviceType,
                domain: nil,
                txtRecord: txt
            )
            tcpListener.newConnectionHandler = { [weak self] conn in
                self?.handleIncomingConnection(conn)
            }
            let capturedName = myDisplayName
            tcpListener.stateUpdateHandler = { [weak self] state in
                if case .ready = state, let port = tcpListener.port?.rawValue, port > 0 {
                    Task { @MainActor [weak self] in
                        self?.startUDPDiscovery(roomTag: cleanTag, peerId: peerId, name: capturedName, tcpPort: port, stopFlag: stopFlag)
                    }
                }
            }
            tcpListener.start(queue: queue)
            listener = tcpListener
        } catch {
            // Non-fatal: WebSocket relay remains available
        }

        // 2. Start Bonjour browser for macOS peers in the same room
        let browseParams = NWParameters.tcp
        browseParams.includePeerToPeer = true
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: Self.serviceType, domain: nil)
        let nwBrowser = NWBrowser(for: descriptor, using: browseParams)
        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            var matched: [String: PetLinkLANPeer] = [:]
            for result in results {
                guard case .bonjour(let txt) = result.metadata else { continue }
                guard let r = txt["r"], r == cleanTag,
                      let pid = txt["p"], !pid.isEmpty, pid != peerId else { continue }
                let name = txt["n"]?.isEmpty == false ? txt["n"]! : "Dots"
                let platform = txt["pl"]?.isEmpty == false ? txt["pl"]! : "macos"
                matched[pid] = PetLinkLANPeer(
                    peerId: pid,
                    name: name,
                    platform: platform,
                    endpoint: result.endpoint
                )
            }
            Task { @MainActor [weak self] in
                guard let self, self.activeRoomTag == cleanTag else { return }
                self.bonjourPeers = matched
                self.rebuildMergedPeers()
            }
        }
        nwBrowser.start(queue: queue)
        browser = nwBrowser
    }

    private func rebuildMergedPeers() {
        let now = Date()
        udpPeers = udpPeers.filter { now.timeIntervalSince($0.value.seenAt) < 12.0 }
        var merged = bonjourPeers
        for (pid, entry) in udpPeers where merged[pid] == nil {
            merged[pid] = entry.peer
        }
        if merged != discoveredPeers {
            discoveredPeers = merged
            onPeersChanged?(merged)
        }
    }

    private func startUDPDiscovery(roomTag: String, peerId: String, name: String, tcpPort: UInt16, stopFlag: OnceFlag) {
        guard !udpRunning, !stopFlag.isClaimed, activeRoomTag == roomTag else { return }
        udpRunning = true
        let beaconObj: [String: Any] = [
            "t": "dots-lan",
            "r": roomTag,
            "p": peerId,
            "n": name,
            "pl": "macos",
            "port": Int(tcpPort)
        ]
        guard let beaconData = try? JSONSerialization.data(withJSONObject: beaconObj) else { return }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            var recvFd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            if recvFd >= 0 {
                var yes: Int32 = 1
                setsockopt(recvFd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
                setsockopt(recvFd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = Self.udpDiscoveryPort.bigEndian
                addr.sin_addr = in_addr(s_addr: INADDR_ANY)
                let bindOk = withUnsafePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.bind(recvFd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                    }
                }
                if bindOk {
                    _ = fcntl(recvFd, F_SETFL, O_NONBLOCK)
                } else {
                    Darwin.close(recvFd)
                    recvFd = -1
                }
            }

            let sendFd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            if sendFd >= 0 {
                var yes: Int32 = 1
                setsockopt(sendFd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
            }

            var bcastAddr = sockaddr_in()
            bcastAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            bcastAddr.sin_family = sa_family_t(AF_INET)
            bcastAddr.sin_port = Self.udpDiscoveryPort.bigEndian
            bcastAddr.sin_addr = in_addr(s_addr: INADDR_BROADCAST)

            var lastBeacon = Date.distantPast
            var lastPrune = Date()
            var buf = [UInt8](repeating: 0, count: 1024)

            while !stopFlag.isClaimed {
                let now = Date()
                if sendFd >= 0 && now.timeIntervalSince(lastBeacon) >= 3.0 {
                    lastBeacon = now
                    beaconData.withUnsafeBytes { raw in
                        guard let base = raw.baseAddress else { return }
                        withUnsafePointer(to: &bcastAddr) { ptr in
                            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                                _ = sendto(sendFd, base, beaconData.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                            }
                        }
                    }
                }

                if recvFd >= 0 {
                    while true {
                        var srcAddr = sockaddr_in()
                        var srcLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                        let n = withUnsafeMutablePointer(to: &srcAddr) { ptr in
                            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                                recvfrom(recvFd, &buf, buf.count, 0, sa, &srcLen)
                            }
                        }
                        if n <= 0 { break }
                        let data = Data(buf[0..<n])
                        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              (obj["t"] as? String) == "dots-lan",
                              (obj["r"] as? String) == roomTag,
                              let pid = obj["p"] as? String, !pid.isEmpty, pid != peerId,
                              let portNum = obj["port"] as? Int, portNum > 0, portNum <= 65535 else { continue }
                        var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                        var inAddr = srcAddr.sin_addr
                        guard inet_ntop(AF_INET, &inAddr, &ipBuf, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
                        let ipStr = String(cString: ipBuf)
                        let pName = (obj["n"] as? String)?.isEmpty == false ? (obj["n"] as! String) : "Dots"
                        let pPlat = (obj["pl"] as? String)?.isEmpty == false ? (obj["pl"] as! String) : "windows"
                        if let nwPort = NWEndpoint.Port(rawValue: UInt16(portNum)) {
                            let ep = NWEndpoint.hostPort(host: NWEndpoint.Host(ipStr), port: nwPort)
                            let lanPeer = PetLinkLANPeer(peerId: pid, name: pName, platform: pPlat, endpoint: ep)
                            Task { @MainActor [weak self] in
                                guard let self, self.activeRoomTag == roomTag else { return }
                                self.udpPeers[pid] = (lanPeer, Date())
                                self.rebuildMergedPeers()
                            }
                        }
                    }
                }

                if now.timeIntervalSince(lastPrune) >= 4.0 {
                    lastPrune = now
                    Task { @MainActor [weak self] in
                        self?.rebuildMergedPeers()
                    }
                }
                if recvFd >= 0 {
                    var pfd = pollfd(fd: recvFd, events: Int16(POLLIN), revents: 0)
                    _ = Darwin.poll(&pfd, 1, 2500)
                } else {
                    Thread.sleep(forTimeInterval: 2.5)
                }
            }

            if recvFd >= 0 { close(recvFd) }
            if sendFd >= 0 { close(sendFd) }
        }
    }

    func updateDisplayName(_ displayName: String) {
        guard !activeRoomTag.isEmpty, !myPeerId.isEmpty, let tcpListener = listener else { return }
        var txt = NWTXTRecord()
        txt["r"] = activeRoomTag
        txt["p"] = myPeerId
        txt["n"] = String(displayName.prefix(32))
        txt["pl"] = "macos"
        tcpListener.service = NWListener.Service(
            name: "dots-\(String(myPeerId.prefix(8)))",
            type: Self.serviceType,
            domain: nil,
            txtRecord: txt
        )
    }

    func stop() {
        _ = udpStopFlag?.claim()
        udpStopFlag = nil
        udpRunning = false
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        activeRoomTag = ""
        bonjourPeers = [:]
        udpPeers = [:]
        if !discoveredPeers.isEmpty {
            discoveredPeers = [:]
            onPeersChanged?([:])
        }
    }

    func hasPeer(_ peerId: String) -> Bool {
        discoveredPeers[peerId] != nil
    }

    func sendAsync(envelope: [String: Any], toPeerId: String) async -> Bool {
        await withCheckedContinuation { cont in
            self.send(envelope: envelope, toPeerId: toPeerId) { ok in
                cont.resume(returning: ok)
            }
        }
    }

    func send(envelope: [String: Any], toPeerId: String, completion: @escaping @MainActor (Bool) -> Void) {
        guard let target = discoveredPeers[toPeerId],
              let jsonData = try? JSONSerialization.data(withJSONObject: envelope),
              jsonData.count <= Self.maxPayloadBytes else {
            completion(false)
            return
        }

        var lenBE = UInt32(jsonData.count).bigEndian
        var mutableFramed = Data(bytes: &lenBE, count: 4)
        mutableFramed.append(jsonData)
        let framedData = mutableFramed

        Self.sendFramed(framedData, to: target.endpoint, on: queue) { ok in
            Task { @MainActor in completion(ok) }
        }
    }

    private final class OnceFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        var isClaimed: Bool {
            lock.lock()
            defer { lock.unlock() }
            return done
        }
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }

    nonisolated private static func sendFramed(
        _ framedData: Data,
        to endpoint: NWEndpoint,
        on queue: DispatchQueue,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let conn = NWConnection(to: endpoint, using: params)
        let once = OnceFlag()

        let finish: @Sendable (Bool) -> Void = { ok in
            guard once.claim() else { return }
            conn.cancel()
            completion(ok)
        }

        let timeoutSec: Double = framedData.count > 512_000 ? 8.0 : 2.5
        queue.asyncAfter(deadline: .now() + timeoutSec) {
            finish(false)
        }

        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                conn.send(content: framedData, completion: .contentProcessed { err in
                    finish(err == nil)
                })
            case .failed, .cancelled:
                finish(false)
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    nonisolated private func handleIncomingConnection(_ conn: NWConnection) {
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.receiveFramedEnvelope(on: conn)
            case .failed, .cancelled:
                conn.cancel()
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    nonisolated private func receiveFramedEnvelope(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] headerData, _, _, err in
            guard err == nil, let headerData, headerData.count == 4 else {
                conn.cancel()
                return
            }
            let rawLen = headerData.withUnsafeBytes { ptr -> UInt32 in
                ptr.loadUnaligned(as: UInt32.self).bigEndian
            }
            let length = Int(rawLen)
            guard length > 0, length <= Self.maxPayloadBytes else {
                conn.cancel()
                return
            }
            conn.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] bodyData, _, _, bodyErr in
                defer { conn.cancel() }
                guard bodyErr == nil, let bodyData, bodyData.count == length,
                      let obj = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] else {
                    return
                }
                Task { @MainActor [weak self] in
                    self?.onIncomingEnvelope?(obj)
                }
            }
        }
    }
}

extension PetLinkManager {
    func sendEphemeralRelay(_ body: [String: Any], room: PetLinkRoom? = nil, targetOverride: String? = "__default__") {
        guard canSendNow else { return }
        let targetId: String? = (targetOverride == "__default__") ? selectedTargetPeerId : targetOverride
        guard let envelope = makeEnvelope(id: UUID().uuidString.lowercased(), at: Date().timeIntervalSince1970, body: body, toPeerId: targetId, room: room) else { return }
        if room == nil || room?.id == activeRoomId {
            if let tid = targetId, !tid.isEmpty, lanTransport.hasPeer(tid) {
                lanTransport.send(envelope: envelope, toPeerId: tid) { [weak self] ok in
                    if !ok, let self, let task = self.socketTask, self.isConnected {
                        self.sendRawJSON(envelope, on: task)
                    }
                }
                return
            }
            if targetId == nil && !lanPeerIds.isEmpty {
                var usedLAN = false
                for pid in Array(lanPeerIds) where lanTransport.hasPeer(pid) {
                    usedLAN = true
                    lanTransport.send(envelope: envelope, toPeerId: pid) { [weak self] ok in
                        if !ok, let self, let task = self.socketTask, self.isConnected {
                            var fallbackEnv = envelope
                            fallbackEnv["toPeerId"] = pid
                            self.sendRawJSON(fallbackEnv, on: task)
                        }
                    }
                }
                let hasNonLan = otherPeers.contains { !lanPeerIds.contains($0.peerId) }
                if let task = socketTask, isConnected, (!usedLAN || hasNonLan) {
                    sendRawJSON(envelope, on: task)
                }
                return
            }
        }
        if let task = socketTask, isConnected {
            sendRawJSON(envelope, on: task)
        }
    }
}
