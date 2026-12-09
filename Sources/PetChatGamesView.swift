import SwiftUI

// MARK: - Launcher Button & Popover (mounted in PetChatComposerView)

struct PetChatGamesLauncherButton: View {
    let accent: Color
    let isConnected: Bool

    @State private var showPopover = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            showPopover.toggle()
        } label: {
            Image(systemName: "gamecontroller")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isConnected ? (hovered || showPopover ? accent : Color.secondary) : Color(nsColor: .tertiaryLabelColor))
                .frame(width: 36, height: 36)
                .background(
                    Circle()
                        .fill((hovered || showPopover) && isConnected ? accent.opacity(0.14) : Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.65 : 0.78))
                )
                .overlay(
                    Circle()
                        .strokeBorder((hovered || showPopover) && isConnected ? accent.opacity(0.55) : Color.primary.opacity(0.12), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(!isConnected)
        .help(LT("Мини-игры"))
        .onHover { inside in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                hovered = inside
            }
        }
        .modifier(SafePointingCursorModifier(active: isConnected && hovered))
        .popover(isPresented: $showPopover, arrowEdge: .top) {
            PetChatGamesLauncherPopover(accent: accent) {
                showPopover = false
            }
        }
    }
}

private struct WheelOptionItem: Identifiable {
    let id = UUID()
    var text: String
}

private struct PetChatGamesLauncherPopover: View {
    let accent: Color
    let onDismiss: () -> Void

    @ObservedObject private var link = PetLinkManager.shared
    @ObservedObject private var loc = AppLocalization.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var expandWheel = false
    @State private var wheelMode: String = "coin"
    @State private var wheelOptions: [WheelOptionItem] = [
        WheelOptionItem(text: ""),
        WheelOptionItem(text: ""),
        WheelOptionItem(text: "")
    ]

