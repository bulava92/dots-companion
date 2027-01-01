import AppKit
import CoreAudio
import SwiftUI
import IOKit.ps

let autoDockOnCallsKey = "auto-dock-on-calls"
let hideOnFullscreenVideoKey = "hide-on-fullscreen-video"
let batteryReactionsKey = "battery-reactions-enabled"
let nightVisorEnabledKey = "night-visor-enabled"
let gazeTrackingEnabledKey = "gaze-tracking-enabled"
let gazeFollowEverywhereKey = "gaze-follow-everywhere"

enum SmartBehaviorPrefs {
    private static var cachedGazeTracking: Bool?
    private static var cachedGazeFollowEverywhere: Bool?

    static func bool(forKey key: String, defaultValue: Bool = true, in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil ? defaultValue : defaults.bool(forKey: key)
    }

    static var autoDockOnCalls: Bool {
        get { bool(forKey: autoDockOnCallsKey, defaultValue: true) }
        set { UserDefaults.standard.set(newValue, forKey: autoDockOnCallsKey) }
    }

    static var hideOnFullscreenVideo: Bool {
        get { bool(forKey: hideOnFullscreenVideoKey, defaultValue: true) }
        set { UserDefaults.standard.set(newValue, forKey: hideOnFullscreenVideoKey) }
    }

    static var batteryReactions: Bool {
        get { bool(forKey: batteryReactionsKey, defaultValue: true) }
        set { UserDefaults.standard.set(newValue, forKey: batteryReactionsKey) }
    }

    static var nightVisorEnabled: Bool {
        get { bool(forKey: nightVisorEnabledKey, defaultValue: true) }
        set { UserDefaults.standard.set(newValue, forKey: nightVisorEnabledKey) }
    }

    static var gazeTracking: Bool {
        get {
            if let cached = cachedGazeTracking { return cached }
            let val = bool(forKey: gazeTrackingEnabledKey, defaultValue: true)
            cachedGazeTracking = val
            return val
        }
        set {
            cachedGazeTracking = newValue
            UserDefaults.standard.set(newValue, forKey: gazeTrackingEnabledKey)
        }
    }

    static var gazeFollowEverywhere: Bool {
        get {
            if let cached = cachedGazeFollowEverywhere { return cached }
            let val = bool(forKey: gazeFollowEverywhereKey, defaultValue: false)
            cachedGazeFollowEverywhere = val
            return val
        }
        set {
            cachedGazeFollowEverywhere = newValue
            UserDefaults.standard.set(newValue, forKey: gazeFollowEverywhereKey)
        }
    }

    static func isNightHour(_ date: Date = Date(), calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= 23 || hour < 7
    }
}

struct BatterySnapshot: Equatable {
    let onAC: Bool
    let percent: Int
    var isLow: Bool { !onAC && percent <= 15 }
}

func readBatterySnapshot() -> BatterySnapshot? {
    guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
    for ps in list {
        guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
              let state = desc[kIOPSPowerSourceStateKey] as? String,
              let cur = desc[kIOPSCurrentCapacityKey] as? Int,
              let maxCap = desc[kIOPSMaxCapacityKey] as? Int, maxCap > 0 else { continue }
        let pct = min(100, max(0, cur * 100 / maxCap))
        return BatterySnapshot(onAC: state == kIOPSACPowerValue, percent: pct)
    }
    return nil
}

@MainActor
final class SmartBehaviorRuntime {
    static let shared = SmartBehaviorRuntime()
    var lastBatteryOnAC: Bool?
    var lowBatteryNotified = false
    var autoDockedForCall = false
    var callPreDockOrigin: CGPoint?
    var createdDockForCall = false
    var hiddenForFullscreenVideo = false
    var fullscreenVideoOwnerPID: pid_t?
    var fullscreenScan: Task<Void, Never>?
    var fullscreenMonitorTask: Task<Void, Never>?
    var spaceObserver: NSObjectProtocol?
}

private let fullscreenVideoPlayerTokens = [
    "iina", "vlc", "quicktime", "com.apple.tv", "infuse", "plex", "mpv",
    "movist", "elmedia", "kodi", "netflix", "kinopoisk", "stremio", "jellyfin",
    "mplayer", "okko", "ivi", "wink", "disney", "primevideo", "appletv"
]

