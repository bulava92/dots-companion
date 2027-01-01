import AppKit
import SwiftUI
import Combine
import Foundation

struct PetLinkPeer: Codable, Equatable, Identifiable {
    let peerId: String
    let name: String
    let skin: String
    let eyeColor: String
    let platform: String

    var id: String { peerId }
}

struct PetLinkReplyRef: Equatable {
    let id: String
    let senderName: String
    let text: String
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
    var replyToId: String? = nil
    var replyToSender: String? = nil
    var replyToText: String? = nil
    var reactions: [String: [String]]? = nil
    var gameState: PetChatGameState? = nil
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

// PetLinkRoom & PetLinkCrypto live in PetLinkRooms.swift

@MainActor
final class PetLinkManager: ObservableObject {
    static let shared = PetLinkManager()

    static let enabledKey = "pet-link-enabled"
    static let serverURLKey = "pet-link-server-url"
    static let roomCodeKey = "pet-link-room-code"
    static let roomsKey = "pet-link-rooms-v1"
    static let activeRoomKey = "pet-link-active-room-v1"
    static let e2eeKey = "pet-link-e2ee"
    static let peerIdKey = "pet-link-peer-id"
    static let historyKey = "pet-link-history-v1"
    static let historyV2Key = "pet-link-history-v2"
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
    @Published var rooms: [PetLinkRoom] = [] {
        didSet { saveRooms() }
    }
    @Published var activeRoomId: String = "" {
        didSet { UserDefaults.standard.set(activeRoomId, forKey: Self.activeRoomKey) }
    }
    @Published var roomCode: String {
        didSet {
            UserDefaults.standard.set(roomCode, forKey: Self.roomCodeKey)
            guard !isSyncingActiveRoom else { return }
            updateActiveRoomCredentials(code: roomCode, password: nil)
        }
    }
    @Published var roomPassword: String = "" {
        didSet {
            guard !isSyncingActiveRoom else { return }
            updateActiveRoomCredentials(code: nil, password: roomPassword)
        }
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
    @Published var peersByRoom: [String: [PetLinkPeer]] = [:]
    @Published var joinedRoomIds: Set<String> = []
    @Published var lanPeerIds: Set<String> = []
    @Published var selectedTargetPeerId: String? = nil
    @Published var messages: [PetLinkMessage] = []
    @Published var messagesByRoom: [String: [PetLinkMessage]] = [:]
    @Published var activeTransfers: [ActiveFileTransfer] = []
    var incomingStreams: [String: IncomingFileStream] = [:]
    @Published var myStatus: PetLinkPresenceStatus = .free {
        didSet {
            UserDefaults.standard.set(myStatus.rawValue, forKey: Self.statusKey)
            broadcastMyStatus()
        }
    }
    @Published var peerStatuses: [String: PetLinkPresenceStatus] = [:]
    @Published var peerStatusesByRoom: [String: [String: PetLinkPresenceStatus]] = [:]
    @Published var typingPeers: [String: String] = [:]
    @Published var typingPeersByRoom: [String: [String: String]] = [:]
    @Published var unreadCount: Int = 0
    @Published var unreadByRoom: [String: Int] = [:]
    @Published var isChatWindowVisible: Bool = false
    @Published var isChatWindowActive: Bool = false {
        didSet {
            if isChatWindowActive { clearUnread(for: activeRoomId) }
        }
    }
    private(set) var lastIncomingIsBackgroundRoom: Bool = false

    let lanTransport = PetLinkLANTransport()
    private var lanPeersMap: [String: PetLinkLANPeer] = [:]
    private var seenMessageIds: [String] = []
    private var wireToLocalRoom: [String: String] = [:]
    private var isSyncingActiveRoom = false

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
    var onOutgoingTransferProgress: ((Double?) -> Void)?
    var profileProvider: (() -> (name: String, skin: String, eyeColor: String))?

    private var session: URLSession?
    var socketTask: URLSessionWebSocketTask?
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
        let legacyCode = d.string(forKey: Self.roomCodeKey) ?? ""
        self.roomCode = legacyCode
        self.e2eeEnabled = d.object(forKey: Self.e2eeKey) == nil ? true : d.bool(forKey: Self.e2eeKey)
        self.displayName = d.string(forKey: Self.displayNameKey) ?? ""
        self.downloadDirectory = d.string(forKey: Self.downloadDirKey) ?? ""
        if let rawSt = d.string(forKey: Self.statusKey), let st = PetLinkPresenceStatus(rawValue: rawSt) {
            self.myStatus = st
        }
        self.status = enabled ? .disconnected : .disabled
        loadRooms(legacyCode: legacyCode)
        loadHistory()
        loadUnreadCounts()
        syncActiveRoomViews()
        lanTransport.onPeersChanged = { [weak self] map in
            guard let self else { return }
            self.lanPeersMap = map
            self.lanPeerIds = Set(map.keys)
            self.pruneSelectedTargetIfOffline()
        }
        lanTransport.onIncomingEnvelope = { [weak self] env in
            self?.handleIncomingRelay(env, viaLAN: true)
        }
        lanTransport.onLocalEndpointReady = { [weak self] _, _ in
            self?.announceLocalLANEndpointIfReady()
        }
    }

