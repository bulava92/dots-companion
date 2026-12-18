import Foundation
import Metal
import Vision
import ImageIO
import CoreGraphics
import simd

// MARK: - Pack Binary Storage (.dotsportrait v3: 11x7 Opaque ASTC 4x4 + 128x128 rg8Snorm Bidirectional Optical Flow + fgMasks + hairMask)

final class LivePortraitReactionStream: @unchecked Sendable {
    let texture: MTLTexture
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let fileURL: URL
    private let framesOffset: Int
    private let frameBytes: Int
    private let bytesPerRow: Int
    private let ioQueue = DispatchQueue(label: "guru.shd.dots.liveportrait.reaction-stream", qos: .userInitiated)

    // Accessed only on main thread (from LivePortraitMTKView.draw / previewReaction)
    private var loadedCycle: Int? = nil
    private var loadingCycle: Int? = nil
    private var generation: UInt64 = 0

    init?(
        device: MTLDevice,
        queue: MTLCommandQueue,
        fileURL: URL,
        framesOffset: Int,
        frameBytes: Int,
        isASTC: Bool
    ) {
        let desc = MTLTextureDescriptor()
        desc.textureType = .type2DArray
        desc.pixelFormat = isASTC ? .astc_4x4_ldr : .rgba8Unorm
        desc.width = 512
        desc.height = 512
        desc.arrayLength = LivePortraitLayout.reactionSteps
        desc.usage = [.shaderRead]
        desc.storageMode = .private
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        self.texture = tex
        self.device = device
        self.queue = queue
        self.fileURL = fileURL
        self.framesOffset = framesOffset
        self.frameBytes = frameBytes
        self.bytesPerRow = isASTC ? (128 * 16) : (512 * 4)
    }

    @MainActor
    func ensureLoaded(_ cycleIndex: Int, allowUpload: Bool) -> Bool {
        guard cycleIndex >= 0, cycleIndex < LivePortraitLayout.cycles.count else { return false }
        if loadedCycle == cycleIndex { return true }
        guard allowUpload else { return false }
        if loadingCycle == cycleIndex { return false }

        loadingCycle = cycleIndex
        generation &+= 1
        let gen = generation
        let steps = LivePortraitLayout.reactionSteps
        let totalBytes = steps * frameBytes
        let byteOffset = off_t(framesOffset + (LivePortraitLayout.speechSlices + cycleIndex * steps) * frameBytes)
        let url = fileURL
        let device = self.device
        let queue = self.queue
        let dst = self.texture
        let frameBytes = self.frameBytes
        let bytesPerRow = self.bytesPerRow

        ioQueue.async { [weak self] in
            let fd = open(url.path, O_RDONLY)
            guard fd >= 0 else {
                DispatchQueue.main.async {
                    guard let self, self.generation == gen else { return }
                    self.loadingCycle = nil
                }
                return
            }
            defer { close(fd) }
            guard let stBuf = device.makeBuffer(length: totalBytes, options: .storageModeShared) else {
                DispatchQueue.main.async {
                    guard let self, self.generation == gen else { return }
                    self.loadingCycle = nil
                }
                return
            }
            let ptr = stBuf.contents()
            var copied = 0
            while copied < totalBytes {
                let n = pread(fd, ptr.advanced(by: copied), totalBytes - copied, byteOffset + off_t(copied))
                if n <= 0 { break }
                copied += n
            }
            guard copied == totalBytes,
                  let cmd = queue.makeCommandBuffer(),
                  let blit = cmd.makeBlitCommandEncoder() else {
                DispatchQueue.main.async {
                    guard let self, self.generation == gen else { return }
                    self.loadingCycle = nil
                }
                return
            }
            for j in 0..<steps {
                blit.copy(
                    from: stBuf, sourceOffset: j * frameBytes,
                    sourceBytesPerRow: bytesPerRow, sourceBytesPerImage: frameBytes,
                    sourceSize: MTLSize(width: 512, height: 512, depth: 1),
                    to: dst, destinationSlice: j, destinationLevel: 0,
                    destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                )
            }
            blit.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                self.loadedCycle = cycleIndex
                self.loadingCycle = nil
            }
        }
        return false
    }
}

