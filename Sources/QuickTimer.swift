import AppKit
import SwiftUI
import Combine

struct QuickTimerParsed: Equatable {
    let seconds: Int
    let label: String?
}

/// Parses quick timer expressions:
/// - "15", "15м", "15m", "15 мин" -> 15 min
/// - "45с", "45s", "45 сек" -> 45 sec
/// - "1ч 20м", "1h20m" -> 80 min
/// - "15м забрать кофе" -> 15 min + label "забрать кофе"
/// - "в 19:30 созвон", "19:30 созвон" -> time until next 19:30 + label "созвон"
func parseQuickTimerInput(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> QuickTimerParsed? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    // 1. Clock time format: optional "в "/"at " + HH:MM + optional label
    if let match = trimmed.range(of: #"^(?:(?:в|at)\s+)?(\d{1,2}):(\d{2})(?:\s+(.*))?$"#, options: [.regularExpression, .caseInsensitive]) {
        let sub = String(trimmed[match])
        let stripped = sub.replacingOccurrences(of: #"^(?:в|at)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        let parts = stripped.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        let hm = parts[0].split(separator: ":")
        if hm.count == 2, let h = Int(hm[0]), let m = Int(hm[1]), (0...23).contains(h), (0...59).contains(m) {
            var comps = calendar.dateComponents([.year, .month, .day], from: now)
            comps.hour = h
            comps.minute = m
            comps.second = 0
            if var target = calendar.date(from: comps) {
                if target <= now {
                    target = calendar.date(byAdding: .day, value: 1, to: target) ?? target.addingTimeInterval(86400)
                }
                let secs = Int(ceil(target.timeIntervalSince(now)))
                guard secs >= 5 && secs <= 86400 else { return nil }
                let lbl = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : nil
                let finalLabel = (lbl?.isEmpty == false) ? lbl : String(format: "%02d:%02d", h, m)
                return QuickTimerParsed(seconds: secs, label: finalLabel)
            }
        }
    }

    // 2. Duration tokens from the start of the string: e.g. "1ч 20м кофе", "15m", "45с", "10"
    let regex = try! NSRegularExpression(
        pattern: #"^(\d+)\s*(ч|час|часа|часов|h|hr|hrs|м|мин|минут|минуты|m|min|mins|с|сек|секунд|секунды|s|sec|secs)?(?:\s+|$)"#,
        options: [.caseInsensitive]
    )
    var cursor = trimmed
    var totalSeconds = 0
    var matchedAny = false

    while !cursor.isEmpty {
        let ns = cursor as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let m = regex.firstMatch(in: cursor, range: range), m.range.location == 0 else { break }
        let numStr = ns.substring(with: m.range(at: 1))
        guard let value = Int(numStr), value > 0 else { break }
        let unit: String
        if m.range(at: 2).location != NSNotFound {
            unit = ns.substring(with: m.range(at: 2)).lowercased()
        } else {
            // Bare number only allowed as the first token -> minutes
            if matchedAny { break }
            unit = "m"
        }
        if unit.hasPrefix("ч") || unit.hasPrefix("h") {
            totalSeconds += value * 3600
        } else if unit.hasPrefix("с") || unit.hasPrefix("s") {
            totalSeconds += value
        } else {
            totalSeconds += value * 60
        }
        matchedAny = true
        cursor = ns.substring(from: m.range.upperBound).trimmingCharacters(in: .whitespaces)
        if m.range(at: 2).location == NSNotFound { break }
    }

    guard matchedAny, totalSeconds >= 5, totalSeconds <= 86400 else { return nil }
    let lbl = cursor.isEmpty ? nil : cursor
    return QuickTimerParsed(seconds: totalSeconds, label: lbl)
}

@MainActor
final class QuickTimerController: ObservableObject {
    @Published var isActive = false
    @Published var isFinished = false
    @Published var paused = false
    @Published var remainingSeconds = 0
    @Published var totalSeconds = 1
    @Published var label: String? = nil

    var isVisibleInHUD: Bool { isActive || isFinished }

    var onFinish: ((String?) -> Void)?
    var onStateChange: (() -> Void)?
    var onDismissAlert: (() -> Void)?

    private var timer: Timer?
    private var finishDismissTimer: Timer?

    var formattedTime: String {
        let s = max(0, remainingSeconds)
        if s >= 3600 {
            return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
        }
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    var progress: Double {
        if isFinished { return 1 }
        guard isActive, totalSeconds > 0 else { return 0 }
        return min(1, max(0, Double(remainingSeconds) / Double(totalSeconds)))
    }

    func start(seconds: Int, label: String?) {
        let clamped = max(5, min(86400, seconds))
        stopTimer()
        stopFinishDismissTimer()
        totalSeconds = clamped
        remainingSeconds = clamped
        self.label = label
        paused = false
        isFinished = false
        isActive = true
        startTimer()
        onStateChange?()
    }

    func togglePause() {
        guard isActive else { return }
        paused.toggle()
        if paused {
            stopTimer()
        } else {
            startTimer()
        }
        onStateChange?()
    }

    func stop() {
        stopTimer()
        stopFinishDismissTimer()
        isActive = false
        isFinished = false
        paused = false
        remainingSeconds = 0
        label = nil
        onDismissAlert?()
        onStateChange?()
    }

    private func startTimer() {
        stopTimer()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        t.tolerance = 0.15
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func startFinishDismissTimer() {
        stopFinishDismissTimer()
        let t = Timer(timeInterval: 60.0, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isFinished else { return }
                self.stop()
            }
        }
        t.tolerance = 1.0
        RunLoop.main.add(t, forMode: .common)
        finishDismissTimer = t
    }

    private func stopFinishDismissTimer() {
        finishDismissTimer?.invalidate()
        finishDismissTimer = nil
    }

    private func tick() {
        guard isActive, !paused else { return }
        if remainingSeconds > 1 {
            remainingSeconds -= 1
        } else {
            let finishedLabel = label
            stopTimer()
            isActive = false
            isFinished = true
            paused = false
            remainingSeconds = 0
            label = finishedLabel
            startFinishDismissTimer()
            onStateChange?()
            onFinish?(finishedLabel)
        }
    }
}

final class QuickTimerInputPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

struct QuickTimerInputView: View {
    let accent: Color
    let tail: ResultTail
    let width: CGFloat
    let onStart: (Int, String?) -> Void
    let onClose: () -> Void

    @State private var text = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    @ObservedObject private var loc = AppLocalization.shared
    private let ink = Color(red: 0.96, green: 0.97, blue: 0.99)
    private let muted = Color(red: 0.68, green: 0.71, blue: 0.78)
    private var presets: [(String, Int)] { [(LT("5м"), 300), (LT("10м"), 600), (LT("15м"), 900), (LT("30м"), 1800)] }

    private func submit() {
        guard let parsed = parseQuickTimerInput(text) else {
            withAnimation(.easeInOut(duration: 0.14)) { invalid = true }
            return
        }
        invalid = false
        onStart(parsed.seconds, parsed.label)
    }

    var body: some View {
        let shape = SpeechBubbleShape(tail: tail)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "timer")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 18, height: 18)
                    .background(accent.opacity(0.16), in: Circle())
                    .shadow(color: accent.opacity(0.55), radius: 4)
                Text(LT("БЫСТРЫЙ ТАЙМЕР"))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(1.3)
                    .foregroundStyle(ink.opacity(0.76))
                Spacer(minLength: 4)
                HudCircleButton(systemName: "xmark", tint: muted, size: 20, iconSize: 9, iconWeight: .semibold, action: onClose)
            }

            HStack(spacing: 6) {
                TextField(LT("15м кофе или 19:30 созвон"), text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(ink)
                    .focused($focused)
                    .onSubmit(submit)
                    .onChange(of: text) { _, _ in if invalid { invalid = false } }

                Button(action: submit) {
                    Image(systemName: "return")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(text.isEmpty ? muted.opacity(0.5) : accent)
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .dotsInteractiveHover(tint: accent, cornerRadius: 6, scale: DotsHoverTokens.iconScale)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(invalid ? Color(red: 1.0, green: 0.42, blue: 0.42) : Color.white.opacity(0.14), lineWidth: 0.9)
                    )
            )

            HStack(spacing: 6) {
                ForEach(presets, id: \.0) { title, secs in
                    Button {
                        onStart(secs, nil)
                    } label: {
                        Text(title)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(ink.opacity(0.88))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4.5)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.9))
                            .dotsInteractiveHover(tint: accent, cornerRadius: DotsHoverTokens.cornerRadius, scale: DotsHoverTokens.buttonScale)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
        }
        .padding(14)
        .frame(width: width)
        .padding(tail.pointsDown ? .bottom : .top, resultTailHeight)
        .background(VisorGlass(shape: shape, accent: accent))
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focused = true }
        }
    }
}

