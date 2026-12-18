import Foundation
import CoreGraphics
import Metal
import simd

/// Vertical travel in mouth widths, measured once on the actual compressed
/// textures. Includes every vowel step and all consonants available in the pack.
struct LivePortraitLipCalibration {
    private(set) var teeth = SIMD4<Float>.zero
    private(set) var dental = LivePortraitTeeth.Reference()
    private(set) var mouthDetail: MTLTexture?
    private(set) var arches: MTLTexture?
    private(set) var reactionMouths: [Int: [SIMD4<Float>]] = [:]
    private var heights: [Float]
    let consonantCount: Int
    // xy and zw are the left and right corner offsets in texture UVs.
    private var corners: [SIMD4<Float>]

    init(frames: MTLTexture, queue: MTLCommandQueue, line: SIMD4<Float>, packURL: URL? = nil) {
        consonantCount = min(frames.arrayLength, LivePortraitLayout.speechSlices) - LivePortraitLayout.baseSlices
        var slices = [LivePortraitLayout.neutralSlice]
        var reference: [Float] = [0]
        for (base, steps, span) in [(LivePortraitLayout.lipOpenBase, 10, Float(0.28)),
                                    (LivePortraitLayout.lipRoundBase, 8, 0.20),
                                    (LivePortraitLayout.lipWideBase, 8, 0.23)] {
            for i in 1...steps {
                slices.append(base + UInt32(i - 1))
                let t = Float(i) / Float(steps)
                reference.append(span * t * t * (3 - 2 * t))
            }
        }
        let start = reference.count
        // Same order as LivePortraitConsonant. Only read existing slices on old packs.
        let stops: [Float] = [-0.023, 0.029, 0.038, 0.048, 0.030, 0.016]
        for i in 0..<consonantCount {
            slices.append(UInt32(LivePortraitLayout.baseSlices + i))
            reference.append(stops[i])
        }
        heights = reference
        corners = Array(repeating: .zero, count: frames.arrayLength)
        guard line.z * Float(frames.width) >= 24,
              let samples = Self.profiles(frames, queue, line, slices) else { return }
        teeth = LivePortraitTeeth.profile(samples, stride: Self.patchSize)
        for i in 1..<slices.count {
            let left = Self.corner(samples, slice: i, side: -1, line: line)
            let right = Self.corner(samples, slice: i, side: 1, line: line)
            corners[Int(slices[i])] = SIMD4(lowHalf: left, highHalf: right)
            heights[i] = Self.displacement(samples, slice: i, expected: reference[i])
        }
        // Remove subpixel reversals without flattening the start of a vowel.
        for range in [1..<11, 11..<19, 19..<start] {
            var previous: Float = 0
            for i in range {
                let next = i + 1 < range.upperBound ? heights[i + 1] : heights[i]
                let value = 0.75 * heights[i] + 0.125 * (previous + next)
                heights[i] = max(previous, value)
                previous = heights[i]
            }
        }
        dental = LivePortraitTeeth.reference(samples, stride: Self.patchSize, heights: heights, profile: teeth)
        if let packURL {
            if let mesh = LivePortraitArches.texture(device: frames.device, pack: packURL) {
                if dental.slices.y == 0, let lower = LivePortraitTeeth.lowerArch(samples, stride: Self.patchSize, heights: heights) {
                    (teeth, dental) = lower
                }
                if dental.slices.y != 0 { arches = mesh }
            }
            mouthDetail = LivePortraitMouthDetail.texture(device: frames.device, pack: packURL,
                                                         samples: samples, reference: dental)
            reactionMouths = Self.loadOrMeasureReactionMouths(frames: frames, queue: queue, neutralLine: line, packURL: packURL)
        }
    }

    func corners(of slice: UInt32) -> SIMD4<Float> {
        corners[Int(slice)]
    }

    func contact(_ index: Int) -> Float {
        heights[heights.count - consonantCount + index]
    }

    func travel(_ position: Float, base: UInt32) -> SIMD2<Float> {
        let offset = Int(base - LivePortraitLayout.lipOpenBase)
        let first = min(offset == 0 ? 9 : 7, Int(position))
        let lower: Float = first == 0 ? 0 : heights[offset + first]
        let delta = heights[offset + first + 1] - lower
        return SIMD2(lower + delta * (position - Float(first)), delta)
    }

