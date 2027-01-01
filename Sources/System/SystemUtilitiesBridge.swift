import AppKit
import SwiftUI
import Combine
import Foundation
import IOKit
import IOKit.ps
import CoreGraphics
import Darwin

// MARK: - Formatting Helpers

func formatDurationCompact(_ seconds: Int) -> String {
    let clamped = max(0, seconds)
    let h = clamped / 3600
    let m = (clamped % 3600) / 60
    let s = clamped % 60
    if h > 0 { return m > 0 ? L("\(h)ч \(m)м", "\(h)h \(m)m") : L("\(h)ч", "\(h)h") }
    if m > 0 { return L("\(m)м", "\(m)m") }
    return L("\(s)с", "\(s)s")
}

func formatTimeHHMM(_ date: Date?) -> String {
    guard let date else { return "—" }
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "ru_RU")
    fmt.dateFormat = "HH:mm"
    return fmt.string(from: date)
}

func formatMinuteOfDay(_ minute: Int) -> String {
    let clamped = ((minute % 1440) + 1440) % 1440
    return String(format: "%02d:%02d", clamped / 60, clamped % 60)
}

// MARK: - Weekly Schedule Engine

struct ScheduleWindow: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    /// 1 = Пн, 2 = Вт, 3 = Ср, 4 = Чт, 5 = Пт, 6 = Сб, 7 = Вс
    var weekdays: [Int] = [1, 2, 3, 4, 5, 6, 7]
    var startMinute: Int = 8 * 60
    var endMinute: Int = 23 * 60
    var action: String

    func matches(weekday: Int, minuteOfDay: Int) -> Bool {
        guard !weekdays.isEmpty else { return false }
        if startMinute == endMinute {
            return weekdays.contains(weekday)
        }
        if startMinute < endMinute {
            return weekdays.contains(weekday) && minuteOfDay >= startMinute && minuteOfDay < endMinute
        } else {
            // Crosses midnight: [startMinute..1440) on weekday OR [0..endMinute) on next weekday
            if minuteOfDay >= startMinute && weekdays.contains(weekday) {
                return true
            }
            let prevDay = weekday == 1 ? 7 : weekday - 1
            if minuteOfDay < endMinute && weekdays.contains(prevDay) {
                return true
            }
            return false
        }
    }
}

struct WeeklyScheduleConfig: Codable, Equatable {
    var enabled: Bool = false
    var fallbackAction: String
    var windows: [ScheduleWindow]

    static func defaultLidAwake() -> WeeklyScheduleConfig {
        WeeklyScheduleConfig(
            enabled: false,
            fallbackAction: LidScheduleAction.normal.rawValue,
            windows: [
                ScheduleWindow(weekdays: [1, 2, 3, 4, 5, 6, 7], startMinute: 8 * 60, endMinute: 23 * 60, action: LidScheduleAction.keepAwake.rawValue),
                ScheduleWindow(weekdays: [1, 2, 3, 4, 5, 6, 7], startMinute: 23 * 60, endMinute: 8 * 60, action: LidScheduleAction.normal.rawValue)
            ]
        )
    }

    static func defaultMagSafe() -> WeeklyScheduleConfig {
        WeeklyScheduleConfig(
            enabled: false,
            fallbackAction: MagSafeLEDMode.system.rawValue,
            windows: [
                ScheduleWindow(weekdays: [1, 2, 3, 4, 5, 6, 7], startMinute: 8 * 60, endMinute: 23 * 60, action: MagSafeLEDMode.system.rawValue),
                ScheduleWindow(weekdays: [1, 2, 3, 4, 5, 6, 7], startMinute: 23 * 60, endMinute: 8 * 60, action: MagSafeLEDMode.off.rawValue)
            ]
        )
    }

    func activeAction(at date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        let isoWeekday = Self.isoWeekday(fromCalendarWeekday: comps.weekday ?? 2)
        let minute = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        for window in windows {
            if window.matches(weekday: isoWeekday, minuteOfDay: minute) {
                return window.action
            }
        }
        return fallbackAction
    }

    func nextBoundary(after date: Date, calendar: Calendar = .current) -> Date? {
        guard enabled, !windows.isEmpty else { return nil }
        let current = activeAction(at: date, calendar: calendar)
        var probe = calendar.date(byAdding: .minute, value: 1, to: date) ?? date.addingTimeInterval(60)
        // Align to minute boundary
        let sec = calendar.component(.second, from: probe)
        probe = probe.addingTimeInterval(TimeInterval(-sec))
        // Check up to 7 days in 5-min coarse steps, then refine by 1 min
        for step in 0..<(7 * 24 * 12) {
            let candidate = probe.addingTimeInterval(TimeInterval(step * 300))
            if activeAction(at: candidate, calendar: calendar) != current {
                let back = max(probe, candidate.addingTimeInterval(-300))
                for m in 0...5 {
                    let fine = back.addingTimeInterval(TimeInterval(m * 60))
                    if activeAction(at: fine, calendar: calendar) != current {
                        return fine
                    }
                }
                return candidate
            }
        }
        return nil
    }

    static func isoWeekday(fromCalendarWeekday w: Int) -> Int {
        // Apple Calendar: 1 = Sunday, 2 = Monday ... 7 = Saturday -> ISO: 1 = Mon ... 7 = Sun
        w == 1 ? 7 : (w - 1)
    }
}

enum LidScheduleAction: String, CaseIterable, Identifiable {
    case normal = "normal"
    case keepAwake = "keep_awake"
    case minutes15 = "minutes15"
    case hour1 = "hour1"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .normal: return LT("Штатный сон")
        case .keepAwake: return LT("Удерживать активным")
        case .minutes15: return LT("15 мин при закрытии")
        case .hour1: return LT("1 час при закрытии")
        }
    }
}

// MARK: - Lid Awake Models

