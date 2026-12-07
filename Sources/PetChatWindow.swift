import AppKit
import SwiftUI

// MARK: - Standalone Pet Chat Window

private enum PetChatMode: String, CaseIterable, Identifiable {
    case chat
    case reactions
    case card

    var id: String { rawValue }
    var title: String {
        switch self {
        case .chat: return LT("Чат")
        case .reactions: return LT("Реакции")
        case .card: return LT("Карточка")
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

    var isOpenOnScreen: Bool {
        guard let w = window else { return false }
        guard w.isVisible, !w.isMiniaturized, w.isOnActiveSpace, w.occlusionState.contains(.visible) else {
            return false
        }
        return (NSApp.isActive && w.isKeyWindow) || w.level == .floating
    }

    static let pinKey = "window-pin-pet-chat"

    func setPinned(_ pinned: Bool) {
        window?.level = pinned ? .floating : .normal
        syncChatVisibility()
    }

    private func syncChatVisibility() {
        PetLinkManager.shared.isChatWindowActive = isOpenOnScreen
    }

    func show() {
        if window == nil {
            let root = PetChatWindowView(onOpenSettings: onOpenSettings, onTogglePin: { [weak self] pinned in
                self?.setPinned(pinned)
            })
            let hosting = NSHostingController(rootView: root)
            hosting.sizingOptions = []
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: 580),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = LT("Мини-чат питомцев")
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isMovableByWindowBackground = true
            win.isReleasedWhenClosed = false
            win.minSize = NSSize(width: 370, height: 490)
            win.level = UserDefaults.standard.bool(forKey: Self.pinKey) ? .floating : .normal
            win.contentViewController = hosting
            win.center()
            win.delegate = self
            window = win
        }
        PetLinkManager.shared.isChatWindowVisible = true
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true {
            window?.deminiaturize(nil)
        }
        window?.makeKeyAndOrderFront(nil)
        syncChatVisibility()
    }

    func hide() {
        window?.orderOut(nil)
        PetLinkManager.shared.isChatWindowVisible = false
        PetLinkManager.shared.isChatWindowActive = false
    }

    func windowWillClose(_ notification: Notification) {
        PetLinkManager.shared.isChatWindowVisible = false
        PetLinkManager.shared.isChatWindowActive = false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        syncChatVisibility()
    }

    func windowDidResignKey(_ notification: Notification) {
        syncChatVisibility()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        syncChatVisibility()
    }

    func windowWillMiniaturize(_ notification: Notification) {
        PetLinkManager.shared.isChatWindowVisible = false
        PetLinkManager.shared.isChatWindowActive = false
    }

    func windowDidMiniaturize(_ notification: Notification) {
        PetLinkManager.shared.isChatWindowVisible = false
        PetLinkManager.shared.isChatWindowActive = false
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        PetLinkManager.shared.isChatWindowVisible = true
        syncChatVisibility()
    }
}

struct SafePointingCursorModifier: ViewModifier {
    let active: Bool
    @State private var pushed = false

    func body(content: Content) -> some View {
        content
            .onChange(of: active) { _, on in
                if on && !pushed {
                    NSCursor.pointingHand.push()
                    pushed = true
                } else if !on && pushed {
                    NSCursor.pop()
                    pushed = false
                }
            }
            .onDisappear {
                if pushed {
                    NSCursor.pop()
                    pushed = false
                }
            }
    }
}

struct PetChatWindowView: View {
    let onOpenSettings: () -> Void
    var onTogglePin: (Bool) -> Void = { _ in }
    @ObservedObject private var link = PetLinkManager.shared
    @ObservedObject private var loc = AppLocalization.shared

    @State private var mode: PetChatMode = .chat
    @State private var reactionCaption = ""
    @State private var cardTitle = ""
    @State private var cardText = ""
    @State private var cardStyle: CardStyle = .note
    @State private var cardSpeak = false
    @State private var confirmClearHistory = false
    @State private var hoveredStatus = false
    @State private var hoveredPeerChip: String?
    @State private var hoveredMode: PetChatMode?
    @State private var hoveredQuickReaction: String?
    @State private var hoveredGridReaction: String?
    @State private var hoveredCardStyle: CardStyle?
    @State private var hoveredSendCard = false
    @State private var pasteMonitor: Any?
    @State private var pasteToast: String?
    @State private var pasteToastTask: Task<Void, Never>?
    @State private var replyingTo: PetLinkReplyRef?
    @State private var hoveredMessageId: String?
    @State private var reactionPickerMessageId: String?
    @State private var highlightedMessageId: String?
    @State private var highlightTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let bottomAnchorId = "pet-chat-bottom-anchor"

