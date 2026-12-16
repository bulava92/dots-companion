import AppKit
import Combine
import simd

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

    // Work in the same display RGB space as the baked frame textures.
    // Each preset maps black and white independently, keeping skin tones
    // separate from the tint in the shadows. The last component stores mix.
    func matrix(strength: Double) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        let amount = Float(min(1, max(0, strength)))
        m.columns.3.w = 0
        guard amount > 0 else { return m }
        let black, white: SIMD3<Float>
        let saturation: Float
        switch self {
        case .original: return m
        case .vivid:
            black = [-0.045, -0.04, -0.035]; white = [1.075, 1.065, 1.055]; saturation = 1.26
        case .warm:
            black = [0.045, 0.006, -0.025]; white = [1.10, 1.025, 0.89]; saturation = 1.03
        case .cool:
            black = [-0.04, 0.012, 0.06]; white = [0.91, 1.015, 1.11]; saturation = 0.96
        case .soft:
            black = [0.105, 0.089, 0.116]; white = [1.035, 0.99, 0.995]; saturation = 0.83
        case .dramatic:
            black = [-0.135, -0.105, -0.068]; white = [1.15, 1.105, 1.04]; saturation = 0.67
        case .mono:
            black = SIMD3(repeating: 0.035); white = SIMD3(repeating: 1.035); saturation = 0
        case .noir:
            black = SIMD3(repeating: -0.24); white = SIMD3(repeating: 1.17); saturation = 0
        }
        let luma = SIMD3<Float>(0.299, 0.587, 0.114)
        let tone = white - black - saturation
        for i in 0..<3 {
            m[i] = SIMD4(tone * luma[i], 0)
            m[i][i] += saturation
        }
        m[3] = SIMD4(black, amount)
        return m
    }
}

struct LivePortraitAdjustments: Equatable, Codable {
    var brightness = 0.0
    var contrast = 0.0
    var saturation = 0.0
    var temperature = 0.0

    // Scale once per edit. Temperature and brightness act most strongly
    // on midtones, with a smooth falloff towards black and white.
    var parameters: SIMD4<Float> {
        let values = SIMD4(Float(brightness), Float(contrast), Float(saturation), Float(temperature))
        let normalized = simd_clamp(values / 100, SIMD4(repeating: -1), SIMD4(repeating: 1))
        return normalized * SIMD4(0.96, 0.75, 1, 0.55)
    }

    // Same operations as the Metal fragment, on the small settings preview.
    static func apply(_ rgb: SIMD3<Float>, _ parameters: SIMD4<Float>) -> SIMD3<Float> {
        let shift = parameters.x + SIMD3<Float>(1, 0, -1) * parameters.w
        let lifted = rgb + rgb * (1 - rgb) * shift
        let tone = (lifted - 0.5) * (1 + parameters.y) + 0.5
        let gray = simd_dot(tone, SIMD3(0.299, 0.587, 0.114))
        return simd_clamp(tone + (tone - gray) * parameters.z, .zero, SIMD3(repeating: 1))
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
                                  bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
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
        for i in 0..<(context.width * context.height) {
            let input = SIMD4<Float>(pixels[i])
            let color: SIMD4<Float>
            if style == .original {
                guard input.w > 0 else { continue }
                let rgb = SIMD3(input.x, input.y, input.z) / input.w
                color = SIMD4(LivePortraitAdjustments.apply(rgb, parameters) * input.w, input.w)
            } else {
                color = matrix * input
            }
            pixels[i] = SIMD4<UInt8>(simd_clamp(color.rounded(.toNearestOrAwayFromZero), .zero, SIMD4(repeating: color.w)))
        }
        guard let output = context.makeImage() else { return image }
        let result = NSImage(cgImage: output, size: image.size)
        previews[style] = result
        return result
    }
}
