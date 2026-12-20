import AppKit
import CommonCrypto
import CryptoKit
import Foundation
import SwiftUI

struct PetLinkRoom: Codable, Equatable, Identifiable {
    let id: String
    var name: String
    var code: String
    var password: String
    var isPublic: Bool

    static let publicRoomId = "public-lobby"
    static let publicRoomCode = "DOTS-PUBLIC-LOBBY"
    static let publicAutoFileLimitBytes: Int64 = 2 * 1024 * 1024 // 2 MB auto-receive cap in public room

    static func makePublicRoom() -> PetLinkRoom {
        PetLinkRoom(
            id: publicRoomId,
            name: LT("Общая"),
            code: publicRoomCode,
            password: "",
            isPublic: true
        )
    }

    init(id: String = UUID().uuidString.lowercased(), name: String, code: String, password: String = "", isPublic: Bool = false) {
        self.id = id
        self.name = name
        self.code = code
        self.password = password
        self.isPublic = isPublic
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.code = try c.decode(String.self, forKey: .code)
        self.password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
        self.isPublic = try c.decodeIfPresent(Bool.self, forKey: .isPublic) ?? false
    }
}

enum PetLinkCrypto {
    private static let kdfIterations: UInt32 = 100_000
    private static let roomSalt = Data("dots-petlink-kdf-v2-room".utf8)
    private static let keySalt = Data("dots-petlink-kdf-v2-key".utf8)
    private static let cacheLock = NSLock()
    private static var roomIdCache: [String: String] = [:]
    private static var keyCache: [String: Data] = [:]

    static func normalizedCode(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func secretMaterial(code: String, password: String = "") -> String {
        let cleanCode = normalizedCode(code)
        let cleanPass = password.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanPass.isEmpty ? cleanCode : "\(cleanCode)\u{0000}\(cleanPass)"
    }

    private static func pbkdf2(password: String, salt: Data, length: Int = 32) -> Data {
        let passData = Data(password.utf8)
        var derived = Data(count: length)
        let status = derived.withUnsafeMutableBytes { derivedPtr in
            salt.withUnsafeBytes { saltPtr in
                passData.withUnsafeBytes { passPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                        passData.count,
                        saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        kdfIterations,
                        derivedPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        length
                    )
                }
            }
        }
        if status == kCCSuccess {
            return derived
        }
        // Should never fail on macOS, but keep deterministic fallback
        let digest = SHA256.hash(data: salt + passData)
        return Data(digest)
    }

    static func deriveRoomId(code: String, password: String = "") -> String {
        let material = secretMaterial(code: code, password: password)
        cacheLock.lock()
        if let cached = roomIdCache[material] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let derived = pbkdf2(password: material, salt: roomSalt, length: 32)
        let hex = derived.map { String(format: "%02x", $0) }.joined()

        cacheLock.lock()
        if roomIdCache.count > 64 { roomIdCache.removeAll() }
        roomIdCache[material] = hex
        cacheLock.unlock()
        return hex
    }

    static func deriveKey(code: String, password: String = "") -> SymmetricKey {
        let material = secretMaterial(code: code, password: password)
        cacheLock.lock()
        if let cached = keyCache[material] {
            cacheLock.unlock()
            return SymmetricKey(data: cached)
        }
        cacheLock.unlock()

        let derived = pbkdf2(password: material, salt: keySalt, length: 32)

        cacheLock.lock()
        if keyCache.count > 64 { keyCache.removeAll() }
        keyCache[material] = derived
        cacheLock.unlock()
        return SymmetricKey(data: derived)
    }

    static func encrypt(jsonObject: [String: Any], code: String, password: String = "") -> String? {
        guard let plain = try? JSONSerialization.data(withJSONObject: jsonObject) else { return nil }
        let key = deriveKey(code: code, password: password)
        guard let sealed = try? AES.GCM.seal(plain, using: key) else { return nil }
        var combined = Data()
        combined.append(contentsOf: sealed.nonce)
        combined.append(sealed.ciphertext)
        combined.append(sealed.tag)
        return combined.base64EncodedString()
    }

    static func decrypt(base64: String, code: String, password: String = "") -> [String: Any]? {
        guard let raw = Data(base64Encoded: base64), raw.count >= 28 else { return nil }
        let nonceData = raw.prefix(12)
        let tagData = raw.suffix(16)
        let cipherData = raw.dropFirst(12).dropLast(16)
        guard let nonce = try? AES.GCM.Nonce(data: nonceData),
              let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: cipherData, tag: tagData) else { return nil }
        let key = deriveKey(code: code, password: password)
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

    static func isWeakCode(_ raw: String, password: String = "") -> Bool {
        let cleanPass = password.trimmingCharacters(in: .whitespacesAndNewlines)
        let compact = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        if !cleanPass.isEmpty && compact.count + cleanPass.count >= 8 { return false }
        return !compact.isEmpty && compact.count < 8
    }

