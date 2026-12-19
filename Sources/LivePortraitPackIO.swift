import Foundation
@preconcurrency import Metal
import Vision
import ImageIO
import CoreGraphics
import simd

// MARK: - Pack Binary Storage (.dotsportrait v3: 11x7 Opaque ASTC 4x4 + 128x128 rg8Snorm Bidirectional Optical Flow + fgMasks + hairMask)

final class LivePortraitReactionStream: @unchecked Sendable {
    var texture: MTLTexture { slots[activeSlot] }
    var flowTexture: MTLTexture? { flowSlots?[activeSlot] }
    var hasFlows: Bool { flowSlots != nil }
    let cycleCount: Int
    private let slots: [MTLTexture]
    private let stagingBuffer: MTLBuffer
    private let flowSlots: [MTLTexture]?
    private let flowStagingBuffer: MTLBuffer?
    private let queue: MTLCommandQueue
    private let mappedPtr: UnsafeMutableRawPointer
    private let mappedSize: Int
    private let framesOffset: Int
    private let frameBytes: Int
    private let bytesPerRow: Int
    private let reactionFlowsOffset: Int?
    private let ioQueue = DispatchQueue(label: "guru.shd.dots.liveportrait.reaction-stream", qos: .userInitiated)

    enum LoadState { case ready, loading, failed }

    // Accessed only on main thread (from LivePortraitMTKView.draw / previewReaction)
    private var slotCycle: [Int?] = [nil, nil]
    private var activeSlot = 0
    private var loadingCycle: Int? = nil
    private var generation: UInt64 = 0
    private var failedAttempts: [Int: Int] = [:]
    private static let maxAttempts = 2

