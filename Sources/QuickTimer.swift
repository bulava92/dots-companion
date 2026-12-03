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
    @Published var paused = false
    @Published var remainingSeconds = 0
    @Published var totalSeconds = 1
    @Published var label: String? = nil

    var onFinish: ((String?) -> Void)?
    var onStateChange: (() -> Void)?

    private var timer: Timer?

    var formattedTime: String {
        let s = max(0, remainingSeconds)
        if s >= 3600 {
            return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
        }
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    var progress: Double {
        guard isActive, totalSeconds > 0 else { return 0 }
        return min(1, max(0, Double(remainingSeconds) / Double(totalSeconds)))
    }

    func start(seconds: Int, label: String?) {
        let clamped = max(5, min(86400, seconds))
        stopTimer()
        totalSeconds = clamped
        remainingSeconds = clamped
        self.label = label
        paused = false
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
        isActive = false
        paused = false
        remainingSeconds = 0
        label = nil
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

    private func tick() {
        guard isActive, !paused else { return }
        if remainingSeconds > 1 {
            remainingSeconds -= 1
        } else {
            let finishedLabel = label
            stopTimer()
            isActive = false
            paused = false
            remainingSeconds = 0
            label = nil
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

    private let ink = Color(red: 0.96, green: 0.97, blue: 0.99)
    private let muted = Color(red: 0.68, green: 0.71, blue: 0.78)
    private let presets: [(String, Int)] = [("5м", 300), ("10м", 600), ("15м", 900), ("30м", 1800)]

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
                Text("БЫСТРЫЙ ТАЙМЕР")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(1.3)
                    .foregroundStyle(ink.opacity(0.76))
                Spacer(minLength: 4)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(muted)
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                TextField("15м кофе или 19:30 созвон", text: $text)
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
                }
                .buttonStyle(.plain)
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
                            .background(Color.white.opacity(0.08), in: Capsule(style: .continuous))
                            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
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
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let ink = Color(red: 0.96, green: 0.97, blue: 0.99)

    private var accent: Color {
        timer.paused ? Color(red: 0.58, green: 0.63, blue: 0.72) : app.effectiveEyeColor.swiftUIColor
    }

    private var subtitle: String {
        if timer.paused { return "ПАУЗА" }
        let raw = (timer.label?.isEmpty == false ? timer.label! : "ТАЙМЕР").uppercased()
        return raw.count > 14 ? String(raw.prefix(13)) + "…" : raw
    }

    private var finalMinute: Bool { timer.isActive && !timer.paused && timer.remainingSeconds <= 60 }

    private var ring: some View {
        let fraction = timer.progress
        return ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 2.4)
            Circle()
                .trim(from: 0, to: max(0.001, fraction))
                .stroke(accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: accent.opacity(timer.paused ? 0 : 0.8), radius: 2.5)
                .animation(reduceMotion ? nil : .linear(duration: 0.9), value: fraction)
            Image(systemName: timer.paused ? "pause.fill" : "timer")
                .font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(accent)
        }
        .frame(width: 22, height: 22)
        .overlay {
            if finalMinute && !reduceMotion { PomodoroPulseRing(color: accent) }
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
                    .foregroundStyle(timer.paused ? ink.opacity(0.6) : ink)
                Text(subtitle)
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(accent.opacity(0.9))
                    .lineLimit(1)
                    .fixedSize()
            }
            if showControls {
                HStack(spacing: 5) {
                    Button { timer.togglePause() } label: {
                        Image(systemName: timer.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(accent)
                            .frame(width: 20, height: 20)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    Button { timer.stop() } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Color(red: 1.0, green: 0.48, blue: 0.48))
                            .frame(width: 20, height: 20)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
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
        ZStack {
            capsuleContent(showControls: true)
                .hidden()
                .allowsHitTesting(false)

            capsuleContent(showControls: hovering)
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
                            colors: [accent.opacity(timer.paused ? 0.04 : 0.14), .clear],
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
                            LinearGradient(
                                colors: [Color.white.opacity(0.28), accent.opacity(0.24), Color.white.opacity(0.06)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.8
                        )
                        .allowsHitTesting(false)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 5, y: 2)
                }
                .contentShape(capsule)
                .onHover { inside in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { hovering = inside }
                }
        }
        .fixedSize()
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }
}

@MainActor
final class QuickTimerManager {
    static let shared = QuickTimerManager()
    let controller = QuickTimerController()

    private var inputPanel: QuickTimerInputPanel?
    private var hudWindow: FloatingFigure?
    private var hudHost: NSHostingView<QuickTimerHUDView>?
    private var resignObserver: NSObjectProtocol?

    func bind(to delegate: CompanionDelegate) {
        controller.onStateChange = { [weak delegate] in
            guard let delegate else { return }
            self.syncHUD(for: delegate)
        }
        controller.onFinish = { [weak delegate] finishedLabel in
            guard let delegate else { return }
            let quiet = delegate.shouldSuppressIncomingCards()
            if !quiet { delegate.playCardChime(CardChime.selected(), volume: 0.50) }
            _ = delegate.figure.playOriginal(.wave)
            let msg = (finishedLabel?.isEmpty == false)
                ? "Время вышло: \(finishedLabel!)"
                : "Быстрый таймер завершён!"
            delegate.figure.act(Command(
                id: UUID(),
                kind: .card,
                text: msg,
                expiresAt: Date().timeIntervalSince1970 + 30,
                style: .reminder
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
        let placeholderLayout = speechPlacement(avatar: avatar, bounds: screen.visibleFrame, size: CGSize(width: width, height: 132))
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
        let layout = speechPlacement(avatar: avatar, bounds: screen.visibleFrame, size: size)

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
        p.level = .floating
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

        NSApp.activate(ignoringOtherApps: true)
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
        guard controller.isActive else {
            hudWindow?.orderOut(nil)
            return
        }
        if hudWindow == nil {
            let w = FloatingFigure(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = false
            w.hidesOnDeactivate = false
            w.level = .floating
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            let host = NSHostingView(rootView: QuickTimerHUDView(app: delegate.figure, timer: controller))
            w.contentView = host
            hudWindow = w
            hudHost = host
        }
        alignHUD(for: delegate, fastMove: false)
        hudWindow?.orderFrontRegardless()
    }

    func alignHUD(for delegate: CompanionDelegate, fastMove: Bool) {
        guard let w = hudWindow, let host = hudHost, controller.isActive else { return }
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
            let step: CGFloat = 38
            let below = pomFrame.minY - step
            if below >= screen.visibleFrame.minY + 4 {
                frame.origin.y = below.rounded()
            } else {
                frame.origin.y = min(screen.visibleFrame.maxY - frame.height - 4, pomFrame.maxY + 2).rounded()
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
