import AppKit
import SwiftUI

enum PetLinkPresenceStatus: String, CaseIterable, Identifiable {
    case free
    case busy
    case call
    case coffee

    var id: String { rawValue }

    var title: String {
        switch self {
        case .free: return LT("На связи")
        case .busy: return LT("В делах")
        case .call: return LT("На созвоне")
        case .coffee: return LT("На кофе")
        }
    }

    var shortTitle: String {
        switch self {
        case .free: return LT("На связи")
        case .busy: return LT("В делах")
        case .call: return LT("Созвон")
        case .coffee: return LT("Кофе")
        }
    }

    var symbol: String {
        switch self {
        case .free: return "checkmark.circle.fill"
        case .busy: return "moon.fill"
        case .call: return "phone.fill"
        case .coffee: return "cup.and.saucer.fill"
        }
    }

    var color: Color {
        switch self {
        case .free: return .green
        case .busy: return .orange
        case .call: return .red
        case .coffee: return Color(red: 1.0, green: 0.78, blue: 0.36)
        }
    }
}

struct InlineCardReplyField: View {
    let accent: Color
    let onSend: (String) -> Void
    let onCancel: () -> Void

    @ObservedObject private var loc = AppLocalization.shared
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField(LT("Быстрый ответ…"), text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .regular, design: .rounded))
                .foregroundStyle(cardInk)
                .lineLimit(1...3)
                .focused($focused)
                .onSubmit(submit)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 10)
                .padding(.trailing, 4)
                .padding(.vertical, 5)

            let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            Button(action: submit) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(canSend ? Color.black.opacity(0.88) : Color.white.opacity(0.32))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(canSend ? accent : Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .disabled(!canSend)
            .dotsInteractiveHover(tint: accent, scale: canSend ? DotsHoverTokens.buttonScale : 1.0, isCircle: true)
            .padding(.trailing, 3)
            .padding(.bottom, 3)
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent.opacity(0.45), lineWidth: 0.9))
        .preferredColorScheme(.dark)
        .onAppear {
            focused = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                focused = true
            }
        }
        .onExitCommand { onCancel() }
    }

    private func submit() {
        let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        draft = ""
        onSend(clean)
    }
}

extension CompanionDelegate {
    func configurePeerCardActions(host: CardHost, width: CGFloat) {
        let senderPeerId = figure.cardSenderPeerId
        let isDirect = figure.cardSenderIsDirect
        host.rootView.motion.canReply = true
        host.rootView.motion.canOpenChat = true
        host.rootView.motion.onSendReply = { [weak self] replyText in
            self?.sendInlinePeerReply(replyText, senderPeerId: senderPeerId, isDirect: isDirect)
        }
        host.rootView.motion.onCloseReply = { [weak self, weak host] in
            guard let self, let host else { return }
            self.setInlineReplyOpen(false, host: host, width: width)
        }
        host.showResult = { [weak self, weak host] in
            guard let self, let host else { return }
            self.setInlineReplyOpen(!host.rootView.motion.replyOpen, host: host, width: width)
        }
        host.openMiniChat = { [weak self] in
            guard let self else { return }
            self.figure.dismissCurrentCard()
            if self.figure.card == nil { self.bubble?.orderOut(nil) }
            self.openPetChatAction()
        }
    }

    func relayoutBubble(host: CardHost, width: CGFloat) {
        guard let b = bubble, b.contentView === host, b.isVisible,
              let avatar = avatarFrame(), let screen = activeScreen(avatar) else { return }
        host.layoutSubtreeIfNeeded()
        let size = CGSize(width: width, height: max(73, ceil(host.fittingSize.height)))
        let layout = speechPlacement(avatar: avatar, bounds: screen.visibleFrame, size: size, avoid: visibleHUDRects())
        if host.rootView.motion.tail != layout.tail { host.rootView.motion.tail = layout.tail }
        b.setFrame(layout.frame, display: true)
        b.invalidateCursorRects(for: host)
    }

    func setInlineReplyOpen(_ open: Bool, host: CardHost, width: CGFloat) {
        guard host.rootView.motion.replyOpen != open else { return }
        host.rootView.motion.replyOpen = open
        figure.setCardHovered(open || host.rootView.motion.cardHovering)
        guard let b = bubble, b.contentView === host else { return }
        if !open {
            b.onResignKey = nil
            b.onEscape = nil
            b.allowsKeyFocus = false
            b.makeFirstResponder(nil)
            if b.isKeyWindow {
                b.orderOut(nil)
                b.orderFrontRegardless()
            }
        }
        DispatchQueue.main.async { [weak self, weak host, weak b] in
            guard let self, let host, let b, b.contentView === host, b.isVisible else { return }
            self.relayoutBubble(host: host, width: width)
            if host.rootView.motion.replyOpen {
                b.allowsKeyFocus = true
                b.onResignKey = { [weak self, weak host] in
                    guard let self, let host, host.rootView.motion.replyOpen else { return }
                    self.setInlineReplyOpen(false, host: host, width: width)
                }
                b.onEscape = { [weak self, weak host] in
                    guard let self, let host, host.rootView.motion.replyOpen else { return }
                    self.setInlineReplyOpen(false, host: host, width: width)
                }
                b.makeKeyAndOrderFront(nil)
            }
        }
    }

    func sendInlinePeerReply(_ text: String, senderPeerId: String?, isDirect: Bool) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let link = PetLinkManager.shared
        let targetId: String? = {
            guard let pid = senderPeerId, !pid.isEmpty else { return nil }
            return (isDirect || link.otherPeers.count > 1) ? pid : nil
        }()
        link.sendChat(text: clean, toPeerId: targetId)
        figure.dismissCurrentCard()
        if figure.card == nil { bubble?.orderOut(nil) }
    }
}
