import Foundation
import simd
import Vision

/// Measurements use the eye line as the horizontal axis, so roll alone
/// cannot change the estimated aperture or make a pupil drift.
struct LivePortraitFaceFit {
    typealias Pair = SIMD2<Float>
    let aperture: Pair
    let iris: Pair?
    let mouthWidth: Float
    let jawDepth: Float

    init(aperture: Pair, iris: Pair?, mouthWidth: Float, jawDepth: Float) {
        self.aperture = aperture
        self.iris = iris
        self.mouthWidth = mouthWidth
        self.jawDepth = jawDepth
    }

    init?(_ face: VNFaceObservation) {
        guard let points = face.landmarks else { return nil }
        func read(_ region: VNFaceLandmarkRegion2D?) -> [Pair] {
            (region?.pointsInImage(imageSize: CGSize(width: 512, height: 512)) ?? []).map {
                Pair(Float($0.x), 512 - Float($0.y))
            }
        }
        let left = read(points.leftEye), right = read(points.rightEye)
        guard left.count >= 4, right.count >= 4 else { return nil }
        let l = left.reduce(.zero, +) / Float(left.count)
        let r = right.reduce(.zero, +) / Float(right.count)
        let span = simd_distance(l, r)
        guard span > 28, span < 230 else { return nil }
        let x = (r - l) / span, y = Pair(-x.y, x.x)
        func extent(_ outline: [Pair], _ axis: Pair) -> Float {
            let v = outline.map { simd_dot($0, axis) }
            return (v.max() ?? 0) - (v.min() ?? 0)
        }
        let widths = Pair(extent(left, x), extent(right, x))
        guard widths.min() > span * 0.18, widths.max() < span * 0.75 else { return nil }
        let opening = Pair(extent(left, y), extent(right, y)) / widths
        guard opening.min() > 0.10, opening.max() < 0.65 else { return nil }
        var offsets: Pair?
        if let a = read(points.leftPupil).first, let b = read(points.rightPupil).first {
            let value = Pair(simd_dot(a - l, x), simd_dot(b - r, x)) / widths
            if abs(value.x) < 0.4 && abs(value.y) < 0.4 { offsets = value }
        }
        let depth = read(points.faceContour).map { simd_dot($0 - (l+r)*0.5, y) }.max() ?? 0
        let width = extent(read(points.outerLips), x) / span
        self.init(aperture: opening, iris: offsets,
                  mouthWidth: (0.45...1.35).contains(width) ? width : 0.85,
                  jawDepth: (1.05...2.4).contains(depth/span) ? depth/span : 1.7)
    }

    // Keep the resting smile fixed, and preserve the order and timing of
    // authored gestures. No gain is applied to speech or tracking angles.
    func expression(_ control: LivePortraitControl) -> LivePortraitControl {
        var c = control
        let width = min(1.10, max(0.90, 0.85 / mouthWidth))
        let jaw = min(1.08, max(0.92, jawDepth / 1.7))
        c.smile = 0.16 + (control.smile - 0.16) * width
        c.mouthEee *= width
        c.mouthAaa *= jaw
        c.mouthWoo /= width
        c.kissPucker /= width
        let scale = lidScale
        c.wink *= scale.x
        c.winkR *= scale.y
        c.lidBias = (scale - 1) * c.blink
        return c
    }

    var lidScale: Pair {
        simd_clamp(1 + (aperture - 0.31) * 1.25, Pair(repeating: 0.94), Pair(repeating: 1.10))
    }

    /// Left/right lid lift and horizontal pupil compensation in model units.
    func adjustment(to pose: Self, down: Float, side: Float) -> SIMD4<Float> {
        let reach = max(abs(side), abs(down))
        guard reach > 0, aperture.min() > 0.17 else { return .zero }
        // Allow the lid to follow a descending gaze without burying the iris.
        let target = aperture * (0.94 - 0.10 * max(0, down))
        let missing = simd_max(.zero, target - pose.aperture)
        let lift = simd_min(Pair(repeating: 3.6), missing * 52) * reach
        var shift = Pair.zero
        if let origin = iris, let current = pose.iris {
            // Compare travel, not absolute position. The neutral photo can
            // already be looking off-axis and the far eye is foreshortened.
            let travel = current - origin
            let difference = max(-0.036, min(0.036, travel.y - travel.x))
            shift = Pair(difference, -difference) * (17 * abs(side))
            let excess = simd_max(.zero, abs(side) > 0.1
                ? current * (side > 0 ? 1 : -1) - 0.145 : .zero)
            shift -= simd_min(Pair(repeating: 0.9), excess * 24) * side
        }
        return SIMD4(lowHalf: lift, highHalf: shift)
    }
}