    // A small patch around each commissure moves both horizontally and
    // vertically. Match it to the neutral pose in mouth-aligned coordinates.
    // The search is wider inwards, where rounding draws the corners together.
    private static func corner(_ samples: [SIMD2<Float>], slice: Int, side: Int,
                               line: SIMD4<Float>) -> SIMD2<Float> {
        let centre = 26 * 128 + 64 + side * 45
        let target = slice * patchSize + centre
        func error(_ x: Int, _ y: Int) -> Float {
            var cost = Float(x * x + y * y) * 0.00055
            for row in stride(from: -6, through: 8, by: 2) {
                for col in stride(from: -7, through: 7, by: 2) {
                    let i = row * 128 + col
                    let delta = samples[centre + i] - samples[target + i + y * 128 + x]
                    cost += min(0.06, simd_length_squared(delta))
                }
            }
            return cost
        }
        let resting = error(0, 0)
        guard resting > 0.004 else { return .zero }
        var best = resting, dx = 0, dy = 0
        for y in -8...10 {
            for inward in -6...14 {
                let x = -side * inward
                let cost = error(x, y)
                if cost < best { best = cost; dx = x; dy = y }
            }
        }
        // Fit the minimum to subpixel precision to keep consecutive steps
        // smooth. Suppress ambiguous matches on flat skin or heavy shadows.
        func fine(_ a: Float, _ b: Float) -> Float {
            min(0.5, max(-0.5, (a - b) / max(0.0001, 2 * (a + b - 2 * best))))
        }
        let x = Float(dx) + fine(error(dx - 1, dy), error(dx + 1, dy))
        let y = Float(dy) + fine(error(dx, dy - 1), error(dx, dy + 1))
        let confidence = min(1, (resting - best) / (0.25 * resting))
        let axis = SIMD2(line.z, line.w)
        return (axis * (x * 0.0105) + SIMD2(-axis.y, axis.x) * (y * 0.01)) * (0.85 * confidence)
    }

    // Follow the lower lip's colour and the shadow under it. Fit nine
    // independent profiles so one glint, tooth or dimple cannot set the jaw.
    private static func displacement(_ samples: [SIMD2<Float>], slice: Int, expected: Float) -> Float {
        let centre = Int((expected * 100).rounded())
        let radius = max(5, min(12, 4 + abs(centre) / 2))
        var shifts = [Float]()
        for x in 0..<9 {
            let source = 26 * 128 + 64 + (x - 4) * 4
            let target = slice * patchSize + source
            var best = Float.infinity, match = centre
            for d in (centre - radius)...(centre + radius) {
                var cost = Float((d - centre) * (d - centre)) * 0.0006
                for y in 5...24 {
                    let delta = samples[source + y * 128] - samples[target + (y + d) * 128]
                    cost += min(0.035, simd_length_squared(delta))
                }
                if cost < best { best = cost; match = d }
            }
            shifts.append(Float(match) / 100)
        }
        shifts.sort()
        let measured = (shifts[3] + shifts[4] + shifts[5]) / 3
        let confidence = max(0, 1 - 10 * (shifts[6] - shifts[2]))
        return expected + (measured - expected) * (0.85 * confidence)
    }

    private static let patchSize = 128 * 96

