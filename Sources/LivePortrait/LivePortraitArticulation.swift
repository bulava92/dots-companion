import CoreGraphics
import CoreML
import Vision
import simd

#if arch(arm64)
typealias LPFloat16 = Float16
#else
struct LPFloat16 {
    var bits: UInt16

    @inline(__always) init(_ value: Float) {
        let f = value.bitPattern
        let sign = UInt16((f >> 16) & 0x8000)
        let exp = Int((f >> 23) & 0xFF) - 127
        let mant = f & 0x007FFFFF
        if exp == 128 {
            bits = sign | 0x7C00 | (mant != 0 ? 0x0200 : 0)
        } else if exp > 15 {
            bits = sign | 0x7C00
        } else if exp >= -14 {
            let hExp = UInt16(exp + 15) << 10
            let hMant = UInt16((mant + 0x00001000) >> 13)
            bits = sign | (hExp &+ hMant)
        } else if exp >= -24 {
            let shifted = (mant | 0x00800000) >> UInt32(-14 - exp)
            bits = sign | UInt16((shifted + 0x00001000) >> 13)
        } else {
            bits = sign
        }
    }

    @inline(__always) var floatValue: Float {
        let sign = UInt32(bits & 0x8000) << 16
        let exp = UInt32((bits >> 10) & 0x1F)
        let mant = UInt32(bits & 0x03FF)
        if exp == 0 {
            if mant == 0 { return Float(bitPattern: sign) }
            var m = mant
            var e: Int32 = -14
            while (m & 0x0400) == 0 { m <<= 1; e -= 1 }
            m &= 0x03FF
            return Float(bitPattern: sign | (UInt32(e + 127) << 23) | (m << 13))
        } else if exp == 31 {
            return Float(bitPattern: sign | 0x7F800000 | (mant << 13))
        }
        return Float(bitPattern: sign | ((exp + 112) << 23) | (mant << 13))
    }
}

extension Float {
    @inline(__always) init(_ h: LPFloat16) { self = h.floatValue }
}

extension Double {
    @inline(__always) init(_ h: LPFloat16) { self = Double(h.floatValue) }
}
#endif

/// Motion is relative to the source face. A zero motion delta can still show teeth.
struct LivePortraitArticulation {
    private let jawCorrection: Float

    /// Motion in the portrait rig is relative to the photograph. Ignore the
    /// landmark noise floor on closed lips and bound chin travel on open smiles.
    var restingJawOffset: Float {
        min(0.027, max(0, jawCorrection - 0.006) * 1.6)
    }

    private(set) var neutralEdges = emptyEdges
    // Centre of the closed lip line and the mouth axis in portrait UVs.
    private(set) var lipLine = SIMD4<Float>.zero

