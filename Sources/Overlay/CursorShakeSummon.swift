import AppKit
import Foundation

let cursorShakeSummonEnabledKey = "cursor-shake-summon-enabled"

enum CursorShakePrefs {
    private static var cachedEnabled: Bool?

    static var enabled: Bool {
        get {
            if let cached = cachedEnabled { return cached }
            let val = UserDefaults.standard.object(forKey: cursorShakeSummonEnabledKey) == nil
                ? true
                : UserDefaults.standard.bool(forKey: cursorShakeSummonEnabledKey)
            cachedEnabled = val
            return val
        }
        set {
            cachedEnabled = newValue
            UserDefaults.standard.set(newValue, forKey: cursorShakeSummonEnabledKey)
        }
    }
}

/// Detects a deliberate horizontal cursor shake ("left-right-left-right") to summon Pixie.
struct CursorShakeDetector {
    private var lastPoint: CGPoint?
    private var lastDir: Int = 0 // -1 left, +1 right
    private var legStartX: CGFloat = 0
    private var legStartY: CGFloat = 0
    private var reversals: [TimeInterval] = []
    private var lastTriggerAt: TimeInterval = -100

    private let minLegDX: CGFloat = 46
    private let requiredReversals: Int = 4
    private let windowSeconds: TimeInterval = 0.65
    private let cooldownSeconds: TimeInterval = 2.4

    mutating func reset() {
        lastPoint = nil
        lastDir = 0
        reversals.removeAll()
    }

    mutating func feed(point: CGPoint, at now: TimeInterval) -> Bool {
        if now - lastTriggerAt < cooldownSeconds {
            lastPoint = point
            return false
        }
        guard let prev = lastPoint else {
            lastPoint = point
            legStartX = point.x
            legStartY = point.y
            return false
        }
        lastPoint = point

        let stepDX = point.x - prev.x
        let stepDY = point.y - prev.y
        if abs(stepDX) < 4 { return false }

        let dir = stepDX > 0 ? 1 : -1
        if lastDir == 0 {
            lastDir = dir
            legStartX = prev.x
            legStartY = prev.y
            return false
        }

        if dir != lastDir {
            let legDX = abs(prev.x - legStartX)
            let legDY = abs(prev.y - legStartY)
            // Count only crisp horizontal swings (not circular drags or micro jitter)
            if legDX >= minLegDX && legDY <= max(legDX * 1.35, 90) && abs(stepDY) <= abs(stepDX) * 2.2 {
                reversals.append(now)
                reversals.removeAll { now - $0 > windowSeconds }
                if reversals.count >= requiredReversals {
                    reversals.removeAll()
                    lastDir = 0
                    lastTriggerAt = now
                    return true
                }
            }
            lastDir = dir
            legStartX = prev.x
            legStartY = prev.y
        }
        return false
    }
}

@MainActor
final class CursorShakeSummonManager {
    static let shared = CursorShakeSummonManager()

    private weak var delegate: CompanionDelegate?
    private var detector = CursorShakeDetector()
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var lastSampleAt: TimeInterval = 0

    private init() {}

    func bind(to delegate: CompanionDelegate) {
        self.delegate = delegate
        syncMonitoring()
    }

    func syncMonitoring() {
        stop()
        guard CursorShakePrefs.enabled else { return }

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.handleRawPointer() }
            } else {
                Task { @MainActor [weak self] in self?.handleRawPointer() }
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.handleRawPointer() }
            } else {
                Task { @MainActor [weak self] in self?.handleRawPointer() }
            }
            return event
        }
    }

    func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        lastSampleAt = 0
        detector.reset()
    }

    private func handleRawPointer() {
        let now = ProcessInfo.processInfo.systemUptime
        if let delegate, !delegate.mouseTrackingFast, !delegate.interacting, !CleanModeManager.shared.isActive {
            delegate.wakeTrackingFromPointerMove(NSEvent.mouseLocation)
        }
        guard now - lastSampleAt >= 0.024 else { return }
        lastSampleAt = now
        handlePointer(NSEvent.mouseLocation, at: now)
    }

    private func handlePointer(_ point: CGPoint, at now: TimeInterval) {
        guard CursorShakePrefs.enabled,
              let delegate,
              !delegate.interacting,
              !CleanModeManager.shared.isActive else { return }

        if detector.feed(point: point, at: now) {
            delegate.summonPetToCursor(point)
        }
    }
}

