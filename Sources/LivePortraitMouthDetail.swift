import CoreGraphics
import Foundation
import ImageIO
import Metal
import simd

/// Optional per-portrait detail atlas. Only the offline experiment reads the
/// original photograph. Playback uses one small, uncompressed luminance map.
enum LivePortraitMouthDetail {
    private static let width = 512, height = 384
    static func url(for pack: URL) -> URL { pack.appendingPathExtension("mouth1") }

    static func texture(device: MTLDevice, pack: URL, samples: [SIMD2<Float>],
                        reference: LivePortraitTeeth.Reference) -> MTLTexture? {
        guard reference.slices.x != 0 else { return nil }
        let file = url(for: pack)
        let stem = pack.deletingPathExtension().lastPathComponent
        if ProcessInfo.processInfo.environment["ALYA_BAKE_MOUTH"] == stem {
            let photo = pack.deletingLastPathComponent().appendingPathComponent(stem + "-src.jpg")
            guard let bytes = bake(photo, samples, reference) else { return nil }
            do { try bytes.write(to: file, options: .atomic) } catch { return nil }
        }
        guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              let built = try? pack.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              modified >= built, let bytes = try? Data(contentsOf: file), bytes.count == width * height else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = .shaderRead
        desc.storageMode = .shared
        guard let map = device.makeTexture(descriptor: desc) else { return nil }
        bytes.withUnsafeBytes {
            map.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                        withBytes: $0.baseAddress!, bytesPerRow: width)
        }
        return map
    }

    private static func bake(_ photo: URL, _ samples: [SIMD2<Float>],
                             _ reference: LivePortraitTeeth.Reference) -> Data? {
        // Locate the lip axis on a thumbnail, then sample the original pixels.
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceThumbnailMaxPixelSize: 3600,
                       kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(photo as CFURL, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let ctx = CGContext(data: nil, width: width, height: 320, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
              else { return nil }
        let line = LivePortraitArticulation(source: thumb).lipLine
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let dx = CGFloat(line.z) * w, dy = CGFloat(line.w) * h
        guard hypot(dx, dy) > 140 else { return nil }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: 256, y: 160)
        ctx.rotate(by: atan2(dy, dx))
        let k = 400 / hypot(dx, dy)
        ctx.scaleBy(x: k, y: k)
        ctx.draw(image, in: CGRect(x: -CGFloat(line.x) * w, y: -(1 - CGFloat(line.y)) * h, width: w, height: h))
        guard let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        defer { withExtendedLifetime(ctx) {} }
        var light = [Float](repeating: 0, count: width * 320)
        for i in light.indices {
            light[i] = 0.299 * Float(pixels[4*i]) + 0.587 * Float(pixels[4*i+1]) + 0.114 * Float(pixels[4*i+2])
        }
        func mean(_ x: Int, _ y: Int, _ radius: Int, _ depth: Int) -> Float {
            var total: Float = 0
            for j in (y-depth)...(y+depth) {
                for i in (x-radius)...(x+radius) { total += light[j * width + i] }
            }
            return total / Float((2*radius+1) * (2*depth+1))
        }
        // Register the centre seam separately from the lip corners.
        var gap = 0, score: Float = 5
        for x in 226...286 {
            let trough = mean(x, 158, 2, 5)
            let side = min(mean(x-17, 158, 5, 5), mean(x+17, 158, 5, 5))
            if side - trough > score { score = side - trough; gap = x }
        }
        guard gap != 0 else { return nil }
        var map = [UInt8](repeating: 128, count: width * height)
        func encode(_ residual: Float) -> UInt8 {
            UInt8(clamping: Int((128 + 2 * max(-40, min(40, residual))).rounded()))
        }
        // Retain lip folds, rejecting both sensor grain and the silhouette.
        for y in 8..<248 {
            for x in 30..<482 {
                let local = mean(x, y+32, 1, 2)
                let base = mean(x, y+32, 7, 3)
                map[y*width+x] = encode(local - base)
            }
        }
        // Enamel detail is measured along each arch. No lip edges or
        // open-mouth shadows are transferred into a neighbouring row.
        for j in 0..<64 {
            let row = 151 + j * 14 / 64
            for x in 156..<356 {
                let sx = gap + x - 256
                let value = mean(sx, row, 2, 2)
                let shade = mean(sx, row, 24, 2)
                map[(256+j)*width+x] = encode((value - shade) * 1.45)
            }
        }
        // The photo hides the lower arch. Register each open pose by
        // the half-height of its incisal edge, not by the brightest row.
        // This preserves the different contours at the tip and at the lip.
        let first = Int(reference.slices.y - LivePortraitLayout.lipOpenBase) + 1
        let start = Int(reference.geometry.w * 100)
        var poses: [(origin: Int, edge: Float, scale: Float)] = []
        for slice in first...min(first + 3, 10) {
            let origin = slice * 128 * 96 + 26 * 128 + 64
            func centre(_ y: Int) -> Float {
                var sum: Float = 0
                for x in -9...9 { sum += samples[origin + y * 128 + x].x }
                return sum / 19
            }
            guard let peak = (start...min(start + 13, 40)).first(where: {
                centre($0) > 0.18 && centre($0) >= centre($0-1) && centre($0) > centre($0+1)
            }) else { continue }
            let bright = centre(peak)
            let trough = max(0, start - 4)..<peak
            guard let low = trough.min(by: { centre($0) < centre($1) }),
                  centre(low) < bright * 0.55 else { continue }
            let half = (centre(low) + bright) * 0.5
            var y = low
            while centre(y) < half { y += 1 }
            let t = (centre(y) - half) / (centre(y) - centre(y-1))
            poses.append((origin, Float(y) - t, 105 / bright))
        }
        guard !poses.isEmpty else { return nil }
        for j in 0..<64 {
            // A common coordinate in jaw space. Suppress pixels that
            // turn red near the lower lip, even in the most open pose.
            let depth = Float(j) / 63
            var row = [Float](repeating: 0, count: 61)
            var confidence = [Float](repeating: 0, count: row.count)
            for x in -30...30 {
                var weight: Float = 0, total: Float = 0
                for pose in poses {
                    let py = pose.edge + depth * 8.5
                    let index = pose.origin + Int(py) * 128 + x
                    let pixel = samples[index] + (samples[index+128] - samples[index]) * (py - floor(py))
                    let enamel = min(1, max(0, (0.34 - pixel.y) * 10))
                    weight += enamel
                    total += pixel.x * pose.scale * enamel
                }
                if weight > 0 { row[x+30] = total / weight }
                confidence[x+30] = min(1, weight / 2)
            }
            func relief(_ i: Int) -> Float {
                let local = (row[i-1] + 2 * row[i] + row[i+1]) * 0.25
                let surround = (row[i-4] + row[i+4]) * 0.5
                // The base already contains the vertical gaps. Do not
                // etch them a second time into the enamel.
                let support = min(confidence[i-4], confidence[i], confidence[i+4])
                let broad = 0.45 * (local - surround)
                let notch = max(0, min(row[i-2], row[i+2]) - row[i])
                return support * max(-3, min(9, broad + 0.75 * notch))
            }
            for x in 164..<348 {
                let pos = 30 + Float(x-256) / 4.2
                let i = Int(pos)
                let value = relief(i) + (relief(i+1) - relief(i)) * (pos - Float(i))
                map[(320+j)*width+x] = encode(value)
            }
        }
        return Data(map)
    }
}
