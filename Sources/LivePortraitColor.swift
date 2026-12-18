import AppKit
import Combine
import simd

let livePortraitSRGB = CGColorSpace(name: CGColorSpace.sRGB)!

private func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = min(1, max(0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)
}

private func srgbToLinearChannel(_ x: Float) -> Float {
    let v = max(0, x)
    return v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4)
}

private func linearToSrgbChannel(_ x: Float) -> Float {
    let v = max(0, x)
    return v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1.0 / 2.4) - 0.055
}

private func srgbToLinear(_ c: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(srgbToLinearChannel(c.x), srgbToLinearChannel(c.y), srgbToLinearChannel(c.z))
}

private func linearToSrgb(_ c: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(linearToSrgbChannel(c.x), linearToSrgbChannel(c.y), linearToSrgbChannel(c.z))
}

private func linearToOKLab(_ c: SIMD3<Float>) -> SIMD3<Float> {
    let l = cbrtf(max(0, 0.4122214708 * c.x + 0.5363325363 * c.y + 0.0514459929 * c.z))
    let m = cbrtf(max(0, 0.2119034982 * c.x + 0.6806995451 * c.y + 0.1073969566 * c.z))
    let s = cbrtf(max(0, 0.0883024619 * c.x + 0.2817188376 * c.y + 0.6299787005 * c.z))
    return SIMD3(
        0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
        1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
        0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    )
}

private func oklabToLinear(_ lab: SIMD3<Float>) -> SIMD3<Float> {
    let l_ = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z
    let m_ = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z
    let s_ = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z
    let l = l_ * l_ * l_
    let m = m_ * m_ * m_
    let s = s_ * s_ * s_
    return SIMD3(
        +4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
    )
}

private func oklabTint(_ tint: SIMD3<Float>) -> SIMD3<Float> {
    guard tint != .zero else { return .zero }
    return linearToOKLab(SIMD3<Float>(repeating: 0.5) + tint) - SIMD3<Float>(0.79370053, 0, 0)
}

private func oklabToSrgb(_ lab: SIMD3<Float>) -> SIMD3<Float> {
    let L = min(1, max(0, lab.x))
    guard L > 0 else { return .zero }
    guard L < 1 else { return SIMD3(repeating: 1) }
    var a = lab.y, b = lab.z
    var rgb = oklabToLinear(SIMD3(L, a, b))
    let l3 = L * L * L
    for _ in 0..<2 {
        let mn = min(rgb.x, min(rgb.y, rgb.z))
        let mx = max(rgb.x, max(rgb.y, rgb.z))
        guard mn < 0 || mx > 1 else { break }
        var t: Float = 1
        if mn < 0 { t = min(t, l3 / max(1e-5, l3 - mn)) }
        if mx > 1 { t = min(t, (1 - l3) / max(1e-5, mx - l3)) }
        a *= t
        b *= t
        rgb = oklabToLinear(SIMD3(L, a, b))
    }
    let mn = min(rgb.x, min(rgb.y, rgb.z))
    let mx = max(rgb.x, max(rgb.y, rgb.z))
    if mn < 0 || mx > 1 {
        var t: Float = 1
        if mn < 0 { t = min(t, l3 / max(1e-5, l3 - mn)) }
        if mx > 1 { t = min(t, (1 - l3) / max(1e-5, mx - l3)) }
        rgb = SIMD3(repeating: l3) + (rgb - SIMD3(repeating: l3)) * t
    }
    return linearToSrgb(simd_clamp(rgb, .zero, SIMD3(repeating: 1)))
}