struct LidAwakeSettingsModel: Codable, Equatable {
    var requested: Bool = false
    var acOnly: Bool = false
    var batteryLimit: Int = 20
    var displaySleepOnLidClose: Bool = false
    var lockOnLidClose: Bool = true
    var soundOnLidClose: Bool = true
    var lidCloseSoundVolume: Int = 100
    var skipLidActionsWithExternalDisplay: Bool = true
    var thermalProtection: Bool = true
    var notifications: Bool = false
    var maxDuration: Int = 43200
    var expiresAt: Double? = nil
    var temporaryModeIsScheduled: Bool = false
    var schedule: WeeklyScheduleConfig = .defaultLidAwake()
}

struct LidAwakePowerInfo: Codable, Equatable {
    var batteryPercent: Int? = nil
    var onAC: Bool = true
}

struct LidAwakeSnapshot: Equatable {
    var installed: Bool = true
    var state: String = "disabled"
    var reason: String = LT("Выключен")
    var remainingSeconds: Int? = nil
    var onAC: Bool = true
    var batteryPercent: Int? = nil
    var thermal: String = "nominal"
    var lidClosed: Bool = false
    var externalDisplayConnected: Bool = false
    var settings: LidAwakeSettingsModel = LidAwakeSettingsModel()
    var scheduleNextDate: Date? = nil

    var isEnabled: Bool { state == "enabled" }
    var isTemporary: Bool { settings.expiresAt != nil && (remainingSeconds ?? 0) > 0 }
    var scheduleEnabled: Bool { settings.schedule.enabled }

    var shortStatusLabel: String {
        switch state {
        case "enabled":
            if let rem = remainingSeconds, rem > 0 {
                return L("Активен (\(formatDurationCompact(rem)))", "Active (\(formatDurationCompact(rem)))")
            }
            return LT("Включён")
        case "disabled":
            return LT("Выключен")
        default:
            return reason.isEmpty ? LT("Приостановлен") : reason
        }
    }

    var thermalLabel: String {
        switch thermal {
        case "nominal": return LT("Норма")
        case "fair": return LT("Повышена")
        case "serious": return LT("Высокая")
        case "critical": return LT("Критическая")
        default: return thermal
        }
    }
}

// MARK: - MagSafe Dark Models

enum MagSafeLEDMode: String, CaseIterable, Identifiable {
    case system = "system"
    case off = "off"
    case green = "green"
    case orange = "orange"
    case flash = "flash"
    case blinkSlow = "blink-slow"
    case blinkFast = "blink-fast"
    case blinkOff = "blink-off"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return LT("Штатный")
        case .off: return LT("Выключен")
        case .green: return LT("Зелёный")
        case .orange: return LT("Оранжевый")
        case .flash: return LT("Вспышка")
        case .blinkSlow: return LT("Медл. мигание")
        case .blinkFast: return LT("Быстр. мигание")
        case .blinkOff: return LT("Мигнуть и выкл")
        }
    }

    var shortTitle: String {
        switch self {
        case .system: return LT("Штатный")
        case .off: return LT("Выкл")
        case .green: return LT("Зелёный")
        case .orange: return LT("Оранжевый")
        case .flash: return LT("Вспышка")
        case .blinkSlow: return LT("Медленно")
        case .blinkFast: return LT("Быстро")
        case .blinkOff: return LT("Мигнуть")
        }
    }

    var symbol: String {
        switch self {
        case .system: return "bolt.circle"
        case .off: return "moon.circle"
        case .green: return "circle.fill"
        case .orange: return "circle.fill"
        case .flash: return "sparkles"
        case .blinkSlow: return "waveform.path.ecg"
        case .blinkFast: return "bolt.horizontal.circle"
        case .blinkOff: return "power.circle"
        }
    }

    var tintColor: Color {
        switch self {
        case .system: return Color(red: 0.48, green: 0.74, blue: 1.0)
        case .off: return Color.secondary
        case .green: return Color(red: 0.24, green: 0.88, blue: 0.48)
        case .orange: return Color(red: 1.0, green: 0.58, blue: 0.16)
        case .flash: return Color(red: 1.0, green: 0.82, blue: 0.36)
        case .blinkSlow: return Color(red: 1.0, green: 0.66, blue: 0.28)
        case .blinkFast: return Color(red: 1.0, green: 0.42, blue: 0.26)
        case .blinkOff: return Color(red: 0.74, green: 0.64, blue: 0.96)
        }
    }

    /// Exact AppleSMC ACLC byte mapping
    static func fromSMCByte(_ raw: String) -> MagSafeLEDMode? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let direct = MagSafeLEDMode(rawValue: trimmed) { return direct }
        switch trimmed {
        case "0": return .system
        case "1": return .off
        case "3": return .green
        case "4": return .orange
        case "5": return .flash
        case "6": return .blinkSlow
        case "7": return .blinkFast
        case "19": return .blinkOff
        default: return nil
        }
    }
}

struct MagSafeConfigModel: Codable, Equatable {
    var manualMode: String = MagSafeLEDMode.system.rawValue
    var manualUntilBoundary: Double? = nil
    var timerMode: String? = nil
    var timerExpiresAt: Double? = nil
    var schedule: WeeklyScheduleConfig = .defaultMagSafe()
    var workingMode: String = MagSafeLEDMode.orange.rawValue
    var successMode: String = MagSafeLEDMode.green.rawValue
    var errorMode: String = MagSafeLEDMode.blinkFast.rawValue
    var successSeconds: Int = 5
    var errorSeconds: Int = 5
    var successNotifications: Bool = false
    var errorNotifications: Bool = false
}

struct MagSafeSnapshot: Equatable {
    var installed: Bool = true
    var hardwareSupported: Bool = true
    var currentMode: MagSafeLEDMode = .system
    var config: MagSafeConfigModel = MagSafeConfigModel()
    var scheduleNextDate: Date? = nil
    var automationMode: MagSafeLEDMode? = nil
    var automationExpiresAt: Double? = nil

