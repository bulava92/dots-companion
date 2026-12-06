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
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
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
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(Color.white.opacity(0.05)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.07), lineWidth: 1))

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
