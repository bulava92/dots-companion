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
    private var hintedPeers: [String: PetLinkLANPeer] = [:]
    private var probingPeerIds: Set<String> = []
    private var activeRoomTag: String = ""
    private var myPeerId: String = ""
    private var myDisplayName: String = "Dots"
    private(set) var listeningPort: UInt16 = 0
    private let probeIdentity = ProbeIdentityBox()
    private(set) var discoveredPeers: [String: PetLinkLANPeer] = [:]

    var onPeersChanged: (([String: PetLinkLANPeer]) -> Void)?
    var onIncomingEnvelope: (([String: Any]) -> Void)?
    var onLocalEndpointReady: ((UInt16, [String]) -> Void)?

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
                        guard let self, !stopFlag.isClaimed, self.activeRoomTag == cleanTag else { return }
                        self.listeningPort = port
                        self.probeIdentity.set(roomTag: cleanTag, peerId: peerId, name: self.myDisplayName, port: port)
                        self.startUDPDiscovery(roomTag: cleanTag, peerId: peerId, name: capturedName, tcpPort: port, stopFlag: stopFlag)
                        let addrs = Self.localPrivateIPv4Addresses()
                        if !addrs.isEmpty {
                            self.onLocalEndpointReady?(port, addrs)
                        }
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
        for (pid, peer) in hintedPeers where merged[pid] == nil {
            merged[pid] = peer
        }
        if merged != discoveredPeers {
            discoveredPeers = merged
            onPeersChanged?(merged)
        }
    }

    func localCandidateInfo() -> (port: UInt16, addrs: [String])? {
        guard listeningPort > 0 else { return nil }
        let addrs = Self.localPrivateIPv4Addresses()
        guard !addrs.isEmpty else { return nil }
        return (listeningPort, addrs)
    }

    func pruneHintedPeers(keeping onlinePeerIds: Set<String>) {
        let before = hintedPeers.count
        hintedPeers = hintedPeers.filter { onlinePeerIds.contains($0.key) }
        if hintedPeers.count != before {
            rebuildMergedPeers()
        }
    }

    func probeCandidates(peerId targetPeerId: String, name: String, platform: String, addrs: [String], port: UInt16) {
        let cleanRoom = activeRoomTag
        let localPeer = myPeerId
        let localName = myDisplayName
        let localPort = listeningPort
        guard !cleanRoom.isEmpty, !localPeer.isEmpty, !targetPeerId.isEmpty, targetPeerId != localPeer, port > 0 else { return }
        if bonjourPeers[targetPeerId] != nil || udpPeers[targetPeerId] != nil { return }
        if let existing = hintedPeers[targetPeerId], case .hostPort(let h, let p) = existing.endpoint,
           p.rawValue == port, addrs.contains(String(describing: h)) {
            return
        }
        guard !probingPeerIds.contains(targetPeerId) else { return }
        let validAddrs = Array(Self.filterPrivateIPv4(addrs).prefix(6))
        guard !validAddrs.isEmpty else { return }
        probingPeerIds.insert(targetPeerId)

        let probeObj: [String: Any] = [
            "type": "lan_probe",
            "r": cleanRoom,
            "p": localPeer,
            "n": localName,
            "pl": "macos",
            "port": Int(localPort)
        ]
        guard let probeJson = try? JSONSerialization.data(withJSONObject: probeObj) else {
            probingPeerIds.remove(targetPeerId)
            return
        }
        var lenBE = UInt32(probeJson.count).bigEndian
        var framed = Data(bytes: &lenBE, count: 4)
        framed.append(probeJson)
        let probeFrame = framed
        let workQueue = queue

        DispatchQueue.global(qos: .utility).async { [weak self] in
            var verifiedIP: String?
            var verifiedName = name.isEmpty ? "Dots" : name
            var verifiedPlatform = platform.isEmpty ? "unknown" : platform

            for ip in validAddrs {
                guard let nwPort = NWEndpoint.Port(rawValue: port) else { continue }
                let ep = NWEndpoint.hostPort(host: NWEndpoint.Host(ip), port: nwPort)
                if let ack = Self.probeEndpointSync(ep, probeFrame: probeFrame, on: workQueue),
                   (ack["type"] as? String) == "lan_probe_ack",
                   (ack["r"] as? String) == cleanRoom,
                   (ack["p"] as? String) == targetPeerId {
                    verifiedIP = ip
                    if let n = ack["n"] as? String, !n.isEmpty { verifiedName = n }
                    if let pl = ack["pl"] as? String, !pl.isEmpty { verifiedPlatform = pl }
                    break
                }
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.probingPeerIds.remove(targetPeerId)
                guard self.activeRoomTag == cleanRoom,
                      let ip = verifiedIP,
                      let nwPort = NWEndpoint.Port(rawValue: port) else { return }
                let ep = NWEndpoint.hostPort(host: NWEndpoint.Host(ip), port: nwPort)
                self.hintedPeers[targetPeerId] = PetLinkLANPeer(
                    peerId: targetPeerId,
                    name: verifiedName,
                    platform: verifiedPlatform,
                    endpoint: ep
                )
                self.rebuildMergedPeers()
            }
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

            var directedBcasts: [sockaddr_in] = []
            var lastIfaceScan = Date.distantPast
            var lastBeacon = Date.distantPast
            var lastPrune = Date()
            var buf = [UInt8](repeating: 0, count: 1024)

            while !stopFlag.isClaimed {
                autoreleasepool {
                    let now = Date()
                    if now.timeIntervalSince(lastIfaceScan) >= 15.0 {
                        lastIfaceScan = now
                        directedBcasts = Self.localBroadcastSockaddrs(port: Self.udpDiscoveryPort)
                    }
                    if sendFd >= 0 && now.timeIntervalSince(lastBeacon) >= 3.0 {
                        lastBeacon = now
                        beaconData.withUnsafeBytes { raw in
                            guard let base = raw.baseAddress else { return }
                            for var dst in directedBcasts {
                                withUnsafePointer(to: &dst) { ptr in
                                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                                        _ = sendto(sendFd, base, beaconData.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                                    }
                                }
                            }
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
        myDisplayName = String(displayName.prefix(32))
        probeIdentity.set(roomTag: activeRoomTag, peerId: myPeerId, name: myDisplayName, port: listeningPort)
        var txt = NWTXTRecord()
        txt["r"] = activeRoomTag
        txt["p"] = myPeerId
        txt["n"] = myDisplayName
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
        listeningPort = 0
        probeIdentity.clear()
        bonjourPeers = [:]
        udpPeers = [:]
        hintedPeers = [:]
        probingPeerIds = []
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

        Self.sendFramed(framedData, to: target.endpoint, on: queue) { [weak self] ok in
            Task { @MainActor in
                if !ok, let self,
                   self.hintedPeers[toPeerId] != nil,
                   self.bonjourPeers[toPeerId] == nil,
                   self.udpPeers[toPeerId] == nil {
                    self.hintedPeers.removeValue(forKey: toPeerId)
                    self.rebuildMergedPeers()
                }
                completion(ok)
            }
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

    private final class ProbeIdentityBox: @unchecked Sendable {
        private let lock = NSLock()
        private var roomTag = ""
        private var peerId = ""
        private var name = "Dots"
        private var port: UInt16 = 0

        func set(roomTag: String, peerId: String, name: String, port: UInt16) {
            lock.lock()
            self.roomTag = roomTag
            self.peerId = peerId
            self.name = name
            self.port = port
            lock.unlock()
        }

        func clear() {
            set(roomTag: "", peerId: "", name: "Dots", port: 0)
        }

        func snapshot() -> (roomTag: String, peerId: String, name: String, port: UInt16) {
            lock.lock()
            defer { lock.unlock() }
            return (roomTag, peerId, name, port)
        }
    }

    nonisolated private static func isPrivateIPv4Bytes(_ b0: UInt8, _ b1: UInt8) -> Bool {
        if b0 == 10 { return true }
        if b0 == 172 && (16...31).contains(b1) { return true }
        if b0 == 192 && b1 == 168 { return true }
        return false
    }

    nonisolated private static func filterPrivateIPv4(_ addrs: [String]) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for raw in addrs {
            let ip = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ip.isEmpty, !seen.contains(ip) else { continue }
            var addr = in_addr()
            guard ip.withCString({ inet_pton(AF_INET, $0, &addr) }) == 1 else { continue }
            let h = UInt32(bigEndian: addr.s_addr)
            let b0 = UInt8((h >> 24) & 0xFF)
            let b1 = UInt8((h >> 16) & 0xFF)
            if isPrivateIPv4Bytes(b0, b1) {
                seen.insert(ip)
                out.append(ip)
            }
        }
        return out
    }

    nonisolated static func localPrivateIPv4Addresses() -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(first) }
        var cur: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cur {
            let flags = Int32(ifa.pointee.ifa_flags)
            let up = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let lanCapable = (flags & IFF_BROADCAST) != 0 && (flags & IFF_LOOPBACK) == 0 && (flags & IFF_POINTOPOINT) == 0
            if up && lanCapable, let sa = ifa.pointee.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET) {
                let sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                let h = UInt32(bigEndian: sin.sin_addr.s_addr)
                let b0 = UInt8((h >> 24) & 0xFF)
                let b1 = UInt8((h >> 16) & 0xFF)
                if isPrivateIPv4Bytes(b0, b1) {
                    var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    var inAddr = sin.sin_addr
                    if inet_ntop(AF_INET, &inAddr, &ipBuf, socklen_t(INET_ADDRSTRLEN)) != nil {
                        let ip = String(cString: ipBuf)
                        if !seen.contains(ip) {
                            seen.insert(ip)
                            result.append(ip)
                        }
                    }
                }
            }
            cur = ifa.pointee.ifa_next
        }
        return Array(result.prefix(6))
    }

    nonisolated private static func localBroadcastSockaddrs(port: UInt16) -> [sockaddr_in] {
        var result: [sockaddr_in] = []
        var seen = Set<UInt32>()
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(first) }
        var cur: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cur {
            let flags = Int32(ifa.pointee.ifa_flags)
            let up = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let bcastCapable = (flags & IFF_BROADCAST) != 0 && (flags & IFF_LOOPBACK) == 0 && (flags & IFF_POINTOPOINT) == 0
            if up && bcastCapable,
               let sa = ifa.pointee.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET),
               let nm = ifa.pointee.ifa_netmask, nm.pointee.sa_family == sa_family_t(AF_INET) {
                let ip = UInt32(bigEndian: sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr })
                let mask = UInt32(bigEndian: nm.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr })
                if mask != 0 && mask != 0xFFFF_FFFF {
                    let bcastHost = (ip & mask) | ~mask
                    if bcastHost != 0xFFFF_FFFF && !seen.contains(bcastHost) {
                        seen.insert(bcastHost)
                        var sin = sockaddr_in()
                        sin.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                        sin.sin_family = sa_family_t(AF_INET)
                        sin.sin_port = port.bigEndian
                        sin.sin_addr = in_addr(s_addr: bcastHost.bigEndian)
                        result.append(sin)
                    }
                }
            }
            cur = ifa.pointee.ifa_next
        }
        return result
    }

    nonisolated private static func probeEndpointSync(
        _ endpoint: NWEndpoint,
        probeFrame: Data,
        on queue: DispatchQueue
    ) -> [String: Any]? {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let conn = NWConnection(to: endpoint, using: params)
        let once = OnceFlag()
        let sem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var value: [String: Any]? }
        let box = Box()

        let finish: @Sendable ([String: Any]?) -> Void = { ack in
            guard once.claim() else { return }
            box.value = ack
            conn.cancel()
            sem.signal()
        }

        queue.asyncAfter(deadline: .now() + 1.5) {
            finish(nil)
        }

        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                conn.send(content: probeFrame, completion: .contentProcessed { err in
                    guard err == nil else { finish(nil); return }
                    conn.receive(minimumIncompleteLength: 4, maximumLength: 4) { hdr, _, _, hErr in
                        guard hErr == nil, let hdr, hdr.count == 4 else { finish(nil); return }
                        let len = Int(hdr.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian })
                        guard len > 0, len <= 4096 else { finish(nil); return }
                        conn.receive(minimumIncompleteLength: len, maximumLength: len) { body, _, _, bErr in
                            guard bErr == nil, let body, body.count == len,
                                  let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                                finish(nil)
                                return
                            }
                            finish(obj)
                        }
                    }
                })
            case .failed, .cancelled:
                finish(nil)
            default:
                break
            }
        }
        conn.start(queue: queue)
        _ = sem.wait(timeout: .now() + 2.0)
        return box.value
    }

    nonisolated private static func remoteIPv4String(from conn: NWConnection) -> String? {
        let ep = conn.currentPath?.remoteEndpoint ?? conn.endpoint
        guard case .hostPort(let host, _) = ep else { return nil }
        let v4: IPv4Address?
        switch host {
        case .ipv4(let addr): v4 = addr
        case .ipv6(let addr6): v4 = addr6.asIPv4
        default: v4 = nil
        }
        guard let v4 else { return nil }
        let bytes = Array(v4.rawValue)
        if bytes.count == 4 && isPrivateIPv4Bytes(bytes[0], bytes[1]) {
            return "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
        }
        return nil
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
                guard bodyErr == nil, let bodyData, bodyData.count == length,
                      let obj = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] else {
                    conn.cancel()
                    return
                }
                if (obj["type"] as? String) == "lan_probe" {
                    guard let self else { conn.cancel(); return }
                    let ident = self.probeIdentity.snapshot()
                    guard !ident.roomTag.isEmpty,
                          (obj["r"] as? String) == ident.roomTag,
                          let pId = obj["p"] as? String, !pId.isEmpty, pId != ident.peerId else {
                        conn.cancel()
                        return
                    }
                    let ackObj: [String: Any] = [
                        "type": "lan_probe_ack",
                        "r": ident.roomTag,
                        "p": ident.peerId,
                        "n": ident.name,
                        "pl": "macos",
                        "port": Int(ident.port)
                    ]
                    if let ackJson = try? JSONSerialization.data(withJSONObject: ackObj) {
                        var ackLen = UInt32(ackJson.count).bigEndian
                        var ackFrame = Data(bytes: &ackLen, count: 4)
                        ackFrame.append(ackJson)
                        conn.send(content: ackFrame, completion: .contentProcessed { _ in
                            conn.cancel()
                        })
                    } else {
                        conn.cancel()
                    }
                    if let remoteIP = Self.remoteIPv4String(from: conn),
                       let pPort = obj["port"] as? Int, pPort > 0, pPort <= 65535 {
                        let pName = (obj["n"] as? String) ?? "Dots"
                        let pPlat = (obj["pl"] as? String) ?? "unknown"
                        Task { @MainActor [weak self] in
                            self?.probeCandidates(peerId: pId, name: pName, platform: pPlat, addrs: [remoteIP], port: UInt16(pPort))
                        }
                    }
                    return
                }
                conn.cancel()
                Task { @MainActor [weak self] in
                    self?.onIncomingEnvelope?(obj)
                }
            }
        }
    }
}

