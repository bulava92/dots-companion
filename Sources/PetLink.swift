import AppKit
import SwiftUI
import Combine
import CryptoKit
import Foundation

struct PetLinkPeer: Codable, Equatable, Identifiable {
    let peerId: String
    let name: String
    let skin: String
    let eyeColor: String
    let platform: String

    var id: String { peerId }
}

struct PetLinkMessage: Codable, Equatable, Identifiable {
    let id: String
    let direction: String // "in" | "out"
    let kind: String      // "chat" | "reaction" | "card" | "image" | "file"
    let senderName: String
    let senderPlatform: String
    let text: String
    let title: String?
    let effect: String?
    let style: String?
    let at: TimeInterval
    var toPeerId: String? = nil
    var toName: String? = nil
    var imageBase64: String? = nil
    var transport: String? = nil // "lan" | "relay"
    var fileName: String? = nil
    var fileSize: Int? = nil
    var savedFilePath: String? = nil
}

enum PetLinkStatus: Equatable {
    case disabled
    case disconnected
    case connecting
    case connected
    case error(String)

    var label: String {
        switch self {
        case .disabled: return LT("Выключено")
        case .disconnected: return LT("Оффлайн")
        case .connecting: return LT("Подключение…")
        case .connected: return LT("Онлайн")
        case .error(let msg): return L("Ошибка: \(msg)", "Error: \(msg)")
        }
    }

    var color: Color {
        switch self {
        case .connected: return .green
        case .connecting: return .orange
        case .error: return .red
        case .disabled, .disconnected: return .secondary
        }
    }
}

enum PetLinkCrypto {
    static func normalizedCode(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func deriveRoomId(code: String) -> String {
        let input = Data("dots-petlink-room:\(normalizedCode(code))".utf8)
        let digest = SHA256.hash(data: input)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func deriveKey(code: String) -> SymmetricKey {
        let input = Data("dots-petlink-key:\(normalizedCode(code))".utf8)
        let digest = SHA256.hash(data: input)
        return SymmetricKey(data: Data(digest))
    }

    static func encrypt(jsonObject: [String: Any], code: String) -> String? {
        guard let plain = try? JSONSerialization.data(withJSONObject: jsonObject) else { return nil }
        let key = deriveKey(code: code)
        guard let sealed = try? AES.GCM.seal(plain, using: key) else { return nil }
        var combined = Data()
        combined.append(contentsOf: sealed.nonce)
        combined.append(sealed.ciphertext)
        combined.append(sealed.tag)
        return combined.base64EncodedString()
    }

    static func decrypt(base64: String, code: String) -> [String: Any]? {
        guard let raw = Data(base64Encoded: base64), raw.count >= 28 else { return nil }
        let nonceData = raw.prefix(12)
        let tagData = raw.suffix(16)
        let cipherData = raw.dropFirst(12).dropLast(16)
        guard let nonce = try? AES.GCM.Nonce(data: nonceData),
              let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: cipherData, tag: tagData) else { return nil }
        let key = deriveKey(code: code)
        guard let plain = try? AES.GCM.open(box, using: key),
              let obj = try? JSONSerialization.jsonObject(with: plain) as? [String: Any] else { return nil }
        return obj
    }

    static func generateInviteCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var bytes = [UInt8](repeating: 0, count: 12)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let chars = bytes.map { alphabet[Int($0) % alphabet.count] }
        return "\(String(chars[0..<4]))-\(String(chars[4..<8]))-\(String(chars[8..<12]))"
    }
}

@MainActor
final class PetLinkManager: ObservableObject {
    static let shared = PetLinkManager()