private let fullscreenBrowserTokens = [
    "safari", "chrome", "chromium", "arc", "brave", "firefox", "msedge", "edge",
    "opera", "vivaldi", "yandex", "orion", "zen", "dia", "comet", "floorp",
    "waterfox", "telegram", "discord", "twitch", "youtube"
]

private let fullscreenIgnoredSystemBundles: Set<String> = [
    "com.apple.finder",
    "com.apple.dock",
    "com.apple.windowmanager",
    "com.apple.controlcenter",
    "com.apple.notificationcenterui",
    "com.apple.systemuiserver",
    "com.apple.wallpaper.agent",
    "com.apple.spotlight"
]

private func isSystemAudioOutputRunning() -> Bool {
    var propAddr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var dataSize: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propAddr, 0, nil, &dataSize) == noErr,
          dataSize > 0 else { return false }
    let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
    var devices = [AudioDeviceID](repeating: AudioDeviceID(kAudioObjectUnknown), count: count)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propAddr, 0, nil, &dataSize, &devices) == noErr else {
        return false
    }
    for dev in devices where dev != kAudioObjectUnknown {
        var streamAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var streamSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(dev, &streamAddr, 0, nil, &streamSize) == noErr,
              streamSize > 0 else { continue }
        var running: UInt32 = 0
        var runSize = UInt32(MemoryLayout<UInt32>.size)
        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(dev, &runAddr, 0, nil, &runSize, &running) == noErr, running != 0 {
            return true
        }
    }
    return false
}

private func detectFullscreenVideoOwnerPID(displayID: CGDirectDisplayID, notchTop: CGFloat,
                                           rememberedPID: pid_t?) -> pid_t? {
    let displayBounds = CGDisplayBounds(displayID)
    guard displayBounds.width > 100, displayBounds.height > 100 else { return nil }
    guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
        return nil
    }
    let selfPID = ProcessInfo.processInfo.processIdentifier
    var audioChecked: Bool?

    for info in infoList {
        guard let layer = info[kCGWindowLayer as String] as? Int, layer >= 0, layer <= 1000,
              let pidNum = info[kCGWindowOwnerPID as String] as? NSNumber else { continue }
        let pid = pid_t(pidNum.int32Value)
        if pid == selfPID { continue }
        guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsDict) else { continue }
        let coversDisplay =
            abs(bounds.minX - displayBounds.minX) <= 6 &&
            bounds.minY >= displayBounds.minY - 6 &&
            bounds.minY <= displayBounds.minY + notchTop + 6 &&
            bounds.width >= displayBounds.width - 6 &&
            bounds.height >= displayBounds.height - notchTop - 6
        guard coversDisplay else { continue }

        guard let app = NSRunningApplication(processIdentifier: pid) else { continue }
        let bid = (app.bundleIdentifier ?? "").lowercased()
        let name = (app.localizedName ?? "").lowercased()
        if fullscreenIgnoredSystemBundles.contains(bid) { continue }

        if fullscreenVideoPlayerTokens.contains(where: { bid.contains($0) || name.contains($0) }) {
            return pid
        }
        if fullscreenBrowserTokens.contains(where: { bid.contains($0) || name.contains($0) }) {
            if pid == rememberedPID { return pid }
            let playing = audioChecked ?? {
                let v = isSystemAudioOutputRunning()
                audioChecked = v
                return v
            }()
            if playing { return pid }
        }
    }
    return nil
}