struct LivePortraitPoseFit {
    let front: LivePortraitFaceFit?
    private let adjustments: [[SIMD4<Float>?]]

    init(_ samples: [[LivePortraitFaceFit?]]) {
        let mid = LivePortraitLayout.centerRow, center = LivePortraitLayout.centerCol
        let base = samples[mid][center]
        front = base
        adjustments = samples.enumerated().map { row, poses in
            poses.enumerated().map { col, pose in
                guard let base, let pose else { return nil }
                return base.adjustment(to: pose, down: Float(row-mid)/Float(mid), side: Float(col-center)/Float(center))
            }
        }
    }

    func apply(_ input: LivePortraitControl, row: Int, col: Int, blink: Float = 0) -> LivePortraitControl {
        guard let front else { return input }
        var control = input
        var sum = SIMD4<Float>.zero
        var total: Float = 0
        for r in max(0,row-1)...min(adjustments.count-1,row+1) {
            for c in max(0,col-1)...min(adjustments[r].count-1,col+1) {
                guard let adjustment = adjustments[r][c] else { continue }
                let weight: Float = (r == row ? 3 : 1) * (c == col ? 3 : 1)
                sum += adjustment * weight
                total += weight
            }
        }
        let value = adjustments[row][col] != nil && total > 0 ? sum / total : .zero
        let open = 1 - min(1, blink / 16.5)
        if row != LivePortraitLayout.centerRow || col != LivePortraitLayout.centerCol {
            control.lidBias = -value.lowHalf * open
            control.irisBias = value.highHalf * open
        }
        control.lidBias += (front.lidScale - 1) * blink
        return control
    }
}

