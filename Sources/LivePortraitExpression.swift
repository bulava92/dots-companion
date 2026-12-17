import Foundation
import simd

/// Play adjacent portrait samples in frontal view. An interrupted expression
/// returns to rest before the next one starts.
struct LivePortraitExpression {
    private(set) var face = SIMD4<Float>.zero // smile, brow, left and right lids
    private(set) var detail = SIMD4<Float>.zero // asymmetry, brow bias, pout, jaw
    private(set) var cheekLift: Float = 0
    private(set) var lipPress: Float = 0
    private(set) var glance = SIMD2<Float>.zero
    private var phase: Float = 0
    private var base: UInt32 = 0
    private var last: Float = 0
    private var isCycle = false
    private(set) var frames = SIMD4<Float>.zero // adjacent slices, fraction, opacity

    mutating func update(_ mood: LivePortraitReaction, elapsed t: Float, duration: Float, peak: Float, dt: Float, preview: Bool = false, extended: Bool = false) {
        func ramp(_ x: Float) -> Float {
            let u = min(1, max(0, x))
            return u * u * (3 - 2 * u)
        }
        func bell(_ a: Float, _ b: Float, _ c: Float) -> Float {
            ramp((t - a) / (b - a)) * ramp((c - t) / (c - b))
        }
        let strength = peak * ramp(t / (preview ? 0.25 : 0.68)) * ramp((duration - t) / (preview ? 0.36 : 0.6))
        var f = SIMD4<Float>.zero, d = SIMD4<Float>.zero
        var cheek: Float = 0, press: Float = 0
        var eyes = SIMD2<Float>.zero
        typealias Layout = LivePortraitLayout
        var target: Float = 0
        var nextBase: UInt32 = 0
        var count = 0
        var cycle = false
        func strip(_ start: UInt32, _ n: Int, _ rise: Float, _ release: Float, _ amount: Float) {
            nextBase = start
            count = n
            // The strip itself already contains smoothstep easing.
            let apex = min(duration * 0.56, rise + 0.22 * max(0, duration - rise - release))
            let progress: Float
            if t < apex {
                progress = max(0, t / apex)
            } else {
                let decay = (duration - t) / max(0.01, duration - apex)
                progress = max(0, decay * (1.36 - 0.36 * decay))
            }
            target = Float(n) * amount * peak * progress
        }
        func play(_ start: UInt32, _ n: Int, _ length: Float) {
            nextBase = start
            count = n
            cycle = true
            target = Float(n + 1) * min(1, max(0, t / length))
        }
        if extended, let index = Layout.cycles.firstIndex(of: mood) {
            play(UInt32(Layout.speechSlices + index * Layout.reactionSteps), Layout.reactionSteps, duration)
        } else {
            switch mood {
            case .none: break
            case .smile: strip(Layout.smileBase, 15, 0.48, 0.71, 0.90)
            case .coySmile: strip(Layout.coyBase, 15, 0.55, 0.72, 0.78)
            case .shySmile: strip(Layout.shyBase, 15, 0.61, 0.74, 0.82)
            case .curious: strip(Layout.curiousBase, 14, 0.38, 0.74, 0.87)
            case .dreamy: strip(Layout.dreamyBase, 14, 0.69, 0.79, 0.80)
            case .surprised: strip(Layout.surpBase, 11, 0.28, 0.72, 0.89)
            case .wink: play(Layout.winkBase, 20, 0.92)
            case .winkRight: play(Layout.winkRBase, 20, 0.92)
            case .kiss: play(Layout.kissBase, 24, 25.0 / 18)
            case .airKiss: play(Layout.airKissBase, 28, 29.0 / 17)
            case .talk:
                nextBase = Layout.lipOpenBase
                count = 10
                target = 4.1 * bell(0, 0.16, 0.31) + 5.8 * bell(0.23, 0.43, 0.69)
                target += 3.7 * bell(0.72, 0.86, 1.01) + 4.9 * bell(0.94, 1.10, 1.36)
            // Older portraits have no dedicated frames for these five expressions.
            case .sly:
                // A brief sideways glance leads the brow. The cheek follows the smile.
                let rise: Float = preview ? 0.25 : 0.52
                let arch = peak * bell(0, 0.64 * rise, duration * 0.84)
                let smirk = strength * (1 - 0.18 * ramp((t - rise) / (duration * 0.48)))
                cheek = smirk * ramp(t / (rise + 0.09))
                eyes.x = -0.021 * peak * bell(0, 0.46 * rise, duration * 0.48)
                f = SIMD4(0.51 * smirk, 0.31 * arch, 0, 0)
                d = SIMD4(0.68 * smirk, -0.76 * arch, 0, -0.32 * cheek)
            case .pout:
                // Gather the lips first, then relax the inner brows before the mouth.
                let gather = strength * (1 - 0.17 * ramp((t - 0.38) / (duration * 0.42)))
                let worry = peak * bell(0, preview ? 0.31 : 0.72, duration * 0.94)
                eyes.y = -0.012 * worry
                f = SIMD4(-gather, 0.16 * worry, 0, 0)
                d.z = gather
            case .flustered:
                // Break eye contact before the smile. Open the lids before looking back.
                let down = peak * bell(0, 0.18, duration * 0.82)
                let close = peak * bell(0.11, 0.29, 0.58)
                let smile = strength * ramp((t - 0.10) / 0.32)
                eyes = SIMD2(-0.018, 0.024) * down
                f = SIMD4(0.82 * smile, -0.22 * down, close, close)
                d.x = -0.22 * smile
            case .skeptical:
                // One brow stays up as the eyes return from a brief side glance.
                let arch = peak * bell(0, 0.24, duration)
                let doubt = strength * (1 - 0.28 * ramp((t - 0.41) / 0.54))
                eyes = SIMD2(0.022 * bell(0, 0.15, duration * 0.63), -0.009 * arch)
                f = SIMD4(-0.21 * doubt, 0.28 * arch, 0, 0)
                d = SIMD4(-0.26 * doubt, 1.13 * arch, 0, -0.38 * doubt)
                press = 0.74 * doubt
            case .stifledLaugh:
                // A tight seal gives way to two unequal cheek lifts, then a smile.
                let first = peak * bell(0.11, 0.35, 0.61)
                let second = peak * bell(0.49, 0.70, 0.95)
                let grin = strength * ramp((t - 0.30) / 0.48)
                press = peak * bell(0, 0.21, 0.79)
                f = SIMD4(0.44 * first + 0.28 * second + 0.98 * grin, 0.22 * grin, 0, 0)
                d.x = 0.31 * first - 0.13 * second
                d.w = -0.77 * first - 0.51 * second - 0.38 * grin
                eyes.y = 0.010 * first
            }
        }
        // Return through adjacent samples on interruption. Never dissolve
        // across different face positions or read past a one-way strip.
        if nextBase != base && frames.w > 0 {
            if isCycle && phase > (last + 1) / 2 {
                phase = min(last + 1, phase + dt * 155)
            } else {
                phase = max(0, phase - dt * 155)
            }
        } else {
            base = nextBase
            last = Float(count)
            isCycle = cycle
            phase = target
        }
        let i = UInt32(phase)
        func slice(_ k: UInt32) -> Float {
            Float(k == 0 || k > UInt32(last) ? Layout.neutralSlice : base + k - 1)
        }
        let edge = isCycle ? min(phase, last + 1 - phase) : phase
        frames = SIMD4(slice(i), slice(i + 1), phase - Float(i), ramp(edge))
        let blend = 1 - exp(-dt * 24)
        face += (f - face) * blend
        detail += (d - detail) * blend
        lipPress += (press - lipPress) * blend
        cheekLift += (cheek - cheekLift) * blend
        glance += (eyes - glance) * blend
        if simd_length_squared(face) + simd_length_squared(detail) + cheekLift * cheekLift + lipPress * lipPress + simd_length_squared(glance) < 0.0000001 {
            lipPress = 0
            cheekLift = 0
            glance = .zero
            face = .zero
            detail = .zero
        }
    }
}

