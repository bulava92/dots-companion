import AppKit
import SwiftUI

/// Shared "visor glass" material: the same glossy black glass as Dots' face visor.
struct VisorGlass<S: Shape>: View {
    let shape: S
    let accent: Color
    var emphasized: Bool = false
    var body: some View {
        ZStack {
            if ProcessInfo.processInfo.environment["ALYA_RESULT_TEST_PNG"] == nil {
                ResultVibrancy()
            } else {
                Color(red: 0.07, green: 0.075, blue: 0.095)
            }
            LinearGradient(colors: [Color(red: 0.10, green: 0.11, blue: 0.14).opacity(0.80),
                                    Color(red: 0.03, green: 0.035, blue: 0.05).opacity(0.90)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [accent.opacity(emphasized ? 0.24 : 0.12), .clear],
                           center: .topLeading, startRadius: 2, endRadius: emphasized ? 210 : 170)
            LinearGradient(colors: [Color.white.opacity(0.11), Color.white.opacity(0.02), .clear],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45))
        }
        .clipShape(shape)
        .overlay(
            shape.stroke(
                emphasized
                    ? LinearGradient(colors: [accent.opacity(0.76), Color.white.opacity(0.32), accent.opacity(0.28)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
                    : LinearGradient(colors: [Color.white.opacity(0.28), accent.opacity(0.24), Color.white.opacity(0.06)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: emphasized ? 1.15 : 0.8
            )
            .shadow(color: emphasized ? accent.opacity(0.35) : .clear, radius: emphasized ? 3 : 0)
            .allowsHitTesting(false)
        )
    }
}

private let cardInk = Color(red: 0.96, green: 0.97, blue: 0.99)
private let cardMuted = Color(red: 0.68, green: 0.71, blue: 0.78)
private let cardMint = Color(red: 0.42, green: 0.95, blue: 0.76)

/// Circular visor HUD button with luminous hover ring and subtle scale.
struct HudCircleButton: View {
    let systemName: String
    let tint: Color
    let size: CGFloat
    let iconSize: CGFloat
    let iconWeight: Font.Weight
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    init(
        systemName: String,
        tint: Color,
        size: CGFloat = 20,
        iconSize: CGFloat = 8.5,
        iconWeight: Font.Weight = .bold,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.tint = tint
        self.size = size
        self.iconSize = iconSize
        self.iconWeight = iconWeight
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: iconWeight))
                .foregroundStyle(hovered ? Color.white : tint)
                .frame(width: size, height: size)
                .background {
                    Circle()
                        .fill(Color.white.opacity(hovered ? 0.22 : 0.11))
                        .overlay(Circle().fill(tint.opacity(hovered ? 0.28 : 0)))
                }
                .overlay(
                    Circle().stroke(tint.opacity(hovered ? 0.80 : 0.12), lineWidth: 1)
                )
                .shadow(color: tint.opacity(hovered ? 0.55 : 0), radius: 4.5)
                .scaleEffect(hovered && !reduceMotion ? 1.08 : 1.0)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                hovered = inside
            }
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear {
            if hovered {
                hovered = false
                NSCursor.pop()
            }
        }
    }
}

/// Hover-only speak / copy / close buttons. Positions match `CardHost.speakRect` / `copyRect` / `closeRect` (22 pt circles, 4 pt gap).
struct CardActionButtons: View {
    @ObservedObject var motion: ResultCardMotion
    @ObservedObject private var loc = AppLocalization.shared
    let isSpeakingThis: Bool
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    private func circleGlyph(
        systemName: String,
        hovered: Bool,
        active: Bool = false,
        activeTint: Color = cardMint,
        label: String
    ) -> some View {
        let glowTint = active ? activeTint : Color.white
        Image(systemName: systemName)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(active ? activeTint : (hovered ? cardInk : cardMuted))
            .frame(width: 22, height: 22)
            .background {
                Circle()
                    .fill(Color.white.opacity(hovered ? 0.24 : (active ? 0.16 : 0.08)))
                    .overlay(Circle().fill(glowTint.opacity(hovered ? (active ? 0.22 : 0.10) : (active ? 0.12 : 0))))
            }
            .overlay(
                Circle().stroke(glowTint.opacity(hovered ? 0.70 : (active ? 0.45 : 0.08)), lineWidth: 0.9)
            )
            .shadow(color: glowTint.opacity(hovered ? 0.45 : (active ? 0.30 : 0)), radius: 4)
            .scaleEffect(hovered && !reduceMotion ? 1.08 : 1.0)
            .accessibilityLabel(label)
    }

    var body: some View {
        HStack(spacing: 4) {
            if motion.canSpeak {
                circleGlyph(
                    systemName: isSpeakingThis ? "stop.fill" : "speaker.wave.2",
                    hovered: motion.speakHovering,
                    active: isSpeakingThis,
                    label: isSpeakingThis ? LT("Остановить озвучку") : LT("Озвучить")
                )
            }
            circleGlyph(
                systemName: motion.copied ? "checkmark" : "doc.on.doc",
                hovered: motion.copyHovering,
                active: motion.copied,
                label: LT("Копировать")
            )
            circleGlyph(
                systemName: "xmark",
                hovered: motion.closeHovering,
                label: LT("Закрыть")
            )
        }
        .opacity(visible ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: motion.speakHovering)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: motion.copyHovering)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: motion.closeHovering)
    }
}