    // MARK: - Multi-Room Management

    var activeRoom: PetLinkRoom? {
        rooms.first(where: { $0.id == activeRoomId }) ?? rooms.first
    }

    var hasPublicRoom: Bool {
        rooms.contains(where: { $0.isPublic || PetLinkCrypto.normalizedCode($0.code) == PetLinkCrypto.normalizedCode(PetLinkRoom.publicRoomCode) })
    }

    var activeConnectedRoomCount: Int {
        joinedRoomIds.count
    }

    func wireRoomId(for room: PetLinkRoom) -> String {
        let clean = room.code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        return e2eeEnabled
            ? PetLinkCrypto.deriveRoomId(code: clean, password: room.password)
            : PetLinkCrypto.normalizedCode(clean)
    }

    func localRoom(forWireId wireId: String) -> PetLinkRoom? {
        if let localId = wireToLocalRoom[wireId], let room = rooms.first(where: { $0.id == localId }) {
            return room
        }
        for room in rooms {
            if wireRoomId(for: room) == wireId {
                wireToLocalRoom[wireId] = room.id
                return room
            }
        }
        return nil
    }

    private func rebuildWireRoomMap() {
        var map: [String: String] = [:]
        for room in rooms {
            let wid = wireRoomId(for: room)
            if !wid.isEmpty { map[wid] = room.id }
        }
        wireToLocalRoom = map
    }

    private func loadRooms(legacyCode: String) {
        let d = UserDefaults.standard
        if let data = d.data(forKey: Self.roomsKey),
           let saved = try? JSONDecoder().decode([PetLinkRoom].self, from: data),
           !saved.isEmpty {
            self.rooms = saved
        } else {
            let initial = PetLinkRoom(
                id: "default-room",
                name: LT("Основная"),
                code: legacyCode,
                isPublic: false
            )
            self.rooms = [initial]
        }
        let savedActive = d.string(forKey: Self.activeRoomKey) ?? ""
        if rooms.contains(where: { $0.id == savedActive }) {
            self.activeRoomId = savedActive
        } else {
            self.activeRoomId = rooms[0].id
        }
        isSyncingActiveRoom = true
        self.roomCode = activeRoom?.code ?? ""
        self.roomPassword = activeRoom?.password ?? ""
        isSyncingActiveRoom = false
        rebuildWireRoomMap()
    }

    private func saveRooms() {
        if let data = try? JSONEncoder().encode(rooms) {
            UserDefaults.standard.set(data, forKey: Self.roomsKey)
        }
        rebuildWireRoomMap()
    }

    private func syncActiveRoomViews() {
        let rid = activeRoom?.id ?? ""
        isSyncingActiveRoom = true
        roomCode = activeRoom?.code ?? ""
        roomPassword = activeRoom?.password ?? ""
        isSyncingActiveRoom = false
        peers = peersByRoom[rid] ?? []
        messages = messagesByRoom[rid] ?? []
        peerStatuses = peerStatusesByRoom[rid] ?? [:]
        typingPeers = typingPeersByRoom[rid] ?? [:]
        selectedTargetPeerId = nil
        pruneSelectedTargetIfOffline()
    }

