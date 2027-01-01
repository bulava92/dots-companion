import AppKit
import SwiftUI
import Combine
import Foundation

enum PomodoroPhase: String, Codable, Equatable {
    case idle
    case work
    case shortBreak = "break"
    case longBreak = "long_break"

    var label: String {
        switch self {
        case .idle: return LT("Помодоро")
        case .work: return LT("Фокус")
        case .shortBreak: return LT("Перерыв")
        case .longBreak: return LT("Большой перерыв")
        }
    }

    var shortLabel: String {
        switch self {
        case .idle: return LT("Помодоро")
        case .work: return LT("Фокус")
        case .shortBreak: return LT("Перерыв")
        case .longBreak: return LT("Отдых")
        }
    }

    var accentColor: Color {
        switch self {
        case .idle: return .secondary
        case .work: return Color(red: 1.0, green: 0.66, blue: 0.22)
        case .shortBreak: return Color(red: 0.30, green: 0.86, blue: 0.62)
        case .longBreak: return Color(red: 0.56, green: 0.72, blue: 1.0)
        }
    }
}

struct PomodoroConfig: Codable, Equatable {
    static let workPresets = [15, 20, 25, 30]
    static let breakPresets = [5, 10, 15]
    static let periodPresets = [2, 3, 4, 6]
    static let longBreakPresets = [15, 20, 25, 30]
    static let defaultsKey = "pomodoro-config-v1"

    var workMinutes: Int = 25
    var breakMinutes: Int = 5
    var longBreakMinutes: Int = 15
    var periods: Int = 4
    var showTimer: Bool = true
    var workSoundRaw: String = CardChime.tink.rawValue
    var breakSoundRaw: String = CardChime.glass.rawValue

    var workSound: CardChime {
        get { CardChime(rawValue: workSoundRaw) ?? .tink }
        set { workSoundRaw = newValue.rawValue }
    }
    var breakSound: CardChime {
        get { CardChime(rawValue: breakSoundRaw) ?? .glass }
        set { breakSoundRaw = newValue.rawValue }
    }