/// Transport the mouth centre and corners through the same adjacent-pose
/// fields as the renderer while the upload buffer is still available.
struct LivePortraitMouthGrid {
    private let lines: [SIMD4<Float>]

    init(_ line: SIMD4<Float>, flows: UnsafeRawPointer, size: Int) {
        typealias Layout = LivePortraitLayout
        let cols = Layout.gridCols
        let bytes = flows.assumingMemoryBound(to: Int8.self)
        func advance(_ p: SIMD2<Float>, _ slice: Int) -> SIMD2<Float> {
            let q = simd_clamp(p * Float(size) - 0.5, .zero, SIMD2(repeating: Float(size - 1) - 0.001))
            let x = Int(q.x), y = Int(q.y)
            func at(_ i: Int, _ j: Int) -> SIMD2<Float> {
                let k = ((slice * size + j) * size + i) * 2
                return SIMD2(Float(bytes[k]), Float(bytes[k + 1]))
            }
            let a = q.x - Float(x), b = q.y - Float(y)
            let top = at(x,y) * (1-a) + at(x+1,y) * a
            let bottom = at(x,y+1) * (1-a) + at(x+1,y+1) * a
            return p + (top * (1-b) + bottom * b) * (24 / (512 * 127))
        }
        let center = SIMD2(line.x, line.y), half = SIMD2(line.z, line.w) * 0.5
        lines = (0..<Layout.gridCount).map { index in
            let r = index / cols, c = index % cols
            func moved(_ start: SIMD2<Float>) -> SIMD2<Float> {
                var p = start, y = Layout.centerRow, x = Layout.centerCol
                while y != r {
                    let next = y + (r > y ? 1 : -1)
                    p = advance(p, Layout.vFlowBase + (min(y,next) * cols + x) * 2 + (r < y ? 1 : 0))
                    y = next
                }
                while x != c {
                    let next = x + (c > x ? 1 : -1)
                    p = advance(p, (r * (cols - 1) + min(x,next)) * 2 + (c < x ? 1 : 0))
                    x = next
                }
                return p
            }
            let p = moved(center), axis = moved(center + half) - moved(center - half)
            return SIMD4(p.x, p.y, axis.x, axis.y)
        }
    }

    func sample(_ indices: SIMD4<UInt32>, _ t: SIMD2<Float>) -> SIMD4<Float> {
        let top = lines[Int(indices.x)] * (1-t.x) + lines[Int(indices.y)] * t.x
        let bottom = lines[Int(indices.z)] * (1-t.x) + lines[Int(indices.w)] * t.x
        return top * (1-t.y) + bottom * t.y
    }
}
