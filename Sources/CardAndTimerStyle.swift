import AppKit
import SwiftUI

/// Visual theme for reaction cards and semantic card categories.
struct ReactionCardTheme {
    let effect: String
    let accent: Color
    let secondary: Color
    let symbol: String
    let titleRu: String
    let titleEn: String

    var localizedTitle: String { L(titleRu, titleEn) }

    static func forEffect(_ raw: String?, fallbackText: String? = nil, allowBareTitle: Bool = false) -> ReactionCardTheme? {
        let resolved: String? = {
            if let raw, !raw.isEmpty { return raw }
            guard let t = fallbackText?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            let lower = t.lowercased()
            let suffix: String?
            if let r = lower.range(of: "прислал реакцию:") { suffix = String(lower[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) }
            else if let r = lower.range(of: "sent a reaction:") { suffix = String(lower[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) }
            else if allowBareTitle { suffix = lower }
            else { suffix = nil }
            guard let s = suffix, !s.isEmpty else { return nil }
            if s.contains("сердеч") || s.contains("heart") { return "heart" }
            if s.contains("подмиг") || s.contains("wink") { return "wink" }
            if s.contains("помах") || s.contains("wave") { return "wave" }
            if s.contains("попрыг") || s.contains("hop") { return "hop" }
            if s.contains("поглад") || s.contains("pet") { return "pet" }
            if s.contains("сон") || s.contains("doze") || s.contains("sleep") { return "doze" }
            if s.contains("кофе") || s.contains("coffee") { return "coffee" }
            if s.contains("комет") || s.contains("comet") { return "comet" }
            if s.contains("конфетт") || s.contains("confetti") { return "confetti" }
            return nil
        }()
        guard let key = resolved, !key.isEmpty else { return nil }
        switch key {
        case "heart":
            return .init(effect: key, accent: Color(red: 1.0, green: 0.34, blue: 0.56), secondary: Color(red: 1.0, green: 0.56, blue: 0.74), symbol: "heart.fill", titleRu: "Сердечки", titleEn: "Hearts")
        case "wink":
            return .init(effect: key, accent: Color(red: 1.0, green: 0.72, blue: 0.30), secondary: Color(red: 1.0, green: 0.86, blue: 0.48), symbol: "eye.fill", titleRu: "Подмигнуть", titleEn: "Wink")
        case "wave":
            return .init(effect: key, accent: Color(red: 0.30, green: 0.76, blue: 1.0), secondary: Color(red: 0.49, green: 0.85, blue: 1.0), symbol: "hand.wave.fill", titleRu: "Помахать", titleEn: "Wave")
        case "hop":
            return .init(effect: key, accent: Color(red: 0.29, green: 0.87, blue: 0.50), secondary: Color(red: 0.53, green: 0.94, blue: 0.67), symbol: "arrow.up.circle.fill", titleRu: "Попрыгать", titleEn: "Hop")
        case "pet":
            return .init(effect: key, accent: Color(red: 0.96, green: 0.45, blue: 0.71), secondary: Color(red: 0.75, green: 0.52, blue: 0.99), symbol: "sparkles", titleRu: "Погладить", titleEn: "Pet")
        case "doze":
            return .init(effect: key, accent: Color(red: 0.51, green: 0.55, blue: 0.97), secondary: Color(red: 0.65, green: 0.71, blue: 0.99), symbol: "moon.zzz.fill", titleRu: "Сон", titleEn: "Doze")
        case "coffee":
            return .init(effect: key, accent: Color(red: 0.85, green: 0.54, blue: 0.31), secondary: Color(red: 0.96, green: 0.73, blue: 0.44), symbol: "cup.and.saucer.fill", titleRu: "Кофе", titleEn: "Coffee")
        case "comet":
            return .init(effect: key, accent: Color(red: 0.22, green: 0.74, blue: 0.97), secondary: Color(red: 0.65, green: 0.55, blue: 0.98), symbol: "wand.and.stars", titleRu: "Комета", titleEn: "Comet")
        case "confetti":
            return .init(effect: key, accent: Color(red: 0.98, green: 0.44, blue: 0.52), secondary: Color(red: 0.98, green: 0.75, blue: 0.14), symbol: "party.popper.fill", titleRu: "Конфетти", titleEn: "Confetti")
        default:
            return nil
        }
    }

    func cleanedBody(from rawText: String) -> (primary: String, subtitle: String?) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let stripped: String
        if let r = lower.range(of: "прислал реакцию:") {
            stripped = String(trimmed[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let r = lower.range(of: "sent a reaction:") {
            stripped = String(trimmed[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            stripped = trimmed
        }
        let targetTitle = localizedTitle
        if stripped.isEmpty || stripped.caseInsensitiveCompare(targetTitle) == .orderedSame || stripped.caseInsensitiveCompare(titleRu) == .orderedSame || stripped.caseInsensitiveCompare(titleEn) == .orderedSame || stripped.caseInsensitiveCompare(effect) == .orderedSame {
            return (targetTitle, LT("Реакция"))
        }
        return (stripped, targetTitle)
    }
}

struct CardVisualPreset {
    let title: String
    let icon: String
    let accent: Color
    let cleanedText: String

    static func isPeerContent(text: String, reactionEffect: String?, senderName: String?) -> Bool {
        if let senderName, !senderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if ReactionCardTheme.forEffect(reactionEffect, fallbackText: text) != nil { return true }
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("прислал ") || lower.hasPrefix("sent a ") || lower.hasPrefix("sent an ")
            || lower.hasPrefix("картинка (сохранена") || lower.hasPrefix("image (saved")
            || lower.contains("сохранён в загрузки") || lower.contains("сохранён в папку загрузок")
            || lower.contains("saved to downloads")
    }

    static func resolve(style: CardStyle, baseAccent: Color, text: String, senderName: String?, fromPeer: Bool) -> CardVisualPreset {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        // Pomodoro
        if lower.contains("перерыв окончен") || lower.contains("break is over") || lower.contains("break's over") {
            return .init(title: LT("Помодоро"), icon: "timer", accent: Color(red: 0.98, green: 0.46, blue: 0.50), cleanedText: trimmed)
        }
        if lower.hasPrefix("период ") || lower.hasPrefix("session ") || lower.hasPrefix("period ") || lower.contains("большой перерыв") || lower.contains("long break") {
            return .init(title: LT("Помодоро"), icon: "cup.and.saucer.fill", accent: Color(red: 0.36, green: 0.92, blue: 0.68), cleanedText: trimmed)
        }
        // Quick timer
        if lower.hasPrefix("время вышло") || lower.hasPrefix("time's up") || lower.contains("быстрый таймер") || lower.contains("quick timer") {
            return .init(title: LT("Таймер"), icon: "alarm.fill", accent: Color(red: 1.0, green: 0.72, blue: 0.30), cleanedText: trimmed)
        }
        // Pocket / Shelf / OCR
        if lower.hasPrefix("поймала ") || lower.hasPrefix("сохранила в кармашек") || lower.hasPrefix("caught ") || lower.hasPrefix("saved to pocket") || lower.hasPrefix("saved image") || lower.hasPrefix("ocr скопирован") || lower.hasPrefix("ocr copied") {
            return .init(title: LT("Кармашек"), icon: "tray.and.arrow.down.fill", accent: Color(red: 0.68, green: 0.58, blue: 1.0), cleanedText: trimmed)
        }
        // Outgoing sent via mascot
        if !fromPeer && (lower.hasPrefix("отправила ") || lower.hasPrefix("sent ")) {
            return .init(title: LT("Отправлено"), icon: "paperplane.fill", accent: Color(red: 0.34, green: 0.78, blue: 1.0), cleanedText: trimmed)
        }
        // Incoming image (old or new text)
        if lower.hasPrefix("прислал картинку") || lower.hasPrefix("sent an image") || lower.hasPrefix("картинка (сохранена") || lower.hasPrefix("image (saved") {
            let clean: String
            if let r = lower.range(of: "прислал картинку:") { clean = String(trimmed[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) }
            else if let r = lower.range(of: "sent an image:") { clean = String(trimmed[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) }
            else if lower.hasPrefix("прислал картинку") { clean = LT("Картинка (сохранена в Загрузки)") }
            else if lower.hasPrefix("sent an image") { clean = LT("Image (saved to Downloads)") }
            else { clean = trimmed }
            return .init(title: LT("Картинка"), icon: "photo.fill", accent: Color(red: 0.38, green: 0.68, blue: 1.0), cleanedText: clean)
        }
        // Incoming file (old or new text)
        if lower.hasPrefix("прислал файл:") || lower.hasPrefix("sent a file:") || lower.contains("сохранён в загрузки") || lower.contains("сохранён в папку загрузок") || lower.contains("saved to downloads") {
            let clean: String
            if let r = lower.range(of: "прислал файл:") { clean = String(trimmed[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) }
            else if let r = lower.range(of: "sent a file:") { clean = String(trimmed[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) }
            else { clean = trimmed }
            return .init(title: LT("Файл"), icon: "doc.fill", accent: Color(red: 0.24, green: 0.85, blue: 0.76), cleanedText: clean)
        }
        // Incoming peer chat message
        if fromPeer || (senderName != nil && !senderName!.isEmpty) {
            let icon = style == .important ? "exclamationmark.circle.fill" : (style == .reminder ? "clock.fill" : "bubble.left.fill")
            return .init(title: LT("Сообщение"), icon: icon, accent: baseAccent, cleanedText: trimmed)
        }
        let defaultTitle: String = {
            switch style {
            case .note: return CompanionBranding.name()
            case .praise: return LT("Здорово")
            case .reminder: return LT("Напоминание")
            case .important: return LT("Важно")
            case .result: return LT("Готово")
            }
        }()
        return .init(title: defaultTitle, icon: style.icon, accent: baseAccent, cleanedText: trimmed)
    }
}

/// Shared "visor glass" material: the same glossy black glass as Dots' face visor.
struct VisorGlass<S: Shape>: View {
    let shape: S
    let accent: Color
    var secondaryAccent: Color? = nil
    var emphasized: Bool = false
    var body: some View {
        ZStack {
            if ProcessInfo.processInfo.environment["ALYA_RESULT_TEST_PNG"] == nil {
                ResultVibrancy()
            } else {
                Color(red: 0.06, green: 0.065, blue: 0.085)
            }
            LinearGradient(colors: [Color(red: 0.09, green: 0.10, blue: 0.13).opacity(0.86),
                                    Color(red: 0.03, green: 0.035, blue: 0.05).opacity(0.94)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [accent.opacity(emphasized ? 0.24 : 0.13), .clear],
                           center: UnitPoint(x: 0.12, y: 0.30), startRadius: 2, endRadius: emphasized ? 190 : 160)
            if let secondaryAccent {
                RadialGradient(colors: [secondaryAccent.opacity(0.11), .clear],
                               center: .bottomTrailing, startRadius: 2, endRadius: 150)
            }
            LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.02), .clear],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.42))
        }
        .clipShape(shape)
        .overlay(
            shape.stroke(
                emphasized
                    ? LinearGradient(colors: [accent.opacity(0.72), Color.white.opacity(0.24), accent.opacity(0.26)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
                    : LinearGradient(colors: [Color.white.opacity(0.24), accent.opacity(0.24), Color.white.opacity(0.06)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: emphasized ? 1.1 : 0.8
            )
            .shadow(color: emphasized ? accent.opacity(0.32) : .clear, radius: emphasized ? 3 : 0)
            .allowsHitTesting(false)
        )
    }
}

let cardInk = Color(red: 0.96, green: 0.97, blue: 0.99)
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
                .scaleEffect(hovered && !reduceMotion ? DotsHoverTokens.iconScale : 1.0)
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
    var accent: Color = cardMint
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
            .scaleEffect(hovered && !reduceMotion ? DotsHoverTokens.iconScale : 1.0)
            .accessibilityLabel(label)
    }

    var body: some View {
        HStack(spacing: 4) {
            if motion.canReply {
                circleGlyph(
                    systemName: "arrowshape.turn.up.left.fill",
                    hovered: motion.hovering || motion.pressing,
                    active: motion.replyOpen || motion.hovering || motion.pressing,
                    activeTint: accent,
                    label: LT("Ответить")
                )
            }
            if motion.canOpenChat {
                circleGlyph(
                    systemName: "bubble.left.and.bubble.right.fill",
                    hovered: motion.chatHovering || motion.chatPressing,
                    active: motion.chatHovering || motion.chatPressing,
                    activeTint: accent,
                    label: LT("Чат")
                )
            }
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
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: motion.hovering)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: motion.chatHovering)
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

/// Shared header row for all card styles (icon, title / sender name, compact relative stamp / hover action buttons).
struct CardHeaderRow: View {
    let style: CardStyle
    let accent: Color
    let postedAt: Date?
    var senderName: String? = nil
    var iconOverride: String? = nil
    var titleOverride: String? = nil
    var hideLeadingIcon: Bool = false
    @ObservedObject var motion: ResultCardMotion
    @ObservedObject private var tts = VoiceTTSManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasSender: Bool {
        if let senderName, !senderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return false
    }
    private var title: String {
        if let senderName {
            let trimmed = senderName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let titleOverride, !titleOverride.isEmpty { return titleOverride }
        return style == .note ? CompanionBranding.name() : style.label
    }
    private func stamp(at now: Date) -> String {
        guard let postedAt else { return LT("сейчас") }
        let sec = Int(now.timeIntervalSince(postedAt))
        if sec < 50 { return LT("сейчас") }
        let min = sec / 60
        if min < 60 { return L("\(min) м", "\(min)m") }
        let hr = min / 60
        if hr < 24 { return L("\(hr) ч", "\(hr)h") }
        return L("\(hr / 24) д", "\(hr / 24)d")
    }
    private var isSpeakingThis: Bool {
        guard let t = motion.speakTextValue else { return false }
        return (tts.isSpeaking || tts.isLoading) && tts.activeText == t
    }
    private var showActions: Bool {
        motion.cardHovering || motion.copied || isSpeakingThis || motion.replyOpen
    }

    var body: some View {
        HStack(spacing: 7) {
            if !hideLeadingIcon {
                Image(systemName: iconOverride ?? style.icon)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 18, height: 18)
                    .background(accent.opacity(0.18), in: Circle())
                    .shadow(color: accent.opacity(0.50), radius: 4)
            }
            Text(title)
                .font(.system(size: hasSender ? 11.5 : 11, weight: .semibold, design: .rounded))
                .foregroundStyle(hasSender ? cardInk.opacity(0.92) : accent.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            ZStack(alignment: .trailing) {
                TimelineView(.periodic(from: postedAt ?? Date(), by: 30)) { ctx in
                    Text(stamp(at: ctx.date))
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(cardMuted.opacity(0.75))
                        .opacity(showActions ? 0 : 1)
                }
                CardActionButtons(motion: motion, isSpeakingThis: isSpeakingThis, visible: showActions, accent: accent)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: showActions)
        }
        .frame(height: 22)
    }
}

/// Note / praise / reminder / important / peer / reaction card.
struct NoteCardView: View {
    let text: String
    let width: CGFloat
    let style: CardStyle
    let accent: Color
    let lifetime: Double?
    let postedAt: Date?
    var senderName: String? = nil
    var showReplyButton: Bool = false
    var reactionEffect: String? = nil
    @ObservedObject var motion: ResultCardMotion
    @ObservedObject private var loc = AppLocalization.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var remainingFraction: CGFloat = 1.0

    var body: some View {
        let shape = SpeechBubbleShape(tail: motion.tail)
        let rxTheme = ReactionCardTheme.forEffect(reactionEffect, fallbackText: text)
        let preset = CardVisualPreset.resolve(style: style, baseAccent: accent, text: text, senderName: senderName, fromPeer: showReplyButton)
        let effectiveAccent = rxTheme?.accent ?? preset.accent
        VStack(alignment: .leading, spacing: 8) {
            CardHeaderRow(
                style: style,
                accent: effectiveAccent,
                postedAt: postedAt,
                senderName: senderName,
                iconOverride: rxTheme?.symbol ?? preset.icon,
                titleOverride: rxTheme != nil ? LT("Реакция") : preset.title,
                hideLeadingIcon: rxTheme != nil,
                motion: motion
            )
            if let rxTheme {
                let bodyText = rxTheme.cleanedBody(from: text)
                HStack(alignment: .center, spacing: 11) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [rxTheme.accent.opacity(0.30), rxTheme.secondary.opacity(0.14)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay(Circle().strokeBorder(rxTheme.accent.opacity(0.70), lineWidth: 1))
                            .shadow(color: rxTheme.accent.opacity(0.45), radius: 7)
                        Image(systemName: rxTheme.symbol)
                            .font(.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(rxTheme.accent)
                            .shadow(color: rxTheme.accent.opacity(0.55), radius: 4)
                    }
                    .frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: bodyText.primary)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(cardInk)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                        if let sub = bodyText.subtitle, !(senderName == nil && sub.caseInsensitiveCompare(LT("Реакция")) == .orderedSame) {
                            Text(verbatim: sub)
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(rxTheme.accent.opacity(0.92))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text(verbatim: preset.cleanedText)
                    .font(.system(size: 13.5, weight: .medium, design: .rounded))
                    .foregroundStyle(cardInk)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if motion.replyOpen {
                InlineCardReplyField(
                    accent: effectiveAccent,
                    onSend: { motion.onSendReply?($0) },
                    onCancel: { motion.onCloseReply?() }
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
                let paused = motion.cardHovering || motion.replyOpen
                GeometryReader { g in
                    Capsule()
                        .fill(effectiveAccent.opacity(0.80))
                        .frame(width: max(0, g.size.width * remainingFraction), height: 2)
                        .shadow(color: effectiveAccent.opacity(0.6), radius: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 16)
                .padding(.bottom, 7)
                .task(id: paused) {
                    guard !paused else { return }
                    let step: Double = 0.05
                    while !Task.isCancelled && remainingFraction > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
                        guard !Task.isCancelled, !(motion.cardHovering || motion.replyOpen) else { break }
                        withAnimation(.linear(duration: step)) {
                            remainingFraction = max(0, remainingFraction - CGFloat(step / lifetime))
                        }
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .padding(motion.tail.pointsDown ? .bottom : .top, resultTailHeight)
        .background(VisorGlass(shape: shape, accent: effectiveAccent, secondaryAccent: rxTheme?.secondary, emphasized: style == .important || rxTheme != nil))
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
