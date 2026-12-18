import Foundation
import simd

/// Play adjacent portrait samples in frontal view. An interrupted expression
/// returns to rest before the next one starts.
struct LivePortraitExpression {
    private var phase: Float = 0
    private var base: UInt32 = 0
    private var last: Float = 0
    private var isCycle = false
    private(set) var frames = SIMD4<Float>.zero // adjacent slices, fraction, opacity

    mutating func update(_ mood: LivePortraitReaction, elapsed t: Float, duration: Float, dt: Float) {
        func ramp(_ x: Float) -> Float {
            let u = min(1, max(0, x))
            return u * u * (3 - 2 * u)
        }
        func bell(_ a: Float, _ b: Float, _ c: Float) -> Float {
            ramp((t - a) / (b - a)) * ramp((c - t) / (c - b))
        }
        typealias Layout = LivePortraitLayout
        var target: Float = 0
        var nextBase: UInt32 = 0
        var count = 0
        var cycle = false
        func play(_ start: UInt32, _ n: Int, _ length: Float) {
            nextBase = start
            count = n
            cycle = true
            let len = max(0.01, length)
            let u = min(1, max(0, t / len))
            let total = Float(n + 1)
            if u <= 0 {
                target = 0
            } else if u >= 1 {
                target = total
            } else {
                let attack = min(0.32, len * 0.24)
                let release = min(0.38, len * 0.26)
                let peak = total * 0.5
                if t < attack {
                    target = peak * sin((t / attack) * .pi * 0.5)
                } else if t <= len - release {
                    let holdLen = max(0.01, len - attack - release)
                    let hp = (t - attack) / holdLen
                    let env = ramp(hp / 0.18) * ramp((1 - hp) / 0.18)
                    let breath = 1.5 * sin((t - attack) * 2.8) * env
                    target = peak + breath
                } else {
                    let rp = (t - (len - release)) / release
                    target = peak + (total - peak) * ramp(rp)
                }
            }
        }
        if let index = Layout.cycles.firstIndex(of: mood) {
            play(UInt32(Layout.speechSlices + index * Layout.reactionSteps), Layout.reactionSteps, duration)
        } else if mood == .talk {
            nextBase = Layout.lipOpenBase
            count = 10
            target = 4.1 * bell(0, 0.16, 0.31) + 5.8 * bell(0.23, 0.43, 0.69)
            target += 3.7 * bell(0.72, 0.86, 1.01) + 4.9 * bell(0.94, 1.10, 1.36)
        }
        // Return through adjacent samples on interruption or when the same
        // cycle is restarted mid-way. Never dissolve across face positions.
        let rewindingSame = nextBase == base && isCycle && frames.w > 0 && target < phase - 3.5
        if (nextBase != base && frames.w > 0) || rewindingSame {
            if isCycle && phase > (last + 1) / 2 {
                phase = min(last + 1, phase + dt * 150)
            } else {
                phase = max(0, phase - dt * 150)
            }
        } else {
            base = nextBase
            last = Float(count)
            isCycle = cycle
            phase = target
        }
        let i = UInt32(phase)
        func slice(_ k: UInt32) -> Float {
            if k == 0 || k > UInt32(last) { return Float(Layout.neutralSlice) }
            return Float(isCycle ? UInt32(Layout.speechSlices) + k - 1 : base + k - 1)
        }
        let edge = isCycle ? min(phase, last + 1 - phase) : phase
        frames = SIMD4(slice(i), slice(i + 1), phase - Float(i), ramp(isCycle ? edge / 3.0 : edge))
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