private func skinMask(_ c: SIMD3<Float>) -> Float {
    let y = simd_dot(c, SIMD3<Float>(0.299, 0.587, 0.114))
    let cb = (c.z - y) * 0.564
    let cr = (c.x - y) * 0.713
    let chroma = simd_length(SIMD2<Float>(cb, cr)) / max(y, 0.08)
    guard chroma > 0.06 && chroma < 0.90 else { return 0 }
    var deg = atan2f(cr, cb) * (180 / .pi)
    if deg < 0 { deg += 360 }
    let hue = smoothstep(95, 115, deg) * (1 - smoothstep(145, 168, deg))
    let sat = smoothstep(0.06, 0.18, chroma) * (1 - smoothstep(0.55, 0.90, chroma))
    return hue * sat
}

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

    // Color-grade pass used for both the live 3D LUT and settings previews.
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
        let tintShift = (oklabTint(shadowTint) * wS + oklabTint(midTint) * wM + oklabTint(highTint) * wH) * (0.25 + 0.75 * env)

        var lab = linearToOKLab(srgbToLinear(c))
        lab.x += tintShift.x * 0.25
        lab.y += tintShift.y
        lab.z += tintShift.z

        if mono < 0.99 {
            let mx = max(c.x, max(c.y, c.z))
            let mn = min(c.x, min(c.y, c.z))
            let curSat = mx > 1e-4 ? (mx - mn) / mx : 0
            let skin = skinMask(c)
            let effSat = max(0, satMul + vibrance * (1 - curSat * 0.60) * (1 - skin * 0.55))
            lab.y *= effSat
            lab.z *= effSat
        }
        c = oklabToSrgb(lab)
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

    // Adjustments pass used for both the live 3D LUT and settings previews.
    static func apply(_ rgb: SIMD3<Float>, _ parameters: SIMD4<Float>, extra: SIMD4<Float> = .zero) -> SIMD3<Float> {
        let shift = parameters.x + SIMD3<Float>(1.0, 0.18, -0.95) * parameters.w
        var c = simd_clamp(rgb + rgb * (1 - rgb) * shift, .zero, SIMD3(repeating: 1))
        let l = simd_dot(c, SIMD3<Float>(0.299, 0.587, 0.114))
        let sl = l * l * (3 - 2 * l)
        let tl = min(1, max(0, l + (sl - l) * parameters.y))
        let ratio = l > 1e-3 ? min(tl / l, 2.0) : 1.0
        c = simd_clamp(c * ratio * 0.85 + (c + SIMD3(repeating: tl - l)) * 0.15, .zero, SIMD3(repeating: 1))
        if parameters.z != 0 || extra.x != 0 {
            var lab = linearToOKLab(srgbToLinear(c))
            if parameters.z != 0 {
                let eff = max(0, 1 + parameters.z)
                lab.y *= eff
                lab.z *= eff
            }
            if extra.x != 0 {
                let mx = max(c.x, max(c.y, c.z))
                let mn = min(c.x, min(c.y, c.z))
                let sat = mx > 1e-4 ? (mx - mn) / mx : 0
                let skin = skinMask(c)
                let vib = extra.x > 0
                    ? extra.x * (1 - sat * 0.55) * (1 - skin * 0.50)
                    : extra.x * (0.45 + sat * 0.55)
                let eff = max(0, 1 + vib)
                lab.y *= eff
                lab.z *= eff
            }
            c = oklabToSrgb(lab)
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

enum LivePortraitLUT {
    static let size = 33

    static func isIdentity(filter: LivePortraitFilter, strength: Double, adjustments: LivePortraitAdjustments) -> Bool {
        (filter == .original || strength <= 0)
            && adjustments.parameters == .zero
            && adjustments.extraParameters == .zero
    }

    static func buildRGBA16Unorm(filter: LivePortraitFilter, strength: Double, adjustments: LivePortraitAdjustments) -> [UInt16] {
        let n = size
        let inv = Float(1) / Float(n - 1)
        let params = adjustments.parameters
        let extra = adjustments.extraParameters
        let hasAdj = params != .zero || extra != .zero
        let matrix = filter.matrix(strength: strength)
        let hasGrade = matrix[3].w > 0
        var data = [UInt16](repeating: 0, count: n * n * n * 4)
        var i = 0
        for b in 0..<n {
            let fb = Float(b) * inv
            for g in 0..<n {
                let fg = Float(g) * inv
                for r in 0..<n {
                    var c = SIMD3<Float>(Float(r) * inv, fg, fb)
                    if hasAdj {
                        c = LivePortraitAdjustments.apply(c, params, extra: extra)
                    }
                    if hasGrade {
                        c = LivePortraitFilter.applyGrade(c, matrix)
                    }
                    let q = simd_clamp(c * 65535 + 0.5, .zero, SIMD3<Float>(repeating: 65535))
                    data[i] = UInt16(q.x)
                    data[i + 1] = UInt16(q.y)
                    data[i + 2] = UInt16(q.z)
                    data[i + 3] = 65535
                    i += 4
                }
            }
        }
        return data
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
