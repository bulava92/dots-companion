import AppKit
import SwiftUI

private struct PetChatHeaderDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}

@MainActor
private final class PetChatMenuActionTarget: NSObject {
    let action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    @objc func invoke() { action() }
}

struct PetChatHeaderView: View {
    let accent: Color
    let onOpenSettings: () -> Void
    let onTogglePin: (Bool) -> Void
    let onRequestClearHistory: () -> Void
    let onClose: () -> Void

    @ObservedObject private var link = PetLinkManager.shared
    @ObservedObject private var loc = AppLocalization.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @State private var hoveredStatus = false
    @State private var hoveredPeerChip: String?

    private func popActionsMenu() {
        let menu = NSMenu()
        var retained: [PetChatMenuActionTarget] = []

        let settingsTarget = PetChatMenuActionTarget { onOpenSettings() }
        retained.append(settingsTarget)
        let settingsItem = NSMenuItem(
            title: LT("Настройки…"),
            action: #selector(PetChatMenuActionTarget.invoke),
            keyEquivalent: ""
        )
        settingsItem.target = settingsTarget
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)

        if !link.messages.isEmpty {
            menu.addItem(.separator())
            let clearTarget = PetChatMenuActionTarget { onRequestClearHistory() }
            retained.append(clearTarget)
            let clearItem = NSMenuItem(
                title: LT("Очистить историю чата"),
                action: #selector(PetChatMenuActionTarget.invoke),
                keyEquivalent: ""
            )
            clearItem.target = clearTarget
            clearItem.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
            menu.addItem(clearItem)
        }