    func selectRoom(_ id: String) {
        guard rooms.contains(where: { $0.id == id }) else { return }
        guard activeRoomId != id else {
            clearUnread(for: id)
            return
        }
        activeRoomId = id
        clearUnread(for: id)
        syncActiveRoomViews()
        restartLANForActiveRoom()
    }

    func addRoom(name: String, code: String, password: String = "", isPublic: Bool = false) {
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let room = PetLinkRoom(
            id: isPublic ? PetLinkRoom.publicRoomId : UUID().uuidString.lowercased(),
            name: cleanName.isEmpty ? LT("Комната") : cleanName,
            code: cleanCode,
            password: isPublic ? "" : password.trimmingCharacters(in: .whitespacesAndNewlines),
            isPublic: isPublic
        )
        rooms.append(room)
        activeRoomId = room.id
        syncActiveRoomViews()
        if enabled {
            if isConnected, let task = socketTask, !cleanCode.isEmpty {
                sendJoin(for: room, on: task)
                restartLANForActiveRoom()
            } else {
                connectIfConfigured()
            }
        }
    }

    func addPublicRoom() {
        if let existing = rooms.first(where: { $0.isPublic || PetLinkCrypto.normalizedCode($0.code) == PetLinkCrypto.normalizedCode(PetLinkRoom.publicRoomCode) }) {
            selectRoom(existing.id)
            return
        }
        let pub = PetLinkRoom.makePublicRoom()
        addRoom(name: pub.name, code: pub.code, isPublic: true)
    }

    func removeRoom(_ id: String) {
        guard rooms.count > 1, let idx = rooms.firstIndex(where: { $0.id == id }) else { return }
        let removed = rooms[idx]
        let oldWire = wireRoomId(for: removed)
        rooms.remove(at: idx)
        if isConnected, let task = socketTask, !oldWire.isEmpty {
            sendRawJSON(["type": "leave", "room": oldWire], on: task)
        }
        joinedRoomIds.remove(id)
        peersByRoom.removeValue(forKey: id)
        messagesByRoom.removeValue(forKey: id)
        unreadByRoom.removeValue(forKey: id)
        peerStatusesByRoom.removeValue(forKey: id)
        typingPeersByRoom.removeValue(forKey: id)
        recomputeTotalUnread()
        saveHistory()
        if activeRoomId == id {
            activeRoomId = rooms[0].id
            syncActiveRoomViews()
            restartLANForActiveRoom()
        }
    }

    private func updateActiveRoomCredentials(code: String?, password: String?) {
        guard let idx = rooms.firstIndex(where: { $0.id == activeRoomId }) else { return }
        let oldWire = wireRoomId(for: rooms[idx])
        if let code { rooms[idx].code = code }
        if let password { rooms[idx].password = password.trimmingCharacters(in: .whitespacesAndNewlines) }
        let newWire = wireRoomId(for: rooms[idx])
        if isConnected, let task = socketTask, oldWire != newWire {
            if !oldWire.isEmpty {
                sendRawJSON(["type": "leave", "room": oldWire], on: task)
                joinedRoomIds.remove(rooms[idx].id)
                peersByRoom[rooms[idx].id] = []
                peers = []
            }
            if !newWire.isEmpty {
                sendJoin(for: rooms[idx], on: task)
            }
        }
        restartLANForActiveRoom()
    }

    private func restartLANForActiveRoom() {
        guard enabled, let active = activeRoom else {
            lanTransport.stop()
            return
        }
        let wid = wireRoomId(for: active)
        if wid.isEmpty {
            lanTransport.stop()
        } else {
            lanTransport.start(roomTag: wid, peerId: peerId, displayName: effectiveDisplayName)
        }
    }

    private func clearUnread(for roomId: String) {
        if (unreadByRoom[roomId] ?? 0) > 0 {
            unreadByRoom[roomId] = 0
            recomputeTotalUnread()
        }
    }