    init(source: CGImage) {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: source)
        guard (try? handler.perform([request])) != nil,
              let landmarks = request.results?.first?.landmarks,
              let outer = landmarks.outerLips, let inner = landmarks.innerLips,
              outer.pointCount >= 4, inner.pointCount >= 4 else {
            jawCorrection = 0
            return
        }
        let size = CGSize(width: source.width, height: source.height)
        let contour = outer.pointsInImage(imageSize: size).map { SIMD2<Float>(Float($0.x), Float($0.y)) }
        let gap = inner.pointsInImage(imageSize: size).map { SIMD2<Float>(Float($0.x), Float($0.y)) }
        // Project onto the normal to the mouth, so a tilted head doesn't add a false gap.
        var axis = SIMD2<Float>.zero
        for a in contour {
            for b in contour where simd_length_squared(a - b) > simd_length_squared(axis) { axis = a - b }
        }
        let width = simd_length(axis)
        guard width > 1 else { jawCorrection = 0; return }
        let normal = SIMD2(-axis.y, axis.x) / width
        let heights = gap.map { simd_dot($0, normal) }
        guard let top = heights.max(), let bottom = heights.min() else { jawCorrection = 0; return }
        let aperture = (top - bottom) / width
        let mid = gap.reduce(SIMD2<Float>.zero, +) / Float(gap.count)
        if axis.x < 0 { axis = -axis }
        let uv = SIMD2<Float>(Float(size.width), Float(size.height))
        lipLine = SIMD4(mid.x / uv.x, 1 - mid.y / uv.y, axis.x / uv.x, -axis.y / uv.y)
        jawCorrection = min(0.032, max(0, aperture - 0.012) * 0.25)
    }

    /// The baked smile can still expose teeth even when Vision places the
    /// inner contours together. Measure the loss of lip colour along the
    /// crease relative to the two lips, once on the processed thumbnail.
    func sealCorrection(in image: CGImage) -> Float {
        let axis = SIMD2(lipLine.z, lipLine.w)
        let width = image.width, height = image.height
        guard width == height, width >= 10, simd_length(axis) * Float(width) >= 10,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: livePortraitSRGB,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        defer { withExtendedLifetime(ctx) {} }
        let down = SIMD2(-axis.y, axis.x)
        let centre = SIMD2(lipLine.x, lipLine.y)
        func chroma(_ point: SIMD2<Float>) -> Float {
            let p = simd_clamp(point * Float(width) - 0.5, .zero, SIMD2(repeating: Float(width - 1)))
            let x = min(width - 2, Int(p.x)), y = min(height - 2, Int(p.y))
            let u = p.x - Float(x), v = p.y - Float(y)
            func row(_ j: Int) -> Float {
                let i = (j * width + x) * 4
                let left = Float(pixels[i]) - Float(pixels[i + 1])
                let right = Float(pixels[i + 4]) - Float(pixels[i + 5])
                return left + (right - left) * u
            }
            return row(y) * (1 - v) + row(y + 1) * v
        }
        var dips = [Float]()
        for i in -4...4 {
            let origin = centre + axis * (Float(i) * 0.045)
            let profile = (0...8).map { chroma(origin + down * (Float($0) * 0.03 - 0.11)) }
            let lips = (profile[0...2].max()! + profile[6...8].max()!) * 0.5
            let seam = profile[3...5].min()!
            dips.append((lips - seam) / max(32, lips))
        }
        // Ignore isolated reflections and the natural shadow of a closed mouth.
        return Self.ramp(dips.sorted()[4], 0.22, 0.34)
    }

    mutating func calibrateNeutral(_ image: MLMultiArray, scale: Float) {
        neutralEdges = edges(image: image, aperture: jawCorrection * 0.52 * scale)
    }

    func aperture(of points: [SIMD3<Float>], source: [SIMD3<Float>], scale: Float) -> Float {
        let jaw = (points[19].y - source[19].y) / scale + jawCorrection
        return min(0.065, max(0, jaw * 0.52 * scale))
    }

    /// Sample nine cross-sections before the generator's shared buffer is reused.
    /// Model geometry limits the search, so a shadow below the chin cannot win.
    func edges(image: MLMultiArray, aperture: Float) -> [SIMD2<Float>] {
        let axis = SIMD2(lipLine.z, lipLine.w)
        let width = simd_length(axis) * 512
        guard width > 5 else { return Self.emptyEdges }
        let down = SIMD2(-axis.y, axis.x) * (512 / width)
        let origin = SIMD2(lipLine.x, lipLine.y) * 512
        let pixels = image.dataPointer.assumingMemoryBound(to: LPFloat16.self)
        let channel = image.strides[1].intValue
        let row = image.strides[2].intValue, column = image.strides[3].intValue
        func profile(_ position: SIMD2<Float>) -> SIMD2<Float> {
            let x = min(510, max(1, Int(position.x)))
            let y = min(511, max(0, Int(position.y)))
            let base = y * row + x * column
            func mean(_ i: Int) -> Float {
                (Float(pixels[i - column]) + 2 * Float(pixels[i]) + Float(pixels[i + column])) * 0.25
            }
            let red = mean(base), green = mean(base + channel)
            return SIMD2(red, red - green)
        }

        let radius = min(9, max(3, Int(width * 0.095)))
        // Vision centres the line between the resting lips. On a parted
        // portrait the crease at closure sits above that midpoint.
        let seam = -width * jawCorrection
        var measured = Self.emptyEdges
        for i in measured.indices {
            let x = Float(i - 4) * 0.09
            let centre = origin + axis * (512 * x)
            let gap = aperture * 512 * (1 - 4.4 * x * x)
            // The jaw travels down while the upper lip lifts. Centre each
            // search independently so the shadow between the teeth cannot
            // pull the upper edge down as the jaw opens.
            let prior = SIMD2(seam - 0.24 * gap, seam + gap)
            var best = Float.infinity, top = prior.x
            for j in -radius...radius {
                let offset = prior.x + Float(j)
                let color = profile(centre + down * offset)
                let score = color.x + 0.24 * abs(Float(j)) / Float(radius)
                if score < best { best = score; top = offset }
            }
            var bottom = top
            if gap > 1 {
                // The lower lip regains chroma below the teeth or the dark cavity.
                best = -.infinity
                for j in -radius...radius {
                    let offset = prior.y + Float(j)
                    guard offset > top else { continue }
                    let above = profile(centre + down * (offset - 1.5))
                    let below = profile(centre + down * (offset + 1.5))
                    let score = below.y - above.y + 0.15 * (below.x - above.x)
                              - 0.12 * abs(Float(j)) / Float(radius)
                    if score > best { best = score; bottom = offset }
                }
            }
            measured[i] = (SIMD2(top, bottom) * 0.58 + prior * 0.42) / 512
        }
        var result = measured
        for i in 1..<8 {
            result[i] = (measured[i - 1] + 2 * measured[i] + measured[i + 1]) * 0.25
        }
        return result
    }

    static let emptyEdges = [SIMD2<Float>](repeating: .zero, count: 9)

    /// The speech frames are farther apart than the 25 Hz motion samples.
    /// Average the articulated poses on both sides of the audio timestamp,
    /// keeping the jaw sealed while the lips prepare for the next sound.
    func pose(in motion: [[SIMD3<Float>]], at position: Double, source: [SIMD3<Float>],
              scale: Float, audio: [Float], time: Double) -> [SIMD3<Float>] {
        func sample(_ seconds: Double) -> [SIMD3<Float>] {
            let p = min(Double(motion.count - 1), max(0, position + seconds * 25))
            let i = Int(p), f = Float(p - Double(i))
            let a = motion[i], b = motion[min(i + 1, motion.count - 1)]
            var points = zip(a, b).map { $0 + ($1 - $0) * f }
            apply(to: &points, source: source, scale: scale, audio: audio,
                  time: min(Double(audio.count - 1) / 16000, max(0, time + seconds)))
            return points
        }
        var points = sample(0)
        let before = sample(-0.065), after = sample(0.055)
        let gap = aperture(of: points, source: source, scale: scale)
        // Stay below the one-pixel detection threshold at a stop.
        let mobility = Self.ramp(gap * 512, 0.8, 3.0)
        for k in [6, 12, 14, 17, 19, 20] {
            // Prepare the lip contour ahead of the jaw. Keep the opening
            // centred on the sound and ease through vowel peaks.
            let jaw = k == 19 || k == 20
            // The upper lip starts to shape the consonant before the chin follows.
            let lead: Float = k == 19 ? 0 : (k == 20 ? 0.075 : 0.18)
            let smooth: Float = jaw ? 0.25 : 0.29
            var adjustment = (before[k] - points[k]) * (smooth - lead)
                           + (after[k] - points[k]) * (smooth + lead)
            adjustment.y *= jaw ? mobility : 0.35 + 0.65 * mobility
            points[k] += adjustment
        }
        return points
    }

    private static func ramp(_ value: Float, _ low: Float, _ high: Float) -> Float {
        let u = min(1, max(0, (value - low) / (high - low)))
        return u * u * (3 - 2 * u)
    }

    fileprivate static func openness(_ audio: [Float], at t: Int, roundness: Float) -> Float {
        let lo = max(0, t - 160), hi = min(audio.count, t + 160)
        guard hi > lo else { return 0 }
        var energy: Float = 0, difference: Float = 0
        var previous = audio[lo]
        for i in lo..<hi {
            let v = audio[i]
            energy += v * v
            difference += (v - previous) * (v - previous)
            previous = v
        }
        let rms = sqrt(energy / Float(hi - lo))
        let brightness = sqrt(difference / max(energy, 1e-8))
        let voiced = ramp(rms, 0.004, 0.025)
        let hum = (1 - ramp(brightness, 0.103, 0.149)) * (1 - roundness)
        let hiss = ramp(brightness, 0.65, 1.35)
        return voiced * (1 - hum) * (1 - hiss * 0.68)
    }

    private func apply(to points: inout [SIMD3<Float>], source: [SIMD3<Float>], scale: Float,
                       audio: [Float], time: Double) {
        let center = Int(time * 16000)
        let shape = (points[14].y - source[14].y) / scale
        let roundness = Self.ramp(shape, 0.001, 0.005)
        // Symmetric look-ahead keeps the gesture on the audio clock. Average
        // the separate decisions so a loud neighbouring vowel cannot erase a stop.
        var opening: Float = 0, total: Float = 0, central: Float = 0
        for offset in -2...2 {
            let t = center + offset * 240
            guard t + 160 > 0, t - 160 < audio.count else { continue }
            let sample = Self.openness(audio, at: t, roundness: roundness)
            let weight = Float(3 - abs(offset))
            if offset == 0 { central = sample }
            opening += weight * sample
            total += weight
        }
        opening /= max(1, total)
        // Protect a brief lip seal from the surrounding vowel energy.
        opening = min(opening, central + 0.055)
        opening = max(0, opening - 0.05) / 0.95
        // A narrow opening can still have a defined rounded or spread shape.
        let contour = opening * (1 + 0.65 * (1 - opening))
        for k in [6, 12, 14, 17, 19, 20] {
            let weight = (k == 19 || k == 20) ? opening : contour
            points[k] = source[k] + (points[k] - source[k]) * weight
        }
        let correction = jawCorrection * (1 - 0.52 * opening)
        points[19].y -= correction * scale
        // Opposite signs at landmark 14 distinguish rounded and spread vowels.
        let round = roundness * contour * scale
        let spread = Self.ramp(-shape, 0.0004, 0.0025) * contour * scale
        points[14].y += 0.011 * round - 0.0025 * spread
        points[17].z -= 0.006 * round
        points[20].z -= 0.0025 * spread
        points[20].y -= 0.0015 * spread
        for k in [3, 7] { points[k].y -= 0.004 * round }
    }
}