enum LivePortraitPackIO {
    // Header (44 bytes):
    // [0..3]   magic "DP03"
    // [4..7]   sliceCount (UInt32: 297, 300 or 303 with consonants, 453 with reactions)
    // [8..11]  pixelFormatFlag (0 = RGBA8 512x512, 1 = ASTC 4x4 512x512 opaque top-down)
    // [12..15] frameByteSize (UInt32: 1048576 for RGBA8, 262144 for ASTC 4x4)
    // [16..31] rimColor (4 x Float32)
    // [32..35] hairMaskSize (UInt32: 256)
    // [36..39] fgMaskSize (UInt32: 128)
    // [40..43] flowSliceCount (UInt32: 272)
    private static let magic: UInt32 = 0x33305044 // "DP03" little-endian
    private static let headerSize = 44
    private static let astcSliceBytes = 128 * 128 * 16 // 262,144 bytes
    private static let rgbaSliceBytes = 512 * 512 * 4  // 1,048,576 bytes
    static let fgMaskDim = 128
    static let fgMaskSliceBytes = fgMaskDim * fgMaskDim // 16,384 bytes
    static let flowDim = 128
    static let flowSliceBytes = flowDim * flowDim * 2   // 32,768 bytes (rg8Snorm)
    static let flowMaxPx: Float = 24.0

    private static let warpMetalSource = """
    #include <metal_stdlib>
    using namespace metal;
    kernel void lpWarpBackRGBA(
        texture2d<float, access::sample> dstImg [[texture(0)]],
        device const float2 *flowPx [[buffer(0)]],
        device uchar4 *outRGBA [[buffer(1)]],
        constant float &gain [[buffer(2)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= 512 || gid.y >= 512) return;
        constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
        float2 v = flowPx[gid.y * 512 + gid.x] * gain;
        float2 uv = (float2(gid) + 0.5f + v) / 512.0f;
        float4 c = clamp(dstImg.sample(s, uv), 0.0f, 1.0f);
        outRGBA[gid.y * 512 + gid.x] = uchar4(
            uchar(c.r * 255.0f + 0.5f),
            uchar(c.g * 255.0f + 0.5f),
            uchar(c.b * 255.0f + 0.5f),
            255
        );
    }
    """