extension CompanionDelegate {
    func startFullscreenVideoMonitorIfNeeded() {
        let rt = SmartBehaviorRuntime.shared
        if rt.spaceObserver == nil {
            rt.spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.updateFullscreenVideoHide() }
            }
        }
        guard rt.fullscreenMonitorTask == nil else { return }
        rt.fullscreenMonitorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.updateFullscreenVideoHide()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    func updateFullscreenVideoHide() {
        let rt = SmartBehaviorRuntime.shared
        rt.fullscreenScan?.cancel()
        rt.fullscreenScan = nil
        guard SmartBehaviorPrefs.hideOnFullscreenVideo, figure.active, let panel, panel.isVisible,
              let screen = panel.screen ?? NSScreen.main,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            applyFullscreenVideoOwner(nil)
            return
        }
        // WindowServer and Core Audio can both block on IPC. Snapshot AppKit state
        // here and discard stale results after a Space, display or preference change.
        let displayID = CGDirectDisplayID(number.uint32Value)
        let notch = max(screen.safeAreaInsets.top, screen.auxiliaryTopLeftArea?.height ?? 0)
        let previous = rt.fullscreenVideoOwnerPID
        rt.fullscreenScan = Task { @MainActor [weak self, weak panel] in
            let pid = await Task.detached(priority: .utility) {
                detectFullscreenVideoOwnerPID(displayID: displayID, notchTop: notch, rememberedPID: previous)
            }.value
            guard !Task.isCancelled, let self else { return }
            rt.fullscreenScan = nil
            guard let panel, self.panel === panel, panel.isVisible, self.figure.active,
                  SmartBehaviorPrefs.hideOnFullscreenVideo, (panel.screen ?? NSScreen.main) === screen else {
                self.applyFullscreenVideoOwner(nil)
                return
            }
            self.applyFullscreenVideoOwner(pid)
        }
    }

    private func applyFullscreenVideoOwner(_ pid: pid_t?) {
        let rt = SmartBehaviorRuntime.shared
        rt.fullscreenVideoOwnerPID = pid
        let shouldHide = pid != nil
        guard shouldHide != rt.hiddenForFullscreenVideo else { return }
        rt.hiddenForFullscreenVideo = shouldHide
        let portraitDocked = isTucked && LivePortraitStore.shared.isActiveOnScreen
        let panelAlpha: CGFloat = (shouldHide || (isTucked && !portraitDocked)) ? 0.0 : 1.0
        let peekAlpha: CGFloat = (!shouldHide && isTucked && !portraitDocked) ? 1.0 : 0.0
        let bubbleAlpha: CGFloat = shouldHide ? 0.0 : 1.0
        let qtHUD = QuickTimerManager.shared.hudWindow
        if shouldHide { clearEdgeMotion() }
        else if isTucked && !portraitDocked, let dock = edgeDock { styleEdgePeek(dock, alpha: 0) }
        panel?.ignoresMouseEvents = shouldHide || (isTucked && !portraitDocked)
        edgePeekWindow?.ignoresMouseEvents = shouldHide || !isTucked || portraitDocked
        if shouldHide {
            bubble?.ignoresMouseEvents = true
            pomodoroWindow?.ignoresMouseEvents = true
            qtHUD?.ignoresMouseEvents = true
        }
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel?.animator().alphaValue = panelAlpha
                bubble?.animator().alphaValue = bubbleAlpha
                edgePeekWindow?.animator().alphaValue = peekAlpha
                pomodoroWindow?.animator().alphaValue = bubbleAlpha
                qtHUD?.animator().alphaValue = bubbleAlpha
            } completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    if !SmartBehaviorRuntime.shared.hiddenForFullscreenVideo {
                        self?.bubble?.ignoresMouseEvents = false
                    }
                }
            }
        } else {
            panel?.alphaValue = panelAlpha
            bubble?.alphaValue = bubbleAlpha
            edgePeekWindow?.alphaValue = peekAlpha
            pomodoroWindow?.alphaValue = bubbleAlpha
            qtHUD?.alphaValue = bubbleAlpha
            if !shouldHide { bubble?.ignoresMouseEvents = false }
        }
    }

    func syncNightVisorState(now: Date = Date()) {
        let active = SmartBehaviorPrefs.nightVisorEnabled && SmartBehaviorPrefs.isNightHour(now)
        if figure.nightVisorActive != active {
            figure.nightVisorActive = active
        }
    }

    func evaluateSmartBehaviors(callActive: Bool) {
        let rt = SmartBehaviorRuntime.shared
        syncNightVisorState()
        startFullscreenVideoMonitorIfNeeded()

        // 1. Live battery & charger reactions
        if let snap = readBatterySnapshot() {
            if figure.lowBattery != snap.isLow { figure.lowBattery = snap.isLow }
            if SmartBehaviorPrefs.batteryReactions {
                if let prevAC = rt.lastBatteryOnAC, !prevAC && snap.onAC {
                    rt.lowBatteryNotified = false
                    if figure.active, panel?.isVisible == true, !isTucked {
                        _ = figure.playOriginal(.hop)
                        figure.flashExpression(.wink, seconds: 0.75)
                    }
                } else if snap.onAC {
                    rt.lowBatteryNotified = false
                }
                if snap.isLow && !rt.lowBatteryNotified {
                    rt.lowBatteryNotified = true
                    if figure.active {
                        figure.playSignature(.doze)
                        figure.act(Command(
                            id: UUID(),
                            kind: .card,
                            text: L("Заряд \(snap.percent)% — пора подключить зарядку.", "Battery at \(snap.percent)% — time to plug in."),
                            expiresAt: Date().timeIntervalSince1970 + 18,
                            style: .important
                        ))
                    }
                }
            }
            rt.lastBatteryOnAC = snap.onAC
        } else {
            let low = isLowBatteryOnMac()
            if figure.lowBattery != low { figure.lowBattery = low }
        }

        // 2. Smart auto-dock on calls
        if callActive {
            if SmartBehaviorPrefs.autoDockOnCalls,
               !rt.autoDockedForCall,
               !isTucked,
               !isEdgeSliding,
               let p = panel, p.isVisible,
               let face = avatarFrame(),
               let display = activeScreen(face) {
                let side: PetEdge = face.midX < display.visibleFrame.midX ? .left : .right
                let edgePoint = CGPoint(
                    x: side == .left ? display.visibleFrame.minX : display.visibleFrame.maxX,
                    y: face.midY
                )
                let neighbors = NSScreen.screens.filter { $0 !== display }.map(\.frame)
                if let dock = edgeDock ?? makePetDock(
                    face: face,
                    origin: p.frame.origin,
                    screen: display.visibleFrame,
                    neighbors: neighbors,
                    physicalScreen: display.frame,
                    pointer: edgePoint,
                    forceSide: side,
                    isPortrait: LivePortraitStore.shared.isActiveOnScreen
                ) {
                    rt.createdDockForCall = (edgeDock == nil)
                    rt.callPreDockOrigin = p.frame.origin
                    rt.autoDockedForCall = true
                    edgeDock = dock
                    edgeArmed = false
                    moveDock(tucked: true, animated: true)
                }
            }
        } else if rt.autoDockedForCall {
            let savedOrigin = rt.callPreDockOrigin
            let createdDock = rt.createdDockForCall
            rt.autoDockedForCall = false
            rt.callPreDockOrigin = nil
            rt.createdDockForCall = false
            if isTucked {
                if createdDock, let savedOrigin, let p = panel {
                    undock(restore: false)
                    let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    if animate {
                        NSAnimationContext.runAnimationGroup { ctx in
                            ctx.duration = 0.28
                            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                            p.animator().setFrameOrigin(savedOrigin)
                        }
                    } else {
                        p.setFrameOrigin(savedOrigin)
                    }
                    alignBubble()
                } else {
                    moveDock(tucked: false, animated: true)
                }
            }
        }
    }
}

