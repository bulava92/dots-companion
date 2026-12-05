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

    let peerId: String

    var onIncomingReaction: ((_ fromName: String, _ effect: String, _ caption: String?) -> Void)?
    var onIncomingCard: ((_ fromName: String, _ title: String?, _ text: String, _ style: CardStyle, _ speak: Bool?) -> Void)?
    var onIncomingChat: ((_ fromName: String, _ text: String) -> Void)?
    var profileProvider: (() -> (name: String, skin: String, eyeColor: String))?

    private var session: URLSession?
    private var socketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var reconnectAttempt = 0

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
        self.status = enabled ? .disconnected : .disabled
        loadHistory()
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
        case "peers":
            if let list = json["peers"] as? [[String: Any]] {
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

        default:
            break
        }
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

// MARK: - Control Center Tab: Питомцы / Мини-чат

struct PetLinkTabView: View {
    @ObservedObject var model: ControlCenterModel
    @ObservedObject private var link = PetLinkManager.shared

    @State private var reactionCaption = ""
    @State private var cardTitle = ""
    @State private var cardText = ""
    @State private var cardStyle: CardStyle = .note
    @State private var cardSpeak = false
    @State private var chatDraft = ""

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "Питомцы / Мини-чат",
                subtitle: "Связь между питомцами на macOS и Windows: реакции, карточки и мини-чат",
                trailing: AnyView(
                    InfoChip(
                        symbol: link.isConnected ? "circle.fill" : "circle",
                        text: link.status.label,
                        tint: link.status.color
                    )
                )
            )

            SectionCard(title: "Подключение к комнате", subtitle: "Без регистрации — общий код комнаты и опциональное E2EE (AES-256-GCM)") {
                VStack(alignment: .leading, spacing: 10) {
                    SwitchRow(
                        title: "Включить связь питомцев",
                        isOn: Binding(get: { link.enabled }, set: { link.enabled = $0 })
                    )

                    if link.enabled {
                        HStack(spacing: 8) {
                            Text("Relay URL")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(width: 76, alignment: .leading)
                            TextField("ws://127.0.0.1:8787/ws", text: $link.serverURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }

                        HStack(spacing: 8) {
                            Text("Код комнаты")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(width: 76, alignment: .leading)
                            TextField("XXXX-XXXX-XXXX", text: $link.roomCode)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                            PillButton(title: "Создать", symbol: "wand.and.stars", compact: true) {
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
                            title: "Шифрование E2EE (AES-256-GCM из кода комнаты)",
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
                            Divider().opacity(0.45)
                            HStack(spacing: 6) {
                                Text("Рядом:")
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
                SectionCard(title: "Отправить реакцию", subtitle: "Проиграется у другого питомца сразу на экране") {
                    VStack(alignment: .leading, spacing: 9) {
                        TextField("Короткая подпись (необязательно)", text: $reactionCaption)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
                            ForEach(PetLinkManager.reactions, id: \.effect) { item in
                                PillButton(title: item.title, symbol: item.symbol, compact: true, fullWidth: true) {
                                    link.sendReaction(effect: item.effect, caption: reactionCaption)
                                    reactionCaption = ""
                                }
                                .disabled(!link.isConnected)
                            }
                        }
                    }
                }

                SectionCard(title: "Отправить карточку", subtitle: "Прилетит в стандартный визор-пузырь с твоим именем и кнопкой ответа") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("Заголовок (опционально)", text: $cardTitle)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                            Picker("", selection: $cardStyle) {
                                Text("Заметка").tag(CardStyle.note)
                                Text("Похвала").tag(CardStyle.praise)
                                Text("Напоминание").tag(CardStyle.reminder)
                                Text("Важно").tag(CardStyle.important)
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                        HStack(spacing: 8) {
                            TextField("Текст карточки…", text: $cardText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                                .onSubmit(submitCard)
                            PillButton(title: "Отправить", symbol: "paperplane.fill", active: true, tint: model.eyeColor.swiftUIColor, compact: true) {
                                submitCard()
                            }
                            .disabled(!link.isConnected || cardText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        SwitchRow(title: "Озвучить карточку у получателя", isOn: $cardSpeak)
                    }
                }

                SectionCard(
                    title: "Мини-чат (\(link.messages.count))",
                    trailing: link.messages.isEmpty ? nil : AnyView(
                        Button("Очистить") { link.clearHistory() }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    )
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        if link.messages.isEmpty {
                            Text("Сообщений пока нет. Подключись к комнате и отправь привет!")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        } else {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(link.messages.suffix(20)) { msg in
                                        HStack(alignment: .top, spacing: 8) {
                                            VStack(alignment: msg.direction == "out" ? .trailing : .leading, spacing: 2) {
                                                HStack(spacing: 5) {
                                                    Text(msg.direction == "out" ? "Ты" : msg.senderName)
                                                        .font(.system(size: 10.5, weight: .semibold))
                                                        .foregroundStyle(msg.direction == "out" ? model.eyeColor.swiftUIColor : .secondary)
                                                    if msg.kind != "chat" {
                                                        Text(msg.kind == "reaction" ? "реакция" : "карточка")
                                                            .font(.system(size: 9.5, weight: .medium))
                                                            .foregroundStyle(.secondary)
                                                    }
                                                    Text(Self.timeFmt.string(from: Date(timeIntervalSince1970: msg.at)))
                                                        .font(.system(size: 9.5, design: .monospaced))
                                                        .foregroundStyle(.tertiary)
                                                }
                                                Text(msg.title.map { "\($0): \(msg.text)" } ?? msg.text)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(.primary)
                                                    .textSelection(.enabled)
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(
                                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                    .fill(msg.direction == "out" ? model.eyeColor.swiftUIColor.opacity(0.16) : Color.primary.opacity(0.055))
                                            )
                                        }
                                        .frame(maxWidth: .infinity, alignment: msg.direction == "out" ? .trailing : .leading)
                                    }
                                }
                            }
                            .frame(maxHeight: 190)
                        }

                        HStack(spacing: 8) {
                            TextField("Написать в мини-чат…", text: $chatDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12.5))
                                .onSubmit(submitChat)
                            PillButton(title: "Отправить", symbol: "arrow.up.circle.fill", active: true, tint: model.eyeColor.swiftUIColor, compact: true) {
                                submitChat()
                            }
                            .disabled(!link.isConnected || chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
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
        link.sendChat(text: clean)
        chatDraft = ""
    }
}
