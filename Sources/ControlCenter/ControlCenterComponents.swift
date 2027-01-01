import AppKit
import SwiftUI

// MARK: - Shared Design System Components

struct PageHeader: View {
    let title: String
    let subtitle: String
    var trailing: AnyView? = nil

    var body: some View {
        if !subtitle.isEmpty || trailing != nil {
            HStack(alignment: .center, spacing: 12) {
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let trailing { trailing }
            }
            .padding(.bottom, 2)
        }
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var trailing: AnyView? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let trailing { trailing }
            }
            content()
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.76))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.13), Color.primary.opacity(0.055)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
    }
}

struct SwitchRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    @Environment(\.controlAccent) private var accent

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(accent)
        }
    }
}

struct NestedOptionContainer<Content: View>: View {
    @Environment(\.controlAccent) private var accent
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 10) {
            Capsule()
                .fill(accent.opacity(0.45))
                .frame(width: 2.5)
                .padding(.vertical, 2)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.038))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.065), lineWidth: 1)
        )
        .padding(.leading, 4)
        .padding(.top, -2)
    }
}

struct CompactSegmentedPicker<Option: Hashable & Identifiable>: View {
    let options: [Option]
    let titleFor: (Option) -> String
    @Binding var selection: Option
    @Environment(\.controlAccent) private var accent

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options) { opt in
                let isSelected = selection == opt
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        selection = opt
                    }
                } label: {
                    Text(titleFor(opt))
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? accent : .secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? accent.opacity(0.18) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(isSelected ? accent.opacity(0.45) : Color.clear, lineWidth: 1)
                        )
                        .dotsInteractiveHover(tint: accent, cornerRadius: 7, scale: DotsHoverTokens.buttonScale)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}

private struct ControlAccentKey: EnvironmentKey {
    static let defaultValue: Color = .accentColor
}

extension EnvironmentValues {
    var controlAccent: Color {
        get { self[ControlAccentKey.self] }
        set { self[ControlAccentKey.self] = newValue }
    }
}

struct PillButton: View {
    let title: String
    var symbol: String? = nil
    var active: Bool = false
    var tint: Color = .accentColor
    var compact: Bool = false
    var fullWidth: Bool = false
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: compact ? 11 : 12, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, compact ? 10 : 12)
            .padding(.vertical, compact ? 6 : 7)
            .fixedSize(horizontal: !fullWidth, vertical: false)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        active
                            ? tint.opacity(hovered ? 0.30 : 0.22)
                            : (hovered ? tint.opacity(0.14) : Color.primary.opacity(0.055))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        active
                            ? tint.opacity(hovered ? 0.90 : 0.75)
                            : (hovered ? tint.opacity(0.50) : Color.primary.opacity(0.08)),
                        lineWidth: 1
                    )
            )
            .foregroundStyle(active || hovered ? tint : .primary)
            .scaleEffect(hovered && !reduceMotion ? 1.02 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { inside in
            if inside && DotsScrollCoordinator.scrolling { return }
            hovered = inside
            DotsScrollCoordinator.setPointer(inside)
        }
        .onDisappear { if hovered { hovered = false; DotsScrollCoordinator.setPointer(false) } }
    }
}

struct InfoChip: View {
    let symbol: String
    let text: String
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
    }
}

struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineH: CGFloat = 0
        var totalW: CGFloat = 0
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW {
                x = 0
                y += lineH + lineSpacing
                lineH = 0
            }
            totalW = max(totalW, x + sz.width)
            x += sz.width + spacing
            lineH = max(lineH, sz.height)
        }
        return CGSize(width: proposal.width ?? totalW, height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineH: CGFloat = 0
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX {
                x = bounds.minX
                y += lineH + lineSpacing
                lineH = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            lineH = max(lineH, sz.height)
        }
    }
}

private struct StatusTile: View {
    let icon: String
    let title: String
    let value: String
    let tint: Color
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(tint.opacity(0.16))
                        .frame(width: 34, height: 34)
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(value)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .dotsInteractiveHover(tint: tint == .secondary ? .accentColor : tint, cornerRadius: 12, scale: DotsHoverTokens.tileScale)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }
}

// MARK: - 1. Overview Tab