    static func load(from defaults: UserDefaults = .standard) -> PomodoroConfig {
        guard let data = defaults.data(forKey: defaultsKey),
              let cfg = try? JSONDecoder().decode(PomodoroConfig.self, from: data) else {
            return PomodoroConfig()
        }
        return cfg
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

struct PomodoroCommand: Codable, Equatable {
    let action: String?
    let workMinutes: Int?
    let breakMinutes: Int?
    let longBreakMinutes: Int?
    let periods: Int?
    let showTimer: Bool?
    let workSound: String?
    let breakSound: String?

    static let validActions: Set<String> = ["start", "stop", "pause", "resume", "skip", "config"]

    var valid: Bool {
        if let a = action, !Self.validActions.contains(a) { return false }
        if let w = workMinutes, !(1...180).contains(w) { return false }
        if let b = breakMinutes, !(1...60).contains(b) { return false }
        if let lb = longBreakMinutes, !(1...90).contains(lb) { return false }
        if let p = periods, !(1...12).contains(p) { return false }
        if let ws = workSound, CardChime(rawValue: ws) == nil { return false }
        if let bs = breakSound, CardChime(rawValue: bs) == nil { return false }
        return action != nil || workMinutes != nil || breakMinutes != nil || longBreakMinutes != nil ||
            periods != nil || showTimer != nil || workSound != nil || breakSound != nil
    }
}

struct PomodoroStateSnapshot: Codable, Equatable {
    let phase: PomodoroPhase
    let running: Bool
    let paused: Bool
    let remainingSeconds: Int
    let endsAt: TimeInterval?
    let currentPeriod: Int
    let totalPeriods: Int
    let workMinutes: Int
    let breakMinutes: Int
    let longBreakMinutes: Int
    let showTimer: Bool
    let workSound: String
    let breakSound: String
    let updatedAt: TimeInterval
}

@MainActor final class PomodoroController: ObservableObject {
    @Published var config: PomodoroConfig
    @Published var phase: PomodoroPhase = .idle
    @Published var paused: Bool = false
    @Published var remainingSeconds: Int = 0
    @Published var currentPeriod: Int = 0
    @Published var phaseAlertActive: Bool = false

    var onPhaseTransition: ((_ entered: PomodoroPhase, _ completedPeriod: Int, _ totalPeriods: Int) -> Void)?
    var onStateChanged: (() -> Void)?
    var stateFileURL: URL?

    private var timerTask: Task<Void, Never>?
    private var phaseAlertTask: Task<Void, Never>?
    private var defaults: UserDefaults

    func triggerPhaseAlert(duration: TimeInterval = 10.0) {
        phaseAlertTask?.cancel()
        phaseAlertActive = true
        phaseAlertTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            self.phaseAlertActive = false
            self.phaseAlertTask = nil
        }
    }

    func clearPhaseAlert() {
        phaseAlertTask?.cancel()
        phaseAlertTask = nil
        if phaseAlertActive { phaseAlertActive = false }
    }

    private static let activeStateKey = "dots.pomodoro.active.v1"

    private struct PersistedActiveState: Codable {
        let phase: PomodoroPhase
        let paused: Bool
        let remainingSeconds: Int
        let endsAt: TimeInterval?
        let currentPeriod: Int
    }

    init(defaults: UserDefaults = .standard, stateFileURL: URL? = nil) {
        self.defaults = defaults
        self.config = PomodoroConfig.load(from: defaults)
        self.stateFileURL = stateFileURL
        restoreActiveState()
    }

    private func persistActiveState() {
        guard isActive else {
            defaults.removeObject(forKey: Self.activeStateKey)
            return
        }
        let now = Date().timeIntervalSince1970
        let state = PersistedActiveState(
            phase: phase,
            paused: paused,
            remainingSeconds: remainingSeconds,
            endsAt: paused ? nil : now + Double(remainingSeconds),
            currentPeriod: currentPeriod
        )
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: Self.activeStateKey)
        }
    }

    private func restoreActiveState() {
        guard let data = defaults.data(forKey: Self.activeStateKey),
              let saved = try? JSONDecoder().decode(PersistedActiveState.self, from: data),
              saved.phase != .idle else { return }
        if saved.paused {
            guard saved.remainingSeconds > 0 else {
                defaults.removeObject(forKey: Self.activeStateKey)
                return
            }
            phase = saved.phase
            paused = true
            remainingSeconds = saved.remainingSeconds
            currentPeriod = max(1, min(config.periods, saved.currentPeriod))
            return
        }
        guard let endsAt = saved.endsAt else {
            defaults.removeObject(forKey: Self.activeStateKey)
            return
        }
        let now = Date().timeIntervalSince1970
        let rem = Int(ceil(endsAt - now))
        if rem > 0 {
            phase = saved.phase
            paused = false
            remainingSeconds = rem
            currentPeriod = max(1, min(config.periods, saved.currentPeriod))
            startLoop()
        } else {
            defaults.removeObject(forKey: Self.activeStateKey)
        }
    }

    var isActive: Bool { phase != .idle }

    var formattedTime: String {
        let s = max(0, remainingSeconds)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    var totalPhaseSeconds: Int {
        switch phase {
        case .idle: return 1
        case .work: return max(1, config.workMinutes * 60)
        case .shortBreak: return max(1, config.breakMinutes * 60)
        case .longBreak: return max(1, config.longBreakMinutes * 60)
        }
    }

    var progress: Double {
        guard isActive else { return 0 }
        return min(1, max(0, Double(remainingSeconds) / Double(totalPhaseSeconds)))
    }

    var statusText: String? {
        guard isActive else { return nil }
        return "\(phase.shortLabel) \(formattedTime)"
    }

    func snapshot(now: TimeInterval = Date().timeIntervalSince1970) -> PomodoroStateSnapshot {
        let running = isActive && !paused
        let endsAt = running ? now + Double(remainingSeconds) : nil
        return PomodoroStateSnapshot(
            phase: phase,
            running: running,
            paused: isActive && paused,
            remainingSeconds: remainingSeconds,
            endsAt: endsAt,
            currentPeriod: currentPeriod,
            totalPeriods: config.periods,
            workMinutes: config.workMinutes,
            breakMinutes: config.breakMinutes,
            longBreakMinutes: config.longBreakMinutes,
            showTimer: config.showTimer,
            workSound: config.workSoundRaw,
            breakSound: config.breakSoundRaw,
            updatedAt: now
        )
    }

    func writeStateFile() {
        guard let url = stateFileURL else { return }
        let dir = url.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: dir.path) else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snapshot()) else { return }
        let tmp = dir.appendingPathComponent(".companion-pomodoro-\(UUID().uuidString).tmp")
        do {
            try data.write(to: tmp, options: .atomic)
            chmod(tmp.path, 0o600)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
            chmod(url.path, 0o600)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
        }
    }

    func updateConfig(_ mutate: (inout PomodoroConfig) -> Void) {
        mutate(&config)
        config.save(to: defaults)
        writeStateFile()
        onStateChanged?()
    }

    func start() {
        timerTask?.cancel()
        clearPhaseAlert()
        phase = .work
        paused = false
        currentPeriod = 1
        remainingSeconds = max(1, config.workMinutes * 60)
        startLoop()
        persistActiveState()
        writeStateFile()
        onStateChanged?()
    }

    func stop() {
        timerTask?.cancel()
        timerTask = nil
        clearPhaseAlert()
        phase = .idle
        paused = false
        currentPeriod = 0
        remainingSeconds = 0
        persistActiveState()
        writeStateFile()
        onStateChanged?()
    }

    func togglePause() {
        guard isActive else { return }
        if paused { resume() } else { pause() }
    }

    func pause() {
        guard isActive, !paused else { return }
        paused = true
        timerTask?.cancel()
        timerTask = nil
        persistActiveState()
        writeStateFile()
        onStateChanged?()
    }

    func resume() {
        guard isActive, paused else { return }
        paused = false
        startLoop()
        persistActiveState()
        writeStateFile()
        onStateChanged?()
    }

    func skipPhase() {
        guard isActive else { return }
        advancePhase()
    }

    func apply(_ cmd: PomodoroCommand) {
        var changed = false
        if let w = cmd.workMinutes { config.workMinutes = w; changed = true }
        if let b = cmd.breakMinutes { config.breakMinutes = b; changed = true }
        if let lb = cmd.longBreakMinutes { config.longBreakMinutes = lb; changed = true }
        if let p = cmd.periods { config.periods = p; changed = true }
        if let show = cmd.showTimer { config.showTimer = show; changed = true }
        if let ws = cmd.workSound, CardChime(rawValue: ws) != nil { config.workSoundRaw = ws; changed = true }
        if let bs = cmd.breakSound, CardChime(rawValue: bs) != nil { config.breakSoundRaw = bs; changed = true }
        if changed { config.save(to: defaults) }

        switch cmd.action {
        case "start": start()
        case "stop": stop()
        case "pause": pause()
        case "resume": resume()
        case "skip": skipPhase()
        default:
            if changed {
                writeStateFile()
                onStateChanged?()
            }
        }
    }

    private func startLoop() {
        timerTask?.cancel()
        timerTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled, self.isActive, !self.paused {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, self.isActive, !self.paused else { return }
                if self.remainingSeconds > 1 {
                    self.remainingSeconds -= 1
                } else {
                    self.advancePhase()
                }
            }
        }
    }

    func advancePhase() {
        timerTask?.cancel()
        let prev = phase
        let completedPeriod = currentPeriod
        switch prev {
        case .idle:
            return
        case .work:
            if currentPeriod >= config.periods {
                phase = .longBreak
                remainingSeconds = max(1, config.longBreakMinutes * 60)
            } else {
                phase = .shortBreak
                remainingSeconds = max(1, config.breakMinutes * 60)
            }
        case .shortBreak:
            phase = .work
            currentPeriod = min(config.periods, currentPeriod + 1)
            remainingSeconds = max(1, config.workMinutes * 60)
        case .longBreak:
            phase = .work
            currentPeriod = 1
            remainingSeconds = max(1, config.workMinutes * 60)
        }
        paused = false
        triggerPhaseAlert(duration: 10.0)
        startLoop()
        persistActiveState()
        writeStateFile()
        onPhaseTransition?(phase, completedPeriod, config.periods)
        onStateChanged?()
    }
}