    init?(
        device: MTLDevice,
        queue: MTLCommandQueue,
        fileURL: URL,
        framesOffset: Int,
        frameBytes: Int,
        isASTC: Bool,
        cycleCount: Int = LivePortraitLayout.cycles.count,
        reactionFlowsOffset: Int? = nil
    ) {
        let steps = LivePortraitLayout.reactionSteps
        let totalSlices = LivePortraitLayout.speechSlices + cycleCount * steps
        guard framesOffset >= 0, frameBytes > 0, steps > 0, cycleCount > 0 else { return nil }
        let (slicesBytes, slicesOverflow) = totalSlices.multipliedReportingOverflow(by: frameBytes)
        let (requiredBytes, reqOverflow) = framesOffset.addingReportingOverflow(slicesBytes)
        guard !slicesOverflow, !reqOverflow else { return nil }

        let fd = open(fileURL.path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = Darwin.stat()
        guard fstat(fd, &st) == 0 else { return nil }
        let fileSize = Int(st.st_size)
        guard fileSize > 0, requiredBytes <= fileSize else { return nil }
        if let flowOff = reactionFlowsOffset {
            let (totalFlowBytes, flowMulOverflow) = cycleCount.multipliedReportingOverflow(by: LivePortraitPackIO.reactionFlowCycleBytes)
            let (flowEnd, flowAddOverflow) = flowOff.addingReportingOverflow(totalFlowBytes)
            guard flowOff >= 0, !flowMulOverflow, !flowAddOverflow, flowEnd <= fileSize else { return nil }
        }

        let flowSlots: [MTLTexture]?
        let flowStaging: MTLBuffer?
        if reactionFlowsOffset != nil {
            let fDesc = MTLTextureDescriptor()
            fDesc.textureType = .type2DArray
            fDesc.pixelFormat = .rg8Snorm
            fDesc.width = LivePortraitPackIO.reactionFlowDim
            fDesc.height = LivePortraitPackIO.reactionFlowDim
            fDesc.arrayLength = LivePortraitPackIO.reactionFlowSlicesPerCycle
            fDesc.usage = [.shaderRead]
            fDesc.storageMode = .private
            guard let fSlot0 = device.makeTexture(descriptor: fDesc),
                  let fSlot1 = device.makeTexture(descriptor: fDesc),
                  let fStaging = device.makeBuffer(length: LivePortraitPackIO.reactionFlowCycleBytes, options: .storageModeShared) else { return nil }
            flowSlots = [fSlot0, fSlot1]
            flowStaging = fStaging
        } else {
            flowSlots = nil
            flowStaging = nil
        }

        let desc = MTLTextureDescriptor()
        desc.textureType = .type2DArray
        desc.pixelFormat = isASTC ? .astc_4x4_ldr : .rgba8Unorm
        desc.width = 512
        desc.height = 512
        desc.arrayLength = steps
        desc.usage = [.shaderRead]
        desc.storageMode = .private
        guard let slot0 = device.makeTexture(descriptor: desc),
              let slot1 = device.makeTexture(descriptor: desc),
              let staging = device.makeBuffer(length: steps * frameBytes, options: .storageModeShared),
              let mapped = mmap(nil, fileSize, PROT_READ, MAP_SHARED, fd, 0),
              mapped != MAP_FAILED else { return nil }

        self.cycleCount = cycleCount
        self.slots = [slot0, slot1]
        self.stagingBuffer = staging
        self.flowSlots = flowSlots
        self.flowStagingBuffer = flowStaging
        self.queue = queue
        self.mappedPtr = mapped
        self.mappedSize = fileSize
        self.framesOffset = framesOffset
        self.frameBytes = frameBytes
        self.bytesPerRow = isASTC ? (128 * 16) : (512 * 4)
        self.reactionFlowsOffset = reactionFlowsOffset
    }

    deinit {
        munmap(mappedPtr, mappedSize)
    }

    func supportsCycle(_ cycleIndex: Int) -> Bool {
        cycleIndex >= 0 && cycleIndex < min(cycleCount, LivePortraitLayout.cycles.count)
    }

    @MainActor
    func ensureLoaded(_ cycleIndex: Int, allowUpload: Bool) -> LoadState {
        guard supportsCycle(cycleIndex) else { return .failed }
        if let hit = slotCycle.firstIndex(of: cycleIndex) {
            if allowUpload { activeSlot = hit }
            return hit == activeSlot ? .ready : .loading
        }
        if (failedAttempts[cycleIndex] ?? 0) >= Self.maxAttempts { return .failed }
        if loadingCycle == cycleIndex { return .loading }
        guard allowUpload else { return .loading }

        let targetSlot = slotCycle.firstIndex(of: nil) ?? (1 - activeSlot)
        slotCycle[targetSlot] = nil
        loadingCycle = cycleIndex
        generation &+= 1
        let gen = generation
        let steps = LivePortraitLayout.reactionSteps
        let totalBytes = steps * frameBytes
        let byteOffset = framesOffset + (LivePortraitLayout.speechSlices + cycleIndex * steps) * frameBytes
        let dst = slots[targetSlot]
        let flowDst = flowSlots?[targetSlot]
        let flowStBuf = flowStagingBuffer
        let flowByteOffset = reactionFlowsOffset.map { $0 + cycleIndex * LivePortraitPackIO.reactionFlowCycleBytes }
        let frameBytes = self.frameBytes
        let bytesPerRow = self.bytesPerRow

        ioQueue.async { [weak self] in
            guard let self else { return }
            guard let cmd = self.queue.makeCommandBuffer(),
                  let blit = cmd.makeBlitCommandEncoder() else {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == gen else { return }
                    self.loadingCycle = nil
                    self.failedAttempts[cycleIndex, default: 0] += 1
                }
                return
            }
            let stBuf = self.stagingBuffer
            memcpy(stBuf.contents(), self.mappedPtr.advanced(by: byteOffset), totalBytes)
            for j in 0..<steps {
                blit.copy(
                    from: stBuf, sourceOffset: j * frameBytes,
                    sourceBytesPerRow: bytesPerRow, sourceBytesPerImage: frameBytes,
                    sourceSize: MTLSize(width: 512, height: 512, depth: 1),
                    to: dst, destinationSlice: j, destinationLevel: 0,
                    destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                )
            }
            if let flowDst, let flowStBuf, let flowByteOffset {
                let flowDim = LivePortraitPackIO.reactionFlowDim
                let flowSliceBytes = LivePortraitPackIO.reactionFlowSliceBytes
                let flowSlices = LivePortraitPackIO.reactionFlowSlicesPerCycle
                memcpy(flowStBuf.contents(), self.mappedPtr.advanced(by: flowByteOffset), LivePortraitPackIO.reactionFlowCycleBytes)
                for j in 0..<flowSlices {
                    blit.copy(
                        from: flowStBuf, sourceOffset: j * flowSliceBytes,
                        sourceBytesPerRow: flowDim * 2, sourceBytesPerImage: flowSliceBytes,
                        sourceSize: MTLSize(width: flowDim, height: flowDim, depth: 1),
                        to: flowDst, destinationSlice: j, destinationLevel: 0,
                        destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                    )
                }
            }
            blit.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == gen else { return }
                self.slotCycle[targetSlot] = cycleIndex
                self.activeSlot = targetSlot
                self.loadingCycle = nil
                self.failedAttempts.removeValue(forKey: cycleIndex)
            }
        }
        return .loading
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
    // [36..39] fgMaskSize (UInt32: 256; legacy 128 accepted on load)
    // [40..43] flowSliceCount (UInt32: 272)
    private static let magic: UInt32 = 0x35305044 // "DP05" little-endian (single neutral fgMask + 64x64 reaction flows)
    private static let magicV4: UInt32 = 0x34305044 // "DP04" little-endian (single neutral fgMask)
    private static let magicV3: UInt32 = 0x33305044 // "DP03" little-endian (per-slice fgMask)
    private static let headerSize = 44
    private static let astcSliceBytes = 128 * 128 * 16 // 262,144 bytes
    private static let rgbaSliceBytes = 512 * 512 * 4  // 1,048,576 bytes
    static let fgMaskDim = 256
    static let fgMaskSliceBytes = fgMaskDim * fgMaskDim // 65,536 bytes
    static let flowDim = 128
    static let flowSliceBytes = flowDim * flowDim * 2   // 32,768 bytes (rg8Snorm)
    static let flowMaxPx: Float = 24.0
    static let reactionFlowDim = 64
    static let reactionFlowSliceBytes = reactionFlowDim * reactionFlowDim * 2 // 8,192 bytes (rg8Snorm)
    static let reactionFlowPairsPerCycle = LivePortraitLayout.reactionSteps - 1 // 51
    static let reactionFlowSlicesPerCycle = reactionFlowPairsPerCycle * 2 // 102 (fwd j->j+1, bwd j+1->j)
    static let reactionFlowCycleBytes = reactionFlowSlicesPerCycle * reactionFlowSliceBytes // 835,584 bytes
    static let reactionFlowMaxPx: Float = 16.0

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
    kernel void lpDecGrid256(
        texture2d_array<float, access::sample> frames [[texture(0)]],
        device uchar4 *outRGBA [[buffer(0)]],
        uint3 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= 256 || gid.y >= 256 || gid.z >= 77) return;
        constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
        float4 c = clamp(frames.sample(s, (float2(gid.xy) + 0.5f) / 256.0f, gid.z), 0.0f, 1.0f);
        outRGBA[(gid.z * 256 + gid.y) * 256 + gid.x] = uchar4(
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
                  space: livePortraitSRGB,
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
        let cs = livePortraitSRGB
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

    static func bakeReactionOpticalFlows(
        reactionFrames: [MTLTexture],
        onProgress: @escaping (Double) -> Void
    ) -> [Data] {
        let cycleCount = LivePortraitLayout.cycles.count
        let steps = LivePortraitLayout.reactionSteps
        let pairs = reactionFlowPairsPerCycle
        let totalSlices = cycleCount * reactionFlowSlicesPerCycle
        guard reactionFrames.count == cycleCount * steps else {
            return [Data](repeating: Data(count: reactionFlowSliceBytes), count: totalSlices)
        }

        let cs = livePortraitSRGB
        let bmp = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        let scale = (2.0 / 16.0) * (127.0 / reactionFlowMaxPx)

        func computeFlow64(src: CGImage, dst: CGImage) -> Data {
            let req = VNGenerateOpticalFlowRequest(targetedCGImage: dst, options: [:])
            req.computationAccuracy = .medium
            req.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
            let handler = VNImageRequestHandler(cgImage: src, options: [:])
            guard (try? handler.perform([req])) != nil, let pb = req.results?.first?.pixelBuffer else {
                return Data(count: reactionFlowSliceBytes)
            }
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
            let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
            let bpr = CVPixelBufferGetBytesPerRow(pb)
            guard w == 256, h == 256, let base = CVPixelBufferGetBaseAddress(pb) else {
                return Data(count: reactionFlowSliceBytes)
            }
            var qBytes = [UInt8](repeating: 0, count: reactionFlowSliceBytes)
            for by in 0..<reactionFlowDim {
                let y0 = by * 4
                for bx in 0..<reactionFlowDim {
                    let x0 = bx * 4
                    var sum = SIMD2<Float>(0, 0)
                    for dy in 0..<4 {
                        let row = base.advanced(by: (y0 + dy) * bpr).assumingMemoryBound(to: SIMD2<Float>.self)
                        sum += row[x0] + row[x0 + 1] + row[x0 + 2] + row[x0 + 3]
                    }
                    let qx = Int8(max(-127, min(127, Int(round(sum.x * scale)))))
                    let qy = Int8(max(-127, min(127, Int(round(sum.y * scale)))))
                    let o = (by * reactionFlowDim + bx) * 2
                    qBytes[o] = UInt8(bitPattern: qx)
                    qBytes[o + 1] = UInt8(bitPattern: qy)
                }
            }
            return Data(qBytes)
        }

        var results = [Data](repeating: Data(count: reactionFlowSliceBytes), count: totalSlices)
        var rgba512 = [UInt8](repeating: 255, count: rgbaSliceBytes)
        var rgba256 = [UInt8](repeating: 255, count: 256 * 256 * 4)
        let writeLock = NSLock()
        let sem = DispatchSemaphore(value: 4)

        for c in 0..<cycleCount {
            autoreleasepool {
                let frameBase = c * steps
                var cg = [CGImage]()
                cg.reserveCapacity(steps)
                for s in 0..<steps {
                    reactionFrames[frameBase + s].getBytes(&rgba512, bytesPerRow: 512 * 4, from: MTLRegionMake2D(0, 0, 512, 512), mipmapLevel: 0)
                    for y in 0..<256 {
                        for x in 0..<256 {
                            let r0 = (y * 2 * 512 + x * 2) * 4
                            let r1 = r0 + 512 * 4
                            let d = (y * 256 + x) * 4
                            rgba256[d] = UInt8((Int(rgba512[r0]) + Int(rgba512[r0 + 4]) + Int(rgba512[r1]) + Int(rgba512[r1 + 4]) + 2) >> 2)
                            rgba256[d + 1] = UInt8((Int(rgba512[r0 + 1]) + Int(rgba512[r0 + 5]) + Int(rgba512[r1 + 1]) + Int(rgba512[r1 + 5]) + 2) >> 2)
                            rgba256[d + 2] = UInt8((Int(rgba512[r0 + 2]) + Int(rgba512[r0 + 6]) + Int(rgba512[r1 + 2]) + Int(rgba512[r1 + 6]) + 2) >> 2)
                            rgba256[d + 3] = 255
                        }
                    }
                    let prov = CGDataProvider(data: Data(rgba256) as CFData)!
                    cg.append(CGImage(
                        width: 256, height: 256, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 256 * 4,
                        space: cs, bitmapInfo: bmp, provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent
                    )!)
                }

                let sliceBase = c * reactionFlowSlicesPerCycle
                DispatchQueue.concurrentPerform(iterations: pairs) { j in
                    sem.wait()
                    defer { sem.signal() }
                    autoreleasepool {
                        let fwd = computeFlow64(src: cg[j], dst: cg[j + 1])
                        let bwd = computeFlow64(src: cg[j + 1], dst: cg[j])
                        writeLock.lock()
                        results[sliceBase + j * 2] = fwd
                        results[sliceBase + j * 2 + 1] = bwd
                        writeLock.unlock()
                    }
                }
            }
            onProgress(Double(c + 1) / Double(cycleCount))
        }
        return results
    }

    static func savePack(
        url: URL,
        useASTC: Bool,
        slicePayloads: [Data],
        neutralFgMask: Data,
        flowPayloads: [Data],
        reactionFlowPayloads: [Data],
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
            + fgMaskSliceBytes
            + flowPayloads.count * flowSliceBytes
            + slicePayloads.count * Int(frameSize)
            + reactionFlowPayloads.reduce(0) { $0 + $1.count }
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
        data.append(neutralFgMask)
        for fl in flowPayloads {
            data.append(fl)
        }
        for p in slicePayloads {
            data.append(p)
        }
        for fl in reactionFlowPayloads {
            data.append(fl)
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
            guard fileMagic == magic || fileMagic == magicV4 || fileMagic == magicV3 else { return nil }
            let isSingleFgMask = (fileMagic == magic || fileMagic == magicV4)
            let hasReactionFlows = (fileMagic == magic)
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
            let reactionSlices = sliceCount - LivePortraitLayout.speechSlices
            guard reactionSlices > 0,
                  reactionSlices % LivePortraitLayout.reactionSteps == 0 else { return nil }
            let cycleCount = reactionSlices / LivePortraitLayout.reactionSteps
            guard cycleCount > 0,
                  hairDim == 256,
                  fgDim == 128 || fgDim == fgMaskDim,
                  flowCount == LivePortraitLayout.totalFlowSlices else { return nil }

            let eyeStride = MemoryLayout<LivePortraitEyePoseBox>.stride
            let eyesBytes = LivePortraitLayout.gridCount * eyeStride
            let hairBytes = hairDim * hairDim
            let fgOffset = headerSize + eyesBytes + hairBytes
            let loadedFgSliceBytes = fgDim * fgDim
            let fgTotalBytes = (isSingleFgMask ? 1 : sliceCount) * loadedFgSliceBytes
            let flowOffset = fgOffset + fgTotalBytes
            let flowTotalBytes = flowCount * flowSliceBytes
            let framesOffset = flowOffset + flowTotalBytes
            let reactionFlowsOffset = framesOffset + sliceCount * frameBytes
            let reactionFlowsTotalBytes = hasReactionFlows ? (cycleCount * reactionFlowCycleBytes) : 0
            guard data.count == reactionFlowsOffset + reactionFlowsTotalBytes else { return nil }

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

            // Read stored neutral mask as fallback, then run per-pose Vision neural segmentation
            // on all 77 grid poses (~350 ms on ANE) and build the clean inpainted background plate.
            var fallbackNeutralMask = [UInt8](repeating: 255, count: fgMaskSliceBytes)
            data.withUnsafeBytes { raw in
                let srcOff = isSingleFgMask
                    ? fgOffset
                    : (fgOffset + Int(LivePortraitLayout.neutralSlice) * loadedFgSliceBytes)
                let srcPtr = raw.baseAddress!.advanced(by: srcOff).assumingMemoryBound(to: UInt8.self)
                if fgDim == fgMaskDim {
                    memcpy(&fallbackNeutralMask, srcPtr, fgMaskSliceBytes)
                } else {
                    for y in 0..<fgMaskDim {
                        let sy = min(fgDim - 1, y * fgDim / fgMaskDim)
                        for x in 0..<fgMaskDim {
                            fallbackNeutralMask[y * fgMaskDim + x] = srcPtr[sy * fgDim + min(fgDim - 1, x * fgDim / fgMaskDim)]
                        }
                    }
                }
            }
            guard let (fgTex, bgPlate) = buildDepthLayers(
                device: device, queue: queue, frames: dst,
                fallbackNeutralMask: fallbackNeutralMask, baseSliceCount: baseSliceCount
            ),
            let reactionStream = LivePortraitReactionStream(
                device: device, queue: queue, fileURL: url,
                framesOffset: framesOffset, frameBytes: frameBytes, isASTC: isASTC,
                cycleCount: cycleCount,
                reactionFlowsOffset: hasReactionFlows ? reactionFlowsOffset : nil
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
                hairMask: hairTex, bgPlate: bgPlate, reactionStream: reactionStream, poseEyes: eyes, rimColor: rim, isASTC: isASTC,
                lipLine: lipLine, mouthGrid: LivePortraitMouthGrid(lipLine, flows: flStBuf.contents(), size: flowDim), sealCorrection: sealCorrection,
                lipCalibration: LivePortraitLipCalibration(frames: dst, queue: queue, line: lipLine, packURL: url)
            )
        }
    }

    /// Decode all 77 grid poses at 256x256 in one GPU pass, generate true per-pose hair/head
    /// neural mattes via Apple Vision (.balanced), and synthesize a clean 256x256 inpainted
    /// background plate (with a pre-blurred Gaussian depth shadow in alpha) for 3D parallax.
    private static func buildDepthLayers(
        device: MTLDevice,
        queue: MTLCommandQueue,
        frames: MTLTexture,
        fallbackNeutralMask: [UInt8],
        baseSliceCount: Int
    ) -> (MTLTexture, MTLTexture)? {
        let n0 = fgMaskDim // 256
        let gridCount = LivePortraitLayout.gridCount // 77
        let frameBytes256 = n0 * n0 * 4
        let maskSliceBytes = n0 * n0

        guard let lib = try? device.makeLibrary(source: warpMetalSource, options: nil),
              let fn = lib.makeFunction(name: "lpDecGrid256"),
              let pso = try? device.makeComputePipelineState(function: fn),
              let gridBuf = device.makeBuffer(length: gridCount * frameBytes256, options: .storageModeShared),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else { return nil }
        enc.setComputePipelineState(pso)
        enc.setTexture(frames, index: 0)
        enc.setBuffer(gridBuf, offset: 0, index: 0)
        enc.dispatchThreads(MTLSize(width: n0, height: n0, depth: gridCount),
                            threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()

        let fgDesc = MTLTextureDescriptor()
        fgDesc.textureType = .type2DArray
        fgDesc.pixelFormat = .r8Unorm
        fgDesc.width = n0
        fgDesc.height = n0
        fgDesc.arrayLength = baseSliceCount
        fgDesc.usage = [.shaderRead]
        fgDesc.storageMode = .private
        guard let fgTex = device.makeTexture(descriptor: fgDesc),
              let fgStBuf = device.makeBuffer(length: baseSliceCount * maskSliceBytes, options: .storageModeShared) else { return nil }

        let gridAddr = UInt(bitPattern: gridBuf.contents())
        let fgAddr = UInt(bitPattern: fgStBuf.contents())
        let sem = DispatchSemaphore(value: 2)
        let bmp = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)

        DispatchQueue.concurrentPerform(iterations: gridCount) { sl in
            sem.wait()
            defer { sem.signal() }
            autoreleasepool {
                let srcPtr = UnsafeRawPointer(bitPattern: gridAddr)!.advanced(by: sl * frameBytes256)
                let dstPtr = UnsafeMutablePointer<UInt8>(bitPattern: fgAddr)!.advanced(by: sl * maskSliceBytes)
                let sliceData = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: srcPtr), count: frameBytes256, deallocator: .none)
                guard let prov = CGDataProvider(data: sliceData as CFData),
                      let cg = CGImage(width: n0, height: n0, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n0 * 4,
                                       space: livePortraitSRGB, bitmapInfo: bmp, provider: prov, decode: nil,
                                       shouldInterpolate: false, intent: .defaultIntent) else {
                    _ = fallbackNeutralMask.withUnsafeBytes { memcpy(dstPtr, $0.baseAddress!, maskSliceBytes) }
                    return
                }
                let req = VNGeneratePersonSegmentationRequest()
                req.qualityLevel = .balanced
                req.outputPixelFormat = kCVPixelFormatType_OneComponent8
                if (try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])) != nil,
                   let pb = req.results?.first?.pixelBuffer {
                    CVPixelBufferLockBaseAddress(pb, .readOnly)
                    defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
                    let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), bpr = CVPixelBufferGetBytesPerRow(pb)
                    if w > 0, h > 0, let base = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt8.self) {
                        for y in 0..<n0 {
                            let fy = (Float(y) + 0.5) * Float(h) / Float(n0) - 0.5
                            let y0 = max(0, min(h - 1, Int(floor(fy)))), y1 = min(h - 1, y0 + 1), ty = max(0, min(1, fy - Float(y0)))
                            let r0 = y0 * bpr, r1 = y1 * bpr
                            for x in 0..<n0 {
                                let fx = (Float(x) + 0.5) * Float(w) / Float(n0) - 0.5
                                let x0 = max(0, min(w - 1, Int(floor(fx)))), x1 = min(w - 1, x0 + 1), tx = max(0, min(1, fx - Float(x0)))
                                let top = Float(base[r0 + x0]) * (1 - tx) + Float(base[r0 + x1]) * tx
                                let bot = Float(base[r1 + x0]) * (1 - tx) + Float(base[r1 + x1]) * tx
                                dstPtr[y * n0 + x] = UInt8(max(0, min(255, Int(top * (1 - ty) + bot * ty + 0.5))))
                            }
                        }
                        return
                    }
                }
                _ = fallbackNeutralMask.withUnsafeBytes { memcpy(dstPtr, $0.baseAddress!, maskSliceBytes) }
            }
        }

        // Speech viseme & blink slices sit at the neutral frontal pose
        let neutralSlice = Int(LivePortraitLayout.neutralSlice)
        let neutralMaskPtr = fgStBuf.contents().advanced(by: neutralSlice * maskSliceBytes)
        for sl in gridCount..<baseSliceCount {
            memcpy(fgStBuf.contents().advanced(by: sl * maskSliceBytes), neutralMaskPtr, maskSliceBytes)
        }
        if let upCmd = queue.makeCommandBuffer(), let blit = upCmd.makeBlitCommandEncoder() {
            for sl in 0..<baseSliceCount {
                blit.copy(
                    from: fgStBuf, sourceOffset: sl * maskSliceBytes,
                    sourceBytesPerRow: n0, sourceBytesPerImage: maskSliceBytes,
                    sourceSize: MTLSize(width: n0, height: n0, depth: 1),
                    to: fgTex, destinationSlice: sl, destinationLevel: 0,
                    destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                )
            }
            blit.endEncoding()
            upCmd.commit()
            upCmd.waitUntilCompleted()
        }

        // Build clean 256x256 inpainted background plate from neutral RGB + fresh neural mask
        let rgb256 = gridBuf.contents().advanced(by: neutralSlice * frameBytes256).assumingMemoryBound(to: UInt8.self)
        let mask256 = neutralMaskPtr.assumingMemoryBound(to: UInt8.self)

        // Dilate silhouette by 6 px so semi-transparent hair tips never bleed into the background plate
        var dilated = [Float](repeating: 0, count: maskSliceBytes)
        for y in 0..<n0 {
            for x in 0..<n0 {
                var m: UInt8 = 0
                for dy in -6...6 {
                    let yy = max(0, min(n0 - 1, y + dy))
                    for dx in -6...6 {
                        let v = mask256[yy * n0 + max(0, min(n0 - 1, x + dx))]
                        if v > m { m = v }
                    }
                }
                dilated[y * n0 + x] = Float(m) / 255.0
            }
        }

        struct Level { let dim: Int; var r, g, b, w: [Float] }
        var levels: [Level] = []
        var r0 = [Float](repeating: 0, count: maskSliceBytes), g0 = r0, b0 = r0, w0 = r0
        for i in 0..<maskSliceBytes {
            let bgW = max(0, min(1, 1.0 - dilated[i] * 1.45))
            let w = bgW * bgW
            r0[i] = Float(rgb256[i * 4]) / 255.0 * w
            g0[i] = Float(rgb256[i * 4 + 1]) / 255.0 * w
            b0[i] = Float(rgb256[i * 4 + 2]) / 255.0 * w
            w0[i] = w
        }
        levels.append(Level(dim: n0, r: r0, g: g0, b: b0, w: w0))
        while levels.last!.dim > 1 {
            let prev = levels.last!, d = prev.dim / 2
            var r = [Float](repeating: 0, count: d * d), g = r, b = r, w = r
            for y in 0..<d {
                for x in 0..<d {
                    var sr: Float = 0, sg: Float = 0, sb: Float = 0, sw: Float = 0
                    for dy in 0..<2 {
                        for dx in 0..<2 {
                            let idx = (y * 2 + dy) * prev.dim + (x * 2 + dx)
                            sr += prev.r[idx]; sg += prev.g[idx]; sb += prev.b[idx]; sw += prev.w[idx]
                        }
                    }
                    let o = y * d + x
                    if sw > 1e-5 {
                        let nw = min(1.0, sw * 0.5)
                        let s = nw / sw
                        r[o] = sr * s; g[o] = sg * s; b[o] = sb * s; w[o] = nw
                    }
                }
            }
            levels.append(Level(dim: d, r: r, g: g, b: b, w: w))
        }

        var curDim = 1
        var curR = [levels.last!.w[0] > 1e-6 ? levels.last!.r[0] / levels.last!.w[0] : 0.14]
        var curG = [levels.last!.w[0] > 1e-6 ? levels.last!.g[0] / levels.last!.w[0] : 0.14]
        var curB = [levels.last!.w[0] > 1e-6 ? levels.last!.b[0] / levels.last!.w[0] : 0.16]
        for li in stride(from: levels.count - 2, through: 0, by: -1) {
            let lv = levels[li], d = lv.dim
            var nr = [Float](repeating: 0, count: d * d), ng = nr, nb = nr
            for y in 0..<d {
                let fy = (Float(y) + 0.5) * 0.5 - 0.5
                let y0 = max(0, min(curDim - 1, Int(floor(fy)))), y1 = min(curDim - 1, y0 + 1), ty = max(0, min(1, fy - Float(y0)))
                for x in 0..<d {
                    let fx = (Float(x) + 0.5) * 0.5 - 0.5
                    let x0 = max(0, min(curDim - 1, Int(floor(fx)))), x1 = min(curDim - 1, x0 + 1), tx = max(0, min(1, fx - Float(x0)))
                    func bl(_ a: [Float]) -> Float {
                        (a[y0 * curDim + x0] * (1 - tx) + a[y0 * curDim + x1] * tx) * (1 - ty)
                        + (a[y1 * curDim + x0] * (1 - tx) + a[y1 * curDim + x1] * tx) * ty
                    }
                    let idx = y * d + x, w = lv.w[idx]
                    nr[idx] = lv.r[idx] + (1 - w) * bl(curR)
                    ng[idx] = lv.g[idx] + (1 - w) * bl(curG)
                    nb[idx] = lv.b[idx] + (1 - w) * bl(curB)
                }
            }
            curDim = d; curR = nr; curG = ng; curB = nb
        }

        func blurScalar(_ src: [Float], radius r: Int) -> [Float] {
            var tmp = src, out = src
            let inv = 1.0 / Float(2 * r + 1)
            for y in 0..<n0 {
                let row = y * n0
                for x in 0..<n0 {
                    var s: Float = 0
                    for d in -r...r { s += src[row + max(0, min(n0 - 1, x + d))] }
                    tmp[row + x] = s * inv
                }
            }
            for y in 0..<n0 {
                let row = y * n0
                for x in 0..<n0 {
                    var s: Float = 0
                    for d in -r...r { s += tmp[max(0, min(n0 - 1, y + d)) * n0 + x] }
                    out[row + x] = s * inv
                }
            }
            return out
        }
        func blurMasked(_ arr: [Float], radius r: Int) -> [Float] {
            let blurred = blurScalar(arr, radius: r)
            var out = arr
            for i in 0..<maskSliceBytes {
                let bl = min(1, dilated[i] * 1.4)
                out[i] = arr[i] * (1 - bl) + blurred[i] * bl
            }
            return out
        }
        curR = blurMasked(curR, radius: 6)
        curG = blurMasked(curG, radius: 6)
        curB = blurMasked(curB, radius: 6)

        var softShadow = [Float](repeating: 0, count: maskSliceBytes)
        for i in 0..<maskSliceBytes { softShadow[i] = Float(mask256[i]) / 255.0 }
        for _ in 0..<3 { softShadow = blurScalar(softShadow, radius: 14) }

        var plateBytes = [UInt8](repeating: 255, count: frameBytes256)
        for i in 0..<maskSliceBytes {
            plateBytes[i * 4]     = UInt8(max(0, min(255, Int(curR[i] * 255 + 0.5))))
            plateBytes[i * 4 + 1] = UInt8(max(0, min(255, Int(curG[i] * 255 + 0.5))))
            plateBytes[i * 4 + 2] = UInt8(max(0, min(255, Int(curB[i] * 255 + 0.5))))
            plateBytes[i * 4 + 3] = UInt8(max(0, min(255, Int(softShadow[i] * 255 + 0.5))))
        }
        let bgDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: n0, height: n0, mipmapped: false)
        bgDesc.usage = [.shaderRead]
        bgDesc.storageMode = .shared
        guard let bgTex = device.makeTexture(descriptor: bgDesc) else { return nil }
        bgTex.replace(region: MTLRegionMake2D(0, 0, n0, n0), mipmapLevel: 0, withBytes: plateBytes, bytesPerRow: n0 * 4)
        return (fgTex, bgTex)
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