    private var accent: Color { BotEyeColor.selected().swiftUIColor }
    private var skin: BotSkin { BotSkin.selected() }
    private var eyeColor: BotEyeColor { BotEyeColor.selected() }

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static var styleOptions: [(style: CardStyle, title: String, color: Color)] {
        [
            (.note, LT("Заметка"), Color(red: 0.78, green: 0.66, blue: 1.0)),
            (.praise, LT("Похвала"), Color(red: 0.40, green: 0.95, blue: 0.76)),
            (.reminder, LT("Напомнить"), Color(red: 0.56, green: 0.80, blue: 1.0)),
            (.important, LT("Важно"), Color(red: 1.0, green: 0.68, blue: 0.32)),
        ]
    }

    private func styleColor(_ s: CardStyle) -> Color {
        Self.styleOptions.first(where: { $0.style == s })?.color ?? accent
    }

    var body: some View {
        Group {
            if link.isChatWindowVisible {
                ZStack {
                    LinearGradient(
                        colors: [
                            Color(red: 0.085, green: 0.082, blue: 0.092),
                            Color(red: 0.068, green: 0.066, blue: 0.075),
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

                        if !link.enabled || !link.canSendNow {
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
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .onAppear { installPasteMonitor() }
                .onDisappear { removePasteMonitor() }
            } else {
                Color.clear
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.controlAccent, accent)
        .tint(accent)
        .preferredColorScheme(.dark)
        .confirmationDialog(
            LT("Очистить историю чата?"),
            isPresented: $confirmClearHistory,
            titleVisibility: .visible
        ) {
            Button(LT("Очистить"), role: .destructive) {
                link.clearHistory()
            }
            Button(LT("Отмена"), role: .cancel) {}
        } message: {
            Text(LT("Все сообщения в этом окне будут удалены."))
        }
    }

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Spacer().frame(width: 58)

                HStack(spacing: 6) {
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
                        HStack(spacing: 4) {
                            Image(systemName: link.activeRoom?.isPublic == true ? "globe" : "lock.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.62))
                            Text(link.activeRoom?.name ?? LT("Мини-чат"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                            if otherRoomUnread > 0 {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 5.5, height: 5.5)
                            }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    if link.canSendNow && !link.otherPeers.isEmpty {
                        Text("\(link.otherPeers.count)" + (!link.lanPeerIds.isEmpty ? " LAN" : ""))
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(accent.opacity(0.92))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(accent.opacity(0.14)))
                            .fixedSize(horizontal: true, vertical: false)
                    } else if !link.canSendNow {
                        Circle()
                            .fill(link.status.color)
                            .frame(width: 5.5, height: 5.5)
                    }
                }
                .layoutPriority(2)
                .help(link.status.label)

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Circle()
                        .fill(link.myStatus.color)
                        .frame(width: 5.5, height: 5.5)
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
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(hoveredStatus ? Color.white : Color.white.opacity(0.80))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                .padding(.horizontal, 6.5)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(hoveredStatus ? 0.12 : 0.055))
                )
                .onHover { inside in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                        hoveredStatus = inside
                    }
                    if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                }
                .onDisappear {
                    if hoveredStatus { hoveredStatus = false; NSCursor.pop() }
                }
                .help(LT("Твой статус для собеседника"))

                HStack(spacing: 2) {
                    if !link.messages.isEmpty {
                        WindowHeaderIconButton(
                            systemName: "trash",
                            tint: Color(red: 1.0, green: 0.46, blue: 0.46),
                            styleDark: true,
                            helpText: LT("Очистить историю чата")
                        ) {
                            confirmClearHistory = true
                        }
                    }

                    WindowPinButton(
                        storageKey: PetChatWindowController.pinKey,
                        accent: accent,
                        styleDark: true,
                        onToggle: onTogglePin
                    )

                    WindowHeaderIconButton(
                        systemName: "gearshape",
                        tint: accent,
                        styleDark: true,
                        helpText: LT("Настройки комнаты, имени и сервера"),
                        action: onOpenSettings
                    )
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)

            if !link.otherPeers.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if link.otherPeers.count > 1 {
                            let allSelected = link.selectedTargetPeerId == nil
                            let allHovered = hoveredPeerChip == "__all__"
                            Button {
                                link.selectedTargetPeerId = nil
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "person.2.fill")
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text(LT("Все"))
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundStyle(allSelected || allHovered ? accent : .white.opacity(0.74))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(allSelected ? accent.opacity(allHovered ? 0.28 : 0.18) : Color.white.opacity(allHovered ? 0.12 : 0.06)))
                                .overlay(Capsule().strokeBorder(allSelected || allHovered ? accent.opacity(allHovered ? 0.80 : 0.55) : Color.white.opacity(0.10), lineWidth: 1))
                                .scaleEffect(allHovered && !reduceMotion ? 1.04 : 1.0)
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .onHover { inside in
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                                    hoveredPeerChip = inside ? "__all__" : (hoveredPeerChip == "__all__" ? nil : hoveredPeerChip)
                                }
                                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                            }
                            .help(LT("Отправлять всем участникам комнаты"))
                        }
                        ForEach(link.otherPeers) { peer in
                            let st = link.peerStatuses[peer.peerId] ?? .free
                            let selected = link.selectedTargetPeerId == peer.peerId
                            let isHovered = hoveredPeerChip == peer.peerId
                            let isLAN = link.lanPeerIds.contains(peer.peerId)
                            let dup = link.hasDuplicateName(peer)
                            Button {
                                link.selectedTargetPeerId = selected ? nil : peer.peerId
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(st.color)
                                        .frame(width: 6, height: 6)
                                        .shadow(color: st.color.opacity(0.7), radius: 3)
                                    Text(dup ? "\(peer.name) · \(peer.platform == "windows" ? "Win" : "Mac")" : peer.name)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(selected || isHovered ? .white : .white.opacity(0.90))
                                    if isLAN {
                                        Image(systemName: "bolt.fill")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(.green)
                                    }
                                    Text(st.shortTitle)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(st.color.opacity(0.9))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(selected ? accent.opacity(isHovered ? 0.30 : 0.22) : st.color.opacity(isHovered ? 0.20 : 0.11))
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(selected || isHovered ? accent.opacity(isHovered ? 0.85 : 0.78) : st.color.opacity(0.28), lineWidth: selected ? 1.3 : 1)
                                )
                                .scaleEffect(isHovered && !reduceMotion ? 1.04 : 1.0)
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .onHover { inside in
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                                    hoveredPeerChip = inside ? peer.peerId : (hoveredPeerChip == peer.peerId ? nil : hoveredPeerChip)
                                }
                                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                            }
                            .help(selected ? L("Снять личный выбор (писать всем)", "Clear DM filter (message everyone)") : L("Писать лично для \(peer.name)", "Send direct message to \(peer.name)") + (isLAN ? L(" (напрямую по LAN P2P)", " (direct LAN P2P)") : ""))
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.top, 2)
                .padding(.bottom, 8)
            }
        }
        .background(Color.white.opacity(0.02))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 1)
        }
    }

    private var modeBar: some View {
        HStack(spacing: 3) {
            ForEach(PetChatMode.allCases) { item in
                let active = mode == item
                let hovered = hoveredMode == item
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
                    .foregroundStyle(active ? accent : (hovered ? .white.opacity(0.92) : .white.opacity(0.62)))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(
                        Capsule()
                            .fill(active ? accent.opacity(hovered ? 0.24 : 0.18) : (hovered ? Color.white.opacity(0.08) : Color.clear))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(active ? accent.opacity(hovered ? 0.72 : 0.42) : (hovered ? Color.white.opacity(0.16) : Color.clear), lineWidth: 1)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onHover { inside in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        hoveredMode = inside ? item : (hoveredMode == item ? nil : hoveredMode)
                    }
                    if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                }
            }
        }
        .padding(3)
        .frame(maxWidth: .infinity)
        .background(Capsule().fill(Color.white.opacity(0.05)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var connectionBanner: some View {
        HStack(spacing: 9) {
            Image(systemName: link.enabled ? "wifi.exclamationmark" : "bolt.slash")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            Text(link.enabled ? LT("Нет подключения к комнате") : LT("Связь питомцев выключена"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
            Spacer()
            if link.enabled {
                PillButton(title: LT("Подключить"), compact: true) { link.connect() }
            }
            PillButton(title: LT("Настройки"), compact: true, action: onOpenSettings)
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
                    LazyVStack(alignment: .leading, spacing: 9) {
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
                                Text(LT("Чат пока пуст"))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text(LT("Напиши сообщение или нажми быструю реакцию ниже — второй питомец сразу оживёт на экране"))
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
                                    VStack(alignment: isOut ? .trailing : .leading, spacing: 3) {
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
                                            } else if msg.kind == "image" {
                                                Image(systemName: "photo.fill")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .foregroundStyle(accent)
                                            } else if msg.kind == "file" {
                                                Image(systemName: (msg.fileName?.hasSuffix(".zip") == true) ? "doc.zipper" : "doc.fill")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .foregroundStyle(accent)
                                            } else if msg.kind == "game" {
                                                Image(systemName: "gamecontroller.fill").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(accent)
                                            }
                                            Text(isOut ? LT("Ты") : msg.senderName)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(isOut ? accent : .white.opacity(0.72))
                                            if let toName = msg.toName, !toName.isEmpty {
                                                Text(isOut ? "\(LT("лично")) → \(toName)" : LT("лично"))
                                                    .font(.system(size: 9, weight: .semibold))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Capsule().fill(accent.opacity(0.20)))
                                                    .foregroundStyle(accent)
                                            }
                                            if msg.kind != "chat" && msg.kind != "image" && msg.kind != "file" {
                                                Text(msg.kind == "game" ? LT("игра") : (msg.kind == "reaction" ? LT("реакция") : LT("карточка")))
                                                    .font(.system(size: 9, weight: .semibold))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Capsule().fill(Color.white.opacity(0.09)))
                                                    .foregroundStyle(.white.opacity(0.65))
                                            }
                                            if msg.transport == "lan" {
                                                Text("LAN")
                                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                                    .padding(.horizontal, 4)
                                                    .padding(.vertical, 1)
                                                    .background(Capsule().fill(Color.green.opacity(0.18)))
                                                    .foregroundStyle(.green)
                                            }
                                            Text(Self.timeFmt.string(from: Date(timeIntervalSince1970: msg.at)))
                                                .font(.system(size: 9.5, design: .monospaced))
                                                .foregroundStyle(.white.opacity(0.38))
                                            if hoveredMessageId == msg.id || reactionPickerMessageId == msg.id {
                                                PetChatReactionTriggerButton(messageId: msg.id, currentReactions: msg.reactions, myPeerId: link.peerId, accent: accent, activePickerMessageId: $reactionPickerMessageId) { emoji in
                                                    link.toggleMessageReaction(messageId: msg.id, emoji: emoji)
                                                }
                                                Button {
                                                    startReply(to: msg)
                                                } label: {
                                                    Image(systemName: "arrowshape.turn.up.left.fill")
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                        .foregroundStyle(accent.opacity(0.9))
                                                }
                                                .buttonStyle(.plain)
                                                .focusEffectDisabled()
                                                .help(LT("Ответить"))
                                            }
                                        }

                                        if let rText = msg.replyToText, !rText.isEmpty {
                                            Button {
                                                if let rId = msg.replyToId, !rId.isEmpty {
                                                    jumpToMessage(rId, proxy: proxy)
                                                }
                                            } label: {
                                                HStack(spacing: 6) {
                                                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                                        .fill(accent)
                                                        .frame(width: 2.5)
                                                    VStack(alignment: .leading, spacing: 1.5) {
                                                        if let rSender = msg.replyToSender, !rSender.isEmpty {
                                                            Text(rSender)
                                                                .font(.system(size: 10, weight: .semibold))
                                                                .foregroundStyle(accent)
                                                                .lineLimit(1)
                                                        }
                                                        Text(rText)
                                                            .font(.system(size: 11))
                                                            .foregroundStyle(.white.opacity(0.72))
                                                            .lineLimit(2)
                                                            .multilineTextAlignment(.leading)
                                                    }
                                                }
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 4.5)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                        .fill(Color.black.opacity(0.24))
                                                )
                                            }
                                            .buttonStyle(.plain)
                                            .focusEffectDisabled()
                                        }

                                        if let title = msg.title, !title.isEmpty {
                                            Text(title)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(.white)
                                        }
                                        if let b64 = msg.imageBase64,
                                           let data = Data(base64Encoded: b64),
                                           let nsImg = NSImage(data: data) {
                                            ZStack(alignment: .bottomTrailing) {
                                                Image(nsImage: nsImg)
                                                    .resizable()
                                                    .aspectRatio(contentMode: .fit)
                                                    .frame(maxWidth: 220, maxHeight: 170)
                                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                                                    )
                                                if let path = msg.savedFilePath, FileManager.default.fileExists(atPath: path) {
                                                    Button {
                                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                                    } label: {
                                                        Image(systemName: "folder.fill")
                                                            .font(.system(size: 11, weight: .semibold))
                                                            .foregroundStyle(.white)
                                                            .padding(6)
                                                            .background(Circle().fill(Color.black.opacity(0.68)))
                                                            .overlay(Circle().strokeBorder(accent.opacity(0.75), lineWidth: 1))
                                                    }
                                                    .buttonStyle(.plain)
                                                    .focusEffectDisabled()
                                                    .padding(6)
                                                    .help(LT("Показать в Finder"))
                                                }
                                            }
                                        }
                                        if msg.kind == "game", let gs = msg.gameState {
                                            PetChatGameCardView(msg: msg, state: gs, accent: accent)
                                        } else if msg.kind == "file" {
                                            HStack(spacing: 8) {
                                                Image(systemName: (msg.fileName?.hasSuffix(".zip") == true) ? "doc.zipper" : "doc.fill")
                                                    .font(.system(size: 18, weight: .semibold))
                                                    .foregroundStyle(accent)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(msg.fileName ?? msg.text)
                                                        .font(.system(size: 12, weight: .semibold))
                                                        .foregroundStyle(.white)
                                                        .lineLimit(1)
                                                    if let sz = msg.fileSize {
                                                        Text(PetLinkManager.formatByteCount(sz))
                                                            .font(.system(size: 10, design: .monospaced))
                                                            .foregroundStyle(.white.opacity(0.55))
                                                    }
                                                }
                                                if let path = msg.savedFilePath, FileManager.default.fileExists(atPath: path) {
                                                    Button {
                                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                                    } label: {
                                                        Image(systemName: "folder.fill")
                                                            .font(.system(size: 11, weight: .semibold))
                                                            .foregroundStyle(accent)
                                                            .padding(5)
                                                            .background(Circle().fill(accent.opacity(0.16)))
                                                    }
                                                    .buttonStyle(.plain)
                                                    .focusEffectDisabled()
                                                    .help(LT("Показать в Finder"))
                                                }
                                            }
                                        } else if msg.kind != "image" || (msg.text != "Картинка" && msg.text != "Image" && !msg.text.isEmpty) {
                                            Text(msg.text)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(.white.opacity(0.94))
                                                .textSelection(.enabled)
                                        }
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
                                            highlightedMessageId == msg.id
                                                ? accent.opacity(0.95)
                                                : (isOut ? accent.opacity(0.35) : Color.white.opacity(0.08)),
                                            lineWidth: highlightedMessageId == msg.id ? 1.8 : 1
                                        )
                                    )
                                    .shadow(color: highlightedMessageId == msg.id ? accent.opacity(0.42) : .clear, radius: 10)
                                    .onTapGesture(count: 2) {
                                        startReply(to: msg)
                                    }
                                    .onHover { inside in
                                        hoveredMessageId = inside ? msg.id : (hoveredMessageId == msg.id ? nil : hoveredMessageId)
                                    }
                                    if let rx = msg.reactions, !rx.isEmpty {
                                        PetChatReactionPillsView(reactions: rx, myPeerId: link.peerId, accent: accent, isOut: isOut) { emoji in
                                            link.toggleMessageReaction(messageId: msg.id, emoji: emoji)
                                        }
                                    }
                                    }
                                    if !isOut { Spacer(minLength: 42) }
                                }
                                .contextMenu {
                                    Menu {
                                        ForEach(PetLinkManager.quickMessageReactionEmojis, id: \.self) { emoji in
                                            Button(emoji) { link.toggleMessageReaction(messageId: msg.id, emoji: emoji) }
                                        }
                                    } label: {
                                        Label(LT("Реакция"), systemImage: "face.smiling")
                                    }
                                    Button {
                                        startReply(to: msg)
                                    } label: {
                                        Label(LT("Ответить"), systemImage: "arrowshape.turn.up.left")
                                    }
                                    Divider()
                                    if let b64 = msg.imageBase64,
                                       let data = Data(base64Encoded: b64),
                                       let nsImg = NSImage(data: data) {
                                        Button {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.writeObjects([nsImg])
                                        } label: {
                                            Label(LT("Копировать картинку"), systemImage: "photo.on.rectangle")
                                        }
                                        Button {
                                            PetShelfStore.shared.addImage(nsImg, title: L("Из чата от \(msg.senderName)", "From chat by \(msg.senderName)"), runOCR: false)
                                        } label: {
                                            Label(LT("Сохранить в кармашек"), systemImage: "tray.and.arrow.down")
                                        }
                                    }
                                    Button {
                                        let copied = [msg.title, msg.text]
                                            .compactMap { $0 }
                                            .filter { !$0.isEmpty }
                                            .joined(separator: "\n")
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(copied, forType: .string)
                                    } label: {
                                        Label(LT("Копировать текст"), systemImage: "doc.on.doc")
                                    }
                                    Button(role: .destructive) {
                                        link.deleteMessage(id: msg.id)
                                    } label: {
                                        Label(LT("Удалить сообщение"), systemImage: "trash")
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        confirmClearHistory = true
                                    } label: {
                                        Label(LT("Очистить всю историю…"), systemImage: "trash.slash")
                                    }
                                }
                                .id(msg.id)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id(Self.bottomAnchorId)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                }
                .defaultScrollAnchor(.bottom)
                .onAppear {
                    scrollToBottom(proxy, animated: false)
                }
                .onChange(of: link.isChatWindowVisible) { _, visible in
                    if visible {
                        scrollToBottom(proxy, animated: false)
                    }
                }
                .onChange(of: link.messages.last?.id) { _, _ in
                    scrollToBottom(proxy, animated: true)
                }
                .onChange(of: link.activeRoomId) { _, _ in
                    replyingTo = nil
                }
            }

            if !link.activeTransfers.isEmpty {
                VStack(spacing: 5) {
                    ForEach(link.activeTransfers) { tr in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Image(systemName: tr.direction == "out" ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(accent)
                                Text(tr.fileName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(Int(tr.progress * 100))% · \(PetLinkManager.formatByteCount(Int(min(Int64(Int.max), tr.transferredBytes)))) / \(PetLinkManager.formatByteCount(Int(min(Int64(Int.max), tr.totalBytes))))")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.62))
                            }
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.10))
                                    Capsule().fill(accent).frame(width: max(4, g.size.width * tr.progress))
                                }
                            }
                            .frame(height: 4)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.06)))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
            }

            if !link.typingPeers.isEmpty {
                let names = Array(link.typingPeers.values).sorted().joined(separator: ", ")
                HStack(spacing: 6) {
                    Image(systemName: "ellipsis.bubble.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(accent)
                    Text(L("\(names) печатает…", "\(names) is typing…"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
            }

            // Quick reactions dock
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(PetLinkManager.reactions.prefix(6), id: \.effect) { item in
                        let hovered = hoveredQuickReaction == item.effect && link.canSendNow
                        Button {
                            link.sendReaction(effect: item.effect, caption: nil)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(hovered ? .white : accent)
                                Text(item.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(hovered ? .white : .white.opacity(0.86))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .background {
                                Capsule()
                                    .fill(Color.white.opacity(hovered ? 0.13 : 0.06))
                                    .overlay(Capsule().fill(accent.opacity(hovered ? 0.18 : 0)))
                            }
                            .overlay(Capsule().strokeBorder(hovered ? accent.opacity(0.75) : Color.white.opacity(0.09), lineWidth: 1))
                            .shadow(color: accent.opacity(hovered ? 0.40 : 0), radius: 4)
                            .scaleEffect(hovered && !reduceMotion ? 1.04 : 1.0)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .disabled(!link.canSendNow)
                        .opacity(link.canSendNow ? 1 : 0.45)
                        .onHover { inside in
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                                hoveredQuickReaction = inside ? item.effect : (hoveredQuickReaction == item.effect ? nil : hoveredQuickReaction)
                            }
                        }
                        .modifier(SafePointingCursorModifier(active: hovered))
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.top, 7)
            .padding(.bottom, 6)

            if let toast = pasteToast {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(accent)
                    Text(toast)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
            }

            if let reply = replyingTo {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(accent).frame(width: 2.5, height: 28)
                    Image(systemName: "arrowshape.turn.up.left.fill").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(reply.senderName).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(accent).lineLimit(1)
                        Text(reply.text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 4)
                    Button { replyingTo = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.55))
                            .padding(5).background(Circle().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain).focusEffectDisabled().help(L("Отменить ответ", "Cancel reply"))
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(accent.opacity(0.28), lineWidth: 1)))
                .padding(.horizontal, 14).padding(.bottom, 5)
            }

            // Isolated capsule composer so typing doesn't re-render messages or header
            PetChatComposerView(
                accent: accent,
                isConnected: link.canSendNow,
                targetName: link.selectedTargetPeer?.name,
                hasMultiplePeers: link.otherPeers.count > 1,
                onTypingChanged: { link.notifyTyping($0) },
                onSend: { text in
                    let activeReply = replyingTo
                    replyingTo = nil
                    link.notifyTyping(false)
                    link.sendChat(text: text, replyTo: activeReply)
                }
            )
        }
    }

    private func startReply(to msg: PetLinkMessage) {
        let preview: String = {
            if msg.kind == "file", let f = msg.fileName, !f.isEmpty { return "📄 \(f)" }
            if msg.kind == "image" {
                let cap = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return (cap.isEmpty || cap == "Картинка" || cap == "Image") ? "🖼 \(LT("Картинка"))" : "🖼 \(cap)"
            }
            let combined = [msg.title, msg.text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ": ")
            return String(combined.replacingOccurrences(of: "\n", with: " ").prefix(140))
        }()
        guard !preview.isEmpty else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
            replyingTo = PetLinkReplyRef(id: msg.id, senderName: msg.senderName, text: preview)
        }
    }

    private func jumpToMessage(_ id: String, proxy: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.25)) {
            proxy.scrollTo(id, anchor: .center)
        }
        highlightTask?.cancel()
        withAnimation(.easeOut(duration: 0.15)) {
            highlightedMessageId = id
        }
        highlightTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) {
                if highlightedMessageId == id { highlightedMessageId = nil }
            }
        }
    }

    private var reactionsBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(LT("Подпись к реакции"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                    TextField(LT("Необязательно — всплывёт над питомцем"), text: $reactionCaption)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(PetLinkManager.reactions, id: \.effect) { item in
                        let hovered = hoveredGridReaction == item.effect && link.canSendNow
                        Button {
                            link.sendReaction(effect: item.effect, caption: reactionCaption)
                            reactionCaption = ""
                        } label: {
                            VStack(spacing: 7) {
                                ZStack {
                                    Circle()
                                        .fill(accent.opacity(hovered ? 0.28 : 0.15))
                                        .frame(width: 36, height: 36)
                                    Image(systemName: item.symbol)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(hovered ? .white : accent)
                                }
                                Text(item.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(hovered ? .white : .white.opacity(0.9))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background {
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(Color.white.opacity(hovered ? 0.10 : 0.05))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .fill(accent.opacity(hovered ? 0.14 : 0))
                                    )
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(hovered ? accent.opacity(0.75) : Color.white.opacity(0.08), lineWidth: 1)
                            )
                            .shadow(color: accent.opacity(hovered ? 0.35 : 0), radius: 6)
                            .scaleEffect(hovered && !reduceMotion ? 1.03 : 1.0)
                            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .disabled(!link.canSendNow)
                        .opacity(link.canSendNow ? 1 : 0.45)
                        .onHover { inside in
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                                hoveredGridReaction = inside ? item.effect : (hoveredGridReaction == item.effect ? nil : hoveredGridReaction)
                            }
                        }
                        .modifier(SafePointingCursorModifier(active: hovered))
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 14)
        }
    }

    private var cardBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Style pills — compact natural width so all 4 fit inside 370pt without resizing window
                HStack(spacing: 5) {
                    ForEach(Self.styleOptions, id: \.style) { opt in
                        let selected = cardStyle == opt.style
                        let hovered = hoveredCardStyle == opt.style
                        Button {
                            withAnimation(.easeOut(duration: 0.14)) { cardStyle = opt.style }
                        } label: {
                            HStack(spacing: 4.5) {
                                Circle().fill(opt.color).frame(width: 6, height: 6)
                                Text(opt.title)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected || hovered ? .white : .white.opacity(0.66))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 5.5)
                            .background(
                                Capsule()
                                    .fill(selected ? opt.color.opacity(hovered ? 0.26 : 0.18) : (hovered ? opt.color.opacity(0.12) : Color.white.opacity(0.045)))
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(selected ? opt.color.opacity(hovered ? 0.85 : 0.55) : (hovered ? opt.color.opacity(0.60) : Color.white.opacity(0.08)), lineWidth: 1)
                            )
                            .shadow(color: opt.color.opacity(hovered ? 0.38 : 0), radius: 4)
                            .scaleEffect(hovered && !reduceMotion ? 1.04 : 1.0)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .onHover { inside in
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                                hoveredCardStyle = inside ? opt.style : (hoveredCardStyle == opt.style ? nil : hoveredCardStyle)
                            }
                            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                        }
                    }
                    Spacer(minLength: 0)
                }

                // Unified card composer (serves as its own live preview)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(styleColor(cardStyle))
                            .frame(width: 7, height: 7)
                        Text(link.effectiveDisplayName.uppercased())
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(styleColor(cardStyle))
                            .lineLimit(1)
                        Spacer()
                        if cardText.count > 3500 {
                            Text("\(cardText.count)/4000")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(cardText.count > 4000 ? .red : .white.opacity(0.42))
                        }
                    }

                    TextField(LT("Заголовок (необязательно)"), text: $cardTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)

                    Rectangle()
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 1)

                    TextField(LT("Текст карточки…"), text: $cardText, axis: .vertical)
                        .lineLimit(4...7)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .padding(13)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.black.opacity(0.32))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(styleColor(cardStyle).opacity(0.42), lineWidth: 1)
                )

                HStack(spacing: 8) {
                    Image(systemName: cardSpeak ? "speaker.wave.2.fill" : "speaker.slash")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(cardSpeak ? accent : .white.opacity(0.45))
                        .frame(width: 16)
                    Text(LT("Озвучить у получателя"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                    Spacer()
                    Toggle("", isOn: $cardSpeak)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(.horizontal, 4)

                let canSendCard = link.canSendNow && !cardText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(action: submitCard) {
                    HStack(spacing: 7) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text(LT("Отправить карточку"))
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(canSendCard ? accent.gradient : Color.white.opacity(0.08).gradient)
                    )
                    .foregroundStyle(canSendCard ? Color.black.opacity(0.88) : Color.white.opacity(0.38))
                    .shadow(color: canSendCard && hoveredSendCard ? accent.opacity(0.50) : .clear, radius: 7)
                    .scaleEffect(canSendCard && hoveredSendCard && !reduceMotion ? 1.015 : 1.0)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(!canSendCard)
                .onHover { inside in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        hoveredSendCard = inside
                    }
                }
                .modifier(SafePointingCursorModifier(active: canSendCard && hoveredSendCard))
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 14)
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        guard !link.messages.isEmpty else { return }
        let action = {
            if animated {
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
            }
        }
        DispatchQueue.main.async(execute: action)
    }

    private func submitCard() {
        let clean = cardText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, link.canSendNow else { return }
        link.sendCard(title: cardTitle, text: clean, style: cardStyle, speak: cardSpeak)
        cardTitle = ""
        cardText = ""
    }

    private func installPasteMonitor() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                handleLocalKeyDown(event)
            }
        }
    }

    private func removePasteMonitor() {
        if let monitor = pasteMonitor {
            NSEvent.removeMonitor(monitor)
            pasteMonitor = nil
        }
        pasteToastTask?.cancel()
        pasteToastTask = nil
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard mods == .command else { return event }
        let isV = event.keyCode == 9 || event.charactersIgnoringModifiers?.lowercased() == "v"
        guard isV else { return event }
        guard event.window?.contentViewController is NSHostingController<PetChatWindowView> else { return event }
        guard mode == .chat, link.enabled, link.canSendNow else { return event }

        let pb = NSPasteboard.general
        guard let text = pb.string(forType: .string),
              text.count > PetLinkManager.longPasteFileThreshold else {
            return event
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return event
        }
        if let img = NSImage(pasteboard: pb), img.size.width > 1, img.size.height > 1 {
            return event
        }

        link.notifyTyping(false)
        link.sendTextAsFile(text, toPeerId: link.selectedTargetPeerId) { result in
            switch result {
            case .success(let fileName):
                showPasteToast(L("Отправлено файлом: \(fileName)", "Sent as file: \(fileName)"))
            case .failure(let err):
                showPasteToast(L("Ошибка отправки файла: \(err.localizedDescription)", "File send failed: \(err.localizedDescription)"))
            }
        }
        return nil
    }

    private func showPasteToast(_ message: String) {
        pasteToastTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            pasteToast = message
        }
        pasteToastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                pasteToast = nil
            }
        }
    }
}

