import AppKit
import Combine
import simd

let livePortraitSRGB = CGColorSpace(name: CGColorSpace.sRGB)!

enum LivePortraitFilter: String, CaseIterable {
    case original, vivid, warm, cool, soft, dramatic, mono, noir

    var title: String {
        switch self {
        case .original: return L("Оригинал", "Original")
        case .vivid: return L("Яркий", "Vivid")
        case .warm: return L("Тёплый", "Warm")
        case .cool: return L("Холодный", "Cool")
        case .soft: return L("Мягкий", "Soft")
        case .dramatic: return L("Драма", "Dramatic")
        case .mono: return L("Моно", "Mono")
        case .noir: return L("Нуар", "Noir")
        }
    }

    // Pack 3-way split-tone + filmic S-curve + skin-safe vibrance into the
    // existing 4x4 uniform slot (zero ABI change):
    //   col0 = (shadowTint.rgb, contrast)
    //   col1 = (midTint.rgb,    satMul)
    //   col2 = (highTint.rgb,   vibrance)
    //   col3 = (lift, gain, monoWeight, amount)
    func matrix(strength: Double) -> simd_float4x4 {
        let amount = Float(min(1, max(0, strength)))
        var m = simd_float4x4(
            SIMD4<Float>(0, 0, 0, 0),
            SIMD4<Float>(0, 0, 0, 1),
            SIMD4<Float>(0, 0, 0, 0),
            SIMD4<Float>(0, 1, 0, 0)
        )
        guard amount > 0, self != .original else { return m }
        switch self {
        case .original:
            return m
        case .vivid:
            m[0] = SIMD4(-0.010,  0.002,  0.015,  0.24)
            m[1] = SIMD4( 0.008,  0.002, -0.004,  1.06)
            m[2] = SIMD4( 0.016,  0.008, -0.008,  0.34)
            m[3] = SIMD4( 0.000,  1.030,  0.000,  amount)
        case .warm:
            m[0] = SIMD4( 0.018,  0.004, -0.016,  0.14)
            m[1] = SIMD4( 0.032,  0.008, -0.028,  1.03)
            m[2] = SIMD4( 0.055,  0.022, -0.042,  0.10)
            m[3] = SIMD4( 0.012,  1.020,  0.000,  amount)
        case .cool:
            m[0] = SIMD4(-0.028,  0.004,  0.042,  0.16)
            m[1] = SIMD4(-0.014,  0.004,  0.020,  0.94)
            m[2] = SIMD4(-0.010,  0.008,  0.028,  0.08)
            m[3] = SIMD4( 0.008,  1.020,  0.000,  amount)
        case .soft:
            m[0] = SIMD4( 0.016,  0.012,  0.022, -0.18)
            m[1] = SIMD4( 0.014,  0.008,  0.002,  0.90)
            m[2] = SIMD4( 0.024,  0.014, -0.008,  0.00)
            m[3] = SIMD4( 0.042,  0.990,  0.000,  amount)
        case .dramatic:
            m[0] = SIMD4(-0.032,  0.006,  0.026,  0.42)
            m[1] = SIMD4( 0.014,  0.002, -0.012,  0.84)
            m[2] = SIMD4( 0.038,  0.018, -0.024,  0.12)
            m[3] = SIMD4(-0.010,  1.040,  0.000,  amount)
        case .mono:
            m[0] = SIMD4( 0.004,  0.003,  0.000,  0.22)
            m[1] = SIMD4( 0.005,  0.003, -0.002,  0.00)
            m[2] = SIMD4( 0.008,  0.005, -0.002,  0.00)
            m[3] = SIMD4( 0.022,  1.020,  1.000,  amount)
        case .noir:
            m[0] = SIMD4(-0.006, -0.004,  0.002,  0.58)
            m[1] = SIMD4( 0.000,  0.000,  0.000,  0.00)
            m[2] = SIMD4( 0.010,  0.008,  0.002,  0.00)
            m[3] = SIMD4(-0.015,  1.060,  1.000,  amount)
        }
        return m
    }

