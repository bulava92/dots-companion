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
    let kind: String      // "chat" | "reaction" | "card"
    let senderName: String
    let senderPlatform: String
    let text: String
    let title: String?
    let effect: String?
    let style: String?
    let at: TimeInterval
}

enum PetLinkStatus: Equatable {
    case disabled
    case disconnected
    case connecting
    case connected
    case error(String)

    var label: String {
        switch self {
        case .disabled: return "Выключено"
        case .disconnected: return "Оффлайн"
        case .connecting: return "Подключение…"
        case .connected: return "Онлайн"
        case .error(let msg): return "Ошибка: \(msg)"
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

    @Published var status: PetLinkStatus = .disabled
    @Published var peers: [PetLinkPeer] = []
    @Published var messages: [PetLinkMessage] = []
    @Published var myStatus: PetLinkPresenceStatus = .free {
        didSet {
            UserDefaults.standard.set(myStatus.rawValue, forKey: Self.statusKey)
            broadcastMyStatus()
        }
    }
    @Published var peerStatuses: [String: PetLinkPresenceStatus] = [:]
    @Published var typingPeers: [String: String] = [:]
    @Published var unreadCount: Int = 0

    var isChatWindowVisible: Bool = false {
        didSet {
            if isChatWindowVisible { unreadCount = 0 }
        }
    }

    let peerId: String

    var onIncomingReaction: ((_ fromName: String, _ effect: String, _ caption: String?) -> Void)?
    var onIncomingCard: ((_ fromName: String, _ title: String?, _ text: String, _ style: CardStyle, _ speak: Bool?) -> Void)?
    var onIncomingChat: ((_ fromName: String, _ text: String) -> Void)?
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

    static let reactions: [(title: String, symbol: String, effect: String)] = [
        ("Подмигнуть", "eye", "wink"),
        ("Сердечки", "heart.fill", "heart"),
        ("Помахать", "hand.wave", "wave"),
        ("Попрыгать", "arrow.up.circle", "hop"),
        ("Погладить", "sparkles", "pet"),
        ("Сон", "moon.zzz.fill", "doze"),
        ("Кофе", "cup.and.saucer.fill", "coffee"),
        ("Комета", "wand.and.stars", "comet"),
        ("Конфетти", "party.popper", "confetti")
    ]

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
        if let rawSt = d.string(forKey: Self.statusKey), let st = PetLinkPresenceStatus(rawValue: rawSt) {
            self.myStatus = st
        }
        self.status = enabled ? .disconnected : .disabled
        loadHistory()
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
        peers.filter { $0.peerId != peerId }
    }

    var isConnected: Bool {
        if case .connected = status { return true }
        return false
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
            status = .error("Укажи код комнаты")
            return
        }
        guard let url = URL(string: rawURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "ws" || scheme == "wss" else {
            status = .error("URL должен начинаться с ws:// или wss://")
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
    }

    func disconnect(keepEnabled: Bool = false) {
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempt = 0
        teardownSocket()
        peers = []
        status = (enabled && keepEnabled) ? .disconnected : (enabled ? .disconnected : .disabled)
    }

    func refreshProfileOnServer() {
        guard isConnected else { return }
        sendJoin()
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
            "name": profile.name,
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
            }
        case "error":
            let code = (json["code"] as? String) ?? "unknown"
            status = .error(code)
        case "relay":
            handleIncomingRelay(json)
        default:
            break
        }
    }

