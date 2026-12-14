import SwiftUI

struct PetChatReactionPillsView: View {
    let reactions: [String: [String]]
    let myPeerId: String
    let accent: Color
    let isOut: Bool
    let onToggle: (String) -> Void

    private var orderedEntries: [(emoji: String, peers: [String])] {
        let nonEmpty = reactions.filter { !$0.value.isEmpty }
        var result: [(String, [String])] = []
        var seen = Set<String>()
        for emoji in PetLinkManager.quickMessageReactionEmojis {
            if let peers = nonEmpty[emoji] {
                result.append((emoji, peers))
                seen.insert(emoji)
            }
        }
        for key in nonEmpty.keys.sorted() where !seen.contains(key) {
            if let peers = nonEmpty[key] {
                result.append((key, peers))
            }
        }
        return result
    }

    var body: some View {
        let items = orderedEntries
        if !items.isEmpty {
            HStack(spacing: 4) {
                ForEach(items, id: \.emoji) { item in
                    let reactedByMe = item.peers.contains(myPeerId)
                    Button {
                        onToggle(item.emoji)
                    } label: {
                        HStack(spacing: 2.5) {
                            Text(item.emoji)
                                .font(.system(size: 12))
                            if item.peers.count > 1 {
                                Text("\(item.peers.count)")
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(reactedByMe ? accent : .secondary)
                            }
                        }
                        .padding(.horizontal, item.peers.count > 1 ? 6 : 4.5)
                        .padding(.vertical, 2)
                        .background {
                            Capsule()
                                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.92))
                                .overlay(
                                    Capsule()
                                        .fill(reactedByMe ? accent.opacity(0.18) : Color.primary.opacity(0.06))
                                )
                        }
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    reactedByMe ? accent.opacity(0.52) : Color.primary.opacity(0.14),
                                    lineWidth: 0.75
                                )
                        )
                        .shadow(color: Color.black.opacity(0.24), radius: 3.5, y: 1.5)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .dotsInteractiveHover(tint: accent, scale: DotsHoverTokens.buttonScale, isCapsule: true)
                }
            }
        }
    }
}

struct PetChatReactionPickerPopover: View {
    let currentReactions: [String: [String]]?
    let myPeerId: String
    let accent: Color
    let onPick: (String) -> Void

    @State private var hoveredEmoji: String?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(PetLinkManager.quickMessageReactionEmojis, id: \.self) { emoji in
                let isSelected = currentReactions?[emoji]?.contains(myPeerId) == true
                let isHovered = hoveredEmoji == emoji
                Button {
                    onPick(emoji)
                } label: {
                    Text(emoji)
                        .font(.system(size: 16))
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(
                                    isSelected
                                        ? accent.opacity(0.26)
                                        : (isHovered ? Color.primary.opacity(0.12) : Color.clear)
                                )
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    isSelected ? accent.opacity(0.75) : Color.clear,
                                    lineWidth: 1
                                )
                        )
                        .scaleEffect(isHovered ? 1.16 : 1.0)
                        .animation(.easeOut(duration: 0.12), value: isHovered)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onHover { inside in
                    hoveredEmoji = inside ? emoji : (hoveredEmoji == emoji ? nil : hoveredEmoji)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

struct PetChatReactionTriggerButton: View {
    let messageId: String
    let currentReactions: [String: [String]]?
    let myPeerId: String
    let accent: Color
    @Binding var activePickerMessageId: String?
    let onPick: (String) -> Void

    private var isPresented: Binding<Bool> {
        Binding(
            get: { activePickerMessageId == messageId },
            set: { if !$0 && activePickerMessageId == messageId { activePickerMessageId = nil } }
        )
    }

    var body: some View {
        Button {
            activePickerMessageId = (activePickerMessageId == messageId) ? nil : messageId
        } label: {
            Image(systemName: "face.smiling")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(accent.opacity(0.9))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .dotsPointerHover()
        .help(LT("Добавить реакцию"))
        .popover(isPresented: isPresented, arrowEdge: .top) {
            PetChatReactionPickerPopover(
                currentReactions: currentReactions,
                myPeerId: myPeerId,
                accent: accent
            ) { emoji in
                onPick(emoji)
                activePickerMessageId = nil
            }
        }
    }
}

enum PetChatMode: String, CaseIterable, Identifiable {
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

struct PetChatComposerView: View {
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
    @Environment(\.colorScheme) private var colorScheme

    private var placeholder: String {
        if let targetName, !targetName.isEmpty {
            return L("Лично для \(targetName)…", "DM to \(targetName)…")
        }
        return hasMultiplePeers ? LT("Написать всем… (@имя для лички)") : LT("Написать питомцу…")
    }

    var body: some View {
        let canSend = isConnected && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(alignment: .bottom, spacing: 8) {
            PetChatGamesLauncherButton(accent: accent, isConnected: isConnected)
            HStack(alignment: .bottom, spacing: 8) {
                TextField(placeholder, text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .lineLimit(1...4)
                    .focused($focused)
                    .onChange(of: draft) { _, val in onTypingChanged(!val.trimmingCharacters(in: .whitespaces).isEmpty) }
                    .onSubmit(submit)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .padding(.trailing, 4)

                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(canSend ? (colorScheme == .dark ? Color.black.opacity(0.88) : Color.white) : Color.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(canSend ? accent : Color.primary.opacity(0.08)))
                        .shadow(color: canSend && hoveredSend ? accent.opacity(0.45) : .clear, radius: 5)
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
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.65 : 0.78)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(focused ? accent.opacity(0.55) : Color.primary.opacity(0.12), lineWidth: 1))
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 14)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                focused = true
            }
        }
    }

    private func submit() {
        let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, isConnected else { return }
        onSend(clean)
        draft = ""
        DispatchQueue.main.async {
            focused = true
        }
    }
}

struct PetChatReactionMessageBody: View {
    let theme: ReactionCardTheme
    let rawText: String

    var body: some View {
        let parts = theme.cleanedBody(from: rawText)
        let showSub = parts.subtitle != nil && parts.subtitle != LT("Реакция")
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [theme.accent.opacity(0.30), theme.secondary.opacity(0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(Circle().strokeBorder(theme.accent.opacity(0.72), lineWidth: 1))
                    .shadow(color: theme.accent.opacity(0.42), radius: 6)
                Image(systemName: theme.symbol)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .shadow(color: theme.accent.opacity(0.50), radius: 3)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(parts.primary)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                if showSub, let sub = parts.subtitle {
                    Text(sub)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(theme.accent)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
