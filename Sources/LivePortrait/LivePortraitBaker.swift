import AppKit
import CoreML
import Metal
import Vision
import simd

// MARK: - LivePortrait Slice Layout & Cross-Platform .dotsportrait Format

enum LivePortraitLayout {
    static let gridCols = 11
    static let gridRows = 7
    static let centerCol = 5
    static let centerRow = 3
    static let gridCount = gridCols * gridRows // 77 (up to 5.7° per step + bidirectional optical flow)
    static let neutralSlice: UInt32 = UInt32(centerRow * gridCols + centerCol) // 38
    static let hFlowCount = gridRows * (gridCols - 1) * 2 // 140
    static let vFlowBase = hFlowCount                     // 140
    static let vFlowCount = (gridRows - 1) * gridCols * 2 // 132
    static let totalFlowSlices = hFlowCount + vFlowCount  // 272 (~8.5 MB rg8Snorm)

    // Lip-sync viseme ramps (anchored at neutralSlice for zero-ghosting audio-driven speech!)
    static let lipOpenBase: UInt32  = UInt32(gridCount)      // +10 ("A" open vowel)
    static let lipRoundBase: UInt32 = UInt32(gridCount + 10) // +8  ("O/U" rounded vowel)
    static let lipWideBase: UInt32  = UInt32(gridCount + 18) // +8  ("E/I" wide vowel)
    static let blinkBase: UInt32    = UInt32(gridCount + 26) // +18 (3x3 x 2 phases)
    static let baseSlices = gridCount + 44
    static let legacyConsonantSlices = baseSlices + 3
    static let speechSlices = baseSlices + LivePortraitConsonant.allCases.count
    static let reactionSteps = 52
    static let cycles: [LivePortraitReaction] = [
        .smile, .coySmile, .shySmile, .wink, .winkRight, .kiss, .airKiss,
        .curious, .dreamy, .surprised,
        .flustered, .skeptical, .stifledLaugh, .sly, .pout,
        .eyeRoll, .thinking, .laugh, .sleepy, .stern, .angry,
        .smirk, .annoyed, .plead, .awe, .bored,
        .nod, .shakeHead, .sigh, .sad, .sneeze,
        .sultry, .headTilt, .tease
    ]
    static let totalSlices = speechSlices + cycles.count * reactionSteps

    static let blinkAnchors: [(Int, Int)] = [
        (centerRow, centerCol),
        (0, 0), (0, centerCol), (0, gridCols - 1),
        (centerRow, 0), (centerRow, gridCols - 1),
        (gridRows - 1, 0), (gridRows - 1, centerCol), (gridRows - 1, gridCols - 1)
    ]
}

struct LivePortraitControl {
    var yawDeg: Float = 0
    var pitchDeg: Float = 0
    var rollDeg: Float = 0
    var pupilX: Float = 0
    var pupilY: Float = 0
    var blink: Float = 0
    var wink: Float = 0
    var winkR: Float = 0
    var eyebrow: Float = 0
    var browAsym: Float = 0
    var smile: Float = 0
    var mouthAaa: Float = 0
    var mouthEee: Float = 0
    var mouthWoo: Float = 0
    var kissPucker: Float = 0
    var articulationOnly = false
    var lowerLipTuck: Float = 0
    var lidBias = SIMD2<Float>.zero
    var irisBias = SIMD2<Float>.zero
}

// MARK: - Compute Kernels for LivePortrait Warping

private let lpComputeMetalSource = """
#include <metal_stdlib>
using namespace metal;

struct LPBuildHGParams {
    float4 kpSource[21];
    float4 kpDriving[21];
    uint compStrideC, compStrideD, compStrideH, compStrideW;
    uint outStrideC, outStrideD, outStrideH, outStrideW;
};

inline float lpSample3D(device const half *src, uint cOffset, uint sD, uint sH, uint sW, float gx, float gy, float gz) {
    float fx = ((gx + 1.0f) * 64.0f - 1.0f) * 0.5f;
    float fy = ((gy + 1.0f) * 64.0f - 1.0f) * 0.5f;
    float fz = ((gz + 1.0f) * 16.0f - 1.0f) * 0.5f;
    int x0 = int(floor(fx)), y0 = int(floor(fy)), z0 = int(floor(fz));
    float wx1 = fx - float(x0), wx0 = 1.0f - wx1;
    float wy1 = fy - float(y0), wy0 = 1.0f - wy1;
    float wz1 = fz - float(z0), wz0 = 1.0f - wz1;
    float acc = 0.0f;
    for (int dz = 0; dz < 2; dz++) {
        int z = z0 + dz;
        if (z < 0 || z >= 16) continue;
        float wz = dz == 0 ? wz0 : wz1;
        for (int dy = 0; dy < 2; dy++) {
            int y = y0 + dy;
            if (y < 0 || y >= 64) continue;
            float wzy = wz * (dy == 0 ? wy0 : wy1);
            uint rowOff = cOffset + uint(z) * sD + uint(y) * sH;
            for (int dx = 0; dx < 2; dx++) {
                int x = x0 + dx;
                if (x < 0 || x >= 64) continue;
                acc += float(src[rowOff + uint(x) * sW]) * (wzy * (dx == 0 ? wx0 : wx1));
            }
        }
    }
    return acc;
}

kernel void lpBuildHGInput(
    device const half *compressed [[buffer(0)]],
    device half *hgIn [[buffer(1)]],
    constant LPBuildHGParams &p [[buffer(2)]],
    uint3 gid [[thread_position_in_grid]]
) {
    if (gid.x >= 64 || gid.y >= 64 || gid.z >= 16) return;
    float gx = 2.0f * (float(gid.x) / 63.0f) - 1.0f;
    float gy = 2.0f * (float(gid.y) / 63.0f) - 1.0f;
    float gz = 2.0f * (float(gid.z) / 15.0f) - 1.0f;
    uint baseOut = gid.z * p.outStrideD + gid.y * p.outStrideH + gid.x * p.outStrideW;

    hgIn[0 * p.outStrideC + baseOut] = half(0.0f);
    for (uint c = 0; c < 4; c++) {
        float val = lpSample3D(compressed, c * p.compStrideC, p.compStrideD, p.compStrideH, p.compStrideW, gx, gy, gz);
        hgIn[(1 + c) * p.outStrideC + baseOut] = half(val);
    }
    for (uint kp = 0; kp < 21; kp++) {
        float3 ks = p.kpSource[kp].xyz;
        float3 kd = p.kpDriving[kp].xyz;
        float3 coord = float3(gx, gy, gz);
        float3 dDrv = coord - kd, dSrc = coord - ks;
        float hm = exp(-50.0f * dot(dDrv, dDrv)) - exp(-50.0f * dot(dSrc, dSrc));
        uint chBase = (kp + 1) * 5;
        hgIn[chBase * p.outStrideC + baseOut] = half(hm);
        float3 sc = coord - kd + ks;
        for (uint c = 0; c < 4; c++) {
            float val = lpSample3D(compressed, c * p.compStrideC, p.compStrideD, p.compStrideH, p.compStrideW, sc.x, sc.y, sc.z);
            hgIn[(chBase + 1 + c) * p.outStrideC + baseOut] = half(val);
        }
    }
}

struct LPWarpFSParams {
    float4 kpDelta[21];
    uint fsStrideC, fsStrideD, fsStrideH, fsStrideW;
    uint maskStrideC, maskStrideD, maskStrideH, maskStrideW;
    uint outStrideC, outStrideH, outStrideW;
    uint pad;
};

kernel void lpWarpFeatureVolume(
    device const half *fs [[buffer(0)]],
    device const half *mask [[buffer(1)]],
    device half *out [[buffer(2)]],
    constant LPWarpFSParams &p [[buffer(3)]],
    uint3 gid [[thread_position_in_grid]]
) {
    if (gid.x >= 64 || gid.y >= 64 || gid.z >= 16) return;
    float3 idCoord = float3(2.0f * float(gid.x) / 63.0f - 1.0f, 2.0f * float(gid.y) / 63.0f - 1.0f, 2.0f * float(gid.z) / 15.0f - 1.0f);
    uint mBase = gid.z * p.maskStrideD + gid.y * p.maskStrideH + gid.x * p.maskStrideW;
    float3 def = idCoord * float(mask[mBase]);
    for (uint kp = 0; kp < 21; kp++) {
        def += (idCoord + p.kpDelta[kp].xyz) * float(mask[(kp + 1) * p.maskStrideC + mBase]);
    }
    uint outSpatial = gid.y * p.outStrideH + gid.x * p.outStrideW;
    for (uint c = 0; c < 32; c++) {
        float val = lpSample3D(fs, c * p.fsStrideC, p.fsStrideD, p.fsStrideH, p.fsStrideW, def.x, def.y, def.z);
        out[(c * 16 + gid.z) * p.outStrideC + outSpatial] = half(val);
    }
}

struct LPOccParams { uint featStrideC, featStrideH, featStrideW, occStrideH, occStrideW; };

kernel void lpApplyOcclusion(
    device half *feat [[buffer(0)]],
    device const half *occ [[buffer(1)]],
    constant LPOccParams &p [[buffer(2)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= 64 || gid.y >= 64) return;
    float m = float(occ[gid.y * p.occStrideH + gid.x * p.occStrideW]);
    uint fBase = gid.y * p.featStrideH + gid.x * p.featStrideW;
    for (uint c = 0; c < 256; c++) {
        uint idx = c * p.featStrideC + fBase;
        feat[idx] = half(float(feat[idx]) * m);
    }
}

struct LPCopyRGBParams { uint strideC, strideH, strideW; };

kernel void lpCopyGeneratedToTexture(
    device const half *img [[buffer(0)]],
    texture2d<float, access::write> outTex [[texture(0)]],
    constant LPCopyRGBParams &p [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= 512 || gid.y >= 512) return;
    uint base = gid.y * p.strideH + gid.x * p.strideW;
    float r = clamp(float(img[0 * p.strideC + base]), 0.0f, 1.0f);
    float g = clamp(float(img[1 * p.strideC + base]), 0.0f, 1.0f);
    float b = clamp(float(img[2 * p.strideC + base]), 0.0f, 1.0f);
    outTex.write(float4(r, g, b, 1.0f), gid);
}
"""