struct SmartBehaviorCardView: View {
    let onNightVisorToggle: () -> Void
    let onFullscreenVideoToggle: () -> Void
    @State private var nightVisor = SmartBehaviorPrefs.nightVisorEnabled
    @State private var autoDockCalls = SmartBehaviorPrefs.autoDockOnCalls
    @State private var hideFullscreenVideo = SmartBehaviorPrefs.hideOnFullscreenVideo
    @State private var batteryReactions = SmartBehaviorPrefs.batteryReactions
    @State private var gazeTracking = SmartBehaviorPrefs.gazeTracking
    @State private var gazeEverywhere = SmartBehaviorPrefs.gazeFollowEverywhere

    private var nightActiveNow: Bool {
        nightVisor && SmartBehaviorPrefs.isNightHour()
    }

    var body: some View {
        SectionCard(title: LT("Умное поведение")) {
            VStack(alignment: .leading, spacing: 10) {
                SwitchRow(
                    title: LT("Слежение за курсором"),
                    subtitle: LT("Питомец поворачивает голову и взгляд к курсору"),
                    isOn: Binding(
                        get: { gazeTracking },
                        set: { val in
                            gazeTracking = val
                            SmartBehaviorPrefs.gazeTracking = val
                        }
                    )
                )
                if gazeTracking {
                    NestedOptionContainer {
                        SwitchRow(
                            title: LT("Следить по всему экрану"),
                            subtitle: LT("Реагировать на курсор в любой точке экрана, не только рядом"),
                            isOn: Binding(
                                get: { gazeEverywhere },
                                set: { val in
                                    gazeEverywhere = val
                                    SmartBehaviorPrefs.gazeFollowEverywhere = val
                                }
                            )
                        )
                    }
                }
                SwitchRow(
                    title: LT("Ночной режим визора (23:00–07:00)"),
                    isOn: Binding(
                        get: { nightVisor },
                        set: { val in
                            nightVisor = val
                            SmartBehaviorPrefs.nightVisorEnabled = val
                            onNightVisorToggle()
                        }
                    )
                )
                if nightActiveNow {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(BotEyeColor.amber.swiftUIColor)
                            .frame(width: 6, height: 6)
                        Text(LT("Сейчас ночь: включён мягкий тёплый янтарь"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, -4)
                }
                SwitchRow(
                    title: LT("Прятаться в край экрана на созвонах"),
                    isOn: Binding(
                        get: { autoDockCalls },
                        set: { val in
                            autoDockCalls = val
                            SmartBehaviorPrefs.autoDockOnCalls = val
                        }
                    )
                )
                SwitchRow(
                    title: LT("Прятаться при полноэкранном видео"),
                    subtitle: LT("Полностью скрывается в полноэкранном плеере или браузере со звуком и возвращается при выходе"),
                    isOn: Binding(
                        get: { hideFullscreenVideo },
                        set: { val in
                            hideFullscreenVideo = val
                            SmartBehaviorPrefs.hideOnFullscreenVideo = val
                            onFullscreenVideoToggle()
                        }
                    )
                )
                SwitchRow(
                    title: LT("Реакции на зарядку и низкий заряд (≤ 15%)"),
                    isOn: Binding(
                        get: { batteryReactions },
                        set: { val in
                            batteryReactions = val
                            SmartBehaviorPrefs.batteryReactions = val
                        }
                    )
                )
            }
            .font(.system(size: 12.5))
        }
    }
}

struct BehaviorTabView: View {
    @ObservedObject var model: ControlCenterModel
    @ObservedObject private var hotKeys = HotKeyStore.shared