    // Sample one small patch per pose. No full-frame readback or work
    // on the drawing thread. Coordinates follow the tilted mouth axis.
    private static func profiles(_ frames: MTLTexture, _ queue: MTLCommandQueue,
                                 _ line: SIMD4<Float>, _ slices: [UInt32]) -> [SIMD2<Float>]? {
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void lipProfiles(texture2d_array<float> frames [[texture(0)]],
                                constant float4 &line [[buffer(0)]],
                                constant uint *slices [[buffer(1)]],
                                device float2 *out [[buffer(2)]],
                                uint i [[thread_position_in_grid]]) {
            constexpr sampler s(filter::linear, address::clamp_to_edge);
            float x = (float(i % 128) - 64.0f) * 0.0105f;
            float y = (float((i / 128) % 96) - 26.0f) * 0.01f;
            float2 uv = line.xy + x * line.zw + y * float2(-line.w, line.z);
            float3 c = frames.sample(s, uv, slices[i / \(patchSize)], level(0)).rgb;
            out[i] = float2(dot(c, float3(0.299f,0.587f,0.114f)), 1.5f * (c.r - c.g));
        }
        """
        let device = frames.device
        let count = slices.count * patchSize
        guard let library = try? device.makeLibrary(source: source, options: nil),
              let function = library.makeFunction(name: "lipProfiles"),
              let pipeline = try? device.makeComputePipelineState(function: function),
              let output = device.makeBuffer(length: count * MemoryLayout<SIMD2<Float>>.stride, options: .storageModeShared),
              let command = queue.makeCommandBuffer(), let encoder = command.makeComputeCommandEncoder() else { return nil }
        var axis = line
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(frames, index: 0)
        encoder.setBytes(&axis, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        slices.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 1) }
        encoder.setBuffer(output, offset: 0, index: 2)
        encoder.dispatchThreads(MTLSize(width: count, height: 1, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: pipeline.threadExecutionWidth, height: 1, depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return nil }
        return withExtendedLifetime(output) {
            Array(UnsafeBufferPointer(start: output.contents().assumingMemoryBound(to: SIMD2<Float>.self), count: count))
        }
    }

    // MARK: - Vision-Measured Reaction Mouth Anchors (for pixel-locked live speech on baked emotions)

    static let speechBakedReactions: [LivePortraitReaction] = [
        .smile, .coySmile, .shySmile, .wink, .winkRight,
        .curious, .dreamy, .flustered, .skeptical, .stifledLaugh,
        .sly, .pout, .eyeRoll, .thinking, .stern, .angry,
        .smirk, .annoyed, .plead, .sad
    ]
    // 1-based reaction frame indices sampled across the 52-frame cycle (0 and 53 are neutral).
    private static let sampleKeyFrames: [Int] = [0, 2, 6, 12, 19, 26, 33, 40, 46, 50, 53]

    func reactionMouth(for mood: LivePortraitReaction, progress u: Float, fallback: SIMD4<Float>) -> SIMD4<Float> {
        guard let keys = reactionMouths[mood.rawValue], keys.count == Self.sampleKeyFrames.count else { return fallback }
        let frame = min(53, max(0, u * 53.0))
        for i in 0..<(Self.sampleKeyFrames.count - 1) {
            let a = Float(Self.sampleKeyFrames[i])
            let b = Float(Self.sampleKeyFrames[i + 1])
            if frame <= b {
                let t = (frame - a) / max(1, b - a)
                return keys[i] * (1 - t) + keys[i + 1] * t
            }
        }
        return keys.last ?? fallback
    }

    private struct ReactionMouthCache: Codable {
        let version: Int?
        let packSize: Int64
        let packMtime: TimeInterval
        let mouths: [String: [[Float]]]
    }

    private static let reactionMouthCacheVersion = 2

    private static func loadOrMeasureReactionMouths(
        frames: MTLTexture,
        queue: MTLCommandQueue,
        neutralLine: SIMD4<Float>,
        packURL: URL
    ) -> [Int: [SIMD4<Float>]] {
        guard frames.arrayLength >= LivePortraitLayout.totalSlices,
              simd_length(neutralLine.highHalf) > 0.01 else { return [:] }
        let attrs = try? FileManager.default.attributesOfItem(atPath: packURL.path)
        let packSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let packMtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let cacheURL = packURL.appendingPathExtension("rxmouth.json")
        if let raw = try? Data(contentsOf: cacheURL),
           let cached = try? JSONDecoder().decode(ReactionMouthCache.self, from: raw),
           cached.version == reactionMouthCacheVersion,
           cached.packSize == packSize, abs(cached.packMtime - packMtime) < 1.0 {
            var out: [Int: [SIMD4<Float>]] = [:]
            for (k, arr) in cached.mouths {
                if let id = Int(k), arr.count == sampleKeyFrames.count {
                    out[id] = arr.map { SIMD4<Float>($0[0], $0[1], $0[2], $0[3]) }
                }
            }
            if out.count == speechBakedReactions.count { return out }
        }

        // Batch-downsample neutralSlice (index 0) + 9 interior keyframes per speech-compatible emotion
        // through the exact same 256x256 GPU+Vision pipeline so relative deltas have zero baseline bias.
        let interiorFrames = sampleKeyFrames.dropFirst().dropLast()
        var sliceList: [UInt32] = [LivePortraitLayout.neutralSlice]
        var mapping: [(moodId: Int, keyIdx: Int)] = []
        for mood in speechBakedReactions {
            guard let cycleIdx = LivePortraitLayout.cycles.firstIndex(of: mood) else { continue }
            let base = LivePortraitLayout.speechSlices + cycleIdx * LivePortraitLayout.reactionSteps
            for (offset, f) in interiorFrames.enumerated() {
                sliceList.append(UInt32(base + f - 1))
                mapping.append((mood.rawValue, offset + 1))
            }
        }
        guard sliceList.count > 1 else { return [:] }

        let dim = 256
        let pixelsPerImg = dim * dim
        let bytesPerImg = pixelsPerImg * 4
        let metalSrc = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void rxDown256(texture2d_array<float> frames [[texture(0)]],
                              constant uint *slices [[buffer(0)]],
                              device uchar4 *out [[buffer(1)]],
                              uint3 gid [[thread_position_in_grid]]) {
            if (gid.x >= \(dim) || gid.y >= \(dim)) return;
            constexpr sampler s(filter::linear, address::clamp_to_edge);
            float2 uv = (float2(gid.xy) + 0.5f) / float(\(dim));
            float3 c = clamp(frames.sample(s, uv, slices[gid.z], level(0)).rgb, 0.0f, 1.0f);
            out[gid.z * \(pixelsPerImg) + gid.y * \(dim) + gid.x] = uchar4(
                uchar(c.r * 255.0f + 0.5f), uchar(c.g * 255.0f + 0.5f), uchar(c.b * 255.0f + 0.5f), 255);
        }
        """
        let dev = frames.device
        guard let lib = try? dev.makeLibrary(source: metalSrc, options: nil),
              let fn = lib.makeFunction(name: "rxDown256"),
              let pso = try? dev.makeComputePipelineState(function: fn),
              let outBuf = dev.makeBuffer(length: sliceList.count * bytesPerImg, options: .storageModeShared),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else { return [:] }
        enc.setComputePipelineState(pso)
        enc.setTexture(frames, index: 0)
        sliceList.withUnsafeBytes { enc.setBytes($0.baseAddress!, length: $0.count, index: 0) }
        enc.setBuffer(outBuf, offset: 0, index: 1)
        enc.dispatchThreads(MTLSize(width: dim, height: dim, depth: sliceList.count),
                            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        guard cmd.status == .completed else { return [:] }

        let cs = CGColorSpaceCreateDeviceRGB()
        let bmp = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        let basePtr = outBuf.contents()
        var rawLines = [SIMD4<Float>](repeating: .zero, count: sliceList.count)

        DispatchQueue.concurrentPerform(iterations: sliceList.count) { idx in
            autoreleasepool {
                let d = Data(bytesNoCopy: basePtr.advanced(by: idx * bytesPerImg), count: bytesPerImg, deallocator: .none)
                guard let prov = CGDataProvider(data: d as CFData),
                      let cg = CGImage(width: dim, height: dim, bitsPerComponent: 8, bitsPerPixel: 32,
                                       bytesPerRow: dim * 4, space: cs, bitmapInfo: bmp,
                                       provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
                let art = LivePortraitArticulation(source: cg)
                if simd_length(art.lipLine.highHalf) > 0.03 {
                    rawLines[idx] = art.lipLine
                }
            }
        }

        let n256 = simd_length(rawLines[0].highHalf) > 0.03 ? rawLines[0] : neutralLine
        let n256Len = max(0.01, simd_length(n256.highHalf))
        let n256Ang = atan2(n256.w, n256.z)
        let neutralLen = simd_length(neutralLine.highHalf)
        let neutralAng = atan2(neutralLine.w, neutralLine.z)

        var result: [Int: [SIMD4<Float>]] = [:]
        for mood in speechBakedReactions {
            result[mood.rawValue] = Array(repeating: neutralLine, count: sampleKeyFrames.count)
        }
        for (i, map) in mapping.enumerated() {
            let m = rawLines[i + 1]
            let mLen = simd_length(m.highHalf)
            guard mLen > 0.03 else { continue }
            var dAng = atan2(m.w, m.z) - n256Ang
            while dAng > .pi { dAng -= 2 * .pi }
            while dAng < -.pi { dAng += 2 * .pi }
            let ang = neutralAng + dAng
            // Preserve true 3D foreshortening on turned heads while preventing wide smiles from stretching speech.
            let ratio = min(1.06, max(0.84, mLen / n256Len))
            let len = neutralLen * ratio
            let pos = neutralLine.lowHalf + (m.lowHalf - n256.lowHalf)
            result[map.moodId]?[map.keyIdx] = SIMD4(pos.x, pos.y, cos(ang) * len, sin(ang) * len)
        }

        var serializable: [String: [[Float]]] = [:]
        for (k, arr) in result {
            serializable[String(k)] = arr.map { [$0.x, $0.y, $0.z, $0.w] }
        }
        let cache = ReactionMouthCache(version: reactionMouthCacheVersion, packSize: packSize, packMtime: packMtime, mouths: serializable)
        if let encoded = try? JSONEncoder().encode(cache) {
            try? encoded.write(to: cacheURL, options: .atomic)
        }
        return result
    }
}
