import AppKit
import ApplicationServices
import CoreGraphics
import SwiftUI

private final class CleanModeTapBox: @unchecked Sendable {
    var tap: CFMachPort?
}

private func cleanModeEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let userInfo {
            let box = Unmanaged<CleanModeTapBox>.fromOpaque(userInfo).takeUnretainedValue()
            if let tap = box.tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        }
        return Unmanaged.passUnretained(event)
    }
    return nil
}

@MainActor
final class CleanModeManager: ObservableObject {
    static let shared = CleanModeManager()

    @Published private(set) var isActive: Bool = false
    @Published private(set) var remainingSeconds: Int = 0
    @Published private(set) var progress: Double = 0.0

    private let tapBox = CleanModeTapBox()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var hudPanel: NSPanel?
    private var permissionPanel: NSPanel?
    private var timer: Timer?
    private var permissionDismissWork: DispatchWorkItem?
    private var totalDuration: TimeInterval = 30
    private var endsAt: Date = .distantPast

    private init() {}

    func start(seconds: Int = 30) {
        guard !isActive else { return }

        if !AXIsProcessTrusted() {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            let opts = [key: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            showPermissionHUD()
            return
        }

        guard installEventTap() else {
            showPermissionHUD()
            return
        }

        dismissPermissionHUD()

        let duration = max(1, seconds)
        totalDuration = TimeInterval(duration)
        endsAt = Date().addingTimeInterval(totalDuration)
        remainingSeconds = duration
        progress = 1.0
        isActive = true

        showActiveHUD()

        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        tapBox.tap = nil
        eventTap = nil
        runLoopSource = nil

        hudPanel?.orderOut(nil)
        hudPanel?.close()
        hudPanel = nil

        dismissPermissionHUD()

        isActive = false
        remainingSeconds = 0
        progress = 0.0
    }

    private func tick() {
        guard isActive else { return }
        let remaining = endsAt.timeIntervalSinceNow
        if remaining <= 0 {
            stop()
            NSSound(named: NSSound.Name("Glass"))?.play()
            return
        }
        progress = max(0.0, min(1.0, remaining / totalDuration))
        let secs = max(1, Int(ceil(remaining)))
        if secs != remainingSeconds {
            remainingSeconds = secs
        }
    }

    private func installEventTap() -> Bool {
        var mask: CGEventMask = 0
        let types: [CGEventType] = [
            .keyDown,
            .keyUp,
            .flagsChanged,
            .leftMouseDown,
            .leftMouseUp,
            .leftMouseDragged,
            .rightMouseDown,
            .rightMouseUp,
            .rightMouseDragged,
            .otherMouseDown,
            .otherMouseUp,
            .otherMouseDragged,
            .mouseMoved,
            .scrollWheel,
            .tabletPointer,
            .tabletProximity
        ]
        for t in types {
            mask |= (CGEventMask(1) << t.rawValue)
        }
        if let sysDefined = CGEventType(rawValue: 14) {
            mask |= (CGEventMask(1) << sysDefined.rawValue)
        } else {
            mask |= (CGEventMask(1) << 14)
        }

        let userInfo = Unmanaged.passUnretained(tapBox).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: cleanModeEventTapCallback,
            userInfo: userInfo
        ) else {
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }

        tapBox.tap = tap
        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    private func makeHUDPanel(size: NSSize) -> NSPanel {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let frame: NSRect
        if let sf = screen?.frame {
            let origin = NSPoint(
                x: sf.midX - size.width / 2,
                y: sf.midY - size.height / 2
            )
            frame = NSRect(origin: origin, size: size)
        } else {
            frame = NSRect(origin: .zero, size: size)
        }
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }

    private func showActiveHUD() {
        hudPanel?.close()
        let size = NSSize(width: 340, height: 210)
        let panel = makeHUDPanel(size: size)
        let host = NSHostingView(rootView: CleanModeHUDView(manager: self))
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        panel.orderFrontRegardless()
        hudPanel = panel
    }

    private func showPermissionHUD() {
        dismissPermissionHUD()
        let size = NSSize(width: 380, height: 150)
        let panel = makeHUDPanel(size: size)
        let host = NSHostingView(rootView: CleanModePermissionHUDView())
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        panel.orderFrontRegardless()
        permissionPanel = panel

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.dismissPermissionHUD()
            }
        }
        permissionDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: work)
    }

    private func dismissPermissionHUD() {
        permissionDismissWork?.cancel()
        permissionDismissWork = nil
        permissionPanel?.orderOut(nil)
        permissionPanel?.close()
        permissionPanel = nil
    }
}

private struct CleanModeHUDView: View {
    @ObservedObject var manager: CleanModeManager

    private var accent: Color { BotEyeColor.selected().swiftUIColor }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Text("🧼")
                    .font(.system(size: 24))
                Text(LT("Режим протирки"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text("\(manager.remainingSeconds)")
                .font(.system(size: 54, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText())

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.14))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [accent, accent.opacity(0.65)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(0, geo.size.width * manager.progress))
                }
            }
            .frame(height: 6)
            .padding(.horizontal, 12)

            Text(LT("Клавиатура и тачпад заблокированы"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
        .frame(width: 340, height: 210)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(red: 0.08, green: 0.09, blue: 0.13).opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(accent.opacity(0.45), lineWidth: 1.2)
        )
    }
}

private struct CleanModePermissionHUDView: View {
    private var accent: Color { BotEyeColor.selected().swiftUIColor }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text("🧼")
                    .font(.system(size: 22))
                Text(LT("Нужен доступ «Универсальный доступ»"))
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
            }

            Text(LT("Включи доступ в Системных настройках и нажми «Протереть клавиатуру» ещё раз"))
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.76))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(width: 380, height: 150)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(red: 0.08, green: 0.09, blue: 0.13).opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(accent.opacity(0.45), lineWidth: 1.2)
        )
    }
}