    private static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - e0) / (e1 - e0)))
        return t * t * (3 - 2 * t)
    }

    // Exact CPU twin of lpApplyGrade in LivePortraitView.swift for settings previews.
    static func applyGrade(_ col: SIMD3<Float>, _ g: simd_float4x4) -> SIMD3<Float> {
        let amount = g[3].w
        guard amount > 0 else { return col }
        let shadowTint = SIMD3(g[0].x, g[0].y, g[0].z), contrast = g[0].w
        let midTint    = SIMD3(g[1].x, g[1].y, g[1].z), satMul   = g[1].w
        let highTint   = SIMD3(g[2].x, g[2].y, g[2].z), vibrance = g[2].w
        let lift = g[3].x, gain = g[3].y, mono = g[3].z

        var c = col
        if mono > 0 {
            let pm = simd_dot(c, SIMD3<Float>(0.42, 0.46, 0.12))
            c = c * (1 - mono) + SIMD3(repeating: pm) * mono
        }
        let l = simd_dot(c, SIMD3<Float>(0.299, 0.587, 0.114))
        let sl = l * l * (3 - 2 * l)
        let rawTc = max(0, (l + (sl - l) * contrast) * gain)
        let tc = rawTc < 0.80 ? rawTc : (0.80 + 0.20 * tanhf((rawTc - 0.80) / 0.20))
        let scale = l > 1e-3 ? min(tc / l, 2.0) : 1.0
        let addLift = lift * (1 - l) * (1 - l)
        c = simd_max(.zero, c * scale * 0.80 + (c + SIMD3(repeating: tc - l)) * 0.20 + SIMD3(repeating: addLift))
        let hiMax = max(c.x, max(c.y, c.z))
        if hiMax > 1 {
            let hiL = min(0.999, simd_dot(c, SIMD3<Float>(0.299, 0.587, 0.114)))
            c = SIMD3(repeating: hiL) + (c - SIMD3(repeating: hiL)) * (1 - hiL) / max(1e-4, hiMax - hiL)
        }

        let l2 = simd_dot(c, SIMD3<Float>(0.299, 0.587, 0.114))
        let wS0 = 1 - smoothstep(0.0, 0.55, l2); let wS = wS0 * wS0
        let wH0 = smoothstep(0.42, 1.0, l2); let wH = wH0 * wH0
        let wM = max(0, 1 - wS - wH)
        let env = smoothstep(0.0, 0.08, l2) * (1 - smoothstep(0.92, 1.0, l2))
        c = simd_clamp(c + (shadowTint * wS + midTint * wM + highTint * wH) * (0.25 + 0.75 * env), .zero, SIMD3(repeating: 1))

        if mono < 0.99 {
            let l3 = simd_dot(c, SIMD3<Float>(0.299, 0.587, 0.114))
            let mx = max(c.x, max(c.y, c.z))
            let mn = min(c.x, min(c.y, c.z))
            let curSat = mx > 1e-4 ? (mx - mn) / mx : 0
            let skin = smoothstep(0.0, 0.14, c.x - c.y) * smoothstep(0.0, 0.10, c.y - c.z)
            let effSat = satMul + vibrance * (1 - curSat * 0.60) * (1 - skin * 0.55)
            c = simd_clamp(SIMD3(repeating: l3) + (c - SIMD3(repeating: l3)) * effSat, .zero, SIMD3(repeating: 1))
        }
        return col * (1 - amount) + c * amount
    }
}

struct LivePortraitAdjustments: Equatable, Codable {
    var brightness = 0.0
    var contrast = 0.0
    var saturation = 0.0
    var vibrance = 0.0
    var temperature = 0.0

    init(brightness: Double = 0, contrast: Double = 0, saturation: Double = 0, vibrance: Double = 0, temperature: Double = 0) {
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
        self.vibrance = vibrance
        self.temperature = temperature
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 0
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 0
        vibrance = try c.decodeIfPresent(Double.self, forKey: .vibrance) ?? 0
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0
    }

