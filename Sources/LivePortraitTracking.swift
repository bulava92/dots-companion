import simd

/// One continuous pose in grid cells for cursor tracking and speech.
struct LivePortraitTracking {
    private static let origin = SIMD2(Float(LivePortraitLayout.centerCol), Float(LivePortraitLayout.centerRow))
    private(set) var position = origin
    private(set) var velocity = SIMD2<Float>.zero
    var offset: SIMD2<Float> { position - Self.origin }

    var facing: SIMD2<Float> { offset / Self.origin }
    // Per-side gain affects the approach, never the final grid coordinate.
    private let negativeGain: SIMD2<Float>
    private let positiveGain: SIMD2<Float>
    private var narrowRightLid = false
    private var compressedLowerLeft = false
    private var relaxedRoll: Float?
    // The shoulder girdle follows a sustained change in orientation. The
    // difference from the head also gives the direction of hair inertia.
    private(set) var shoulders = SIMD2<Float>.zero
    private var shoulderVelocity = SIMD2<Float>.zero
    private var shoulderTarget: SIMD2<Float> {
        facing * LivePortraitVoicePose.ramp(simd_length(facing), 0.15, 0.83)
    }
    var hairLag: SIMD2<Float> { shoulderTarget - shoulders }
    private var turnGoal = SIMD2<Float>.zero
    private var release: Float = 1
    private var glow: Float = 0
    var returning: Bool { release > 0 && release < 1 }

    init(eyes: [[LivePortraitEyePoseBox]] = []) {
        let r = LivePortraitLayout.centerRow, c = LivePortraitLayout.centerCol
        guard eyes.count == 2 * r + 1, eyes.allSatisfy({ $0.count == 2 * c + 1 }) else {
            negativeGain = SIMD2(0.40, 0.42)
            positiveGain = negativeGain
            return
        }
        let front = eyes[r][c]
        let span = max(0.08, simd_distance(front.leftCenter, front.rightCenter))
        // Use the portrait's measured landmarks. A clean outer column
        // keeps its full range. Compare lid aspect, not absolute size.
        let right = eyes[r][2 * c]
        let lowLeft = eyes[2 * r][0]
        func aspect(_ radius: SIMD2<Float>) -> Float { radius.y / max(0.001, radius.x) }
        narrowRightLid = aspect(right.leftRadius) < 0.90 * aspect(front.leftRadius)
        compressedLowerLeft = simd_distance(lowLeft.leftCenter, lowLeft.rightCenter) < 0.85 * span
        func gain(_ pose: LivePortraitEyePoseBox, axis: Int) -> Float {
            let shift = (pose.leftCenter - front.leftCenter + pose.rightCenter - front.rightCenter) * 0.5
            let travel = abs(shift[axis]) / span
            return min(0.47, max(0.21, 0.68 - 0.72 * travel))
        }
        negativeGain = SIMD2(gain(eyes[r][0], axis: 0), gain(eyes[0][c], axis: 1))
        positiveGain = SIMD2(gain(eyes[r][2 * c], axis: 0), gain(eyes[2 * r][c], axis: 1))
    }

    // Use the actual distance to the display edge, even when the portrait
    // sits near a corner. Only guard against a zero or off-screen span.
    static func cursorAxis(_ distance: Float, span: Float) -> Float {
        let t = min(1, max(-1, distance / max(1, span)))
        return 0.25 * tanh(t * 1.6) / tanh(1.6) + 0.75 * t
    }

    func headDirection(_ tilt: SIMD2<Float>) -> SIMD2<Float> {
        let t = simd_clamp(tilt, SIMD2(repeating: -1), SIMD2(repeating: 1))
        let gain = SIMD2(t.x < 0 ? negativeGain.x : positiveGain.x, t.y < 0 ? negativeGain.y : positiveGain.y)
        // Keep the full upward pitch across the whole top edge; inset yaw on
        // upper corners instead of clamping pitch so the face stays undistorted
        // while still tracking all the way to the top of the screen.
        let eased = t * (1 + gain * (1 - t * t))
        let side = LivePortraitVoicePose.ramp(abs(t.x), 0.42, 0.97)
        let reach = LivePortraitVoicePose.ramp(abs(t.y), 0.18, 0.90)
        let edge = t.y > 0 ? 0.85 * side : side
        let pitch = 1 - (1 - reach * (1 - side + edge)) / Self.origin.y
        // Inset outer columns on corners where extreme combined yaw + pitch
        // compresses the far eyelid or stretches the jawline.
        let down = LivePortraitVoicePose.ramp(t.y, 0.12, 0.94)
        let up = LivePortraitVoicePose.ramp(-t.y, 0.20, 0.92)
        let lowerInset = t.x > 0 ? (narrowRightLid ? 1 : down) : (compressedLowerLeft ? down : 0)
        let inset = max(lowerInset, 1.2 * up)
        let limit = 1 - inset / Self.origin.x
        let yaw = t.x * (limit + min(gain.x, 0.45 * limit) * (1 - t.x * t.x))
        return SIMD2(yaw, eased.y * pitch)
    }

