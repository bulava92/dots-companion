import Foundation
import simd

/// Expressions are independent of the camera. Cross-fade even when another
/// gesture interrupts this one or the pointer cancels an idle gesture.
struct LivePortraitExpression {
    private(set) var face = SIMD4<Float>.zero // smile, brow, left and right lids
    private(set) var detail = SIMD4<Float>.zero // asymmetry, brow bias, reserved, jaw
    private var kissPhase: Float = 0
    private var airKiss = false
    private(set) var kiss = SIMD4<Float>.zero // adjacent slices, fraction, opacity

    mutating func update(_ mood: LivePortraitReaction, elapsed t: Float, duration: Float, peak: Float, dt: Float) {
        func ramp(_ x: Float) -> Float {
            let u = min(1, max(0, x))
            return u * u * (3 - 2 * u)
        }
        func bell(_ a: Float, _ b: Float, _ c: Float) -> Float {
            ramp((t - a) / (b - a)) * ramp((c - t) / (c - b))
        }
        let strength = peak * ramp(t / 0.68) * ramp((duration - t) / 0.6)
        var f = SIMD4<Float>.zero, d = SIMD4<Float>.zero
        switch mood {
        case .none: break
        case .smile: f = SIMD4(1, 0.26, 0, 0) * strength
        case .coySmile:
            f = SIMD4(0.68, 0.24, 0, 0) * strength
            d = SIMD4(0.48, 0.29, 0, 0) * strength
        case .shySmile:
            f = SIMD4(0.55, -0.16, 0, 0) * strength
            d.x = -0.27 * strength
        case .curious:
            f = SIMD4(0.19, 0.48, 0, 0) * strength
            d.y = -0.64 * strength
        case .dreamy:
            f = SIMD4(0.32, 0.35, 0, 0) * strength
            d.w = -0.9 * strength
        case .surprised:
            let pulse = bell(0, 0.35, duration)
            f.y = 1.28 * pulse
            d.w = 0.58 * pulse
        case .talk:
            let syllable = sin(t * 14.5) * (0.65 + 0.35 * cos(t * 6.3))
            d.w = (0.42 + 0.41 * syllable) * ramp(t / 0.14) * ramp((duration - t) / 0.18)
            f.y = 0.22 * d.w
        case .wink, .winkRight:
            f = SIMD4(0.69, 0.31, 0, 0) * bell(0, 0.47, 1.05)
            f[mood == .wink ? 2 : 3] = min(1, 1.18 * bell(0.05, 0.36, 0.68))
        case .kiss, .airKiss: break
        }
        // Unwind an interrupted gesture through actual poses. Dissolving
        // two faces with different head angles produces a double image.
        let playing = mood == .kiss || mood == .airKiss
        if playing && kiss.w == 0 { airKiss = mood == .airKiss }
        let end: Float = airKiss ? 29 : 25
        if playing && airKiss == (mood == .airKiss) {
            kissPhase = min(end, max(0, t * (airKiss ? 17 : 18)))
        } else if kissPhase < end / 2 {
            kissPhase = max(0, kissPhase - dt * 210)
        } else {
            kissPhase = min(end, kissPhase + dt * 210)
        }
        // bakeCycle stores samples 1 ... n between two neutral endpoints.
        typealias Layout = LivePortraitLayout
        let base = airKiss ? Layout.airKissBase : Layout.kissBase
        let i = UInt32(kissPhase)
        func slice(_ k: UInt32) -> Float {
            Float(k == 0 || k >= UInt32(end) ? Layout.neutralSlice : base + k - 1)
        }
        kiss = SIMD4(slice(i), slice(i + 1), kissPhase - Float(i), ramp(min(kissPhase, end - kissPhase) / 2))
        let blend = 1 - exp(-dt * 24)
        face += (f - face) * blend
        detail += (d - detail) * blend
        if simd_length_squared(face) + simd_length_squared(detail) < 0.0000001 {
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