extension CompanionDelegate {
    func wakeTrackingFromPointerMove(_ pointer: CGPoint) {
        guard !mouseTrackingFast, let p = panel, p.isVisible, !interacting, !screenLocked else { return }
        if SmartBehaviorPrefs.gazeTracking && SmartBehaviorPrefs.gazeFollowEverywhere {
            setMouseTrackingFast(true)
            updateTracking()
            return
        }
        if p.frame.contains(pointer) {
            setMouseTrackingFast(true)
            updateTracking()
            return
        }
        if let face = avatarFrame() {
            let dist = hypot(Double(pointer.x - face.midX), Double(face.midY - pointer.y))
            let wakeRadius = 190.0 + figure.size * 2.5
            if dist <= wakeRadius {
                setMouseTrackingFast(true)
                updateTracking()
            }
        }
    }

    func summonPetToCursor(_ cursor: CGPoint) {
        guard let p = panel else { return }
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(cursor) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen = targetScreen else { return }

        let wasHidden = !figure.active || !p.isVisible
        if isTucked || edgeDock != nil {
            undock(restore: false)
        }

        let bounds = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        let faceSize = figure.size
        // Compute current face offset inside panel so we position the mascot face accurately near cursor
        let faceRect = avatarFrame() ?? CGRect(x: p.frame.minX, y: p.frame.minY, width: faceSize, height: faceSize)
        let faceOffsetX = faceRect.minX - p.frame.minX
        let faceOffsetY = faceRect.minY - p.frame.minY

        // Place mascot slightly to the right-top of cursor (or left if near right edge)
        let offset = max(46, faceSize * 0.58)
        var targetFaceX = cursor.x + offset - faceSize * 0.5
        if targetFaceX + faceSize > bounds.maxX {
            targetFaceX = cursor.x - offset - faceSize * 0.5
        }
        var targetFaceY = cursor.y + 12 - faceSize * 0.35
        targetFaceX = min(max(targetFaceX, bounds.minX), bounds.maxX - faceSize)
        targetFaceY = min(max(targetFaceY, bounds.minY), bounds.maxY - faceSize)

        let targetOrigin = CGPoint(x: targetFaceX - faceOffsetX, y: targetFaceY - faceOffsetY)
        let targetFrame = NSRect(origin: targetOrigin, size: p.frame.size)

        if wasHidden {
            // Start slightly offset from the target so Pixie glides in gracefully
            let startShiftX: CGFloat = (targetFaceX > bounds.midX) ? 140 : -140
            let startOrigin = CGPoint(x: targetOrigin.x + startShiftX, y: targetOrigin.y + 24)
            p.setFrameOrigin(startOrigin)
            p.alphaValue = 0.0
            setVisibility(true)
        }

        let finishSummon: @MainActor () -> Void = { [weak self] in
            guard let self, let panel = self.panel else { return }
            panel.alphaValue = 1.0
            self.figure.dragTilt = 0
            UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: "figure-origin-v3")
            self.alignBubble()
            QuickTimerManager.shared.alignHUD(for: self, fastMove: false)
            self.figure.act(Command(id: UUID(), kind: .hop, text: nil, expiresAt: Date().timeIntervalSince1970 + 10))
            if !self.isDNDCurrentlyActive() {
                self.playCardChime(.pop, volume: 0.34)
            }
        }

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            p.setFrame(targetFrame, display: true)
            finishSummon()
            return
        }

        let dx = targetOrigin.x - p.frame.origin.x
        let tilt = max(-18.0, min(18.0, Double(dx) * 0.04))
        figure.dragTilt = tilt

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.38
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            p.animator().setFrame(targetFrame, display: true)
            if wasHidden {
                p.animator().alphaValue = 1.0
            }
        }, completionHandler: {
            Task { @MainActor in
                finishSummon()
            }
        })
    }
}