    var scheduleEnabled: Bool { config.schedule.enabled }
    var workingMode: String { config.workingMode }
    var successMode: String { config.successMode }
    var errorMode: String { config.errorMode }
    var successSeconds: Int { config.successSeconds }
    var errorSeconds: Int { config.errorSeconds }
    var successNotifications: Bool { config.successNotifications }
    var errorNotifications: Bool { config.errorNotifications }

    var remainingTimerSeconds: Int? {
        guard let exp = config.timerExpiresAt else { return nil }
        let rem = Int(ceil(exp - Date().timeIntervalSince1970))
        return rem > 0 ? rem : nil
    }

    var hasActiveTimer: Bool { remainingTimerSeconds != nil }

    var timerStatusText: String {
        guard let rem = remainingTimerSeconds, let mRaw = config.timerMode,
              let mode = MagSafeLEDMode(rawValue: mRaw) else { return "" }
        return L("\(mode.title) — осталось \(formatDurationCompact(rem))", "\(mode.title) — \(formatDurationCompact(rem)) left")
    }

    var shortStatusLabel: String { currentMode.title }
}

// MARK: - Autonomous Unix Socket Daemon Client

enum DotsDaemonClient {
    static let socketPath = "/var/run/dots-companion.sock"
    static let daemonDest = "/usr/local/libexec/dots-companion-daemon"
    static let plistDest = "/Library/LaunchDaemons/guru.shd.alya.daemon.plist"

    nonisolated static func send(_ command: String) -> (status: Int32, body: String)? {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var tv = timeval(tv_sec: 1, tv_usec: 500_000)
        _ = withUnsafePointer(to: &tv) {
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, $0, socklen_t(MemoryLayout<timeval>.size))
        }
        _ = withUnsafePointer(to: &tv) {
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, $0, socklen_t(MemoryLayout<timeval>.size))
        }

        var addr = sockaddr_un()
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        socketPath.withCString { src in
            withUnsafeMutablePointer(to: &addr.sun_path) { dst in
                dst.withMemoryRebound(to: CChar.self, capacity: maxLen) { ptr in
                    strncpy(ptr, src, maxLen - 1)
                    ptr[maxLen - 1] = 0
                }
            }
        }

        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return nil }

        let line = command + "\n"
        let written = line.withCString { ptr in Darwin.write(fd, ptr, strlen(ptr)) }
        guard written > 0 else { return nil }

        var buf = [UInt8](repeating: 0, count: 512)
        let n = Darwin.read(fd, &buf, buf.count - 1)
        guard n > 0 else { return nil }
        let raw = String(decoding: buf.prefix(Int(n)), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = raw.split(separator: "\t", maxSplits: 1)
        guard let first = parts.first, let code = Int32(first) else { return nil }
        let body = parts.count > 1 ? String(parts[1]) : ""
        return (code, body)
    }

    nonisolated static func isAlive() -> Bool {
        send("ping")?.status == 0
    }
}

// MARK: - Native Hardware Sensors (IOKit + CoreGraphics)

enum NativeHardwareSensors {
    static func readPowerInfo() -> LidAwakePowerInfo {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return LidAwakePowerInfo(batteryPercent: nil, onAC: true)
        }
        var onAC = true
        var pct: Int? = nil
        for item in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, item)?.takeUnretainedValue() as? [String: Any] else { continue }
            if let state = desc[kIOPSPowerSourceStateKey as String] as? String {
                onAC = (state == kIOPSACPowerValue as String)
            }
            if let cur = desc[kIOPSCurrentCapacityKey as String] as? Int,
               let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int, maxCap > 0 {
                pct = Int((Double(cur) / Double(maxCap) * 100.0).rounded())
            }
        }
        return LidAwakePowerInfo(batteryPercent: pct, onAC: onAC)
    }

    static func readThermalState() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "nominal"
        }
    }

    static func isLidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(root) }
        guard let prop = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return false
        }
        return (prop as? Bool) == true
    }

    static func hasExternalDisplay() -> Bool {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return false }
        return displays.contains { CGDisplayIsBuiltin($0) == 0 }
    }

    static func sleepDisplaysNow() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        proc.arguments = ["displaysleepnow"]
        try? proc.run()
    }

    static func lockScreenNow() {
        typealias LockFn = @convention(c) () -> Void
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
           let sym = dlsym(handle, "SACLockScreenImmediate") {
            let fn = unsafeBitCast(sym, to: LockFn.self)
            fn()
            return
        }
        sleepDisplaysNow()
    }
}

// MARK: - Pure Policy Evaluators (unit-tested in --self-test)

enum AutonomousPolicy {
    static func evaluateLidAwake(
        settings: LidAwakeSettingsModel,
        power: LidAwakePowerInfo,
        thermal: String,
        now: Date
    ) -> (state: String, reason: String, remaining: Int?, updatedSettings: LidAwakeSettingsModel) {
        var updated = settings
        var remaining: Int? = nil

        if let exp = updated.expiresAt {
            let rem = Int(ceil(exp - now.timeIntervalSince1970))
            if rem <= 0 {
                updated.expiresAt = nil
                updated.temporaryModeIsScheduled = false
                if !updated.schedule.enabled {
                    updated.requested = false
                }
            } else {
                remaining = rem
            }
        }

        let effectiveRequested: Bool
        if updated.expiresAt != nil {
            effectiveRequested = true
        } else if updated.schedule.enabled {
            let action = LidScheduleAction(rawValue: updated.schedule.activeAction(at: now)) ?? .normal
            effectiveRequested = (action != .normal)
        } else {
            effectiveRequested = updated.requested
        }

        guard effectiveRequested else {
            return ("disabled", LT("Выключен"), nil, updated)
        }
        if updated.thermalProtection && (thermal == "serious" || thermal == "critical") {
            return ("paused_thermal", L("Пауза: перегрев (\(thermal))", "Paused: thermal (\(thermal))"), remaining, updated)
        }
        if updated.acOnly && !power.onAC {
            return ("paused_power", LT("Ожидание питания (AC)"), remaining, updated)
        }
        if updated.batteryLimit > 0, !power.onAC, let pct = power.batteryPercent, pct <= updated.batteryLimit {
            return ("paused_battery", L("Пауза: низкий заряд (\(pct)%)", "Paused: low battery (\(pct)%)"), remaining, updated)
        }
        if remaining != nil {
            return ("enabled", LT("Временный режим активен"), remaining, updated)
        }
        if updated.schedule.enabled {
            return ("enabled", LT("Активен по расписанию"), nil, updated)
        }
        return ("enabled", LT("Постоянный режим активен"), nil, updated)
    }

