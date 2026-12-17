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
    static func reaction(_ mood: LivePortraitReaction, at u: Float) -> Self {
        func pulse(_ start: Float, _ rise: Float, _ hold: Float, _ end: Float) -> Float {
            sstep(start, rise, u) * (1 - sstep(hold, end, u))
        }
        switch mood {
        case .flustered:
            let look = pulse(0, 0.13, 0.34, 0.64)
            let dip = pulse(0.04, 0.32, 0.40, 0.83)
            let smile = pulse(0.12, 0.49, 0.57, 1)
            return LivePortraitControl(pitchDeg: 3.3 * dip, rollDeg: -1.2 * dip,
                pupilX: -2.1 * look, pupilY: -2.4 * look,
                blink: 13.9 * bell(u, 0.084, 0.13, 0.205) + 1.3 * smile,
                smile: 0.16 + 0.43 * smile, mouthEee: 1.3 * smile)
        case .skeptical:
            // Look aside, then hold one brow up as eye contact returns.
            let look = pulse(0, 0.11, 0.25, 0.46)
            let brow = pulse(0.06, 0.25, 0.38, 0.82)
            let doubt = pulse(0.12, 0.42, 0.54, 1)
            let narrow = bell(u, 0.22, 0.49, 0.88)
            return LivePortraitControl(pitchDeg: 2.3 * doubt, rollDeg: 2.8 * doubt,
                pupilX: 4.1 * look, pupilY: 0.85 * doubt, blink: 3.4 * narrow,
                eyebrow: -2.2 * doubt, browAsym: 1.85 * brow,
                smile: 0.16 - 0.29 * doubt, mouthAaa: -2.8 * narrow, mouthWoo: 1.5 * doubt)
        case .stifledLaugh:
            // Keep the lips together through the first breath. A shorter
            // second exhale parts them just before the smile settles.
            let press = pulse(0, 0.13, 0.29, 0.48)
            let first = bell(u, 0.09, 0.25, 0.40)
            let second = bell(u, 0.36, 0.49, 0.68)
            let breath = first + 0.72 * second
            let smile = pulse(0.16, 0.47, 0.53, 1)
            return LivePortraitControl(pitchDeg: 1.9 * breath - 0.65 * smile,
                rollDeg: 0.85 * smile, blink: 1.7 * smile + 3.2 * breath,
                smile: 0.16 + 0.46 * smile + 0.19 * breath,
                mouthAaa: 5.4 * second - 4.2 * press, mouthEee: 1.9 * smile, mouthWoo: 1.9 * press)
        case .sly:
            // The sideways glance resolves before the half-smile.
            let look = pulse(0, 0.12, 0.31, 0.54)
            let brow = bell(u, 0.04, 0.25, 0.64)
            let smile = pulse(0.16, 0.48, 0.53, 1)
            let squint = bell(u, 0.24, 0.48, 0.88)
            return LivePortraitControl(pitchDeg: 2.2 * smile, rollDeg: -2.2 * smile,
                pupilX: -4.6 * look, pupilY: 1.1 * smile, blink: 3.6 * squint,
                winkR: 2.7 * squint, eyebrow: 4.6 * brow, browAsym: -1.42 * brow,
                smile: 0.16 + 0.39 * smile, mouthAaa: -2.6 * smile, mouthEee: 0.8 * smile)
        case .pout:
            let brow = pulse(0, 0.23, 0.33, 0.83)
            let lips = pulse(0.05, 0.34, 0.52, 1)
            return LivePortraitControl(pitchDeg: 1.6 * lips, pupilY: 0.9 * brow, eyebrow: -2.1 * brow,
                smile: 0.16 - 0.22 * lips, mouthAaa: -1.8 * lips, mouthWoo: 5.5 * lips, kissPucker: 0.23 * lips)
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