/// Pitch, yaw and roll in degrees. Keep the rest pose local to the utterance,
/// following slow drift without erasing the shorter gestures within a phrase.
struct LivePortraitHeadTrack {
    private var angles = [SIMD3<Float>]()
    private var rest = SIMD3<Float>.zero

    mutating func append(_ window: [SIMD3<Float>]) {
        for value in window {
            if angles.isEmpty { rest = value }
            let delta = value - rest
            angles.append(delta)
            rest += delta * 0.022
        }
    }

    func pose(at time: Double) -> SIMD3<Float> {
        guard !angles.isEmpty else { return .zero }
        // Lead the damped neck by a little over one motion sample.
        let position = min(Double(angles.count - 1), max(0, time + 0.060) * 25)
        let i = Int(position)
        let a = angles[i], b = angles[min(i + 1, angles.count - 1)]
        return a + (b - a) * Float(position - Double(i))
    }
}

/// Audio-clock timestamps for the expensive Ditto poses.
struct LivePortraitSpeechTiming {
    let times: [Double]
    private let voiceEnd: Double
    let firstRenderedIndex: Int
    private let onsetStart: Double
    private let onsetEnd: Double

    init(audio: [Float], fps: Double) {
        let step = 16000 / fps
        let count = Int(ceil(Double(audio.count) / step))
        var result = [Double]()
        var i = 0
        while i < count {
            result.append(Double(i) / fps)
            i += 1
            guard i + 1 < count else { continue }
            let lo = Int(Double(i - 1) * step)
            let hi = Int(Double(i + 1) * step)
            let energy = audio[lo..<hi].reduce(Float.zero) { $0 + $1 * $1 }
            if energy < Float(hi - lo) * 0.004 * 0.004 { i += 1 }
        }
        voiceEnd = Double((audio.lastIndex { abs($0) > 0.01 } ?? 0) + 1) / 16000
        Self.alignGestures(&result, audio: audio, step: step)
        times = result

        // Blend from the actual resting lips into the first articulated pose.
        // Keep both samples for short clips or a sound ending inside the first interval.
        let first = result.dropFirst().first ?? 0
        let end = Int(first * 16000)
        let starts = stride(from: 0, through: end, by: 80).filter {
            LivePortraitArticulation.openness(audio, at: $0, roundness: 0) > 0.45
        }
        let brief = starts.last.map { end - $0 > 320 } ?? false
        firstRenderedIndex = result.count > 2 && first <= 0.13 && !brief ? 1 : 0
        let attack = Double(starts.first ?? 0) / 16000
        onsetStart = max(0, min(first - 0.082, attack - 0.068))
        onsetEnd = attack < 0.02 ? min(0.072, first) : first
    }