    static func resolveMagSafeMode(
        config: MagSafeConfigModel,
        automationMode: MagSafeLEDMode?,
        automationExpiresAt: Double?,
        now: Date
    ) -> MagSafeLEDMode {
        let ts = now.timeIntervalSince1970
        // 1. User timer
        if let exp = config.timerExpiresAt, exp > ts,
           let raw = config.timerMode, let mode = MagSafeLEDMode(rawValue: raw) {
            return mode
        }
        // 2. Active automation (Alya working / Codex)
        if let auto = automationMode, (automationExpiresAt == nil || (automationExpiresAt ?? 0) > ts) {
            return auto
        }
        // 3. Manual override until next schedule boundary
        if config.schedule.enabled {
            if let until = config.manualUntilBoundary, until > ts,
               let mode = MagSafeLEDMode(rawValue: config.manualMode) {
                return mode
            }
            // 4. Active schedule window
            if let mode = MagSafeLEDMode(rawValue: config.schedule.activeAction(at: now)) {
                return mode
            }
        }
        // 5. Persistent manual mode
        return MagSafeLEDMode(rawValue: config.manualMode) ?? .system
    }
}

// MARK: - Autonomous System Utilities Store

@MainActor
final class SystemUtilitiesStore: ObservableObject {
    static let magSafeFollowWorkingKey = "magsafe-follow-alya-working"