    private var aiModuleSubtitle: String {
        let ask = hotKeys.displayString(for: .aiQuickAsk)
        let voice = hotKeys.displayString(for: .aiVoiceInput)
        let clip = hotKeys.displayString(for: .aiExplainSelection)
        let dictate = hotKeys.displayString(for: .dictate)
        var parts: [String] = []
        if let ask { parts.append(L("запрос \(ask)", "ask \(ask)")) }
        if let voice { parts.append(L("голос \(voice)", "voice \(voice)")) }
        if let clip { parts.append(L("буфер \(clip)", "clipboard \(clip)")) }
        if let dictate { parts.append(L("диктовка \(dictate)", "dictation \(dictate)")) }
        let suffix = parts.isEmpty ? "" : ": " + parts.joined(separator: ", ")
        return L("DeepSeek, GPT, Gemini, Claude\(suffix), умный дроп и хуки", "DeepSeek, GPT, Gemini, Claude\(suffix), smart drop & hooks")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: LT("Поведение"),
                subtitle: LT("Умные реакции, прятки у края, модули и горячие клавиши")
            )

            SmartBehaviorCardView(
                onNightVisorToggle: { model.delegate.syncNightVisorState() },
                onFullscreenVideoToggle: { model.delegate.updateFullscreenVideoHide() }
            )

            PetGesturesCardView()