/// Entrance spring from the tail side, towards the mascot (critically damped so it never overshoots window bounds).
struct CardEntrance: ViewModifier {
    let tail: ResultTail
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    func body(content: Content) -> some View {
        let shown = appeared || reduceMotion
        content
            .scaleEffect(shown ? 1 : 0.92,
                         anchor: UnitPoint(x: width > 0 ? tail.x / width : 0.5, y: tail.pointsDown ? 1 : 0))
            .opacity(shown ? 1 : 0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.spring(response: 0.26, dampingFraction: 0.96)) { appeared = true }
            }
    }
}

/// Shared header row for all 5 card styles (icon, title, relative stamp / hover action buttons).
struct CardHeaderRow: View {
    let style: CardStyle
    let accent: Color
    let postedAt: Date?
    var senderName: String? = nil
    @ObservedObject var motion: ResultCardMotion
    @ObservedObject private var tts = VoiceTTSManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String {
        if let senderName, !senderName.isEmpty {
            return senderName.uppercased()
        }
        return style == .note ? CompanionBranding.name().uppercased() : style.label
    }
    private func stamp(at now: Date) -> String {
        guard let postedAt, now.timeIntervalSince(postedAt) > 50 else { return LT("сейчас") }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.unitsStyle = .short
        return f.localizedString(for: postedAt, relativeTo: now)
    }
    private var isSpeakingThis: Bool {
        guard let t = motion.speakTextValue else { return false }
        return (tts.isSpeaking || tts.isLoading) && tts.activeText == t
    }
    private var showActions: Bool {
        motion.cardHovering || motion.copied || isSpeakingThis
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: style.icon)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(accent)
                .frame(width: 18, height: 18)
                .background(accent.opacity(0.16), in: Circle())
                .shadow(color: accent.opacity(0.55), radius: 4)
            Text(title)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(1.3)
                .foregroundStyle(cardInk.opacity(0.74))
                .lineLimit(1)
            Spacer(minLength: 4)
            ZStack(alignment: .trailing) {
                TimelineView(.periodic(from: postedAt ?? Date(), by: 30)) { ctx in
                    Text(stamp(at: ctx.date))
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(cardMuted.opacity(0.8))
                        .opacity(showActions ? 0 : 1)
                }
                CardActionButtons(motion: motion, isSpeakingThis: isSpeakingThis, visible: showActions)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: showActions)
        }
        .frame(height: 22)
    }
}

/// Note / praise / reminder / important card.
struct NoteCardView: View {
    let text: String
    let width: CGFloat
    let style: CardStyle
    let accent: Color
    let lifetime: Double?
    let postedAt: Date?
    var senderName: String? = nil
    var showReplyButton: Bool = false
    @ObservedObject var motion: ResultCardMotion
    @ObservedObject private var loc = AppLocalization.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var remainingFraction: CGFloat = 1.0

    var body: some View {
        let shape = SpeechBubbleShape(tail: motion.tail)
        VStack(alignment: .leading, spacing: 7) {
            CardHeaderRow(style: style, accent: accent, postedAt: postedAt, senderName: senderName, motion: motion)
            Text(verbatim: text)
                .font(.system(size: 13.5, weight: .medium, design: .rounded))
                .foregroundStyle(cardInk)
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if showReplyButton {
                HStack(spacing: 6) {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(LT("Ответить"))
                        .font(.system(size: 11.5, weight: .medium))
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .foregroundStyle(motion.hovering || motion.pressing ? Color.white : cardInk)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accent.opacity(motion.pressing ? 0.30 : motion.hovering ? 0.22 : 0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(accent.opacity(motion.hovering || motion.pressing ? 0.8 : 0.35), lineWidth: 0.9)
                )
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, lifetime == nil ? 12 : 16)
        .frame(width: width)
        .overlay(alignment: .bottomLeading) {
            if let lifetime, lifetime > 0 {
                GeometryReader { g in
                    Capsule()
                        .fill(accent.opacity(0.75))
                        .frame(width: max(0, g.size.width * remainingFraction), height: 2)
                        .shadow(color: accent.opacity(0.6), radius: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 16)
                .padding(.bottom, 7)
                .task(id: motion.cardHovering) {
                    guard !motion.cardHovering else { return }
                    let step: Double = 0.05
                    while !Task.isCancelled && remainingFraction > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
                        guard !Task.isCancelled, !motion.cardHovering else { break }
                        withAnimation(.linear(duration: step)) {
                            remainingFraction = max(0, remainingFraction - CGFloat(step / lifetime))
                        }
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .padding(motion.tail.pointsDown ? .bottom : .top, resultTailHeight)
        .background(VisorGlass(shape: shape, accent: accent, emphasized: style == .important))
        .modifier(CardEntrance(tail: motion.tail, width: width))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: motion.cardHovering)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: motion.copyHovering)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: motion.closeHovering)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: motion.copied)
    }
}

/// Soft expanding ring for the last minute of a Pomodoro phase.
struct PomodoroPulseRing: View {
    let color: Color
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
            Circle()
                .stroke(color.opacity(0.55 * (1 - t)), lineWidth: 1.4)
                .scaleEffect(1 + 0.45 * t)
        }
        .allowsHitTesting(false)
    }
}