private struct LPBuildHGParamsSwift {
    var kpSource: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var kpDriving: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var compStrideC: UInt32; var compStrideD: UInt32; var compStrideH: UInt32; var compStrideW: UInt32
    var outStrideC: UInt32; var outStrideD: UInt32; var outStrideH: UInt32; var outStrideW: UInt32
    init(kpSource s: [SIMD3<Float>], kpDriving d: [SIMD3<Float>], compStrides cs: [Int], outStrides os: [Int]) {
        func v4(_ a: [SIMD3<Float>], _ i: Int) -> SIMD4<Float> { SIMD4(a[i].x, a[i].y, a[i].z, 0) }
        self.kpSource = (v4(s,0),v4(s,1),v4(s,2),v4(s,3),v4(s,4),v4(s,5),v4(s,6),v4(s,7),v4(s,8),v4(s,9),v4(s,10),v4(s,11),v4(s,12),v4(s,13),v4(s,14),v4(s,15),v4(s,16),v4(s,17),v4(s,18),v4(s,19),v4(s,20))
        self.kpDriving = (v4(d,0),v4(d,1),v4(d,2),v4(d,3),v4(d,4),v4(d,5),v4(d,6),v4(d,7),v4(d,8),v4(d,9),v4(d,10),v4(d,11),v4(d,12),v4(d,13),v4(d,14),v4(d,15),v4(d,16),v4(d,17),v4(d,18),v4(d,19),v4(d,20))
        self.compStrideC = UInt32(cs[1]); self.compStrideD = UInt32(cs[2]); self.compStrideH = UInt32(cs[3]); self.compStrideW = UInt32(cs[4])
        self.outStrideC = UInt32(os[1]); self.outStrideD = UInt32(os[2]); self.outStrideH = UInt32(os[3]); self.outStrideW = UInt32(os[4])
    }
}

private struct LPWarpFSParamsSwift {
    var kpDelta: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var fsStrideC: UInt32; var fsStrideD: UInt32; var fsStrideH: UInt32; var fsStrideW: UInt32
    var maskStrideC: UInt32; var maskStrideD: UInt32; var maskStrideH: UInt32; var maskStrideW: UInt32
    var outStrideC: UInt32; var outStrideH: UInt32; var outStrideW: UInt32
    var pad: UInt32 = 0
    init(kpSource s: [SIMD3<Float>], kpDriving d: [SIMD3<Float>], fsStrides fs: [Int], maskStrides ms: [Int], outStrides os: [Int]) {
        func d4(_ i: Int) -> SIMD4<Float> { let v = s[i] - d[i]; return SIMD4(v.x, v.y, v.z, 0) }
        self.kpDelta = (d4(0),d4(1),d4(2),d4(3),d4(4),d4(5),d4(6),d4(7),d4(8),d4(9),d4(10),d4(11),d4(12),d4(13),d4(14),d4(15),d4(16),d4(17),d4(18),d4(19),d4(20))
        self.fsStrideC = UInt32(fs[1]); self.fsStrideD = UInt32(fs[2]); self.fsStrideH = UInt32(fs[3]); self.fsStrideW = UInt32(fs[4])
        self.maskStrideC = UInt32(ms[1]); self.maskStrideD = UInt32(ms[2]); self.maskStrideH = UInt32(ms[3]); self.maskStrideW = UInt32(ms[4])
        self.outStrideC = UInt32(os[1]); self.outStrideH = UInt32(os[2]); self.outStrideW = UInt32(os[3])
    }
}

private struct LPOccParamsSwift { var featStrideC, featStrideH, featStrideW, occStrideH, occStrideW: UInt32 }
private struct LPCopyRGBParamsSwift { var strideC, strideH, strideW: UInt32 }

// MARK: - CoreML LivePortrait Baker

final class LivePortraitBaker {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let buildHGPSO: MTLComputePipelineState
    private let warpFSPSO: MTLComputePipelineState
    private let applyOccPSO: MTLComputePipelineState
    private let copyRGBPSO: MTLComputePipelineState

    private let modelF: MLModel
    private let modelM: MLModel
    private let modelS: MLModel
    private let modelWcore: MLModel
    private let modelWtail: MLModel
    private let modelG: MLModel