    static let enabledKey = "pet-link-enabled"
    static let serverURLKey = "pet-link-server-url"
    static let roomCodeKey = "pet-link-room-code"
    static let e2eeKey = "pet-link-e2ee"
    static let peerIdKey = "pet-link-peer-id"
    static let historyKey = "pet-link-history-v1"
    static let statusKey = "pet-link-presence-status"
    static let displayNameKey = "pet-link-display-name"
    static let downloadDirKey = "pet-link-download-dir"
    static let defaultServerURL = "ws://127.0.0.1:8787/ws"

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            if enabled { connectIfConfigured() } else { disconnect() }
        }
    }
    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: Self.serverURLKey) }
    }
    @Published var roomCode: String {
        didSet { UserDefaults.standard.set(roomCode, forKey: Self.roomCodeKey) }
    }
    @Published var e2eeEnabled: Bool {
        didSet { UserDefaults.standard.set(e2eeEnabled, forKey: Self.e2eeKey) }
    }
    @Published var displayName: String {
        didSet {
            UserDefaults.standard.set(displayName, forKey: Self.displayNameKey)
            scheduleProfileSync()
        }
    }
    @Published var downloadDirectory: String {
        didSet {
            UserDefaults.standard.set(downloadDirectory, forKey: Self.downloadDirKey)
        }
    }

    static var defaultDownloadDirectoryURL: URL {
        let dl = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
        return dl.appendingPathComponent("Dots Companion", isDirectory: true)
    }

    var effectiveDownloadDirectoryURL: URL {
        let trimmed = downloadDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath, isDirectory: true)
        }
        return Self.defaultDownloadDirectoryURL
    }

    @Published var status: PetLinkStatus = .disabled
    @Published var peers: [PetLinkPeer] = []
    @Published var lanPeerIds: Set<String> = []
    @Published var selectedTargetPeerId: String? = nil
    @Published var messages: [PetLinkMessage] = []
    @Published var activeTransfers: [ActiveFileTransfer] = []
    var incomingStreams: [String: IncomingFileStream] = [:]
    @Published var myStatus: PetLinkPresenceStatus = .free {
        didSet {
            UserDefaults.standard.set(myStatus.rawValue, forKey: Self.statusKey)
            broadcastMyStatus()
        }
    }
    @Published var peerStatuses: [String: PetLinkPresenceStatus] = [:]
    @Published var typingPeers: [String: String] = [:]
    @Published var unreadCount: Int = 0
    @Published var isChatWindowVisible: Bool = false {
        didSet {
            if isChatWindowVisible { unreadCount = 0 }
        }
    }

    private let lanTransport = PetLinkLANTransport()
    private var lanPeersMap: [String: PetLinkLANPeer] = [:]
    private var seenMessageIds: [String] = []

    var effectiveDisplayName: String {
        let clean = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { return String(clean.prefix(32)) }
        return profileProvider?().name ?? CompanionBranding.name()
    }

    let peerId: String

    var onIncomingReaction: ((_ fromPeerId: String, _ fromName: String, _ isDirect: Bool, _ effect: String, _ caption: String?) -> Void)?
    var onIncomingCard: ((_ fromPeerId: String, _ fromName: String, _ isDirect: Bool, _ title: String?, _ text: String, _ style: CardStyle, _ speak: Bool?) -> Void)?
    var onIncomingChat: ((_ fromPeerId: String, _ fromName: String, _ isDirect: Bool, _ text: String) -> Void)?
    var onIncomingImage: ((_ fromPeerId: String, _ fromName: String, _ imageData: Data, _ caption: String?, _ isDirect: Bool) -> Void)?
    var onIncomingFile: ((_ fromPeerId: String, _ fromName: String, _ fileName: String, _ savedURL: URL, _ fileSize: Int, _ isDirect: Bool) -> Void)?
    var onPeerTyping: ((_ fromName: String, _ active: Bool) -> Void)?
    var profileProvider: (() -> (name: String, skin: String, eyeColor: String))?

    private var session: URLSession?
    private var socketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    private var lastTypingSentAt: Date = .distantPast
    private var typingStopTask: Task<Void, Never>?
    private var peerTypingTimers: [String: Task<Void, Never>] = [:]
    private var profileSyncTask: Task<Void, Never>?

    static var reactions: [(title: String, symbol: String, effect: String)] {
        [
            (LT("Подмигнуть"), "eye", "wink"),
            (LT("Сердечки"), "heart.fill", "heart"),
            (LT("Помахать"), "hand.wave", "wave"),
            (LT("Попрыгать"), "arrow.up.circle", "hop"),
            (LT("Погладить"), "sparkles", "pet"),
            (LT("Сон"), "moon.zzz.fill", "doze"),
            (LT("Кофе"), "cup.and.saucer.fill", "coffee"),
            (LT("Комета"), "wand.and.stars", "comet"),
            (LT("Конфетти"), "party.popper", "confetti")
        ]
    }

    private init() {
        let d = UserDefaults.standard
        if let existing = d.string(forKey: Self.peerIdKey), !existing.isEmpty {
            self.peerId = existing
        } else {
            let fresh = UUID().uuidString.lowercased()
            d.set(fresh, forKey: Self.peerIdKey)
            self.peerId = fresh
        }
        self.enabled = d.bool(forKey: Self.enabledKey)
        let savedURL = d.string(forKey: Self.serverURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.serverURL = savedURL.isEmpty ? Self.defaultServerURL : savedURL
        self.roomCode = d.string(forKey: Self.roomCodeKey) ?? ""
        self.e2eeEnabled = d.object(forKey: Self.e2eeKey) == nil ? true : d.bool(forKey: Self.e2eeKey)
        self.displayName = d.string(forKey: Self.displayNameKey) ?? ""
        self.downloadDirectory = d.string(forKey: Self.downloadDirKey) ?? ""
        if let rawSt = d.string(forKey: Self.statusKey), let st = PetLinkPresenceStatus(rawValue: rawSt) {
            self.myStatus = st
        }
        self.status = enabled ? .disconnected : .disabled
        loadHistory()
        lanTransport.onPeersChanged = { [weak self] map in
            guard let self else { return }
            self.lanPeersMap = map
            self.lanPeerIds = Set(map.keys)
            self.pruneSelectedTargetIfOffline()
        }
        lanTransport.onIncomingEnvelope = { [weak self] env in
            self?.handleIncomingRelay(env, viaLAN: true)
        }
    }

    func markAllRead() {
        unreadCount = 0
    }

    func notifyTyping(_ active: Bool) {
        guard isConnected else { return }
        if active {
            if Date().timeIntervalSince(lastTypingSentAt) >= 1.8 {
                lastTypingSentAt = Date()
                sendEphemeralRelay(["kind": "typing", "active": true])
            }
            typingStopTask?.cancel()
            typingStopTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(3.2))
                guard !Task.isCancelled, let self else { return }
                self.sendEphemeralRelay(["kind": "typing", "active": false])
            }
        } else {
            typingStopTask?.cancel()
            typingStopTask = nil
            lastTypingSentAt = .distantPast
            sendEphemeralRelay(["kind": "typing", "active": false])
        }
    }

    func broadcastMyStatus() {
        guard isConnected else { return }
        sendEphemeralRelay(["kind": "status", "status": myStatus.rawValue])
    }

    var otherPeers: [PetLinkPeer] {
        var result: [PetLinkPeer] = []
        var seen = Set<String>()
        for p in peers where p.peerId != peerId {
            result.append(p)
            seen.insert(p.peerId)
        }
        for (_, lp) in lanPeersMap where lp.peerId != peerId && !seen.contains(lp.peerId) {
            result.append(PetLinkPeer(peerId: lp.peerId, name: lp.name, skin: "obsidian", eyeColor: "ice", platform: lp.platform))
            seen.insert(lp.peerId)
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var selectedTargetPeer: PetLinkPeer? {
        guard let tid = selectedTargetPeerId else { return nil }
        return otherPeers.first(where: { $0.peerId == tid })
    }

    var isConnected: Bool {
        if case .connected = status { return true }
        return false
    }

    var canSendNow: Bool {
        isConnected || !lanPeerIds.isEmpty
    }

    func hasDuplicateName(_ peer: PetLinkPeer) -> Bool {
        otherPeers.filter { $0.name.caseInsensitiveCompare(peer.name) == .orderedSame }.count > 1
    }

    private func pruneSelectedTargetIfOffline() {
        if let tid = selectedTargetPeerId, !otherPeers.contains(where: { $0.peerId == tid }) {
            selectedTargetPeerId = nil
        }
    }

    func connectIfConfigured() {
        guard enabled else {
            disconnect()
            return
        }
        let cleanRoom = roomCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRoom.isEmpty else {
            disconnect(keepEnabled: true)
            return
        }
        connect()
    }

    func connect() {
        guard enabled else { status = .disabled; return }
        let rawURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRoom = roomCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRoom.isEmpty else {
            status = .error(LT("Укажи код комнаты"))
            return
        }
        guard let url = URL(string: rawURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "ws" || scheme == "wss" else {
            status = .error(LT("URL должен начинаться с ws:// или wss://"))
            return
        }

        teardownSocket()
        status = .connecting

        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = false
        let sess = URLSession(configuration: cfg)
        let task = sess.webSocketTask(with: url)
        session = sess
        socketTask = task
        task.resume()

        sendJoin()
        startReceiveLoop(task: task)
        startPingLoop(task: task)

        let roomTag = e2eeEnabled ? PetLinkCrypto.deriveRoomId(code: cleanRoom) : PetLinkCrypto.normalizedCode(cleanRoom)
        lanTransport.start(roomTag: roomTag, peerId: peerId, displayName: effectiveDisplayName)
    }

    func disconnect(keepEnabled: Bool = false) {
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempt = 0
        teardownSocket()
        lanTransport.stop()
        peers = []
        selectedTargetPeerId = nil
        status = (enabled && keepEnabled) ? .disconnected : (enabled ? .disconnected : .disabled)
    }

    func refreshProfileOnServer() {
        profileSyncTask?.cancel()
        profileSyncTask = nil
        lanTransport.updateDisplayName(effectiveDisplayName)
        guard isConnected else { return }
        sendJoin()
    }

    private func scheduleProfileSync() {
        profileSyncTask?.cancel()
        guard isConnected else { return }
        profileSyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled, let self, self.isConnected else { return }
            self.sendJoin()
        }
    }

    private func teardownSocket() {
        receiveTask?.cancel()
        receiveTask = nil
        pingTask?.cancel()
        pingTask = nil
        socketTask?.cancel(with: .normalClosure, reason: nil)
        socketTask = nil
        session?.invalidateAndCancel()
        session = nil
    }

    private func scheduleReconnect() {
        guard enabled, !roomCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        reconnectTask?.cancel()
        reconnectAttempt = min(reconnectAttempt + 1, 5)
        let delays: [Double] = [1.5, 3.0, 5.0, 8.0, 12.0]
        let delay = delays[min(reconnectAttempt - 1, delays.count - 1)]
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.enabled else { return }
            self.connect()
        }
    }

    private func sendJoin() {
        guard let task = socketTask else { return }
        let profile = profileProvider?() ?? (name: CompanionBranding.name(), skin: BotSkin.selected().rawValue, eyeColor: BotEyeColor.selected().rawValue)
        let roomId = e2eeEnabled ? PetLinkCrypto.deriveRoomId(code: roomCode) : PetLinkCrypto.normalizedCode(roomCode)
        let payload: [String: Any] = [
            "type": "join",
            "room": roomId,
            "peerId": peerId,
            "name": effectiveDisplayName,
            "skin": profile.skin,
            "eyeColor": profile.eyeColor,
            "platform": "macos"
        ]
        sendRawJSON(payload, on: task)
    }

    private func sendRawJSON(_ dict: [String: Any], on task: URLSessionWebSocketTask) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { [weak self] err in
            if err != nil {
                Task { @MainActor [weak self] in
                    guard let self, self.socketTask === task else { return }
                    self.status = .disconnected
                    self.peers = []
                    self.scheduleReconnect()
                }
            }
        }
    }

    private func startPingLoop(task: URLSessionWebSocketTask) {
        pingTask?.cancel()
        pingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(22))
                guard !Task.isCancelled, let self, self.socketTask === task else { return }
                self.sendRawJSON(["type": "ping"], on: task)
            }
        }
    }

    private func startReceiveLoop(task: URLSessionWebSocketTask) {
        receiveTask?.cancel()
        receiveTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    guard let self, self.socketTask === task else { return }
                    switch message {
                    case .string(let text):
                        self.handleServerText(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            self.handleServerText(text)
                        }
                    @unknown default:
                        break
                    }
                } catch {
                    guard let self, self.socketTask === task else { return }
                    self.status = .disconnected
                    self.peers = []
                    self.scheduleReconnect()
                    return
                }
            }
        }
    }

    private func handleServerText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }

        switch type {
        case "joined":
            reconnectAttempt = 0
            status = .connected
            broadcastMyStatus()
        case "peers":
            if let list = json["peers"] as? [[String: Any]] {
                let prevIds = Set(peers.map(\.peerId))
                peers = list.compactMap { item in
                    guard let pid = item["peerId"] as? String else { return nil }
                    return PetLinkPeer(
                        peerId: pid,
                        name: (item["name"] as? String) ?? "Dots",
                        skin: (item["skin"] as? String) ?? "obsidian",
                        eyeColor: (item["eyeColor"] as? String) ?? "ice",
                        platform: (item["platform"] as? String) ?? "unknown"
                    )
                }
                let nextIds = Set(peers.map(\.peerId))
                if !nextIds.subtracting(prevIds).isEmpty {
                    broadcastMyStatus()
                }
                pruneSelectedTargetIfOffline()
            }
        case "error":
            let code = (json["code"] as? String) ?? "unknown"
            status = .error(code)
        case "relay":
            handleIncomingRelay(json, viaLAN: false)
        default:
            break
        }
    }

    private func markSeen(id: String) -> Bool {
        if seenMessageIds.contains(id) { return false }
        seenMessageIds.append(id)
        if seenMessageIds.count > 120 {
            seenMessageIds.removeFirst(seenMessageIds.count - 120)
        }
        return true
    }

    private func handleIncomingRelay(_ envelope: [String: Any], viaLAN: Bool = false) {
        let msgId = (envelope["id"] as? String) ?? UUID().uuidString
        let fromPeerId = (envelope["fromPeerId"] as? String) ?? ""
        if fromPeerId == peerId { return }
        if let targetId = envelope["toPeerId"] as? String, !targetId.isEmpty, targetId != peerId {
            return
        }
        let isDirect = (envelope["toPeerId"] as? String) == peerId
        let fromName = (envelope["fromName"] as? String) ?? LT("Питомец")
        let fromPlatform = (envelope["fromPlatform"] as? String) ?? "unknown"
        let at = (envelope["at"] as? TimeInterval) ?? Date().timeIntervalSince1970
        let encrypted = (envelope["encrypted"] as? Bool) ?? false
        let transportTag = viaLAN ? "lan" : "relay"

        let body: [String: Any]?
        if encrypted {
            if let b64 = envelope["payload"] as? String {
                body = PetLinkCrypto.decrypt(base64: b64, code: roomCode)
            } else {
                body = nil
            }
        } else {
            body = envelope["payload"] as? [String: Any]
        }

        guard let body, let kind = body["kind"] as? String else { return }
        if kind != "typing" && kind != "status" {
            guard markSeen(id: msgId) else { return }
        }
        let senderLabel = isDirect ? "\(fromName) · \(LT("лично"))" : fromName

        switch kind {
        case "reaction":
            let effect = (body["effect"] as? String) ?? "wink"
            let caption = (body["caption"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let display = (caption?.isEmpty == false) ? caption! : reactionTitle(for: effect)
            if !isChatWindowVisible { unreadCount += 1 }
            recordMessage(PetLinkMessage(
                id: msgId,
                direction: "in",
                kind: "reaction",
                senderName: fromName,
                senderPlatform: fromPlatform,
                text: display,
                title: nil,
                effect: effect,
                style: nil,
                at: at,
                toPeerId: isDirect ? peerId : nil,
                toName: isDirect ? effectiveDisplayName : nil,
                imageBase64: nil,
                transport: transportTag
            ))
            onIncomingReaction?(fromPeerId, senderLabel, isDirect, effect, caption?.isEmpty == false ? caption : nil)

        case "card":
            let text = (body["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return }
            let title = (body["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let styleRaw = (body["style"] as? String) ?? "note"
            let style = CardStyle(rawValue: styleRaw) ?? .note
            let speak = body["speak"] as? Bool
            if !isChatWindowVisible { unreadCount += 1 }
            if !fromPeerId.isEmpty { typingPeers.removeValue(forKey: fromPeerId) }
            recordMessage(PetLinkMessage(
                id: msgId,
                direction: "in",
                kind: "card",
                senderName: fromName,
                senderPlatform: fromPlatform,
                text: text,
                title: title?.isEmpty == false ? title : nil,
                effect: nil,
                style: style.rawValue,
                at: at,
                toPeerId: isDirect ? peerId : nil,
                toName: isDirect ? effectiveDisplayName : nil,
                imageBase64: nil,
                transport: transportTag
            ))
            onIncomingCard?(fromPeerId, senderLabel, isDirect, title?.isEmpty == false ? title : nil, text, style, speak)

        case "chat":
            let text = (body["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return }
            if !isChatWindowVisible { unreadCount += 1 }
            if !fromPeerId.isEmpty { typingPeers.removeValue(forKey: fromPeerId) }
            recordMessage(PetLinkMessage(
                id: msgId,
                direction: "in",
                kind: "chat",
                senderName: fromName,
                senderPlatform: fromPlatform,
                text: text,
                title: nil,
                effect: nil,
                style: nil,
                at: at,
                toPeerId: isDirect ? peerId : nil,
                toName: isDirect ? effectiveDisplayName : nil,
                imageBase64: nil,
                transport: transportTag
            ))
            onIncomingChat?(fromPeerId, senderLabel, isDirect, text)

        case "image":
            guard let b64 = body["imageBase64"] as? String,
                  let imgData = Data(base64Encoded: b64), !imgData.isEmpty else { return }
            let caption = (body["caption"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayText = (caption?.isEmpty == false) ? caption! : LT("Картинка")
            let imgFileName = "image-\(Int(at)).jpg"
            let savedURL = saveReceivedFile(data: imgData, fileName: imgFileName)
            if !isChatWindowVisible { unreadCount += 1 }
            if !fromPeerId.isEmpty { typingPeers.removeValue(forKey: fromPeerId) }
            recordMessage(PetLinkMessage(
                id: msgId,
                direction: "in",
                kind: "image",
                senderName: fromName,
                senderPlatform: fromPlatform,
                text: displayText,
                title: nil,
                effect: nil,
                style: nil,
                at: at,
                toPeerId: isDirect ? peerId : nil,
                toName: isDirect ? effectiveDisplayName : nil,
                imageBase64: b64,
                transport: transportTag,
                fileName: savedURL?.lastPathComponent,
                fileSize: imgData.count,
                savedFilePath: savedURL?.path
            ))
            onIncomingImage?(fromPeerId, senderLabel, imgData, caption?.isEmpty == false ? caption : nil, isDirect)

        case "file":
            guard let b64 = body["fileBase64"] as? String,
                  let fileData = Data(base64Encoded: b64), !fileData.isEmpty else { return }
            let rawName = (body["fileName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "file.bin"
            let safeName = Self.sanitizedFileName(rawName)
            guard let savedURL = saveReceivedFile(data: fileData, fileName: safeName) else { return }
            if !isChatWindowVisible { unreadCount += 1 }
            if !fromPeerId.isEmpty { typingPeers.removeValue(forKey: fromPeerId) }
            recordMessage(PetLinkMessage(
                id: msgId,
                direction: "in",
                kind: "file",
                senderName: fromName,
                senderPlatform: fromPlatform,
                text: safeName,
                title: nil,
                effect: nil,
                style: nil,
                at: at,
                toPeerId: isDirect ? peerId : nil,
                toName: isDirect ? effectiveDisplayName : nil,
                imageBase64: nil,
                transport: transportTag,
                fileName: safeName,
                fileSize: fileData.count,
                savedFilePath: savedURL.path
            ))
            onIncomingFile?(fromPeerId, senderLabel, safeName, savedURL, fileData.count, isDirect)

        case "file_start", "file_chunk", "file_end":
            handleIncomingFileStream(
                kind: kind,
                body: body,
                fromPeerId: fromPeerId,
                fromName: fromName,
                fromPlatform: fromPlatform,
                isDirect: isDirect,
                transportTag: transportTag,
                at: at
            )

        case "typing":
            let active = (body["active"] as? Bool) ?? false
            let key = fromPeerId.isEmpty ? fromName : fromPeerId
            peerTypingTimers[key]?.cancel()
            if active {
                typingPeers[key] = fromName
                peerTypingTimers[key] = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(4.5))
                    guard !Task.isCancelled, let self else { return }
                    self.typingPeers.removeValue(forKey: key)
                }
            } else {
                typingPeers.removeValue(forKey: key)
            }
            onPeerTyping?(fromName, active)

        case "status":
            if let raw = body["status"] as? String,
               let st = PetLinkPresenceStatus(rawValue: raw),
               !fromPeerId.isEmpty {
                peerStatuses[fromPeerId] = st
            }

        default:
            break
        }
    }

    private func makeEnvelope(id: String, at: TimeInterval, body: [String: Any], toPeerId: String?) -> [String: Any]? {
        var envelope: [String: Any] = [
            "type": "relay",
            "id": id,
            "fromPeerId": peerId,
            "fromName": effectiveDisplayName,
            "fromPlatform": "macos",
            "at": at,
            "encrypted": e2eeEnabled
        ]
        if let toPeerId, !toPeerId.isEmpty {
            envelope["toPeerId"] = toPeerId
        }
        if e2eeEnabled {
            guard let enc = PetLinkCrypto.encrypt(jsonObject: body, code: roomCode) else { return nil }
            envelope["payload"] = enc
        } else {
            envelope["payload"] = body
        }
        return envelope
    }

    private func sendEphemeralRelay(_ body: [String: Any]) {
        guard canSendNow else { return }
        let targetId = selectedTargetPeerId
        guard let envelope = makeEnvelope(id: UUID().uuidString.lowercased(), at: Date().timeIntervalSince1970, body: body, toPeerId: targetId) else { return }
        if let task = socketTask, isConnected {
            sendRawJSON(envelope, on: task)
        } else {
            let lanTargets = targetId.map { [$0] } ?? Array(lanPeerIds)
            for pid in lanTargets where lanTransport.hasPeer(pid) {
                lanTransport.send(envelope: envelope, toPeerId: pid) { _ in }
            }
        }
    }

    private func sendRelayBody(_ body: [String: Any], message: PetLinkMessage, toPeerId: String?) {
        guard canSendNow else { return }
        guard let envelope = makeEnvelope(id: message.id, at: message.at, body: body, toPeerId: toPeerId) else { return }

        var recorded = message
        if let tid = toPeerId, !tid.isEmpty {
            if lanTransport.hasPeer(tid) {
                recorded.transport = "lan"
                recordMessage(recorded)
                lanTransport.send(envelope: envelope, toPeerId: tid) { [weak self] ok in
                    guard !ok, let self, let task = self.socketTask, self.isConnected else { return }
                    self.sendRawJSON(envelope, on: task)
                }
                return
            }
            if let task = socketTask, isConnected {
                recorded.transport = "relay"
                sendRawJSON(envelope, on: task)
                recordMessage(recorded)
            }
            return
        }

        // Broadcast to all peers: send directly via LAN to peers on the same network,
        // and via WebSocket relay for everyone else (or as fallback).
        let lanTargets = Array(lanPeerIds)
        var usedLAN = false
        for pid in lanTargets where lanTransport.hasPeer(pid) {
            usedLAN = true
            lanTransport.send(envelope: envelope, toPeerId: pid) { [weak self] ok in
                guard !ok, let self, let task = self.socketTask, self.isConnected else { return }
                var fallbackEnv = envelope
                fallbackEnv["toPeerId"] = pid
                self.sendRawJSON(fallbackEnv, on: task)
            }
        }
        let nonLanRelayPeers = peers.filter { $0.peerId != peerId && !lanPeerIds.contains($0.peerId) }
        if let task = socketTask, isConnected, (!usedLAN || !nonLanRelayPeers.isEmpty) {
            sendRawJSON(envelope, on: task)
        }
        recorded.transport = (usedLAN && nonLanRelayPeers.isEmpty) ? "lan" : "relay"
        recordMessage(recorded)
    }

    func resolvedTarget(overridePeerId: String? = nil) -> (peerId: String?, name: String?) {
        let tid = overridePeerId ?? selectedTargetPeerId
        guard let tid, !tid.isEmpty else { return (nil, nil) }
        let name = otherPeers.first(where: { $0.peerId == tid })?.name
        return (tid, name)
    }

    func isPureLanTarget(_ toPeerId: String?) -> Bool {
        if let tid = toPeerId, !tid.isEmpty { return lanTransport.hasPeer(tid) }
        return !lanPeerIds.isEmpty && peers.filter({ $0.peerId != peerId && !lanPeerIds.contains($0.peerId) }).isEmpty
    }

    func sendStreamPacket(body: [String: Any], toPeerId: String?) async -> Bool {
        guard canSendNow else { return false }
        guard var envelope = makeEnvelope(
            id: UUID().uuidString.lowercased(),
            at: Date().timeIntervalSince1970,
            body: body,
            toPeerId: toPeerId
        ) else { return false }
        envelope["stream"] = true

        if let tid = toPeerId, !tid.isEmpty {
            if lanTransport.hasPeer(tid) {
                if await lanTransport.sendAsync(envelope: envelope, toPeerId: tid) {
                    return true
                }
            }
            return await sendRawJSONAsync(envelope)
        }

        var usedLAN = false
        for pid in Array(lanPeerIds) where lanTransport.hasPeer(pid) {
            if await lanTransport.sendAsync(envelope: envelope, toPeerId: pid) {
                usedLAN = true
            }
        }
        let nonLanPeers = peers.filter { $0.peerId != peerId && !lanPeerIds.contains($0.peerId) }
        if !usedLAN {
            return await sendRawJSONAsync(envelope)
        }
        if !nonLanPeers.isEmpty {
            var relayOk = false
            for peer in nonLanPeers {
                var targeted = envelope
                targeted["toPeerId"] = peer.peerId
                if await sendRawJSONAsync(targeted) { relayOk = true }
            }
            return usedLAN || relayOk
        }
        return usedLAN
    }

    private func sendRawJSONAsync(_ dict: [String: Any]) async -> Bool {
        guard let task = socketTask, isConnected,
              let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return false }
        do {
            try await task.send(.string(text))
            return true
        } catch {
            return false
        }
    }

    private func parseMentionTarget(from text: String) -> (peer: PetLinkPeer, cleanedText: String)? {
        guard text.hasPrefix("@") else { return nil }
        let rest = String(text.dropFirst())
        // Match longest peer name first so multi-word names work too
        let sortedPeers = otherPeers.sorted { $0.name.count > $1.name.count }
        for peer in sortedPeers {
            let candidate = peer.name
            guard !candidate.isEmpty else { continue }
            if rest.lowercased().hasPrefix(candidate.lowercased()) {
                let after = rest.dropFirst(candidate.count)
                if after.isEmpty { continue }
                if let first = after.first, first == " " || first == "," || first == ":" {
                    let cleaned = after.drop(while: { $0 == " " || $0 == "," || $0 == ":" })
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        return (peer, cleaned)
                    }
                }
            }
        }
        return nil
    }

    func sendReaction(effect: String, caption: String?, toPeerId: String? = nil) {
        let cleanCaption = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = ["kind": "reaction", "effect": effect]
        if let cleanCaption, !cleanCaption.isEmpty {
            body["caption"] = String(cleanCaption.prefix(500))
        }
        let target = resolvedTarget(overridePeerId: toPeerId)
        let myName = effectiveDisplayName
        let msg = PetLinkMessage(
            id: UUID().uuidString.lowercased(),
            direction: "out",
            kind: "reaction",
            senderName: myName,
            senderPlatform: "macos",
            text: (cleanCaption?.isEmpty == false) ? cleanCaption! : reactionTitle(for: effect),
            title: nil,
            effect: effect,
            style: nil,
            at: Date().timeIntervalSince1970,
            toPeerId: target.peerId,
            toName: target.name
        )
        sendRelayBody(body, message: msg, toPeerId: target.peerId)
    }

    func sendCard(title: String?, text: String, style: CardStyle, speak: Bool, toPeerId: String? = nil) {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = [
            "kind": "card",
            "text": String(cleanText.prefix(4000)),
            "style": style.rawValue,
            "speak": speak
        ]
        if let cleanTitle, !cleanTitle.isEmpty {
            body["title"] = String(cleanTitle.prefix(120))
        }
        let target = resolvedTarget(overridePeerId: toPeerId)
        let myName = effectiveDisplayName
        let msg = PetLinkMessage(
            id: UUID().uuidString.lowercased(),
            direction: "out",
            kind: "card",
            senderName: myName,
            senderPlatform: "macos",
            text: String(cleanText.prefix(4000)),
            title: cleanTitle?.isEmpty == false ? cleanTitle : nil,
            effect: nil,
            style: style.rawValue,
            at: Date().timeIntervalSince1970,
            toPeerId: target.peerId,
            toName: target.name
        )
        sendRelayBody(body, message: msg, toPeerId: target.peerId)
    }

    func sendChat(text: String, toPeerId: String? = nil) {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        var effectiveText = cleanText
        var target = resolvedTarget(overridePeerId: toPeerId)
        if toPeerId == nil, let mention = parseMentionTarget(from: cleanText) {
            target = (mention.peer.peerId, mention.peer.name)
            effectiveText = mention.cleanedText
        }
        let clipped = String(effectiveText.prefix(16000))
        let body: [String: Any] = ["kind": "chat", "text": clipped]
        let myName = effectiveDisplayName
        let msg = PetLinkMessage(
            id: UUID().uuidString.lowercased(),
            direction: "out",
            kind: "chat",
            senderName: myName,
            senderPlatform: "macos",
            text: clipped,
            title: nil,
            effect: nil,
            style: nil,
            at: Date().timeIntervalSince1970,
            toPeerId: target.peerId,
            toName: target.name
        )
        sendRelayBody(body, message: msg, toPeerId: target.peerId)
    }

    @discardableResult
    func sendImage(image: NSImage, caption: String? = nil, toPeerId: String? = nil) -> Bool {
        guard canSendNow else { return false }
        let target = resolvedTarget(overridePeerId: toPeerId)
        let isPureLAN: Bool = {
            if let tid = target.peerId { return lanTransport.hasPeer(tid) }
            return !lanPeerIds.isEmpty && peers.filter({ $0.peerId != peerId && !lanPeerIds.contains($0.peerId) }).isEmpty
        }()
        let maxSide: CGFloat = isPureLAN ? 1280 : 900
        let maxBytes = isPureLAN ? 650_000 : 250_000
        guard let jpegData = Self.compressImageForTransfer(image, maxSide: maxSide, maxBytes: maxBytes) else { return false }
        let b64 = jpegData.base64EncodedString()
        let cleanCaption = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = [
            "kind": "image",
            "imageBase64": b64
        ]
        if let cleanCaption, !cleanCaption.isEmpty {
            body["caption"] = String(cleanCaption.prefix(1000))
        }
        let myName = effectiveDisplayName
        let msg = PetLinkMessage(
            id: UUID().uuidString.lowercased(),
            direction: "out",
            kind: "image",
            senderName: myName,
            senderPlatform: "macos",
            text: (cleanCaption?.isEmpty == false) ? cleanCaption! : LT("Картинка"),
            title: nil,
            effect: nil,
            style: nil,
            at: Date().timeIntervalSince1970,
            toPeerId: target.peerId,
            toName: target.name,
            imageBase64: b64
        )
        sendRelayBody(body, message: msg, toPeerId: target.peerId)
        return true
    }

    static func compressImageForTransfer(_ image: NSImage, maxSide: CGFloat, maxBytes: Int) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        let origW = CGFloat(rep.pixelsWide > 0 ? rep.pixelsWide : Int(image.size.width))
        let origH = CGFloat(rep.pixelsHigh > 0 ? rep.pixelsHigh : Int(image.size.height))
        guard origW > 0, origH > 0 else { return nil }

        let scale = min(1.0, maxSide / max(origW, origH))
        let targetW = max(1, Int((origW * scale).rounded()))
        let targetH = max(1, Int((origH * scale).rounded()))

        let resizedRep: NSBitmapImageRep
        if scale < 0.999,
           let cg = rep.cgImage,
           let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
           ) {
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            if let scaledCG = ctx.makeImage() {
                resizedRep = NSBitmapImageRep(cgImage: scaledCG)
            } else {
                resizedRep = rep
            }
        } else {
            resizedRep = rep
        }

        for q in [0.78, 0.65, 0.52, 0.38] as [CGFloat] {
            if let data = resizedRep.representation(using: .jpeg, properties: [.compressionFactor: q]),
               data.count <= maxBytes {
                return data
            }
        }
        return resizedRep.representation(using: .jpeg, properties: [.compressionFactor: 0.30])
    }

    nonisolated static func sanitizedFileName(_ raw: String) -> String {
        let base = URL(fileURLWithPath: raw).lastPathComponent
        let cleaned = base.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." { return "file.bin" }
        return String(cleaned.prefix(120))
    }

    func saveReceivedFile(data: Data, fileName: String) -> URL? {
        let dir = effectiveDownloadDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var target = dir.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: target.path) {
            let ext = target.pathExtension
            let stem = target.deletingPathExtension().lastPathComponent
            let suffix = String(Int(Date().timeIntervalSince1970) % 100000)
            let alt = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
            target = dir.appendingPathComponent(alt)
        }
        do {
            try data.write(to: target, options: .atomic)
            return target
        } catch {
            return nil
        }
    }

    nonisolated static func formatByteCount(_ bytes: Int) -> String {
        if bytes < 1024 { return L("\(bytes) Б", "\(bytes) B") }
        if bytes < 1024 * 1024 { return String(format: L("%.1f КБ", "%.1f KB"), Double(bytes) / 1024.0) }
        return String(format: L("%.1f МБ", "%.1f MB"), Double(bytes) / (1024.0 * 1024.0))
    }

    func sendFile(url: URL, toPeerId: String? = nil, completion: @escaping @MainActor (Result<String, Error>) -> Void) {
        streamFile(url: url, toPeerId: toPeerId, completion: completion)
    }

    func deleteMessage(id: String) {
        messages.removeAll { $0.id == id }
        saveHistory()
    }

    func clearHistory() {
        messages.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.historyKey)
    }

    func recordMessage(_ msg: PetLinkMessage) {
        messages.append(msg)
        if messages.count > 40 {
            messages = Array(messages.suffix(40))
        }
        saveHistory()
    }

    private func saveHistory() {
        if messages.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.historyKey)
        } else if let data = try? JSONEncoder().encode(messages) {
            UserDefaults.standard.set(data, forKey: Self.historyKey)
        }
    }

    private func loadHistory() {
        guard let data = UserDefaults.standard.data(forKey: Self.historyKey),
              let saved = try? JSONDecoder().decode([PetLinkMessage].self, from: data) else { return }
        messages = Array(saved.suffix(40))
    }

    private func reactionTitle(for effect: String) -> String {
        Self.reactions.first(where: { $0.effect == effect })?.title ?? effect
    }
}

// MARK: - Control Center Tab: Настройки связи питомцев

struct PetLinkTabView: View {
    @ObservedObject var model: ControlCenterModel
    @ObservedObject private var link = PetLinkManager.shared
    @State private var confirmClearHistory = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: LT("Питомцы"),
                subtitle: LT("Настройка комнаты и подключения; само общение, реакции и карточки — в отдельном окне"),
                trailing: AnyView(
                    InfoChip(
                        symbol: link.isConnected ? "circle.fill" : "circle",
                        text: link.status.label,
                        tint: link.status.color
                    )
                )
            )

            SectionCard(title: LT("Подключение к комнате"), subtitle: LT("Без регистрации — общий код комнаты и сквозное шифрование E2EE (AES-256-GCM)")) {
                VStack(alignment: .leading, spacing: 11) {
                    SwitchRow(
                        title: LT("Включить связь питомцев"),
                        subtitle: LT("Добавляет «Мини-чат питомцев…» в меню по ПКМ на питомце"),
                        isOn: Binding(get: { link.enabled }, set: { link.enabled = $0 })
                    )

                    if link.enabled {
                        Divider().opacity(0.35)

                        HStack(spacing: 8) {
                            Text(LT("Имя в чате"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 92, alignment: .leading)
                            TextField(L("\(CompanionBranding.name()) (имя питомца)", "\(CompanionBranding.name()) (pet name)"), text: $link.displayName)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                                .onSubmit { link.refreshProfileOnServer() }
                        }

                        HStack(spacing: 8) {
                            Text(LT("URL сервера"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 92, alignment: .leading)
                            TextField(LT("wss://... или ws://127.0.0.1:8787/ws"), text: $link.serverURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }

                        HStack(spacing: 8) {
                            Text(LT("Код комнаты"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 92, alignment: .leading)
                            TextField("XXXX-XXXX-XXXX", text: $link.roomCode)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                            PillButton(title: LT("Новый"), symbol: "wand.and.stars", compact: true) {
                                link.roomCode = PetLinkCrypto.generateInviteCode()
                                link.connect()
                            }
                            if !link.roomCode.isEmpty {
                                PillButton(title: LT("Копировать"), symbol: "doc.on.doc", compact: true) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(link.roomCode, forType: .string)
                                }
                            }
                        }

                        SwitchRow(
                            title: LT("Шифрование E2EE (AES-256-GCM)"),
                            subtitle: LT("Ключ выводится из кода комнаты — сервер содержимое не видит"),
                            isOn: Binding(get: { link.e2eeEnabled }, set: { link.e2eeEnabled = $0; if link.isConnected { link.connect() } })
                        )

                        HStack(spacing: 8) {
                            Text(LT("Загрузки"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 92, alignment: .leading)
                            Text(link.effectiveDownloadDirectoryURL.path)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            PillButton(title: LT("Выбрать…"), symbol: "folder", compact: true) {
                                let panel = NSOpenPanel()
                                panel.canChooseFiles = false
                                panel.canChooseDirectories = true
                                panel.canCreateDirectories = true
                                panel.allowsMultipleSelection = false
                                panel.directoryURL = link.effectiveDownloadDirectoryURL
                                if panel.runModal() == .OK, let url = panel.url {
                                    link.downloadDirectory = url.path
                                }
                            }
                            PillButton(title: LT("Открыть"), symbol: "arrow.up.right.square", compact: true) {
                                let dir = link.effectiveDownloadDirectoryURL
                                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                                NSWorkspace.shared.open(dir)
                            }
                        }

                        HStack(spacing: 8) {
                            if link.isConnected {
                                PillButton(title: LT("Отключиться"), symbol: "xmark.circle", compact: true) {
                                    link.disconnect(keepEnabled: true)
                                }
                            } else {
                                PillButton(title: LT("Подключиться"), symbol: "bolt.horizontal.fill", active: true, tint: model.eyeColor.swiftUIColor, compact: true) {
                                    link.connect()
                                }
                            }
                            Spacer()
                            Text(L("В комнате: \(link.peers.count)", "In room: \(link.peers.count)"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

                        if !link.otherPeers.isEmpty {
                            Divider().opacity(0.35)
                            HStack(spacing: 6) {
                                Text(LT("Онлайн:"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                ForEach(link.otherPeers) { peer in
                                    InfoChip(
                                        symbol: peer.platform == "windows" ? "pc" : "laptopcomputer",
                                        text: "\(peer.name) (\(peer.platform))",
                                        tint: .green
                                    )
                                }
                            }
                        }
                    }
                }
                .font(.system(size: 12.5))
            }

            if link.enabled {
                SectionCard(
                    title: LT("Окно мини-чата"),
                    subtitle: LT("Отдельное компактное окно для переписки, отправки анимаций и карточек")
                ) {
                    HStack(spacing: 12) {
                        Button {
                            model.delegate.openPetChatWindow()
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "bubble.left.and.bubble.right.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(LT("Открыть мини-чат питомцев"))
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8.5)
                            .background(
                                RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                                    .fill(model.eyeColor.swiftUIColor.gradient)
                            )
                            .foregroundStyle(.black.opacity(0.88))
                            .shadow(color: model.eyeColor.swiftUIColor.opacity(0.24), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()

                        Spacer()

                        if !link.messages.isEmpty {
                            PillButton(title: LT("Очистить историю"), symbol: "trash", compact: true) {
                                confirmClearHistory = true
                            }
                        } else {
                            Text(LT("Также доступно по ПКМ на питомце"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .confirmationDialog(
                        LT("Очистить историю мини-чата?"),
                        isPresented: $confirmClearHistory,
                        titleVisibility: .visible
                    ) {
                        Button(LT("Очистить"), role: .destructive) {
                            link.clearHistory()
                        }
                        Button(LT("Отмена"), role: .cancel) {}
                    } message: {
                        Text(LT("Все локально сохранённые сообщения будут удалены."))
                    }
                }
            }
        }
    }
}