    // The centre image already contains the detail for a small idle sway.
    // Keep the full optical displacement but fade in neighbouring textures
    // only as their appearance starts to matter. No switch on cursor wakeup.
    static func textureBlend(offset: SIMD2<Float>, fraction: SIMD2<Float>) -> SIMD2<Float> {
        let distance = simd_abs(offset)
        let outside = LivePortraitVoicePose.ramp(distance.x, 1.25, 2.0)
        let x = LivePortraitVoicePose.ramp(distance.x, 0.32, 0.82)
        let y = max(outside, LivePortraitVoicePose.ramp(distance.y, 0.34, 0.84))
        let neutral = SIMD2<Float>(offset.x < 0 ? 1 : 0, offset.y < 0 ? 1 : 0)
        return simd_mix(neutral, fraction, SIMD2(max(x, y), y))
    }

    var moving: Bool {
        // Include the deceleration after the cursor stops and the return from a
        // long hold. Slow ambient glances can stay at the idle frame rate.
        simd_length_squared(velocity) > 1.44 || simd_length_squared(turnGoal - facing) > 0.012 ||
            simd_length_squared(shoulderVelocity) > 0.36
    }

    mutating func updateSpeech(active: Bool, dt: Float) {
        release = active ? 0 : min(1, release + dt / 0.34)
    }

    mutating func rimGlow(_ target: Float, dt: Float) -> Float {
        glow += (target - glow) * (1 - exp(-min(dt, 1.0 / 60) * (target > glow ? 14 : 9)))
        return glow
    }

    mutating func track(_ tilt: SIMD2<Float>, idle: Bool, preparing: Bool, dt: Float) {
        if preparing {
            center(omega: 13, dt: dt)
            return
        }
        let weight = release * release * (3 - 2 * release)
        // Let the target travel faster on long cursor reversals. Keep a single
        // speed limit along the diagonal and a fixed damping rate through the stop.
        let followingCursor = !idle && release == 1
        let response: Float = followingCursor ? 27 : 23
        let resistance: Float = followingCursor ? 3.6 : 14
        let delta = headDirection(tilt) - turnGoal
        let rate = response / sqrt(1 + simd_length_squared(delta) * resistance)
        turnGoal += delta * (1 - exp(-min(dt, 1.0 / 30) * rate))
        let target = Self.origin * (1 + turnGoal * weight)
        let omega: Float = idle ? 9.5 : (followingCursor ? 20 : 18)
        step(to: target, omega: omega, dt: dt)
    }

    // Yaw and pitch in the generated views also roll the eye line. Retain
    // the original head tilt and let only part of that extra roll through.
    // The remaining roll trails the turn, then stops without a rebound.
    mutating func rollCorrection(tilt: Float, neutral: Float, dt: Float) -> Float {
        let level = 0.09 * tanh((neutral - tilt) * 5.5)
        let target = tilt + level
        let lag = ((relaxedRoll ?? target) - target) * exp(-min(dt, 1.0 / 30) * 11)
        relaxedRoll = target + lag
        return level + 0.027 * tanh(lag * 18)
    }

    mutating func center(omega: Float, dt: Float) {
        turnGoal = .zero
        step(to: Self.origin, omega: omega, dt: dt)
        if simd_length_squared(offset) < 1e-8 && simd_length_squared(velocity) < 1e-6 { rest() }
    }

    mutating func rest() {
        position = Self.origin
        velocity = .zero
    }

    // Exact critically damped integration preserves velocity across 30/60 Hz
    // switches. Don't spend time from a stalled frame on a newly arrived goal.
    private mutating func step(to target: SIMD2<Float>, omega: Float, dt: Float) {
        let h = min(dt, 1.0 / 30)
        let previous = shoulderTarget
        Self.damp(&position, &velocity, to: target, omega: omega, dt: h)
        position = simd_clamp(position, .zero, Self.origin * 2)
        Self.damp(&shoulders, &shoulderVelocity, to: (previous + shoulderTarget) * 0.5, omega: 12, dt: h)
    }

    private static func damp(_ value: inout SIMD2<Float>, _ speed: inout SIMD2<Float>,
                             to target: SIMD2<Float>, omega: Float, dt: Float) {
        let delta = value - target
        let travel = (speed + delta * omega) * dt
        let decay = exp(-omega * dt)
        value = target + (delta + travel) * decay
        speed = (speed - travel * omega) * decay
    }
}
