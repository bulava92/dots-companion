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
        case .idle: return "Помодоро"
        case .work: return "Фокус"
        case .shortBreak: return "Перерыв"
        case .longBreak: return "Большой перерыв"
        }
    }

    var shortLabel: String {
        switch self {
        case .idle: return "Помодоро"
        case .work: return "Фокус"
        case .shortBreak: return "Перерыв"
        case .longBreak: return "Отдых"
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

    var onPhaseTransition: ((_ entered: PomodoroPhase, _ completedPeriod: Int, _ totalPeriods: Int) -> Void)?
    var onStateChanged: (() -> Void)?
    var stateFileURL: URL?

    private var timerTask: Task<Void, Never>?
    private var defaults: UserDefaults

    init(defaults: UserDefaults = .standard, stateFileURL: URL? = nil) {
        self.defaults = defaults
        self.config = PomodoroConfig.load(from: defaults)
        self.stateFileURL = stateFileURL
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
        phase = .work
        paused = false
        currentPeriod = 1
        remainingSeconds = max(1, config.workMinutes * 60)
        startLoop()
        writeStateFile()
        onStateChanged?()
    }

    func stop() {
        timerTask?.cancel()
        timerTask = nil
        phase = .idle
        paused = false
        currentPeriod = 0
        remainingSeconds = 0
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
        writeStateFile()
        onStateChanged?()
    }

    func resume() {
        guard isActive, paused else { return }
        paused = false
        startLoop()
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
        startLoop()
        writeStateFile()
        onPhaseTransition?(phase, completedPeriod, config.periods)
        onStateChanged?()
    }
}

struct PomodoroHUDView: View {
    @ObservedObject var app: Companion
    @ObservedObject var pomodoro: PomodoroController
    let onTogglePause: () -> Void
    let onStop: () -> Void
    var onLayoutChange: (() -> Void)? = nil
    @State private var hovering = false

    private var ledColor: Color {
        if pomodoro.paused { return Color(red: 0.58, green: 0.63, blue: 0.72) }
        switch pomodoro.phase {
        case .idle, .work: return app.eyeColor.swiftUIColor
        case .shortBreak: return Color(red: 0.45, green: 1.0, blue: 0.84)
        case .longBreak: return Color(red: 0.76, green: 0.72, blue: 1.0)
        }
    }

    private var ledGlow: Color {
        if pomodoro.paused { return .clear }
        switch pomodoro.phase {
        case .idle, .work: return app.eyeColor.swiftUIColor
        case .shortBreak: return Color(red: 0.22, green: 0.92, blue: 0.72)
        case .longBreak: return Color(red: 0.62, green: 0.46, blue: 1.0)
        }
    }

    private var bezelGradient: LinearGradient {
        switch app.skin {
        case .obsidian:
            return LinearGradient(
                colors: [Color(red: 0.30, green: 0.33, blue: 0.39).opacity(0.94),
                         Color(red: 0.12, green: 0.135, blue: 0.17).opacity(0.97)],
                startPoint: .top, endPoint: .bottom
            )
        case .ceramic:
            return LinearGradient(
                colors: [Color(red: 0.93, green: 0.93, blue: 0.91).opacity(0.98),
                         Color(red: 0.72, green: 0.74, blue: 0.77).opacity(0.98)],
                startPoint: .top, endPoint: .bottom
            )
        case .copper:
            return LinearGradient(
                colors: [Color(red: 0.78, green: 0.48, blue: 0.30).opacity(0.95),
                         Color(red: 0.28, green: 0.17, blue: 0.12).opacity(0.98)],
                startPoint: .top, endPoint: .bottom
            )
        case .smoked:
            return LinearGradient(
                colors: [Color(red: 0.34, green: 0.38, blue: 0.46).opacity(0.62),
                         Color(red: 0.14, green: 0.16, blue: 0.22).opacity(0.76)],
                startPoint: .top, endPoint: .bottom
            )
        }
    }

    private var rimColors: [Color] {
        switch app.skin {
        case .obsidian: return [Color.white.opacity(0.36), ledGlow.opacity(0.28), Color.white.opacity(0.08)]
        case .ceramic: return [Color.white.opacity(0.85), Color.black.opacity(0.14), Color.white.opacity(0.45)]
        case .copper: return [Color(red: 1.0, green: 0.76, blue: 0.56).opacity(0.65), ledGlow.opacity(0.26), Color(red: 0.35, green: 0.18, blue: 0.10).opacity(0.5)]
        case .smoked: return [Color.white.opacity(0.45), ledGlow.opacity(0.35), Color.white.opacity(0.15)]
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: 7.5, style: .continuous)
        VStack(spacing: 3) {
            Text(pomodoro.formattedTime)
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .tracking(0.4)
                .foregroundStyle(ledColor)
                .shadow(color: ledGlow.opacity(0.95), radius: 4)
            if pomodoro.config.periods > 1 {
                HStack(spacing: 2.5) {
                    ForEach(1...max(1, pomodoro.config.periods), id: \.self) { idx in
                        let filled = idx <= pomodoro.currentPeriod
                        let current = idx == pomodoro.currentPeriod && pomodoro.phase == .work
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(filled ? ledColor.opacity(current ? 1.0 : 0.55) : Color.white.opacity(0.16))
                            .frame(width: current ? 7 : 3.5, height: 2.2)
                            .shadow(color: current ? ledGlow.opacity(0.9) : .clear, radius: 2)
                    }
                }
            }
        }
        .opacity(hovering ? 0.18 : 1.0)
        .overlay {
            if hovering {
                HStack(spacing: 6) {
                    Button(action: onTogglePause) {
                        Image(systemName: pomodoro.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(ledColor)
                            .frame(width: 18, height: 18)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                            .frame(width: 18, height: 18)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.055, green: 0.065, blue: 0.095).opacity(0.95),
                        Color(red: 0.024, green: 0.028, blue: 0.044).opacity(0.98)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.18),
                        Color.white.opacity(0.04),
                        Color.clear
                    ],
                    startPoint: .top,
                    endPoint: .center
                )
                RadialGradient(
                    colors: [ledGlow.opacity(0.14), Color.clear],
                    center: .center,
                    startRadius: 1,
                    endRadius: 28
                )
            }
            .clipShape(innerShape)
        }
        .padding(1.8)
        .background {
            ZStack {
                if app.skin == .smoked { ResultVibrancy() }
                bezelGradient
            }
            .clipShape(shape)
        }
        .overlay(
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: rimColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
        .shadow(color: ledGlow.opacity(0.14), radius: 6, y: 0)
        .onHover { hovering = $0 }
        .fixedSize()
        .padding(2)
    }
}

func pomodoroHUDFrame(avatar: CGRect?, peek: CGRect?, isTucked: Bool, bounds: CGRect, size: CGSize) -> CGRect {
    let gap: CGFloat = 6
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
            x = anchor.maxX + gap
            y = anchor.midY - size.height / 2
        } else if anchor.maxX >= bounds.maxX - 12 {
            x = anchor.minX - size.width - gap
            y = anchor.midY - size.height / 2
        } else if anchor.minY <= bounds.minY + 12 {
            y = anchor.maxY + gap
        } else {
            y = anchor.minY - size.height - gap
        }
    } else {
        // Prefer directly below the mascot; flip above if near bottom edge
        y = anchor.minY - size.height - gap
        if y < bounds.minY + 6 {
            y = anchor.maxY + gap
        }
    }
    x = min(max(bounds.minX + 6, x), bounds.maxX - size.width - 6)
    y = min(max(bounds.minY + 6, y), bounds.maxY - size.height - 6)
    return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
}
