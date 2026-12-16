import AppKit
import SwiftUI
import Combine
import CoreAudio
import Network
import Darwin

// MARK: - Global CoreAudio Microphone Mute Controller

@MainActor
final class SystemMicController {
    private static let savedVolumeKey = "mic-saved-input-volume"
    private static var savedVolumeBeforeMute: Float32 = {
        let saved = UserDefaults.standard.float(forKey: savedVolumeKey)
        return saved > 0.01 ? saved : 0.75
    }()

    // A HAL plug-in may block even for a property read. Keep the periodic
    // poll off the main actor and leave mute changes serialized on it.
    static func readStatus() async -> (inUse: Bool, muted: Bool) {
        await Task.detached(priority: .utility) {
            (isMicrophoneInUse(), isMuted())
        }.value
    }

    nonisolated static func defaultInputDeviceID() -> AudioDeviceID? {
        var devID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let err = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID)
        guard err == noErr, devID != kAudioObjectUnknown else { return nil }
        return devID
    }

    nonisolated static func isMuted() -> Bool {
        guard let devID = defaultInputDeviceID() else { return false }
        for element: UInt32 in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element
            )
            if AudioObjectHasProperty(devID, &addr) {
                var muted: UInt32 = 0
                var size = UInt32(MemoryLayout<UInt32>.size)
                if AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &muted) == noErr, muted != 0 {
                    return true
                }
            }
        }
        if let vol = readInputVolume(devID: devID) {
            return vol <= 0.001
        }
        return false
    }

    @discardableResult
    static func setMuted(_ mute: Bool) -> Bool {
        guard let devID = defaultInputDeviceID() else { return false }
        if mute {
            if let cur = readInputVolume(devID: devID), cur > 0.01 {
                savedVolumeBeforeMute = cur
                UserDefaults.standard.set(cur, forKey: savedVolumeKey)
            }
            writeMuteProperty(devID: devID, mute: true)
            writeInputVolume(devID: devID, volume: 0.0)
        } else {
            writeMuteProperty(devID: devID, mute: false)
            let target = max(0.25, savedVolumeBeforeMute)
            if let cur = readInputVolume(devID: devID), cur <= 0.01 {
                writeInputVolume(devID: devID, volume: target)
            } else if readInputVolume(devID: devID) == nil {
                writeInputVolume(devID: devID, volume: target)
            }
        }
        return isMuted()
    }

    private static func writeMuteProperty(devID: AudioDeviceID, mute: Bool) {
        for element: UInt32 in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element
            )
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(devID, &addr),
               AudioObjectIsPropertySettable(devID, &addr, &settable) == noErr,
               settable.boolValue {
                var val: UInt32 = mute ? 1 : 0
                _ = AudioObjectSetPropertyData(devID, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &val)
            }
        }
    }

    @discardableResult
    static func toggleMute() -> Bool {
        setMuted(!isMuted())
    }

    private nonisolated static func readInputVolume(devID: AudioDeviceID) -> Float32? {
        for element: UInt32 in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element
            )
            if AudioObjectHasProperty(devID, &addr) {
                var vol: Float32 = 0
                var size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &vol) == noErr {
                    return vol
                }
            }
        }
        return nil
    }

    private static func writeInputVolume(devID: AudioDeviceID, volume: Float32) {
        for element: UInt32 in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element
            )
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(devID, &addr),
               AudioObjectIsPropertySettable(devID, &addr, &settable) == noErr,
               settable.boolValue {
                var v = min(max(volume, 0), 1)
                _ = AudioObjectSetPropertyData(devID, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
            }
        }
    }
}

// MARK: - Pomodoro ↔ Auto-DND & MagSafe LED Integration

@MainActor
final class PomodoroIntegrationController: ObservableObject {
    static let autoDNDKey = "pomodoro-auto-dnd"
    static let syncMagSafeKey = "pomodoro-magsafe-led"
    static let workLEDKey = "pomodoro-work-led-mode"
    static let breakLEDKey = "pomodoro-break-led-mode"

