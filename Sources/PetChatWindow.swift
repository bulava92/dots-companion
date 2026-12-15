import AppKit
import QuickLookUI
import SwiftUI

// MARK: - Standalone Pet Chat Window

@MainActor
final class PetChatWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var savedFrame: NSRect?
    private var keyMonitor: Any?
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
            let win = SmoothScrollWindow(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: 580),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            configureNativeTranslucentWindow(
                win,
                title: LT("Мини-чат питомцев"),
                minSize: NSSize(width: 370, height: 480),
                maxSize: NSSize(width: 620, height: 920),
                pinKey: Self.pinKey
            )
            win.contentViewController = hosting
            if let f = savedFrame { win.setFrame(f, display: false) } else { win.center() }
            win.delegate = self
            window = win
        }
        PetLinkManager.shared.isChatWindowVisible = true
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true {
            window?.deminiaturize(nil)
        }
        window?.makeKeyAndOrderFront(nil)
        installKeyMonitor()
        syncChatVisibility()
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 49, event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
                return event
            }
            if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared()?.isVisible == true {
                PetChatQuickLookController.shared.closeIfOpen()
                return nil
            }
            guard let w = self?.window, w.isKeyWindow else { return event }
            if let fr = w.firstResponder, fr is NSTextView || fr is NSTextField { return event }
            return PetChatQuickLookController.shared.handleSpacebar() ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }

    private func teardownWindow() {
        removeKeyMonitor()
        PetChatQuickLookController.shared.closeIfOpen()
        if let w = window {
            savedFrame = w.frame
            w.delegate = nil
            w.contentViewController = nil
            w.orderOut(nil)
            window = nil
        }
        PetLinkManager.shared.isChatWindowVisible = false
        PetLinkManager.shared.isChatWindowActive = false
        PetChatWindowView.clearImageCache()
    }

    func hide() { teardownWindow() }

    func windowWillClose(_ notification: Notification) { teardownWindow() }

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
        PetChatWindowView.clearImageCache()
    }

    func windowDidMiniaturize(_ notification: Notification) {
        PetLinkManager.shared.isChatWindowVisible = false
        PetLinkManager.shared.isChatWindowActive = false
        PetChatWindowView.clearImageCache()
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
                    DotsScrollCoordinator.setPointer(true)
                    pushed = true
                } else if !on && pushed {
                    DotsScrollCoordinator.setPointer(false)
                    pushed = false
                }
            }
            .onDisappear {
                if pushed {
                    DotsScrollCoordinator.setPointer(false)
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
    @State private var isWindowPinned: Bool = UserDefaults.standard.bool(forKey: PetChatWindowController.pinKey)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private static let bottomAnchorId = "pet-chat-bottom-anchor"

    private var accent: Color { CustomPetStore.effectiveUIAccent(for: colorScheme) }
    private var skin: BotSkin { BotSkin.selected() }
    private var eyeColor: BotEyeColor { BotEyeColor.selected() }

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let imageCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 24
        return c
    }()

    static func clearImageCache() {
        imageCache.removeAllObjects()
    }

    private static func cachedImage(id: String, base64: String) -> NSImage? {
        let key = id as NSString
        if let hit = imageCache.object(forKey: key) { return hit }
        guard let data = Data(base64Encoded: base64), let img = NSImage(data: data) else { return nil }
        imageCache.setObject(img, forKey: key)
        return img
    }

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
                    NativeWindowBackground(
                        material: .underWindowBackground,
                        tintOpacity: 0.42,
                        accent: eyeColor.swiftUIColor
                    )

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
            HStack(spacing: 8) {
                Spacer().frame(width: 68)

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
                            .foregroundStyle(.secondary)
                        Text(link.activeRoom?.name ?? LT("Мини-чат"))
                            .font(.system(size: 13, weight: .semibold))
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
                    .padding(.horizontal, 6).padding(.vertical, 3)
                }
                .menuStyle(.borderlessButton).focusEffectDisabled().fixedSize().layoutPriority(2)
                .dotsInteractiveHover(tint: accent, cornerRadius: 7)
                .help(link.status.label)

                Spacer(minLength: 8)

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
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(hoveredStatus ? 0.08 : 0.0))
                )
                .onHover { inside in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                        hoveredStatus = inside
                    }
                }
                .modifier(SafePointingCursorModifier(active: hoveredStatus))
                .help(LT("Твой статус для собеседника"))

                Menu {
                    Button {
                        isWindowPinned.toggle()
                        UserDefaults.standard.set(isWindowPinned, forKey: PetChatWindowController.pinKey)
                        onTogglePin(isWindowPinned)
                    } label: {
                        Label(
                            isWindowPinned ? LT("Открепить окно") : LT("Закрепить поверх окон"),
                            systemImage: isWindowPinned ? "pin.slash" : "pin"
                        )
                    }

                    Button {
                        onOpenSettings()
                    } label: {
                        Label(LT("Настройки…"), systemImage: "gearshape")
                    }

                    if !link.messages.isEmpty {
                        Divider()
                        Button(role: .destructive) {
                            confirmClearHistory = true
                        } label: {
                            Label(LT("Очистить историю чата"), systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: isWindowPinned ? "pin.circle.fill" : "ellipsis.circle")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(isWindowPinned ? accent : .secondary)
                        .frame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).focusEffectDisabled()
                .dotsInteractiveHover(tint: accent, cornerRadius: 7, scale: DotsHoverTokens.buttonScale)
                .fixedSize()
                .help(LT("Действия чата"))
            }
            .padding(.horizontal, 14)
            .frame(height: 38)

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
                .padding(.horizontal, 14)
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
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                }
                .padding(.bottom, 4)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.5))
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
                    .foregroundStyle(active ? accent : (hovered ? .primary : .secondary))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(
                        Capsule()
                            .fill(active ? accent.opacity(hovered ? 0.22 : 0.16) : (hovered ? Color.primary.opacity(0.08) : Color.clear))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(active ? accent.opacity(hovered ? 0.68 : 0.42) : (hovered ? Color.primary.opacity(0.15) : Color.clear), lineWidth: 1)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onHover { inside in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        hoveredMode = inside ? item : (hoveredMode == item ? nil : hoveredMode)
                    }
                }
                .modifier(SafePointingCursorModifier(active: hovered))
            }
        }
        .padding(3)
        .frame(maxWidth: .infinity)
        .background(Capsule().fill(Color.primary.opacity(0.055)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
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
                .foregroundStyle(.primary)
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
                                    .foregroundStyle(.primary)
                                Text(LT("Напиши сообщение или нажми быструю реакцию ниже — второй питомец сразу оживёт на экране"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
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
                                let showActions = hoveredMessageId == msg.id || reactionPickerMessageId == msg.id
                                let rxTheme = msg.kind == "reaction" ? ReactionCardTheme.forEffect(msg.effect, fallbackText: msg.text, allowBareTitle: true) : nil
                                let msgAccent = rxTheme?.accent ?? accent
                                HStack {
                                    if isOut { Spacer(minLength: msg.kind == "game" ? 10 : 42) }
                                    VStack(alignment: isOut ? .trailing : .leading, spacing: 3) {
                                    VStack(alignment: isOut ? .trailing : .leading, spacing: 4) {
                                        HStack(spacing: 5) {
                                            if msg.kind == "reaction", rxTheme == nil {
                                                Image(systemName: "sparkles").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(msgAccent)
                                            } else if msg.kind == "card" {
                                                Image(systemName: "rectangle.portrait.and.arrow.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(accent)
                                            } else if msg.kind == "image" {
                                                Image(systemName: "photo.fill").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(accent)
                                            } else if msg.kind == "file" {
                                                Image(systemName: (msg.fileName?.hasSuffix(".zip") == true) ? "doc.zipper" : "doc.fill").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(accent)
                                            } else if msg.kind == "game" {
                                                Image(systemName: "gamecontroller.fill").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(accent)
                                            }
                                            Text(isOut ? LT("Ты") : msg.senderName)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(rxTheme != nil ? msgAccent : (isOut ? accent : .secondary))
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                            if let toName = msg.toName, !toName.isEmpty {
                                                Text(isOut ? "\(LT("лично")) → \(toName)" : LT("лично"))
                                                    .font(.system(size: 9, weight: .semibold))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Capsule().fill(msgAccent.opacity(0.20)))
                                                    .foregroundStyle(msgAccent)
                                            }
                                            if msg.kind == "card" {
                                                Text(LT("карточка"))
                                                    .font(.system(size: 9, weight: .semibold))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                                                    .foregroundStyle(.secondary)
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
                                                .foregroundStyle(.tertiary)
                                            HStack(spacing: 4) {
                                                PetChatReactionTriggerButton(messageId: msg.id, currentReactions: msg.reactions, myPeerId: link.peerId, accent: accent, activePickerMessageId: $reactionPickerMessageId) { emoji in
                                                    link.toggleMessageReaction(messageId: msg.id, emoji: emoji)
                                                }
                                                Button { startReply(to: msg) } label: {
                                                    Image(systemName: "arrowshape.turn.up.left.fill")
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                        .foregroundStyle(accent.opacity(0.9))
                                                }
                                                .buttonStyle(.plain).focusEffectDisabled().dotsPointerHover().help(LT("Ответить"))
                                            }
                                            .opacity(showActions ? 1 : 0)
                                            .allowsHitTesting(showActions)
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
                                                            .foregroundStyle(.secondary)
                                                            .lineLimit(2)
                                                            .multilineTextAlignment(.leading)
                                                    }
                                                }
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 4.5)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                        .fill(Color.primary.opacity(0.065))
                                                )
                                            }
                                            .buttonStyle(.plain).focusEffectDisabled().dotsInteractiveHover(tint: accent, cornerRadius: 7)
                                        }

                                        if let title = msg.title, !title.isEmpty,
                                           !(msg.kind == "game" && msg.gameState != nil) {
                                            Text(title)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(.primary)
                                        }
                                        if let b64 = msg.imageBase64,
                                           let nsImg = Self.cachedImage(id: msg.id, base64: b64) {
                                            ZStack(alignment: .bottomTrailing) {
                                                Button {
                                                    PetChatQuickLookController.shared.openFile(id: msg.id, path: msg.savedFilePath, imageBase64: b64)
                                                } label: {
                                                    Image(nsImage: nsImg)
                                                        .resizable()
                                                        .aspectRatio(contentMode: .fit)
                                                        .frame(maxWidth: 220, maxHeight: 170)
                                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                        .overlay(
                                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                                                        )
                                                }
                                                .buttonStyle(.plain).focusEffectDisabled().dotsInteractiveHover(tint: accent, cornerRadius: 10).help(LT("Открыть (Пробел — предпросмотр)"))
                                                HStack(spacing: 4) {
                                                    Button {
                                                        PetChatQuickLookController.shared.preview(id: msg.id, path: msg.savedFilePath, imageBase64: b64)
                                                    } label: {
                                                        Image(systemName: "eye.fill")
                                                            .font(.system(size: 10.5, weight: .semibold))
                                                            .foregroundStyle(.white)
                                                            .padding(5.5)
                                                            .background(Circle().fill(Color.black.opacity(0.68)))
                                                            .overlay(Circle().strokeBorder(accent.opacity(0.65), lineWidth: 1))
                                                    }
                                                    .buttonStyle(.plain).focusEffectDisabled().dotsInteractiveHover(tint: accent, scale: DotsHoverTokens.buttonScale, isCircle: true).help(LT("Быстрый просмотр (Пробел)"))
                                                    if let path = msg.savedFilePath, FileManager.default.fileExists(atPath: path) {
                                                        Button {
                                                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                                        } label: {
                                                            Image(systemName: "folder.fill")
                                                                .font(.system(size: 10.5, weight: .semibold))
                                                                .foregroundStyle(.white)
                                                                .padding(5.5)
                                                                .background(Circle().fill(Color.black.opacity(0.68)))
                                                                .overlay(Circle().strokeBorder(accent.opacity(0.75), lineWidth: 1))
                                                        }
                                                        .buttonStyle(.plain).focusEffectDisabled().dotsInteractiveHover(tint: accent, scale: DotsHoverTokens.buttonScale, isCircle: true).help(LT("Показать в Finder"))
                                                    }
                                                }
                                                .padding(6)
                                            }
                                        }
                                        if msg.kind == "game", let gs = msg.gameState {
                                            PetChatGameCardView(msg: msg, state: gs, accent: accent)
                                        } else if msg.kind == "file" {
                                            let hasDiskFile = msg.savedFilePath.map { FileManager.default.fileExists(atPath: $0) } ?? false
                                            HStack(spacing: 8) {
                                                Button {
                                                    PetChatQuickLookController.shared.openFile(id: msg.id, path: msg.savedFilePath, imageBase64: nil)
                                                } label: {
                                                    HStack(spacing: 8) {
                                                        Image(systemName: (msg.fileName?.hasSuffix(".zip") == true) ? "doc.zipper" : "doc.fill")
                                                            .font(.system(size: 18, weight: .semibold))
                                                            .foregroundStyle(accent)
                                                        VStack(alignment: .leading, spacing: 2) {
                                                            Text(msg.fileName ?? msg.text)
                                                                .font(.system(size: 12, weight: .semibold))
                                                                .foregroundStyle(.primary)
                                                                .lineLimit(1)
                                                            if let sz = msg.fileSize {
                                                                Text(PetLinkManager.formatByteCount(sz))
                                                                    .font(.system(size: 10, design: .monospaced))
                                                                    .foregroundStyle(.secondary)
                                                            }
                                                        }
                                                    }
                                                    .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.plain).focusEffectDisabled().dotsPointerHover()
                                                .disabled(!hasDiskFile)
                                                .help(hasDiskFile ? LT("Открыть файл (Пробел — предпросмотр)") : "")
                                                if hasDiskFile, let path = msg.savedFilePath {
                                                    Button {
                                                        PetChatQuickLookController.shared.preview(id: msg.id, path: path, imageBase64: nil)
                                                    } label: {
                                                        Image(systemName: "eye.fill")
                                                            .font(.system(size: 10.5, weight: .semibold))
                                                            .foregroundStyle(accent)
                                                            .padding(5)
                                                            .background(Circle().fill(accent.opacity(0.14)))
                                                    }
                                                    .buttonStyle(.plain).focusEffectDisabled().dotsInteractiveHover(tint: accent, scale: DotsHoverTokens.buttonScale, isCircle: true).help(LT("Быстрый просмотр (Пробел)"))
                                                    Button {
                                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                                    } label: {
                                                        Image(systemName: "folder.fill")
                                                            .font(.system(size: 10.5, weight: .semibold))
                                                            .foregroundStyle(accent)
                                                            .padding(5)
                                                            .background(Circle().fill(accent.opacity(0.16)))
                                                    }
                                                    .buttonStyle(.plain).focusEffectDisabled().help(LT("Показать в Finder"))
                                                }
                                            }
                                        } else if let rxTheme {
                                            PetChatReactionMessageBody(theme: rxTheme, rawText: msg.text)
                                        } else if msg.kind != "image" || (msg.text != "Картинка" && msg.text != "Image" && !msg.text.isEmpty) {
                                            Text(msg.text)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(.primary)
                                                .textSelection(.enabled)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        shape.fill(
                                            rxTheme != nil
                                                ? LinearGradient(
                                                    colors: [msgAccent.opacity(colorScheme == .dark ? 0.22 : 0.14), (rxTheme?.secondary ?? msgAccent).opacity(colorScheme == .dark ? 0.09 : 0.06)],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                                : isOut
                                                ? LinearGradient(
                                                    colors: [accent.opacity(colorScheme == .dark ? 0.24 : 0.16), accent.opacity(colorScheme == .dark ? 0.14 : 0.09)],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                                : LinearGradient(
                                                    colors: [
                                                        Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.66 : 0.84),
                                                        Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.56 : 0.74),
                                                    ],
                                                    startPoint: .top,
                                                    endPoint: .bottom
                                                )
                                        )
                                    )
                                    .overlay(
                                        shape.strokeBorder(
                                            highlightedMessageId == msg.id
                                                ? msgAccent.opacity(0.95)
                                                : (rxTheme != nil ? msgAccent.opacity(0.46) : (isOut ? accent.opacity(0.32) : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08))),
                                            lineWidth: highlightedMessageId == msg.id ? 1.8 : 1
                                        )
                                    )
                                    .shadow(color: highlightedMessageId == msg.id ? accent.opacity(0.42) : .clear, radius: 10)
                                    .onTapGesture(count: 2) {
                                        startReply(to: msg)
                                    }
                                    if let rx = msg.reactions, !rx.isEmpty {
                                        PetChatReactionPillsView(reactions: rx, myPeerId: link.peerId, accent: accent, isOut: isOut) { emoji in
                                            link.toggleMessageReaction(messageId: msg.id, emoji: emoji)
                                        }
                                        .padding(.top, -10)
                                        .padding(.horizontal, 8)
                                    }
                                    }
                                    if !isOut { Spacer(minLength: msg.kind == "game" ? 10 : 42) }
                                }
                                .onHover { inside in
                                    if inside && DotsScrollCoordinator.scrolling { return }
                                    hoveredMessageId = inside ? msg.id : (hoveredMessageId == msg.id ? nil : hoveredMessageId)
                                    PetChatQuickLookController.shared.setHovered(id: msg.id, path: msg.savedFilePath, imageBase64: msg.imageBase64, inside: inside)
                                }
                                .contextMenu {
                                    if (msg.savedFilePath.map { FileManager.default.fileExists(atPath: $0) } ?? false) || msg.imageBase64 != nil {
                                        Button {
                                            PetChatQuickLookController.shared.openFile(id: msg.id, path: msg.savedFilePath, imageBase64: msg.imageBase64)
                                        } label: {
                                            Label(LT("Открыть"), systemImage: "arrow.up.forward.app")
                                        }
                                        Button {
                                            PetChatQuickLookController.shared.preview(id: msg.id, path: msg.savedFilePath, imageBase64: msg.imageBase64)
                                        } label: {
                                            Label(LT("Быстрый просмотр"), systemImage: "eye")
                                        }
                                        Divider()
                                    }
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
                                    if let b64 = msg.imageBase64 {
                                        Button {
                                            if let nsImg = Self.cachedImage(id: msg.id, base64: b64) {
                                                NSPasteboard.general.clearContents()
                                                NSPasteboard.general.writeObjects([nsImg])
                                            }
                                        } label: {
                                            Label(LT("Копировать картинку"), systemImage: "photo.on.rectangle")
                                        }
                                        Button {
                                            if let nsImg = Self.cachedImage(id: msg.id, base64: b64) {
                                                PetShelfStore.shared.addImage(nsImg, title: L("Из чата от \(msg.senderName)", "From chat by \(msg.senderName)"), runOCR: false)
                                            }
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
                    .padding(.bottom, 4)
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
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(Int(tr.progress * 100))% · \(PetLinkManager.formatByteCount(Int(min(Int64(Int.max), tr.transferredBytes)))) / \(PetLinkManager.formatByteCount(Int(min(Int64(Int.max), tr.totalBytes))))")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.10))
                                    Capsule().fill(accent).frame(width: max(4, g.size.width * tr.progress))
                                }
                            }
                            .frame(height: 4)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .controlBackgroundColor).opacity(0.68)))
                    }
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
                                    .foregroundStyle(hovered && colorScheme == .dark ? .white : accent)
                                Text(item.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(hovered ? Color.primary : Color.primary.opacity(0.84))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .background {
                                Capsule()
                                    .fill(Color(nsColor: .controlBackgroundColor).opacity(hovered ? 0.85 : 0.58))
                                    .overlay(Capsule().fill(accent.opacity(hovered ? 0.16 : 0)))
                            }
                            .overlay(Capsule().strokeBorder(hovered ? accent.opacity(0.68) : Color.primary.opacity(0.10), lineWidth: 1))
                            .shadow(color: accent.opacity(hovered ? 0.25 : 0), radius: 4)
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
                .padding(.vertical, 7)
            }

            if let toast = pasteToast {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(accent)
                    Text(toast)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.88))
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
                        Text(reply.text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 4)
                    Button { replyingTo = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                            .padding(5).background(Circle().fill(Color.primary.opacity(0.08)))
                    }
                    .buttonStyle(.plain).focusEffectDisabled().dotsInteractiveHover(tint: accent, scale: DotsHoverTokens.buttonScale, isCircle: true).help(L("Отменить ответ", "Cancel reply"))
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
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
                        .foregroundStyle(.secondary)
                    TextField(LT("Необязательно — всплывёт над питомцем"), text: $reactionCaption)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .controlBackgroundColor).opacity(0.72)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.11), lineWidth: 1))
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
                                        .fill(accent.opacity(hovered ? 0.24 : 0.14))
                                        .frame(width: 36, height: 36)
                                    Image(systemName: item.symbol)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(hovered && colorScheme == .dark ? .white : accent)
                                }
                                Text(item.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background {
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(Color(nsColor: .controlBackgroundColor).opacity(hovered ? 0.85 : 0.62))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .fill(accent.opacity(hovered ? 0.14 : 0))
                                    )
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(hovered ? accent.opacity(0.68) : Color.primary.opacity(0.09), lineWidth: 1)
                            )
                            .shadow(color: accent.opacity(hovered ? 0.25 : 0), radius: 5)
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
                                    .foregroundStyle(selected || hovered ? .primary : .secondary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 5.5)
                            .background(
                                Capsule()
                                    .fill(selected ? opt.color.opacity(hovered ? 0.24 : 0.16) : (hovered ? opt.color.opacity(0.12) : Color.primary.opacity(0.055)))
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(selected ? opt.color.opacity(hovered ? 0.80 : 0.55) : (hovered ? opt.color.opacity(0.55) : Color.primary.opacity(0.09)), lineWidth: 1)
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
                        }
                        .modifier(SafePointingCursorModifier(active: hovered))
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
                                .foregroundStyle(cardText.count > 4000 ? Color.red : Color(nsColor: .tertiaryLabelColor))
                        }
                    }

                    TextField(LT("Заголовок (необязательно)"), text: $cardTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)

                    Rectangle()
                        .fill(Color.primary.opacity(0.09))
                        .frame(height: 1)

                    TextField(LT("Текст карточки…"), text: $cardText, axis: .vertical)
                        .lineLimit(4...7)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary)
                }
                .padding(13)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.65 : 0.78))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(styleColor(cardStyle).opacity(0.42), lineWidth: 1)
                )

                HStack(spacing: 8) {
                    Image(systemName: cardSpeak ? "speaker.wave.2.fill" : "speaker.slash")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(cardSpeak ? accent : .secondary)
                        .frame(width: 16)
                    Text(LT("Озвучить у получателя"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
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
                            .fill(canSendCard ? accent.gradient : Color.primary.opacity(0.08).gradient)
                    )
                    .foregroundStyle(canSendCard ? (colorScheme == .dark ? Color.black.opacity(0.88) : Color.white) : Color.secondary)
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