struct QuickTimerHUDView: View {
    @ObservedObject var app: Companion
    @ObservedObject var timer: QuickTimerController
    @ObservedObject private var loc = AppLocalization.shared
    @State private var hovering = false
    @State private var alertPulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let ink = Color(red: 0.96, green: 0.97, blue: 0.99)
    private let alertRed = Color(red: 1.0, green: 0.42, blue: 0.36)

    private var accent: Color {
        if timer.isFinished { return alertRed }
        return timer.paused ? Color(red: 0.58, green: 0.63, blue: 0.72) : app.effectiveEyeColor.swiftUIColor
    }

    private var subtitle: String {
        if timer.isFinished {
            if let raw = timer.label, !raw.isEmpty {
                let upper = raw.uppercased()
                let clipped = upper.count > 10 ? String(upper.prefix(9)) + "…" : upper
                return "\(clipped) · \(LT("ГОТОВО"))"
            }
            return LT("ВРЕМЯ ВЫШЛО")
        }
        if timer.paused { return LT("ПАУЗА") }
        let raw = (timer.label?.isEmpty == false ? timer.label! : LT("ТАЙМЕР")).uppercased()
        return raw.count > 14 ? String(raw.prefix(13)) + "…" : raw
    }

    private var shouldPulseRing: Bool {
        timer.isFinished || (timer.isActive && !timer.paused && timer.remainingSeconds <= 60)
    }