        withExtendedLifetime(retained) {
            let loc = NSEvent.mouseLocation
            menu.popUp(positioning: nil, at: NSPoint(x: loc.x - 10, y: loc.y - 12), in: nil)
        }
    }

    var body: some View {
        let isDark = colorScheme == .dark
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                roomPickerMenu

                Spacer(minLength: 8)

                statusPicker

                HStack(spacing: 5) {
                    WindowPinButton(
                        storageKey: PetChatWindowController.pinKey,
                        accent: accent,
                        styleDark: isDark,
                        size: 26
                    ) { pinned in
                        onTogglePin(pinned)
                    }

                    DotsIconButton(
                        symbol: "ellipsis",
                        size: 26,
                        iconSize: 11.5,
                        styleDark: isDark,
                        helpText: LT("Действия чата")
                    ) {
                        popActionsMenu()
                    }

                    DotsIconButton(
                        symbol: "xmark",
                        size: 26,
                        iconSize: 10.5,
                        styleDark: isDark,
                        helpText: LT("Закрыть")
                    ) {
                        onClose()
                    }
                }
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(PetChatHeaderDragArea())

            peerSubBar
        }
        .background(PetChatHeaderDragArea())
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.5))
                .frame(height: 1)
        }
    }

    @ViewBuilder
    private var roomPickerMenu: some View {
        let otherRoomUnread = link.unreadByRoom
            .filter { $0.key != link.activeRoomId }
            .values.reduce(0, +)
        Menu {
            ForEach(link.rooms) { room in
                let cnt = link.otherPeers(in: room.id).count
                let unr = link.unreadByRoom[room.id] ?? 0
                Button {
                    link.selectRoom(room.id)
                } label: {
                    let badge = (cnt > 0 ? " (\(cnt))" : "") + (unr > 0 ? " · +\(unr)" : "")
                    Label(
                        "\(room.name)\(badge)",
                        systemImage: room.id == link.activeRoomId ? "checkmark" : (room.isPublic ? "globe" : "lock.fill")
                    )
                }
            }
            Divider()
            if !link.hasPublicRoom {
                Button {
                    link.addPublicRoom()
                } label: {
                    Label(LT("Добавить общую комнату"), systemImage: "globe")
                }
            }
            Button {
                onOpenSettings()
            } label: {
                Label(LT("Управление комнатами…"), systemImage: "slider.horizontal.3")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: link.activeRoom?.isPublic == true ? "globe" : "lock.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
                Text(link.activeRoom?.name ?? LT("Мини-чат"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !link.canSendNow {
                    Circle()
                        .fill(link.status.color)
                        .frame(width: 5.5, height: 5.5)
                } else if otherRoomUnread > 0 {
                    Circle()
                        .fill(accent)
                        .frame(width: 5.5, height: 5.5)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .focusEffectDisabled()
        .fixedSize()
        .layoutPriority(2)
        .dotsInteractiveHover(tint: accent, cornerRadius: 8)
        .help(link.status.label)
    }

    private var statusPicker: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(link.myStatus.color)
                .frame(width: 6, height: 6)
            Menu {
                ForEach(PetLinkPresenceStatus.allCases) { st in
                    Button {
                        link.myStatus = st
                    } label: {
                        Label(st.title, systemImage: st.symbol)
                    }
                }
            } label: {
                Text(link.myStatus.shortTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(hoveredStatus ? Color.primary : .secondary)
            }
            .menuStyle(.borderlessButton)
            .focusEffectDisabled()
            .fixedSize()
        }
        .padding(.horizontal, 7)
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(hoveredStatus ? 0.09 : 0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(hoveredStatus ? 0.14 : 0.08), lineWidth: 1)
        )
        .onHover { inside in
            if inside && DotsScrollCoordinator.scrolling { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                hoveredStatus = inside
            }
        }
        .modifier(SafePointingCursorModifier(active: hoveredStatus))
        .help(LT("Твой статус для собеседника"))
    }

    @ViewBuilder
    private var peerSubBar: some View {
        if link.otherPeers.count == 1, let peer = link.otherPeers.first {
            let st = link.peerStatuses[peer.peerId] ?? .free
            let isLAN = link.lanPeerIds.contains(peer.peerId)
            let isTyping = link.typingPeers[peer.peerId] != nil
            HStack(spacing: 6) {
                Circle()
                    .fill(isTyping ? accent : st.color)
                    .frame(width: 6.5, height: 6.5)
                Text(peer.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.88))
                    .lineLimit(1)
                Text("·")
                    .foregroundStyle(.tertiary)
                if isTyping {
                    HStack(spacing: 4) {
                        Image(systemName: "ellipsis.bubble.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(L("печатает…", "typing…"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(accent)
                    .transition(.opacity)
                } else {
                    Text(st.shortTitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
                if isLAN {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.green.opacity(0.85))
                        .help(LT("Напрямую по локальной сети (LAN P2P)"))
                }
                Spacer(minLength: 0)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isTyping)
            .padding(.horizontal, 13)
            .padding(.top, 1)
            .padding(.bottom, 8)
        } else if link.otherPeers.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    let allSelected = link.selectedTargetPeerId == nil
                    let allHovered = hoveredPeerChip == "__all__"
                    Button {
                        link.selectedTargetPeerId = nil
                    } label: {
                        Text(L("Все (\(link.otherPeers.count))", "All (\(link.otherPeers.count))"))
                            .font(.system(size: 11, weight: allSelected ? .semibold : .medium))
                            .foregroundStyle(allSelected ? accent : .secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(allSelected ? accent.opacity(0.14) : Color.primary.opacity(allHovered ? 0.08 : 0.04)))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .onHover { inside in
                        hoveredPeerChip = inside ? "__all__" : (hoveredPeerChip == "__all__" ? nil : hoveredPeerChip)
                    }

                    ForEach(link.otherPeers) { peer in
                        let st = link.peerStatuses[peer.peerId] ?? .free
                        let selected = link.selectedTargetPeerId == peer.peerId
                        let isHovered = hoveredPeerChip == peer.peerId
                        let isLAN = link.lanPeerIds.contains(peer.peerId)
                        let isTyping = link.typingPeers[peer.peerId] != nil
                        let dup = link.hasDuplicateName(peer)
                        Button {
                            link.selectedTargetPeerId = selected ? nil : peer.peerId
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(isTyping ? accent : st.color)
                                    .frame(width: 6, height: 6)
                                Text(dup ? "\(peer.name) · \(peer.platform == "windows" ? "Win" : "Mac")" : peer.name)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.82))
                                if isLAN {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.green)
                                }
                                Text(isTyping ? L("печатает…", "typing…") : st.shortTitle)
                                    .font(.system(size: 10, weight: isTyping ? .medium : .regular))
                                    .foregroundStyle(isTyping ? accent : .secondary)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule()
                                    .fill(selected ? accent.opacity(0.18) : Color.primary.opacity(isHovered ? 0.08 : 0.04))
                            )
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .onHover { inside in
                            hoveredPeerChip = inside ? peer.peerId : (hoveredPeerChip == peer.peerId ? nil : hoveredPeerChip)
                        }
                        .help(selected ? L("Снять личный выбор (писать всем)", "Clear DM filter (message everyone)") : L("Писать лично для \(peer.name)", "Send direct message to \(peer.name)"))
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 4)
            }
            .padding(.bottom, 4)
        }
    }
}
