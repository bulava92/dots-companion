import AppKit
import QuartzCore

/// True 120Hz ProMotion inertial throw ("fling") physics for the desktop mascot.
/// Calm drags land normally; fast flicks (> 820 pt/s) launch Pixie across the
/// screen with smooth exponential air drag, elastic bounces off monitor edges,
/// GPU-composited 120Hz tilt & squash-and-stretch (zero SwiftUI per-frame diffs),
/// haptics, pop chimes, and mid-air catch support.
@MainActor
final class PetFlingPhysics: NSObject {
    static let shared = PetFlingPhysics()

    private struct Sample {
        let point: CGPoint
        let time: TimeInterval
    }

    private struct ScreenCache {
        let frame: CGRect
        let bounds: CGRect
    }

    private var samples: [Sample] = []
    private var displayLink: CADisplayLink?
    private weak var delegate: CompanionDelegate?
    private var cachedScreens: [ScreenCache] = []
    private var faceLocal: CGRect = .zero
    private var panelSize: CGSize = .zero
    private var posX: CGFloat = 0
    private var posY: CGFloat = 0
    private var vx: CGFloat = 0
    private var vy: CGFloat = 0
    private var tiltDeg: Double = 0
    private var squashX: Double = 1.0
    private var squashY: Double = 1.0
    private var squashVx: Double = 0.0
    private var squashVy: Double = 0.0
    private var lastTickTime: CFTimeInterval = 0
    private var startedAt: CFTimeInterval = 0
    private var lastImpactAt: CFTimeInterval = 0
    private var didHardBounce = false
    private var dragTiltDeg: Double = 0

    var isFlinging: Bool { displayLink != nil }

    func resetSamples() {
        samples.removeAll(keepingCapacity: true)
    }

    func recordSample(_ point: CGPoint, at time: TimeInterval) {
        samples.append(Sample(point: point, time: time))
        if samples.count > 12 {
            samples.removeFirst(samples.count - 12)
        }
    }

    /// Applies tilt + squash directly to the panel's CoreAnimation layer (0.005ms, zero SwiftUI diff).
    func applyLayerTransform(panel: NSPanel, faceLocal: CGRect, tiltDeg: Double, scaleX: Double = 1.0, scaleY: Double = 1.0) {
        guard let view = panel.contentView, let layer = view.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if abs(tiltDeg) < 0.02 && abs(scaleX - 1.0) < 0.001 && abs(scaleY - 1.0) < 0.001 {
            layer.sublayerTransform = CATransform3DIdentity
        } else {
            let b = layer.bounds
            let ax = b.width * layer.anchorPoint.x
            let ay = b.height * layer.anchorPoint.y
            let pivotX = faceLocal.midX - ax
            let rawPivotY = layer.isGeometryFlipped ? faceLocal.midY : (b.height - faceLocal.midY)
            let pivotY = rawPivotY - ay
            let sign: CGFloat = layer.isGeometryFlipped ? 1.0 : -1.0
            var t = CATransform3DIdentity
            t = CATransform3DTranslate(t, pivotX, pivotY, 0)
            t = CATransform3DRotate(t, CGFloat(tiltDeg) * .pi / 180.0 * sign, 0, 0, 1)
            t = CATransform3DScale(t, CGFloat(scaleX), CGFloat(scaleY), 1)
            t = CATransform3DTranslate(t, -pivotX, -pivotY, 0)
            layer.sublayerTransform = t
        }
        CATransaction.commit()
    }