    private var ring: some View {
        let fraction = timer.progress
        return ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 2.4)
            Circle()
                .trim(from: 0, to: max(0.001, fraction))
                .stroke(accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: accent.opacity(timer.paused ? 0 : 0.85), radius: timer.isFinished ? 4 : 2.5)
                .animation(reduceMotion ? nil : .linear(duration: 0.9), value: fraction)
            Image(systemName: timer.isFinished ? "bell.badge.fill" : (timer.paused ? "pause.fill" : "timer"))
                .font(.system(size: timer.isFinished ? 8.5 : 7.5, weight: .bold))
                .foregroundStyle(accent)
        }
        .frame(width: 22, height: 22)
        .overlay {
            if shouldPulseRing && !reduceMotion { PomodoroPulseRing(color: accent) }
        }
    }

    @ViewBuilder
    private func capsuleContent(showControls: Bool) -> some View {
        HStack(spacing: 8) {
            ring
            VStack(alignment: .leading, spacing: 2) {
                Text(timer.formattedTime)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(timer.isFinished ? alertRed : (timer.paused ? ink.opacity(0.6) : ink))
                Text(subtitle)
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(accent.opacity(timer.isFinished ? 1.0 : 0.9))
                    .lineLimit(1)
                    .fixedSize()
            }
            if showControls {
                HStack(spacing: 5) {
                    if !timer.isFinished {
                        HudCircleButton(
                            systemName: timer.paused ? "play.fill" : "pause.fill",
                            tint: accent,
                            action: { timer.togglePause() }
                        )
                        .help(timer.paused ? LT("Продолжить") : LT("Пауза"))
                    }
                    HudCircleButton(
                        systemName: timer.isFinished ? "checkmark" : "stop.fill",
                        tint: timer.isFinished ? alertRed : Color(red: 1.0, green: 0.48, blue: 0.48),
                        iconSize: timer.isFinished ? 9 : 8,
                        action: { timer.stop() }
                    )
                    .help(timer.isFinished ? LT("Закрыть") : LT("Остановить"))
                }
                .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .leading)))
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, showControls ? 7 : 13)
        .padding(.vertical, 5)
    }

    var body: some View {
        let capsule = Capsule(style: .continuous)
        let pulsing = timer.isFinished && !reduceMotion
        ZStack {
            capsuleContent(showControls: true)
                .hidden()
                .allowsHitTesting(false)

            capsuleContent(showControls: hovering || timer.isFinished)
                .background {
                    ZStack {
                        capsule.fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.11, green: 0.12, blue: 0.15).opacity(0.94),
                                    Color(red: 0.035, green: 0.04, blue: 0.055).opacity(0.97)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        RadialGradient(
                            colors: [accent.opacity(timer.isFinished ? (alertPulse ? 0.34 : 0.14) : (timer.paused ? 0.04 : 0.14)), .clear],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: 110
                        )
                        LinearGradient(
                            colors: [Color.white.opacity(0.12), Color.white.opacity(0.02), .clear],
                            startPoint: .top,
                            endPoint: UnitPoint(x: 0.5, y: 0.48)
                        )
                    }
                    .clipShape(capsule)
                    .overlay(
                        capsule.stroke(
                            timer.isFinished
                                ? LinearGradient(
                                    colors: [alertRed.opacity(alertPulse ? 0.95 : 0.35), Color.white.opacity(alertPulse ? 0.65 : 0.20)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                : LinearGradient(
                                    colors: [Color.white.opacity(0.28), accent.opacity(0.24), Color.white.opacity(0.06)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                            lineWidth: timer.isFinished ? 1.5 : 0.8
                        )
                        .allowsHitTesting(false)
                    )
                    .shadow(color: timer.isFinished ? alertRed.opacity(alertPulse ? 0.62 : 0.15) : .black.opacity(0.45),
                            radius: timer.isFinished ? (alertPulse ? 9 : 4) : 5,
                            y: timer.isFinished ? 0 : 2)
                }
                .scaleEffect(pulsing && alertPulse ? 1.03 : 1.0)
                .contentShape(capsule)
                .onTapGesture {
                    if timer.isFinished { timer.stop() }
                }
                .onHover { inside in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { hovering = inside }
                }
                .onAppear {
                    if timer.isFinished && !reduceMotion {
                        withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) {
                            alertPulse = true
                        }
                    }
                }
                .onChange(of: timer.isFinished) { _, finished in
                    if finished && !reduceMotion {
                        withTransaction(Transaction(animation: nil)) { alertPulse = false }
                        withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) {
                            alertPulse = true
                        }
                    } else {
                        withTransaction(Transaction(animation: nil)) { alertPulse = false }
                    }
                }
                .onDisappear {
                    withTransaction(Transaction(animation: nil)) { alertPulse = false }
                }
        }
        .fixedSize()
        .padding(.horizontal, hudShadowPadX)
        .padding(.top, hudShadowPadTop)
        .padding(.bottom, hudShadowPadBottom)
    }
}