    // Scale once per edit. Temperature and brightness act most strongly
    // on midtones, with a smooth falloff towards black and white.
    var parameters: SIMD4<Float> {
        let values = SIMD4(Float(brightness), Float(contrast), Float(saturation), Float(temperature))
        let normalized = simd_clamp(values / 100, SIMD4(repeating: -1), SIMD4(repeating: 1))
        return normalized * SIMD4(0.96, 0.75, 1, 0.55)
    }

    var extraParameters: SIMD4<Float> {
        let v = Float(min(1, max(-1, vibrance / 100))) * 0.90
        return SIMD4(v, 0, 0, 0)
    }

    // Same operations as the Metal fragment, on the small settings preview.
    static func apply(_ rgb: SIMD3<Float>, _ parameters: SIMD4<Float>, extra: SIMD4<Float> = .zero) -> SIMD3<Float> {
        let shift = parameters.x + SIMD3<Float>(1.0, 0.18, -0.95) * parameters.w
        var c = simd_clamp(rgb + rgb * (1 - rgb) * shift, .zero, SIMD3(repeating: 1))
        let l = simd_dot(c, SIMD3<Float>(0.299, 0.587, 0.114))
        let sl = l * l * (3 - 2 * l)
        let tl = min(1, max(0, l + (sl - l) * parameters.y))
        let ratio = l > 1e-4 ? (tl / l) : 1.0
        c = simd_clamp(c * ratio * 0.85 + (c + SIMD3(repeating: tl - l)) * 0.15, .zero, SIMD3(repeating: 1))
        if parameters.z != 0 {
            let g = simd_dot(c, SIMD3<Float>(0.299, 0.587, 0.114))
            c = simd_clamp(c + (c - SIMD3(repeating: g)) * parameters.z, .zero, SIMD3(repeating: 1))
        }
        if extra.x != 0 {
            let g = simd_dot(c, SIMD3<Float>(0.299, 0.587, 0.114))
            let mx = max(c.x, max(c.y, c.z))
            let mn = min(c.x, min(c.y, c.z))
            let sat = mx > 1e-4 ? (mx - mn) / mx : 0
            let s1 = min(1, max(0, (c.x - c.y) / 0.14))
            let s2 = min(1, max(0, (c.y - c.z) / 0.10))
            let skin = (s1 * s1 * (3 - 2 * s1)) * (s2 * s2 * (3 - 2 * s2))
            let vib = extra.x > 0
                ? extra.x * (1 - sat * 0.55) * (1 - skin * 0.50)
                : extra.x * (0.45 + sat * 0.55)
            c = simd_clamp(c + (c - SIMD3(repeating: g)) * vib, .zero, SIMD3(repeating: 1))
        }
        return c
    }

    // Estimate once from the neutral thumbnail. Use the central face area
    // for tone and chroma, but seek neutral highlights across the whole photo.
    static func automatic(in image: NSImage) -> Self {
        guard let context = thumbnailContext(image),
              let pixels = context.data?.assumingMemoryBound(to: SIMD4<UInt8>.self) else { return Self() }
        defer { withExtendedLifetime(context) {} }
        var histogram = [Int](repeating: 0, count: 256)
        var count = 0
        var chroma = 0.0, cast = 0.0, reference = 0.0
        for y in 0..<context.height {
            for x in 0..<context.width {
                let pixel = pixels[y * context.width + x]
                guard pixel.w > 245 else { continue }
                let r = Double(pixel.x), g = Double(pixel.y), b = Double(pixel.z)
                let light = 0.299 * r + 0.587 * g + 0.114 * b
                let spread = max(r, g, b) - min(r, g, b)
                if light > 135, light < 245, spread < 44 {
                    let weight = 1 - spread / 44
                    cast += (r - b) * weight
                    reference += weight
                }
                let dx = (Double(x) / Double(context.width) - 0.5) / 0.32
                let dy = (Double(y) / Double(context.height) - 0.47) / 0.38
                guard dx * dx + dy * dy <= 1 else { continue }
                histogram[Int(light.rounded())] += 1
                chroma += spread
                count += 1
            }
        }
        guard count > 0 else { return Self() }
        func percentile(_ fraction: Double) -> Double {
            var remaining = Int(Double(count) * fraction)
            for (index, frequency) in histogram.enumerated() {
                remaining -= frequency
                if remaining < 0 { return Double(index) }
            }
            return 255
        }
        func bounded(_ value: Double, _ limit: Double) -> Double {
            min(limit, max(-limit, value.rounded()))
        }
        let range = percentile(0.95) - percentile(0.05)
        let color = chroma / Double(count)
        return Self(brightness: bounded((140 - percentile(0.5)) * 0.65, 34),
                    contrast: bounded((173 - range) * 0.38, 22),
                    saturation: color < 5 ? 0 : bounded((57 - color) * 0.38, 16),
                    temperature: reference > Double(count) * 0.01 ? bounded(-cast / reference, 18) : 0)
    }
}