    @Published var autoDND: Bool {
        didSet { UserDefaults.standard.set(autoDND, forKey: Self.autoDNDKey) }
    }
    @Published var syncMagSafeLED: Bool {
        didSet { UserDefaults.standard.set(syncMagSafeLED, forKey: Self.syncMagSafeKey) }
    }
    @Published var workLEDMode: String {
        didSet { UserDefaults.standard.set(workLEDMode, forKey: Self.workLEDKey) }
    }
    @Published var breakLEDMode: String {
        didSet { UserDefaults.standard.set(breakLEDMode, forKey: Self.breakLEDKey) }
    }

    private var didActivateDND = false
    private var didActivateLED = false

    init(defaults: UserDefaults = .standard) {
        self.autoDND = defaults.object(forKey: Self.autoDNDKey) == nil ? true : defaults.bool(forKey: Self.autoDNDKey)
        self.syncMagSafeLED = defaults.object(forKey: Self.syncMagSafeKey) == nil ? true : defaults.bool(forKey: Self.syncMagSafeKey)
        self.workLEDMode = defaults.string(forKey: Self.workLEDKey) ?? MagSafeLEDMode.orange.rawValue
        self.breakLEDMode = defaults.string(forKey: Self.breakLEDKey) ?? MagSafeLEDMode.green.rawValue
    }

    func sync(pomodoro: PomodoroController, delegate: CompanionDelegate, utilities: SystemUtilitiesStore) {
        let activeWork = (pomodoro.phase == .work && !pomodoro.paused)
        let activeBreak = ((pomodoro.phase == .shortBreak || pomodoro.phase == .longBreak) && !pomodoro.paused)

        // 1. Auto-DND during focus work phase (never overrides user's manual DND)
        if autoDND && activeWork {
            let currentUntil = UserDefaults.standard.double(forKey: dndUntilKey)
            if !isDNDActive(until: currentUntil) || didActivateDND {
                let targetUntil = Date().timeIntervalSince1970 + TimeInterval(max(10, pomodoro.remainingSeconds) + 5)
                delegate.applyDND(until: targetUntil)
                didActivateDND = true
            }
        } else if didActivateDND {
            delegate.applyDND(until: 0)
            didActivateDND = false
        }

        // 2. MagSafe LED sync for focus & break phases
        guard utilities.magSafeModuleEnabled else { return }
        if syncMagSafeLED && activeWork {
            utilities.magSafe.automationMode = MagSafeLEDMode(rawValue: workLEDMode) ?? .orange
            utilities.magSafe.automationExpiresAt = nil
            didActivateLED = true
            utilities.reconcileAll(forceDaemonSync: true)
        } else if syncMagSafeLED && activeBreak {
            utilities.magSafe.automationMode = MagSafeLEDMode(rawValue: breakLEDMode) ?? .green
            utilities.magSafe.automationExpiresAt = nil
            didActivateLED = true
            utilities.reconcileAll(forceDaemonSync: true)
        } else if didActivateLED {
            utilities.magSafe.automationMode = nil
            utilities.magSafe.automationExpiresAt = nil
            didActivateLED = false
            utilities.reconcileAll(forceDaemonSync: true)
        }
    }
}

// MARK: - System Health Monitor (Thermal, VPN, Network)

@MainActor
final class SystemHealthMonitor: ObservableObject {
    static let monitorThermalKey = "monitor-thermal-alerts"
    static let monitorVPNKey = "monitor-vpn-alerts"
    static let monitorNetworkKey = "monitor-network-alerts"

    @Published var monitorThermal: Bool {
        didSet { UserDefaults.standard.set(monitorThermal, forKey: Self.monitorThermalKey) }
    }
    @Published var monitorVPN: Bool {
        didSet {
            UserDefaults.standard.set(monitorVPN, forKey: Self.monitorVPNKey)
            syncVPNTimer()
        }
    }
    @Published var monitorNetwork: Bool {
        didSet { UserDefaults.standard.set(monitorNetwork, forKey: Self.monitorNetworkKey) }
    }

    @Published var networkOnline: Bool = true
    @Published var vpnActive: Bool = false
    @Published var vpnInterface: String? = nil
    @Published var thermalState: String = "nominal"