    private func handleIncomingRelay(_ envelope: [String: Any]) {
        let msgId = (envelope["id"] as? String) ?? UUID().uuidString
        let fromPeerId = (envelope["fromPeerId"] as? String) ?? ""
        let fromName = (envelope["fromName"] as? String) ?? "Питомец"
        let fromPlatform = (envelope["fromPlatform"] as? String) ?? "unknown"
        let at = (envelope["at"] as? TimeInterval) ?? Date().timeIntervalSince1970
        let encrypted = (envelope["encrypted"] as? Bool) ?? false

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
                at: at
            ))
            onIncomingReaction?(fromName, effect, caption?.isEmpty == false ? caption : nil)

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
                at: at
            ))
            onIncomingCard?(fromName, title?.isEmpty == false ? title : nil, text, style, speak)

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
                at: at
            ))
            onIncomingChat?(fromName, text)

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

    private func sendEphemeralRelay(_ body: [String: Any]) {
        guard let task = socketTask, isConnected else { return }
        var envelope: [String: Any] = [
            "type": "relay",
            "id": UUID().uuidString.lowercased(),
            "at": Date().timeIntervalSince1970,
            "encrypted": e2eeEnabled
        ]
        if e2eeEnabled {
            guard let enc = PetLinkCrypto.encrypt(jsonObject: body, code: roomCode) else { return }
            envelope["payload"] = enc
        } else {
            envelope["payload"] = body
        }
        sendRawJSON(envelope, on: task)
    }

    private func sendRelayBody(_ body: [String: Any], message: PetLinkMessage) {
        guard let task = socketTask, isConnected else { return }
        var envelope: [String: Any] = [
            "type": "relay",
            "id": message.id,
            "at": message.at,
            "encrypted": e2eeEnabled
        ]
        if e2eeEnabled {
            guard let enc = PetLinkCrypto.encrypt(jsonObject: body, code: roomCode) else { return }
            envelope["payload"] = enc
        } else {
            envelope["payload"] = body
        }
        sendRawJSON(envelope, on: task)
        recordMessage(message)
    }

    func sendReaction(effect: String, caption: String?) {
        let cleanCaption = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = ["kind": "reaction", "effect": effect]
        if let cleanCaption, !cleanCaption.isEmpty {
            body["caption"] = String(cleanCaption.prefix(120))
        }
        let myName = profileProvider?().name ?? CompanionBranding.name()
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
            at: Date().timeIntervalSince1970
        )
        sendRelayBody(body, message: msg)
    }

    func sendCard(title: String?, text: String, style: CardStyle, speak: Bool) {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = [
            "kind": "card",
            "text": String(cleanText.prefix(240)),
            "style": style.rawValue,
            "speak": speak
        ]
        if let cleanTitle, !cleanTitle.isEmpty {
            body["title"] = String(cleanTitle.prefix(48))
        }
        let myName = profileProvider?().name ?? CompanionBranding.name()
        let msg = PetLinkMessage(
            id: UUID().uuidString.lowercased(),
            direction: "out",
            kind: "card",
            senderName: myName,
            senderPlatform: "macos",
            text: String(cleanText.prefix(240)),
            title: cleanTitle?.isEmpty == false ? cleanTitle : nil,
            effect: nil,
            style: style.rawValue,
            at: Date().timeIntervalSince1970
        )
        sendRelayBody(body, message: msg)
    }

    func sendChat(text: String) {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        let clipped = String(cleanText.prefix(240))
        let body: [String: Any] = ["kind": "chat", "text": clipped]
        let myName = profileProvider?().name ?? CompanionBranding.name()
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
            at: Date().timeIntervalSince1970
        )
        sendRelayBody(body, message: msg)
    }

    func clearHistory() {
        messages.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.historyKey)
    }

    private func recordMessage(_ msg: PetLinkMessage) {
        messages.append(msg)
        if messages.count > 40 {
            messages = Array(messages.suffix(40))
        }
        if let data = try? JSONEncoder().encode(messages) {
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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "Питомцы",
                subtitle: "Настройка комнаты и подключения; само общение, реакции и карточки — в отдельном окне",
                trailing: AnyView(
                    InfoChip(
                        symbol: link.isConnected ? "circle.fill" : "circle",
                        text: link.status.label,
                        tint: link.status.color
                    )
                )
            )

            SectionCard(title: "Подключение к комнате", subtitle: "Без регистрации — общий код комнаты и сквозное шифрование E2EE (AES-256-GCM)") {
                VStack(alignment: .leading, spacing: 11) {
                    SwitchRow(
                        title: "Включить связь питомцев",
                        subtitle: "Добавляет «Мини-чат питомцев…» в меню по ПКМ на питомце",
                        isOn: Binding(get: { link.enabled }, set: { link.enabled = $0 })
                    )

                    if link.enabled {
                        Divider().opacity(0.35)

                        HStack(spacing: 8) {
                            Text("URL сервера")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 84, alignment: .leading)
                            TextField("wss://... или ws://127.0.0.1:8787/ws", text: $link.serverURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }

                        HStack(spacing: 8) {
                            Text("Код комнаты")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 84, alignment: .leading)
                            TextField("XXXX-XXXX-XXXX", text: $link.roomCode)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                            PillButton(title: "Новый", symbol: "wand.and.stars", compact: true) {
                                link.roomCode = PetLinkCrypto.generateInviteCode()
                                link.connect()
                            }
                            if !link.roomCode.isEmpty {
                                PillButton(title: "Копировать", symbol: "doc.on.doc", compact: true) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(link.roomCode, forType: .string)
                                }
                            }
                        }

                        SwitchRow(
                            title: "Шифрование E2EE (AES-256-GCM)",
                            subtitle: "Ключ выводится из кода комнаты — сервер содержимое не видит",
                            isOn: Binding(get: { link.e2eeEnabled }, set: { link.e2eeEnabled = $0; if link.isConnected { link.connect() } })
                        )

                        HStack(spacing: 8) {
                            if link.isConnected {
                                PillButton(title: "Отключиться", symbol: "xmark.circle", compact: true) {
                                    link.disconnect(keepEnabled: true)
                                }
                            } else {
                                PillButton(title: "Подключиться", symbol: "bolt.horizontal.fill", active: true, tint: model.eyeColor.swiftUIColor, compact: true) {
                                    link.connect()
                                }
                            }
                            Spacer()
                            Text("В комнате: \(link.peers.count)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

                        if !link.otherPeers.isEmpty {
                            Divider().opacity(0.35)
                            HStack(spacing: 6) {
                                Text("Онлайн:")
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
                    title: "Окно мини-чата",
                    subtitle: "Отдельное компактное окно для переписки, отправки анимаций и карточек"
                ) {
                    HStack(spacing: 12) {
                        Button {
                            model.delegate.openPetChatWindow()
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "bubble.left.and.bubble.right.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                Text("Открыть мини-чат питомцев")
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

                        Text("Также доступно по ПКМ на питомце")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - Standalone Pet Chat Window

private enum PetChatMode: String, CaseIterable, Identifiable {
    case chat
    case reactions
    case card

    var id: String { rawValue }
    var title: String {
        switch self {
        case .chat: return "Чат"
        case .reactions: return "Реакции"
        case .card: return "Карточка"
        }
    }
}

@MainActor
final class PetChatWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let onOpenSettings: () -> Void

    init(onOpenSettings: @escaping () -> Void) {
        self.onOpenSettings = onOpenSettings
        super.init()
    }

    func show() {
        if window == nil {
            let root = PetChatWindowView(onOpenSettings: onOpenSettings)
            let hosting = NSHostingController(rootView: root)
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: 580),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = "Мини-чат питомцев"
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isMovableByWindowBackground = true
            win.isReleasedWhenClosed = false
            win.minSize = NSSize(width: 360, height: 470)
            win.contentViewController = hosting
            win.center()
            win.delegate = self
            window = win
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        PetLinkManager.shared.isChatWindowVisible = true
    }

    func hide() {
        window?.orderOut(nil)
        PetLinkManager.shared.isChatWindowVisible = false
    }

    func windowWillClose(_ notification: Notification) {
        PetLinkManager.shared.isChatWindowVisible = false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        PetLinkManager.shared.isChatWindowVisible = true
    }
}

struct PetChatWindowView: View {
    let onOpenSettings: () -> Void
    @ObservedObject private var link = PetLinkManager.shared

    @State private var mode: PetChatMode = .chat
    @State private var chatDraft = ""
    @State private var reactionCaption = ""
    @State private var cardTitle = ""
    @State private var cardText = ""
    @State private var cardStyle: CardStyle = .note
    @State private var cardSpeak = false
    @FocusState private var chatFocused: Bool

    private var accent: Color { BotEyeColor.selected().swiftUIColor }
    private var skin: BotSkin { BotSkin.selected() }
    private var eyeColor: BotEyeColor { BotEyeColor.selected() }

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let styleOptions: [(style: CardStyle, title: String, color: Color)] = [
        (.note, "Заметка", Color(red: 0.78, green: 0.66, blue: 1.0)),
        (.praise, "Похвала", Color(red: 0.40, green: 0.95, blue: 0.76)),
        (.reminder, "Напоминание", Color(red: 0.56, green: 0.80, blue: 1.0)),
        (.important, "Важно", Color(red: 1.0, green: 0.68, blue: 0.32)),
    ]

    private func styleColor(_ s: CardStyle) -> Color {
        Self.styleOptions.first(where: { $0.style == s })?.color ?? accent
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.075, green: 0.082, blue: 0.115),
                    Color(red: 0.060, green: 0.065, blue: 0.095),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            RadialGradient(
                colors: [accent.opacity(0.14), .clear],
                center: .topTrailing,
                startRadius: 10,
                endRadius: 340
            )
            .allowsHitTesting(false)

            RadialGradient(
                colors: [accent.opacity(0.06), .clear],
                center: .bottomLeading,
                startRadius: 20,
                endRadius: 280
            )
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                headerBar

                if !link.enabled || !link.isConnected {
                    connectionBanner
                }

                modeBar

                Group {
                    switch mode {
                    case .chat:
                        chatBody
                    case .reactions:
                        reactionsBody
                    case .card:
                        cardBody
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.controlAccent, accent)
        .tint(accent)
        .preferredColorScheme(.dark)
        .frame(minWidth: 370, minHeight: 490)
    }

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Spacer().frame(width: 58)

                BotBodyFace(
                    size: 28,
                    mood: .neutral(blink: 0, lookX: 0.1, lookY: 0, sly: 0.2),
                    skin: skin,
                    eyeColor: eyeColor,
                    yaw: 10,
                    pitch: -4
                )
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(accent.opacity(0.22))
                        .blur(radius: 6)
                )

                VStack(alignment: .leading, spacing: 1) {
                    Text("Мини-чат питомцев")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(link.status.color)
                            .frame(width: 6, height: 6)
                            .shadow(color: link.status.color.opacity(0.75), radius: 3)
                        Text(link.isConnected && !link.otherPeers.isEmpty
                             ? "\(link.otherPeers.count) онлайн"
                             : link.status.label)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.62))
                    }
                }

                Spacer()

                Menu {
                    ForEach(PetLinkPresenceStatus.allCases) { st in
                        Button {
                            link.myStatus = st
                        } label: {
                            Label(st.title, systemImage: st.symbol)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(link.myStatus.color)
                            .frame(width: 6.5, height: 6.5)
                        Text(link.myStatus.shortTitle)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(0.07)))
                    .overlay(Capsule().strokeBorder(link.myStatus.color.opacity(0.35), lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Твой статус для собеседника")

                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(Color.white.opacity(0.07))
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Настройки комнаты и сервера")
            }
            .padding(.top, 10)
            .padding(.horizontal, 14)

            if !link.otherPeers.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(link.otherPeers) { peer in
                            let st = link.peerStatuses[peer.peerId] ?? .free
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(st.color)
                                    .frame(width: 6, height: 6)
                                    .shadow(color: st.color.opacity(0.7), radius: 3)
                                Text(peer.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                                Text(st.shortTitle)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(st.color.opacity(0.9))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(st.color.opacity(0.12))
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(st.color.opacity(0.28), lineWidth: 1)
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 8)
            } else {
                Spacer().frame(height: 6)
            }
        }
        .background(Color.white.opacity(0.025))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 1)
        }
    }

    private var modeBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                ForEach(PetChatMode.allCases) { item in
                    let active = mode == item
                    let icon: String = {
                        switch item {
                        case .chat: return "bubble.left.fill"
                        case .reactions: return "sparkles"
                        case .card: return "rectangle.text.magnifyingglass"
                        }
                    }()
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { mode = item }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: icon)
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(item.title)
                                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? accent : .white.opacity(0.62))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(active ? accent.opacity(0.18) : Color.clear)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(active ? accent.opacity(0.42) : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
            .padding(3)
            .background(Capsule().fill(Color.white.opacity(0.05)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.07), lineWidth: 1))

            Spacer()

            if mode == .chat && !link.messages.isEmpty {
                Button {
                    link.clearHistory()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.045)))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Очистить историю")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var connectionBanner: some View {
        HStack(spacing: 9) {
            Image(systemName: link.enabled ? "wifi.exclamationmark" : "bolt.slash")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            Text(link.enabled ? "Нет подключения к комнате" : "Связь питомцев выключена")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
            Spacer()
            if link.enabled {
                PillButton(title: "Подключить", compact: true) { link.connect() }
            }
            PillButton(title: "Настройки", compact: true, action: onOpenSettings)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.11))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.orange.opacity(0.24)).frame(height: 1)
        }
    }

    private var chatBody: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        if link.messages.isEmpty {
                            VStack(spacing: 10) {
                                BotBodyFace(
                                    size: 56,
                                    mood: .happy(0.7),
                                    skin: skin,
                                    eyeColor: eyeColor,
                                    yaw: 10,
                                    pitch: -4
                                )
                                .frame(width: 56, height: 56)
                                .background(
                                    Circle()
                                        .fill(accent.opacity(0.18))
                                        .blur(radius: 14)
                                )
                                Text("Чат пока пуст")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text("Напиши сообщение или нажми быструю реакцию ниже — второй питомец сразу оживёт на экране")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.white.opacity(0.55))
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 250)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 60)
                        } else {
                            ForEach(link.messages.suffix(40)) { msg in
                                let isOut = msg.direction == "out"
                                let shape = UnevenRoundedRectangle(
                                    topLeadingRadius: 15,
                                    bottomLeadingRadius: isOut ? 15 : 5,
                                    bottomTrailingRadius: isOut ? 5 : 15,
                                    topTrailingRadius: 15,
                                    style: .continuous
                                )
                                HStack {
                                    if isOut { Spacer(minLength: 42) }
                                    VStack(alignment: isOut ? .trailing : .leading, spacing: 4) {
                                        HStack(spacing: 5) {
                                            if msg.kind == "reaction" {
                                                Image(systemName: "sparkles")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .foregroundStyle(accent)
                                            } else if msg.kind == "card" {
                                                Image(systemName: "rectangle.portrait.and.arrow.right")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .foregroundStyle(accent)
                                            }
                                            Text(isOut ? "Ты" : msg.senderName)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(isOut ? accent : .white.opacity(0.72))
                                            if msg.kind != "chat" {
                                                Text(msg.kind == "reaction" ? "реакция" : "карточка")
                                                    .font(.system(size: 9, weight: .semibold))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Capsule().fill(Color.white.opacity(0.09)))
                                                    .foregroundStyle(.white.opacity(0.65))
                                            }
                                            Text(Self.timeFmt.string(from: Date(timeIntervalSince1970: msg.at)))
                                                .font(.system(size: 9.5, design: .monospaced))
                                                .foregroundStyle(.white.opacity(0.38))
                                        }

                                        if let title = msg.title, !title.isEmpty {
                                            Text(title)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(.white)
                                        }
                                        Text(msg.text)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(.white.opacity(0.94))
                                            .textSelection(.enabled)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        shape.fill(
                                            isOut
                                                ? LinearGradient(
                                                    colors: [accent.opacity(0.24), accent.opacity(0.14)],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                                : LinearGradient(
                                                    colors: [Color.white.opacity(0.08), Color.white.opacity(0.05)],
                                                    startPoint: .top,
                                                    endPoint: .bottom
                                                )
                                        )
                                    )
                                    .overlay(
                                        shape.strokeBorder(
                                            isOut ? accent.opacity(0.35) : Color.white.opacity(0.08),
                                            lineWidth: 1
                                        )
                                    )
                                    if !isOut { Spacer(minLength: 42) }
                                }
                                .id(msg.id)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .onChange(of: link.messages.count) { _, _ in
                    if let lastId = link.messages.last?.id {
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
            }

            if !link.typingPeers.isEmpty {
                let names = Array(link.typingPeers.values).sorted().joined(separator: ", ")
                HStack(spacing: 6) {
                    Image(systemName: "ellipsis.bubble.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(accent)
                    Text("\(names) печатает…")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
            }

            // Quick reactions dock
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(PetLinkManager.reactions.prefix(6), id: \.effect) { item in
                        Button {
                            link.sendReaction(effect: item.effect, caption: nil)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(accent)
                                Text(item.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.86))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .background(Capsule().fill(Color.white.opacity(0.06)))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .disabled(!link.isConnected)
                        .opacity(link.isConnected ? 1 : 0.45)
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.top, 7)
            .padding(.bottom, 6)

            // Capsule composer
            HStack(spacing: 8) {
                TextField("Написать питомцу…", text: $chatDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .focused($chatFocused)
                    .onChange(of: chatDraft) { _, val in
                        link.notifyTyping(!val.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .onSubmit(submitChat)
                    .padding(.leading, 12)
                    .padding(.vertical, 8)

                let canSend = link.isConnected && !chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(action: submitChat) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(canSend ? Color.black.opacity(0.88) : Color.white.opacity(0.35))
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(canSend ? accent : Color.white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(!canSend)
                .padding(.trailing, 5)
            }
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.065))
            )
            .overlay(
                Capsule()
                    .strokeBorder(chatFocused ? accent.opacity(0.55) : Color.white.opacity(0.11), lineWidth: 1)
            )
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 14)
        }
    }

    private var reactionsBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Подпись к реакции")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                    TextField("Необязательно — всплывёт над питомцем", text: $reactionCaption)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(PetLinkManager.reactions, id: \.effect) { item in
                        Button {
                            link.sendReaction(effect: item.effect, caption: reactionCaption)
                            reactionCaption = ""
                        } label: {
                            VStack(spacing: 7) {
                                ZStack {
                                    Circle()
                                        .fill(accent.opacity(0.15))
                                        .frame(width: 36, height: 36)
                                    Image(systemName: item.symbol)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(accent)
                                }
                                Text(item.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(Color.white.opacity(0.05))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .disabled(!link.isConnected)
                        .opacity(link.isConnected ? 1 : 0.45)
                    }
                }
            }
            .padding(16)
        }
    }

    private var cardBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Live mini-preview of outgoing visor card
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(styleColor(cardStyle))
                            .frame(width: 7, height: 7)
                        Text(CompanionBranding.name().uppercased())
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(styleColor(cardStyle))
                        Spacer()
                        Text("ПРЕВЬЮ")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.35))
                    }
                    if !cardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(cardTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    Text(cardText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? "Здесь появится текст твоей карточки…"
                         : cardText)
                        .font(.system(size: 12))
                        .foregroundStyle(cardText.isEmpty ? .white.opacity(0.38) : .white.opacity(0.88))
                        .lineLimit(3)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.black.opacity(0.35))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(styleColor(cardStyle).opacity(0.45), lineWidth: 1)
                )

                // Style pills
                HStack(spacing: 6) {
                    ForEach(Self.styleOptions, id: \.style) { opt in
                        let selected = cardStyle == opt.style
                        Button {
                            withAnimation(.easeOut(duration: 0.14)) { cardStyle = opt.style }
                        } label: {
                            HStack(spacing: 5) {
                                Circle().fill(opt.color).frame(width: 6.5, height: 6.5)
                                Text(opt.title)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .white : .white.opacity(0.62))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(selected ? opt.color.opacity(0.18) : Color.white.opacity(0.045))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(selected ? opt.color.opacity(0.55) : Color.white.opacity(0.07), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }

                VStack(spacing: 9) {
                    TextField("Заголовок (опционально)", text: $cardTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))

                    TextField("Текст карточки…", text: $cardText, axis: .vertical)
                        .lineLimit(3...6)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                }

                SwitchRow(
                    title: "Озвучить карточку у получателя",
                    subtitle: "Питомец произнесёт текст голосом",
                    isOn: $cardSpeak
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.045)))

                let canSendCard = link.isConnected && !cardText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(action: submitCard) {
                    HStack(spacing: 7) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Отправить карточку")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(canSendCard ? accent.gradient : Color.white.opacity(0.08).gradient)
                    )
                    .foregroundStyle(canSendCard ? Color.black.opacity(0.88) : Color.white.opacity(0.38))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(!canSendCard)
            }
            .padding(16)
        }
    }

    private func submitCard() {
        let clean = cardText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, link.isConnected else { return }
        link.sendCard(title: cardTitle, text: clean, style: cardStyle, speak: cardSpeak)
        cardTitle = ""
        cardText = ""
    }

    private func submitChat() {
        let clean = chatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, link.isConnected else { return }
        link.notifyTyping(false)
        link.sendChat(text: clean)
        chatDraft = ""
    }
}