struct PomodoroHUDView: View {
    @ObservedObject var app: Companion
    @ObservedObject var pomodoro: PomodoroController
    @ObservedObject private var loc = AppLocalization.shared
    let onTogglePause: () -> Void
    let onStop: () -> Void
    var onLayoutChange: (() -> Void)? = nil
    @State private var hovering = false
    @State private var alertPulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let ink = Color(red: 0.96, green: 0.97, blue: 0.99)

    private var ledColor: Color {
        if pomodoro.paused { return Color(red: 0.58, green: 0.63, blue: 0.72) }
        switch pomodoro.phase {
        case .idle, .work: return app.effectiveEyeColor.swiftUIColor
        case .shortBreak: return Color(red: 0.45, green: 1.0, blue: 0.84)
        case .longBreak: return Color(red: 0.76, green: 0.72, blue: 1.0)
        }
    }

    private var phaseTitle: String { pomodoro.paused ? LT("ПАУЗА") : pomodoro.phase.shortLabel.uppercased() }

    private var phaseIcon: String {
        if pomodoro.paused { return "pause.fill" }
        switch pomodoro.phase {
        case .idle: return "timer"
        case .work: return "bolt.fill"
        case .shortBreak: return "cup.and.saucer.fill"
        case .longBreak: return "moon.fill"
        }
    }