    var onAlert: ((_ text: String, _ style: CardStyle) -> Void)?

    private var pathMonitor: NWPathMonitor?
    private let pathQueue = DispatchQueue(label: "guru.shd.alya.netmonitor", qos: .utility)
    private var vpnTimer: Timer?
    private var thermalObserver: NSObjectProtocol?
    private var lastThermalAlertAt: TimeInterval = 0
    private var initializedNetwork = false
    private var initializedVPN = false

    init(defaults: UserDefaults = .standard) {
        self.monitorThermal = defaults.object(forKey: Self.monitorThermalKey) == nil ? true : defaults.bool(forKey: Self.monitorThermalKey)
        self.monitorVPN = defaults.object(forKey: Self.monitorVPNKey) == nil ? true : defaults.bool(forKey: Self.monitorVPNKey)
        self.monitorNetwork = defaults.object(forKey: Self.monitorNetworkKey) == nil ? true : defaults.bool(forKey: Self.monitorNetworkKey)
        self.thermalState = NativeHardwareSensors.readThermalState()
        let vpn = Self.detectActiveVPNInterfaces()
        self.vpnActive = !vpn.isEmpty
        self.vpnInterface = vpn.first
    }

    func start() {
        stop()

        // 1. Network monitor (event-driven, zero polling)
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let prev = self.networkOnline
                self.networkOnline = online
                if self.initializedNetwork && prev != online && self.monitorNetwork {
                    if !online {
                        self.onAlert?(LT("Нет подключения к интернету"), .important)
                    } else {
                        self.onAlert?(LT("Интернет восстановлен"), .note)
                    }
                }
                self.initializedNetwork = true
                self.checkVPN()
            }
        }
        monitor.start(queue: pathQueue)
        pathMonitor = monitor

        // 2. Thermal state change notifications
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkThermal()
            }
        }

        // 3. Lightweight VPN interface poll (only when VPN alerts enabled, with coalescing tolerance)
        checkVPN()
        syncVPNTimer()
    }

    private func syncVPNTimer() {
        vpnTimer?.invalidate()
        vpnTimer = nil
        guard monitorVPN else { return }
        let timer = Timer(timeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkVPN()
            }
        }
        timer.tolerance = 3.0
        vpnTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        pathMonitor?.cancel()
        pathMonitor = nil
        vpnTimer?.invalidate()
        vpnTimer = nil
        if let obs = thermalObserver {
            NotificationCenter.default.removeObserver(obs)
            thermalObserver = nil
        }
    }

    private func checkThermal() {
        let next = NativeHardwareSensors.readThermalState()
        thermalState = next
        guard monitorThermal, (next == "serious" || next == "critical") else { return }
        let now = Date().timeIntervalSince1970
        guard now - lastThermalAlertAt >= 600 else { return }
        lastThermalAlertAt = now
        let label = next == "critical" ? LT("Критический нагрев Mac!") : LT("Сильный нагрев Mac — снижена производительность")
        onAlert?(label, .important)
    }

    private func checkVPN() {
        let ifaces = Self.detectActiveVPNInterfaces()
        let nowActive = !ifaces.isEmpty
        let prev = vpnActive
        vpnActive = nowActive
        vpnInterface = ifaces.first
        if initializedVPN && prev && !nowActive && monitorVPN {
            onAlert?(LT("VPN отключился"), .important)
        }
        initializedVPN = true
    }

    /// Detects active non-link-local VPN tunnel interfaces (utun/ppp/ipsec with an IPv4 address).
    nonisolated static func detectActiveVPNInterfaces() -> [String] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>? = nil
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var found: Set<String> = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let flags = Int32(cur.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            if isUp, let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: cur.pointee.ifa_name)
                if name.hasPrefix("utun") || name.hasPrefix("ppp") || name.hasPrefix("ipsec") {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: host)
                        // Ignore loopback / link-local 169.254.x.x
                        if !ip.hasPrefix("127.") && !ip.hasPrefix("169.254.") {
                            found.insert(name)
                        }
                    }
                }
            }
            ptr = cur.pointee.ifa_next
        }
        return found.sorted()
    }
}