    private let hgInBuffer: MTLBuffer; private let hgInArray: MLMultiArray
    private let maskBuffer: MTLBuffer; private let maskArray: MLMultiArray
    private let occBuffer: MTLBuffer; private let occArray: MLMultiArray
    private let warpedBuffer: MTLBuffer; private let warpedArray: MLMultiArray
    private let featBuffer: MTLBuffer; private let featArray: MLMultiArray
    private let imgBuffer: MTLBuffer; private let imgArray: MLMultiArray
    private let kpPairArray: MLMultiArray
    private let wcoreOpts = MLPredictionOptions()
    private let wtailOpts = MLPredictionOptions()
    private let gOpts = MLPredictionOptions()

    private static func allocZeroCopy(device: MTLDevice, shape: [Int]) throws -> (MTLBuffer, MLMultiArray) {
        var strides = [Int](repeating: 1, count: shape.count)
        for i in stride(from: shape.count - 2, through: 0, by: -1) { strides[i] = strides[i + 1] * shape[i + 1] }
        let count = shape.reduce(1, *)
        let bytes = ((count * 2 + 4095) / 4096) * 4096
        var ptr: UnsafeMutableRawPointer?
        posix_memalign(&ptr, 4096, bytes)
        let buf = device.makeBuffer(bytesNoCopy: ptr!, length: bytes, options: .storageModeShared) { p, _ in free(p) }!
        let arr = try MLMultiArray(dataPointer: ptr!, shape: shape.map { NSNumber(value: $0) }, dataType: .float16, strides: strides.map { NSNumber(value: $0) })
        return (buf, arr)
    }

    init(device: MTLDevice, commandQueue: MTLCommandQueue, modelDir: URL) throws {
        self.device = device
        self.commandQueue = commandQueue
        let library = try device.makeLibrary(source: lpComputeMetalSource, options: nil)
        self.buildHGPSO = try device.makeComputePipelineState(function: library.makeFunction(name: "lpBuildHGInput")!)
        self.warpFSPSO = try device.makeComputePipelineState(function: library.makeFunction(name: "lpWarpFeatureVolume")!)
        self.applyOccPSO = try device.makeComputePipelineState(function: library.makeFunction(name: "lpApplyOcclusion")!)
        self.copyRGBPSO = try device.makeComputePipelineState(function: library.makeFunction(name: "lpCopyGeneratedToTexture")!)

        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        self.modelF = try MLModel(contentsOf: modelDir.appendingPathComponent("F.mlmodelc"), configuration: cfg)
        self.modelM = try MLModel(contentsOf: modelDir.appendingPathComponent("M.mlmodelc"), configuration: cfg)
        self.modelS = try MLModel(contentsOf: modelDir.appendingPathComponent("S.mlmodelc"), configuration: cfg)
        self.modelWcore = try MLModel(contentsOf: modelDir.appendingPathComponent("Wcore.mlmodelc"), configuration: cfg)
        self.modelWtail = try MLModel(contentsOf: modelDir.appendingPathComponent("Wtail.mlmodelc"), configuration: cfg)
        self.modelG = try MLModel(contentsOf: modelDir.appendingPathComponent("G.mlmodelc"), configuration: cfg)

        (hgInBuffer, hgInArray) = try Self.allocZeroCopy(device: device, shape: [1, 110, 16, 64, 64])
        (maskBuffer, maskArray) = try Self.allocZeroCopy(device: device, shape: [1, 22, 16, 64, 64])
        (occBuffer, occArray) = try Self.allocZeroCopy(device: device, shape: [1, 1, 64, 64])
        (warpedBuffer, warpedArray) = try Self.allocZeroCopy(device: device, shape: [1, 512, 64, 64])
        (featBuffer, featArray) = try Self.allocZeroCopy(device: device, shape: [1, 256, 64, 64])
        (imgBuffer, imgArray) = try Self.allocZeroCopy(device: device, shape: [1, 3, 512, 512])
        self.kpPairArray = try MLMultiArray(shape: [1, 126], dataType: .float16)

        wcoreOpts.outputBackings = ["mask": maskArray, "occlusion": occArray]
        wtailOpts.outputBackings = ["feature": featArray]
        gOpts.outputBackings = ["image": imgArray]
    }

    func bakeAndSave(
        photoPath: String,
        id: String,
        name: String,
        packURL: URL,
        thumbURL: URL,
        onProgress: @escaping (Double, String) -> Void
    ) throws -> (pack: LivePortraitPack, packBytes: Int64, rimHex: String) {
        onProgress(0.05, LT("Анализ портрета..."))
        guard let nsImg = NSImage(contentsOfFile: photoPath),
              let rawCG = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw NSError(domain: "LivePortrait", code: 2, userInfo: [NSLocalizedDescriptionKey: LT("Не удалось открыть изображение")])
        }
        let (img256, orig512RGBA) = Self.cropPortrait(cgImage: rawCG)