    func incrementUnread(for roomId: String) {
        unreadByRoom[roomId] = (unreadByRoom[roomId] ?? 0) + 1
        recomputeTotalUnread()
    }

    private func recomputeTotalUnread() {
        unreadCount = unreadByRoom.values.reduce(0, +)
        saveUnreadCounts()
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
        for room in rooms where !room.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sendEphemeralRelay(statusRelayBody(for: room), room: room, targetOverride: nil)
        }
    }

    func otherPeers(in roomId: String) -> [PetLinkPeer] {
        var result: [PetLinkPeer] = []
        var seen = Set<String>()
        for p in (peersByRoom[roomId] ?? []) where p.peerId != peerId {
            result.append(p)
            seen.insert(p.peerId)
        }
        if roomId == activeRoomId {
            for (_, lp) in lanPeersMap where lp.peerId != peerId && !seen.contains(lp.peerId) {
                result.append(PetLinkPeer(peerId: lp.peerId, name: lp.name, skin: "obsidian", eyeColor: "ice", platform: lp.platform))
                seen.insert(lp.peerId)
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var otherPeers: [PetLinkPeer] {
        otherPeers(in: activeRoomId)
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
        let hasAnyRoom = rooms.contains { !$0.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard hasAnyRoom else {
            disconnect(keepEnabled: true)
            return
        }
        connect()
    }

    func connect() {
        guard enabled else { status = .disabled; return }
        let rawURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let configuredRooms = rooms.filter { !$0.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !configuredRooms.isEmpty else {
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
        joinedRoomIds.removeAll()
        rebuildWireRoomMap()
        status = .connecting

        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = false
        let sess = URLSession(configuration: cfg)
        let task = sess.webSocketTask(with: url)
        session = sess
        socketTask = task
        task.resume()

        sendJoinAllRooms(on: task)
        startReceiveLoop(task: task)
        startPingLoop(task: task)

        restartLANForActiveRoom()
    }

    func disconnect(keepEnabled: Bool = false) {
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempt = 0
        teardownSocket()
        lanTransport.stop()
        for (_, stream) in incomingStreams {
            stream.closeAndCleanupOnError()
        }
        incomingStreams.removeAll()
        activeTransfers.removeAll()
        joinedRoomIds.removeAll()
        peersByRoom.removeAll()
        peers = []
        selectedTargetPeerId = nil
        status = (enabled && keepEnabled) ? .disconnected : (enabled ? .disconnected : .disabled)
    }

    func refreshProfileOnServer() {
        profileSyncTask?.cancel()
        profileSyncTask = nil
        lanTransport.updateDisplayName(effectiveDisplayName)
        guard isConnected, let task = socketTask else { return }
        let profile = profileProvider?() ?? (name: CompanionBranding.name(), skin: BotSkin.selected().rawValue, eyeColor: BotEyeColor.selected().rawValue)
        sendRawJSON([
            "type": "profile",
            "name": effectiveDisplayName,
            "skin": profile.skin,
            "eyeColor": profile.eyeColor,
            "platform": "macos"
        ], on: task)
    }

    private func scheduleProfileSync() {
        profileSyncTask?.cancel()
        guard isConnected else { return }
        profileSyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled, let self, self.isConnected else { return }
            self.refreshProfileOnServer()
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
        let hasAnyRoom = rooms.contains { !$0.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard enabled, hasAnyRoom else { return }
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

    private func sendJoin(for room: PetLinkRoom, on task: URLSessionWebSocketTask) {
        let wid = wireRoomId(for: room)
        guard !wid.isEmpty else { return }
        wireToLocalRoom[wid] = room.id
        let profile = profileProvider?() ?? (name: CompanionBranding.name(), skin: BotSkin.selected().rawValue, eyeColor: BotEyeColor.selected().rawValue)
        let payload: [String: Any] = [
            "type": "join",
            "room": wid,
            "peerId": peerId,
            "name": effectiveDisplayName,
            "skin": profile.skin,
            "eyeColor": profile.eyeColor,
            "platform": "macos"
        ]
        sendRawJSON(payload, on: task)
    }

    private func sendJoinAllRooms(on task: URLSessionWebSocketTask) {
        for room in rooms where !room.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sendJoin(for: room, on: task)
        }
    }

    func sendRawJSON(_ dict: [String: Any], on task: URLSessionWebSocketTask) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { [weak self] err in
            if err != nil {
                Task { @MainActor [weak self] in
                    guard let self, self.socketTask === task else { return }
                    self.status = .disconnected
                    self.joinedRoomIds.removeAll()
                    self.peersByRoom.removeAll()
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
                    self.joinedRoomIds.removeAll()
                    self.peersByRoom.removeAll()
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
            if let wid = json["room"] as? String, let room = localRoom(forWireId: wid) {
                joinedRoomIds.insert(room.id)
                sendEphemeralRelay(statusRelayBody(for: room), room: room, targetOverride: nil)
            } else {
                broadcastMyStatus()
            }
        case "left":
            if let wid = json["room"] as? String, let room = localRoom(forWireId: wid) {
                joinedRoomIds.remove(room.id)
                peersByRoom[room.id] = []
                if room.id == activeRoomId { peers = [] }
            }
        case "peers":
            if let list = json["peers"] as? [[String: Any]] {
                let targetRoomId: String
                if let wid = json["room"] as? String, let room = localRoom(forWireId: wid) {
                    targetRoomId = room.id
                } else {
                    targetRoomId = activeRoomId
                }
                let prevIds = Set((peersByRoom[targetRoomId] ?? []).map(\.peerId))
                let parsed: [PetLinkPeer] = list.compactMap { item in
                    guard let pid = item["peerId"] as? String else { return nil }
                    return PetLinkPeer(
                        peerId: pid,
                        name: (item["name"] as? String) ?? "Dots",
                        skin: (item["skin"] as? String) ?? "obsidian",
                        eyeColor: (item["eyeColor"] as? String) ?? "ice",
                        platform: (item["platform"] as? String) ?? "unknown"
                    )
                }
                peersByRoom[targetRoomId] = parsed
                if targetRoomId == activeRoomId {
                    peers = parsed
                    pruneSelectedTargetIfOffline()
                }
                let nextIds = Set(parsed.map(\.peerId))
                if targetRoomId == activeRoomId {
                    lanTransport.pruneHintedPeers(keeping: nextIds)
                }
                if !nextIds.subtracting(prevIds).isEmpty,
                   let room = rooms.first(where: { $0.id == targetRoomId }) {
                    sendEphemeralRelay(statusRelayBody(for: room), room: room, targetOverride: nil)
                }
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
        let outerFromPeerId = (envelope["fromPeerId"] as? String) ?? ""
        if outerFromPeerId == peerId { return }
        if let targetId = envelope["toPeerId"] as? String, !targetId.isEmpty, targetId != peerId {
            return
        }
        let isDirect = (envelope["toPeerId"] as? String) == peerId
        let outerFromName = (envelope["fromName"] as? String) ?? LT("Питомец")
        let outerFromPlatform = (envelope["fromPlatform"] as? String) ?? "unknown"
        let at = (envelope["at"] as? TimeInterval) ?? Date().timeIntervalSince1970
        let encrypted = (envelope["encrypted"] as? Bool) ?? false
        let transportTag = viaLAN ? "lan" : "relay"

        // Security fix #1: reject plaintext downgrade when E2EE is enabled
        if e2eeEnabled && !encrypted {
            return
        }

        // Resolve target room from wire room id (or fall back to active room for legacy/LAN)
        let targetRoom: PetLinkRoom
        if let wid = envelope["room"] as? String, !wid.isEmpty, let found = localRoom(forWireId: wid) {
            targetRoom = found
        } else if let active = activeRoom {
            targetRoom = active
        } else {
            return
        }
        let targetRoomId = targetRoom.id

        let body: [String: Any]?
        if encrypted {
            if let b64 = envelope["payload"] as? String {
                body = PetLinkCrypto.decrypt(base64: b64, code: targetRoom.code, password: targetRoom.password)
            } else {
                body = nil
            }
        } else {
            body = envelope["payload"] as? [String: Any]
        }

        guard let body, let kind = body["kind"] as? String else { return }

        // Security fix #3: verify authenticated sender metadata inside AES-GCM payload
        let fromPeerId: String
        let fromName: String
        let fromPlatform: String
        if encrypted, let innerPeerId = body["_senderPeerId"] as? String, !innerPeerId.isEmpty {
            if !outerFromPeerId.isEmpty && outerFromPeerId != innerPeerId {
                return
            }
            if innerPeerId == peerId { return }
            fromPeerId = innerPeerId
            fromName = (body["_senderName"] as? String)?.isEmpty == false ? (body["_senderName"] as! String) : outerFromName
            fromPlatform = (body["_senderPlatform"] as? String)?.isEmpty == false ? (body["_senderPlatform"] as! String) : outerFromPlatform
        } else {
            fromPeerId = outerFromPeerId
            fromName = outerFromName
            fromPlatform = outerFromPlatform
        }

        if kind != "typing" && kind != "status" {
            guard markSeen(id: msgId) else { return }
        }

        let isBackgroundRoom = targetRoomId != activeRoomId
        lastIncomingIsBackgroundRoom = isBackgroundRoom
        let shouldMarkUnread = !isChatWindowActive || isBackgroundRoom
        let roomTagSuffix = (rooms.count > 1 && isBackgroundRoom) ? " · \(targetRoom.name)" : ""
        let senderLabel = (isDirect ? "\(fromName) · \(LT("лично"))" : fromName) + roomTagSuffix

        func clearTypingForSender() {
            guard !fromPeerId.isEmpty else { return }
            typingPeersByRoom[targetRoomId]?.removeValue(forKey: fromPeerId)
            if targetRoomId == activeRoomId {
                typingPeers.removeValue(forKey: fromPeerId)
            }
        }

        switch kind {
        case "reaction":
            let effect = (body["effect"] as? String) ?? "wink"
            let caption = (body["caption"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let display = (caption?.isEmpty == false) ? caption! : reactionTitle(for: effect)
            if shouldMarkUnread { incrementUnread(for: targetRoomId) }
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
            ), roomId: targetRoomId)
            onIncomingReaction?(fromPeerId, senderLabel, isDirect, effect, caption?.isEmpty == false ? caption : nil)

        case "card":
            let text = (body["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return }
            let title = (body["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let styleRaw = (body["style"] as? String) ?? "note"
            let style = CardStyle(rawValue: styleRaw) ?? .note
            let speak = body["speak"] as? Bool
            if shouldMarkUnread { incrementUnread(for: targetRoomId) }
            clearTypingForSender()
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
            ), roomId: targetRoomId)
            onIncomingCard?(fromPeerId, senderLabel, isDirect, title?.isEmpty == false ? title : nil, text, style, speak)

        case "chat":
            let text = (body["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return }
            let replyToId = (body["replyToId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let replyToSender = (body["replyToSender"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let replyToText = (body["replyToText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if shouldMarkUnread { incrementUnread(for: targetRoomId) }
            clearTypingForSender()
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
                transport: transportTag,
                replyToId: replyToId?.isEmpty == false ? replyToId : nil,
                replyToSender: replyToSender?.isEmpty == false ? replyToSender : nil,
                replyToText: replyToText?.isEmpty == false ? replyToText : nil
            ), roomId: targetRoomId)
            onIncomingChat?(fromPeerId, senderLabel, isDirect, text)

        case "image":
            guard let b64 = body["imageBase64"] as? String,
                  let imgData = Data(base64Encoded: b64), !imgData.isEmpty else { return }
            let caption = (body["caption"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayText = (caption?.isEmpty == false) ? caption! : LT("Картинка")
            let imgFileName = "image-\(Int(at)).jpg"
            let savedURL = targetRoom.isPublic && Int64(imgData.count) > PetLinkRoom.publicAutoFileLimitBytes
                ? nil
                : saveReceivedFile(data: imgData, fileName: imgFileName)
            if shouldMarkUnread { incrementUnread(for: targetRoomId) }
            clearTypingForSender()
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
            ), roomId: targetRoomId)
            onIncomingImage?(fromPeerId, senderLabel, imgData, caption?.isEmpty == false ? caption : nil, isDirect)

        case "file":
            guard let b64 = body["fileBase64"] as? String,
                  let fileData = Data(base64Encoded: b64), !fileData.isEmpty else { return }
            let rawName = (body["fileName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "file.bin"
            let safeName = Self.sanitizedFileName(rawName)
            if targetRoom.isPublic && Int64(fileData.count) > PetLinkRoom.publicAutoFileLimitBytes {
                if shouldMarkUnread { incrementUnread(for: targetRoomId) }
                recordMessage(PetLinkMessage(
                    id: msgId,
                    direction: "in",
                    kind: "chat",
                    senderName: fromName,
                    senderPlatform: fromPlatform,
                    text: L("Файл «\(safeName)» (\(Self.formatByteCount(fileData.count))) не сохранён: лимит 2 МБ в общей комнате", "File «\(safeName)» (\(Self.formatByteCount(fileData.count))) blocked: 2 MB limit in public room"),
                    title: nil,
                    effect: nil,
                    style: nil,
                    at: at,
                    toPeerId: isDirect ? peerId : nil,
                    toName: isDirect ? effectiveDisplayName : nil,
                    imageBase64: nil,
                    transport: transportTag
                ), roomId: targetRoomId)
                return
            }
            guard let savedURL = saveReceivedFile(data: fileData, fileName: safeName) else { return }
            if shouldMarkUnread { incrementUnread(for: targetRoomId) }
            clearTypingForSender()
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
            ), roomId: targetRoomId)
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
                at: at,
                roomId: targetRoomId,
                isPublicRoom: targetRoom.isPublic
            )

        case "typing":
            let active = (body["active"] as? Bool) ?? false
            let peerKey = fromPeerId.isEmpty ? fromName : fromPeerId
            let timerKey = "\(targetRoomId):\(peerKey)"
            peerTypingTimers[timerKey]?.cancel()
            var roomTyping = typingPeersByRoom[targetRoomId] ?? [:]
            if active {
                roomTyping[peerKey] = fromName
                typingPeersByRoom[targetRoomId] = roomTyping
                if targetRoomId == activeRoomId { typingPeers = roomTyping }
                peerTypingTimers[timerKey] = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(4.5))
                    guard !Task.isCancelled, let self else { return }
                    self.typingPeersByRoom[targetRoomId]?.removeValue(forKey: peerKey)
                    if self.activeRoomId == targetRoomId {
                        self.typingPeers.removeValue(forKey: peerKey)
                    }
                }
            } else {
                roomTyping.removeValue(forKey: peerKey)
                typingPeersByRoom[targetRoomId] = roomTyping
                if targetRoomId == activeRoomId { typingPeers = roomTyping }
            }
            if targetRoomId == activeRoomId {
                onPeerTyping?(fromName, active)
            }

        case "status":
            if let raw = body["status"] as? String,
               let st = PetLinkPresenceStatus(rawValue: raw),
               !fromPeerId.isEmpty {
                var map = peerStatusesByRoom[targetRoomId] ?? [:]
                map[fromPeerId] = st
                peerStatusesByRoom[targetRoomId] = map
                if targetRoomId == activeRoomId {
                    peerStatuses = map
                }
            }
            handleIncomingLANHint(from: body, peerId: fromPeerId, name: fromName, platform: fromPlatform, roomId: targetRoomId)

        case "msg_reaction":
            handleIncomingMessageReaction(body: body, fromPeerId: fromPeerId, roomId: targetRoomId)

        case "game":
            handleIncomingGame(body: body, fromPeerId: fromPeerId, fromName: fromName, senderLabel: senderLabel, fromPlatform: fromPlatform, msgId: msgId, at: at, roomId: targetRoomId, toPeerId: isDirect ? peerId : nil)

        default:
            break
        }
    }

}
// PetLinkTabView lives in PetLinkRooms.swift