    static var supportDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DotsCompanion", isDirectory: true)
    }
    static var lidConfigFile: URL { supportDir.appendingPathComponent("lid-awake.json") }
    static var magSafeConfigFile: URL { supportDir.appendingPathComponent("magsafe.json") }
    static var logFile: URL { supportDir.appendingPathComponent("system-utilities.log") }

    @Published var daemonRunning: Bool = false
    @Published var cliToolsInstalled: Bool = false
    @Published var lidAwakeModuleEnabled: Bool {
        didSet {
            CompanionModulePrefs.lidAwakeEnabled = lidAwakeModuleEnabled
            syncModuleEngineState()
        }
    }
    @Published var magSafeModuleEnabled: Bool {
        didSet {
            CompanionModulePrefs.magSafeEnabled = magSafeModuleEnabled
            syncModuleEngineState()
        }
    }
    @Published var lidAwake = LidAwakeSnapshot()
    @Published var magSafe = MagSafeSnapshot()
    @Published var isBusy = false
    @Published var lastError: String? = nil
    @Published var diagnosticsText: String? = nil
    @Published var magSafeFollowWorking: Bool {
        didSet {
            UserDefaults.standard.set(magSafeFollowWorking, forKey: Self.magSafeFollowWorkingKey)
        }
    }

    private var engineTimer: Timer?
    private var currentEngineInterval: TimeInterval = 0
    private var panelWindowOpen: Bool = false
    private var powerRunLoopSource: CFRunLoopSource?
    private var lastAppliedSleepEnabled: Bool? = nil
    private var lastAppliedLEDMode: MagSafeLEDMode? = nil
    private var previousLidClosed: Bool = false
    private var lidCloseSoundPlayer: NSSound?

    init() {
        self.lidAwakeModuleEnabled = CompanionModulePrefs.lidAwakeEnabled
        self.magSafeModuleEnabled = CompanionModulePrefs.magSafeEnabled
        self.magSafeFollowWorking = UserDefaults.standard.bool(forKey: Self.magSafeFollowWorkingKey)
        loadPersistedConfigs()
        if lidAwakeModuleEnabled {
            previousLidClosed = NativeHardwareSensors.isLidClosed()
        }
        syncModuleEngineState()
    }

    var anyModuleEnabled: Bool { lidAwakeModuleEnabled || magSafeModuleEnabled }

    private func syncModuleEngineState() {
        if anyModuleEnabled {
            startEngine()
        } else {
            stopEngine()
        }
    }

    func startEngine() {
        stopEngine()
        guard anyModuleEnabled else { return }
        installPowerObserver()
        reconcileAll(forceDaemonSync: true)
        updateEngineCadence()
    }

    func stopEngine() {
        engineTimer?.invalidate()
        engineTimer = nil
        currentEngineInterval = 0
        if let src = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode)
            powerRunLoopSource = nil
        }
    }

    func startPolling(interval: TimeInterval = 5.0) {
        panelWindowOpen = true
        guard anyModuleEnabled else { return }
        reconcileAll(forceDaemonSync: true)
        updateEngineCadence()
    }

    func stopPolling() {
        panelWindowOpen = false
        guard anyModuleEnabled else { stopEngine(); return }
        updateEngineCadence()
    }

    private func desiredEngineInterval() -> TimeInterval {
        let hasActiveTimer = (lidAwakeModuleEnabled && lidAwake.isTemporary)
            || (magSafeModuleEnabled && (magSafe.hasActiveTimer || magSafe.automationExpiresAt != nil))
        if hasActiveTimer { return 2.0 }
        return panelWindowOpen ? 5.0 : 15.0
    }

    private func updateEngineCadence() {
        let target = desiredEngineInterval()
        guard target != currentEngineInterval || engineTimer == nil else { return }
        engineTimer?.invalidate()
        currentEngineInterval = target
        let timer = Timer(timeInterval: target, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reconcileAll(forceDaemonSync: false)
            }
        }
        timer.tolerance = target >= 10.0 ? 3.0 : 1.0
        engineTimer = timer
        RunLoop.main.add(timer, forMode: .default)
    }

    func refreshFastFromDisk() {
        reconcileAll(forceDaemonSync: false)
    }

    func refreshAll() {
        reconcileAll(forceDaemonSync: true)
    }

    // MARK: - Persistence

    private func loadPersistedConfigs() {
        try? FileManager.default.createDirectory(at: Self.supportDir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: Self.lidConfigFile),
           let cfg = try? JSONDecoder().decode(LidAwakeSettingsModel.self, from: data) {
            lidAwake.settings = cfg
        }
        if let data = try? Data(contentsOf: Self.magSafeConfigFile),
           let cfg = try? JSONDecoder().decode(MagSafeConfigModel.self, from: data) {
            magSafe.config = cfg
        }
    }

    private func saveLidConfig() {
        try? FileManager.default.createDirectory(at: Self.supportDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(lidAwake.settings) {
            try? data.write(to: Self.lidConfigFile, options: .atomic)
        }
    }

    private func saveMagSafeConfig() {
        try? FileManager.default.createDirectory(at: Self.supportDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(magSafe.config) {
            try? data.write(to: Self.magSafeConfigFile, options: .atomic)
        }
    }

    private func appendLog(_ message: String) {
        try? FileManager.default.createDirectory(at: Self.supportDir, withIntermediateDirectories: true)
        let ts = ISO8601DateFormatter().string(from: Date())
        let line = "[\(ts)] \(message)\n"
        if let attrs = try? FileManager.default.attributesOfItem(atPath: Self.logFile.path),
           let size = attrs[.size] as? Int, size > 512_000 {
            try? FileManager.default.removeItem(at: Self.logFile)
        }
        if let fh = try? FileHandle(forWritingTo: Self.logFile) {
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf: Data(line.utf8))
            try? fh.close()
        } else {
            try? Data(line.utf8).write(to: Self.logFile, options: .atomic)
        }
    }

    // MARK: - IOKit Power Observer

    private func installPowerObserver() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { ctx in
            guard let ctx else { return }
            let store = Unmanaged<SystemUtilitiesStore>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in
                store.reconcileAll(forceDaemonSync: true)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                store.reconcileAll(forceDaemonSync: true)
            }
        }
        if let src = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            powerRunLoopSource = src
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }
    }

    // MARK: - Core Reconcile Loop

    func reconcileAll(forceDaemonSync: Bool) {
        guard anyModuleEnabled else {
            stopEngine()
            return
        }
        let now = Date()
        var wantSleepDisabled = false
        var needSleepSync = false

        if lidAwakeModuleEnabled {
            let power = NativeHardwareSensors.readPowerInfo()
            let thermal = NativeHardwareSensors.readThermalState()
            let lidClosed = NativeHardwareSensors.isLidClosed()
            let externalDisplay = NativeHardwareSensors.hasExternalDisplay()

            // Lid open/close edge transitions
            if lidClosed != previousLidClosed {
                previousLidClosed = lidClosed
                handleLidTransition(closed: lidClosed, externalDisplay: externalDisplay, now: now)
            }

            // Evaluate Lid Awake policy (batch into local copy so @Published only fires on real changes)
            let eval = AutonomousPolicy.evaluateLidAwake(
                settings: lidAwake.settings,
                power: power,
                thermal: thermal,
                now: now
            )
            var nextLid = lidAwake
            let settingsChanged = eval.updatedSettings != nextLid.settings
            nextLid.settings = eval.updatedSettings
            nextLid.state = eval.state
            nextLid.reason = eval.reason
            nextLid.remainingSeconds = eval.remaining
            nextLid.onAC = power.onAC
            nextLid.batteryPercent = power.batteryPercent
            nextLid.thermal = thermal
            nextLid.lidClosed = lidClosed
            nextLid.externalDisplayConnected = externalDisplay
            nextLid.scheduleNextDate = nextLid.settings.schedule.nextBoundary(after: now)
            if nextLid != lidAwake { lidAwake = nextLid }
            if settingsChanged { saveLidConfig() }

            wantSleepDisabled = (eval.state == "enabled")
            needSleepSync = forceDaemonSync || lastAppliedSleepEnabled != wantSleepDisabled
        }

        var targetLED = magSafe.currentMode
        var needLEDSync = false

        if magSafeModuleEnabled {
            let nextCli = FileManager.default.isExecutableFile(atPath: "/usr/local/bin/dots-led")
                && FileManager.default.isExecutableFile(atPath: "/usr/local/bin/codex-led")
            if nextCli != cliToolsInstalled { cliToolsInstalled = nextCli }

            var nextMag = magSafe
            var magConfigChanged = false
            // Evaluate MagSafe policy
            if let exp = nextMag.config.timerExpiresAt, exp <= now.timeIntervalSince1970 {
                nextMag.config.timerExpiresAt = nil
                nextMag.config.timerMode = nil
                magConfigChanged = true
            }
            if let autoExp = nextMag.automationExpiresAt, autoExp <= now.timeIntervalSince1970 {
                nextMag.automationMode = nil
                nextMag.automationExpiresAt = nil
            }
            targetLED = AutonomousPolicy.resolveMagSafeMode(
                config: nextMag.config,
                automationMode: nextMag.automationMode,
                automationExpiresAt: nextMag.automationExpiresAt,
                now: now
            )
            nextMag.currentMode = targetLED
            nextMag.scheduleNextDate = nextMag.config.schedule.nextBoundary(after: now)
            if nextMag != magSafe { magSafe = nextMag }
            if magConfigChanged { saveMagSafeConfig() }
            needLEDSync = forceDaemonSync || lastAppliedLEDMode != targetLED
        }

        if needSleepSync || needLEDSync {
            syncWithDaemon(wantSleepDisabled: wantSleepDisabled, targetLED: targetLED, syncSleep: needSleepSync, syncLED: needLEDSync)
        }
        updateEngineCadence()
    }

    private func syncWithDaemon(wantSleepDisabled: Bool, targetLED: MagSafeLEDMode, syncSleep: Bool, syncLED: Bool) {
        Task.detached(priority: .utility) {
            let alive = DotsDaemonClient.isAlive()
            guard alive else {
                await MainActor.run {
                    if self.daemonRunning { self.daemonRunning = false }
                }
                return
            }

            var sleepApplied: Bool? = nil
            var ledApplied: MagSafeLEDMode? = nil
            var ledSupported = true

            if syncSleep {
                let cmd = wantSleepDisabled ? "sleep-on" : "sleep-off"
                if DotsDaemonClient.send(cmd)?.status == 0 {
                    sleepApplied = wantSleepDisabled
                }
            }
            if syncLED {
                let res = DotsDaemonClient.send("led-\(targetLED.rawValue)")
                if res?.status == 0 {
                    ledApplied = targetLED
                } else if res?.status == 69 {
                    ledSupported = false
                }
            }

            let finalSupported = ledSupported
            let finalSleep = sleepApplied
            let finalLED = ledApplied
            await MainActor.run {
                if !self.daemonRunning { self.daemonRunning = true }
                if self.magSafe.hardwareSupported != finalSupported {
                    self.magSafe.hardwareSupported = finalSupported
                }
                if let s = finalSleep { self.lastAppliedSleepEnabled = s }
                if let l = finalLED { self.lastAppliedLEDMode = l }
            }
        }
    }

    private func handleLidTransition(closed: Bool, externalDisplay: Bool, now: Date) {
        if closed {
            // If schedule action is timed (15m or 1h), start timer on lid close
            if lidAwake.settings.schedule.enabled {
                let action = LidScheduleAction(rawValue: lidAwake.settings.schedule.activeAction(at: now))
                if action == .minutes15 {
                    lidAwake.settings.expiresAt = now.timeIntervalSince1970 + 900
                    lidAwake.settings.temporaryModeIsScheduled = true
                    saveLidConfig()
                } else if action == .hour1 {
                    lidAwake.settings.expiresAt = now.timeIntervalSince1970 + 3600
                    lidAwake.settings.temporaryModeIsScheduled = true
                    saveLidConfig()
                }
            }
            guard lidAwake.isEnabled else { return }
            if lidAwake.settings.skipLidActionsWithExternalDisplay && externalDisplay {
                appendLog("Lid closed with external display: actions skipped")
                return
            }
            appendLog("Lid closed while Lid Awake enabled: executing actions")
            if lidAwake.settings.soundOnLidClose {
                playLidCloseSound(volume: Float(lidAwake.settings.lidCloseSoundVolume) / 100.0)
            }
            let doSleep = lidAwake.settings.displaySleepOnLidClose
            let doLock = lidAwake.settings.lockOnLidClose
            if doSleep || doLock {
                Task {
                    try? await Task.sleep(nanoseconds: 650_000_000)
                    guard NativeHardwareSensors.isLidClosed() else { return }
                    if doLock { NativeHardwareSensors.lockScreenNow() }
                    else if doSleep { NativeHardwareSensors.sleepDisplaysNow() }
                }
            }
        } else {
            // Lid opened: cancel schedule-started temporary timer
            if lidAwake.settings.temporaryModeIsScheduled {
                lidAwake.settings.expiresAt = nil
                lidAwake.settings.temporaryModeIsScheduled = false
                saveLidConfig()
            }
        }
    }

    private func playLidCloseSound(volume: Float) {
        lidCloseSoundPlayer?.stop()
        let url = URL(fileURLWithPath: "/System/Library/Sounds/Tink.aiff")
        if let snd = NSSound(contentsOf: url, byReference: true) {
            snd.volume = min(max(volume, 0), 1)
            lidCloseSoundPlayer = snd
            snd.play()
        }
    }

    // MARK: - One-Click Autonomous Daemon Install / Uninstall

    func installDaemonInteractive() {
        let helpersDir = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true)
        let helperURL = helpersDir.appendingPathComponent("dots-companion-daemon")
        let dotsLedURL = helpersDir.appendingPathComponent("dots-led")
        let codexLedURL = helpersDir.appendingPathComponent("codex-led")
        guard FileManager.default.isExecutableFile(atPath: helperURL.path) else {
            lastError = LT("Не найден встроенный бинарник помощника в бандле приложения.")
            return
        }
        isBusy = true
        lastError = nil
        let src = helperURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let dlSrc = dotsLedURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let clSrc = codexLedURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let shell = """
        mkdir -p /usr/local/libexec /usr/local/bin && \
        install -m 0755 -o root -g wheel '\(src)' '\(DotsDaemonClient.daemonDest)' && \
        (test -f '\(dlSrc)' && install -m 0755 -o root -g wheel '\(dlSrc)' /usr/local/bin/dots-led || true) && \
        (test -f '\(clSrc)' && install -m 0755 -o root -g wheel '\(clSrc)' /usr/local/bin/codex-led || true) && \
        cat > '\(DotsDaemonClient.plistDest)' <<'PLIST'
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>Label</key><string>guru.shd.alya.daemon</string>
          <key>ProgramArguments</key><array><string>\(DotsDaemonClient.daemonDest)</string></array>
          <key>RunAtLoad</key><true/>
          <key>KeepAlive</key><true/>
          <key>ProcessType</key><string>Interactive</string>
          <key>StandardOutPath</key><string>/var/log/dots-companion-daemon.log</string>
          <key>StandardErrorPath</key><string>/var/log/dots-companion-daemon.log</string>
        </dict>
        </plist>
        PLIST
        chown root:wheel '\(DotsDaemonClient.plistDest)' && chmod 0644 '\(DotsDaemonClient.plistDest)' && \
        launchctl bootout system/guru.shd.alya.daemon 2>/dev/null || true && \
        launchctl bootstrap system '\(DotsDaemonClient.plistDest)' && \
        launchctl kickstart -k system/guru.shd.alya.daemon
        """
        runElevatedShell(shell) { [weak self] ok, err in
            self?.isBusy = false
            if !ok, let err { self?.lastError = err }
            self?.reconcileAll(forceDaemonSync: true)
        }
    }

    func installCLIToolsInteractive() {
        let helpersDir = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true)
        let dotsLedURL = helpersDir.appendingPathComponent("dots-led")
        let codexLedURL = helpersDir.appendingPathComponent("codex-led")
        isBusy = true
        lastError = nil
        let dlSrc = dotsLedURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let clSrc = codexLedURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let shell = "mkdir -p /usr/local/bin && install -m 0755 -o root -g wheel '\(dlSrc)' /usr/local/bin/dots-led && install -m 0755 -o root -g wheel '\(clSrc)' /usr/local/bin/codex-led"
        runElevatedShell(shell) { [weak self] ok, err in
            self?.isBusy = false
            if !ok, let err { self?.lastError = err }
            self?.reconcileAll(forceDaemonSync: false)
        }
    }

    func uninstallDaemonInteractive() {
        isBusy = true
        lastError = nil
        let shell = """
        /usr/bin/pmset -a disablesleep 0 2>/dev/null || true; \
        launchctl bootout system/guru.shd.alya.daemon 2>/dev/null || true; \
        rm -f '\(DotsDaemonClient.plistDest)' '\(DotsDaemonClient.daemonDest)' '\(DotsDaemonClient.socketPath)'
        """
        runElevatedShell(shell) { [weak self] ok, err in
            self?.isBusy = false
            if !ok, let err { self?.lastError = err }
            self?.reconcileAll(forceDaemonSync: true)
        }
    }

    private func runElevatedShell(_ command: String, completion: @escaping @MainActor (Bool, String?) -> Void) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let scriptSource = "do shell script \"\(escaped)\" with administrator privileges"
        Task.detached(priority: .userInitiated) {
            var errorInfo: NSDictionary?
            let script = NSAppleScript(source: scriptSource)
            let ok = script?.executeAndReturnError(&errorInfo) != nil
            let errMsg = errorInfo?[NSAppleScript.errorMessage] as? String
            await MainActor.run {
                completion(ok, errMsg)
            }
        }
    }

    // MARK: - Lid Awake Actions

    func lidAwakeEnable() {
        lidAwake.settings.requested = true
        lidAwake.settings.expiresAt = nil
        lidAwake.settings.temporaryModeIsScheduled = false
        saveLidConfig()
        appendLog("Lid Awake: enabled permanently")
        reconcileAll(forceDaemonSync: true)
    }

    func lidAwakeDisable() {
        lidAwake.settings.requested = false
        lidAwake.settings.expiresAt = nil
        lidAwake.settings.temporaryModeIsScheduled = false
        saveLidConfig()
        appendLog("Lid Awake: disabled")
        reconcileAll(forceDaemonSync: true)
    }

    func lidAwakeTemporary(seconds: Int) {
        let clamped = min(max(60, seconds), max(60, lidAwake.settings.maxDuration))
        lidAwake.settings.requested = true
        lidAwake.settings.expiresAt = Date().timeIntervalSince1970 + TimeInterval(clamped)
        lidAwake.settings.temporaryModeIsScheduled = false
        saveLidConfig()
        appendLog("Lid Awake: temporary \(clamped)s")
        reconcileAll(forceDaemonSync: true)
    }

    func lidAwakeCancelTimer() {
        lidAwakeDisable()
    }

    func lidAwakeSetSchedule(enabled: Bool) {
        lidAwake.settings.schedule.enabled = enabled
        saveLidConfig()
        appendLog("Lid Awake schedule: \(enabled ? "enabled" : "disabled")")
        reconcileAll(forceDaemonSync: true)
    }

    func lidAwakeSaveSchedule(_ schedule: WeeklyScheduleConfig) {
        lidAwake.settings.schedule = schedule
        saveLidConfig()
        reconcileAll(forceDaemonSync: true)
    }

    func lidAwakeUpdateSettings(_ mutate: (inout LidAwakeSettingsModel) -> Void) {
        var updated = lidAwake.settings
        mutate(&updated)
        updated.batteryLimit = min(max(updated.batteryLimit, 0), 100)
        updated.lidCloseSoundVolume = min(max(updated.lidCloseSoundVolume, 0), 100)
        updated.maxDuration = max(updated.maxDuration, 60)
        lidAwake.settings = updated
        saveLidConfig()
        reconcileAll(forceDaemonSync: true)
    }

    func lidAwakeOpenLog() {
        if !FileManager.default.fileExists(atPath: Self.logFile.path) {
            appendLog("Log initialized")
        }
        NSWorkspace.shared.open(Self.logFile)
    }

    func lidAwakeLoadDiagnostics() {
        loadUnifiedDiagnostics()
    }

    // MARK: - MagSafe Dark Actions

    func magSafeSetMode(_ mode: MagSafeLEDMode) {
        magSafe.automationMode = nil
        magSafe.automationExpiresAt = nil
        magSafe.config.manualMode = mode.rawValue
        magSafe.config.timerMode = nil
        magSafe.config.timerExpiresAt = nil
        if magSafe.config.schedule.enabled {
            magSafe.config.manualUntilBoundary = magSafe.config.schedule.nextBoundary(after: Date())?.timeIntervalSince1970
        } else {
            magSafe.config.manualUntilBoundary = nil
        }
        saveMagSafeConfig()
        appendLog("MagSafe LED: set \(mode.rawValue)")
        reconcileAll(forceDaemonSync: true)
    }

    func magSafeSetTemporary(seconds: Int, mode: MagSafeLEDMode) {
        let clamped = max(10, seconds)
        magSafe.config.timerMode = mode.rawValue
        magSafe.config.timerExpiresAt = Date().timeIntervalSince1970 + TimeInterval(clamped)
        saveMagSafeConfig()
        appendLog("MagSafe LED: timer \(clamped)s -> \(mode.rawValue)")
        reconcileAll(forceDaemonSync: true)
    }

    func magSafeCancelTimer() {
        magSafe.config.timerMode = nil
        magSafe.config.timerExpiresAt = nil
        saveMagSafeConfig()
        reconcileAll(forceDaemonSync: true)
    }

    func magSafeSetSchedule(enabled: Bool) {
        magSafe.config.schedule.enabled = enabled
        magSafe.config.manualUntilBoundary = nil
        saveMagSafeConfig()
        appendLog("MagSafe schedule: \(enabled ? "enabled" : "disabled")")
        reconcileAll(forceDaemonSync: true)
    }

    func magSafeSaveSchedule(_ schedule: WeeklyScheduleConfig) {
        magSafe.config.schedule = schedule
        magSafe.config.manualUntilBoundary = nil
        saveMagSafeConfig()
        reconcileAll(forceDaemonSync: true)
    }

    func magSafeTriggerAutomation(_ kind: String, testDuration: Int? = nil) {
        let now = Date().timeIntervalSince1970
        switch kind {
        case "working":
            magSafe.automationMode = MagSafeLEDMode(rawValue: magSafe.config.workingMode) ?? .orange
            magSafe.automationExpiresAt = testDuration.map { now + TimeInterval(max(1, $0)) }
        case "success":
            magSafe.automationMode = MagSafeLEDMode(rawValue: magSafe.config.successMode) ?? .green
            magSafe.automationExpiresAt = now + TimeInterval(max(1, magSafe.config.successSeconds))
        case "error":
            magSafe.automationMode = MagSafeLEDMode(rawValue: magSafe.config.errorMode) ?? .blinkFast
            magSafe.automationExpiresAt = now + TimeInterval(max(1, magSafe.config.errorSeconds))
        default:
            magSafe.automationMode = nil
            magSafe.automationExpiresAt = nil
        }
        reconcileAll(forceDaemonSync: true)
    }

    func syncAlyaWorkingState(_ isWorking: Bool) {
        guard magSafeModuleEnabled, magSafeFollowWorking else { return }
        magSafeTriggerAutomation(isWorking ? "working" : "success")
    }

    func magSafeUpdateCodexSettings(
        workingMode: String? = nil,
        successMode: String? = nil,
        errorMode: String? = nil,
        successSeconds: Int? = nil,
        errorSeconds: Int? = nil,
        successNotifications: Bool? = nil,
        errorNotifications: Bool? = nil
    ) {
        if let v = workingMode { magSafe.config.workingMode = v }
        if let v = successMode { magSafe.config.successMode = v }
        if let v = errorMode { magSafe.config.errorMode = v }
        if let v = successSeconds { magSafe.config.successSeconds = v }
        if let v = errorSeconds { magSafe.config.errorSeconds = v }
        if let v = successNotifications { magSafe.config.successNotifications = v }
        if let v = errorNotifications { magSafe.config.errorNotifications = v }
        saveMagSafeConfig()
    }

    func magSafeOpenLog() { lidAwakeOpenLog() }
    func magSafeLoadDiagnostics() { loadUnifiedDiagnostics() }

    private func loadUnifiedDiagnostics() {
        Task.detached(priority: .utility) {
            let ping = DotsDaemonClient.send("ping")
            let sleep = DotsDaemonClient.send("sleep-status")
            let ledProbe = DotsDaemonClient.send("led-probe")
            let ledStatus = DotsDaemonClient.send("led-status")
            await MainActor.run {
                let lid = self.lidAwake
                let ms = self.magSafe
                self.diagnosticsText = """
                Dots Companion — \(L("Автономная диагностика", "Offline Diagnostics"))
                ---------------------------------------
                \(L("Системный помощник", "System Helper")): \(ping?.status == 0 ? L("работает (\(DotsDaemonClient.socketPath))", "running (\(DotsDaemonClient.socketPath))") : L("не запущен", "not running"))
                pmset sleepdisabled: \(sleep?.body ?? L("нет ответа", "no response"))
                MagSafe SMC ACLC probe: \(ledProbe?.body ?? L("нет ответа", "no response"))
                MagSafe SMC ACLC raw: \(ledStatus?.body ?? L("нет ответа", "no response"))

                [Lid Awake]
                \(L("Состояние", "State")): \(lid.state) (\(lid.reason))
                \(L("Питание", "Power")): \(lid.onAC ? "AC" : LT("Батарея")) \(lid.batteryPercent.map { "\($0)%" } ?? "")
                \(L("Крышка", "Lid")): \(lid.lidClosed ? L("закрыта", "closed") : L("открыта", "open")) | \(L("Внешний монитор", "External display")): \(lid.externalDisplayConnected ? L("да", "yes") : L("нет", "no"))
                \(L("Нагрев", "Thermal")): \(lid.thermal)
                \(L("Расписание", "Schedule")): \(lid.scheduleEnabled ? L("вкл (смена в \(formatTimeHHMM(lid.scheduleNextDate)))", "on (next at \(formatTimeHHMM(lid.scheduleNextDate)))") : L("выкл", "off"))

                [MagSafe LED]
                \(L("Целевой режим", "Target mode")): \(ms.currentMode.rawValue) (\(ms.currentMode.title))
                \(L("Таймер", "Timer")): \(ms.hasActiveTimer ? ms.timerStatusText : L("нет", "none"))
                \(L("Расписание", "Schedule")): \(ms.scheduleEnabled ? L("вкл (смена в \(formatTimeHHMM(ms.scheduleNextDate)))", "on (next at \(formatTimeHHMM(ms.scheduleNextDate)))") : L("выкл", "off"))

                \(L("Конфиги", "Config dir")): \(Self.supportDir.path)
                """
            }
        }
    }
}