private struct PetChatComposerView: View {
    let accent: Color
    let isConnected: Bool
    let targetName: String?
    let hasMultiplePeers: Bool
    let onTypingChanged: (Bool) -> Void
    let onSend: (String) -> Void

    @ObservedObject private var loc = AppLocalization.shared
    @State private var draft = ""
    @State private var hoveredSend = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var placeholder: String {
        if let targetName, !targetName.isEmpty {
            return L("Лично для \(targetName)…", "DM to \(targetName)…")
        }
        return hasMultiplePeers ? LT("Написать всем… (@имя для лички)") : LT("Написать питомцу…")
    }

    var body: some View {
        let canSend = isConnected && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(alignment: .center, spacing: 8) {
            PetChatGamesLauncherButton(accent: accent, isConnected: isConnected)
            HStack(alignment: .center, spacing: 8) {
                TextField(placeholder, text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .focused($focused)
                    .onChange(of: draft) { _, val in onTypingChanged(!val.trimmingCharacters(in: .whitespaces).isEmpty) }
                    .onSubmit(submit)
                    .frame(minHeight: 28)

                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(canSend ? Color.black.opacity(0.88) : Color.white.opacity(0.35))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(canSend ? accent : Color.white.opacity(0.08)))
                        .shadow(color: canSend && hoveredSend ? accent.opacity(0.6) : .clear, radius: 5)
                        .scaleEffect(canSend && hoveredSend && !reduceMotion ? 1.05 : 1.0)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(!canSend)
                .onHover { inside in withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { hoveredSend = inside } }
                .modifier(SafePointingCursorModifier(active: canSend && hoveredSend))
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(0.065)))
            .overlay(Capsule().strokeBorder(focused ? accent.opacity(0.55) : Color.white.opacity(0.11), lineWidth: 1))
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 14)
    }

    private func submit() {
        let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, isConnected else { return }
        onSend(clean)
        draft = ""
    }
}
