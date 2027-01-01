import AppKit
import SwiftUI

enum CustomPetShare {
    static let messagePrefix = "DOTS_SKIN_V1:"

    static func encodeJSON(_ pet: CustomPetSpec, pretty: Bool) -> String? {
        let enc = JSONEncoder()
        enc.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        guard let data = try? enc.encode(pet) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func encodeChatPayload(_ pet: CustomPetSpec) -> String? {
        guard let compact = encodeJSON(pet, pretty: false) else { return nil }
        return messagePrefix + compact
    }

    @MainActor
    static func parseSharedPet(from messageText: String) -> CustomPetSpec? {
        let trimmed = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(messagePrefix) else { return nil }
        let jsonPart = String(trimmed.dropFirst(messagePrefix.count))
        if case .success(let spec) = CustomPetStore.shared.parseDraftFromJSONString(jsonPart) {
            return spec
        }
        return nil
    }

    @MainActor
    static func displayPreview(for messageText: String) -> String {
        let trimmed = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(messagePrefix) else { return messageText }
        if let spec = parseSharedPet(from: trimmed) {
            return L("✨ Скин Пикси: «\(spec.name)»", "✨ Pixie Skin: \"\(spec.name)\"")
        }
        if let nameRange = trimmed.range(of: "\"name\":\""),
           let endQuote = trimmed[nameRange.upperBound...].firstIndex(of: "\"") {
            let extracted = String(trimmed[nameRange.upperBound..<endQuote])
            if !extracted.isEmpty {
                return L("✨ Скин Пикси: «\(extracted)»", "✨ Pixie Skin: \"\(extracted)\"")
            }
        }
        return LT("✨ Скин Пикси")
    }

    @discardableResult
    static func copyPetJSON(_ pet: CustomPetSpec) -> Bool {
        guard let json = encodeJSON(pet, pretty: true) else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(json, forType: .string)
        return true
    }

    @MainActor
    static func connectedRooms(in link: PetLinkManager? = nil) -> [PetLinkRoom] {
        let mgr = link ?? .shared
        let joined = mgr.rooms.filter { mgr.joinedRoomIds.contains($0.id) }
        if !joined.isEmpty { return joined }
        if mgr.isConnected, let active = mgr.activeRoom { return [active] }
        return []
    }

    @MainActor
    @discardableResult
    static func shareToRoom(_ pet: CustomPetSpec, roomId: String, link: PetLinkManager? = nil) -> Bool {
        guard let payload = encodeChatPayload(pet) else { return false }
        let mgr = link ?? .shared
        let prevRoomId = mgr.activeRoomId
        if prevRoomId != roomId {
            mgr.selectRoom(roomId)
        }
        // Empty overridePeerId broadcasts to the whole room instead of a stale DM peer
        mgr.sendChat(text: payload, toPeerId: "")
        if prevRoomId != roomId, !prevRoomId.isEmpty {
            mgr.selectRoom(prevRoomId)
        }
        return true
    }
}

@MainActor
final class CustomPetThumbCache {
    static let shared = CustomPetThumbCache()

    private var images: [String: NSImage] = [:]
    private var order: [String] = []
    private let maxEntries = 48

    func cached(for pet: CustomPetSpec) -> NSImage? {
        images[pet.signature]
    }

    func renderIfNeeded(for pet: CustomPetSpec, side: Int = 144) -> NSImage? {
        let sig = pet.signature
        if let hit = images[sig] { return hit }
        let pose = Bot3DPose(
            mood: .neutral(blink: 0, lookX: 0.12, lookY: -0.04, sly: 0.3),
            skin: .obsidian,
            eyeColor: .ice,
            yaw: 16,
            pitch: -5
        )
        guard let cg = Bot3DSnapshot.render(pose: pose, side: side, customPet: pet) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: side, height: side))
        images[sig] = img
        order.append(sig)
        if order.count > maxEntries {
            let old = order.removeFirst()
            images.removeValue(forKey: old)
        }
        return img
    }
}

struct CustomPetThumbnailView: View {
    let pet: CustomPetSpec
    var size: CGFloat = 38

    @State private var thumb: NSImage? = nil