struct OverviewTabView: View {
    @ObservedObject var model: ControlCenterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: LT("Обзор"),
                subtitle: LT("Все статусы, анимации и последние карточки в одном месте"),
                trailing: AnyView(
                    HStack(spacing: 8) {
                        PillButton(
                            title: model.companion.micMuted ? LT("Микрофон выкл") : LT("Микрофон"),
                            symbol: model.companion.micMuted ? "mic.slash.fill" : "mic.fill",
                            active: model.companion.micMuted,
                            tint: .red,
                            compact: true
                        ) {
                            model.toggleMicMute()
                        }
                        if model.companion.isWorking {
                            PillButton(title: LT("Сбросить «В работе»"), symbol: "stop.circle", active: true, tint: .orange, compact: true) {
                                model.stopWorking()
                            }
                        }
                        PillButton(title: LT("Обновить"), symbol: "arrow.clockwise", compact: true) {
                            model.utilities.refreshAll()
                            model.syncFromDelegate()
                        }
                    }
                )
            )

            ChipFlowLayout(spacing: 8, lineSpacing: 6) {
                InfoChip(
                    symbol: model.healthMonitor.networkOnline ? "wifi" : "wifi.slash",
                    text: model.healthMonitor.networkOnline ? LT("Сеть: ОК") : LT("Нет сети"),
                    tint: model.healthMonitor.networkOnline ? .green : .red
                )
                InfoChip(
                    symbol: model.healthMonitor.vpnActive ? "lock.shield.fill" : "shield",
                    text: model.healthMonitor.vpnActive ? LT("VPN: активен") : LT("VPN: выкл"),
                    tint: model.healthMonitor.vpnActive ? .green : .secondary
                )
                InfoChip(
                    symbol: model.companion.micMuted ? "mic.slash.fill" : "mic",
                    text: model.companion.micMuted ? LT("Микрофон: MUTE") : LT("Микрофон: вкл"),
                    tint: model.companion.micMuted ? .red : .secondary
                )
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                StatusTile(
                    icon: "sparkles",
                    title: model.companionName,
                    value: model.companion.isWorking ? LT("В работе") : (model.companion.active ? LT("На экране") : LT("Скрыт")),
                    tint: model.companion.isWorking ? .orange : (model.companion.active ? .green : .secondary)
                ) { model.selectedTab = .appearance }

                StatusTile(
                    icon: "timer",
                    title: LT("Помодоро"),
                    value: model.pomodoro.isActive ? "\(model.pomodoro.phase.shortLabel) • \(model.pomodoro.formattedTime)" : "\(model.pomodoro.config.workMinutes)/\(model.pomodoro.config.breakMinutes) \(LT("мин"))",
                    tint: model.pomodoro.isActive ? model.pomodoro.phase.accentColor : .secondary
                ) { model.selectedTab = .pomodoro }

                if model.lidAwakeModuleEnabled {
                    StatusTile(
                        icon: "laptopcomputer",
                        title: "Lid Awake",
                        value: model.utilities.lidAwake.shortStatusLabel,
                        tint: model.utilities.lidAwake.isEnabled ? .green : .secondary
                    ) {
                        model.macUtilitiesSection = .lidAwake
                        model.selectedTab = .macUtilities
                    }
                }

                if model.magSafeModuleEnabled {
                    StatusTile(
                        icon: "bolt.circle",
                        title: "MagSafe LED",
                        value: model.utilities.magSafe.shortStatusLabel,
                        tint: model.utilities.magSafe.currentMode.tintColor
                    ) {
                        model.macUtilitiesSection = .magSafe
                        model.selectedTab = .macUtilities
                    }
                }

                if model.petLink.enabled {
                    StatusTile(
                        icon: "bubble.left.and.bubble.right",
                        title: LT("Питомцы"),
                        value: model.petLink.isConnected ? L("Онлайн (\(model.petLink.peers.count))", "Online (\(model.petLink.peers.count))") : model.petLink.status.label,
                        tint: model.petLink.status.color
                    ) { model.selectedTab = .petLink }
                }
            }

            SectionCard(
                title: L("История карточек (\(model.cardHistory.count))", "Card History (\(model.cardHistory.count))"),
                trailing: model.cardHistory.isEmpty ? nil : AnyView(
                    PillButton(title: LT("Очистить"), compact: true) { model.clearHistory() }
                )
            ) {
                if model.cardHistory.isEmpty {
                    Text(LT("Карточек пока не было"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 5) {
                        ForEach(Array(model.cardHistory.prefix(6)), id: \.id) { card in
                            Button {
                                model.reopenCard(card)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "text.bubble")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                    Text(card.text.replacingOccurrences(of: "\n", with: " "))
                                        .font(.system(size: 12))
                                        .lineLimit(1)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text(Self.timeFormatter.string(from: card.at))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.primary.opacity(0.045))
                                )
                                .dotsInteractiveHover(tint: model.eyeColor.swiftUIColor, cornerRadius: 8, scale: DotsHoverTokens.tileScale)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