extension LivePortraitControl {
    static func sstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x-a)/(b-a)))
        return t * t * (3 - 2 * t)
    }
    static func bell(_ u: Float, _ a: Float, _ peak: Float, _ b: Float) -> Float {
        u < peak ? sstep(a, peak, u) : 1 - sstep(peak, b, u)
    }
    static func reaction(_ mood: LivePortraitReaction, at u: Float, poseK: Float = 1, isTiltedPose: Bool = false) -> Self {
        func pulse(_ start: Float, _ rise: Float, _ hold: Float, _ end: Float) -> Float {
            sstep(start, rise, u) * (1 - sstep(hold, end, u))
        }
        switch mood {
        case .smile:
            let wave = bell(u, 0.16, 0.44, 0.76)
            let t = pulse(0.00, 0.20, 0.68, 0.98) + 0.14 * wave
            return LivePortraitControl(yawDeg: (1.5 * t + 0.5 * wave) * poseK, pitchDeg: -1.2 * t - 0.4 * wave,
                rollDeg: (-2.2 * t - 0.6 * wave) * poseK,
                blink: 0, eyebrow: 2.0 * t + 0.4 * wave,
                smile: 0.16 + 0.52 * t + 0.08 * wave, mouthAaa: 2.2 * t, mouthEee: 1.5 * t)
        case .coySmile:
            let gaze = pulse(0.00, 0.18, 0.72, 0.96)
            let wave = bell(u, 0.18, 0.46, 0.78)
            let t = pulse(0.04, 0.24, 0.68, 0.98) + 0.12 * wave
            return LivePortraitControl(yawDeg: (6.2 * t + 1.0 * wave) * poseK, pitchDeg: (4.0 * t + 0.6 * wave) * poseK,
                rollDeg: (6.5 * t + 0.8 * wave) * poseK,
                pupilX: -2.0 * gaze - 0.3 * wave, pupilY: 1.6 * gaze, blink: -0.6 * t,
                eyebrow: 2.6 * t, browAsym: 0.8 * t,
                smile: 0.16 + 0.36 * t, mouthAaa: -1.2 * t, lowerLipTuck: 0.22 * t)
        case .shySmile:
            let gaze = pulse(0.00, 0.18, 0.72, 0.96)
            let wave = bell(u, 0.20, 0.48, 0.80)
            let t = pulse(0.04, 0.24, 0.68, 0.98) + 0.14 * wave
            return LivePortraitControl(yawDeg: (-5.5 * t - 1.0 * wave) * poseK, pitchDeg: (5.2 * t + 0.8 * wave) * poseK,
                rollDeg: (-3.6 * t - 0.7 * wave) * poseK,
                pupilX: 3.4 * gaze + 0.8 * wave, pupilY: -3.2 * gaze, blink: 1.2 * t + 0.4 * wave,
                eyebrow: 1.2 * t, smile: 0.16 + 0.30 * t, lowerLipTuck: 0.35 * t)
        case .wink:
            let w = bell(u, 0.14, 0.32, 0.54)
            let sm = bell(u, 0.00, 0.36, 0.96)
            let hd = bell(u, 0.02, 0.34, 0.88)
            return LivePortraitControl(yawDeg: -4.2 * poseK * hd, pitchDeg: 3.8 * poseK * hd, rollDeg: 4.5 * poseK * hd,
                pupilX: 1.8 * hd, blink: -1.2 * w + 0.3 * sm, wink: 18.5 * w,
                eyebrow: 2.2 * sm, browAsym: -0.55 * w, smile: 0.16 + 0.44 * sm, mouthEee: 1.8 * sm)
        case .winkRight:
            let w = bell(u, 0.14, 0.32, 0.54)
            let sm = bell(u, 0.00, 0.36, 0.96)
            let hd = bell(u, 0.02, 0.34, 0.88)
            return LivePortraitControl(yawDeg: 4.5 * poseK * hd, pitchDeg: 3.8 * poseK * hd, rollDeg: -4.5 * poseK * hd,
                pupilX: -1.8 * hd, blink: -1.2 * w + 0.3 * sm, winkR: 19.5 * w,
                eyebrow: 2.2 * sm, browAsym: 0.55 * w, smile: 0.16 + 0.44 * sm, mouthEee: 1.8 * sm)
        case .kiss:
            let pucker = bell(u, 0.04, 0.36, 0.64), eyesClose = bell(u, 0.08, 0.35, 0.60)
            let afterSmile = bell(u, 0.46, 0.72, 0.98), lean = bell(u, 0.00, 0.38, 0.96)
            return LivePortraitControl(
                yawDeg: (2.8 * lean - 1.0 * afterSmile) * poseK,
                pitchDeg: (-2.8 * pucker + 0.8 * afterSmile) * poseK,
                rollDeg: (3.2 * lean) * poseK,
                blink: 16.5 * eyesClose + 2.0 * afterSmile,
                eyebrow: 1.6 * (pucker + afterSmile),
                smile: 0.16 * (1.0 - pucker * 0.85) + 0.38 * afterSmile,
                mouthEee: 1.4 * afterSmile, mouthWoo: 10.6 * pucker, kissPucker: 0.62 * pucker
            )
        case .airKiss:
            let pucker = bell(u, 0.04, 0.34, 0.58), send = bell(u, 0.28, 0.44, 0.60)
            let w = bell(u, 0.06, 0.34, 0.56), afterSmile = bell(u, 0.48, 0.74, 0.98), hd = bell(u, 0.00, 0.40, 0.96)
            return LivePortraitControl(
                yawDeg: (4.2 * hd - 1.5 * send) * poseK,
                pitchDeg: (-2.5 * pucker - 1.4 * send + 0.6 * afterSmile) * poseK,
                rollDeg: (4.0 * hd - 1.2 * afterSmile) * poseK,
                pupilX: -1.4 * hd, blink: -0.8 * w + 1.8 * afterSmile, wink: 16.5 * w,
                eyebrow: 2.2 * (pucker + afterSmile * 0.8),
                smile: 0.16 * (1.0 - pucker * 0.75) + 0.44 * afterSmile,
                mouthEee: 2.2 * afterSmile, mouthWoo: 10.2 * pucker + 1.8 * send, kissPucker: 0.58 * pucker + 0.12 * send
            )
        case .curious:
            let gaze = pulse(0.00, 0.18, 0.70, 0.95)
            let wave = bell(u, 0.18, 0.46, 0.78)
            let t = pulse(0.04, 0.22, 0.68, 0.96) + 0.15 * wave
            return LivePortraitControl(yawDeg: (5.4 * t + 1.2 * wave) * poseK, pitchDeg: -2.0 * t - 0.6 * wave,
                rollDeg: (-9.2 * t - 1.2 * wave) * poseK,
                pupilX: -2.6 * gaze - 0.4 * wave, pupilY: 0.5 * gaze,
                eyebrow: 4.2 * t, browAsym: 1.4 * t + 0.2 * wave,
                smile: 0.16 + 0.14 * t, mouthAaa: 3.4 * t)
        case .dreamy:
            let gaze = pulse(0.00, 0.20, 0.68, 0.94)
            let drift = bell(u, 0.20, 0.50, 0.82)
            let t = pulse(0.04, 0.24, 0.66, 0.96)
            return LivePortraitControl(yawDeg: -4.5 * poseK * t - 1.0 * drift, pitchDeg: -5.0 * poseK * t - 0.8 * drift,
                rollDeg: 4.2 * poseK * t + 1.0 * drift,
                pupilX: 2.2 * gaze, pupilY: 1.6 * gaze + 0.3 * drift, blink: 1.2 * t + 0.3 * drift,
                eyebrow: 2.4 * t, smile: 0.16 + 0.36 * t + 0.08 * drift)
        case .surprised:
            let t = pulse(0.00, 0.16, 0.66, 0.94)
            let gasp = bell(u, 0.12, 0.36, 0.72)
            return LivePortraitControl(pitchDeg: -3.5 * t, blink: -4.2 * t, eyebrow: 13.0 * t,
                smile: 0.16 - 0.08 * t,
                mouthAaa: ((isTiltedPose ? 21.0 : 27.0) * t + 3.0 * gasp), mouthWoo: 8.5 * t)
        case .flustered:
            let look = pulse(0, 0.14, 0.54, 0.78)
            let dip = pulse(0.04, 0.26, 0.58, 0.88)
            let smile = pulse(0.16, 0.48, 0.64, 1)
            return LivePortraitControl(yawDeg: -2.5 * poseK * dip, pitchDeg: 5.0 * dip, rollDeg: -2.4 * dip,
                pupilX: -3.2 * look, pupilY: -3.6 * look,
                blink: 13.9 * bell(u, 0.084, 0.13, 0.205) + 0.9 * smile, eyebrow: 2.4 * smile,
                smile: 0.16 + 0.52 * smile, mouthEee: 1.6 * smile, lowerLipTuck: 0.5 * smile)
        case .skeptical:
            // Keep browAsym moderate (<=1.5) so LivePortrait expD[1].y never rolls pupils upward.
            let look = pulse(0, 0.11, 0.28, 0.52)
            let brow = pulse(0.06, 0.22, 0.44, 0.86)
            let doubt = pulse(0.10, 0.36, 0.58, 1)
            let narrow = bell(u, 0.18, 0.48, 0.88)
            return LivePortraitControl(pitchDeg: 3.4 * doubt, rollDeg: 6.2 * doubt,
                pupilX: 5.2 * look, pupilY: -0.6 * doubt, blink: 3.2 * narrow,
                eyebrow: -5.5 * doubt, browAsym: 1.4 * brow,
                smile: 0.16 - 0.44 * doubt, mouthAaa: -3.2 * narrow, mouthWoo: 2.6 * doubt)
        case .stifledLaugh:
            // Keep lips firmly pressed together while cheeks & smile corners push up.
            let press = pulse(0.02, 0.16, 0.56, 0.84)
            let first = bell(u, 0.10, 0.26, 0.44)
            let second = bell(u, 0.38, 0.52, 0.72)
            let breath = first + 0.80 * second
            let smile = pulse(0.12, 0.40, 0.64, 0.98)
            return LivePortraitControl(pitchDeg: 2.8 * breath - 0.5 * smile,
                rollDeg: 1.8 * smile, blink: 0.8 * smile + 1.5 * breath, eyebrow: 2.0 * smile,
                smile: 0.16 + 0.46 * smile + 0.36 * breath,
                mouthAaa: -5.2 * press - 2.0 * smile, mouthWoo: 2.4 * press, lowerLipTuck: 0.72 * press)
        case .sly:
            // The sideways glance resolves before the half-smile.
            let look = pulse(0, 0.12, 0.34, 0.60)
            let brow = bell(u, 0.04, 0.26, 0.68)
            let smile = pulse(0.14, 0.44, 0.56, 1)
            let squint = bell(u, 0.20, 0.48, 0.88)
            return LivePortraitControl(pitchDeg: 2.4 * smile, rollDeg: -2.8 * smile,
                pupilX: -5.6 * look, pupilY: 0.6 * smile, blink: 1.5 * squint,
                winkR: 1.5 * squint, eyebrow: 4.8 * brow, browAsym: -1.85 * brow,
                smile: 0.16 + 0.44 * smile, mouthAaa: -2.8 * smile, mouthEee: 1.2 * smile)
        case .pout:
            let wave = bell(u, 0.20, 0.48, 0.78)
            let brow = pulse(0, 0.22, 0.36, 0.84) + 0.14 * wave
            let lips = pulse(0.05, 0.32, 0.54, 1) + 0.12 * wave
            return LivePortraitControl(pitchDeg: 1.8 * lips, pupilY: 1.0 * brow, eyebrow: -2.4 * brow,
                smile: 0.16 - 0.24 * lips, mouthAaa: -1.8 * lips, mouthWoo: 5.8 * lips, kissPucker: 0.24 * lips)
        case .eyeRoll:
            // Keep upper lid steady (+1.2) so pupils visibly roll up beneath it in a wide arc.
            let up = pulse(0.04, 0.24, 0.62, 0.88)
            let sweep = sstep(0.06, 0.88, u)
            let arcX = -cos(sweep * .pi) * up
            let hd = pulse(0.02, 0.22, 0.66, 0.96)
            let smirk = pulse(0.24, 0.48, 0.74, 0.98)
            return LivePortraitControl(pitchDeg: -2.8 * hd, rollDeg: 3.6 * hd,
                pupilX: 4.8 * arcX, pupilY: 11.2 * up, blink: 0.6 * up,
                eyebrow: 2.2 * up, smile: 0.16 + 0.26 * smirk, mouthEee: 1.8 * smirk)
        case .thinking:
            // Gaze drifts up-right before the head tilts and lips press; subtle mid-hold shift keeps it alive.
            let wave = bell(u, 0.20, 0.48, 0.78)
            let gaze = pulse(0.00, 0.16, 0.62, 0.86) + 0.12 * wave
            let tilt = pulse(0.10, 0.30, 0.70, 0.98) + 0.12 * wave
            let press = pulse(0.14, 0.34, 0.66, 0.92) + 0.14 * wave
            return LivePortraitControl(yawDeg: -4.8 * tilt - 0.8 * wave, pitchDeg: -2.6 * tilt - 0.6 * wave,
                rollDeg: 5.8 * tilt + 0.8 * wave,
                pupilX: 4.2 * gaze, pupilY: 2.6 * gaze, eyebrow: 2.2 * gaze, browAsym: 1.1 * tilt,
                smile: 0.16 - 0.12 * press, mouthAaa: -3.4 * press, mouthWoo: 2.6 * press)
        case .laugh:
            // Warm lead-in smile, two buoyant bursts with head tilt, then a lingering grin.
            let lead = pulse(0.00, 0.14, 0.80, 1.00)
            let b1 = bell(u, 0.10, 0.28, 0.50), b2 = bell(u, 0.38, 0.58, 0.84)
            let burst = min(1.0, b1 + 0.92 * b2)
            let nod = bell(u, 0.20, 0.52, 0.88)
            return LivePortraitControl(pitchDeg: -2.8 * burst + 1.4 * nod, rollDeg: -2.6 * burst,
                blink: 2.4 * burst + 0.6 * lead, eyebrow: 3.4 * burst,
                smile: 0.16 + 0.32 * lead + 0.52 * burst, mouthAaa: 12.2 * burst, mouthEee: 4.8 * burst + 1.6 * lead)
        case .sleepy:
            // Gaze drops, heavy lids droop and pause, soft exhale parts the lips, then a slow wake blink.
            let gaze = pulse(0.02, 0.24, 0.68, 0.94)
            let droop = pulse(0.06, 0.38, 0.64, 0.92)
            let head = pulse(0.12, 0.44, 0.72, 0.98)
            let sigh = bell(u, 0.28, 0.54, 0.82)
            let wakeBlink = bell(u, 0.76, 0.85, 0.95)
            return LivePortraitControl(pitchDeg: 5.8 * head, rollDeg: -4.8 * head,
                pupilY: -2.8 * gaze, blink: min(17.5, 14.5 * droop + 6.0 * wakeBlink), eyebrow: -1.8 * droop,
                mouthAaa: 4.5 * sigh, mouthWoo: 3.2 * sigh)
        case .stern:
            // Quick decisive focus, subtle mid-hold brow/squint press so it never freezes, clean release.
            let focus = pulse(0.00, 0.14, 0.74, 0.96)
            let firm = pulse(0.04, 0.18, 0.70, 0.92)
            let press = bell(u, 0.22, 0.46, 0.72)
            return LivePortraitControl(pitchDeg: 4.8 * focus + 0.8 * press, rollDeg: -1.4 * focus - 0.6 * press,
                pupilY: 2.2 * focus, blink: 2.8 * firm + 0.8 * press, eyebrow: -11.2 * firm - 1.5 * press,
                smile: 0.16 - 0.56 * firm, mouthAaa: -1.6 * firm, mouthEee: 3.6 * firm)
        case .angry:
            // Snappy brow knit, rising mid-glare tension so the hold stays alive, smooth release.
            let knit = pulse(0.00, 0.14, 0.72, 0.94)
            let scowl = pulse(0.04, 0.20, 0.68, 0.90)
            let glare = bell(u, 0.20, 0.48, 0.76)
            return LivePortraitControl(pitchDeg: 5.8 * knit + 1.2 * glare, rollDeg: 1.6 * scowl + 0.8 * glare,
                pupilY: 2.8 * knit, blink: 3.2 * knit + 0.8 * glare, eyebrow: -14.8 * knit - 1.8 * glare,
                smile: 0.16 - 0.74 * scowl, mouthAaa: 6.5 * scowl + 1.5 * glare, mouthEee: 5.5 * scowl)
        case .smirk:
            let look = pulse(0.00, 0.18, 0.68, 0.94)
            let wave = bell(u, 0.18, 0.46, 0.78)
            let t = pulse(0.06, 0.24, 0.66, 0.96) + 0.14 * wave
            return LivePortraitControl(yawDeg: -4.2 * poseK * t, pitchDeg: 1.6 * t, rollDeg: 4.6 * poseK * t,
                pupilX: 3.4 * look, pupilY: -0.4 * look, blink: 0, winkR: 0.8 * t,
                eyebrow: 2.2 * t, browAsym: 1.3 * t, smile: 0.16 + 0.42 * t, mouthAaa: -1.8 * t, lowerLipTuck: 0.18 * t)
        case .annoyed:
            let knit = pulse(0.02, 0.18, 0.70, 0.94)
            let close = bell(u, 0.14, 0.40, 0.74)
            let sigh = bell(u, 0.26, 0.50, 0.80)
            return LivePortraitControl(pitchDeg: 3.4 * knit + 1.6 * sigh, rollDeg: -3.2 * poseK * close,
                pupilY: 1.6 * knit * (1 - close), blink: min(17.5, 14.5 * close + 2.5 * knit), eyebrow: -9.5 * knit,
                smile: 0.16 - 0.45 * knit, mouthAaa: 3.5 * sigh, mouthWoo: 2.5 * sigh)
        case .plead:
            let wave = bell(u, 0.20, 0.48, 0.78)
            let t = pulse(0.04, 0.22, 0.68, 0.96) + 0.14 * wave
            return LivePortraitControl(pitchDeg: 6.5 * poseK * t, rollDeg: 6.4 * poseK * t,
                pupilY: 6.2 * t, blink: -3.6 * t, eyebrow: 8.8 * t,
                smile: 0.16 + 0.04 * t, mouthAaa: 2.2 * t, mouthWoo: 2.4 * t, lowerLipTuck: 0.6 * t)
        case .awe:
            let wave = bell(u, 0.20, 0.48, 0.78)
            let t = pulse(0.02, 0.20, 0.68, 0.96) + 0.14 * wave
            return LivePortraitControl(pitchDeg: -5.2 * t, rollDeg: -2.8 * poseK * t,
                pupilY: 1.8 * t, blink: -4.8 * t, eyebrow: 11.8 * t,
                smile: 0.16 + 0.28 * t, mouthAaa: 18.5 * t, mouthWoo: 7.5 * t)
        case .bored:
            let look = pulse(0.04, 0.22, 0.68, 0.94)
            let droop = pulse(0.06, 0.26, 0.68, 0.96)
            let yawn = bell(u, 0.20, 0.48, 0.80)
            let pitch: Float = (2.0 * droop - 3.5 * yawn) * poseK
            return LivePortraitControl(yawDeg: 5.0 * poseK * droop, pitchDeg: pitch, rollDeg: -5.2 * poseK * droop,
                pupilX: -3.8 * look, pupilY: -1.4 * look, blink: min(17.0, 4.0 * droop + 12.5 * yawn), eyebrow: -1.4 * droop,
                smile: 0.16 - 0.18 * droop, mouthAaa: 20.5 * yawn, mouthWoo: 9.0 * yawn)
        case .nod:
            // Clean bell-shaped reassuring nod (no long flat hold at the bottom).
            let down = bell(u, 0.08, 0.38, 0.74)
            let warm = pulse(0.04, 0.22, 0.72, 0.96)
            return LivePortraitControl(pitchDeg: 14.5 * poseK * down, rollDeg: 2.0 * poseK * warm,
                pupilY: 2.0 * down, blink: 0.4 * down, eyebrow: 2.6 * warm,
                smile: 0.16 + 0.42 * warm)
        case .shakeHead:
            // Balanced left -> right -> center shake compensating slight right base yaw.
            let left = bell(u, 0.04, 0.26, 0.52)
            let right = bell(u, 0.42, 0.68, 0.94)
            let hold = pulse(0.04, 0.20, 0.76, 0.96)
            let yaw: Float = (-11.0 * left + 16.5 * right) * poseK
            let px: Float = 3.0 * left - 4.2 * right
            return LivePortraitControl(yawDeg: yaw, pitchDeg: 1.2 * hold, rollDeg: -2.2 * poseK * hold,
                pupilX: px, eyebrow: -2.2 * hold,
                smile: 0.16 - 0.18 * hold, mouthEee: 1.4 * hold)
        case .sigh:
            // Distinct from sleepy: clear upward inhale first, then soft audible mouth exhale downward.
            let inhale = bell(u, 0.04, 0.24, 0.46)
            let exhale = bell(u, 0.36, 0.62, 0.94)
            let pitch: Float = (-5.2 * inhale + 6.5 * exhale) * poseK
            return LivePortraitControl(pitchDeg: pitch, rollDeg: 2.6 * poseK * exhale,
                pupilY: 0.8 * inhale - 1.8 * exhale, blink: min(17.0, 0.6 * inhale + 15.5 * exhale),
                eyebrow: 5.0 * inhale - 2.8 * exhale,
                smile: 0.16 - 0.18 * exhale, mouthAaa: 10.5 * exhale, mouthWoo: 7.2 * exhale)
        case .sad:
            let wave = bell(u, 0.22, 0.50, 0.78)
            let t = pulse(0.06, 0.26, 0.70, 0.96) + 0.12 * wave
            return LivePortraitControl(yawDeg: 2.6 * poseK * t, pitchDeg: 5.2 * poseK * t, rollDeg: 6.2 * poseK * t,
                pupilX: -1.6 * t, pupilY: 1.8 * t, blink: 0.6 * t, eyebrow: 7.4 * t, browAsym: 0.4 * t,
                smile: 0.16 - 0.52 * t, mouthWoo: 2.6 * t)
        case .sneeze:
            // Overlapping build -> burst with continuous lid tension so eyes never reopen mid-sneeze.
            let build = bell(u, 0.04, 0.32, 0.52)
            let burst = bell(u, 0.35, 0.49, 0.70)
            let after = bell(u, 0.66, 0.82, 0.96)
            let lidHold = pulse(0.10, 0.26, 0.56, 0.76)
            let pitch: Float = (-9.2 * build + 15.5 * burst) * poseK
            let roll: Float = (2.6 * build - 6.5 * burst + 1.8 * after) * poseK
            let blink: Float = min(17.8, 11.0 * build + 16.5 * burst + 5.0 * lidHold + 1.2 * after)
            let brow: Float = 8.2 * build - 12.5 * burst + 1.8 * after
            let smile: Float = 0.16 - 0.38 * burst + 0.42 * after
            let aaa: Float = 16.5 * build + 12.5 * burst
            return LivePortraitControl(pitchDeg: pitch, rollDeg: roll,
                pupilY: -2.0 * build, blink: blink, eyebrow: brow,
                smile: smile, mouthAaa: aaa, mouthEee: 7.0 * burst, mouthWoo: 6.0 * build)
        case .sultry:
            // Slow velvety eyelash blink -> clear focused eyes with full catchlights + lifted chin &
            // sideways tilt + soft pout melting into a warm mysterious half-smile.
            let slowBlink = bell(u, 0.04, 0.14, 0.26)
            let head = pulse(0.03, 0.26, 0.76, 0.98)
            let drift = bell(u, 0.26, 0.54, 0.84)
            let poutPhase = bell(u, 0.08, 0.34, 0.66)
            let warmSmile = pulse(0.44, 0.66, 0.82, 0.98)
            return LivePortraitControl(
                yawDeg: (5.6 * head + 0.8 * drift) * poseK,
                pitchDeg: (-3.2 * head - 0.6 * drift) * poseK,
                rollDeg: (-8.6 * head - 0.9 * drift) * poseK,
                pupilX: -0.9 * head, pupilY: 0.6 * head,
                blink: 14.2 * slowBlink + 1.1 * head,
                eyebrow: 1.6 * head + 0.6 * warmSmile, browAsym: -0.75 * head,
                smile: 0.16 - 0.06 * poutPhase + 0.34 * warmSmile,
                mouthAaa: 2.0 * poutPhase, mouthEee: 1.2 * warmSmile,
                mouthWoo: 4.8 * poutPhase, kissPucker: 0.26 * poutPhase
            )
        case .headTilt:
            // Single clean expressive attentive head tilt + subtle understanding micro-nod in mid-hold
            // with bright open eyes and a warm listening smile (no pendulum swing).
            let gaze = pulse(0.00, 0.16, 0.76, 0.96)
            let t = pulse(0.03, 0.24, 0.74, 0.98)
            let nod = bell(u, 0.34, 0.50, 0.68)
            return LivePortraitControl(
                yawDeg: (-5.8 * t - 0.8 * nod) * poseK,
                pitchDeg: (1.6 * t + 3.6 * nod) * poseK,
                rollDeg: (13.2 * t + 1.2 * nod) * poseK,
                pupilX: 1.8 * gaze, pupilY: 0.8 * gaze,
                blink: -0.9 * t + 0.5 * nod,
                eyebrow: 4.4 * t + 0.8 * nod, browAsym: 1.15 * t,
                smile: 0.16 + 0.34 * t + 0.08 * nod,
                mouthAaa: -1.0 * t, mouthEee: 1.4 * t
            )
        case .tease:
            // Organic unified playful teasing smile: quick sideways glance resolves straight back
            // to the viewer with a slightly lifted chin, knowing smirk, and two suppressed-chuckle beats.
            let glanceSide = bell(u, 0.02, 0.15, 0.34)
            let lockOn = pulse(0.22, 0.40, 0.80, 0.96)
            let pose = pulse(0.04, 0.26, 0.74, 0.98)
            let beat1 = bell(u, 0.26, 0.40, 0.56)
            let beat2 = bell(u, 0.48, 0.62, 0.78)
            let bounce = beat1 + 0.75 * beat2
            let smirk = pulse(0.10, 0.32, 0.76, 0.98)
            return LivePortraitControl(
                yawDeg: (-5.5 * pose - 0.8 * bounce) * poseK,
                pitchDeg: (-2.4 * pose + 1.8 * bounce) * poseK,
                rollDeg: (5.8 * pose + 1.2 * bounce) * poseK,
                pupilX: -2.6 * glanceSide + 1.4 * lockOn, pupilY: -0.6 * pose,
                blink: 0.3 * smirk + 0.6 * bounce,
                eyebrow: 2.2 * pose + 0.8 * bounce, browAsym: -0.55 * pose,
                smile: 0.16 + 0.46 * smirk + 0.12 * bounce,
                mouthAaa: -2.2 * smirk, mouthEee: 2.2 * smirk
            )
        default: preconditionFailure("Missing frontal cycle")
        }
    }
}

