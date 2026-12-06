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
        case .free: return LT("Свободен")
        case .busy: return LT("Занят")
        case .call: return LT("На созвоне")
        case .coffee: return LT("Ушёл за кофе")
        }
    }

    var shortTitle: String {
        switch self {
        case .free: return LT("Свободен")
        case .busy: return LT("Занят")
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

private final class PetQuickReplyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct PetQuickReplyView: View {
    let recipientName: String
    let isDirect: Bool
    let onSend: (String) -> Void
    let onOpenChat: () -> Void
    let onDismiss: () -> Void

    @ObservedObject private var loc = AppLocalization.shared
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var accent: Color { BotEyeColor.selected().swiftUIColor }
    private var cleanName: String {
        recipientName
            .replacingOccurrences(of: " · лично", with: "")
            .replacingOccurrences(of: " · direct", with: "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Circle()
                    .fill(accent)
                    .frame(width: 6, height: 6)
                Text(isDirect ? L("Личный ответ для \(cleanName)", "Direct reply to \(cleanName)") : L("Ответ для \(cleanName)", "Reply to \(cleanName)"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                Spacer()
                Button(action: onOpenChat) {
                    HStack(spacing: 3) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(LT("Чат"))
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }

            HStack(spacing: 7) {
                TextField(LT("Написать быстрый ответ…"), text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white)
                    .focused($focused)
                    .onSubmit(submit)
                    .padding(.leading, 10)
                    .padding(.vertical, 6)

                let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(canSend ? Color.black.opacity(0.88) : Color.white.opacity(0.35))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(canSend ? accent : Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(!canSend)
                .padding(.trailing, 4)
            }
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(accent.opacity(0.45), lineWidth: 1))
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color(red: 0.085, green: 0.092, blue: 0.13).opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(accent.opacity(0.42), lineWidth: 1)
        )
        .preferredColorScheme(.dark)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                focused = true
            }
        }
        .onExitCommand { onDismiss() }
    }

    private func submit() {
        let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        onSend(clean)
    }
}

@MainActor
final class PetQuickReplyPopupController: NSObject, NSWindowDelegate {
    private var panel: PetQuickReplyPanel?

    func show(near anchorFrame: NSRect, recipientName: String, recipientPeerId: String? = nil, isDirect: Bool = false, onOpenChat: @escaping () -> Void) {
        hide()
        let view = PetQuickReplyView(
            recipientName: recipientName,
            isDirect: isDirect,
            onSend: { [weak self] text in
                let link = PetLinkManager.shared
                let targetId: String? = {
                    guard let pid = recipientPeerId, !pid.isEmpty else { return nil }
                    return (isDirect || link.otherPeers.count > 1) ? pid : nil
                }()
                link.sendChat(text: text, toPeerId: targetId)
                self?.hide()
            },
            onOpenChat: { [weak self] in
                self?.hide()
                onOpenChat()
            },
            onDismiss: { [weak self] in
                self?.hide()
            }
        )
        let hosting = NSHostingView(rootView: view)
        let width: CGFloat = 290
        let height: CGFloat = 86
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)

        let p = PetQuickReplyPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = hosting
        p.delegate = self

        let screenFrame = NSScreen.screens.first(where: { $0.frame.intersects(anchorFrame) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let x = min(max(screenFrame.minX + 12, anchorFrame.midX - width / 2), screenFrame.maxX - width - 12)
        let y = min(max(screenFrame.minY + 12, anchorFrame.maxY - 22), screenFrame.maxY - height - 12)
        p.setFrameOrigin(NSPoint(x: x, y: y))

        panel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    func hide() {
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
    }
}