private func thumbnailContext(_ image: NSImage) -> CGContext? {
    guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let context = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                  bytesPerRow: cg.width * 4, space: livePortraitSRGB,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    return context
}

// The overlay and settings observe only their own portrait. Moving the
// slider never invalidates the pack, speech engine or the other portraits.
@MainActor
final class LivePortraitColors: ObservableObject {
    private let key: String
    private let defaults: UserDefaults
    @Published var filter: LivePortraitFilter {
        didSet { defaults.set(filter.rawValue, forKey: key) }
    }
    @Published var strength: Double {
        didSet { defaults.set(strength, forKey: key + ".strength") }
    }
    @Published var adjustments: LivePortraitAdjustments {
        didSet {
            guard adjustments != oldValue else { return }
            previews.removeAll()
            defaults.set(try? JSONEncoder().encode(adjustments), forKey: key + ".adjustments")
        }
    }

    init(id: String, defaults: UserDefaults = .standard) {
        let key = "live-portrait-filter." + id
        self.key = key
        self.defaults = defaults
        filter = LivePortraitFilter(rawValue: defaults.string(forKey: key) ?? "") ?? .original
        strength = min(1, max(0, defaults.object(forKey: key + ".strength") as? Double ?? 0.7))
        adjustments = defaults.data(forKey: key + ".adjustments").flatMap {
            try? JSONDecoder().decode(LivePortraitAdjustments.self, from: $0)
        } ?? LivePortraitAdjustments()
    }

    func removePreferences() {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: key + ".strength")
        defaults.removeObject(forKey: key + ".adjustments")
    }

    // Apply the four controls once per edit, then cache the preset thumbnails.
    private weak var source: NSImage?
    private var previews: [LivePortraitFilter: NSImage] = [:]

    func preview(_ style: LivePortraitFilter, on image: NSImage) -> NSImage {
        if source !== image {
            source = image
            previews.removeAll()
        }
        if let result = previews[style] { return result }
        if style == .original && adjustments == LivePortraitAdjustments() { return image }
        let base = style == .original ? image : preview(.original, on: image)
        guard let context = thumbnailContext(base),
              let pixels = context.data?.assumingMemoryBound(to: SIMD4<UInt8>.self) else { return image }
        let matrix = style.matrix(strength: 1)
        let parameters = adjustments.parameters
        let extra = adjustments.extraParameters
        for i in 0..<(context.width * context.height) {
            let input = SIMD4<Float>(pixels[i])
            guard input.w > 0 else { continue }
            let rgb = SIMD3(input.x, input.y, input.z) / input.w
            let graded = style == .original
                ? LivePortraitAdjustments.apply(rgb, parameters, extra: extra)
                : LivePortraitFilter.applyGrade(rgb, matrix)
            let color = SIMD4(graded * input.w, input.w)
            pixels[i] = SIMD4<UInt8>(simd_clamp(color.rounded(.toNearestOrAwayFromZero), .zero, SIMD4(repeating: input.w)))
        }
        guard let output = context.makeImage() else { return image }
        let result = NSImage(cgImage: output, size: image.size)
        previews[style] = result
        return result
    }
}
