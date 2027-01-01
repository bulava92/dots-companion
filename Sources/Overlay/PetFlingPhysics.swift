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

    private enum FlingMode {
        case gentle
        case hard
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
    private var bounceCount = 0
    private var flingMode: FlingMode = .gentle
    private var dragTiltDeg: Double = 0
    private var lastCuteReaction: LivePortraitReaction?
    private var lastAngryReaction: LivePortraitReaction?

    private static let cuteReactions: [LivePortraitReaction] = [
        .smile, .coySmile, .shySmile, .wink, .winkRight,
        .kiss, .airKiss, .plead, .dreamy, .curious, .laugh, .stifledLaugh
    ]
    private static let angryReactions: [LivePortraitReaction] = [
        .angry, .stern, .annoyed, .pout, .eyeRoll, .skeptical, .shakeHead
    ]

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
        if let face = d.regions["face"] { return face }
        let lp = LivePortraitStore.shared.isActiveOnScreen
        let sz = lp ? LivePortraitStore.shared.portraitSize : d.figure.size
        let trailing: CGFloat = lp ? 20 : 83
        let bottom: CGFloat = lp ? 16 : 35
        return CGRect(
            x: p.frame.width - trailing - sz,
            y: p.frame.height - bottom - sz,
            width: sz,
            height: sz
        )
    }

    private func computeReleaseVelocity(now: TimeInterval) -> (velocity: CGPoint, mode: FlingMode)? {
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
        guard speed >= 260 else { return nil }
        let mode: FlingMode = speed >= 1350 ? .hard : .gentle
        if mode == .gentle {
            // Smooth glide toward the screen edge in the thrown direction.
            let glideSpeed = max(1250, min(1650, speed * 1.25))
            let scale = glideSpeed / speed
            return (CGPoint(x: rawVx * scale, y: rawVy * scale), .gentle)
        } else {
            let boosted = min(5600, speed * 1.28)
            let scale = boosted / speed
            return (CGPoint(x: rawVx * scale, y: rawVy * scale), .hard)
        }
    }

    private func pickReaction(angry: Bool) -> LivePortraitReaction {
        let pool = angry ? Self.angryReactions : Self.cuteReactions
        let prev = angry ? lastAngryReaction : lastCuteReaction
        let candidates = pool.filter { $0 != prev }
        let chosen = (candidates.isEmpty ? pool : candidates).randomElement() ?? (angry ? .angry : .smile)
        if angry { lastAngryReaction = chosen } else { lastCuteReaction = chosen }
        return chosen
    }

    @discardableResult
    func tryStartFling(delegate: CompanionDelegate) -> Bool {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let panel = delegate.panel,
              let launch = computeReleaseVelocity(now: ProcessInfo.processInfo.systemUptime) else {
            resetSamples()
            return false
        }
        resetSamples()
        cancel()

        self.delegate = delegate
        self.vx = launch.velocity.x
        self.vy = launch.velocity.y
        self.flingMode = launch.mode
        self.bounceCount = 0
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

        // Exponential air drag (frame-rate independent): gentle glides cleanly to the edge, hard preserves lively inertia.
        let dragRate: CGFloat = (flingMode == .hard) ? 1.05 : 0.45
        let drag = exp(-dragRate * dt)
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

        var settledAtEdge = false
        if let bounds = activeBounds(for: face) {
            var hitH = false
            var hitV = false
            var impactSpeed: CGFloat = 0
            let restitution: CGFloat = (flingMode == .hard) ? 0.82 : 0.0
            let tangentKeep: CGFloat = (flingMode == .hard) ? 0.94 : 0.0

            if face.minX < bounds.minX && vx < 0 {
                posX += bounds.minX - face.minX
                impactSpeed = max(impactSpeed, abs(vx))
                vx = -vx * restitution
                vy *= tangentKeep
                hitH = true
            } else if face.maxX > bounds.maxX && vx > 0 {
                posX -= face.maxX - bounds.maxX
                impactSpeed = max(impactSpeed, abs(vx))
                vx = -vx * restitution
                vy *= tangentKeep
                hitH = true
            }

            if face.minY < bounds.minY && vy < 0 {
                posY += bounds.minY - face.minY
                impactSpeed = max(impactSpeed, abs(vy))
                vy = -vy * restitution
                vx *= tangentKeep
                hitV = true
            } else if face.maxY > bounds.maxY && vy > 0 {
                posY -= face.maxY - bounds.maxY
                impactSpeed = max(impactSpeed, abs(vy))
                vy = -vy * restitution
                vx *= tangentKeep
                hitV = true
            }

            if (hitH || hitV) && now - lastImpactAt > 0.085 {
                lastImpactAt = now
                if flingMode == .gentle {
                    settledAtEdge = true
                    let intensity = Double(min(0.45, max(0.18, impactSpeed / 2200.0)))
                    if hitH && !hitV {
                        squashX = 1.0 - 0.14 * intensity
                        squashY = 1.0 + 0.10 * intensity
                    } else {
                        squashX = 1.0 + 0.10 * intensity
                        squashY = 1.0 - 0.14 * intensity
                    }
                    squashVx = 0
                    squashVy = 0
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                } else {
                    bounceCount += 1
                    let intensity = Double(min(1.0, max(0.28, impactSpeed / 1700.0)))
                    if hitH && !hitV {
                        squashX = 1.0 - 0.28 * intensity
                        squashY = 1.0 + 0.22 * intensity
                    } else {
                        squashX = 1.0 + 0.22 * intensity
                        squashY = 1.0 - 0.28 * intensity
                    }
                    squashVx = 0
                    squashVy = 0
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
                    if !d.isDNDCurrentlyActive() && !(UserDefaults.standard.bool(forKey: quietCallsKey) && d.isCallActive()) {
                        d.playCardChime(.pop, volume: Float(min(0.45, 0.18 + intensity * 0.27)))
                    }
                    if !didHardBounce && intensity >= 0.35 {
                        didHardBounce = true
                        _ = d.figure.playOriginal(hitH ? .tilt : .hop)
                    }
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
        let maxDuration: CFTimeInterval = (flingMode == .hard) ? 4.6 : 2.6
        let stopSpeed: CGFloat = (flingMode == .hard) ? 75 : 55
        if ((speed < stopSpeed || settledAtEdge) && squashSettled) || (now - startedAt) > maxDuration {
            let finalOrigin = NSPoint(x: posX, y: posY)
            let wasHard = (flingMode == .hard) || didHardBounce || bounceCount > 0
            cancel()
            if !wasHard {
                d.figure.triggerLandingBounce()
            }
            if LivePortraitStore.shared.isActiveOnScreen {
                LivePortraitStore.shared.triggerReaction(pickReaction(angry: wasHard))
            }
            UserDefaults.standard.set(NSStringFromPoint(finalOrigin), forKey: "figure-origin-v3")
            d.alignPomodoroHUD(animated: false)
            d.alignBubble()
            d.updateTracking()
        }
    }
}