        var rgba = [UInt8](repeating: 0, count: 256 * 256 * 4)
        let ctx = CGContext(data: &rgba, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 256 * 4,
                            space: livePortraitSRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(img256, in: CGRect(x: 0, y: 0, width: 256, height: 256))

        let imgArr = try MLMultiArray(shape: [1, 3, 256, 256], dataType: .float16)
        let ptr = imgArr.dataPointer.assumingMemoryBound(to: LPFloat16.self)
        let sC = imgArr.strides[1].intValue, sH = imgArr.strides[2].intValue, sW = imgArr.strides[3].intValue
        for y in 0..<256 {
            for x in 0..<256 {
                let p = (y * 256 + x) * 4, b = y * sH + x * sW
                ptr[0 * sC + b] = LPFloat16(Float(rgba[p]) / 255.0)
                ptr[1 * sC + b] = LPFloat16(Float(rgba[p + 1]) / 255.0)
                ptr[2 * sC + b] = LPFloat16(Float(rgba[p + 2]) / 255.0)
            }
        }

        let fOut = try modelF.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": imgArr]))
        let mOut = try modelM.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": imgArr]))
        let fsArr = fOut.featureValue(for: "f_s")!.multiArrayValue!
        let compArr = fOut.featureValue(for: "compressed")!.multiArrayValue!
        let fsBuf = copyToBuf(fsArr), compBuf = copyToBuf(compArr)

        let basePitch = headposeToDegree(mOut.featureValue(for: "pitch")!.multiArrayValue!)
        let baseYaw = headposeToDegree(mOut.featureValue(for: "yaw")!.multiArrayValue!)
        let baseRoll = headposeToDegree(mOut.featureValue(for: "roll")!.multiArrayValue!)
        let scale = readF16(mOut.featureValue(for: "scale")!.multiArrayValue!, 0)
        let tArr = mOut.featureValue(for: "t")!.multiArrayValue!
        let tVec = SIMD3<Float>(readF16(tArr, 0), readF16(tArr, 1), readF16(tArr, 2))
        let kpArr = mOut.featureValue(for: "kp")!.multiArrayValue!
        let expArr = mOut.featureValue(for: "exp")!.multiArrayValue!
        var kpC = [SIMD3<Float>](repeating: .zero, count: 21)
        var expS = [SIMD3<Float>](repeating: .zero, count: 21)
        for i in 0..<21 {
            kpC[i] = SIMD3(readF16(kpArr, i*3), readF16(kpArr, i*3+1), readF16(kpArr, i*3+2))
            expS[i] = SIMD3(readF16(expArr, i*3), readF16(expArr, i*3+1), readF16(expArr, i*3+2))
        }
        let kpS = Self.transformKeypoints(kp: kpC, exp: expS, pitchDeg: basePitch, yawDeg: baseYaw, rollDeg: baseRoll, scale: scale, t: tVec)

        // Measure once in the model crop. The grid, blinks and speech strips
        // must agree on the same relaxed mouth when the audio starts or stops.
        let restingJawOffset = LivePortraitArticulation(source: img256).restingJawOffset
        func synth(_ c: LivePortraitControl) throws -> MTLTexture {
            try renderSingle(
                fsBuf: fsBuf, fsStrides: fsArr.strides.map(\.intValue),
                compBuf: compBuf, compStrides: compArr.strides.map(\.intValue),
                kpC: kpC, expS: expS, kpS: kpS,
                basePitch: basePitch, baseYaw: baseYaw, baseRoll: baseRoll,
                scale: scale, tVec: tVec, restingJawOffset: restingJawOffset, ctrl: c
            )
        }

        // 1. 11x7 2D gaze & head-turn grid with clean LivePortrait limits (keeps right/left sides equally crisp)
        let isTiltedPose = abs(baseRoll) > 10.0
        let absYawCap: Float = isTiltedPose ? 27.5 : 30.8
        let maxDeltaYaw: Float = isTiltedPose ? 19.8 : 24.8
        let minDeepYaw: Float = isTiltedPose ? 10.5 : 16.0
        let absPitchUpCap: Float = isTiltedPose ? 15.0 : 18.0
        let absPitchDownCap: Float = isTiltedPose ? 20.0 : 26.0
        let maxDeltaPitch: Float = isTiltedPose ? 15.0 : 19.0
        let minDeepPitch: Float = isTiltedPose ? 7.0 : 10.5

        let maxYawLeft   = min(maxDeltaYaw, max(minDeepYaw, absYawCap - baseYaw))
        let maxYawRight  = min(maxDeltaYaw, max(minDeepYaw, absYawCap + baseYaw))
        let maxPitchUp   = min(maxDeltaPitch, max(minDeepPitch, absPitchUpCap + basePitch))
        let maxPitchDown = isTiltedPose ? minDeepPitch : min(maxDeltaPitch, max(minDeepPitch, absPitchDownCap - basePitch))

        // Keep the first step and roll unchanged for idle motion, speech
        // and the return to centre. Spend the extra yaw only on wider turns.
        let extraLeft: Float = isTiltedPose ? 0 : min(4.4, max(0, 35.2 - baseYaw - maxYawLeft))
        let extraRight: Float = isTiltedPose ? 0 : min(5.0, max(0, 35.2 + baseYaw - maxYawRight))

        func safeGridControl(r: Int, c: Int, blinkAmt: Float = 0) -> LivePortraitControl {
            let nx = Float(LivePortraitLayout.centerCol - c) / Float(LivePortraitLayout.centerCol)
            let ny = Float(r - LivePortraitLayout.centerRow) / Float(LivePortraitLayout.centerRow)
            let safeYaw = nx >= 0 ? nx * maxYawLeft : nx * maxYawRight
            let outer = max(0, (abs(nx) - 0.2) / 0.8)
            // Wide down-turns squash the lower face; ease both angles on the diagonals only.
            let diagonal = 1 - 0.2 * LivePortraitControl.sstep(0.4, 1, abs(nx)) * LivePortraitControl.sstep(0.4, 1, max(0, ny))
            let yaw = (safeYaw + outer * (nx >= 0 ? extraLeft : -extraRight)) * diagonal
            // Reserve the extra nod for the lower rows. On a wide turn the
            // far cheek foreshortens earlier, especially beside the nose.
            let room = isTiltedPose ? 0 : min(5.0, max(0, 25 - basePitch - maxPitchDown))
            let nod = room * max(0, ny) * max(0, ny) * (1 - 0.72 * nx * nx)
            let pitch = ny < 0 ? ny * maxPitchUp : ny * maxPitchDown
            let safePitch = (pitch + nod) * diagonal
            let lostYaw = nx * maxDeltaYaw - safeYaw
            let lostPitch = ny * maxDeltaPitch - pitch
            let rollK: Float = isTiltedPose ? 0.16 : 0.24
            let rawPupilX = -(nx * 7.9 + lostYaw * 0.18)
            // Downward gaze already lowers the upper lid. Compensate for
            // the extra droop from pitching the head, fading to zero on closure.
            let downward = min(1, max(0, safePitch / 19.0))
            let upward = max(0, -ny) * min(1, blinkAmt / 16.5)
            let closeBoost = blinkAmt > 10 ? Float(2.2) : Float(0)
            let opening = downward * (1 - min(1, blinkAmt / 16.5))
            let rawPupilY = -(ny * 6.0 + lostPitch * 0.14) * (1 - 0.65 * upward)
            let gazeDirect = max(0.0, 1.0 - hypot(nx, ny))
            return LivePortraitControl(
                yawDeg: yaw, pitchDeg: safePitch, rollDeg: -safeYaw * rollK * diagonal,
                pupilX: max(-9.0, min(9.0, rawPupilX)), pupilY: max(-6.4, min(7.2, rawPupilY)),
                blink: blinkAmt - 4.5 * opening + 4.2 * upward + closeBoost,
                eyebrow: max(0, -safePitch * 0.15 + 2.5 * downward),
                smile: 0.10 + gazeDirect * 0.06
            )
        }

        onProgress(0.08, LT("Генерация 2D-ракурсов..."))
        var poseGrid = [[MTLTexture]]()
        var poseEyes = [[LivePortraitEyePoseBox]]()
        var measurements = [[LivePortraitFaceFit?]]()
        for r in 0..<LivePortraitLayout.gridRows {
            var rowT = [MTLTexture]()
            var rowE = [LivePortraitEyePoseBox]()
            var samples = [LivePortraitFaceFit?]()
            for c in 0..<LivePortraitLayout.gridCols {
                let tex = try synth(safeGridControl(r: r, c: c))
                let (eyes, fit) = detectEyes(from: tex)
                samples.append(fit)
                rowT.append(tex)
                rowE.append(eyes)
            }
            poseGrid.append(rowT)
            poseEyes.append(rowE)
            measurements.append(samples)
            let frac = Double(r + 1) / Double(LivePortraitLayout.gridRows)
            onProgress(0.08 + frac * 0.24, LT("Генерация 2D-ракурсов..."))
        }
        let fit = LivePortraitPoseFit(measurements)
        for r in poseGrid.indices {
            for c in poseGrid[r].indices where measurements[r][c] != nil {
                let adjusted = fit.apply(safeGridControl(r: r, c: c), row: r, col: c)
                guard simd_length(adjusted.lidBias) > 0.15 || simd_length(adjusted.irisBias) > 0.12 else { continue }
                let texture = try synth(adjusted)
                let (box, measured) = detectEyes(from: texture)
                if measured != nil {
                    poseGrid[r][c] = texture
                    poseEyes[r][c] = box
                }
            }
        }
        let neutralTex = poseGrid[LivePortraitLayout.centerRow][LivePortraitLayout.centerCol]

        // 2. Unified Reactions & Expressions (40-frame cycles)
        onProgress(0.54, LT("Улыбки, поцелуи и эмоции..."))
        let poseK: Float = isTiltedPose ? 0.65 : 1.0
        func bakeCycle(frames count: Int, _ make: (Float) -> LivePortraitControl) throws -> [MTLTexture] {
            var arr = [MTLTexture]()
            for i in 1...count {
                let control = make(Float(i) / Float(count + 1))
                arr.append(try synth(fit.front?.expression(control) ?? control))
            }
            return arr
        }

        // Independent envelopes let the gaze lead and the smile linger.
        // Synthesize the entire face to keep cheeks, lids and jaw registered.
        let reactionFrames = try LivePortraitLayout.cycles.flatMap { mood in
            try bakeCycle(frames: LivePortraitLayout.reactionSteps) { u in
                LivePortraitControl.reaction(mood, at: u, poseK: poseK, isTiltedPose: isTiltedPose)
            }
        }


        // 3. Audio-driven Lip-Sync Viseme Ramps ("A" open, "O/U" round, "E/I" wide) calibrated on real speech
        onProgress(0.74, LT("Виземы речи и моргания..."))
        let jawK: Float = isTiltedPose ? 0.78 : 1.0
        // Match the grid centre, including its smile and stitching transform.
        // Only the jaw and lip landmarks differ between these complete portraits.
        let sstep = LivePortraitControl.sstep
        func bakeStrip(steps: Int, _ make: (Float) -> LivePortraitControl) throws -> [MTLTexture] {
            var arr = [MTLTexture]()
            for i in 1...steps { arr.append(try synth(make(sstep(0, 1, Float(i) / Float(steps))))) }
            return arr
        }
        let lipOpenFrames = try bakeStrip(steps: 10) { t in
            LivePortraitControl(smile: 0.16, mouthAaa: 47 * jawK * t, mouthEee: 2 * t, articulationOnly: true)
        }
        let lipRoundFrames = try bakeStrip(steps: 8) { t in
            // The lips protrude before the jaw drops. A narrow У and an
            // open О both need a rounded contour, even at different apertures.
            let contour = t * (1.85 - 0.85 * t)
            return LivePortraitControl(smile: 0.16, mouthAaa: 30 * jawK * t,
                                       mouthWoo: 13 * jawK * contour, articulationOnly: true)
        }
        let lipWideFrames = try bakeStrip(steps: 8) { t in
            LivePortraitControl(smile: 0.16, mouthAaa: 37 * jawK * t, mouthEee: 10 * t, articulationOnly: true)
        }

        // Consonants use the identical stitched rest pose as the vowel strips.
        let consonantFrames = try LivePortraitConsonant.allCases.map { sound in
            let c: LivePortraitControl
            switch sound {
            case .bilabial:
                c = LivePortraitControl(smile: 0.16, mouthAaa: -5 * jawK, mouthWoo: 1.4,
                                        articulationOnly: true)
            case .labiodental:
                c = LivePortraitControl(smile: 0.16, mouthAaa: 3 * jawK, mouthEee: 3,
                                        articulationOnly: true, lowerLipTuck: 1)
            case .sibilant:
                c = LivePortraitControl(smile: 0.16, mouthAaa: 7 * jawK, mouthEee: 4.5,
                                        articulationOnly: true)
            case .postalveolar:
                // Ш/Ж/Щ/Ч project the lips without opening as far as У.
                c = LivePortraitControl(smile: 0.16, mouthAaa: 8 * jawK, mouthWoo: 6.5 * jawK,
                                        articulationOnly: true)
            case .dental:
                // The tongue stops the airflow. Leave the lips loosely parted.
                c = LivePortraitControl(smile: 0.16, mouthAaa: 5 * jawK, mouthEee: 0.8,
                                        articulationOnly: true)
            case .affricate:
                // Ц starts narrower than С and releases into a spread hiss.
                c = LivePortraitControl(smile: 0.16, mouthAaa: 2 * jawK, mouthEee: 5.5,
                                        articulationOnly: true)
            }
            return try synth(c)
        }

        // 4. 18 subtle authentic 3x3 x 2-phase blink anchors
        var blinkFrames = [MTLTexture]()
        for blinkAmt in [Float(9.0), Float(16.5)] {
            for (r, c) in LivePortraitLayout.blinkAnchors {
                blinkFrames.append(try synth(fit.apply(safeGridControl(r: r, c: c, blinkAmt: blinkAmt), row: r, col: c, blink: blinkAmt)))
            }
        }

        // 5. Color calibration, multi-scale detail restoration, Vision foreground alpha, ASTC 4x4 compression
        onProgress(0.84, LT("Восстановление деталей и сжатие ASTC..."))
        var neuBytes = [UInt8](repeating: 255, count: 512 * 512 * 4)
        neutralTex.getBytes(&neuBytes, bytesPerRow: 512 * 4, from: MTLRegionMake2D(0, 0, 512, 512), mipmapLevel: 0)
        // Embed foreground mask on neutral frame ONCE (no per-frame matte jitter on ears/hair!)
        Self.embedForegroundAlpha(&neuBytes)
        let neutralEyes = poseEyes[LivePortraitLayout.centerRow][LivePortraitLayout.centerCol]
        let yGain: Float, yBias: Float, cbBias: Float, crBias: Float
        if let src = Self.faceYCbCrStats(rgba512: orig512RGBA, maskRGBA512: neuBytes, eyes: neutralEyes),
           let gen = Self.faceYCbCrStats(rgba512: neuBytes, maskRGBA512: neuBytes, eyes: neutralEyes) {
            yGain = min(1.18, max(0.86, 1.0 + ((src.yStd / max(0.02, gen.yStd)) - 1.0) * 0.65))
            yBias = (src.yMean - gen.yMean) * 0.65 + gen.yMean * (1.0 - yGain)
            cbBias = (src.cbMean - gen.cbMean) * 0.65
            crBias = (src.crMean - gen.crMean) * 0.65
        } else {
            (yGain, yBias, cbBias, crBias) = (1, 0, 0, 0)
        }
        var refBytes = neuBytes
        Self.applyYCbCrCalibration(&refBytes, yGain: yGain, yBias: yBias, cbBias: cbBias, crBias: crBias)
        let (origL, origR) = Self.measureFaceHalvesSharpness(orig512RGBA, eyes: neutralEyes)
        let (neuL, neuR) = Self.measureFaceHalvesSharpness(refBytes, eyes: neutralEyes)
        let origMean = max(35.0, 0.5 * (origL + origR))
        let neuMean = max(20.0, 0.5 * (neuL + neuR))
        let targetFace = min(origMean * 0.88, max(neuMean * 1.45, origMean * 0.76))
        let targetL = min(max(origL * 0.90, targetFace * 0.88), targetFace * 1.12)
        let targetR = min(max(origR * 0.90, targetFace * 0.88), targetFace * 1.12)

        func calibrateSliceDetail(_ bytes: inout [UInt8], eyes: LivePortraitEyePoseBox) {
            let (curL, curR) = Self.measureFaceHalvesSharpness(bytes, eyes: eyes)
            let rawBL = curL < targetL * 0.98 ? Float((sqrt(targetL / max(15.0, curL)) - 1.0) * 0.7) : Float(0.0)
            let rawBR = curR < targetR * 0.98 ? Float((sqrt(targetR / max(15.0, curR)) - 1.0) * 0.7) : Float(0.0)
            let boostL = min(0.6, max(0.0, rawBL))
            let boostR = min(0.6, max(0.0, rawBR))
            if max(boostL, boostR) > 0.04 {
                let eyeMid = (eyes.leftCenter + eyes.rightCenter) * 0.5
                let eyeSpan = max(0.08, simd_length(eyes.rightCenter - eyes.leftCenter))
                Self.restoreLuminanceDetailAdaptive(
                    &bytes,
                    boostL: boostL,
                    boostR: boostR,
                    splitX: eyeMid.x * 512.0,
                    blendHalfW: max(32.0, eyeSpan * 512.0 * 0.70)
                )
            }
        }

        calibrateSliceDetail(&refBytes, eyes: neutralEyes)
        let neutralFg256 = Self.downsampleAlpha256(rgba512: refBytes)

        let allUnique: [MTLTexture] = poseGrid.flatMap { $0 }
            + lipOpenFrames + lipRoundFrames + lipWideFrames
            + blinkFrames + consonantFrames + reactionFrames

        let useASTC = device.supportsFamily(.apple2)
        var slicePayloads = [Data](repeating: Data(), count: allUnique.count)
        var gridPostRGBA = [[UInt8]](repeating: [], count: LivePortraitLayout.gridCount)
        let neutralPostBytes = refBytes

        // Process LUT, uniform left/right detail restoration & opaque top-down ASTC 4x4 in parallel
        let payloadLock = NSLock()
        let sem = DispatchSemaphore(value: 4)
        var doneCount = 0
        DispatchQueue.concurrentPerform(iterations: allUnique.count) { i in
            sem.wait()
            defer { sem.signal() }
            autoreleasepool {
                var bytes = [UInt8](repeating: 255, count: 512 * 512 * 4)
                let isNeutral = (i == Int(LivePortraitLayout.neutralSlice))
                if isNeutral {
                    bytes = refBytes
                } else {
                    allUnique[i].getBytes(&bytes, bytesPerRow: 512 * 4, from: MTLRegionMake2D(0, 0, 512, 512), mipmapLevel: 0)
                    Self.applyYCbCrCalibration(&bytes, yGain: yGain, yBias: yBias, cbBias: cbBias, crBias: crBias)
                    let eyesForSlice: LivePortraitEyePoseBox
                    if i < LivePortraitLayout.gridCount {
                        let r = i / LivePortraitLayout.gridCols, c = i % LivePortraitLayout.gridCols
                        eyesForSlice = poseEyes[r][c]
                    } else if (Int(LivePortraitLayout.blinkBase)..<LivePortraitLayout.baseSlices).contains(i) {
                        let aIdx = (i - Int(LivePortraitLayout.blinkBase)) % LivePortraitLayout.blinkAnchors.count
                        let (ar, ac) = LivePortraitLayout.blinkAnchors[aIdx]
                        eyesForSlice = poseEyes[ar][ac]
                    } else {
                        eyesForSlice = neutralEyes
                    }
                    calibrateSliceDetail(&bytes, eyes: eyesForSlice)
                }
                let encoded: Data
                if useASTC, let astc = LivePortraitPackIO.encodeASTC4x4(rgbaBytes: bytes) {
                    encoded = astc
                } else {
                    encoded = Data(bytes)
                }
                payloadLock.lock()
                slicePayloads[i] = encoded
                if i < LivePortraitLayout.gridCount {
                    gridPostRGBA[i] = bytes
                }
                doneCount += 1
                let curDone = doneCount
                payloadLock.unlock()
                if curDone % 25 == 0 || curDone == allUnique.count {
                    let f = Double(curDone) / Double(allUnique.count)
                    onProgress(0.60 + f * 0.14, LT("Восстановление деталей и сжатие ASTC..."))
                }
            }
        }

        // Compute 2-pass over-relaxed bidirectional Optical Flow across all 11x7 grid neighbors (eliminates hair/ear/collar ghosting!)
        onProgress(0.75, LT("Оптический поток ракурсов..."))
        let flowPayloads = LivePortraitPackIO.bakeGridOpticalFlows(
            device: device,
            queue: commandQueue,
            gridRGBA: gridPostRGBA,
            rows: LivePortraitLayout.gridRows,
            cols: LivePortraitLayout.gridCols
        ) { frac in
            onProgress(0.75 + frac * 0.14, LT("Оптический поток ракурсов..."))
        }
        gridPostRGBA.removeAll(keepingCapacity: false)

        onProgress(0.89, LT("Оптический поток эмоций..."))
        let reactionFlowPayloads = LivePortraitPackIO.bakeReactionOpticalFlows(
            reactionFrames: reactionFrames
        ) { frac in
            onProgress(0.89 + frac * 0.08, LT("Оптический поток эмоций..."))
        }

        // Save 160x160 circular thumbnail + compute adaptive rimColor + prebake 256x256 hairMask
        onProgress(0.97, LT("Сохранение пака портрета..."))
        let rimColor = Self.computeRimColor(fromRGBA: neutralPostBytes)
        let rimHex = String(format: "#%02X%02X%02X",
                            Int(min(255, max(0, rimColor.x * 255))),
                            Int(min(255, max(0, rimColor.y * 255))),
                            Int(min(255, max(0, rimColor.z * 255))))
        let hairMaskBytes = Self.buildHairMaskBytes(neutralRGBA: neutralPostBytes)
        Self.saveThumbnail(rgba512: neutralPostBytes, to: thumbURL)

        let packBytes = try LivePortraitPackIO.savePack(
            url: packURL,
            useASTC: useASTC,
            slicePayloads: slicePayloads,
            neutralFgMask: Data(neutralFg256),
            flowPayloads: flowPayloads,
            reactionFlowPayloads: reactionFlowPayloads,
            poseEyes: poseEyes,
            hairMaskBytes: hairMaskBytes,
            rimColor: rimColor
        )
        guard let loaded = LivePortraitPackIO.loadPack(device: device, queue: commandQueue, url: packURL, thumbURL: thumbURL, id: id, name: name) else {
            throw NSError(domain: "LivePortrait", code: 3, userInfo: [NSLocalizedDescriptionKey: LT("Ошибка загрузки сохранённого пака")])
        }
        return (loaded, packBytes, rimHex)
    }