    func onset(at time: Double, ramp: Double) -> Float {
        guard firstRenderedIndex > 0 else { return Float(min(1, time / ramp)) }
        return Float(min(1, max(0, (time - onsetStart) / (onsetEnd - onsetStart))))
    }

    // Let the neck settle during trailing silence. The motion model can
    // continue predicting a turn even after the last sound has ended.
    func gestureWeight(at time: Double) -> Float {
        let u = Float(min(1, max(0, (voiceEnd - time) / 0.24)))
        return u * u * (3 - 2 * u)
    }

    // At low frame rates a whole vowel or lip seal can fall between two
    // samples. Move a nearby pose to the missed gesture, keeping the same
    // GPU budget, endpoints, and both boundaries of every extended pause.
    private static func alignGestures(_ times: inout [Double], audio: [Float], step: Double) {
        guard times.count > 2, step > 960 else { return }
        let grid = times.map { Int(($0 * 16000).rounded()) }
        func strength(_ t: Int) -> Float {
            LivePortraitArticulation.openness(audio, at: t, roundness: 0)
        }
        let samples = grid.map(strength)
        var shifts = [Int](repeating: 0, count: times.count)
        func movable(_ i: Int) -> Bool {
            i > 0 && i + 1 < grid.count && Double(grid[i + 1] - grid[i - 1]) < step * 2.01
        }
        for i in 1..<grid.count {
            let left = grid[i - 1], right = grid[i]
            guard Double(right - left) < step * 1.01 else { continue }
            let low = min(samples[i - 1], samples[i]), high = max(samples[i - 1], samples[i])
            let closing = low > 0.65
            guard closing || high < 0.65 else { continue }
            var best: Float = 0.28
            var target = 0, shift = 0
            for t in stride(from: left + 80, to: right, by: 80) {
                let nearest = t - left <= right - t ? i - 1 : i
                guard movable(nearest), shifts[nearest] == 0 else { continue }
                let offset = t - grid[nearest]
                let limit = closing ? step * 0.45 : min(400, step * 0.27)
                guard Double(abs(offset)) <= limit else { continue }
                let peak = (strength(t - 80) + 2 * strength(t) + strength(t + 80)) * 0.25
                guard closing ? peak < 0.16 : peak > 0.75 else { continue }
                let gain = (closing ? low - peak : peak - high) - Float(abs(offset)) / 3200
                if gain > best { best = gain; target = nearest; shift = offset }
            }
            guard shift != 0 else { continue }
            shifts[target] = shift
            // Let the adjoining vowels follow a displaced stop partway.
            if closing {
                for j in [target - 1, target + 1] where movable(j) && samples[j] > 0.65 && shifts[j] == 0 {
                    shifts[j] = shift / 2
                }
            }
        }
        for i in 1..<(grid.count - 1) where shifts[i] != 0 {
            let adjusted = times[i] + Double(shifts[i]) / 16000
            if (adjusted - times[i - 1]) * 16000 >= 0.54 * step { times[i] = adjusted }
        }
    }