@MainActor
final class QuickTimerManager {
    static let shared = QuickTimerManager()
    let controller = QuickTimerController()

    private weak var boundDelegate: CompanionDelegate?
    private var inputPanel: QuickTimerInputPanel?
    var hudWindow: FloatingFigure?
    private var hudHost: NSHostingView<QuickTimerHUDView>?
    private var resignObserver: NSObjectProtocol?

    func bind(to delegate: CompanionDelegate) {
        boundDelegate = delegate
        controller.onStateChange = { [weak self, weak delegate] in
            guard let self, let delegate else { return }
            self.syncHUD(for: delegate)
        }
        controller.onDismissAlert = { [weak delegate] in
            delegate?.figure.clearTimerAlert()
        }
        controller.onFinish = { [weak self, weak delegate] finishedLabel in
            guard let self, let delegate else { return }
            if !delegate.figure.active { delegate.revealPet() }
            if delegate.isTucked { delegate.moveDock(tucked: false, animated: true) }
            let quiet = delegate.shouldSuppressIncomingCards()
            if !quiet { delegate.playCardChime(CardChime.selected(), volume: 0.50) }
            delegate.figure.triggerTimerAlert(label: "TIME!", duration: 10.0)
            delegate.figure.act(Command(
                id: UUID(),
                kind: .confetti,
                text: nil,
                expiresAt: Date().timeIntervalSince1970 + 15
            ))
            let msg = (finishedLabel?.isEmpty == false)
                ? L("Время вышло: \(finishedLabel!)", "Time's up: \(finishedLabel!)")
                : LT("Быстрый таймер завершён!")
            self.syncHUD(for: delegate)
            delegate.figure.act(Command(
                id: UUID(),
                kind: .card,
                text: msg,
                expiresAt: Date().timeIntervalSince1970 + 30,
                style: .important
            ))
        }
    }