    // MARK: - Image & CoreML Helpers

    private func renderSingle(
        fsBuf: MTLBuffer, fsStrides: [Int], compBuf: MTLBuffer, compStrides: [Int],
        kpC: [SIMD3<Float>], expS: [SIMD3<Float>], kpS: [SIMD3<Float>],
        basePitch: Float, baseYaw: Float, baseRoll: Float,
        scale: Float, tVec: SIMD3<Float>, restingJawOffset: Float, ctrl: LivePortraitControl
    ) throws -> MTLTexture {
        var expD = expS
        var dPitch = ctrl.pitchDeg, dYaw = ctrl.yawDeg, dRoll = ctrl.rollDeg
        let smile = ctrl.smile
        expD[20].y += smile * -0.01; expD[14].y += smile * -0.02
        expD[17].y += smile * 0.0065; expD[17].z += smile * 0.003
        expD[13].y += smile * -0.00275; expD[16].y += smile * -0.00275
        expD[3].y += smile * -0.0035; expD[7].y += smile * -0.0035

        // Stitching can translate the whole head in response to an open jaw.
        // During speech, apply the local expression after fitting the resting pose.
        func articulate(_ points: inout [SIMD3<Float>], factor: Float) {
            let jaw = ctrl.mouthAaa * factor
            let wide = ctrl.mouthEee * factor
            let round = ctrl.mouthWoo * factor
            points[19] += SIMD3(0, jaw * 0.001, jaw * 0.0001)
            points[17] += SIMD3(0, -jaw * 0.0001, -round * 0.0005)
            points[20] += SIMD3(0, -wide * 0.001, -wide * 0.001)
            // В/Ф bring the lower lip inward towards the upper incisors.
            let tuck = ctrl.lowerLipTuck * factor
            points[19].z += 0.006 * tuck
            points[17].y -= 0.004 * tuck
            points[14].y += (round - wide) * 0.001
            points[3].y -= round * 0.0005
            points[7].y -= round * 0.0005
        }
        if !ctrl.articulationOnly {
            articulate(&expD, factor: 1)
            dPitch -= ctrl.mouthAaa * 0.05
        }

        expD[11].y += ctrl.wink * 0.001; expD[13].y += ctrl.wink * -0.0003
        expD[17].x += ctrl.wink * 0.0003; expD[17].y += ctrl.wink * 0.0003; expD[3].y += ctrl.wink * -0.0003
        dRoll -= ctrl.wink * 0.1; dYaw -= ctrl.wink * 0.1

        if ctrl.winkR != 0 {
            expD[15].y += ctrl.winkR * 0.001; expD[16].y += ctrl.winkR * -0.0003
            expD[17].x -= ctrl.winkR * 0.00025; expD[17].y += ctrl.winkR * 0.00025; expD[7].y += ctrl.winkR * -0.0003
        }
        if ctrl.kissPucker != 0 {
            let k = ctrl.kissPucker
            expD[14].y += k * 0.011; expD[14].z += k * -0.004
            expD[17].z += k * -0.013; expD[17].y += k * -0.004
            expD[20].z += k * 0.006; expD[19].y += k * -0.0045
            expD[3].y += k * -0.003; expD[7].y += k * -0.003
        }
        if ctrl.browAsym != 0 {
            expD[1].y += ctrl.browAsym * 0.0055; expD[2].y += ctrl.browAsym * 0.0012
        }

        // In LivePortrait, the outer (temple-side) eye travels much farther per unit than the inner (nose-side) eye.
        if ctrl.pupilX > 0 {
            expD[11].x += ctrl.pupilX * 0.00155
            expD[15].x += ctrl.pupilX * 0.00038
        } else {
            expD[11].x += ctrl.pupilX * 0.00038
            expD[15].x += ctrl.pupilX * 0.00155
        }
        expD[11].y += ctrl.pupilY * -0.001; expD[15].y += ctrl.pupilY * -0.001

        expD[11].x += ctrl.irisBias.x * 0.00085
        expD[15].x += ctrl.irisBias.y * 0.00085
        let eyes = -ctrl.blink - ctrl.lidBias
        expD[11].y += eyes.x * -0.001; expD[13].y += (eyes.x - ctrl.pupilY * 0.16) * 0.0003
        expD[15].y += eyes.y * -0.001; expD[16].y += (eyes.y - ctrl.pupilY * 0.16) * 0.0003

        if ctrl.eyebrow > 0 {
            expD[1].y += ctrl.eyebrow * 0.001; expD[2].y += ctrl.eyebrow * -0.001
        } else if ctrl.eyebrow < 0 {
            // Pull brows down symmetrically with gentle inward knit for stern/angry expressions.
            expD[1].y += ctrl.eyebrow * 0.0011; expD[2].y += ctrl.eyebrow * -0.0011
            expD[1].x += ctrl.eyebrow * -0.00035; expD[2].x += ctrl.eyebrow * 0.00035
        }

        let rotBase = Self.rotMat(pitchDeg: basePitch, yawDeg: baseYaw, rollDeg: baseRoll)
        let rotDelta = Self.rotMat(pitchDeg: dPitch, yawDeg: dYaw, rollDeg: dRoll)
        var kpD = Self.transformKeypoints(kp: kpC, exp: expD, rotT: rotDelta * rotBase, scale: scale, t: tVec)
        let kpPtr = kpPairArray.dataPointer.assumingMemoryBound(to: LPFloat16.self)
        for i in 0..<21 {
            kpPtr[i*3] = LPFloat16(kpS[i].x); kpPtr[i*3+1] = LPFloat16(kpS[i].y); kpPtr[i*3+2] = LPFloat16(kpS[i].z)
            kpPtr[63+i*3] = LPFloat16(kpD[i].x); kpPtr[63+i*3+1] = LPFloat16(kpD[i].y); kpPtr[63+i*3+2] = LPFloat16(kpD[i].z)
        }
        let sOut = try modelS.prediction(from: MLDictionaryFeatureProvider(dictionary: ["kp_pair": kpPairArray]))
        let dArr = sOut.featureValue(for: "delta")!.multiArrayValue!
        let dtx = readF16(dArr, 63), dty = readF16(dArr, 64)
        for i in 0..<21 {
            kpD[i].x += readF16(dArr, i*3) + dtx; kpD[i].y += readF16(dArr, i*3+1) + dty; kpD[i].z += readF16(dArr, i*3+2)
        }

        if ctrl.articulationOnly { articulate(&kpD, factor: scale) }

        // Apply after stitching so a lip seal does not rotate the head.
        // Ease off the correction as the jaw opens to preserve the vowel range.
        let opening = min(1, max(0, ctrl.mouthAaa / 36))
        let closure = restingJawOffset * scale * (1 - 0.75 * opening)
        kpD[19] -= SIMD3(0, closure, closure * 0.1)
        kpD[17].y += closure * 0.1

        var hgP = LPBuildHGParamsSwift(kpSource: kpS, kpDriving: kpD, compStrides: compStrides, outStrides: hgInArray.strides.map(\.intValue))
        if let cmd = commandQueue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() {
            enc.setComputePipelineState(buildHGPSO)
            enc.setBuffer(compBuf, offset: 0, index: 0); enc.setBuffer(hgInBuffer, offset: 0, index: 1)
            enc.setBytes(&hgP, length: MemoryLayout<LPBuildHGParamsSwift>.stride, index: 2)
            enc.dispatchThreads(MTLSize(width: 64, height: 64, depth: 16), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 2))
            enc.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
        }
        _ = try modelWcore.prediction(from: MLDictionaryFeatureProvider(dictionary: ["hg_in": hgInArray]), options: wcoreOpts)