    private var finalMinute: Bool { pomodoro.phaseAlertActive || (pomodoro.isActive && !pomodoro.paused && pomodoro.remainingSeconds <= 60) }

    private var ring: some View {
        let fraction = pomodoro.progress
        return ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 2.4)
            Circle()
                .trim(from: 0, to: max(0.001, fraction))
                .stroke(ledColor, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: ledColor.opacity(pomodoro.paused ? 0 : 0.8), radius: 2.5)
                .animation(reduceMotion ? nil : .linear(duration: 0.9), value: fraction)
            Image(systemName: phaseIcon)
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(ledColor)
        }
        .frame(width: 22, height: 22)
        .overlay {
            if finalMinute && !reduceMotion { PomodoroPulseRing(color: ledColor) }
        }
    }

    private var periodDots: some View {
        HStack(spacing: 2.5) {
            ForEach(1...max(1, pomodoro.config.periods), id: \.self) { idx in
                let filled = idx <= pomodoro.currentPeriod
                let current = idx == pomodoro.currentPeriod && pomodoro.phase == .work
                Capsule(style: .continuous)
                    .fill(filled ? ledColor.opacity(current ? 1.0 : 0.5) : Color.white.opacity(0.18))
                    .frame(width: current ? 8 : 3.5, height: 3.5)
                    .shadow(color: current ? ledColor.opacity(0.8) : .clear, radius: 2)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 5) {
            HudCircleButton(
                systemName: pomodoro.paused ? "play.fill" : "pause.fill",
                tint: ledColor,
                action: onTogglePause
            )
            .help(pomodoro.paused ? LT("Продолжить") : LT("Пауза"))
            HudCircleButton(
                systemName: "stop.fill",
                tint: Color(red: 1.0, green: 0.48, blue: 0.48),
                iconSize: 8,
                action: onStop
            )
            .help(LT("Остановить"))
        }
    }

    @ViewBuilder
    private func capsuleContent(showControls: Bool) -> some View {
        HStack(spacing: 8) {
            ring
            VStack(alignment: .leading, spacing: 2) {
                Text(pomodoro.formattedTime)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(pomodoro.paused ? ink.opacity(0.6) : ink)
                HStack(spacing: 5) {
                    Text(phaseTitle)
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .tracking(0.9)
                        .foregroundStyle(ledColor.opacity(0.9))
                        .lineLimit(1)
                        .fixedSize()
                    if pomodoro.config.periods > 1 { periodDots }
                }
            }
            if showControls {
                controls
                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .leading)))
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, showControls ? 7 : 13)
        .padding(.vertical, 5)
    }

    var body: some View {
        let capsule = Capsule(style: .continuous)
        let alerting = pomodoro.phaseAlertActive
        let pulsing = alerting && !reduceMotion
        ZStack {
            // Keeps the panel frame constant across hover so NSWindow never resizes or jitters.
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
                            colors: [ledColor.opacity(alerting ? (alertPulse ? 0.34 : 0.14) : (pomodoro.paused ? 0.04 : 0.14)), .clear],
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
                            alerting
                                ? LinearGradient(
                                    colors: [ledColor.opacity(alertPulse ? 0.95 : 0.35), Color.white.opacity(alertPulse ? 0.65 : 0.20)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                : LinearGradient(
                                    colors: [Color.white.opacity(0.28), ledColor.opacity(0.24), Color.white.opacity(0.06)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                            lineWidth: alerting ? 1.5 : 0.8
                        )
                        .allowsHitTesting(false)
                    )
                    .shadow(color: alerting ? ledColor.opacity(alertPulse ? 0.62 : 0.15) : .black.opacity(0.45),
                            radius: alerting ? (alertPulse ? 9 : 4) : 5,
                            y: alerting ? 0 : 2)
                }
                .scaleEffect(pulsing && alertPulse ? 1.03 : 1.0)
                .contentShape(capsule)
                .onTapGesture {
                    if pomodoro.phaseAlertActive {
                        pomodoro.clearPhaseAlert()
                        app.clearTimerAlert()
                    }
                }
                .onHover { inside in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        hovering = inside
                    }
                }
                .onAppear {
                    if pomodoro.phaseAlertActive && !reduceMotion {
                        withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) {
                            alertPulse = true
                        }
                    }
                }
                .onChange(of: pomodoro.phaseAlertActive) { _, active in
                    if active && !reduceMotion {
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

let hudShadowPadX: CGFloat = 36
let hudShadowPadTop: CGFloat = 34
let hudShadowPadBottom: CGFloat = 36

func visualHUDRect(for window: NSWindow) -> CGRect {
    let f = window.frame
    let padX = min(hudShadowPadX, max(0, (f.width - 48) / 2))
    let padTop = min(hudShadowPadTop, max(0, (f.height - 24) / 2))
    let padBottom = min(hudShadowPadBottom, max(0, (f.height - 24) / 2))
    return CGRect(
        x: f.minX + padX,
        y: f.minY + padBottom,
        width: max(0, f.width - padX * 2),
        height: max(0, f.height - padTop - padBottom)
    )
}

func pomodoroHUDFrame(avatar: CGRect?, peek: CGRect?, isTucked: Bool, bounds: CGRect, size: CGSize) -> CGRect {
    let visualGap: CGFloat = 6
    let padX = min(hudShadowPadX, max(0, (size.width - 48) / 2))
    let padTop = min(hudShadowPadTop, max(0, (size.height - 24) / 2))
    let padBottom = min(hudShadowPadBottom, max(0, (size.height - 24) / 2))
    let anchor: CGRect
    if isTucked, let peek {
        anchor = peek
    } else if let avatar {
        anchor = avatar
    } else {
        return CGRect(x: bounds.maxX - size.width - 16, y: bounds.minY + 16, width: size.width, height: size.height)
    }
    var x = anchor.midX - size.width / 2
    var y: CGFloat
    if isTucked {
        // Place neatly next to the edge peek tab, staying fully inside visibleFrame
        if anchor.minX <= bounds.minX + 12 {
            x = anchor.maxX - padX + visualGap
            y = anchor.midY - size.height / 2
        } else if anchor.maxX >= bounds.maxX - 12 {
            x = anchor.minX - size.width + padX - visualGap
            y = anchor.midY - size.height / 2
        } else if anchor.minY <= bounds.minY + 12 {
            y = anchor.maxY - padBottom + visualGap
        } else {
            y = anchor.minY - size.height + padTop - visualGap
        }
    } else {
        // Prefer directly below the mascot; flip above if near bottom edge
        y = anchor.minY - size.height + padTop - visualGap
        if y < bounds.minY + 2 {
            y = anchor.maxY - padBottom + visualGap
        }
    }
    x = min(max(bounds.minX + 2, x), bounds.maxX - size.width - 2)
    y = min(max(bounds.minY + 2, y), bounds.maxY - size.height - 2)
    return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
}

extension CompanionDelegate {
    func syncPomodoroHUD() {
        let shouldShow = figure.pomodoro.isActive && figure.pomodoro.config.showTimer
        guard shouldShow else {
            pomodoroWindow?.orderOut(nil)
            if bubble?.isVisible == true { alignBubble() }
            return
        }
        if pomodoroWindow == nil {
            let w = FloatingFigure(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.hidesOnDeactivate = false
            w.level = .petOverlay
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            let host = NSHostingView(rootView: PomodoroHUDView(
                app: figure,
                pomodoro: figure.pomodoro,
                onTogglePause: { [weak self] in
                    self?.figure.clearTimerAlert()
                    self?.figure.pomodoro.clearPhaseAlert()
                    self?.figure.pomodoro.togglePause()
                },
                onStop: { [weak self] in
                    self?.figure.clearTimerAlert()
                    self?.figure.pomodoro.stop()
                },
                onLayoutChange: { [weak self] in self?.alignPomodoroHUD() }
            ))
            w.contentView = host
            pomodoroWindow = w
            pomodoroHost = host
        }
        alignPomodoroHUD()
        if let w = pomodoroWindow {
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            w.level = .petOverlay
            w.alphaValue = SmartBehaviorRuntime.shared.hiddenForFullscreenVideo ? 0 : 1
            w.orderFrontRegardless()
            if let p = panel, p.isVisible, p.isOnActiveSpace, !isTucked {
                w.order(.below, relativeTo: p.windowNumber)
            }
        }
        if bubble?.isVisible == true { alignBubble() }
    }

    func alignPomodoroHUD(animated: Bool = false, fastMove: Bool = false) {
        guard let w = pomodoroWindow, let host = pomodoroHost else { return }
        guard figure.pomodoro.isActive && figure.pomodoro.config.showTimer else { return }
        let size: CGSize
        if fastMove && w.frame.width >= 48 && w.frame.height >= 22 {
            size = w.frame.size
        } else {
            host.layoutSubtreeIfNeeded()
            let fitting = host.fittingSize
            size = CGSize(width: max(48, ceil(fitting.width)), height: max(22, ceil(fitting.height)))
        }
        let avatar = panel?.isVisible == true ? avatarFrame() : nil
        let peek = edgeDock?.tabFrame
        let portraitDocked = isTucked && LivePortraitStore.shared.expectsPortraitOnScreen
        let effectiveTucked = isTucked && !portraitDocked
        let ref = (effectiveTucked ? peek : avatar) ?? avatar ?? peek ?? CGRect(x: 0, y: 0, width: 96, height: 96)
        guard let screen = activeScreen(ref) else { return }
        let frame = pomodoroHUDFrame(avatar: avatar, peek: peek, isTucked: effectiveTucked, bounds: screen.visibleFrame, size: size)
        if fastMove {
            w.setFrameOrigin(frame.origin)
        } else if animated && w.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                w.animator().setFrame(frame, display: true)
            }
        } else if w.frame.size == frame.size {
            w.setFrameOrigin(frame.origin)
        } else {
            w.setFrame(frame, display: true)
        }
    }
}