    func index(at time: Double) -> Int {
        var lo = 0, hi = times.count
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if times[mid] <= time { lo = mid } else { hi = mid }
        }
        return lo
    }

    /// Match the incoming and outgoing speeds at each keyframe. Ramp the
    /// speed only at the ends of the interval so a sustained motion flows
    /// through intermediate poses without stopping at each one.
    func progress(at time: Double, index i: Int, before: Float, from: Float,
                  to: Float, after: Float) -> Float {
        guard i + 1 < times.count else { return 0 }
        let duration = times[i + 1] - times[i]
        let t = Float(min(1, max(0, (time - times[i]) / duration)))
        let travel = to - from
        guard abs(travel) > 0.0005 else { return t }
        let prev = i > 0 ? times[i] - times[i - 1] : duration
        let next = i + 2 < times.count ? times[i + 2] - times[i + 1] : duration
        let start = min(1, max(0, (from - before) / travel * Float(duration / prev)))
        let end = min(1, max(0, (after - to) / travel * Float(duration / next)))
        let ramp = min(0.30, Float(0.026 / duration))
        let speed = (1 - 0.5 * ramp * (start + end)) / (1 - ramp)
        // Integrate the two linear speed ramps. The area is exactly one.
        let rise = min(t, ramp)
        let fall = max(0, t - (1 - ramp))
        return speed * t - (speed - start) * rise * (1 - 0.5 * rise / ramp)
               - (speed - end) * fall * fall / (2 * ramp)
    }
}