extension LivePortraitFaceFit {
    // The mouth corners follow the same optical flow as the face. Compare
    // proportions in eye spans to avoid counting zoom or roll as compression.
    static func contourScale(rest: LivePortraitEyePoseBox, pose: LivePortraitEyePoseBox,
                             neutralMouth: SIMD4<Float>, mouth: SIMD4<Float>) -> Pair {
        func proportions(_ eyes: LivePortraitEyePoseBox, _ lips: SIMD4<Float>) -> Pair? {
            let axis = eyes.rightCenter - eyes.leftCenter
            let span = simd_length(axis)
            guard span > 0.03 else { return nil }
            let center = (eyes.leftCenter + eyes.rightCenter) * 0.5
            let depth = simd_dot(lips.lowHalf - center, Pair(-axis.y, axis.x) / span)
            let value = Pair(simd_length(lips.highHalf), depth) / span
            guard value.min() > 0.2, value.max() < 2 else { return nil }
            return value
        }
        guard let base = proportions(rest, neutralMouth),
              let current = proportions(pose, mouth) else { return .zero }
        let ratio = current / base
        // Fade out cheek expansion when the mouth is already wide, and
        // chin shortening when the projected lower face is already short.
        let t = simd_clamp(Pair((1.02 - ratio.x) / 0.12, (ratio.y - 0.85) / 0.15),
                           .zero, Pair(repeating: 1))
        return t * t * (3 - 2 * t)
    }
}