extension PetLinkManager {
    func statusRelayBody(for room: PetLinkRoom?) -> [String: Any] {
        var body: [String: Any] = ["kind": "status", "status": myStatus.rawValue]
        let isTargetActive = (room == nil || room?.id == activeRoomId)
        if isTargetActive, let info = lanTransport.localCandidateInfo() {
            body["lanPort"] = Int(info.port)
            body["lanAddrs"] = info.addrs
        }
        return body
    }

    func handleIncomingLANHint(from body: [String: Any], peerId senderId: String, name: String, platform: String, roomId: String) {
        guard roomId == activeRoomId, !senderId.isEmpty,
              let portInt = body["lanPort"] as? Int, portInt > 0, portInt <= 65535,
              let addrs = body["lanAddrs"] as? [String], !addrs.isEmpty else { return }
        lanTransport.probeCandidates(peerId: senderId, name: name, platform: platform, addrs: addrs, port: UInt16(portInt))
    }

    func announceLocalLANEndpointIfReady() {
        guard isConnected, let room = activeRoom else { return }
        let roomPeers = peersByRoom[room.id] ?? peers
        guard roomPeers.contains(where: { $0.peerId != peerId }) else { return }
        sendEphemeralRelay(statusRelayBody(for: room), room: room, targetOverride: nil)
    }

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