    private var validWheelOptions: [String] {
        wheelOptions.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text(LT("Мини-игры"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
            }
            .padding(.bottom, 2)

            gameRow(
                icon: "number",
                title: LT("Крестики-нолики"),
                subtitle: LT("3×3 · бесконечный режим")
            ) {
                link.startTTTGame()
                onDismiss()
            }

            gameRow(
                icon: "hand.raised.fill",
                title: LT("Камень-ножницы-бумага"),
                subtitle: LT("Секретный выбор · счёт")
            ) {
                link.startRPSGame()
                onDismiss()
            }

            VStack(alignment: .leading, spacing: 8) {
                gameRow(
                    icon: "dial.medium.fill",
                    title: LT("Колесо / Монетка"),
                    subtitle: LT("Монетка или 2–6 вариантов"),
                    trailingChevron: expandWheel ? "chevron.up" : "chevron.down"
                ) {
                    withAnimation(.easeOut(duration: 0.16)) {
                        expandWheel.toggle()
                    }
                }

                if expandWheel {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            modeChip(id: "coin", title: LT("Монетка"), icon: "circle.lefthalf.filled")
                            modeChip(id: "wheel", title: LT("Колесо"), icon: "dial.medium")
                        }

                        if wheelMode == "coin" {
                            Button {
                                link.startWheelGame(mode: "coin", options: ["Орёл", "Решка"])
                                onDismiss()
                            } label: {
                                HStack(spacing: 6) {
                                    Text("🪙")
                                    Text(LT("Подбросить монетку"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .foregroundStyle(colorScheme == .dark ? Color.black.opacity(0.88) : Color.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(accent))
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .dotsInteractiveHover(tint: accent, cornerRadius: 8, scale: DotsHoverTokens.buttonScale)
                        } else {
                            VStack(spacing: 5) {
                                ForEach(Array(wheelOptions.enumerated()), id: \.element.id) { idx, item in
                                    HStack(spacing: 5) {
                                        Text("\(idx + 1).")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                            .frame(width: 16, alignment: .trailing)
                                        TextField(
                                            L("Вариант \(idx + 1)", "Option \(idx + 1)"),
                                            text: Binding(
                                                get: { wheelOptions.first(where: { $0.id == item.id })?.text ?? "" },
                                                set: { newVal in
                                                    if let i = wheelOptions.firstIndex(where: { $0.id == item.id }) {
                                                        wheelOptions[i].text = newVal
                                                    }
                                                }
                                            )
                                        )
                                            .textFieldStyle(.plain)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 5)
                                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07)))
                                        if wheelOptions.count > 2 {
                                            Button {
                                                wheelOptions.removeAll { $0.id == item.id }
                                            } label: {
                                                Image(systemName: "minus.circle.fill")
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(.tertiary)
                                            }
                                            .buttonStyle(.plain)
                                            .focusEffectDisabled()
                                            .dotsPointerHover()
                                        }
                                    }
                                }
                            }

                            HStack(spacing: 6) {
                                if wheelOptions.count < 6 {
                                    Button {
                                        wheelOptions.append(WheelOptionItem(text: ""))
                                    } label: {
                                        Label(LT("Добавить"), systemImage: "plus")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07)))
                                    }
                                    .buttonStyle(.plain)
                                    .focusEffectDisabled()
                                    .dotsInteractiveHover(tint: accent, cornerRadius: 7, scale: DotsHoverTokens.buttonScale)
                                }
                                Spacer()
                                Button {
                                    link.startWheelGame(mode: "wheel", options: validWheelOptions)
                                    onDismiss()
                                } label: {
                                    Text(LT("Крутить колесо"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(validWheelOptions.count >= 2 ? (colorScheme == .dark ? Color.black.opacity(0.88) : Color.white) : Color(nsColor: .tertiaryLabelColor))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(validWheelOptions.count >= 2 ? accent : Color.primary.opacity(0.08))
                                        )
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                                .disabled(validWheelOptions.count < 2)
                                .dotsInteractiveHover(tint: accent, cornerRadius: 8, scale: validWheelOptions.count >= 2 ? DotsHoverTokens.buttonScale : 1.0)
                            }
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05)))
                }
            }

            gameRow(
                icon: "scope",
                title: LT("Морской бой 6×6"),
                subtitle: LT("4 корабля · туман войны")
            ) {
                link.startBattleshipGame()
                onDismiss()
            }
        }
        .padding(12)
        .frame(width: 268)
    }

    private func gameRow(
        icon: String,
        title: String,
        subtitle: String,
        trailingChevron: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(accent.opacity(0.16)))
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: trailingChevron ?? "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .dotsInteractiveHover(tint: accent, cornerRadius: 10, scale: DotsHoverTokens.buttonScale)
    }

    private func modeChip(id: String, title: String, icon: String) -> some View {
        let active = wheelMode == id
        return Button {
            wheelMode = id
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(active ? accent : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? accent.opacity(0.18) : Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(active ? accent.opacity(0.6) : Color.clear, lineWidth: 0.9))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .dotsInteractiveHover(tint: accent, cornerRadius: 7, scale: DotsHoverTokens.buttonScale)
    }
}

// MARK: - Inline Game Card Dispatcher

struct PetChatGameCardView: View {
    let msg: PetLinkMessage
    let state: PetChatGameState
    let accent: Color

    var body: some View {
        Group {
            switch state.gameType {
            case .ttt:
                if let ttt = state.ttt {
                    PetChatTTTCardView(gameId: msg.id, state: ttt, accent: accent)
                }
            case .rps:
                if let rps = state.rps {
                    PetChatRPSCardView(gameId: msg.id, state: rps, accent: accent)
                }
            case .wheel:
                if let wheel = state.wheel {
                    PetChatWheelCardView(gameId: msg.id, msgAt: msg.at, state: wheel, accent: accent)
                }
            case .battleship:
                if let bs = state.battleship {
                    PetChatBattleshipCardView(gameId: msg.id, state: bs, accent: accent)
                }
            }
        }
        .padding(.top, 2)
    }
}

// MARK: - 1. Tic-Tac-Toe Card (3x3 Infinity)

private struct PetChatTTTCardView: View {
    let gameId: String
    let state: TTTGameState
    let accent: Color

    @ObservedObject private var link = PetLinkManager.shared
    private let oColor = Color(red: 1.0, green: 0.45, blue: 0.56)

