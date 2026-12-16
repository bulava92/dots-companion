import QuartzCore
import simd

/// Audio suggests a blink onset. Finish the blink on a monotonic clock even
/// if playback stops, or the player skips past the end of a pause.
struct LivePortraitBlink {
    private var next = CACurrentMediaTime() + 4.2
    private var speechStart: Double?
    private var start = -10.0
    private var duration = 0.15
    private var doubleBlink = false
    private(set) var anchor = 0

    static func nearest(to position: SIMD2<Float>) -> Int {
        var anchor = 0
        var distance = Float.infinity
        for (i, (row, col)) in LivePortraitLayout.blinkAnchors.enumerated() {
            let d = simd_distance_squared(position, SIMD2(Float(col), Float(row)))
            if d < distance { distance = d; anchor = i }
        }
        return anchor
    }

    func isActive(at now: Double) -> Bool {
        now - start < duration + 0.06
    }

    mutating func update(now: Double, position: SIMD2<Float>, speed: Float,
                         speaking: Bool, cue: Bool) -> Float {
        // Give a forthcoming pause priority over the idle timer, but don't
        // suppress spontaneous blinks during a long uninterrupted sentence.
        if speaking {
            if speechStart == nil { speechStart = now }
        } else { speechStart = nil }
        let onPause = cue && now - start > 1.9
        let overdue = now >= next && now - (speechStart ?? 0) > 2.4
        if (onPause || overdue) && speed < 4.5 {
            start = now
            duration = Double.random(in: 0.148...0.178)
            anchor = Self.nearest(to: position)
            doubleBlink = !speaking && !doubleBlink && Double.random(in: 0...1) < 0.12
            next = now + (doubleBlink ? duration + 0.10 : Double.random(in: 4.2...6.3))
        }
        let phase = Float((now - start) / duration)
        guard phase >= 0, phase < 1 else { return 0 }
        let t = min(1, min(phase / 0.30, (1 - phase) / 0.59))
        return t * t * (3 - 2 * t)
    }
}

extension LivePortraitEyePoseBox {
    /// Roll, individual eye widths and shared vertical scale. Use both eyes
    /// for height so a partially occluded eye cannot skew a single eyelid.
    func blinkScale(relativeTo anchor: Self) -> SIMD4<Float> {
        func ratio(_ source: Float, _ current: Float) -> Float {
            min(1.18, max(0.84, source / max(0.001, current)))
        }
        return SIMD4(anchor.eyeTilt - eyeTilt,
                     ratio(anchor.leftRadius.x, leftRadius.x),
                     ratio(anchor.rightRadius.x, rightRadius.x),
                     ratio(anchor.leftRadius.y + anchor.rightRadius.y, leftRadius.y + rightRadius.y))
    }
}