        var wP = LPWarpFSParamsSwift(kpSource: kpS, kpDriving: kpD, fsStrides: fsStrides, maskStrides: maskArray.strides.map(\.intValue), outStrides: warpedArray.strides.map(\.intValue))
        if let cmd = commandQueue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() {
            enc.setComputePipelineState(warpFSPSO)
            enc.setBuffer(fsBuf, offset: 0, index: 0); enc.setBuffer(maskBuffer, offset: 0, index: 1); enc.setBuffer(warpedBuffer, offset: 0, index: 2)
            enc.setBytes(&wP, length: MemoryLayout<LPWarpFSParamsSwift>.stride, index: 3)
            enc.dispatchThreads(MTLSize(width: 64, height: 64, depth: 16), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 2))
            enc.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
        }
        _ = try modelWtail.prediction(from: MLDictionaryFeatureProvider(dictionary: ["warped": warpedArray]), options: wtailOpts)

        var oP = LPOccParamsSwift(featStrideC: UInt32(featArray.strides[1].intValue), featStrideH: UInt32(featArray.strides[2].intValue), featStrideW: UInt32(featArray.strides[3].intValue), occStrideH: UInt32(occArray.strides[2].intValue), occStrideW: UInt32(occArray.strides[3].intValue))
        if let cmd = commandQueue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() {
            enc.setComputePipelineState(applyOccPSO)
            enc.setBuffer(featBuffer, offset: 0, index: 0); enc.setBuffer(occBuffer, offset: 0, index: 1)
            enc.setBytes(&oP, length: MemoryLayout<LPOccParamsSwift>.stride, index: 2)
            enc.dispatchThreads(MTLSize(width: 64, height: 64, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
        }
        _ = try modelG.prediction(from: MLDictionaryFeatureProvider(dictionary: ["feature": featArray]), options: gOpts)

        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 512, height: 512, mipmapped: false)
        td.usage = [.shaderRead, .shaderWrite]; td.storageMode = .shared
        let outTex = device.makeTexture(descriptor: td)!
        var cP = LPCopyRGBParamsSwift(strideC: UInt32(imgArray.strides[1].intValue), strideH: UInt32(imgArray.strides[2].intValue), strideW: UInt32(imgArray.strides[3].intValue))
        if let cmd = commandQueue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() {
            enc.setComputePipelineState(copyRGBPSO)
            enc.setBuffer(imgBuffer, offset: 0, index: 0); enc.setTexture(outTex, index: 0)
            enc.setBytes(&cP, length: MemoryLayout<LPCopyRGBParamsSwift>.stride, index: 1)
            enc.dispatchThreads(MTLSize(width: 512, height: 512, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
        }
        return outTex
    }

    private func detectEyes(from tex: MTLTexture) -> (LivePortraitEyePoseBox, LivePortraitFaceFit?) {
        var out = LivePortraitEyePoseBox()
        var bytes = [UInt8](repeating: 0, count: 512 * 512 * 4)
        tex.getBytes(&bytes, bytesPerRow: 512 * 4, from: MTLRegionMake2D(0, 0, 512, 512), mipmapLevel: 0)
        guard let cg = Self.makeRGB512CGImage(bytes) else { return (out, nil) }
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        let req = VNDetectFaceLandmarksRequest()
        guard (try? handler.perform([req])) != nil, let face = req.results?.first, let lm = face.landmarks else { return (out, nil) }
        let box = face.boundingBox
        func toUV(_ pt: CGPoint) -> SIMD2<Float> {
            SIMD2(Float(box.origin.x + pt.x * box.size.width), Float(1.0 - (box.origin.y + pt.y * box.size.height)))
        }
        if let le = lm.leftEye, !le.normalizedPoints.isEmpty {
            let pts = le.normalizedPoints.map(toUV)
            let c = pts.reduce(.zero, +) / Float(pts.count)
            let rx = max(0.032, ((pts.map(\.x).max() ?? c.x) - (pts.map(\.x).min() ?? c.x)) * 0.56)
            let ry = max(0.015, ((pts.map(\.y).max() ?? c.y) - (pts.map(\.y).min() ?? c.y)) * 0.72)
            out.leftCenter = c; out.leftRadius = SIMD2(rx, ry)
        }
        if let re = lm.rightEye, !re.normalizedPoints.isEmpty {
            let pts = re.normalizedPoints.map(toUV)
            let c = pts.reduce(.zero, +) / Float(pts.count)
            let rx = max(0.032, ((pts.map(\.x).max() ?? c.x) - (pts.map(\.x).min() ?? c.x)) * 0.56)
            let ry = max(0.015, ((pts.map(\.y).max() ?? c.y) - (pts.map(\.y).min() ?? c.y)) * 0.72)
            out.rightCenter = c; out.rightRadius = SIMD2(rx, ry)
        }
        out.eyeTilt = atan2(out.rightCenter.y - out.leftCenter.y, out.rightCenter.x - out.leftCenter.x)
        return (out, LivePortraitFaceFit(face))
    }

    private func copyToBuf(_ arr: MLMultiArray) -> MTLBuffer {
        var maxIdx = 0
        for d in 0..<arr.shape.count { maxIdx += (arr.shape[d].intValue - 1) * arr.strides[d].intValue }
        return device.makeBuffer(bytes: arr.dataPointer, length: (maxIdx + 1) * 2, options: .storageModeShared)!
    }
    private func readF16(_ arr: MLMultiArray, _ idx: Int) -> Float {
        Float(arr.dataPointer.assumingMemoryBound(to: LPFloat16.self)[idx])
    }
    private func headposeToDegree(_ arr: MLMultiArray) -> Float {
        let ptr = arr.dataPointer.assumingMemoryBound(to: LPFloat16.self)
        var maxV: Float = -1e9; var vals = [Float](repeating: 0, count: 66)
        for i in 0..<66 { let v = Float(ptr[i]); vals[i] = v; if v > maxV { maxV = v } }
        var sumExp: Float = 0
        for i in 0..<66 { vals[i] = exp(vals[i] - maxV); sumExp += vals[i] }
        var deg: Float = 0
        for i in 0..<66 { deg += (vals[i] / sumExp) * Float(i) }
        return deg * 3.0 - 97.5
    }
    private static func rotMat(pitchDeg: Float, yawDeg: Float, rollDeg: Float) -> simd_float3x3 {
        let p = pitchDeg * .pi / 180, y = yawDeg * .pi / 180, r = rollDeg * .pi / 180
        let rx = simd_float3x3(rows: [SIMD3(1,0,0), SIMD3(0,cos(p),-sin(p)), SIMD3(0,sin(p),cos(p))])
        let ry = simd_float3x3(rows: [SIMD3(cos(y),0,sin(y)), SIMD3(0,1,0), SIMD3(-sin(y),0,cos(y))])
        let rz = simd_float3x3(rows: [SIMD3(cos(r),-sin(r),0), SIMD3(sin(r),cos(r),0), SIMD3(0,0,1)])
        return rz * ry * rx
    }
    private static func transformKeypoints(kp: [SIMD3<Float>], exp: [SIMD3<Float>], rotT: simd_float3x3, scale: Float, t: SIMD3<Float>) -> [SIMD3<Float>] {
        (0..<21).map { i in var v = (rotT * kp[i]) + exp[i]; v *= scale; v.x += t.x; v.y += t.y; return v }
    }
    private static func transformKeypoints(kp: [SIMD3<Float>], exp: [SIMD3<Float>], pitchDeg: Float, yawDeg: Float, rollDeg: Float, scale: Float, t: SIMD3<Float>) -> [SIMD3<Float>] {
        transformKeypoints(kp: kp, exp: exp, rotT: rotMat(pitchDeg: pitchDeg, yawDeg: yawDeg, rollDeg: rollDeg), scale: scale, t: t)
    }
}