    var body: some View {
        let eyeTint = Color(hexString: pet.visor.eyeColor)
        let img = thumb ?? CustomPetThumbCache.shared.cached(for: pet)

        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(
                    RadialGradient(
                        colors: [eyeTint.opacity(0.24), Color.black.opacity(0.26)],
                        center: .center,
                        startRadius: 2,
                        endRadius: size * 0.62
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .strokeBorder(eyeTint.opacity(0.32), lineWidth: 1)
                )

            if let img {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size * 1.26, height: size * 1.26)
                    .offset(y: size * 0.03)
            } else {
                Circle()
                    .fill(Color(hexString: pet.body.color))
                    .overlay(Circle().strokeBorder(Color(hexString: pet.body.trimColor), lineWidth: 1.5))
                    .frame(width: size * 0.56, height: size * 0.56)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
        .onAppear { loadThumb() }
        .onChange(of: pet.signature) { _, _ in loadThumb() }
    }

    private func loadThumb() {
        if let hit = CustomPetThumbCache.shared.cached(for: pet) {
            thumb = hit
            return
        }
        let target = pet
        DispatchQueue.main.async {
            thumb = CustomPetThumbCache.shared.renderIfNeeded(for: target)
        }
    }
}

@MainActor
private final class ShareMenuItemHandler: NSObject {
    let action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    @objc func invoke() { action() }
}

struct CustomPetShareButton: View {
    let pet: CustomPetSpec

    @ObservedObject private var link = PetLinkManager.shared
    @State private var justShared = false

    private func flashShared() {
        justShared = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            justShared = false
        }
    }

    private func popShareMenu(rooms: [PetLinkRoom]) {
        let menu = NSMenu()
        var retained: [ShareMenuItemHandler] = []
        for room in rooms {
            let handler = ShareMenuItemHandler {
                if CustomPetShare.shareToRoom(pet, roomId: room.id, link: link) {
                    flashShared()
                }
            }
            retained.append(handler)
            let item = NSMenuItem(
                title: L("Отправить в «\(room.name)»", "Send to \"\(room.name)\""),
                action: #selector(ShareMenuItemHandler.invoke),
                keyEquivalent: ""
            )
            item.target = handler
            item.image = NSImage(systemSymbolName: "paperplane.fill", accessibilityDescription: nil)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let copyHandler = ShareMenuItemHandler {
            if CustomPetShare.copyPetJSON(pet) {
                flashShared()
            }
        }
        retained.append(copyHandler)
        let copyItem = NSMenuItem(
            title: LT("Скопировать JSON скина"),
            action: #selector(ShareMenuItemHandler.invoke),
            keyEquivalent: ""
        )
        copyItem.target = copyHandler
        copyItem.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        menu.addItem(copyItem)

        withExtendedLifetime(retained) {
            let loc = NSEvent.mouseLocation
            menu.popUp(positioning: nil, at: NSPoint(x: loc.x - 10, y: loc.y - 12), in: nil)
        }
    }

    var body: some View {
        let rooms = CustomPetShare.connectedRooms(in: link)
        DotsIconButton(
            symbol: justShared ? "checkmark" : "square.and.arrow.up",
            tint: justShared ? .green : nil,
            size: 22,
            iconSize: 10.5,
            helpText: rooms.isEmpty
                ? LT("Скопировать скин (JSON) для отправки")
                : LT("Поделиться в комнате или скопировать скин")
        ) {
            if !rooms.isEmpty {
                popShareMenu(rooms: rooms)
            } else if CustomPetShare.copyPetJSON(pet) {
                flashShared()
            }
        }
    }
}

struct SharedPetChatCardView: View {
    let pet: CustomPetSpec
    let accent: Color
    var isOut: Bool = false

    @State private var justApplied = false
    @State private var copied = false

    var body: some View {
        let petTint = Color(hexString: pet.visor.eyeColor)
        HStack(spacing: 10) {
            CustomPetThumbnailView(pet: pet, size: 46)

            VStack(alignment: .leading, spacing: isOut ? 2 : 5) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(pet.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Text(LT("Скин Пикси"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                if !isOut {
                    HStack(spacing: 6) {
                        Button {
                            CustomPetStore.shared.save(pet, activate: true)
                            justApplied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { justApplied = false }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: justApplied ? "checkmark" : "sparkles")
                                    .font(.system(size: 9.5, weight: .bold))
                                Text(LT("Применить"))
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(petTint.opacity(0.22))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(petTint.opacity(0.65), lineWidth: 1)
                            )
                            .foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .dotsPointerHover()

                        Button {
                            if CustomPetShare.copyPetJSON(pet) {
                                copied = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
                            }
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(copied ? .green : .secondary)
                                .frame(width: 22, height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color.primary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .dotsPointerHover()
                        .help(LT("Скопировать JSON скина"))
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