    static func encodeASTC4x4(rgbaBytes: [UInt8]) -> Data? {
        // Khronos .astc / ImageIO stores ASTC blocks bottom-up (OpenGL origin), while Metal expects top-down.
        // Flip rows vertically before encoding and use noneSkipLast so all 128 bits/block go to clean RGB.
        let rowBytes = 512 * 4
        var flipped = [UInt8](repeating: 255, count: rgbaSliceBytes)
        rgbaBytes.withUnsafeBytes { srcRaw in
            flipped.withUnsafeMutableBytes { dstRaw in
                guard let src = srcRaw.baseAddress, let dst = dstRaw.baseAddress else { return }
                for y in 0..<512 {
                    memcpy(dst.advanced(by: y * rowBytes), src.advanced(by: (511 - y) * rowBytes), rowBytes)
                }
            }
        }
        guard let prov = CGDataProvider(data: Data(flipped) as CFData),
              let cg = CGImage(
                  width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                  provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, "org.khronos.astc" as CFString, 1, nil) else { return nil }
        let opts: [CFString: Any]
        if #available(macOS 26.0, *) {
            opts = [kCGImagePropertyASTCBlockSize: kCGImagePropertyASTCBlockSize4x4]
        } else {
            opts = ["kCGImagePropertyASTCBlockSize" as CFString: 0x44]
        }
        CGImageDestinationAddImage(dest, cg, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest), out.length == astcSliceBytes + 16 else { return nil }
        return Data(bytes: out.bytes.advanced(by: 16), count: astcSliceBytes)
    }

    // MARK: - 2-Pass Over-Relaxed Bidirectional Optical Flow Baker (GPU warp + 3-way concurrent Vision)

    static func bakeGridOpticalFlows(
        device: MTLDevice,
        queue: MTLCommandQueue,
        gridRGBA: [[UInt8]],
        rows: Int,
        cols: Int,
        onProgress: @escaping (Double) -> Void
    ) -> [Data] {
        // Build ordered directed edge list matching LivePortraitLayout:
        // [0 ..< rows*(cols-1)*2]: horizontal (r,c)->(r,c+1) and (r,c+1)->(r,c)
        // [vFlowBase ..< total]:   vertical   (r,c)->(r+1,c) and (r+1,c)->(r,c)
        var edges = [(Int, Int)]()
        edges.reserveCapacity(LivePortraitLayout.totalFlowSlices)
        for r in 0..<rows {
            for c in 0..<(cols - 1) {
                let a = r * cols + c, b = r * cols + c + 1
                edges.append((a, b))
                edges.append((b, a))
            }
        }
        for r in 0..<(rows - 1) {
            for c in 0..<cols {
                let a = r * cols + c, b = (r + 1) * cols + c
                edges.append((a, b))
                edges.append((b, a))
            }
        }

        // Pre-wrap CGImages for all 77 grid frames once
        let cs = CGColorSpaceCreateDeviceRGB()
        let bmp = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        let cgImages: [CGImage] = gridRGBA.map { bytes in
            let prov = CGDataProvider(data: Data(bytes) as CFData)!
            return CGImage(
                width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 512 * 4,
                space: cs, bitmapInfo: bmp, provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent
            )!
        }

        // Compile GPU warp kernel once + allocate 3 worker scratch pools for lock-free concurrent baking
        let warpPSO: MTLComputePipelineState? = {
            guard let lib = try? device.makeLibrary(source: warpMetalSource, options: nil),
                  let fn = lib.makeFunction(name: "lpWarpBackRGBA") else { return nil }
            return try? device.makeComputePipelineState(function: fn)
        }()

        final class WorkerScratch {
            let srcTex: MTLTexture
            let flowBuf: MTLBuffer
            let outBuf: MTLBuffer
            var warpedRGBA: [UInt8]
            init?(device: MTLDevice) {
                let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 512, height: 512, mipmapped: false)
                td.usage = [.shaderRead]
                td.storageMode = .shared
                guard let tex = device.makeTexture(descriptor: td),
                      let fb = device.makeBuffer(length: 512 * 512 * 8, options: .storageModeShared),
                      let ob = device.makeBuffer(length: 512 * 512 * 4, options: .storageModeShared) else { return nil }
                self.srcTex = tex
                self.flowBuf = fb
                self.outBuf = ob
                self.warpedRGBA = [UInt8](repeating: 255, count: 512 * 512 * 4)
            }
        }

        let workerCount = 3
        let poolLock = NSLock()
        var pool = (0..<workerCount).compactMap { _ in WorkerScratch(device: device) }
        let sem = DispatchSemaphore(value: max(1, pool.count))

        func acquireWorker() -> WorkerScratch? {
            sem.wait()
            poolLock.lock()
            let w = pool.popLast()
            poolLock.unlock()
            return w
        }
        func releaseWorker(_ w: WorkerScratch?) {
            if let w {
                poolLock.lock()
                pool.append(w)
                poolLock.unlock()
            }
            sem.signal()
        }

        func runVisionFlow(src: CGImage, dst: CGImage, into dstBuf: UnsafeMutablePointer<SIMD2<Float>>) -> Bool {
            let req = VNGenerateOpticalFlowRequest(targetedCGImage: dst, options: [:])
            req.computationAccuracy = .high
            req.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
            let handler = VNImageRequestHandler(cgImage: src, options: [:])
            guard (try? handler.perform([req])) != nil, let pb = req.results?.first?.pixelBuffer else { return false }
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
            let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
            let bpr = CVPixelBufferGetBytesPerRow(pb)
            guard w == 512, h == 512, let base = CVPixelBufferGetBaseAddress(pb) else { return false }
            for y in 0..<512 {
                memcpy(dstBuf.advanced(by: y * 512), base.advanced(by: y * bpr), 512 * 8)
            }
            return true
        }

        var results = [Data](repeating: Data(count: flowSliceBytes), count: edges.count)
        let doneLock = NSLock()
        var doneCount = 0
        let gain0: Float = 1.80
        let gain1: Float = 1.50
        let invMax = 127.0 / flowMaxPx

        DispatchQueue.concurrentPerform(iterations: edges.count) { idx in
            let worker = acquireWorker()
            defer { releaseWorker(worker) }
            autoreleasepool {
                let (srcIdx, dstIdx) = edges[idx]
                let srcCG = cgImages[srcIdx]
                let dstCG = cgImages[dstIdx]
                guard let w = worker, let pso = warpPSO else { return }

                let fPtr = w.flowBuf.contents().assumingMemoryBound(to: SIMD2<Float>.self)
                guard runVisionFlow(src: srcCG, dst: dstCG, into: fPtr) else { return }

                // GPU warp dstRGBA back toward src using over-relaxed pass-1 flow (0.15 ms)
                gridRGBA[dstIdx].withUnsafeBytes { raw in
                    w.srcTex.replace(region: MTLRegionMake2D(0, 0, 512, 512), mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: 512 * 4)
                }
                var g0 = gain0
                if let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() {
                    enc.setComputePipelineState(pso)
                    enc.setTexture(w.srcTex, index: 0)
                    enc.setBuffer(w.flowBuf, offset: 0, index: 0)
                    enc.setBuffer(w.outBuf, offset: 0, index: 1)
                    enc.setBytes(&g0, length: 4, index: 2)
                    enc.dispatchThreads(MTLSize(width: 512, height: 512, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
                    enc.endEncoding()
                    cmd.commit()
                    cmd.waitUntilCompleted()
                }
                memcpy(&w.warpedRGBA, w.outBuf.contents(), 512 * 512 * 4)

                // Keep pass-1 scaled flow, then run pass-2 residual flow against warpedDst
                var accum = [SIMD2<Float>](repeating: .zero, count: 512 * 512)
                for k in 0..<(512 * 512) { accum[k] = fPtr[k] * gain0 }

                if let prov = CGDataProvider(data: Data(w.warpedRGBA) as CFData),
                   let warpedCG = CGImage(
                       width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 512 * 4,
                       space: cs, bitmapInfo: bmp, provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent
                   ),
                   runVisionFlow(src: srcCG, dst: warpedCG, into: fPtr) {
                    for k in 0..<(512 * 512) { accum[k] += fPtr[k] * gain1 }
                }

                // 4x4 box-downsample 512x512 -> 128x128 & quantize to signed Int8 RG (rg8Snorm)
                var qBytes = [UInt8](repeating: 0, count: flowSliceBytes)
                for by in 0..<flowDim {
                    let y0 = by * 4
                    for bx in 0..<flowDim {
                        let x0 = bx * 4
                        var sum = SIMD2<Float>(0, 0)
                        for dy in 0..<4 {
                            let row = (y0 + dy) * 512 + x0
                            sum += accum[row] + accum[row + 1] + accum[row + 2] + accum[row + 3]
                        }
                        let avg = sum * (1.0 / 16.0)
                        let qx = Int8(max(-127, min(127, Int(round(avg.x * invMax)))))
                        let qy = Int8(max(-127, min(127, Int(round(avg.y * invMax)))))
                        let o = (by * flowDim + bx) * 2
                        qBytes[o] = UInt8(bitPattern: qx)
                        qBytes[o + 1] = UInt8(bitPattern: qy)
                    }
                }
                let data = Data(qBytes)
                doneLock.lock()
                results[idx] = data
                doneCount += 1
                let cur = doneCount
                doneLock.unlock()
                if cur % 16 == 0 || cur == edges.count {
                    onProgress(Double(cur) / Double(edges.count))
                }
            }
        }
        return results
    }

    static func savePack(
        url: URL,
        useASTC: Bool,
        slicePayloads: [Data],
        fgMaskPayloads: [Data],
        flowPayloads: [Data],
        poseEyes: [[LivePortraitEyePoseBox]],
        hairMaskBytes: [UInt8],
        rimColor: SIMD4<Float>
    ) throws -> Int64 {
        let frameSize = UInt32(useASTC ? astcSliceBytes : rgbaSliceBytes)
        var data = Data()
        data.reserveCapacity(
            headerSize
            + LivePortraitLayout.gridCount * MemoryLayout<LivePortraitEyePoseBox>.stride
            + hairMaskBytes.count
            + fgMaskPayloads.count * fgMaskSliceBytes
            + flowPayloads.count * flowSliceBytes
            + slicePayloads.count * Int(frameSize)
        )

        func appendU32(_ v: UInt32) { var x = v; data.append(Data(bytes: &x, count: 4)) }
        func appendF32(_ v: Float) { var x = v; data.append(Data(bytes: &x, count: 4)) }

        appendU32(magic)
        appendU32(UInt32(slicePayloads.count))
        appendU32(useASTC ? 1 : 0)
        appendU32(frameSize)
        appendF32(rimColor.x); appendF32(rimColor.y); appendF32(rimColor.z); appendF32(rimColor.w)
        appendU32(256)
        appendU32(UInt32(fgMaskDim))
        appendU32(UInt32(flowPayloads.count))

        for var e in poseEyes.flatMap({ $0 }) {
            data.append(Data(bytes: &e, count: MemoryLayout<LivePortraitEyePoseBox>.stride))
        }
        data.append(contentsOf: hairMaskBytes)
        for m in fgMaskPayloads {
            data.append(m)
        }
        for fl in flowPayloads {
            data.append(fl)
        }
        for p in slicePayloads {
            data.append(p)
        }
        try data.write(to: url, options: .atomic)
        return Int64(data.count)
    }

    static func loadPack(
        device: MTLDevice,
        queue: MTLCommandQueue,
        url: URL, thumbURL: URL,
        id: String,
        name: String
    ) -> LivePortraitPack? {
        autoreleasepool {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  data.count > headerSize else { return nil }
            let fileMagic = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) }
            guard fileMagic == magic else { return nil }
            let sliceCount = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) })
            let fmtFlag = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self) }
            let frameBytes = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 12, as: UInt32.self) })
            let rim = SIMD4<Float>(
                data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 16, as: Float.self) },
                data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 20, as: Float.self) },
                data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 24, as: Float.self) },
                data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 28, as: Float.self) }
            )
            let hairDim = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 32, as: UInt32.self) })
            let fgDim = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 36, as: UInt32.self) })
            let flowCount = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 40, as: UInt32.self) })
            let isASTC = (fmtFlag == 1)
            if isASTC && !device.supportsFamily(.apple2) { return nil }
            guard sliceCount == LivePortraitLayout.totalSlices,
                  hairDim == 256,
                  fgDim == fgMaskDim,
                  flowCount == LivePortraitLayout.totalFlowSlices else { return nil }

            let eyeStride = MemoryLayout<LivePortraitEyePoseBox>.stride
            let eyesBytes = LivePortraitLayout.gridCount * eyeStride
            let hairBytes = hairDim * hairDim
            let fgOffset = headerSize + eyesBytes + hairBytes
            let fgTotalBytes = sliceCount * fgMaskSliceBytes
            let flowOffset = fgOffset + fgTotalBytes
            let flowTotalBytes = flowCount * flowSliceBytes
            let framesOffset = flowOffset + flowTotalBytes
            guard data.count == framesOffset + sliceCount * frameBytes else { return nil }

            var eyes = [[LivePortraitEyePoseBox]]()
            eyes.reserveCapacity(LivePortraitLayout.gridRows)
            data.withUnsafeBytes { raw in
                for r in 0..<LivePortraitLayout.gridRows {
                    var row = [LivePortraitEyePoseBox]()
                    row.reserveCapacity(LivePortraitLayout.gridCols)
                    for c in 0..<LivePortraitLayout.gridCols {
                        let idx = r * LivePortraitLayout.gridCols + c
                        row.append(raw.loadUnaligned(fromByteOffset: headerSize + idx * eyeStride, as: LivePortraitEyePoseBox.self))
                    }
                    eyes.append(row)
                }
            }
            eyes = smoothPoseEyes(eyes)

            // Upload 256x256 R8 hairMask texture
            let hairDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 256, height: 256, mipmapped: false)
            hairDesc.usage = [.shaderRead]
            hairDesc.storageMode = .shared
            guard let hairTex = device.makeTexture(descriptor: hairDesc) else { return nil }
            data.withUnsafeBytes { raw in
                hairTex.replace(region: MTLRegionMake2D(0, 0, 256, 256), mipmapLevel: 0,
                                withBytes: raw.baseAddress!.advanced(by: headerSize + eyesBytes), bytesPerRow: 256)
            }

            // Upload only base slices (11x7 grid + visemes + blinks = 127 slices).
            // The 31 baked emotions (1612 slices = ~450 MB) stream on demand into a
            // single reusable 52-slice GPU texture via LivePortraitReactionStream.
            let baseSliceCount = LivePortraitLayout.speechSlices
            let baseFgTotalBytes = baseSliceCount * fgMaskSliceBytes

            // Upload 128x128 R8 fgMasks array (~2 MB GPU-private)
            let fgDesc = MTLTextureDescriptor()
            fgDesc.textureType = .type2DArray
            fgDesc.pixelFormat = .r8Unorm
            fgDesc.width = fgDim
            fgDesc.height = fgDim
            fgDesc.arrayLength = baseSliceCount
            fgDesc.usage = [.shaderRead]
            fgDesc.storageMode = .private
            guard let fgTex = device.makeTexture(descriptor: fgDesc),
                  let fgStBuf = device.makeBuffer(length: baseFgTotalBytes, options: .storageModeShared) else { return nil }
            _ = data.withUnsafeBytes { raw in
                memcpy(fgStBuf.contents(), raw.baseAddress!.advanced(by: fgOffset), baseFgTotalBytes)
            }
            if let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() {
                for sl in 0..<baseSliceCount {
                    blit.copy(
                        from: fgStBuf, sourceOffset: sl * fgMaskSliceBytes,
                        sourceBytesPerRow: fgDim, sourceBytesPerImage: fgMaskSliceBytes,
                        sourceSize: MTLSize(width: fgDim, height: fgDim, depth: 1),
                        to: fgTex, destinationSlice: sl, destinationLevel: 0,
                        destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                    )
                }
                blit.endEncoding()
                cmd.commit()
                cmd.waitUntilCompleted()
            }

            // Upload 128x128 rg8Snorm bidirectional Optical Flow array (~8.5 MB GPU-private)
            let flDesc = MTLTextureDescriptor()
            flDesc.textureType = .type2DArray
            flDesc.pixelFormat = .rg8Snorm
            flDesc.width = flowDim
            flDesc.height = flowDim
            flDesc.arrayLength = flowCount
            flDesc.usage = [.shaderRead]
            flDesc.storageMode = .private
            guard let flowTex = device.makeTexture(descriptor: flDesc),
                  let flStBuf = device.makeBuffer(length: flowTotalBytes, options: .storageModeShared) else { return nil }
            _ = data.withUnsafeBytes { raw in
                memcpy(flStBuf.contents(), raw.baseAddress!.advanced(by: flowOffset), flowTotalBytes)
            }
            if let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() {
                for sl in 0..<flowCount {
                    blit.copy(
                        from: flStBuf, sourceOffset: sl * flowSliceBytes,
                        sourceBytesPerRow: flowDim * 2, sourceBytesPerImage: flowSliceBytes,
                        sourceSize: MTLSize(width: flowDim, height: flowDim, depth: 1),
                        to: flowTex, destinationSlice: sl, destinationLevel: 0,
                        destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                    )
                }
                blit.endEncoding()
                cmd.commit()
                cmd.waitUntilCompleted()
            }

            // Blit base RGB slices into a single GPU-private 2D array (127 ASTC 4x4 slices = ~33 MB)
            let arrDesc = MTLTextureDescriptor()
            arrDesc.textureType = .type2DArray
            arrDesc.pixelFormat = isASTC ? .astc_4x4_ldr : .rgba8Unorm
            arrDesc.width = 512
            arrDesc.height = 512
            arrDesc.arrayLength = baseSliceCount
            arrDesc.usage = [.shaderRead]
            arrDesc.storageMode = .private
            guard let dst = device.makeTexture(descriptor: arrDesc) else { return nil }

            let batchSize = 32
            let bytesPerRow = isASTC ? (128 * 16) : (512 * 4)
            guard let stBuf = device.makeBuffer(length: batchSize * frameBytes, options: .storageModeShared) else { return nil }
            data.withUnsafeBytes { raw in
                let base = raw.baseAddress!.advanced(by: framesOffset)
                for start in stride(from: 0, to: baseSliceCount, by: batchSize) {
                    let cnt = min(batchSize, baseSliceCount - start)
                    memcpy(stBuf.contents(), base.advanced(by: start * frameBytes), cnt * frameBytes)
                    if let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() {
                        for j in 0..<cnt {
                            blit.copy(
                                from: stBuf, sourceOffset: j * frameBytes,
                                sourceBytesPerRow: bytesPerRow, sourceBytesPerImage: frameBytes,
                                sourceSize: MTLSize(width: 512, height: 512, depth: 1),
                                to: dst, destinationSlice: start + j, destinationLevel: 0,
                                destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                            )
                        }
                        blit.endEncoding()
                        cmd.commit()
                        cmd.waitUntilCompleted()
                    }
                }
            }
            guard let reactionStream = LivePortraitReactionStream(
                device: device, queue: queue, fileURL: url,
                framesOffset: framesOffset, frameBytes: frameBytes, isASTC: isASTC
            ) else { return nil }
            // The thumbnail is the processed centre pose in the same UV space
            // as every speech slice. Locate the mouth once on the loading queue.
            var lipLine = SIMD4<Float>.zero
            var sealCorrection: Float = 0
            if let source = CGImageSourceCreateWithURL(thumbURL as CFURL, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                let articulation = LivePortraitArticulation(source: image)
                lipLine = articulation.lipLine
                if sliceCount >= LivePortraitLayout.legacyConsonantSlices {
                    sealCorrection = articulation.sealCorrection(in: image)
                }
            }
            return LivePortraitPack(
                id: id, name: name, frames: dst, fgMasks: fgTex, flows: flowTex,
                hairMask: hairTex, reactionStream: reactionStream, poseEyes: eyes, rimColor: rim, isASTC: isASTC,
                lipLine: lipLine, mouthGrid: LivePortraitMouthGrid(lipLine, flows: flStBuf.contents(), size: flowDim), sealCorrection: sealCorrection,
                lipCalibration: LivePortraitLipCalibration(frames: dst, queue: queue, line: lipLine, packURL: url)
            )
        }
    }

    static func smoothPoseEyes(_ input: [[LivePortraitEyePoseBox]]) -> [[LivePortraitEyePoseBox]] {
        var eyes = input
        func extrapEye(_ a: LivePortraitEyePoseBox, _ b: LivePortraitEyePoseBox) -> LivePortraitEyePoseBox {
            LivePortraitEyePoseBox(
                leftCenter: a.leftCenter * 2 - b.leftCenter, leftRadius: a.leftRadius,
                rightCenter: a.rightCenter * 2 - b.rightCenter, rightRadius: a.rightRadius,
                eyeTilt: a.eyeTilt * 2 - b.eyeTilt
            )
        }
        func blendEye(_ m: LivePortraitEyePoseBox, _ e: LivePortraitEyePoseBox, _ w: Float) -> LivePortraitEyePoseBox {
            LivePortraitEyePoseBox(
                leftCenter: m.leftCenter * (1 - w) + e.leftCenter * w, leftRadius: m.leftRadius,
                rightCenter: m.rightCenter * (1 - w) + e.rightCenter * w, rightRadius: m.rightRadius,
                eyeTilt: m.eyeTilt * (1 - w) + e.eyeTilt * w
            )
        }
        let rows = LivePortraitLayout.gridRows, cols = LivePortraitLayout.gridCols
        for _ in 0..<2 {
            var sm = eyes
            for r in 1..<(rows - 1) {
                for c in 1..<(cols - 1) {
                    var lc = SIMD2<Float>(0, 0), rc = SIMD2<Float>(0, 0)
                    var lr = SIMD2<Float>(0, 0), rr = SIMD2<Float>(0, 0)
                    var tilt: Float = 0, wSum: Float = 0
                    for dr in -1...1 {
                        for dc in -1...1 {
                            let w: Float = (dr == 0 && dc == 0) ? 4.0 : ((dr == 0 || dc == 0) ? 2.0 : 1.0)
                            let e = eyes[r + dr][c + dc]
                            lc += e.leftCenter * w; rc += e.rightCenter * w
                            lr += e.leftRadius * w; rr += e.rightRadius * w
                            tilt += e.eyeTilt * w; wSum += w
                        }
                    }
                    sm[r][c] = LivePortraitEyePoseBox(leftCenter: lc / wSum, leftRadius: lr / wSum,
                                                      rightCenter: rc / wSum, rightRadius: rr / wSum,
                                                      eyeTilt: tilt / wSum)
                }
            }
            for r in 1..<(rows - 1) {
                sm[r][0] = blendEye(eyes[r][0], extrapEye(sm[r][1], sm[r][2]), 0.35)
                sm[r][cols - 1] = blendEye(eyes[r][cols - 1], extrapEye(sm[r][cols - 2], sm[r][cols - 3]), 0.35)
            }
            for c in 0..<cols {
                sm[0][c] = blendEye(eyes[0][c], extrapEye(sm[1][c], sm[2][c]), 0.35)
                sm[rows - 1][c] = blendEye(eyes[rows - 1][c], extrapEye(sm[rows - 2][c], sm[rows - 3][c]), 0.35)
            }
            eyes = sm
        }
        return eyes
    }
}