    var body: some View {
        let canPlay = state.canPlay(peerId: link.peerId)
        let fadingIdx = state.fadingCellIndex
        let winSet = Set(state.winLine ?? [])

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(LT("Крестики-нолики"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.primary)
                Text("∞")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
                Spacer()
                if state.round > 1 {
                    Text("R\(state.round)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }

            HStack(spacing: 6) {
                playerBadge(symbol: "X", name: state.xName, color: accent, active: state.status == "playing" && state.turn == "X")
                Text("vs")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                playerBadge(symbol: "O", name: state.oName ?? LT("ждём…"), color: oColor, active: state.status == "playing" && state.turn == "O")
            }

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(54), spacing: 6), count: 3), spacing: 6) {
                ForEach(0..<9, id: \.self) { idx in
                    let mark = idx < state.cells.count ? state.cells[idx] : ""
                    let isWin = winSet.contains(idx)
                    let isFading = (fadingIdx == idx)
                    let tappable = canPlay && mark.isEmpty

                    Button {
                        link.sendTTTMove(gameId: gameId, cell: idx)
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(
                                    isWin
                                        ? (mark == "X" ? accent.opacity(0.24) : oColor.opacity(0.24))
                                        : Color.primary.opacity(tappable ? 0.085 : 0.05)
                                )
                            if isFading {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(
                                        (mark == "X" ? accent : oColor).opacity(0.55),
                                        style: StrokeStyle(lineWidth: 1.1, dash: [3, 3])
                                    )
                            } else {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(
                                        isWin ? (mark == "X" ? accent : oColor) : Color.primary.opacity(0.11),
                                        lineWidth: isWin ? 1.6 : 0.9
                                    )
                            }
                            if mark == "X" {
                                Image(systemName: "xmark")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(accent.opacity(isFading ? 0.36 : 1.0))
                            } else if mark == "O" {
                                Image(systemName: "circle")
                                    .font(.system(size: 21, weight: .bold))
                                    .foregroundStyle(oColor.opacity(isFading ? 0.36 : 1.0))
                            }
                        }
                        .frame(width: 54, height: 54)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(!tappable)
                    .dotsInteractiveHover(tint: accent, cornerRadius: 10, scale: tappable ? DotsHoverTokens.buttonScale : 1.0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)

            HStack(spacing: 8) {
                if state.status == "finished" {
                    let iWon = state.winnerPeerId == link.peerId
                    Text(iWon ? LT("Победа! 🏆") : L("Победа: \(state.winnerName ?? "")", "Winner: \(state.winnerName ?? "")"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(iWon ? accent : .primary)
                    Spacer()
                    GameActionButton(title: LT("Реванш"), accent: accent) {
                        link.sendTTTRematch(gameId: gameId)
                    }
                } else {
                    let turnLabel: String = {
                        if canPlay { return LT("Твой ход") }
                        let name = state.turn == "X" ? state.xName : (state.oName ?? "O")
                        return L("Ход: \(name)", "Turn: \(name)")
                    }()
                    Text(turnLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(canPlay ? accent : .secondary)
                    Spacer()
                    if fadingIdx != nil {
                        Text(LT("Старая фишка исчезнет"))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .frame(minWidth: 204, maxWidth: 270)
    }

    private func playerBadge(symbol: String, name: String, color: Color, active: Bool) -> some View {
        HStack(spacing: 4) {
            Text(symbol)
                .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                .foregroundStyle(color)
            Text(name)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(active ? .primary : .secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(active ? color.opacity(0.18) : Color.primary.opacity(0.06)))
        .overlay(Capsule().strokeBorder(active ? color.opacity(0.65) : Color.clear, lineWidth: 0.9))
    }
}

// MARK: - 2. Rock-Paper-Scissors Card

private struct PetChatRPSCardView: View {
    let gameId: String
    let state: RPSGameState
    let accent: Color

    @ObservedObject private var link = PetLinkManager.shared

    private static let choices: [(id: String, emoji: String, label: String)] = [
        ("rock", "🪨", "Камень"),
        ("scissors", "✂️", "Ножницы"),
        ("paper", "📄", "Бумага")
    ]

    var body: some View {
        let canPick = state.canPick(peerId: link.peerId)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(LT("Камень-ножницы-бумага"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(state.p1Score) : \(state.p2Score)")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(accent.opacity(0.16)))
            }

            HStack(spacing: 8) {
                rpsSlot(
                    name: state.p1Name,
                    isMe: state.p1PeerId == link.peerId,
                    choice: state.p1Choice,
                    isWinner: state.status == "finished" && state.winnerPeerId == state.p1PeerId
                )
                rpsSlot(
                    name: state.p2Name ?? LT("Соперник"),
                    isMe: state.p2PeerId == link.peerId,
                    choice: state.p2Choice,
                    isWinner: state.status == "finished" && state.winnerPeerId == state.p2PeerId
                )
            }

            if state.status == "playing" && canPick {
                HStack(spacing: 6) {
                    ForEach(Self.choices, id: \.id) { item in
                        Button {
                            link.sendRPSPick(gameId: gameId, choice: item.id)
                        } label: {
                            VStack(spacing: 2) {
                                Text(item.emoji)
                                    .font(.system(size: 19))
                                Text(LT(item.label))
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.075)))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.9))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .dotsInteractiveHover(tint: accent, cornerRadius: 9, scale: DotsHoverTokens.buttonScale)
                    }
                }
            } else if state.status == "playing" {
                Text(LT("Ждём выбор соперника…"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    let resultText: String = {
                        if state.winnerPeerId == "draw" { return LT("Ничья!") }
                        if state.winnerPeerId == link.peerId { return LT("Победа! 🏆") }
                        let winner = (state.winnerPeerId == state.p1PeerId) ? state.p1Name : (state.p2Name ?? "")
                        return L("Победа: \(winner)", "Winner: \(winner)")
                    }()
                    Text(resultText)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(state.winnerPeerId == link.peerId ? accent : .primary)
                    Spacer()
                    GameActionButton(title: LT("Ещё раунд"), accent: accent) {
                        link.sendRPSRematch(gameId: gameId)
                    }
                }
            }
        }
        .frame(minWidth: 212, maxWidth: 270)
    }

    private func rpsSlot(name: String, isMe: Bool, choice: String?, isWinner: Bool) -> some View {
        let revealed = state.status == "finished"
        return VStack(spacing: 4) {
            Text(name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if revealed, let c = choice {
                Text(Self.emoji(for: c))
                    .font(.system(size: 24))
                Text(Self.localizedName(for: c))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
            } else if let c = choice {
                if isMe {
                    Text(Self.emoji(for: c))
                        .font(.system(size: 20))
                    Text(LT("Выбрано"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(accent)
                } else {
                    Text("✓")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.green)
                    Text(LT("Выбрано"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.green.opacity(0.9))
                }
            } else {
                Text("···")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.tertiary)
                Text(LT("Думает…"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isWinner ? accent.opacity(0.18) : Color.primary.opacity(0.055)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(isWinner ? accent.opacity(0.7) : Color.primary.opacity(0.10), lineWidth: isWinner ? 1.3 : 0.8))
    }

    private static func emoji(for choice: String) -> String {
        switch choice {
        case "rock": return "🪨"
        case "scissors": return "✂️"
        case "paper": return "📄"
        default: return "❓"
        }
    }

    private static func localizedName(for choice: String) -> String {
        switch choice {
        case "rock": return LT("Камень")
        case "scissors": return LT("Ножницы")
        case "paper": return LT("Бумага")
        default: return choice
        }
    }
}

// MARK: - 3. Decision Wheel / Coin Flip Card

private struct PetChatWheelCardView: View {
    let gameId: String
    let msgAt: TimeInterval
    let state: WheelGameState
    let accent: Color

    @ObservedObject private var link = PetLinkManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var rotationDeg: Double = 0
    @State private var isAnimating: Bool = false
    @State private var lastAnimatedSpin: Int = 0
    @State private var spinAnimTask: Task<Void, Never>?

    private static let slicePalette: [Color] = [
        Color(red: 0.35, green: 0.65, blue: 1.0),
        Color(red: 0.96, green: 0.42, blue: 0.56),
        Color(red: 0.36, green: 0.84, blue: 0.64),
        Color(red: 0.98, green: 0.72, blue: 0.30),
        Color(red: 0.68, green: 0.48, blue: 0.98),
        Color(red: 0.30, green: 0.82, blue: 0.92)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(state.wheelMode == "coin" ? LT("Монетка") : LT("Колесо выбора"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.primary)
                Spacer()
                if state.spinCount > 1 {
                    Text("#\(state.spinCount)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }

            if state.wheelMode == "coin" {
                coinBody
            } else {
                wheelBody
            }

            HStack(spacing: 8) {
                if isAnimating {
                    Text(state.wheelMode == "coin" ? LT("Летит…") : LT("Крутится…"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                } else {
                    Text("🎯 \(localizedWinnerLabel)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                }
                Spacer()
                GameActionButton(
                    title: state.wheelMode == "coin" ? LT("Бросить ещё") : LT("Крутить ещё"),
                    accent: accent
                ) {
                    link.sendWheelSpin(gameId: gameId)
                }
                .disabled(isAnimating)
            }
        }
        .frame(minWidth: 208, maxWidth: 270)
        .onAppear {
            if lastAnimatedSpin == 0 {
                let isFresh = abs(Date().timeIntervalSince1970 - msgAt) < 5.0
                lastAnimatedSpin = state.spinCount
                if isFresh && !reduceMotion {
                    triggerSpinAnimation()
                } else {
                    rotationDeg = targetLandingAngle(for: state.winnerIndex, count: state.options.count)
                }
            }
        }
        .onChange(of: state.spinCount) { _, newSpin in
            guard newSpin != lastAnimatedSpin else { return }
            lastAnimatedSpin = newSpin
            triggerSpinAnimation()
        }
        .onDisappear {
            spinAnimTask?.cancel()
            spinAnimTask = nil
        }
    }

    private var localizedWinnerLabel: String {
        if state.wheelMode == "coin" {
            return state.winnerIndex == 0 ? LT("Орёл") : LT("Решка")
        }
        return state.winnerLabel
    }

    private var coinBody: some View {
        let isHeads = state.winnerIndex == 0
        return ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: isHeads
                            ? [accent.opacity(0.85), accent.opacity(0.38)]
                            : [Color.orange.opacity(0.85), Color.yellow.opacity(0.42)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 78, height: 78)
                .overlay(
                    Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 2)
                )
                .shadow(color: (isHeads ? accent : Color.orange).opacity(0.35), radius: 8)
            VStack(spacing: 2) {
                Text(isHeads ? "🦅" : "🪙")
                    .font(.system(size: 26))
                Text(isHeads ? LT("Орёл") : LT("Решка"))
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .rotation3DEffect(.degrees(rotationDeg), axis: (x: 1, y: 0.15, z: 0))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private var wheelBody: some View {
        let count = max(1, state.options.count)
        return VStack(spacing: 6) {
            ZStack(alignment: .top) {
                Canvas { ctx, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let radius = min(size.width, size.height) / 2 - 2
                    let sliceAngle = 360.0 / Double(count)
                    for i in 0..<count {
                        let start = Angle.degrees(-90 + Double(i) * sliceAngle)
                        let end = Angle.degrees(-90 + Double(i + 1) * sliceAngle)
                        var path = Path()
                        path.move(to: center)
                        path.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
                        path.closeSubpath()
                        let color = Self.slicePalette[i % Self.slicePalette.count]
                        ctx.fill(path, with: .color(color.opacity(0.75)))
                        ctx.stroke(path, with: .color(Color.black.opacity(0.35)), lineWidth: 1.2)

                        // Draw slice index number
                        let midRad = (-90 + (Double(i) + 0.5) * sliceAngle) * .pi / 180
                        let tx = center.x + cos(midRad) * radius * 0.62
                        let ty = center.y + sin(midRad) * radius * 0.62
                        let text = Text("\(i + 1)").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundColor(.white)
                        ctx.draw(text, at: CGPoint(x: tx, y: ty))
                    }
                    let hub = Path(ellipseIn: CGRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20))
                    ctx.fill(hub, with: .color(Color(red: 0.12, green: 0.13, blue: 0.16)))
                    ctx.stroke(hub, with: .color(Color.white.opacity(0.45)), lineWidth: 1.5)
                }
                .frame(width: 124, height: 124)
                .rotationEffect(.degrees(rotationDeg))
                .padding(.top, 8)

                // Top pointer triangle
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .shadow(color: .black.opacity(0.25), radius: 2)
            }
            .frame(maxWidth: .infinity)

            // Compact numbered legend
            VStack(alignment: .leading, spacing: 3) {
                ForEach(state.options.indices, id: \.self) { i in
                    let isWinner = !isAnimating && i == state.winnerIndex
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Self.slicePalette[i % Self.slicePalette.count])
                            .frame(width: 7, height: 7)
                        Text("\(i + 1). \(state.options[i])")
                            .font(.system(size: 10.5, weight: isWinner ? .bold : .regular))
                            .foregroundStyle(isWinner ? accent : .secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func targetLandingAngle(for winnerIdx: Int, count: Int) -> Double {
        guard state.wheelMode == "wheel", count > 0 else { return 0 }
        let sliceAngle = 360.0 / Double(count)
        let raw = 360.0 - (Double(winnerIdx) + 0.5) * sliceAngle
        return raw.truncatingRemainder(dividingBy: 360.0)
    }

    private func triggerSpinAnimation() {
        PetGameSounds.spin()
        if reduceMotion {
            rotationDeg = targetLandingAngle(for: state.winnerIndex, count: state.options.count)
            isAnimating = false
            return
        }
        isAnimating = true
        let targetMod = targetLandingAngle(for: state.winnerIndex, count: state.options.count)
        let currentMod = rotationDeg.truncatingRemainder(dividingBy: 360.0)
        var delta = targetMod - currentMod
        if delta < 0 { delta += 360.0 }
        let spins = state.wheelMode == "coin" ? 4.0 : 3.0
        let finalAngle = rotationDeg + spins * 360.0 + delta

        withAnimation(.timingCurve(0.14, 0.86, 0.22, 1.0, duration: 1.2)) {
            rotationDeg = finalAngle
        }
        spinAnimTask?.cancel()
        spinAnimTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1220))
            guard !Task.isCancelled else { return }
            isAnimating = false
        }
    }
}

// MARK: - 4. Mini Battleship 6x6 Card

private struct PetChatBattleshipCardView: View {
    let gameId: String
    let state: BattleshipGameState
    let accent: Color

    @ObservedObject private var link = PetLinkManager.shared

    var body: some View {
        let myId = link.peerId
        let iAmReady = state.isPlayerReady(myId)
        let isMyTurn = (state.phase == "playing" && state.turnPeerId == myId)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(LT("Морской бой 6×6"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.primary)
                Spacer()
                if state.round > 1 {
                    Text("R\(state.round)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }

            if state.phase == "setup" {
                HStack(spacing: 6) {
                    readyPill(name: state.p1Name, ready: state.p1Ready)
                    readyPill(name: state.p2Name ?? LT("Соперник"), ready: state.p2Ready)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(LT("Твоя расстановка"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    myBoardGrid(cellSize: 24)
                }
                .frame(maxWidth: .infinity, alignment: .center)

                HStack(spacing: 8) {
                    if !iAmReady {
                        Button {
                            link.shuffleBattleshipFleet(gameId: gameId)
                        } label: {
                            Label(LT("Перемешать"), systemImage: "shuffle")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.09)))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .dotsInteractiveHover(tint: accent, cornerRadius: 8, scale: DotsHoverTokens.buttonScale)

                        Spacer()
                        GameActionButton(title: LT("Готов!"), accent: accent) {
                            link.sendBattleshipReady(gameId: gameId)
                        }
                    } else {
                        Text(LT("Ждём соперника…"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 4) {
                        Text(LT("Поле соперника"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isMyTurn ? accent : .secondary)
                        enemyBoardGrid(cellSize: 19, canShoot: isMyTurn)
                    }
                    VStack(spacing: 4) {
                        Text(LT("Твой флот"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        myBoardGrid(cellSize: 19)
                    }
                }

                HStack(spacing: 8) {
                    if state.phase == "finished" {
                        let iWon = state.winnerPeerId == myId
                        Text(iWon ? LT("Победа! 🏆") : L("Победа: \(state.winnerName ?? "")", "Winner: \(state.winnerName ?? "")"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(iWon ? accent : .primary)
                        Spacer()
                        GameActionButton(title: LT("Реванш"), accent: accent) {
                            link.sendBattleshipRematch(gameId: gameId)
                        }
                    } else {
                        Text(isMyTurn ? LT("Твой выстрел!") : LT("Ход соперника…"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isMyTurn ? accent : .secondary)
                        Spacer()
                        Text("\(state.enemyHits.count)/8")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(minWidth: 232, maxWidth: 290)
    }

    private func readyPill(name: String, ready: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(ready ? Color.green : Color.primary.opacity(0.28))
                .frame(width: 6, height: 6)
            Text(name)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.primary.opacity(0.84))
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(ready ? Color.green.opacity(0.15) : Color.primary.opacity(0.06)))
    }

    private func myBoardGrid(cellSize: CGFloat) -> some View {
        let shipSet = state.myShipCells
        let hitSet = Set(state.incomingHits)
        let missSet = Set(state.incomingMisses)
        return LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(cellSize), spacing: 2), count: BattleshipGameState.gridSize),
            spacing: 2
        ) {
            ForEach(0..<36, id: \.self) { idx in
                let isShip = shipSet.contains(idx)
                let isHit = hitSet.contains(idx)
                let isMiss = missSet.contains(idx)
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(
                            isHit
                                ? Color.red.opacity(0.62)
                                : (isShip ? accent.opacity(0.42) : Color.primary.opacity(0.065))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(isShip ? accent.opacity(0.7) : Color.primary.opacity(0.10), lineWidth: 0.7)
                        )
                    if isHit {
                        Image(systemName: "xmark")
                            .font(.system(size: cellSize * 0.45, weight: .bold))
                            .foregroundStyle(.white)
                    } else if isMiss {
                        Circle()
                            .fill(Color.primary.opacity(0.40))
                            .frame(width: 4, height: 4)
                    }
                }
                .frame(width: cellSize, height: cellSize)
            }
        }
    }

    private func enemyBoardGrid(cellSize: CGFloat, canShoot: Bool) -> some View {
        let hitSet = Set(state.enemyHits)
        let missSet = Set(state.enemyMisses)
        let sunkSet = Set(state.enemySunkCells)
        let revealSet = Set(state.enemyRevealedShips)
        return LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(cellSize), spacing: 2), count: BattleshipGameState.gridSize),
            spacing: 2
        ) {
            ForEach(0..<36, id: \.self) { idx in
                let isHit = hitSet.contains(idx)
                let isMiss = missSet.contains(idx)
                let isSunk = sunkSet.contains(idx)
                let isRevealed = !isHit && revealSet.contains(idx)
                let isPending = (state.pendingFireCell == idx)
                let tappable = canShoot && !isHit && !isMiss && state.pendingFireCell == nil

                Button {
                    link.sendBattleshipFire(gameId: gameId, cell: idx)
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(
                                isSunk
                                    ? Color.red.opacity(0.72)
                                    : (isHit
                                        ? Color.orange.opacity(0.65)
                                        : (isRevealed
                                            ? accent.opacity(0.28)
                                            : Color.primary.opacity(tappable ? 0.10 : 0.055)))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(
                                        isPending
                                            ? accent
                                            : (isSunk ? Color.red : (isRevealed ? accent.opacity(0.65) : Color.primary.opacity(0.10))),
                                        lineWidth: isPending ? 1.2 : 0.7
                                    )
                            )
                        if isHit {
                            Image(systemName: isSunk ? "flame.fill" : "xmark")
                                .font(.system(size: cellSize * 0.45, weight: .bold))
                                .foregroundStyle(.white)
                        } else if isMiss {
                            Circle()
                                .fill(Color.primary.opacity(0.40))
                                .frame(width: 4, height: 4)
                        }
                    }
                    .frame(width: cellSize, height: cellSize)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(!tappable)
                .dotsInteractiveHover(tint: accent, cornerRadius: 8, scale: tappable ? DotsHoverTokens.buttonScale : 1.0)
            }
        }
    }
}

// MARK: - Shared Action Button

private struct GameActionButton: View {
    let title: String
    let accent: Color
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(colorScheme == .dark ? Color.black.opacity(0.88) : Color.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(accent))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .dotsInteractiveHover(tint: accent, scale: DotsHoverTokens.buttonScale, isCapsule: true)
    }
}
