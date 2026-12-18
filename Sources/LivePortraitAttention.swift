import simd

/// Silent tracking adds only the gaze the baked head turn hasn't covered yet.
/// All distances except pointer proximity are fractions of the interocular span.
struct LivePortraitAttention {
    private var previous: SIMD2<Float>?
    private var gaze = SIMD2<Float>.zero
    private var gazeVelocity = SIMD2<Float>.zero
    private var sinceFlick: Float = 2
    private var proximity: Float = 0
    private(set) var smile: Float = 0
    private(set) var brow: Float = 0

    mutating func update(cursor: SIMD2<Float>, target: SIMD2<Float>, facing: SIMD2<Float>,
                         distance: Float, still: Float, jitter: SIMD2<Float>, dt: Float, active: Bool) {
        let speed = simd_distance(cursor, previous ?? cursor) / dt
        previous = active ? cursor : nil
        sinceFlick += dt
        if !active { sinceFlick = 2 }
        if active && sinceFlick > 1.55 && speed > 4.8 && still < 0.08 {
            sinceFlick = 0
        }
        // One short eyebrow lift per fast sweep, with a slower release.
        let lift = LivePortraitVoicePose.ramp(sinceFlick, 0, 0.105)
                 * (1 - LivePortraitVoicePose.ramp(sinceFlick, 0.12, 0.53))
        brow += (0.46 * lift - brow) * (1 - exp(-dt * 24))

        // Passing through the portrait should not trigger a full smile.
        let near = active ? 1 - LivePortraitVoicePose.ramp(distance, 0.74, 1.75) : 0
        proximity += (near - proximity) * (1 - exp(-dt * 8))
        let settle = 1 - LivePortraitVoicePose.ramp(still, 0.48, 1.85)
        let warmth = near * LivePortraitVoicePose.ramp(proximity, 0.38, 0.94) * settle
        smile += (0.53 * warmth - smile) * (1 - exp(-dt * (warmth > smile ? 8 : 5)))

        // Leave less room to move outward once the baked iris approaches
        // the lid. Looking back towards the centre is still unrestricted.
        // A limited turn must not push the iris farther into the lid
        // once the head has reached its last usable column.
        var residual = target - facing
        if residual.x * facing.x > 0 {
            residual.x *= 1 - LivePortraitVoicePose.ramp(abs(facing.x), 0.66, 0.80)
        }
        let outward = simd_max(.zero, residual * facing)
        let reach = 1 / (1 + 3 * outward)
        let saccade = SIMD2<Float>(0.030 * tanh(1.65 * residual.x), 0.015 * tanh(1.6 * residual.y))
        let fixation = jitter * (0.20 + 0.55 * LivePortraitVoicePose.ramp(still, 0.5, 1.2))
        // The lead disappears when the head catches up. Keep a small downward
        // fixation inside the lids while both the target and the face are low.
        let down = LivePortraitVoicePose.ramp(min(target.y, facing.y), 0.20, 0.88)
        let downRight = down * LivePortraitVoicePose.ramp(facing.x, 0.25, 0.80)
        let upLeft = LivePortraitVoicePose.ramp(min(-target.y, -facing.y), 0.20, 0.88)
                   * LivePortraitVoicePose.ramp(-facing.x, 0.25, 0.80)
        let goal = active ? saccade * reach + fixation + SIMD2(0, 0.019 * down + 0.018 * downRight - 0.016 * upLeft) : .zero

        // Preserve eye velocity through brief corrections and frame-rate changes.
        let omega: Float = 58 + 54 * LivePortraitVoicePose.ramp(simd_length(residual), 0.72, 1.32)
        // A new fixation may arrive at the end of a 30 Hz idle frame.
        // Don't apply the full interval to a target we have only just seen.
        let h = min(dt, simd_length_squared(gaze - goal) > 0.0001 ? 1.0 / 60 : 1.0 / 30)
        let offset = gaze - goal
        let travel = (gazeVelocity + offset * omega) * h
        let decay = exp(-omega * h)
        gaze = goal + (offset + travel) * decay
        gazeVelocity = (gazeVelocity - travel * omega) * decay
    }

    func lead(for eyes: LivePortraitEyePoseBox, lowerDiagonal: Float = 0, glance: SIMD2<Float> = .zero) -> SIMD2<Float> {
        let span = max(0.08, simd_distance(eyes.leftCenter, eyes.rightCenter))
        let limit = simd_min(eyes.leftRadius, eyes.rightRadius) / span * SIMD2<Float>(0.20, 0.26 + 0.10 * lowerDiagonal)
        return simd_clamp(gaze + glance + SIMD2(0, 0.009 * lowerDiagonal), -limit, limit)
    }
}
