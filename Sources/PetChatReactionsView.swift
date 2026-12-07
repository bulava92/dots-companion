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
                        HStack(spacing: 3) {
                            Text(item.emoji)
                                .font(.system(size: 11.5))
                            if item.peers.count > 1 {
                                Text("\(item.peers.count)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(reactedByMe ? accent : .white.opacity(0.75))
                            }
                        }
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(reactedByMe ? accent.opacity(0.24) : Color.white.opacity(0.08))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    reactedByMe ? accent.opacity(0.72) : Color.white.opacity(0.14),
                                    lineWidth: 0.9
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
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
                                        ? accent.opacity(0.28)
                                        : (isHovered ? Color.white.opacity(0.14) : Color.clear)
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
