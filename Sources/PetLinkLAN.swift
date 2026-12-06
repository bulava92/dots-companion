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
    nonisolated static let maxPayloadBytes = 22 * 1024 * 1024 // 22 MB direct LAN limit (~15 MB file after base64)

    private let queue = DispatchQueue(label: "guru.shd.alya.petlink.lan", qos: .utility)
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var activeRoomTag: String = ""
    private var myPeerId: String = ""
    private(set) var discoveredPeers: [String: PetLinkLANPeer] = [:]

    var onPeersChanged: (([String: PetLinkLANPeer]) -> Void)?
    var onIncomingEnvelope: (([String: Any]) -> Void)?

    func start(roomTag: String, peerId: String, displayName: String) {
        stop()
        let cleanTag = String(roomTag.prefix(16))
        guard !cleanTag.isEmpty, !peerId.isEmpty else { return }
        activeRoomTag = cleanTag
        myPeerId = peerId

        // 1. Start TCP listener advertised via Bonjour
        do {
            let params = NWParameters.tcp
            params.includePeerToPeer = true
            let tcpListener = try NWListener(using: params)
            var txt = NWTXTRecord()
            txt["r"] = cleanTag
            txt["p"] = peerId
            txt["n"] = String(displayName.prefix(32))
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
            tcpListener.stateUpdateHandler = { _ in }
            tcpListener.start(queue: queue)
            listener = tcpListener
        } catch {
            // Non-fatal: WebSocket relay remains available
        }

        // 2. Start Bonjour browser for peers in the same room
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
                self.discoveredPeers = matched
                self.onPeersChanged?(matched)
            }
        }
        nwBrowser.start(queue: queue)
        browser = nwBrowser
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
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        activeRoomTag = ""
        if !discoveredPeers.isEmpty {
            discoveredPeers = [:]
            onPeersChanged?([:])
        }
    }

    func hasPeer(_ peerId: String) -> Bool {
        discoveredPeers[peerId] != nil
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
                ptr.load(as: UInt32.self).bigEndian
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
