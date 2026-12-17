import AppKit
import CoreML
import Metal
import Vision
import CoreImage
import ImageIO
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

    static let smileBase: UInt32   = UInt32(gridCount)       // +15
    static let coyBase: UInt32     = UInt32(gridCount + 15)  // +15
    static let shyBase: UInt32     = UInt32(gridCount + 30)  // +15
    static let winkBase: UInt32    = UInt32(gridCount + 45)  // +20 (one-way)
    static let winkRBase: UInt32   = UInt32(gridCount + 65)  // +20 (one-way)
    static let kissBase: UInt32    = UInt32(gridCount + 85)  // +24 (one-way)
    static let airKissBase: UInt32 = UInt32(gridCount + 109) // +28 (one-way)
    static let curiousBase: UInt32 = UInt32(gridCount + 137) // +14
    static let dreamyBase: UInt32  = UInt32(gridCount + 151) // +14
    static let surpBase: UInt32    = UInt32(gridCount + 165) // +11

    // Lip-sync viseme ramps (anchored at neutralSlice for zero-ghosting audio-driven speech!)
    static let lipOpenBase: UInt32  = UInt32(gridCount + 176) // +10 ("A" open vowel)
    static let lipRoundBase: UInt32 = UInt32(gridCount + 186) // +8  ("O/U" rounded vowel)
    static let lipWideBase: UInt32  = UInt32(gridCount + 194) // +8  ("E/I" wide vowel)
    static let blinkBase: UInt32    = UInt32(gridCount + 202) // +18 (3x3 x 2 phases)
    // Preserve the complete original DP03 layout, including all blink anchors.
    static let baseSlices = gridCount + 220
    static let legacyConsonantSlices = baseSlices + 3
    static let speechSlices = baseSlices + LivePortraitConsonant.allCases.count
    static let reactionSteps = 30
    static let cycles: [LivePortraitReaction] = [.flustered, .skeptical, .stifledLaugh, .sly, .pout]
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
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(img256, in: CGRect(x: 0, y: 0, width: 256, height: 256))

        let imgArr = try MLMultiArray(shape: [1, 3, 256, 256], dataType: .float16)
        let ptr = imgArr.dataPointer.assumingMemoryBound(to: Float16.self)
        let sC = imgArr.strides[1].intValue, sH = imgArr.strides[2].intValue, sW = imgArr.strides[3].intValue
        for y in 0..<256 {
            for x in 0..<256 {
                let p = (y * 256 + x) * 4, b = y * sH + x * sW
                ptr[0 * sC + b] = Float16(Float(rgba[p]) / 255.0)
                ptr[1 * sC + b] = Float16(Float(rgba[p + 1]) / 255.0)
                ptr[2 * sC + b] = Float16(Float(rgba[p + 2]) / 255.0)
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
        func synth(_ c: LivePortraitControl, needEyes: Bool = false) throws -> (MTLTexture, LivePortraitEyePoseBox?) {
            let tex = try renderSingle(
                fsBuf: fsBuf, fsStrides: fsArr.strides.map(\.intValue),
                compBuf: compBuf, compStrides: compArr.strides.map(\.intValue),
                kpC: kpC, expS: expS, kpS: kpS,
                basePitch: basePitch, baseYaw: baseYaw, baseRoll: baseRoll,
                scale: scale, tVec: tVec, restingJawOffset: restingJawOffset, ctrl: c
            )
            return (tex, needEyes ? detectEyes(from: tex) : nil)
        }

        // 1. 11x7 2D gaze & head-turn grid with clean LivePortrait limits (keeps right/left sides equally crisp)
        let isTiltedPose = abs(baseRoll) > 10.0
        let absYawCap: Float = isTiltedPose ? 25.0 : 28.0
        let maxDeltaYaw: Float = isTiltedPose ? 18.0 : 22.5
        let minDeepYaw: Float = isTiltedPose ? 9.5 : 14.5
        let absPitchUpCap: Float = isTiltedPose ? 11.5 : 13.5
        let absPitchDownCap: Float = isTiltedPose ? 17.0 : 22.0
        let maxDeltaPitch: Float = isTiltedPose ? 12.0 : 15.2
        let minDeepPitch: Float = isTiltedPose ? 5.5 : 10.5

        let maxYawLeft   = min(maxDeltaYaw, max(minDeepYaw, absYawCap - baseYaw))
        let maxYawRight  = min(maxDeltaYaw, max(minDeepYaw, absYawCap + baseYaw))
        let maxPitchUp   = min(maxDeltaPitch, max(minDeepPitch, absPitchUpCap + basePitch))
        let maxPitchDown = isTiltedPose ? minDeepPitch : min(maxDeltaPitch, max(minDeepPitch, absPitchDownCap - basePitch))

        // Keep the first step and roll unchanged for idle motion, speech
        // and the return to centre. Spend the extra yaw only on wider turns.
        let extraLeft: Float = isTiltedPose ? 0 : min(4, max(0, 32 - baseYaw - maxYawLeft))
        let extraRight: Float = isTiltedPose ? 0 : min(4.5, max(0, 32 + baseYaw - maxYawRight))

        func safeGridControl(r: Int, c: Int, blinkAmt: Float = 0) -> LivePortraitControl {
            let nx = Float(LivePortraitLayout.centerCol - c) / Float(LivePortraitLayout.centerCol)
            let ny = Float(r - LivePortraitLayout.centerRow) / Float(LivePortraitLayout.centerRow)
            let safeYaw = nx >= 0 ? nx * maxYawLeft : nx * maxYawRight
            let outer = max(0, (abs(nx) - 0.2) / 0.8)
            let yaw = safeYaw + outer * (nx >= 0 ? extraLeft : -extraRight)
            // Reserve the extra nod for the lower rows. On a wide turn the
            // far cheek foreshortens earlier, especially beside the nose.
            let room = isTiltedPose ? 0 : min(5.0, max(0, 25 - basePitch - maxPitchDown))
            let nod = room * max(0, ny) * max(0, ny) * (1 - 0.72 * nx * nx)
            let pitch = ny < 0 ? ny * maxPitchUp : ny * maxPitchDown
            let safePitch = pitch + nod
            let lostYaw = nx * maxDeltaYaw - safeYaw
            let lostPitch = ny * maxDeltaPitch - pitch
            let rollK: Float = isTiltedPose ? 0.16 : 0.24
            let rawPupilX = -(nx * 7.9 + lostYaw * 0.18)
            // Downward gaze already lowers the upper lid. Compensate for
            // the extra droop from pitching the head, fading to zero on closure.
            let downward = min(1, max(0, safePitch / 15.2))
            let opening = downward * (1 - min(1, blinkAmt / 16.5))
            let rawPupilY = -(ny * 6.0 + lostPitch * 0.14)
            let gazeDirect = max(0.0, 1.0 - hypot(nx, ny))
            return LivePortraitControl(
                yawDeg: yaw, pitchDeg: safePitch, rollDeg: -safeYaw * rollK,
                pupilX: max(-9.0, min(9.0, rawPupilX)), pupilY: max(-6.4, min(7.2, rawPupilY)),
                blink: blinkAmt - 4.5 * opening, eyebrow: -safePitch * 0.34 + 4 * downward,
                smile: 0.10 + gazeDirect * 0.06
            )
        }

        onProgress(0.08, LT("Генерация 2D-ракурсов..."))
        var poseGrid = [[MTLTexture]]()
        var poseEyes = [[LivePortraitEyePoseBox]]()
        for r in 0..<LivePortraitLayout.gridRows {
            var rowT = [MTLTexture]()
            var rowE = [LivePortraitEyePoseBox]()
            for c in 0..<LivePortraitLayout.gridCols {
                let (tex, eyes) = try synth(safeGridControl(r: r, c: c), needEyes: true)
                rowT.append(tex)
                rowE.append(eyes ?? LivePortraitEyePoseBox())
            }
            poseGrid.append(rowT)
            poseEyes.append(rowE)
            let frac = Double(r + 1) / Double(LivePortraitLayout.gridRows)
            onProgress(0.08 + frac * 0.24, LT("Генерация 2D-ракурсов..."))
        }
        let neutralTex = poseGrid[LivePortraitLayout.centerRow][LivePortraitLayout.centerCol]

        // 2. Natural Idle Emotions & One-Way Choreography
        onProgress(0.54, LT("Улыбки, поцелуи и эмоции..."))
        let poseK: Float = isTiltedPose ? 0.65 : 1.0
        func sstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
            let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t)
        }
        func bell(_ u: Float, _ a: Float, _ peak: Float, _ b: Float) -> Float {
            if u <= a || u >= b { return 0 }
            return u < peak ? sstep(a, peak, u) : (1.0 - sstep(peak, b, u))
        }
        func bakeStrip(steps: Int, _ make: (Float) -> LivePortraitControl) throws -> [MTLTexture] {
            var arr = [MTLTexture]()
            for i in 1...steps { arr.append(try synth(make(sstep(0, 1, Float(i) / Float(steps)))).0) }
            return arr
        }
        func bakeCycle(frames count: Int, _ make: (Float) -> LivePortraitControl) throws -> [MTLTexture] {
            var arr = [MTLTexture]()
            for i in 1...count { arr.append(try synth(make(Float(i) / Float(count + 1))).0) }
            return arr
        }

        let smileFrames = try bakeStrip(steps: 15) { t in
            LivePortraitControl(yawDeg: 2.4 * poseK * t, pitchDeg: -1.2 * t, rollDeg: -1.6 * poseK * t,
                                pupilX: -0.9 * t, blink: 2.6 * t, eyebrow: 1.8 * t,
                                smile: 0.16 + 0.58 * t, mouthEee: 2.8 * t)
        }
        let coyFrames = try bakeStrip(steps: 15) { t in
            LivePortraitControl(yawDeg: 5.5 * poseK * t, pitchDeg: 1.2 * t, rollDeg: 4.0 * poseK * t,
                                pupilX: -2.2 * t, pupilY: -0.7 * t, blink: 1.6 * t, eyebrow: 1.2 * t,
                                smile: 0.16 + 0.42 * t, mouthEee: 1.9 * t)
        }
        let shyFrames = try bakeStrip(steps: 15) { t in
            LivePortraitControl(yawDeg: -5.0 * poseK * t, pitchDeg: 4.2 * poseK * t, rollDeg: -3.0 * poseK * t,
                                pupilX: 2.0 * t, pupilY: -2.0 * t, blink: 1.6 * t,
                                smile: 0.16 + 0.36 * t, mouthEee: 1.4 * t)
        }
        let winkFrames = try bakeCycle(frames: 20) { u in
            let w = bell(u, 0.05, 0.34, 0.64), sm = bell(u, 0.02, 0.45, 0.98), hd = bell(u, 0.00, 0.38, 0.98)
            return LivePortraitControl(yawDeg: -3.8 * poseK * hd, pitchDeg: 0.8 * poseK * hd, rollDeg: 2.8 * poseK * hd,
                                       pupilX: 1.6 * hd, wink: 17.5 * w, eyebrow: 1.8 * sm, smile: 0.16 + 0.38 * sm)
        }
        let winkRFrames = try bakeCycle(frames: 20) { u in
            let w = bell(u, 0.05, 0.34, 0.64), sm = bell(u, 0.02, 0.45, 0.98), hd = bell(u, 0.00, 0.38, 0.98)
            return LivePortraitControl(yawDeg: 4.2 * poseK * hd, pitchDeg: 0.8 * poseK * hd, rollDeg: -3.0 * poseK * hd,
                                       pupilX: -1.6 * hd, winkR: 19.0 * w, eyebrow: 1.8 * sm, smile: 0.16 + 0.38 * sm)
        }
        let kissFrames = try bakeCycle(frames: 24) { u in
            let pucker = bell(u, 0.04, 0.36, 0.64), eyesClose = bell(u, 0.08, 0.35, 0.60)
            let afterSmile = bell(u, 0.46, 0.72, 0.98), lean = bell(u, 0.00, 0.38, 0.96)
            return LivePortraitControl(
                yawDeg: (2.8 * lean - 1.0 * afterSmile) * poseK,
                pitchDeg: (-2.8 * pucker + 0.8 * afterSmile) * poseK,
                rollDeg: (3.2 * lean) * poseK,
                blink: 16.5 * eyesClose + 2.0 * afterSmile,
                eyebrow: 1.6 * (pucker + afterSmile),
                smile: 0.16 * (1.0 - pucker * 0.85) + 0.38 * afterSmile,
                mouthEee: 1.4 * afterSmile, mouthWoo: 10.6 * pucker, kissPucker: 0.62 * pucker
            )
        }
        let airKissFrames = try bakeCycle(frames: 28) { u in
            let pucker = bell(u, 0.04, 0.34, 0.58), send = bell(u, 0.28, 0.44, 0.60)
            let w = bell(u, 0.06, 0.34, 0.56), afterSmile = bell(u, 0.48, 0.74, 0.98), hd = bell(u, 0.00, 0.40, 0.96)
            return LivePortraitControl(
                yawDeg: (4.2 * hd - 1.5 * send) * poseK,
                pitchDeg: (-2.5 * pucker - 1.4 * send + 0.6 * afterSmile) * poseK,
                rollDeg: (4.0 * hd - 1.2 * afterSmile) * poseK,
                pupilX: -1.4 * hd, blink: 2.2 * afterSmile, wink: 17.5 * w,
                eyebrow: 2.2 * (pucker + afterSmile * 0.8),
                smile: 0.16 * (1.0 - pucker * 0.75) + 0.44 * afterSmile,
                mouthEee: 2.2 * afterSmile, mouthWoo: 10.2 * pucker + 1.8 * send, kissPucker: 0.58 * pucker + 0.12 * send
            )
        }
        let curiousFrames = try bakeStrip(steps: 14) { t in
            LivePortraitControl(yawDeg: 4.5 * poseK * t, pitchDeg: -1.0 * t, rollDeg: -3.8 * poseK * t,
                                pupilX: -1.8 * t, browAsym: 0.72 * t, smile: 0.16 + 0.14 * t)
        }
        let dreamyFrames = try bakeStrip(steps: 14) { t in
            LivePortraitControl(yawDeg: -4.2 * poseK * t, pitchDeg: -5.4 * poseK * t, rollDeg: 3.2 * poseK * t,
                                pupilX: 1.4 * t, pupilY: 2.4 * t, blink: 3.4 * t, eyebrow: 1.8 * t, smile: 0.16 + 0.14 * t)
        }
        let surpFrames = try bakeStrip(steps: 11) { t in
            LivePortraitControl(pitchDeg: -2.8 * t, blink: -2.8 * t, eyebrow: 8.0 * t, smile: 0.16 - 0.06 * t,
                                mouthAaa: (isTiltedPose ? 9.5 : 12.5) * t, mouthWoo: 4.0 * t)
        }

        // Independent envelopes let the gaze lead and the smile linger.
        // Synthesize the entire face to keep cheeks, lids and jaw registered.
        let reactionFrames = try LivePortraitLayout.cycles.flatMap { mood in
            try bakeCycle(frames: LivePortraitLayout.reactionSteps) { u in
                func pulse(_ start: Float, _ rise: Float, _ hold: Float, _ end: Float) -> Float {
                    sstep(start, rise, u) * (1 - sstep(hold, end, u))
                }
                switch mood {
                case .flustered:
                    let look = pulse(0, 0.13, 0.34, 0.64)
                    let dip = pulse(0.04, 0.32, 0.40, 0.83)
                    let smile = pulse(0.12, 0.49, 0.57, 1)
                    return LivePortraitControl(pitchDeg: 3.3 * dip, rollDeg: -1.2 * dip,
                        pupilX: -2.1 * look, pupilY: -2.4 * look,
                        blink: 13.9 * bell(u, 0.084, 0.13, 0.205) + 1.3 * smile,
                        smile: 0.16 + 0.43 * smile, mouthEee: 1.3 * smile)
                case .skeptical:
                    // Look aside, then hold one brow up as eye contact returns.
                    let look = pulse(0, 0.11, 0.25, 0.46)
                    let brow = pulse(0.06, 0.25, 0.38, 0.82)
                    let doubt = pulse(0.12, 0.42, 0.54, 1)
                    let narrow = bell(u, 0.22, 0.49, 0.88)
                    return LivePortraitControl(pitchDeg: 2.3 * doubt, rollDeg: 2.8 * doubt,
                        pupilX: 4.1 * look, pupilY: 0.85 * doubt, blink: 3.4 * narrow,
                        eyebrow: -2.2 * doubt, browAsym: 1.85 * brow,
                        smile: 0.16 - 0.29 * doubt, mouthAaa: -2.8 * narrow, mouthWoo: 1.5 * doubt)
                case .stifledLaugh:
                    // Keep the lips together through the first breath. A shorter
                    // second exhale parts them just before the smile settles.
                    let press = pulse(0, 0.13, 0.29, 0.48)
                    let first = bell(u, 0.09, 0.25, 0.40)
                    let second = bell(u, 0.36, 0.49, 0.68)
                    let breath = first + 0.72 * second
                    let smile = pulse(0.16, 0.47, 0.53, 1)
                    return LivePortraitControl(pitchDeg: 1.9 * breath - 0.65 * smile,
                        rollDeg: 0.85 * smile, blink: 1.7 * smile + 3.2 * breath,
                        smile: 0.16 + 0.46 * smile + 0.19 * breath,
                        mouthAaa: 5.4 * second - 4.2 * press, mouthEee: 1.9 * smile, mouthWoo: 1.9 * press)
                case .sly:
                    // The sideways glance resolves before the half-smile.
                    let look = pulse(0, 0.12, 0.31, 0.54)
                    let brow = bell(u, 0.04, 0.25, 0.64)
                    let smile = pulse(0.16, 0.48, 0.53, 1)
                    let squint = bell(u, 0.24, 0.48, 0.88)
                    return LivePortraitControl(pitchDeg: 2.2 * smile, rollDeg: -2.2 * smile,
                        pupilX: -4.6 * look, pupilY: 1.1 * smile, blink: 3.6 * squint,
                        winkR: 2.7 * squint, eyebrow: 4.6 * brow, browAsym: -1.42 * brow,
                        smile: 0.16 + 0.39 * smile, mouthAaa: -2.6 * smile, mouthEee: 0.8 * smile)
                case .pout:
                    let brow = pulse(0, 0.23, 0.33, 0.83)
                    let lips = pulse(0.05, 0.34, 0.52, 1)
                    return LivePortraitControl(pitchDeg: 1.6 * lips, pupilY: 0.9 * brow, eyebrow: -2.1 * brow,
                        smile: 0.16 - 0.22 * lips, mouthAaa: -1.8 * lips, mouthWoo: 5.5 * lips, kissPucker: 0.23 * lips)
                default: preconditionFailure("Missing frontal cycle")
                }
            }
        }

        // 3. Audio-driven Lip-Sync Viseme Ramps ("A" open, "O/U" round, "E/I" wide) calibrated on real speech
        onProgress(0.74, LT("Виземы речи и моргания..."))
        let jawK: Float = isTiltedPose ? 0.78 : 1.0
        // Match the grid centre, including its smile and stitching transform.
        // Only the jaw and lip landmarks differ between these complete portraits.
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
            return try synth(c).0
        }

        // 4. 18 subtle authentic 3x3 x 2-phase blink anchors
        var blinkFrames = [MTLTexture]()
        for blinkAmt in [Float(9.0), Float(16.5)] {
            for (r, c) in LivePortraitLayout.blinkAnchors {
                blinkFrames.append(try synth(safeGridControl(r: r, c: c, blinkAmt: blinkAmt)).0)
            }
        }

        // 5. Color calibration, multi-scale detail restoration, Vision foreground alpha, ASTC 4x4 compression
        onProgress(0.84, LT("Восстановление деталей и сжатие ASTC..."))
        let (srcMean, srcStd) = Self.rgbStats(rgbaBytes: rgba, count: 256 * 256)
        var neuBytes = [UInt8](repeating: 255, count: 512 * 512 * 4)
        neutralTex.getBytes(&neuBytes, bytesPerRow: 512 * 4, from: MTLRegionMake2D(0, 0, 512, 512), mipmapLevel: 0)
        let (genMean, genStd) = Self.rgbStats(rgbaBytes: neuBytes, count: 512 * 512)
        let gain = SIMD3<Float>(
            min(1.18, max(0.86, 1.0 + ((srcStd.x / max(0.02, genStd.x)) - 1.0) * 0.65)),
            min(1.18, max(0.86, 1.0 + ((srcStd.y / max(0.02, genStd.y)) - 1.0) * 0.65)),
            min(1.18, max(0.86, 1.0 + ((srcStd.z / max(0.02, genStd.z)) - 1.0) * 0.65))
        )
        let bias = (srcMean - genMean * gain) * 0.65
        var refBytes = neuBytes
        Self.applyLUT(&refBytes, gain: gain, bias: bias)
        let neutralEyes = poseEyes[LivePortraitLayout.centerRow][LivePortraitLayout.centerCol]
        let (origL, origR) = Self.measureFaceHalvesSharpness(orig512RGBA, eyes: neutralEyes)
        let (neuL, neuR) = Self.measureFaceHalvesSharpness(refBytes, eyes: neutralEyes)
        let origMean = max(35.0, 0.5 * (origL + origR))
        let neuMean = max(20.0, 0.5 * (neuL + neuR))
        let targetFace = min(origMean * 0.88, max(neuMean * 1.45, origMean * 0.76))
        let targetL = min(max(origL * 0.90, targetFace * 0.88), targetFace * 1.12)
        let targetR = min(max(origR * 0.90, targetFace * 0.88), targetFace * 1.12)

        func calibrateSliceDetail(_ bytes: inout [UInt8], eyes: LivePortraitEyePoseBox) {
            let (curL, curR) = Self.measureFaceHalvesSharpness(bytes, eyes: eyes)
            let rawBL = curL < targetL * 0.98 ? Float((sqrt(targetL / max(15.0, curL)) - 1.0) * 1.48) : Float(0.0)
            let rawBR = curR < targetR * 0.98 ? Float((sqrt(targetR / max(15.0, curR)) - 1.0) * 1.48) : Float(0.0)
            let boostL = min(1.25, max(0.0, rawBL))
            let boostR = min(1.25, max(0.0, rawBR))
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
        // Embed foreground mask on neutral frame ONCE for hairMask (no per-frame matte jitter on ears/hair!)
        Self.embedForegroundAlpha(&refBytes)
        let neutralFg128 = Self.downsampleAlpha128(rgba512: refBytes)

        let allUnique: [MTLTexture] = poseGrid.flatMap { $0 }
            + smileFrames + coyFrames + shyFrames
            + winkFrames + winkRFrames + kissFrames + airKissFrames
            + curiousFrames + dreamyFrames + surpFrames
            + lipOpenFrames + lipRoundFrames + lipWideFrames
            + blinkFrames + consonantFrames + reactionFrames

        let useASTC = device.supportsFamily(.apple2)
        var slicePayloads = [Data](repeating: Data(), count: allUnique.count)
        var gridPostRGBA = [[UInt8]](repeating: [], count: LivePortraitLayout.gridCount)
        let defaultFgData = Data(repeating: 255, count: LivePortraitPackIO.fgMaskSliceBytes)
        var fgMaskPayloads = [Data](repeating: defaultFgData, count: allUnique.count)
        fgMaskPayloads[Int(LivePortraitLayout.neutralSlice)] = Data(neutralFg128)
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
                if i == Int(LivePortraitLayout.neutralSlice) {
                    bytes = refBytes
                } else {
                    allUnique[i].getBytes(&bytes, bytesPerRow: 512 * 4, from: MTLRegionMake2D(0, 0, 512, 512), mipmapLevel: 0)
                    Self.applyLUT(&bytes, gain: gain, bias: bias)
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
            onProgress(0.75 + frac * 0.22, LT("Оптический поток ракурсов..."))
        }
        gridPostRGBA.removeAll(keepingCapacity: false)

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
            fgMaskPayloads: fgMaskPayloads,
            flowPayloads: flowPayloads,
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

    private static func saveThumbnail(rgba512: [UInt8], to url: URL) {
        guard let prov = CGDataProvider(data: Data(rgba512) as CFData),
              let cg = CGImage(width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 512 * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let ctx = CGContext(data: nil, width: 160, height: 160, bitsPerComponent: 8, bytesPerRow: 160 * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 160, height: 160))
        if let small = ctx.makeImage(),
           let png = NSBitmapImageRep(cgImage: small).representation(using: .png, properties: [:]) {
            try? png.write(to: url, options: .atomic)
        }
    }

    private static func computeRimColor(fromRGBA b: [UInt8]) -> SIMD4<Float> {
        var sr: Float = 0, sg: Float = 0, sb: Float = 0, cnt: Float = 0
        for y in stride(from: 64, to: 448, by: 8) {
            for x in stride(from: 64, to: 448, by: 8) {
                let p = (y * 512 + x) * 4
                let r = Float(b[p]) / 255.0, g = Float(b[p+1]) / 255.0, bl = Float(b[p+2]) / 255.0
                let lum = 0.299 * r + 0.587 * g + 0.114 * bl
                if lum > 0.12 && lum < 0.90 { sr += r; sg += g; sb += bl; cnt += 1 }
            }
        }
        guard cnt > 10 else { return SIMD4(0.95, 0.68, 0.48, 1.0) }
        var r = sr / cnt, g = sg / cnt, bl = sb / cnt
        let mx = max(0.001, max(r, max(g, bl)))
        r = min(1.0, (r / mx) * 0.94 + 0.06)
        g = min(1.0, (g / mx) * 0.88 + 0.08)
        bl = min(1.0, (bl / mx) * 0.82 + 0.10)
        return SIMD4(r, g, bl, 1.0)
    }

    private static func buildHairMaskBytes(neutralRGBA b: [UInt8]) -> [UInt8] {
        var eyeMid = SIMD2<Float>(128, 96)
        var eyeSpan: Float = 44
        var eyeTilt: Float = 0
        var chinY: Float = 166
        var faceLeft: Float = 84, faceRight: Float = 172

        if let prov = CGDataProvider(data: Data(b) as CFData),
           let cg = CGImage(width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 512 * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent) {
            let req = VNDetectFaceLandmarksRequest()
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            if (try? handler.perform([req])) != nil, let face = req.results?.first, let lm = face.landmarks {
                let box = face.boundingBox
                func toPx(_ pt: CGPoint) -> SIMD2<Float> {
                    SIMD2(Float(box.origin.x + pt.x * box.size.width) * 256.0,
                          Float(1.0 - (box.origin.y + pt.y * box.size.height)) * 256.0)
                }
                let contour = (lm.faceContour?.normalizedPoints ?? []).map(toPx)
                let lEye = (lm.leftEye?.normalizedPoints ?? []).map(toPx)
                let rEye = (lm.rightEye?.normalizedPoints ?? []).map(toPx)
                if !lEye.isEmpty && !rEye.isEmpty {
                    let lc = lEye.reduce(.zero, +) / Float(lEye.count)
                    let rc = rEye.reduce(.zero, +) / Float(rEye.count)
                    eyeMid = (lc + rc) * 0.5
                    eyeSpan = max(20.0, simd_length(rc - lc))
                    eyeTilt = atan2(rc.y - lc.y, rc.x - lc.x)
                }
                if !contour.isEmpty {
                    chinY = contour.map(\.y).max() ?? (eyeMid.y + eyeSpan * 1.45)
                    faceLeft = contour.map(\.x).min() ?? (eyeMid.x - eyeSpan)
                    faceRight = contour.map(\.x).max() ?? (eyeMid.x + eyeSpan)
                }
            }
        }

        let cosT = cos(-eyeTilt), sinT = sin(-eyeTilt)
        func toHeadLocal(_ x: Float, _ y: Float) -> SIMD2<Float> {
            let dx = x - eyeMid.x, dy = y - eyeMid.y
            return SIMD2(dx * cosT - dy * sinT, dx * sinT + dy * cosT)
        }
        let isTiltedFace = abs(eyeTilt) > 0.22
        let faceW = max(30.0, faceRight - faceLeft)
        let faceCx = (faceLeft + faceRight) * 0.5
        let faceRx = max(faceW * 0.56, eyeSpan * 1.05)
        let faceRy = max(24.0, eyeSpan * 1.48)

        func px256(_ x: Int, _ y: Int) -> SIMD4<Float> {
            let sx = max(0, min(511, x * 2)), sy = max(0, min(511, y * 2))
            let p = (sy * 512 + sx) * 4
            return SIMD4(Float(b[p])/255, Float(b[p+1])/255, Float(b[p+2])/255, Float(b[p+3])/255)
        }
        func sstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
            let t = max(0, min(1, (x - e0) / (e1 - e0))); return t * t * (3 - 2 * t)
        }

        var skinSum = SIMD3<Float>(0, 0, 0), skinN: Float = 0
        for y in 0..<256 {
            for x in 0..<256 {
                let loc = toHeadLocal(Float(x), Float(y))
                if abs(loc.x) < eyeSpan * 0.55 && loc.y > eyeSpan * 0.15 && loc.y < eyeSpan * 1.05 {
                    let c = px256(x, y); skinSum += SIMD3(c.x, c.y, c.z); skinN += 1
                }
            }
        }
        let skinCol = skinN > 0 ? (skinSum / skinN) : SIMD3(0.65, 0.46, 0.36)
        let skinLum = 0.299 * skinCol.x + 0.587 * skinCol.y + 0.114 * skinCol.z

        // Sample true hair color right at hairline/bangs & close temples (avoids hoods, hats, and clothing!)
        var hairSum = SIMD3<Float>(0, 0, 0), hairN: Float = 0
        for y in 4..<252 {
            for x in 4..<252 {
                let loc = toHeadLocal(Float(x), Float(y))
                // Strictly forehead hairline / close temples (above eye line and close to skull)
                let inBangs = abs(loc.x) < eyeSpan * 0.92 && loc.y < -eyeSpan * 0.32 && loc.y > -eyeSpan * 1.12
                let inCloseTemple = abs(loc.x) > eyeSpan * 0.95 && abs(loc.x) < eyeSpan * 1.38 && loc.y > -eyeSpan * 0.55 && loc.y < eyeSpan * 0.35
                if inBangs || inCloseTemple {
                    let c = px256(x, y)
                    if c.w > 0.78 {
                        let rgb = SIMD3(c.x, c.y, c.z)
                        if simd_length(rgb - skinCol) > 0.12 {
                            hairSum += rgb; hairN += 1
                        }
                    }
                }
            }
        }
        let hairCol = hairN > 12 ? (hairSum / hairN) : SIMD3(0.32, 0.18, 0.12)
        let hairLum = 0.299 * hairCol.x + 0.587 * hairCol.y + 0.114 * hairCol.z
        let isDarkHair = hairLum < skinLum * 0.82

        var mask = [Float](repeating: 0, count: 256 * 256)
        var hardGuard = [Float](repeating: 0, count: 256 * 256)
        for y in 0..<256 {
            for x in 0..<256 {
                let c = px256(x, y)
                if c.w < 0.20 { continue }
                let loc = toHeadLocal(Float(x), Float(y))
                let fdx = loc.x / (faceRx * 1.10), fdy = (loc.y - eyeSpan * 0.34) / (faceRy * 1.10)
                let outFace = sstep(0.96, 1.24, hypot(fdx, fdy))
                if outFace <= 0.001 { continue }

                let rgb = SIMD3(c.x, c.y, c.z)
                let dSkin = simd_length(rgb - skinCol), dHair = simd_length(rgb - hairCol)
                let lum = 0.299 * c.x + 0.587 * c.y + 0.114 * c.z
                // Reject hoods/hats/clothing whose color diverges from real hairline/temple hair color!
                let strictHairMatch = 1.0 - sstep(0.15, 0.28, dHair)
                let lumMismatch = isDarkHair ? (1.0 - sstep(hairLum + 0.14, hairLum + 0.28, lum)) : 1.0
                let belowChin = sstep(chinY - 8.0, chinY + 10.0, Float(y))
                let colorHairScore = sstep(0.01, 0.18, dSkin - dHair * 0.92) * strictHairMatch * lumMismatch
                let skinGuard = (1.0 - belowChin) * strictHairMatch * lumMismatch + belowChin * colorHairScore
                // Hard protection for shoulders, hoodies, hands, and torso below chin
                let lowerBodyGuard = 1.0 - sstep(chinY + eyeSpan * 0.45, chinY + eyeSpan * 1.15, Float(y)) * (1.0 - sstep(0.08, 0.14, 0.22 - dHair))
                let armGuard: Float = isTiltedFace ? (1.0 - sstep(chinY - 4.0, chinY + 18.0, Float(y))) : lowerBodyGuard
                let neckX = abs(Float(x) - faceCx) / (faceW * 0.65)
                let neckZone = sstep(chinY - 6.0, chinY + 16.0, Float(y)) * (1.0 - sstep(0.62, 1.15, neckX))
                let neckGuard = 1.0 - neckZone * (1.0 - colorHairScore)
                let edgeDressGuard = 1.0 - sstep(212.0, 240.0, Float(y)) * sstep(faceW * 0.72, faceW * 1.20, abs(Float(x) - faceCx))
                let tipW = 0.08 + 0.92 * sstep(eyeMid.y - eyeSpan * 0.25, chinY + eyeSpan * 1.35, Float(y))
                let fgW = sstep(0.55, 0.94, c.w)
                let guardVal = outFace * skinGuard * armGuard * neckGuard * edgeDressGuard * fgW
                hardGuard[y * 256 + x] = guardVal
                mask[y * 256 + x] = guardVal * tipW
            }
        }

        mask = Self.boxBlur256(Self.boxBlur256(mask, r: 5), r: 5)
        let softGuard = Self.boxBlur256(hardGuard, r: 2)
        for i in 0..<(256 * 256) { mask[i] *= softGuard[i] }
        mask = Self.boxBlur256(mask, r: 2)
        return mask.map { UInt8(min(255, max(0, Int($0 * 255.0 + 0.5)))) }
    }

    private static func boxBlur256(_ src: [Float], r: Int) -> [Float] {
        var tmp = [Float](repeating: 0, count: 256 * 256), dst = tmp
        let div = Float(2 * r + 1)
        for y in 0..<256 {
            let row = y * 256
            for x in 0..<256 {
                var s: Float = 0
                for k in -r...r { s += src[row + max(0, min(255, x + k))] }
                tmp[row + x] = s / div
            }
        }
        for y in 0..<256 {
            let row = y * 256
            for x in 0..<256 {
                var s: Float = 0
                for k in -r...r { s += tmp[max(0, min(255, y + k)) * 256 + x] }
                dst[row + x] = s / div
            }
        }
        return dst
    }

    private static func rgbStats(rgbaBytes b: [UInt8], count: Int) -> (SIMD3<Float>, SIMD3<Float>) {
        var sr = 0.0, sg = 0.0, sb = 0.0, s2r = 0.0, s2g = 0.0, s2b = 0.0, n = 0.0
        let step = max(1, count / 16384)
        for i in stride(from: 0, to: count, by: step) {
            let p = i * 4
            let r = Double(b[p])/255, g = Double(b[p+1])/255, bl = Double(b[p+2])/255
            sr += r; sg += g; sb += bl; s2r += r*r; s2g += g*g; s2b += bl*bl; n += 1
        }
        let mr = sr/n, mg = sg/n, mb = sb/n
        return (SIMD3(Float(mr), Float(mg), Float(mb)),
                SIMD3(Float(sqrt(max(1e-4, s2r/n - mr*mr))), Float(sqrt(max(1e-4, s2g/n - mg*mg))), Float(sqrt(max(1e-4, s2b/n - mb*mb)))))
    }

    private static func applyLUT(_ bytes: inout [UInt8], gain: SIMD3<Float>, bias: SIMD3<Float>) {
        var lutR = [UInt8](repeating: 0, count: 256), lutG = lutR, lutB = lutR
        for v in 0..<256 {
            let f = Float(v) / 255.0
            lutR[v] = UInt8(min(255, max(0, Int((f * gain.x + bias.x) * 255.0 + 0.5))))
            lutG[v] = UInt8(min(255, max(0, Int((f * gain.y + bias.y) * 255.0 + 0.5))))
            lutB[v] = UInt8(min(255, max(0, Int((f * gain.z + bias.z) * 255.0 + 0.5))))
        }
        for i in 0..<(512 * 512) {
            let p = i * 4
            bytes[p] = lutR[Int(bytes[p])]; bytes[p+1] = lutG[Int(bytes[p+1])]; bytes[p+2] = lutB[Int(bytes[p+2])]
        }
    }

    private static func measureFaceHalvesSharpness(_ b: [UInt8], eyes: LivePortraitEyePoseBox) -> (left: Double, right: Double) {
        let eyeMid = (eyes.leftCenter + eyes.rightCenter) * 0.5
        let eyeSpan = max(0.08, simd_length(eyes.rightCenter - eyes.leftCenter))
        let cx = max(40, min(472, Int(round(eyeMid.x * 512.0))))
        let cy = max(40, min(472, Int(round(eyeMid.y * 512.0))))
        let sp = eyeSpan * 512.0
        let xMin = max(8, cx - Int(sp * 1.15)), xMax = min(504, cx + Int(sp * 1.15))
        let yMin = max(8, cy - Int(sp * 0.55)), yMax = min(504, cy + Int(sp * 1.35))

        var sL = 0.0, s2L = 0.0, nL = 0.0
        var sR = 0.0, s2R = 0.0, nR = 0.0
        for y in stride(from: yMin, to: yMax, by: 2) {
            for x in stride(from: xMin, to: xMax, by: 2) {
                func lum(_ ix: Int, _ iy: Int) -> Double {
                    let p = (iy * 512 + ix) * 4
                    return 0.299 * Double(b[p]) + 0.587 * Double(b[p+1]) + 0.114 * Double(b[p+2])
                }
                let lap = -4.0 * lum(x, y) + lum(x-1, y) + lum(x+1, y) + lum(x, y-1) + lum(x, y+1)
                if x < cx { sL += lap; s2L += lap * lap; nL += 1.0 }
                else      { sR += lap; s2R += lap * lap; nR += 1.0 }
            }
        }
        let mL = sL / max(1.0, nL), mR = sR / max(1.0, nR)
        return (max(1.0, s2L / max(1.0, nL) - mL * mL), max(1.0, s2R / max(1.0, nR) - mR * mR))
    }

    private static func gaussBlurLum(_ src: [Float], radius: Int) -> [Float] {
        let W = 512, H = 512
        var kernel = [Float](repeating: 0, count: radius * 2 + 1)
        let sigma = Float(radius) * 0.55; var ksum: Float = 0
        for i in -radius...radius { let v = exp(-Float(i * i) / (2 * sigma * sigma)); kernel[i + radius] = v; ksum += v }
        for i in 0..<kernel.count { kernel[i] /= ksum }
        var tmp = [Float](repeating: 0, count: W * H), dst = tmp
        for y in 0..<H {
            let row = y * W
            for x in 0..<W {
                var acc: Float = 0; for k in -radius...radius { acc += src[row + max(0, min(W - 1, x + k))] * kernel[k + radius] }
                tmp[row + x] = acc
            }
        }
        for y in 0..<H {
            let row = y * W
            for x in 0..<W {
                var acc: Float = 0; for k in -radius...radius { acc += tmp[max(0, min(H - 1, y + k)) * W + x] * kernel[k + radius] }
                dst[row + x] = acc
            }
        }
        return dst
    }

    private static func restoreLuminanceDetailAdaptive(
        _ bytes: inout [UInt8],
        boostL: Float,
        boostR: Float,
        splitX: Float,
        blendHalfW: Float
    ) {
        let N = 512 * 512
        var lum = [Float](repeating: 0, count: N)
        for i in 0..<N {
            let p = i * 4
            lum[i] = (0.299 * Float(bytes[p]) + 0.587 * Float(bytes[p+1]) + 0.114 * Float(bytes[p+2])) / 255.0
        }
        let bFine = gaussBlurLum(lum, radius: 2)
        let bMed = gaussBlurLum(lum, radius: 5)
        var colFine = [Float](repeating: 0, count: 512)
        var colMed = [Float](repeating: 0, count: 512)
        let invSpan = 1.0 / max(1.0, 2.0 * blendHalfW)
        for x in 0..<512 {
            let u = min(1.0, max(0.0, (Float(x) - (splitX - blendHalfW)) * invSpan))
            let t = u * u * (3.0 - 2.0 * u)
            let b = boostL + (boostR - boostL) * t
            colFine[x] = b * 1.12
            colMed[x] = b * 0.46
        }
        for y in 0..<512 {
            let row = y * 512
            for x in 0..<512 {
                let i = row + x
                let raw = (lum[i] - bFine[i]) * colFine[x] + (bFine[i] - bMed[i]) * colMed[x]
                let boost = 0.115 * tanh(raw / 0.115) * 255.0
                let p = i * 4
                bytes[p]   = UInt8(min(255.0, max(0.0, Float(bytes[p])   + boost + 0.5)))
                bytes[p+1] = UInt8(min(255.0, max(0.0, Float(bytes[p+1]) + boost + 0.5)))
                bytes[p+2] = UInt8(min(255.0, max(0.0, Float(bytes[p+2]) + boost + 0.5)))
            }
        }
    }

    private static func buildCleanBackgroundPlate(neutralRGBA b: [UInt8]) -> [UInt8] {
        // Keep 100% original pixels where alpha < 0.08, and smoothly diffuse background inward under the silhouette
        // so that when the head turns away, revealed background pixels are seamless with zero ghost ears/hair!
        let dim = 256
        var rArr = [Float](repeating: 0, count: dim * dim)
        var gArr = [Float](repeating: 0, count: dim * dim)
        var bArr = [Float](repeating: 0, count: dim * dim)
        var known = [Bool](repeating: false, count: dim * dim)

        // First dilate foreground mask slightly (3px in 256 = 6px in 512) so hair fringe colors never bleed into bg plate
        var rawFg = [Bool](repeating: false, count: dim * dim)
        for y in 0..<dim {
            for x in 0..<dim {
                rawFg[y * dim + x] = b[((y * 2) * 512 + (x * 2)) * 4 + 3] > 22
            }
        }
        var sumR: Float = 0, sumG: Float = 0, sumB: Float = 0, bgCnt: Float = 0
        for y in 0..<dim {
            for x in 0..<dim {
                var nearFg = false
                let y0 = max(0, y - 3), y1 = min(dim - 1, y + 3)
                let x0 = max(0, x - 3), x1 = min(dim - 1, x + 3)
                outer: for yy in y0...y1 {
                    for xx in x0...x1 {
                        if rawFg[yy * dim + xx] { nearFg = true; break outer }
                    }
                }
                let idx = y * dim + x
                let p = ((y * 2) * 512 + (x * 2)) * 4
                let r = Float(b[p]), g = Float(b[p + 1]), bl = Float(b[p + 2])
                if !nearFg {
                    known[idx] = true
                    rArr[idx] = r; gArr[idx] = g; bArr[idx] = bl
                    sumR += r; sumG += g; sumB += bl; bgCnt += 1
                }
            }
        }
        let meanR = bgCnt > 0 ? sumR / bgCnt : 128
        let meanG = bgCnt > 0 ? sumG / bgCnt : 128
        let meanB = bgCnt > 0 ? sumB / bgCnt : 128
        var filled = known
        for i in 0..<(dim * dim) where !filled[i] {
            rArr[i] = meanR; gArr[i] = meanG; bArr[i] = meanB
        }

        // Fast front-propagating inward diffusion (36 passes covers 72px inward cleanly)
        var nr = rArr, ng = gArr, nb = bArr, nf = filled
        for _ in 0..<36 {
            for y in 0..<dim {
                let row = y * dim
                for x in 0..<dim {
                    let idx = row + x
                    if known[idx] { continue }
                    var sr: Float = 0, sg: Float = 0, sb: Float = 0, cnt: Float = 0
                    if x > 0 && filled[idx - 1] { sr += rArr[idx - 1]; sg += gArr[idx - 1]; sb += bArr[idx - 1]; cnt += 1 }
                    if x + 1 < dim && filled[idx + 1] { sr += rArr[idx + 1]; sg += gArr[idx + 1]; sb += bArr[idx + 1]; cnt += 1 }
                    if y > 0 && filled[idx - dim] { sr += rArr[idx - dim]; sg += gArr[idx - dim]; sb += bArr[idx - dim]; cnt += 1 }
                    if y + 1 < dim && filled[idx + dim] { sr += rArr[idx + dim]; sg += gArr[idx + dim]; sb += bArr[idx + dim]; cnt += 1 }
                    if cnt > 0 {
                        nr[idx] = sr / cnt; ng[idx] = sg / cnt; nb[idx] = sb / cnt; nf[idx] = true
                    }
                }
            }
            rArr = nr; gArr = ng; bArr = nb; filled = nf
        }

        var out = b
        for y in 0..<512 {
            let gy = min(dim - 1, y >> 1), row = y * 512
            for x in 0..<512 {
                let gx = min(dim - 1, x >> 1), idx = gy * dim + gx
                if known[idx] { continue } // Keep 100% full-res 512x512 crisp original background!
                let p = (row + x) * 4
                out[p]   = UInt8(min(255, max(0, Int(rArr[idx] + 0.5))))
                out[p+1] = UInt8(min(255, max(0, Int(gArr[idx] + 0.5))))
                out[p+2] = UInt8(min(255, max(0, Int(bArr[idx] + 0.5))))
            }
        }
        return out
    }

    private static func downsampleAlpha128(rgba512 b: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 255, count: 128 * 128)
        for y in 0..<128 {
            let sy0 = y * 4
            for x in 0..<128 {
                let sx0 = x * 4
                var sum = 0
                for dy in 0..<4 {
                    let row = (sy0 + dy) * 512
                    for dx in 0..<4 {
                        sum += Int(b[(row + sx0 + dx) * 4 + 3])
                    }
                }
                out[y * 128 + x] = UInt8(sum >> 4)
            }
        }
        return out
    }

    private static func embedForegroundAlpha(_ bytes: inout [UInt8]) {
        guard let prov = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 512 * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        let req = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        guard (try? handler.perform([req])) != nil,
              let obs = req.results?.first,
              let pb = try? obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler) else { return }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        if let base = CVPixelBufferGetBaseAddress(pb) {
            let bpr = CVPixelBufferGetBytesPerRow(pb)
            let w = min(512, CVPixelBufferGetWidth(pb)), h = min(512, CVPixelBufferGetHeight(pb))
            for y in 0..<h {
                let row = base.advanced(by: y * bpr).assumingMemoryBound(to: Float32.self)
                let dstRow = y * 512 * 4
                for x in 0..<w { bytes[dstRow + x * 4 + 3] = UInt8(min(255, max(0, Int(row[x] * 255.0 + 0.5)))) }
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, .readOnly)
    }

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

        if ctrl.pupilX > 0 { expD[11].x += ctrl.pupilX * 0.0007; expD[15].x += ctrl.pupilX * 0.001 }
        else { expD[11].x += ctrl.pupilX * 0.001; expD[15].x += ctrl.pupilX * 0.0007 }
        expD[11].y += ctrl.pupilY * -0.001; expD[15].y += ctrl.pupilY * -0.001

        let eyes = -ctrl.blink
        expD[11].y += eyes * -0.001; expD[13].y += (eyes - ctrl.pupilY * 0.16) * 0.0003
        expD[15].y += eyes * -0.001; expD[16].y += (eyes - ctrl.pupilY * 0.16) * 0.0003

        if ctrl.eyebrow > 0 { expD[1].y += ctrl.eyebrow * 0.001; expD[2].y += ctrl.eyebrow * -0.001 }
        else { expD[1].x += ctrl.eyebrow * -0.001; expD[2].x += ctrl.eyebrow * 0.001; expD[1].y += ctrl.eyebrow * 0.0003; expD[2].y += ctrl.eyebrow * -0.0003 }

        let rotBase = Self.rotMat(pitchDeg: basePitch, yawDeg: baseYaw, rollDeg: baseRoll)
        let rotDelta = Self.rotMat(pitchDeg: dPitch, yawDeg: dYaw, rollDeg: dRoll)
        var kpD = Self.transformKeypoints(kp: kpC, exp: expD, rotT: rotDelta * rotBase, scale: scale, t: tVec)
        let kpPtr = kpPairArray.dataPointer.assumingMemoryBound(to: Float16.self)
        for i in 0..<21 {
            kpPtr[i*3] = Float16(kpS[i].x); kpPtr[i*3+1] = Float16(kpS[i].y); kpPtr[i*3+2] = Float16(kpS[i].z)
            kpPtr[63+i*3] = Float16(kpD[i].x); kpPtr[63+i*3+1] = Float16(kpD[i].y); kpPtr[63+i*3+2] = Float16(kpD[i].z)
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

    private func detectEyes(from tex: MTLTexture) -> LivePortraitEyePoseBox {
        var out = LivePortraitEyePoseBox()
        var bytes = [UInt8](repeating: 0, count: 512 * 512 * 4)
        tex.getBytes(&bytes, bytesPerRow: 512 * 4, from: MTLRegionMake2D(0, 0, 512, 512), mipmapLevel: 0)
        guard let prov = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 512 * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return out }
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        let req = VNDetectFaceLandmarksRequest()
        guard (try? handler.perform([req])) != nil, let face = req.results?.first, let lm = face.landmarks else { return out }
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
        return out
    }

    static func cropPortrait(cgImage: CGImage) -> (img256: CGImage, orig512RGBA: [UInt8]) {
        let w = CGFloat(cgImage.width), h = CGFloat(cgImage.height)
        var cropRect = CGRect(x: 0, y: 0, width: w, height: h)
        let req = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        if (try? handler.perform([req])) != nil, let face = req.results?.first {
            let b = face.boundingBox
            let fx = b.origin.x * w, fy = (1.0 - b.origin.y - b.size.height) * h
            let fw = b.size.width * w, fh = b.size.height * h
            let side = max(fw, fh) * 2.25
            let cx = fx + fw * 0.5, cy = fy + fh * 0.50
            let clampedSide = min(side, min(w, h))
            let ox = max(0, min(w - clampedSide, cx - clampedSide * 0.5))
            let oy = max(0, min(h - clampedSide, cy - clampedSide * 0.48))
            cropRect = CGRect(x: ox, y: oy, width: clampedSide, height: clampedSide)
        } else {
            let s = min(w, h)
            cropRect = CGRect(x: (w - s) * 0.5, y: 0, width: s, height: s)
        }
        let cropped = cgImage.cropping(to: cropRect) ?? cgImage

        // Render at 512x512 first and apply optical studio portrait bokeh (f/1.8) to the background BEFORE LivePortrait:
        // removes harsh background lines (tiles, shelves, door frames) cleanly with zero per-frame matte jitter!
        var rgba512 = [UInt8](repeating: 255, count: 512 * 512 * 4)
        if let ctx512 = CGContext(data: &rgba512, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 512 * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            ctx512.interpolationQuality = .high
            ctx512.draw(cropped, in: CGRect(x: 0, y: 0, width: 512, height: 512))
        }
        let source512: CGImage
        if let bokehCG = Self.applyStudioPortraitBokeh(rgba512: rgba512) {
            source512 = bokehCG
        } else {
            source512 = cropped
        }

        let ctx = CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 256 * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(source512, in: CGRect(x: 0, y: 0, width: 256, height: 256))
        return (ctx.makeImage()!, rgba512)
    }

    private static func applyStudioPortraitBokeh(rgba512 input: [UInt8]) -> CGImage? {
        var withAlpha = input
        embedForegroundAlpha(&withAlpha)
        // Build diffused clean background first so dark hair/shoulders never bleed halos into the bokeh blur!
        let cleanBg = buildCleanBackgroundPlate(neutralRGBA: withAlpha)
        guard let srcProv = CGDataProvider(data: Data(input) as CFData),
              let srcCG = CGImage(width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 512 * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: srcProv, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let bgProv = CGDataProvider(data: Data(cleanBg) as CFData),
              let bgCG = CGImage(width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 512 * 4,
                                 space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                 provider: bgProv, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            return nil
        }
        // Clean semi-transparent hair-fringe matte so sharp background lines (window frames/tiles) never leak past hair!
        var rawMask = [Float](repeating: 0, count: 512 * 512)
        for i in 0..<(512 * 512) { rawMask[i] = Float(withAlpha[i * 4 + 3]) / 255.0 }
        var maskBytes = [UInt8](repeating: 255, count: 512 * 512)
        for y in 0..<512 {
            let y0 = max(0, y - 1), y1 = min(511, y + 1)
            for x in 0..<512 {
                let idx = y * 512 + x
                var a = rawMask[idx]
                if a > 0.01 && a < 0.92 {
                    var minN = a
                    let x0 = max(0, x - 1), x1 = min(511, x + 1)
                    for yy in y0...y1 {
                        let r = yy * 512
                        for xx in x0...x1 { minN = min(minN, rawMask[r + xx]) }
                    }
                    if minN < 0.25 { a = min(a, 0.45 * a + 0.55 * minN) }
                }
                let u = min(1.0, max(0.0, (a - 0.24) / (0.86 - 0.24)))
                let smooth = u * u * (3.0 - 2.0 * u)
                maskBytes[idx] = UInt8(min(255, max(0, Int(smooth * 255.0 + 0.5))))
            }
        }
        guard let mProv = CGDataProvider(data: Data(maskBytes) as CFData),
              let maskCG = CGImage(width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 512,
                                   space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                   provider: mProv, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            return nil
        }
        let ciSrc = CIImage(cgImage: srcCG)
        let ciBg = CIImage(cgImage: bgCG)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 13.0)
            .cropped(to: ciSrc.extent)
            .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.025, kCIInputContrastKey: 0.96])
        let ciMask = CIImage(cgImage: maskCG)
        let blended = ciSrc.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: ciBg,
            kCIInputMaskImageKey: ciMask
        ])
        return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(blended, from: ciSrc.extent)
    }

    private func copyToBuf(_ arr: MLMultiArray) -> MTLBuffer {
        var maxIdx = 0
        for d in 0..<arr.shape.count { maxIdx += (arr.shape[d].intValue - 1) * arr.strides[d].intValue }
        return device.makeBuffer(bytes: arr.dataPointer, length: (maxIdx + 1) * 2, options: .storageModeShared)!
    }
    private func readF16(_ arr: MLMultiArray, _ idx: Int) -> Float {
        Float(arr.dataPointer.assumingMemoryBound(to: Float16.self)[idx])
    }
    private func headposeToDegree(_ arr: MLMultiArray) -> Float {
        let ptr = arr.dataPointer.assumingMemoryBound(to: Float16.self)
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
