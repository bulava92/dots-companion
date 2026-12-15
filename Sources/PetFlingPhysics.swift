import AppKit
import QuartzCore

/// 120Hz inertial throw ("fling") physics for the desktop mascot.
/// Calm drags land normally; fast flicks (> 850 pt/s) launch Pixie across the
/// screen with smooth exponential air drag, elastic bounces off monitor edges,
/// squash-and-stretch wall impacts, haptics, and mid-air catch support.
@MainActor
final class PetFlingPhysics: NSObject {
    static let shared = PetFlingPhysics()

    private struct Sample {
        let point: CGPoint
        let time: TimeInterval
    }

    private var samples: [Sample] = []
    private var displayLink: CADisplayLink?
    private weak var delegate: CompanionDelegate?
    private var vx: CGFloat = 0
    private var vy: CGFloat = 0
    private var lastTickTime: CFTimeInterval = 0
    private var startedAt: CFTimeInterval = 0
    private var lastImpactAt: CFTimeInterval = 0
    private var didHardBounce = false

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

    func cancel() {
        displayLink?.invalidate()
        displayLink = nil
        vx = 0
        vy = 0
        if let d = delegate {
            d.figure.dragTilt = 0
        }
        delegate = nil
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
        guard speed >= 850 else { return nil }
        let maxSpeed: CGFloat = 3600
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
        let now = CACurrentMediaTime()
        self.lastTickTime = now
        self.startedAt = now
        self.lastImpactAt = 0
        self.didHardBounce = false

        let link = panel.displayLink(target: self, selector: #selector(onTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.displayLink = link
        return true
    }

    @objc private func onTick(_ link: CADisplayLink) {
        guard let d = delegate, let panel = d.panel, panel.isVisible else {
            cancel()
            return
        }
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(0.033, max(0.002, now - lastTickTime)))
        lastTickTime = now

        // Exponential air drag (smooth, natural deceleration)
        let drag = exp(-2.35 * dt)
        vx *= drag
        vy *= drag

        var origin = panel.frame.origin
        origin.x += vx * dt
        origin.y += vy * dt
        panel.setFrameOrigin(origin)

        // Bounce off current screen visibleFrame edges using actual avatar face rect
        if let face = d.avatarFrame(),
           let screen = d.activeScreen(face) ?? NSScreen.main {
            let bounds = screen.visibleFrame.insetBy(dx: 6, dy: 6)
            var hitH = false
            var hitV = false
            var impactSpeed: CGFloat = 0

            if face.minX < bounds.minX && vx < 0 {
                origin.x += bounds.minX - face.minX
                impactSpeed = max(impactSpeed, abs(vx))
                vx = -vx * 0.56
                vy *= 0.88
                hitH = true
            } else if face.maxX > bounds.maxX && vx > 0 {
                origin.x -= face.maxX - bounds.maxX
                impactSpeed = max(impactSpeed, abs(vx))
                vx = -vx * 0.56
                vy *= 0.88
                hitH = true
            }

            if face.minY < bounds.minY && vy < 0 {
                origin.y += bounds.minY - face.minY
                impactSpeed = max(impactSpeed, abs(vy))
                vy = -vy * 0.56
                vx *= 0.88
                hitV = true
            } else if face.maxY > bounds.maxY && vy > 0 {
                origin.y -= face.maxY - bounds.maxY
                impactSpeed = max(impactSpeed, abs(vy))
                vy = -vy * 0.56
                vx *= 0.88
                hitV = true
            }

            if hitH || hitV {
                panel.setFrameOrigin(origin)
                if now - lastImpactAt > 0.095 {
                    lastImpactAt = now
                    let intensity = Double(min(1.0, max(0.25, impactSpeed / 1800.0)))
                    d.figure.triggerWallImpact(horizontal: hitH && !hitV, intensity: intensity)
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
        }

        // Dynamic lean in flight direction
        let targetTilt = max(-22.0, min(22.0, Double(vx) * 0.013))
        d.figure.dragTilt = d.figure.dragTilt * 0.72 + targetTilt * 0.28
        d.alignBubble(fastMove: true)

        let speed = hypot(vx, vy)
        if speed < 65 || (now - startedAt) > 2.6 {
            let finalOrigin = panel.frame.origin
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