    func toggleInput(for delegate: CompanionDelegate) {
        if let p = inputPanel, p.isVisible {
            closeInput()
            return
        }
        bind(to: delegate)
        if delegate.isTucked { delegate.moveDock(tucked: false, animated: false) }
        guard let avatar = delegate.avatarFrame(),
              let screen = delegate.activeScreen(avatar) else { return }
        let width: CGFloat = min(264, screen.visibleFrame.width - 14)
        let placeholderLayout = speechPlacement(avatar: avatar, bounds: screen.visibleFrame, size: CGSize(width: width, height: 132), avoid: delegate.visibleHUDRects())
        let view = QuickTimerInputView(
            accent: delegate.figure.effectiveEyeColor.swiftUIColor,
            tail: placeholderLayout.tail,
            width: width,
            onStart: { [weak self, weak delegate] secs, lbl in
                self?.closeInput()
                guard let delegate else { return }
                self?.controller.start(seconds: secs, label: lbl)
                self?.syncHUD(for: delegate)
            },
            onClose: { [weak self] in self?.closeInput() }
        )
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        let size = CGSize(width: width, height: max(116, ceil(host.fittingSize.height)))
        let layout = speechPlacement(avatar: avatar, bounds: screen.visibleFrame, size: size, avoid: delegate.visibleHUDRects())

        let p = inputPanel ?? QuickTimerInputPanel(
            contentRect: layout.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.level = .petOverlay
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.onEscape = { [weak self] in self?.closeInput() }
        p.contentView = host
        p.setFrame(layout.frame, display: true)
        inputPanel = p

        if let obs = resignObserver { NotificationCenter.default.removeObserver(obs) }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: p,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.closeInput() }
        }

        p.hidesOnDeactivate = false
        NSRunningApplication.current.activate(options: [])
        p.makeKeyAndOrderFront(nil)
    }

    func closeInput() {
        if let obs = resignObserver {
            NotificationCenter.default.removeObserver(obs)
            resignObserver = nil
        }
        inputPanel?.orderOut(nil)
    }

    func syncHUD(for delegate: CompanionDelegate) {
        if boundDelegate !== delegate { bind(to: delegate) }
        guard controller.isVisibleInHUD else {
            hudWindow?.orderOut(nil)
            if delegate.bubble?.isVisible == true { delegate.alignBubble() }
            return
        }
        if hudWindow == nil {
            let w = FloatingFigure(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.hidesOnDeactivate = false
            w.level = .petOverlay
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            let host = NSHostingView(rootView: QuickTimerHUDView(app: delegate.figure, timer: controller))
            w.contentView = host
            hudWindow = w
            hudHost = host
        }
        alignHUD(for: delegate, fastMove: false)
        if let p = delegate.panel, p.isVisible, !delegate.isTucked {
            hudWindow?.order(.below, relativeTo: p.windowNumber)
        } else {
            hudWindow?.orderFrontRegardless()
        }
        DispatchQueue.main.async { [weak self, weak delegate] in
            guard let self, let delegate, self.controller.isVisibleInHUD else { return }
            self.alignHUD(for: delegate, fastMove: false)
            if delegate.bubble?.isVisible == true { delegate.alignBubble() }
        }
    }

    func alignHUD(for delegate: CompanionDelegate, fastMove: Bool) {
        guard let w = hudWindow, let host = hudHost, controller.isVisibleInHUD else { return }
        let size: CGSize
        if fastMove && w.frame.width >= 48 && w.frame.height >= 22 {
            size = w.frame.size
        } else {
            host.layoutSubtreeIfNeeded()
            let fit = host.fittingSize
            size = CGSize(width: max(48, ceil(fit.width)), height: max(22, ceil(fit.height)))
        }
        let avatar = delegate.panel?.isVisible == true ? delegate.avatarFrame() : nil
        let peek = delegate.edgeDock?.tabFrame
        let ref = (delegate.isTucked ? peek : avatar) ?? avatar ?? peek ?? CGRect(x: 0, y: 0, width: 96, height: 96)
        guard let screen = delegate.activeScreen(ref) else { return }
        var frame = pomodoroHUDFrame(avatar: avatar, peek: peek, isTucked: delegate.isTucked, bounds: screen.visibleFrame, size: size)
        // If Pomodoro HUD is also visible, stack cleanly below (or above) it
        if delegate.figure.pomodoro.isActive && delegate.figure.pomodoro.config.showTimer,
           let pomFrame = delegate.pomodoroWindow?.frame, delegate.pomodoroWindow?.isVisible == true {
            let step: CGFloat = 40
            let below = pomFrame.minY - step
            if below >= screen.visibleFrame.minY + 2 {
                frame.origin.y = below.rounded()
            } else {
                frame.origin.y = min(screen.visibleFrame.maxY - frame.height - 2, pomFrame.minY + step).rounded()
            }
        }
        if fastMove || w.frame.size == frame.size {
            w.setFrameOrigin(frame.origin)
        } else {
            w.setFrame(frame, display: true)
        }
    }
}

extension CompanionDelegate {
    @objc func toggleQuickTimerInputAction() {
        QuickTimerManager.shared.toggleInput(for: self)
    }

    func alignQuickTimerHUD(fastMove: Bool = false) {
        QuickTimerManager.shared.alignHUD(for: self, fastMove: fastMove)
    }
}