    func updateDragTilt(delegate d: CompanionDelegate, vx: Double) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let p = d.panel else { return }
        let target = max(-11.0, min(11.0, vx * 0.012))
        dragTiltDeg = dragTiltDeg * 0.62 + target * 0.38
        let face = Self.resolveFaceLocal(delegate: d, panel: p)
        applyLayerTransform(panel: p, faceLocal: face, tiltDeg: dragTiltDeg)
    }

    func resetDragTilt(delegate d: CompanionDelegate) {
        dragTiltDeg = 0
        guard let p = d.panel else { return }
        applyLayerTransform(panel: p, faceLocal: .zero, tiltDeg: 0)
    }

    func cancel() {
        displayLink?.invalidate()
        displayLink = nil
        vx = 0
        vy = 0
        tiltDeg = 0
        squashX = 1.0
        squashY = 1.0
        squashVx = 0
        squashVy = 0
        if let p = delegate?.panel {
            applyLayerTransform(panel: p, faceLocal: .zero, tiltDeg: 0)
        }
        delegate = nil
        cachedScreens.removeAll(keepingCapacity: true)
    }

    private static func resolveFaceLocal(delegate d: CompanionDelegate, panel p: NSPanel) -> CGRect {
        d.regions["face"] ?? CGRect(
            x: p.frame.width - 83 - d.figure.size,
            y: p.frame.height - 35 - d.figure.size,
            width: d.figure.size,
            height: d.figure.size
        )
    }

    private func computeReleaseVelocity(now: TimeInterval) -> CGPoint? {
        guard let newest = samples.last else { return nil }
        // If the user paused briefly before releasing, treat it as a calm drop.
        if now - newest.time > 0.085 { return nil }
        let cutoff = newest.time - 0.095
        guard let oldest = samples.first(where: { $0.time >= cutoff }) ?? samples.dropLast().last else { return nil }
        let dt = newest.time - oldest.time
        guard dt >= 0.008 else { return nil }
        let rawVx = (newest.point.x - oldest.point.x) / dt
        let rawVy = (newest.point.y - oldest.point.y) / dt
        let speed = hypot(rawVx, rawVy)
        guard speed >= 820 else { return nil }
        let maxSpeed: CGFloat = 3800
        if speed > maxSpeed {
            let scale = maxSpeed / speed
            return CGPoint(x: rawVx * scale, y: rawVy * scale)
        }
        return CGPoint(x: rawVx, y: rawVy)
    }

    @discardableResult
    func tryStartFling(delegate: CompanionDelegate) -> Bool {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let panel = delegate.panel,
              let vel = computeReleaseVelocity(now: ProcessInfo.processInfo.systemUptime) else {
            resetSamples()
            return false
        }
        resetSamples()
        cancel()

        self.delegate = delegate
        self.vx = vel.x
        self.vy = vel.y
        self.tiltDeg = dragTiltDeg
        self.dragTiltDeg = 0
        self.squashX = 1.0
        self.squashY = 1.0
        self.squashVx = 0
        self.squashVy = 0
        self.posX = panel.frame.origin.x
        self.posY = panel.frame.origin.y
        self.panelSize = panel.frame.size
        self.faceLocal = Self.resolveFaceLocal(delegate: delegate, panel: panel)
        self.cachedScreens = NSScreen.screens.map {
            ScreenCache(frame: $0.frame, bounds: $0.visibleFrame.insetBy(dx: 6, dy: 6))
        }

        let now = CACurrentMediaTime()
        self.lastTickTime = now
        self.startedAt = now
        self.lastImpactAt = 0
        self.didHardBounce = false

        let maxHz = Float(max(60, panel.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 120))
        let link = panel.displayLink(target: self, selector: #selector(onTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: maxHz, maximum: maxHz, preferred: maxHz)
        link.add(to: .main, forMode: .common)
        self.displayLink = link
        return true
    }

    private func activeBounds(for face: CGRect) -> CGRect? {
        let center = CGPoint(x: face.midX, y: face.midY)
        if let hit = cachedScreens.first(where: { $0.frame.contains(center) }) {
            return hit.bounds
        }
        return cachedScreens.first?.bounds
    }

    @objc private func onTick(_ link: CADisplayLink) {
        guard let d = delegate, let panel = d.panel, panel.isVisible else {
            cancel()
            return
        }
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(0.025, max(0.002, now - lastTickTime)))
        let dtd = Double(dt)
        lastTickTime = now

        // Exponential air drag (frame-rate independent)
        let drag = exp(-2.25 * dt)
        vx *= drag
        vy *= drag
        posX += vx * dt
        posY += vy * dt

        // Compute world avatar face rect purely from cached local rect (zero WindowServer / NSScreen IPC)
        let face = CGRect(
            x: posX + faceLocal.minX,
            y: (posY + panelSize.height) - faceLocal.maxY,
            width: faceLocal.width,
            height: faceLocal.height
        )

        if let bounds = activeBounds(for: face) {
            var hitH = false
            var hitV = false
            var impactSpeed: CGFloat = 0

            if face.minX < bounds.minX && vx < 0 {
                posX += bounds.minX - face.minX
                impactSpeed = max(impactSpeed, abs(vx))
                vx = -vx * 0.58
                vy *= 0.88
                hitH = true
            } else if face.maxX > bounds.maxX && vx > 0 {
                posX -= face.maxX - bounds.maxX
                impactSpeed = max(impactSpeed, abs(vx))
                vx = -vx * 0.58
                vy *= 0.88
                hitH = true
            }

            if face.minY < bounds.minY && vy < 0 {
                posY += bounds.minY - face.minY
                impactSpeed = max(impactSpeed, abs(vy))
                vy = -vy * 0.58
                vx *= 0.88
                hitV = true
            } else if face.maxY > bounds.maxY && vy > 0 {
                posY -= face.maxY - bounds.maxY
                impactSpeed = max(impactSpeed, abs(vy))
                vy = -vy * 0.58
                vx *= 0.88
                hitV = true
            }

            if (hitH || hitV) && now - lastImpactAt > 0.095 {
                lastImpactAt = now
                let intensity = Double(min(1.0, max(0.25, impactSpeed / 1800.0)))
                if hitH && !hitV {
                    squashX = 1.0 - 0.24 * intensity
                    squashY = 1.0 + 0.18 * intensity
                } else {
                    squashX = 1.0 + 0.20 * intensity
                    squashY = 1.0 - 0.24 * intensity
                }
                squashVx = 0
                squashVy = 0
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
                if !d.isDNDCurrentlyActive() && !(UserDefaults.standard.bool(forKey: quietCallsKey) && d.isCallActive()) {
                    d.playCardChime(.pop, volume: Float(min(0.42, 0.16 + intensity * 0.26)))
                }
                if !didHardBounce && intensity >= 0.42 {
                    didHardBounce = true
                    _ = d.figure.playOriginal(hitH ? .tilt : .hop)
                }
            }
        }

        // Single WindowServer move per 120Hz frame
        panel.setFrameOrigin(NSPoint(x: posX, y: posY))

        // Frame-rate independent smooth lean + damped spring squash/stretch directly on CALayer
        let targetTilt = max(-22.0, min(22.0, Double(vx) * 0.013))
        let alpha = 1.0 - exp(-22.0 * dtd)
        tiltDeg += (targetTilt - tiltDeg) * alpha

        let kSpring = 260.0
        let damping = 18.0
        let ax = (1.0 - squashX) * kSpring - squashVx * damping
        let ay = (1.0 - squashY) * kSpring - squashVy * damping
        squashVx += ax * dtd
        squashVy += ay * dtd
        squashX += squashVx * dtd
        squashY += squashVy * dtd

        applyLayerTransform(panel: panel, faceLocal: faceLocal, tiltDeg: tiltDeg, scaleX: squashX, scaleY: squashY)

        if d.bubble?.isVisible == true || d.pomodoroWindow?.isVisible == true || QuickTimerManager.shared.controller.isVisibleInHUD {
            d.alignBubble(fastMove: true)
        }

        let speed = hypot(vx, vy)
        let squashSettled = abs(squashX - 1.0) < 0.008 && abs(squashY - 1.0) < 0.008 && abs(squashVx) < 0.05 && abs(squashVy) < 0.05
        if (speed < 55 && squashSettled) || (now - startedAt) > 2.8 {
            let finalOrigin = NSPoint(x: posX, y: posY)
            cancel()
            if !didHardBounce {
                d.figure.triggerLandingBounce()
            }
            UserDefaults.standard.set(NSStringFromPoint(finalOrigin), forKey: "figure-origin-v3")
            d.alignPomodoroHUD(animated: false)
            d.alignBubble()
            d.updateTracking()
        }
    }
}