    static func isInsecureRemoteURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "ws",
              let host = url.host?.lowercased() else { return false }
        return host != "127.0.0.1" && host != "localhost" && host != "::1"
    }
}

// MARK: - Control Center Tab: Настройки связи питомцев

struct PetLinkTabView: View {
    @ObservedObject var model: ControlCenterModel
    @ObservedObject private var link = PetLinkManager.shared
    @State private var confirmClearHistory = false
    @State private var showAddRoom = false
    @State private var newRoomName = ""
    @State private var newRoomCode = ""
    @State private var newRoomPassword = ""
    @State private var copiedRoomId: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: LT("Питомцы"),
                subtitle: LT("Несколько комнат онлайн одновременно, E2EE (AES-256-GCM + PBKDF2) и отдельный мини-чат"),
                trailing: AnyView(
                    InfoChip(
                        symbol: link.isConnected ? "circle.fill" : "circle",
                        text: link.status.label,
                        tint: link.status.color
                    )
                )
            )

            SectionCard(title: LT("Подключение"), subtitle: LT("Без регистрации — общий код комнаты и сквозное шифрование E2EE (AES-256-GCM)")) {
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

                        if PetLinkCrypto.isInsecureRemoteURL(link.serverURL) {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.orange)
                                Text(LT("Используется незашифрованный ws:// для внешнего сервера — лучше wss://"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.orange.opacity(0.92))
                            }
                        }

                        SwitchRow(
                            title: LT("Шифрование E2EE (AES-256-GCM)"),
                            subtitle: LT("Ключ выводится через PBKDF2 из кода комнаты; нешифрованные пакеты отклоняются"),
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
                                PillButton(title: LT("Подключиться"), symbol: "bolt.horizontal.fill", active: true, tint: model.uiAccentColor, compact: true) {
                                    link.connect()
                                }
                            }
                            Spacer()
                            Text(L("Комнат онлайн: \(link.activeConnectedRoomCount)/\(link.rooms.filter { !$0.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count)", "Rooms online: \(link.activeConnectedRoomCount)/\(link.rooms.filter { !$0.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count)"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .font(.system(size: 12.5))
            }

            if link.enabled {
                SectionCard(
                    title: LT("Комнаты"),
                    subtitle: LT("Все комнаты из списка держатся онлайн одновременно; переключение мгновенное")
                ) {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(link.rooms) { room in
                            roomRow(room)
                        }

                        if showAddRoom {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(spacing: 6) {
                                    TextField(LT("Название комнаты"), text: $newRoomName)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 12))
                                    TextField("XXXX-XXXX-XXXX", text: $newRoomCode)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 12, design: .monospaced))
                                    PillButton(title: LT("Код"), symbol: "wand.and.stars", compact: true) {
                                        newRoomCode = PetLinkCrypto.generateInviteCode()
                                    }
                                }
                                SecureField(LT("Пароль (опционально)"), text: $newRoomPassword)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12))
                                if PetLinkCrypto.isWeakCode(newRoomCode, password: newRoomPassword) {
                                    Text(LT("Короткий код легко подобрать — лучше 8+ символов или «Код»"))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.orange)
                                }
                                HStack(spacing: 6) {
                                    PillButton(title: LT("Добавить"), symbol: "plus.circle.fill", active: true, tint: model.uiAccentColor, compact: true) {
                                        let code = newRoomCode.trimmingCharacters(in: .whitespacesAndNewlines)
                                        let finalCode = code.isEmpty ? PetLinkCrypto.generateInviteCode() : code
                                        let name = newRoomName.trimmingCharacters(in: .whitespacesAndNewlines)
                                        let finalName = name.isEmpty ? L("Комната \(link.rooms.count + 1)", "Room \(link.rooms.count + 1)") : name
                                        link.addRoom(name: finalName, code: finalCode, password: newRoomPassword, isPublic: false)
                                        newRoomName = ""
                                        newRoomCode = ""
                                        newRoomPassword = ""
                                        showAddRoom = false
                                    }
                                    PillButton(title: LT("Отмена"), symbol: "xmark", compact: true) {
                                        showAddRoom = false
                                        newRoomName = ""
                                        newRoomCode = ""
                                        newRoomPassword = ""
                                    }
                                }
                            }
                            .padding(9)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.04)))
                        } else {
                            HStack(spacing: 8) {
                                PillButton(title: LT("Добавить комнату"), symbol: "plus", compact: true) {
                                    newRoomName = ""
                                    newRoomCode = PetLinkCrypto.generateInviteCode()
                                    showAddRoom = true
                                }
                                if !link.hasPublicRoom {
                                    PillButton(title: LT("Общая комната"), symbol: "globe", compact: true) {
                                        link.addPublicRoom()
                                    }
                                }
                            }
                        }

                        if let active = link.activeRoom {
                            Divider().opacity(0.3)
                            HStack(spacing: 8) {
                                Text(LT("Код активной:"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                TextField("XXXX-XXXX-XXXX", text: $link.roomCode)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .disabled(active.isPublic)
                                if !active.isPublic {
                                    PillButton(title: LT("Новый"), symbol: "wand.and.stars", compact: true) {
                                        link.roomCode = PetLinkCrypto.generateInviteCode()
                                    }
                                }
                                if !active.code.isEmpty {
                                    PillButton(title: copiedRoomId == active.id ? LT("Скопировано") : LT("Копировать"), symbol: copiedRoomId == active.id ? "checkmark" : "doc.on.doc", compact: true) {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(active.code, forType: .string)
                                        copiedRoomId = active.id
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                                            if copiedRoomId == active.id { copiedRoomId = nil }
                                        }
                                    }
                                }
                            }
                            if !active.isPublic {
                                HStack(spacing: 8) {
                                    Text(LT("Пароль:"))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                    SecureField(LT("Пароль (опционально)"), text: $link.roomPassword)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 11.5))
                                }
                            }
                            if !active.isPublic && PetLinkCrypto.isWeakCode(active.code, password: active.password) {
                                Text(LT("Короткий код комнаты легко подобрать — рекомендуется 12 символов"))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.orange)
                            }
                            if active.isPublic {
                                Text(LT("Общая комната: автоприём файлов ограничен 2 МБ для безопасности"))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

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
                                    .fill(model.uiAccentColor.gradient)
                            )
                            .foregroundStyle(.black.opacity(0.88))
                            .shadow(color: model.uiAccentColor.opacity(0.24), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .dotsInteractiveHover(tint: model.uiAccentColor, cornerRadius: 9.5, scale: DotsHoverTokens.buttonScale)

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
                        LT("Очистить историю текущей комнаты?"),
                        isPresented: $confirmClearHistory,
                        titleVisibility: .visible
                    ) {
                        Button(LT("Очистить"), role: .destructive) {
                            link.clearHistory()
                        }
                        Button(LT("Отмена"), role: .cancel) {}
                    } message: {
                        Text(LT("Все локально сохранённые сообщения этой комнаты будут удалены."))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func roomRow(_ room: PetLinkRoom) -> some View {
        let isActive = room.id == link.activeRoomId
        let peerCount = link.otherPeers(in: room.id).count
        let unread = link.unreadByRoom[room.id] ?? 0
        HStack(spacing: 8) {
            Button {
                link.selectRoom(room.id)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: room.isPublic ? "globe" : (room.password.isEmpty ? "lock.fill" : "key.fill"))
                        .font(.system(size: 11))
                        .foregroundStyle(isActive ? model.uiAccentColor : .secondary)
                    Text(room.name)
                        .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? .primary : .secondary)
                        .lineLimit(1)
                    if peerCount > 0 {
                        Text("\(peerCount)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.green.opacity(0.14)))
                    }
                    if unread > 0 {
                        Text("\(unread)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(model.uiAccentColor))
                    }
                    Spacer()
                    Text(room.isPublic ? LT("публичная") : (room.code.isEmpty ? LT("без кода") : String(room.code.prefix(9)) + (room.code.count > 9 ? "…" : "")))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary.opacity(0.75))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6.5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isActive ? model.uiAccentColor.opacity(0.14) : Color.white.opacity(0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(isActive ? model.uiAccentColor.opacity(0.42) : Color.white.opacity(0.06), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .dotsInteractiveHover(tint: model.uiAccentColor, cornerRadius: 8)

            if link.rooms.count > 1 {
                DotsIconButton(symbol: "trash", tint: .red, size: 24, iconSize: 11, helpText: LT("Удалить комнату")) {
                    link.removeRoom(room.id)
                }
            }
        }
    }
}

extension PetLinkManager {
    private static let unreadByRoomStorageKey = "petlink-unread-by-room-v1"

    func saveUnreadCounts() {
        let nonZero = unreadByRoom.filter { $0.value > 0 }
        if nonZero.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.unreadByRoomStorageKey)
        } else if let data = try? JSONEncoder().encode(nonZero) {
            UserDefaults.standard.set(data, forKey: Self.unreadByRoomStorageKey)
        }
    }

    func loadUnreadCounts() {
        guard let data = UserDefaults.standard.data(forKey: Self.unreadByRoomStorageKey),
              let saved = try? JSONDecoder().decode([String: Int].self, from: data) else { return }
        let validIds = Set(rooms.map(\.id))
        let filtered = saved.filter { validIds.contains($0.key) && $0.value > 0 }
        unreadByRoom = filtered
        unreadCount = filtered.values.reduce(0, +)
    }
}