            SectionCard(title: LT("Модули и интеграции"), subtitle: LT("Включай только те функции, которыми пользуешься")) {
                VStack(alignment: .leading, spacing: 11) {
                    SwitchRow(
                        title: LT("Интеграция Dots / MCP"),
                        subtitle: LT("Приём карточек из inbox, статус «В работе» и быстрый переход в чат"),
                        isOn: Binding(get: { model.dotsEnabled }, set: { model.setDotsEnabled($0) })
                    )
                    if model.dotsEnabled {
                        NestedOptionContainer {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(LT("Открывать чат через"))
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.primary)
                                    Text(LT("По двойному клику и из меню"))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                CompactSegmentedPicker(
                                    options: CompanionChatOpenMode.allCases,
                                    titleFor: { $0.title },
                                    selection: Binding(get: { model.chatOpenMode }, set: { model.setChatOpenMode($0) })
                                )
                            }
                        }
                    }

                    Divider().opacity(0.35)

                    SwitchRow(
                        title: LT("Модуль Lid Awake"),
                        subtitle: LT("Работа Mac с закрытой крышкой и вкладка в боковом меню"),
                        isOn: Binding(get: { model.lidAwakeModuleEnabled }, set: { model.setLidAwakeModule($0) })
                    )
                    SwitchRow(
                        title: LT("Модуль MagSafe LED"),
                        subtitle: LT("Управление диодом зарядки и синхронизация с Помодоро"),
                        isOn: Binding(get: { model.magSafeModuleEnabled }, set: { model.setMagSafeModule($0) })
                    )
                    SwitchRow(
                        title: LT("Модуль Шлюз Mac (DotsGateway)"),
                        subtitle: LT("Нативный MCP-шлюз: Напоминания, Apple Music, файлы и диагностика Mac"),
                        isOn: Binding(get: { model.macGatewayModuleEnabled }, set: { model.setMacGatewayModule($0) })
                    )
                    SwitchRow(
                        title: LT("Модуль Нейросети (Мозг Пикси)"),
                        subtitle: aiModuleSubtitle,
                        isOn: Binding(get: { model.aiBrainModuleEnabled }, set: { model.setAIBrainModule($0) })
                    )
                    SwitchRow(
                        title: LT("Связь питомцев (Pet Link)"),
                        subtitle: LT("Реакции, карточки и мини-чат между питомцами на разных компьютерах"),
                        isOn: Binding(get: { model.petLink.enabled }, set: { model.setPetLinkEnabled($0) })
                    )
                }
                .font(.system(size: 12.5))
            }

            SectionCard(title: LT("Управление и система")) {
                VStack(spacing: 9) {
                    SwitchRow(title: LT("Прятки у края экрана"), isOn: Binding(get: { model.edgeDock }, set: { model.setEdgeDock($0) }))
                    SwitchRow(
                        title: LT("Позвать Пикси встряхиванием курсора"),
                        subtitle: LT("Быстро помаши мышкой влево-вправо — Пикси прилетит к курсору, даже если была спрятана"),
                        isOn: Binding(get: { model.cursorShakeSummon }, set: { model.setCursorShakeSummon($0) })
                    )
                    SwitchRow(
                        title: LT("Скриншоты сразу в буфер обмена"),
                        subtitle: LT("Автоматически копировать новые системные скриншоты в буфер, чтобы сразу вставлять по ⌘V"),
                        isOn: Binding(get: { model.screenshotToClipboard }, set: { model.setScreenshotToClipboard($0) })
                    )
                    if model.screenshotToClipboard {
                        NestedOptionContainer {
                            SwitchRow(
                                title: LT("Удалять файл скриншота после копирования"),
                                subtitle: LT("Убирать сохранённый файл с диска, как только картинка попала в буфер"),
                                isOn: Binding(get: { model.screenshotDeleteOriginal }, set: { model.setScreenshotDeleteOriginal($0) })
                            )
                        }
                    }
                    SwitchRow(title: LT("Реакция на музыку (Apple Music / Spotify)"), isOn: Binding(get: { model.musicReaction }, set: { model.setMusicReaction($0) }))
                    SwitchRow(title: LT("Запускать при входе в систему"), isOn: Binding(get: { model.loginItemEnabled }, set: { model.setLoginItem($0) }))
                }
                .font(.system(size: 12.5))
            }

            HotKeysDisclosureSection(model: model)
        }
    }
}
