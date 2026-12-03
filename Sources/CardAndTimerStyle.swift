import AppKit
import SwiftUI

/// Shared "visor glass" material: the same glossy black glass as Dots' face visor.
struct VisorGlass<S: Shape>: View {
    let shape: S
    let accent: Color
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
            RadialGradient(colors: [accent.opacity(0.12), .clear],
                           center: .topLeading, startRadius: 2, endRadius: 170)
            LinearGradient(colors: [Color.white.opacity(0.11), Color.white.opacity(0.02), .clear],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45))
        }
        .clipShape(shape)
        .overlay(
            shape.stroke(LinearGradient(colors: [Color.white.opacity(0.28), accent.opacity(0.24), Color.white.opacity(0.06)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing),
                         lineWidth: 0.8)
                .allowsHitTesting(false)
        )
    }
}

private let cardInk = Color(red: 0.96, green: 0.97, blue: 0.99)
private let cardMuted = Color(red: 0.68, green: 0.71, blue: 0.78)

/// Hover-only speak / copy / close buttons. Positions match `CardHost.speakRect` / `copyRect` / `closeRect` (22 pt circles, 4 pt gap).
struct CardActionButtons: View {
    @ObservedObject var motion: ResultCardMotion
    let isSpeakingThis: Bool
    let visible: Bool

    var body: some View {
        HStack(spacing: 4) {
            if motion.canSpeak {
                Image(systemName: isSpeakingThis ? "stop.fill" : "speaker.wave.2")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isSpeakingThis ? Color(red: 0.42, green: 0.95, blue: 0.76) : (motion.speakHovering ? cardInk : cardMuted))
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(motion.speakHovering || isSpeakingThis ? 0.17 : 0.08), in: Circle())
                    .accessibilityLabel(isSpeakingThis ? "Остановить озвучку" : "Озвучить")
            }
            Image(systemName: motion.copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(motion.copied ? Color(red: 0.42, green: 0.95, blue: 0.76) : (motion.copyHovering ? cardInk : cardMuted))
                .frame(width: 22, height: 22)
                .background(Color.white.opacity(motion.copyHovering ? 0.17 : 0.08), in: Circle())
                .accessibilityLabel("Копировать")
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(motion.closeHovering ? cardInk : cardMuted)
                .frame(width: 22, height: 22)
                .background(Color.white.opacity(motion.closeHovering ? 0.17 : 0.08), in: Circle())
                .accessibilityLabel("Закрыть")
        }
        .opacity(visible ? 1 : 0)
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
    @ObservedObject var motion: ResultCardMotion
    @ObservedObject private var tts = VoiceTTSManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String { style == .note ? CompanionBranding.name().uppercased() : style.label }
    private var stamp: String {
        guard let postedAt, Date().timeIntervalSince(postedAt) > 50 else { return "сейчас" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.unitsStyle = .short
        return f.localizedString(for: postedAt, relativeTo: Date())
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
                Text(stamp)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(cardMuted.opacity(0.8))
                    .opacity(showActions ? 0 : 1)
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
    @ObservedObject var motion: ResultCardMotion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drained = false

    var body: some View {
        let shape = SpeechBubbleShape(tail: motion.tail)
        VStack(alignment: .leading, spacing: 7) {
            CardHeaderRow(style: style, accent: accent, postedAt: postedAt, motion: motion)
            Text(verbatim: text)
                .font(.system(size: 13.5, weight: .medium, design: .rounded))
                .foregroundStyle(cardInk)
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, lifetime == nil ? 12 : 16)
        .frame(width: width)
        .overlay(alignment: .bottomLeading) {
            if let lifetime {
                GeometryReader { g in
                    Capsule()
                        .fill(accent.opacity(0.75))
                        .frame(width: drained ? 0 : g.size.width, height: 2)
                        .shadow(color: accent.opacity(0.6), radius: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 16)
                .padding(.bottom, 7)
                .onAppear { withAnimation(.linear(duration: lifetime)) { drained = true } }
                .allowsHitTesting(false)
            }
        }
        .padding(motion.tail.pointsDown ? .bottom : .top, resultTailHeight)
        .background(VisorGlass(shape: shape, accent: accent))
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
