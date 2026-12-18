import AppKit
import AVFoundation
import CoreImage
import CoreML
import Metal
import QuartzCore
import Vision
import simd

// MARK: - Live Portrait Speech Engine (Ditto HuBERT + LMDM CoreML -> LivePortrait ANE/GPU Pipeline)

private let lpSpeechMetalSource = """
#include <metal_stdlib>
using namespace metal;

struct LPSpeechHGParams {
    float4 kpSource[21];
    float4 kpDriving[21];
    uint compStrideC, compStrideD, compStrideH, compStrideW;
    uint outStrideC, outStrideD, outStrideH, outStrideW;
};

inline float lpSpSample3D(device const half *src, uint cOffset, uint sD, uint sH, uint sW, float gx, float gy, float gz) {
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

kernel void lpSpeechBuildHG(
    device const half *compressed [[buffer(0)]],
    device half *hgIn [[buffer(1)]],
    constant LPSpeechHGParams &p [[buffer(2)]],
    uint3 gid [[thread_position_in_grid]]
) {
    if (gid.x >= 64 || gid.y >= 64 || gid.z >= 16) return;
    float gx = 2.0f * (float(gid.x) / 63.0f) - 1.0f;
    float gy = 2.0f * (float(gid.y) / 63.0f) - 1.0f;
    float gz = 2.0f * (float(gid.z) / 15.0f) - 1.0f;
    uint baseOut = gid.z * p.outStrideD + gid.y * p.outStrideH + gid.x * p.outStrideW;
    hgIn[baseOut] = half(0.0f);
    for (uint c = 0; c < 4; c++) {
        hgIn[(1 + c) * p.outStrideC + baseOut] = half(lpSpSample3D(compressed, c * p.compStrideC, p.compStrideD, p.compStrideH, p.compStrideW, gx, gy, gz));
    }
    for (uint kp = 0; kp < 21; kp++) {
        float3 ks = p.kpSource[kp].xyz, kd = p.kpDriving[kp].xyz, coord = float3(gx, gy, gz);
        float3 dDrv = coord - kd, dSrc = coord - ks;
        uint chBase = (kp + 1) * 5;
        hgIn[chBase * p.outStrideC + baseOut] = half(exp(-50.0f * dot(dDrv, dDrv)) - exp(-50.0f * dot(dSrc, dSrc)));
        float3 sc = coord - kd + ks;
        for (uint c = 0; c < 4; c++) {
            hgIn[(chBase + 1 + c) * p.outStrideC + baseOut] = half(lpSpSample3D(compressed, c * p.compStrideC, p.compStrideD, p.compStrideH, p.compStrideW, sc.x, sc.y, sc.z));
        }
    }
}

struct LPSpeechWarpParams {
    float4 kpDelta[21];
    uint fsStrideC, fsStrideD, fsStrideH, fsStrideW;
    uint maskStrideC, maskStrideD, maskStrideH, maskStrideW;
    uint outStrideC, outStrideH, outStrideW;
    uint pad;
};

kernel void lpSpeechWarpFS(
    device const half *fs [[buffer(0)]],
    device const half *mask [[buffer(1)]],
    device half *out [[buffer(2)]],
    constant LPSpeechWarpParams &p [[buffer(3)]],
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
        out[(c * 16 + gid.z) * p.outStrideC + outSpatial] = half(lpSpSample3D(fs, c * p.fsStrideC, p.fsStrideD, p.fsStrideH, p.fsStrideW, def.x, def.y, def.z));
    }
}

struct LPSpeechOccParams { uint featStrideC, featStrideH, featStrideW, occStrideH, occStrideW; };

kernel void lpSpeechApplyOcc(
    device half *feat [[buffer(0)]],
    device const half *occ [[buffer(1)]],
    constant LPSpeechOccParams &p [[buffer(2)]],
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

struct LPSpeechCopyParams {
    uint strideC, strideH, strideW, pad;
    float4 gain;
    float4 bias;
};

inline float3 lpSpReadLUT(device const half *img, int x, int y, constant LPSpeechCopyParams &p) {
    uint cx = uint(clamp(x, 0, 511)), cy = uint(clamp(y, 0, 511));
    uint base = cy * p.strideH + cx * p.strideW;
    return clamp(float3(
        float(img[0 * p.strideC + base]) * p.gain.x + p.bias.x,
        float(img[1 * p.strideC + base]) * p.gain.y + p.bias.y,
        float(img[2 * p.strideC + base]) * p.gain.z + p.bias.z
    ), 0.0f, 1.0f);
}

inline float lpSpLum(float3 c) { return dot(c, float3(0.299f, 0.587f, 0.114f)); }

kernel void lpSpeechCopyLUT(
    device const half *img [[buffer(0)]],
    texture2d<float, access::write> outTex [[texture(0)]],
    constant LPSpeechCopyParams &p [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= 512 || gid.y >= 512) return;
    int x = int(gid.x), y = int(gid.y);
    float3 rgb = lpSpReadLUT(img, x, y, p);
    float detail = p.bias.w;
    if (detail > 0.01f) {
        float l0 = lpSpLum(rgb);
        float lFine = (
            lpSpLum(lpSpReadLUT(img, x - 2, y, p)) + lpSpLum(lpSpReadLUT(img, x + 2, y, p)) +
            lpSpLum(lpSpReadLUT(img, x, y - 2, p)) + lpSpLum(lpSpReadLUT(img, x, y + 2, p)) +
            0.5f * (
                lpSpLum(lpSpReadLUT(img, x - 2, y - 2, p)) + lpSpLum(lpSpReadLUT(img, x + 2, y - 2, p)) +
                lpSpLum(lpSpReadLUT(img, x - 2, y + 2, p)) + lpSpLum(lpSpReadLUT(img, x + 2, y + 2, p))
            )
        ) / 6.0f;
        float lMed = 0.25f * (
            lpSpLum(lpSpReadLUT(img, x - 4, y, p)) + lpSpLum(lpSpReadLUT(img, x + 4, y, p)) +
            lpSpLum(lpSpReadLUT(img, x, y - 4, p)) + lpSpLum(lpSpReadLUT(img, x, y + 4, p))
        );
        float raw = (l0 - lFine) * (detail * 1.12f) + (lFine - lMed) * (detail * 0.42f);
        float boost = 0.115f * tanh(raw / 0.115f);
        rgb = clamp(rgb + boost, 0.0f, 1.0f);
    }
    outTex.write(float4(rgb, 1.0f), gid);
}

inline float lpSpTexLum(texture2d<float, access::read> tex, int x, int y) {
    uint2 p = uint2(uint(clamp(x, 0, 511)), uint(clamp(y, 0, 511)));
    float3 c = tex.read(p).rgb;
    return dot(c, float3(0.299f, 0.587f, 0.114f));
}

inline float2 lpSpMatchBlock(texture2d<float, access::read> src, texture2d<float, access::read> dst, int cx, int cy) {
    // Zero-motion check first: static skin, hair, eyes & background MUST stay strictly (0, 0) so head never wobbles!
    float zeroCost = 0.0f;
    for (int py = -3; py <= 3; py += 3) {
        for (int px = -3; px <= 3; px += 3) {
            zeroCost += abs(lpSpTexLum(src, cx + px, cy + py) - lpSpTexLum(dst, cx + px, cy + py));
        }
    }
    if (zeroCost < 0.14f) return float2(0.0f);

    // 3-step hierarchical 3x3 SAD match (step 4 -> 2 -> 1, range +/-11 px)
    float bestCost = zeroCost;
    int bestDx = 0, bestDy = 0;
    for (int dy = -8; dy <= 8; dy += 4) {
        for (int dx = -8; dx <= 8; dx += 4) {
            if (dx == 0 && dy == 0) continue;
            float cost = float(dx * dx + dy * dy) * 0.00045f;
            for (int py = -3; py <= 3; py += 3) {
                for (int px = -3; px <= 3; px += 3) {
                    cost += abs(lpSpTexLum(src, cx + px, cy + py) - lpSpTexLum(dst, cx + px + dx, cy + py + dy));
                }
            }
            if (cost < bestCost) { bestCost = cost; bestDx = dx; bestDy = dy; }
        }
    }
    int mDx = bestDx, mDy = bestDy;
    for (int dy = bestDy - 2; dy <= bestDy + 2; dy += 2) {
        for (int dx = bestDx - 2; dx <= bestDx + 2; dx += 2) {
            float cost = float(dx * dx + dy * dy) * 0.00045f;
            for (int py = -3; py <= 3; py += 3) {
                for (int px = -3; px <= 3; px += 3) {
                    cost += abs(lpSpTexLum(src, cx + px, cy + py) - lpSpTexLum(dst, cx + px + dx, cy + py + dy));
                }
            }
            if (cost < bestCost) { bestCost = cost; mDx = dx; mDy = dy; }
        }
    }
    int fDx = mDx, fDy = mDy;
    for (int dy = mDy - 1; dy <= mDy + 1; dy++) {
        for (int dx = mDx - 1; dx <= mDx + 1; dx++) {
            float cost = float(dx * dx + dy * dy) * 0.00045f;
            for (int py = -3; py <= 3; py += 3) {
                for (int px = -3; px <= 3; px += 3) {
                    cost += abs(lpSpTexLum(src, cx + px, cy + py) - lpSpTexLum(dst, cx + px + dx, cy + py + dy));
                }
            }
            if (cost < bestCost) { bestCost = cost; fDx = dx; fDy = dy; }
        }
    }
    // Accept motion only if it significantly beats zero-motion (prevents false hair/skin texture matches!)
    if (bestCost > zeroCost * 0.72f) return float2(0.0f);
    return float2(float(fDx), float(fDy));
}

kernel void lpSpeechFlowCalc(
    texture2d<float, access::read> texA [[texture(0)]],
    texture2d<float, access::read> texB [[texture(1)]],
    texture2d<float, access::write> outFlow [[texture(2)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= 64 || gid.y >= 64) return;
    int cx = int(gid.x) * 8 + 4;
    int cy = int(gid.y) * 8 + 4;
    float2 fwd = lpSpMatchBlock(texA, texB, cx, cy);
    float2 bwd = lpSpMatchBlock(texB, texA, cx, cy);
    // Encode [-12..+12] px into [-1..+1] rgba8Snorm
    outFlow.write(float4(clamp(fwd / 12.0f, -1.0f, 1.0f), clamp(bwd / 12.0f, -1.0f, 1.0f)), gid);
}

kernel void lpSpeechFlowSmooth(
    texture2d<float, access::read> inFlow [[texture(0)]],
    texture2d<float, access::write> outFlow [[texture(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= 64 || gid.y >= 64) return;
    float4 acc = float4(0.0f);
    float wSum = 0.0f;
    for (int dy = -1; dy <= 1; dy++) {
        int y = clamp(int(gid.y) + dy, 0, 63);
        for (int dx = -1; dx <= 1; dx++) {
            int x = clamp(int(gid.x) + dx, 0, 63);
            float w = (dx == 0 && dy == 0) ? 4.0f : ((dx == 0 || dy == 0) ? 2.0f : 1.0f);
            acc += inFlow.read(uint2(uint(x), uint(y))) * w;
            wSum += w;
        }
    }
    outFlow.write(clamp(acc / wSum, -1.0f, 1.0f), gid);
}
"""

private struct LPSpeechHGParamsSwift {
    var kpSource: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var kpDriving: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var compStrideC, compStrideD, compStrideH, compStrideW: UInt32
    var outStrideC, outStrideD, outStrideH, outStrideW: UInt32
    init(s: [SIMD3<Float>], d: [SIMD3<Float>], cs: [Int], os: [Int]) {
        func v4(_ a: [SIMD3<Float>], _ i: Int) -> SIMD4<Float> { SIMD4(a[i].x, a[i].y, a[i].z, 0) }
        kpSource = (v4(s,0),v4(s,1),v4(s,2),v4(s,3),v4(s,4),v4(s,5),v4(s,6),v4(s,7),v4(s,8),v4(s,9),v4(s,10),v4(s,11),v4(s,12),v4(s,13),v4(s,14),v4(s,15),v4(s,16),v4(s,17),v4(s,18),v4(s,19),v4(s,20))
        kpDriving = (v4(d,0),v4(d,1),v4(d,2),v4(d,3),v4(d,4),v4(d,5),v4(d,6),v4(d,7),v4(d,8),v4(d,9),v4(d,10),v4(d,11),v4(d,12),v4(d,13),v4(d,14),v4(d,15),v4(d,16),v4(d,17),v4(d,18),v4(d,19),v4(d,20))
        compStrideC = UInt32(cs[1]); compStrideD = UInt32(cs[2]); compStrideH = UInt32(cs[3]); compStrideW = UInt32(cs[4])
        outStrideC = UInt32(os[1]); outStrideD = UInt32(os[2]); outStrideH = UInt32(os[3]); outStrideW = UInt32(os[4])
    }
}

private struct LPSpeechWarpParamsSwift {
    var kpDelta: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var fsStrideC, fsStrideD, fsStrideH, fsStrideW: UInt32
    var maskStrideC, maskStrideD, maskStrideH, maskStrideW: UInt32
    var outStrideC, outStrideH, outStrideW, pad: UInt32
    init(s: [SIMD3<Float>], d: [SIMD3<Float>], fs: [Int], ms: [Int], os: [Int]) {
        func d4(_ i: Int) -> SIMD4<Float> { let v = s[i] - d[i]; return SIMD4(v.x, v.y, v.z, 0) }
        kpDelta = (d4(0),d4(1),d4(2),d4(3),d4(4),d4(5),d4(6),d4(7),d4(8),d4(9),d4(10),d4(11),d4(12),d4(13),d4(14),d4(15),d4(16),d4(17),d4(18),d4(19),d4(20))
        fsStrideC = UInt32(fs[1]); fsStrideD = UInt32(fs[2]); fsStrideH = UInt32(fs[3]); fsStrideW = UInt32(fs[4])
        maskStrideC = UInt32(ms[1]); maskStrideD = UInt32(ms[2]); maskStrideH = UInt32(ms[3]); maskStrideW = UInt32(ms[4])
        outStrideC = UInt32(os[1]); outStrideH = UInt32(os[2]); outStrideW = UInt32(os[3]); pad = 0
    }
}

private struct LPSpeechOccParamsSwift { var featStrideC, featStrideH, featStrideW, occStrideH, occStrideW: UInt32 }
private struct LPSpeechCopyParamsSwift { var strideC, strideH, strideW, pad: UInt32; var gain: SIMD4<Float>; var bias: SIMD4<Float> }

struct LivePortraitSpeechFrame {
    let texA: MTLTexture
    let texB: MTLTexture
    let headAngles: SIMD3<Float>
    let gestureWeight: Float
    let lipLine: SIMD4<Float>
    let neutralEdges: [SIMD2<Float>]
    let edgesA: [SIMD2<Float>]
    let edgesB: [SIMD2<Float>]
    let flowAB: MTLTexture?
    let blend: Float
    let mixAlpha: Float
    let talkGlow: Float
}

// The main actor owns the playback callback. stateLock protects session state,
// caches and idle work. workQueue owns model lifetime and waits for gpuQueue
// before reusing a runtime. Each GPU slot is released only after its copy.
final class LivePortraitSpeechEngine: @unchecked Sendable {
    static let shared = LivePortraitSpeechEngine()

    private struct DittoConfig {
        let xs0: [Float]     // 265
        let scaleA: Float
        let sc: [Float]      // 63
        let eyeOpen: [Float] // 2
        let eyeBall: [Float] // 6
        let vMin: [Float]    // 265
        let vMax: [Float]    // 265
    }

    private struct PortraitContext {
        let portraitId: String
        let fsBuf: MTLBuffer
        let fsStrides: [Int]
        let compBuf: MTLBuffer
        let compStrides: [Int]
        let scale: Float
        let pitch66: [Float]
        let yaw66: [Float]
        let roll66: [Float]
        let tVec: [Float] // 3
        let exp63: [Float]
        let articulation: LivePortraitArticulation
        let kpC: [SIMD3<Float>]
        let kpS: [SIMD3<Float>]
        let gain: SIMD4<Float>
        let bias: SIMD4<Float>
    }

    private final class LoadedRuntime {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let buildPSO: MTLComputePipelineState
        let warpPSO: MTLComputePipelineState
        let occPSO: MTLComputePipelineState
        let copyPSO: MTLComputePipelineState
        let flowCalcPSO: MTLComputePipelineState
        let flowSmoothPSO: MTLComputePipelineState
        let flowTmpTex: MTLTexture

        let modelHuBERT: MLModel
        let modelLMDM: MLModel
        let modelF: MLModel
        let modelM: MLModel
        let modelS: MLModel
        let modelWcore: MLModel
        let modelWtail: MLModel
        let modelG: MLModel
        let cfg: DittoConfig
        let alphasCumprod: [Float]

        // Reusable zero-copy buffers (double-buffered feat & img for ANE || GPU pipelining!)
        let hgInBuf: MTLBuffer; let hgInArr: MLMultiArray
        let maskBuf: MTLBuffer; let maskArr: MLMultiArray
        let occBuf: MTLBuffer; let occArr: MLMultiArray
        let warpedBuf: MTLBuffer; let warpedArr: MLMultiArray
        let featBufs: [MTLBuffer]; let featArrs: [MLMultiArray]
        let imgBufs: [MTLBuffer]; let imgArrs: [MLMultiArray]
        let kpPairArr: MLMultiArray
        let wcoreOpts = MLPredictionOptions()
        let wtailOpts = [MLPredictionOptions(), MLPredictionOptions()]
        let gOpts = [MLPredictionOptions(), MLPredictionOptions()]

        init?(device: MTLDevice, modelDir: URL) {
            self.device = device
            guard let q = device.makeCommandQueue(),
                  let lib = try? device.makeLibrary(source: lpSpeechMetalSource, options: nil),
                  let f1 = lib.makeFunction(name: "lpSpeechBuildHG"),
                  let f2 = lib.makeFunction(name: "lpSpeechWarpFS"),
                  let f3 = lib.makeFunction(name: "lpSpeechApplyOcc"),
                  let f4 = lib.makeFunction(name: "lpSpeechCopyLUT"),
                  let f5 = lib.makeFunction(name: "lpSpeechFlowCalc"),
                  let f6 = lib.makeFunction(name: "lpSpeechFlowSmooth"),
                  let p1 = try? device.makeComputePipelineState(function: f1),
                  let p2 = try? device.makeComputePipelineState(function: f2),
                  let p3 = try? device.makeComputePipelineState(function: f3),
                  let p4 = try? device.makeComputePipelineState(function: f4),
                  let p5 = try? device.makeComputePipelineState(function: f5),
                  let p6 = try? device.makeComputePipelineState(function: f6),
                  let cfgData = try? Data(contentsOf: modelDir.appendingPathComponent("ditto_cfg.bin")),
                  cfgData.count == 867 * 4 else { return nil }
            let ftd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Snorm, width: 64, height: 64, mipmapped: false)
            ftd.usage = [.shaderRead, .shaderWrite]
            ftd.storageMode = .private
            guard let fTmp = device.makeTexture(descriptor: ftd) else { return nil }
            self.queue = q
            self.buildPSO = p1; self.warpPSO = p2; self.occPSO = p3; self.copyPSO = p4
            self.flowCalcPSO = p5; self.flowSmoothPSO = p6; self.flowTmpTex = fTmp

            var floats = [Float](repeating: 0, count: 867)
            _ = floats.withUnsafeMutableBytes { cfgData.copyBytes(to: $0) }
            self.cfg = DittoConfig(
                xs0: Array(floats[0..<265]),
                scaleA: floats[265],
                sc: Array(floats[266..<329]),
                eyeOpen: Array(floats[329..<331]),
                eyeBall: Array(floats[331..<337]),
                vMin: Array(floats[337..<602]),
                vMax: Array(floats[602..<867])
            )

            // Cosine DDIM schedule (n_timestep = 1000)
            var acp = [Float](repeating: 1, count: 1000)
            var alphas = [Double](repeating: 0, count: 1001)
            for i in 0...1000 {
                let u = (Double(i) / 1000.0 + 0.008) / 1.008 * (.pi * 0.5)
                alphas[i] = cos(u) * cos(u)
            }
            let a0 = alphas[0]
            for i in 0...1000 { alphas[i] /= a0 }
            var prod = 1.0
            for i in 0..<1000 {
                let beta = min(0.999, max(0.0, 1.0 - alphas[i + 1] / alphas[i]))
                prod *= (1.0 - beta)
                acp[i] = Float(prod)
            }
            self.alphasCumprod = acp

            let aneCfg = MLModelConfiguration(); aneCfg.computeUnits = .cpuAndNeuralEngine
            let gpuCfg = MLModelConfiguration(); gpuCfg.computeUnits = .cpuAndGPU
            let allCfg = MLModelConfiguration(); allCfg.computeUnits = .all
            do {
                self.modelHuBERT = try MLModel(contentsOf: modelDir.appendingPathComponent("HuBERT.mlmodelc"), configuration: aneCfg)
                self.modelLMDM = try MLModel(contentsOf: modelDir.appendingPathComponent("DittoLMDM.mlmodelc"), configuration: aneCfg)
                self.modelF = try MLModel(contentsOf: modelDir.appendingPathComponent("F.mlmodelc"), configuration: allCfg)
                self.modelM = try MLModel(contentsOf: modelDir.appendingPathComponent("M.mlmodelc"), configuration: allCfg)
                self.modelS = try MLModel(contentsOf: modelDir.appendingPathComponent("S.mlmodelc"), configuration: aneCfg)
                self.modelWcore = try MLModel(contentsOf: modelDir.appendingPathComponent("Wcore.mlmodelc"), configuration: aneCfg)
                self.modelWtail = try MLModel(contentsOf: modelDir.appendingPathComponent("Wtail.mlmodelc"), configuration: aneCfg)
                // Run G on GPU so Wcore (ANE, 48ms) and G (GPU, 77ms) execute concurrently in a 2-stage pipeline!
                self.modelG = try MLModel(contentsOf: modelDir.appendingPathComponent("G.mlmodelc"), configuration: gpuCfg)

                (hgInBuf, hgInArr) = try Self.allocZC(device: device, shape: [1, 110, 16, 64, 64])
                (maskBuf, maskArr) = try Self.allocZC(device: device, shape: [1, 22, 16, 64, 64])
                (occBuf, occArr) = try Self.allocZC(device: device, shape: [1, 1, 64, 64])
                (warpedBuf, warpedArr) = try Self.allocZC(device: device, shape: [1, 512, 64, 64])
                let f0 = try Self.allocZC(device: device, shape: [1, 256, 64, 64])
                let f1 = try Self.allocZC(device: device, shape: [1, 256, 64, 64])
                self.featBufs = [f0.0, f1.0]; self.featArrs = [f0.1, f1.1]
                let i0 = try Self.allocZC(device: device, shape: [1, 3, 512, 512])
                let i1 = try Self.allocZC(device: device, shape: [1, 3, 512, 512])
                self.imgBufs = [i0.0, i1.0]; self.imgArrs = [i0.1, i1.1]
                self.kpPairArr = try MLMultiArray(shape: [1, 126], dataType: .float16)
            } catch {
                return nil
            }
            wcoreOpts.outputBackings = ["mask": maskArr, "occlusion": occArr]
            wtailOpts[0].outputBackings = ["feature": featArrs[0]]
            wtailOpts[1].outputBackings = ["feature": featArrs[1]]
            gOpts[0].outputBackings = ["image": imgArrs[0]]
            gOpts[1].outputBackings = ["image": imgArrs[1]]
        }

        private static func allocZC(device: MTLDevice, shape: [Int]) throws -> (MTLBuffer, MLMultiArray) {
            var strides = [Int](repeating: 1, count: shape.count)
            for i in stride(from: shape.count - 2, through: 0, by: -1) { strides[i] = strides[i + 1] * shape[i + 1] }
            let bytes = ((shape.reduce(1, *) * 2 + 4095) / 4096) * 4096
            var ptr: UnsafeMutableRawPointer?
            posix_memalign(&ptr, 4096, bytes)
            let buf = device.makeBuffer(bytesNoCopy: ptr!, length: bytes, options: .storageModeShared) { p, _ in free(p) }!
            let arr = try MLMultiArray(dataPointer: ptr!, shape: shape.map { NSNumber(value: $0) }, dataType: .float16, strides: strides.map { NSNumber(value: $0) })
            return (buf, arr)
        }
    }

    private let workQueue = DispatchQueue(label: "com.dots.liveportrait.speech.ane", qos: .userInitiated)
    private let gpuQueue = DispatchQueue(label: "com.dots.liveportrait.speech.gpu", qos: .userInitiated)
    private let stateLock = NSLock()

    private var runtime: LoadedRuntime?
    private var portraitCtx: PortraitContext?
    private var unloadWorkItem: DispatchWorkItem?
    private var isPrewarming = false

    private var sessionToken: UInt64 = 0
    private var isActive = false
    private var timing: LivePortraitSpeechTiming?
    private var headTrack = LivePortraitHeadTrack()
    private var jawGaps = [Float]()
    // Start with a 90 ms budget until the first GPU timings arrive.
    private var frameCost = 0.090
    private var totalDurationSec: Double = 0
    private var lastSampledKeyframe: Int = 0
    private struct SpeechSample {
        let texture: MTLTexture
        let articulation: LivePortraitArticulation
        let edges: [SIMD2<Float>]
    }
    private var frameCache: [Int: SpeechSample] = [:]
    private var freeTextures: [MTLTexture] = []
    private var flowCache: [Int: MTLTexture] = [:]
    private var freeFlowTextures: [MTLTexture] = []
    private var lastDeliveredFrame: LivePortraitSpeechFrame?
    private var releaseFrame: LivePortraitSpeechFrame?
    private var releaseStartedAt: CFTimeInterval = 0
    private static let releaseDurationSec: Double = 0.13

    var modelDirectory: URL { LivePortraitStore.defaultModelDirectory }

    var isAvailable: Bool {
        let fm = FileManager.default
        let dir = modelDirectory
        let req = ["HuBERT.mlmodelc", "DittoLMDM.mlmodelc", "ditto_cfg.bin", "F.mlmodelc", "M.mlmodelc", "S.mlmodelc", "Wcore.mlmodelc", "Wtail.mlmodelc", "G.mlmodelc"]
        return req.allSatisfy { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    var speechModelsSizeBytes: Int64 {
        let fm = FileManager.default
        let dir = modelDirectory
        let items = ["HuBERT.mlmodelc", "DittoLMDM.mlmodelc", "ditto_cfg.bin"]
        var total: Int64 = 0
        for name in items {
            let url = dir.appendingPathComponent(name)
            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               let sz = attrs[.size] as? NSNumber,
               (attrs[.type] as? FileAttributeType) == .typeRegular {
                total += sz.int64Value
            } else if let en = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let f as URL in en {
                    if let sz = try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize { total += Int64(sz) }
                }
            }
        }
        return total
    }

    @MainActor private var pendingStart: ((Bool) -> Void)?

    @MainActor private func finishStart(_ success: Bool) {
        let callback = pendingStart
        pendingStart = nil
        callback?(success)
    }

    private func isRetainedByRelease(_ tex: MTLTexture) -> Bool {
        guard let r = releaseFrame else { return false }
        return r.texA === tex || r.texB === tex || r.flowAB === tex
    }

    private func recycleReleaseFrameLocked() {
        guard let r = releaseFrame else { return }
        releaseFrame = nil
        freeTextures.append(r.texA)
        if r.texB !== r.texA { freeTextures.append(r.texB) }
        if let flow = r.flowAB { freeFlowTextures.append(flow) }
    }

    private func nextReleaseFrameLocked() -> LivePortraitSpeechFrame? {
        guard let r = releaseFrame else { return nil }
        let k = Float(1.0 - (CACurrentMediaTime() - releaseStartedAt) / Self.releaseDurationSec)
        guard k > 0.001 else {
            recycleReleaseFrameLocked()
            return nil
        }
        let s = k * k * (3.0 - 2.0 * k)
        return LivePortraitSpeechFrame(
            texA: r.texA, texB: r.texB,
            headAngles: r.headAngles, gestureWeight: r.gestureWeight,
            lipLine: r.lipLine, neutralEdges: r.neutralEdges,
            edgesA: r.edgesA, edgesB: r.edgesB,
            flowAB: r.flowAB, blend: r.blend,
            mixAlpha: r.mixAlpha * s,
            talkGlow: r.talkGlow * s
        )
    }

    @MainActor func stopSpeech(fadeOut: Bool = true) {
        stateLock.lock()
        sessionToken &+= 1
        let wasActive = isActive
        isActive = false
        if fadeOut, wasActive, let last = lastDeliveredFrame, last.mixAlpha > 0.01 {
            recycleReleaseFrameLocked()
            releaseFrame = last
            releaseStartedAt = CACurrentMediaTime()
        } else {
            recycleReleaseFrameLocked()
        }
        lastDeliveredFrame = nil
        for sample in frameCache.values where !isRetainedByRelease(sample.texture) {
            freeTextures.append(sample.texture)
        }
        frameCache.removeAll(keepingCapacity: false)
        for ft in flowCache.values where !isRetainedByRelease(ft) {
            freeFlowTextures.append(ft)
        }
        flowCache.removeAll(keepingCapacity: false)
        timing = nil
        headTrack = LivePortraitHeadTrack()
        jawGaps.removeAll()
        lastSampledKeyframe = 0
        stateLock.unlock()
        scheduleIdleUnload()
        finishStart(false)
    }

    @MainActor func unloadRuntimeNow() {
        stopSpeech(fadeOut: false)
        cancelIdleUnload()
        workQueue.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let active = self.isActive
            if !active {
                self.frameCache.removeAll(keepingCapacity: false)
                self.freeTextures.removeAll(keepingCapacity: false)
                self.flowCache.removeAll(keepingCapacity: false)
                self.freeFlowTextures.removeAll(keepingCapacity: false)
            }
            self.stateLock.unlock()
            if !active {
                self.runtime = nil
                self.portraitCtx = nil
            }
        }
    }

    /// Reads the current pair of rendered Ditto speech frames at 120Hz directly from Metal view (lock-only, zero allocation).
    func currentSpeechFrame(at playbackTime: Double, isSpeaking: Bool) -> LivePortraitSpeechFrame? {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard isActive, isSpeaking, let timing, playbackTime < totalDurationSec else {
            return nextReleaseFrameLocked()
        }
        let t = max(0.0, playbackTime)
        let idxA = timing.index(at: t)
        let idxB = min(timing.times.count - 1, idxA + 1)
        lastSampledKeyframe = idxA

        // Pick closest available frames if renderer is catching up
        func lookup(_ target: Int) -> SpeechSample? {
            if let exact = frameCache[target] { return exact }
            var bestKey: Int?
            var bestDist = Int.max
            for k in frameCache.keys {
                let d = abs(k - target)
                if d < bestDist { bestDist = d; bestKey = k }
            }
            return bestKey.flatMap { frameCache[$0] }
        }
        let neutralStart = idxA < timing.firstRenderedIndex
        guard let a = lookup(neutralStart ? idxB : idxA) else { return nextReleaseFrameLocked() }
        let b = lookup(idxB) ?? a
        let texA = a.texture, texB = b.texture

        // Short utterances need time at full articulation between both ramps.
        let ramp = min(0.072, totalDurationSec * 0.18)
        let fadeIn = timing.onset(at: t, ramp: ramp)
        let fadeOut = Float(min(1, max(0, totalDurationSec - t) / ramp))
        let sIn = fadeIn * fadeIn * (3.0 - 2.0 * fadeIn)
        let sOut = fadeOut * fadeOut * (3.0 - 2.0 * fadeOut)
        let flowAB: MTLTexture? = (texA !== texB && frameCache[idxA]?.texture === texA && frameCache[idxB]?.texture === texB) ? flowCache[idxA] : nil
        // The projected aperture is known before the texture arrives. Its
        // slope stays stable even if the next GPU pass finishes mid-gesture.
        let blend = timing.progress(at: t, index: idxA,
            before: jawGaps[max(0, idxA - 1)], from: jawGaps[idxA], to: jawGaps[idxB],
            after: jawGaps[min(jawGaps.count - 1, idxB + 1)])
        let frame = LivePortraitSpeechFrame(
            texA: texA, texB: texB,
            headAngles: headTrack.pose(at: t),
            gestureWeight: timing.gestureWeight(at: t),
            lipLine: a.articulation.lipLine, neutralEdges: a.articulation.neutralEdges,
            edgesA: a.edges, edgesB: b.edges,
            flowAB: flowAB,
            blend: (texA === texB) ? 0.0 : blend,
            mixAlpha: min(sIn, sOut),
            talkGlow: min(1.0, 0.45 + 0.50 * sIn * sOut)
        )
        lastDeliveredFrame = frame
        if releaseFrame != nil { recycleReleaseFrameLocked() }
        return frame
    }

    func prewarmIfNeeded(device: MTLDevice, portraitId: String, sourcePhotoPath: String) {
        guard isAvailable else { return }
        stateLock.lock()
        let skip = isPrewarming || isActive
        if !skip { isPrewarming = true }
        stateLock.unlock()
        if skip { return }

        cancelIdleUnload()
        workQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.stateLock.lock()
                self.isPrewarming = false
                self.stateLock.unlock()
            }
            if let rt = self.ensureRuntime(device: device) {
                _ = self.ensurePortraitContext(rt: rt, portraitId: portraitId, sourcePhotoPath: sourcePhotoPath)
            }
            self.scheduleIdleUnload()
        }
    }

    /// Prepares HuBERT + Ditto LMDM motion + first preroll frames, calls `onReady(true)` right when audio should start!
    @MainActor func prepareSpeech(
        audioData: Data,
        portraitId: String,
        sourcePhotoPath: String,
        device: MTLDevice,
        onReady callback: @escaping @MainActor (Bool) -> Void
    ) {
        cancelIdleUnload()
        stateLock.lock()
        sessionToken &+= 1
        let myToken = sessionToken
        isActive = false
        for sample in frameCache.values where !isRetainedByRelease(sample.texture) {
            freeTextures.append(sample.texture)
        }
        frameCache.removeAll(keepingCapacity: false)
        for ft in flowCache.values where !isRetainedByRelease(ft) {
            freeFlowTextures.append(ft)
        }
        flowCache.removeAll(keepingCapacity: false)
        lastSampledKeyframe = 0
        stateLock.unlock()

        finishStart(false)
        pendingStart = callback
        let onReady: @MainActor (Bool) -> Void = { [weak self] success in
            guard let self, self.isTokenCurrent(myToken) else { return }
            if success { self.finishStart(true) } else { self.stopSpeech(fadeOut: false) }
        }

        workQueue.async { [weak self] in
            guard let self else { return }
            guard let samples16k = Self.decodeAudioTo16kMono(audioData), samples16k.count >= 1600 else {
                Task { @MainActor in onReady(false) }
                return
            }
            guard self.isTokenCurrent(myToken) else { return }

            guard let rt = self.ensureRuntime(device: device),
                  let pCtx = self.ensurePortraitContext(rt: rt, portraitId: portraitId, sourcePhotoPath: sourcePhotoPath) else {
                Task { @MainActor in onReady(false) }
                return
            }
            guard self.isTokenCurrent(myToken) else { return }

            let durationSec = Double(samples16k.count) / 16000.0
            let numFrames25 = max(4, Int(ceil(durationSec * 25.0)))
            let silentPrefix = 10 // 0.40s guaranteed silent anchor in exact LMDM latent space!
            let totalFrames25 = numFrames25 + silentPrefix

            // Keep the time base fixed within an utterance. Budget for the slower stage
            // and leave room for the next motion window and display work.
            self.stateLock.lock()
            let targetFPS = min(25.0, max(8.0, floor(0.90 / self.frameCost)))
            self.stateLock.unlock()
            let timing = LivePortraitSpeechTiming(audio: samples16k, fps: targetFPS)
            let frameCount = timing.times.count
            var silentD0 = [Float](repeating: 0, count: 265)
            var nextFrame = timing.firstRenderedIndex
            self.stateLock.lock()
            guard self.sessionToken == myToken else { self.stateLock.unlock(); return }
            self.timing = timing
            self.headTrack = LivePortraitHeadTrack()
            self.jawGaps = [Float](repeating: 0, count: frameCount)
            self.totalDurationSec = durationSec
            self.isActive = true
            self.stateLock.unlock()

            // Pose zero is normally the neutral portrait already on screen.
            // The first interval buys time to render the next pose during playback.
            let prerollCount = min(frameCount, 2) - timing.firstRenderedIndex
            var audioStarted = false
            let gpuSlotSem = DispatchSemaphore(value: 2)
            let gpuGroup = DispatchGroup()

            let completed = self.streamMotions(rt: rt, audio: samples16k, silentPrefix: silentPrefix,
                numFrames25: totalFrames25, steps: 15, token: myToken) { motions, start, end in
                if start == 0 {
                    for k in 4..<8 {
                        for d in 202..<265 { silentD0[d] += motions[k][d] * 0.25 }
                    }
                }
                // Keep Ditto's native 25 Hz clock for head motion. Append only
                // the stable part of the window, before the mutable overlap.
                let head = motions[max(silentPrefix, start)..<end].map(Self.headAngles)
                self.stateLock.lock()
                guard self.sessionToken == myToken else { self.stateLock.unlock(); return false }
                self.headTrack.append(head)
                self.stateLock.unlock()
                let lo = max(silentPrefix, start - 5)
                let hi = min(totalFrames25, end + 4)
                let kp = self.buildFullFaceKeypoints(rt: rt, pCtx: pCtx, motions: Array(motions[lo..<hi]),
                    d0: silentD0, offset: lo - silentPrefix, numFrames25: numFrames25)
                let limit = end - silentPrefix
                while nextFrame < frameCount {
                    // Drop obsolete work after an underrun, preserving the alternating
                    // ANE/GPU slot order and the original audio timestamps.
                    self.stateLock.lock()
                    let cursor = self.lastSampledKeyframe
                    self.stateLock.unlock()
                    if nextFrame < cursor {
                        nextFrame += ((cursor - nextFrame) / 2) * 2
                    }
                    let time = timing.times[nextFrame]
                    let pos = time * 25
                    let left = min(numFrames25 - 1, Int(pos))
                    let right = min(numFrames25 - 1, left + 1)
                    if right >= limit { break }
                    let index = left + silentPrefix - lo
                    let points = pCtx.articulation.pose(in: kp, at: Double(index) + (pos - Double(left)),
                        source: pCtx.kpS, scale: pCtx.scale, audio: samples16k, time: time)
                    let aperture = pCtx.articulation.aperture(of: points, source: pCtx.kpS, scale: pCtx.scale)
                    let k = nextFrame
                    nextFrame += 1
                    // Backpressure: don't render more than 12 keyframes ahead of playback to keep VRAM tiny (~18 MB)
                    while self.isTokenCurrent(myToken) {
                        self.stateLock.lock()
                        guard self.sessionToken == myToken else { self.stateLock.unlock(); return false }
                        self.jawGaps[k] = aperture
                        let lead = k - self.lastSampledKeyframe
                        let started = audioStarted
                        self.stateLock.unlock()
                        if !started || lead < 12 { break }
                        Thread.sleep(forTimeInterval: 0.020)
                    }
                    guard self.isTokenCurrent(myToken) else { return false }

                    gpuSlotSem.wait()
                    let slot = k & 1
                    let begin = CACurrentMediaTime()
                    guard self.runStageANE(rt: rt, pCtx: pCtx, kpDIn: points, slot: slot) else {
                        gpuSlotSem.signal()
                        return false
                    }
                    let aneTime = CACurrentMediaTime() - begin

                    gpuGroup.enter()
                    let frameIndex = k
                    self.gpuQueue.async { [weak self] in
                        defer { gpuGroup.leave() }
                        guard let self, self.isTokenCurrent(myToken) else {
                            gpuSlotSem.signal()
                            return
                        }
                        let gpuStart = CACurrentMediaTime()
                        let tex = self.runStageGPU(rt: rt, pCtx: pCtx, slot: slot)
                        let edges = tex == nil ? LivePortraitArticulation.emptyEdges
                            : pCtx.articulation.edges(image: rt.imgArrs[slot], aperture: aperture)
                        gpuSlotSem.signal()
                        if let tex {
                            var shouldSignalReady = false
                            var prevTexForFlow: MTLTexture?
                            self.stateLock.lock()
                            if self.sessionToken == myToken {
                                prevTexForFlow = self.frameCache[frameIndex - 1]?.texture
                            }
                            self.stateLock.unlock()

                            let computedFlow: MTLTexture? = prevTexForFlow.flatMap { self.computeFlowPair(rt: rt, texA: $0, texB: tex) }

                            self.stateLock.lock()
                            if self.sessionToken == myToken {
                                let cost = max(aneTime, CACurrentMediaTime() - gpuStart)
                                self.frameCost += (min(0.25, cost) - self.frameCost) * 0.12
                                self.frameCache[frameIndex] = SpeechSample(texture: tex,
                                    articulation: pCtx.articulation, edges: edges)
                                if let cf = computedFlow { self.flowCache[frameIndex - 1] = cf }
                                // Always retain the latest pair if audio outruns rendering.
                                let evictBefore = min(self.lastSampledKeyframe - 2, frameIndex - 1)
                                if evictBefore > 0 {
                                    for oldKey in self.frameCache.keys where oldKey < evictBefore {
                                        if let recycled = self.frameCache.removeValue(forKey: oldKey) {
                                            self.freeTextures.append(recycled.texture)
                                        }
                                        if let rFlow = self.flowCache.removeValue(forKey: oldKey) {
                                            self.freeFlowTextures.append(rFlow)
                                        }
                                    }
                                }
                                if !audioStarted && self.frameCache.count >= prerollCount {
                                    audioStarted = true
                                    shouldSignalReady = true
                                }
                            } else {
                                self.freeTextures.append(tex)
                                if let cf = computedFlow { self.freeFlowTextures.append(cf) }
                            }
                            self.stateLock.unlock()
                            if shouldSignalReady {
                                Task { @MainActor in onReady(true) }
                            }
                        } else {
                            self.stateLock.lock()
                            let started = audioStarted
                            self.stateLock.unlock()
                            if !started {
                                Task { @MainActor in onReady(false) }
                            }
                        }
                    }
                }

                return true
            }
            gpuGroup.wait()
            if (!completed || !audioStarted) && self.isTokenCurrent(myToken) {
                Task { @MainActor in onReady(false) }
            }
            self.scheduleIdleUnload()
        }
    }

    // MARK: - Private Runtime & CoreML Stages

    private func isTokenCurrent(_ token: UInt64) -> Bool {
        stateLock.lock()
        let ok = (sessionToken == token)
        stateLock.unlock()
        return ok
    }

    private func ensureRuntime(device: MTLDevice) -> LoadedRuntime? {
        if let rt = runtime { return rt }
        let loaded = LoadedRuntime(device: device, modelDir: modelDirectory)
        runtime = loaded
        return loaded
    }

    private func cancelIdleUnload() {
        stateLock.lock(); defer { stateLock.unlock() }
        unloadWorkItem?.cancel()
        unloadWorkItem = nil
    }

    private func scheduleIdleUnload() {
        cancelIdleUnload()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let stillTalking = self.isActive
            if !stillTalking {
                self.frameCache.removeAll(keepingCapacity: false)
                self.freeTextures.removeAll(keepingCapacity: false)
                self.flowCache.removeAll(keepingCapacity: false)
                self.freeFlowTextures.removeAll(keepingCapacity: false)
            }
            self.stateLock.unlock()
            if !stillTalking {
                self.runtime = nil
                self.portraitCtx = nil
            }
        }
        stateLock.lock()
        unloadWorkItem?.cancel()
        unloadWorkItem = item
        stateLock.unlock()
        workQueue.asyncAfter(deadline: .now() + 60.0, execute: item)
    }

    private func ensurePortraitContext(rt: LoadedRuntime, portraitId: String, sourcePhotoPath: String) -> PortraitContext? {
        if let cur = portraitCtx, cur.portraitId == portraitId { return cur }
        guard let nsImg = NSImage(contentsOfFile: sourcePhotoPath),
              let rawCG = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }

        // Reuse exact LivePortraitBaker crop + clean studio bokeh so edges, hair fringe & tone match DP03 1-to-1!
        let (cropped, orig512RGBA) = LivePortraitBaker.cropPortrait(cgImage: rawCG)
        var rgba256 = [UInt8](repeating: 255, count: 256 * 256 * 4)
        let ctx = CGContext(data: &rgba256, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 256 * 4,
                            space: livePortraitSRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: 256, height: 256))

        guard let inArr = try? MLMultiArray(shape: [1, 3, 256, 256], dataType: .float16) else { return nil }
        let ptr = inArr.dataPointer.assumingMemoryBound(to: Float16.self)
        let sC = inArr.strides[1].intValue, sH = inArr.strides[2].intValue, sW = inArr.strides[3].intValue
        for y in 0..<256 {
            for x in 0..<256 {
                let p = (y * 256 + x) * 4, b = y * sH + x * sW
                ptr[0 * sC + b] = Float16(Float(rgba256[p]) / 255.0)
                ptr[1 * sC + b] = Float16(Float(rgba256[p + 1]) / 255.0)
                ptr[2 * sC + b] = Float16(Float(rgba256[p + 2]) / 255.0)
            }
        }
        guard let fOut = try? rt.modelF.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": inArr])),
              let mOut = try? rt.modelM.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": inArr])),
              let fsArr = fOut.featureValue(for: "f_s")?.multiArrayValue,
              let compArr = fOut.featureValue(for: "compressed")?.multiArrayValue else { return nil }

        func copyBuf(_ arr: MLMultiArray) -> MTLBuffer {
            var maxIdx = 0
            for d in 0..<arr.shape.count { maxIdx += (arr.shape[d].intValue - 1) * arr.strides[d].intValue }
            return rt.device.makeBuffer(bytes: arr.dataPointer, length: (maxIdx + 1) * 2, options: .storageModeShared)!
        }
        func readArr(_ arr: MLMultiArray, _ count: Int) -> [Float] {
            let p = arr.dataPointer.assumingMemoryBound(to: Float16.self)
            return (0..<count).map { Float(p[$0]) }
        }

        let scale = readArr(mOut.featureValue(for: "scale")!.multiArrayValue!, 1)[0]
        let pitch66 = readArr(mOut.featureValue(for: "pitch")!.multiArrayValue!, 66)
        let yaw66 = readArr(mOut.featureValue(for: "yaw")!.multiArrayValue!, 66)
        let roll66 = readArr(mOut.featureValue(for: "roll")!.multiArrayValue!, 66)
        let tVec = readArr(mOut.featureValue(for: "t")!.multiArrayValue!, 3)
        let exp63 = readArr(mOut.featureValue(for: "exp")!.multiArrayValue!, 63)
        let kp63 = readArr(mOut.featureValue(for: "kp")!.multiArrayValue!, 63)
        let kpC = (0..<21).map { SIMD3(kp63[$0 * 3], kp63[$0 * 3 + 1], kp63[$0 * 3 + 2]) }
        let expS = (0..<21).map { SIMD3(exp63[$0 * 3], exp63[$0 * 3 + 1], exp63[$0 * 3 + 2]) }
        let kpS = Self.transformKP(kpC: kpC, exp: expS, pitchDeg: Self.bin66ToDeg(pitch66), yawDeg: Self.bin66ToDeg(yaw66), rollDeg: Self.bin66ToDeg(roll66), scale: scale, t: SIMD2(tVec[0], tVec[1]))

        // Calibrate LUT (gain/bias) + 2-scale detail strength against neutral output so tone & sharpness match DP03 1-to-1
        let (srcMean, srcStd) = Self.rgbStats(rgba: orig512RGBA, count: 512 * 512)
        let tmpCtx = PortraitContext(
            portraitId: portraitId,
            fsBuf: copyBuf(fsArr), fsStrides: fsArr.strides.map(\.intValue),
            compBuf: copyBuf(compArr), compStrides: compArr.strides.map(\.intValue),
            scale: scale, pitch66: pitch66, yaw66: yaw66, roll66: roll66, tVec: tVec, exp63: exp63,
            articulation: LivePortraitArticulation(source: cropped),
            kpC: kpC, kpS: kpS, gain: SIMD4(1, 1, 1, 1), bias: .zero
        )
        guard runStageANE(rt: rt, pCtx: tmpCtx, kpDIn: kpS, slot: 0),
              (try? rt.modelG.prediction(from: MLDictionaryFeatureProvider(dictionary: ["feature": rt.featArrs[0]]), options: rt.gOpts[0])) != nil else { return nil }
        let (genMean, genStd) = Self.f16ImgStats(rt.imgArrs[0])
        let gain3 = SIMD3<Float>(
            min(1.18, max(0.86, 1.0 + ((srcStd.x / max(0.02, genStd.x)) - 1.0) * 0.65)),
            min(1.18, max(0.86, 1.0 + ((srcStd.y / max(0.02, genStd.y)) - 1.0) * 0.65)),
            min(1.18, max(0.86, 1.0 + ((srcStd.z / max(0.02, genStd.z)) - 1.0) * 0.65))
        )
        let bias3 = (srcMean - genMean * gain3) * 0.65
        let detailStrength = Self.calibrateDetailStrength(orig512: orig512RGBA, genArr: rt.imgArrs[0], gain: gain3, bias: bias3)

        var articulation = tmpCtx.articulation
        articulation.calibrateNeutral(rt.imgArrs[0], scale: scale)
        let finalCtx = PortraitContext(
            portraitId: portraitId,
            fsBuf: tmpCtx.fsBuf, fsStrides: tmpCtx.fsStrides,
            compBuf: tmpCtx.compBuf, compStrides: tmpCtx.compStrides,
            scale: scale, pitch66: pitch66, yaw66: yaw66, roll66: roll66, tVec: tVec, exp63: exp63,
            articulation: articulation,
            kpC: kpC, kpS: kpS,
            gain: SIMD4(gain3.x, gain3.y, gain3.z, 1),
            bias: SIMD4(bias3.x, bias3.y, bias3.z, detailStrength)
        )
        portraitCtx = finalCtx
        return finalCtx
    }

    private func streamMotions(rt: LoadedRuntime, audio: [Float], silentPrefix: Int, numFrames25: Int,
                               steps: Int, token: UInt64, consume: (ArraySlice<[Float]>, Int, Int) -> Bool) -> Bool {
        // Exact Wav2Vec2FeatureExtractor (do_normalize = true): zero-mean unit-variance over the utterance!
        var sum: Double = 0
        for x in audio { sum += Double(x) }
        let mean = sum / Double(max(1, audio.count))
        var varSum: Double = 0
        for x in audio { let d = Double(x) - mean; varSum += d * d }
        let std = sqrt(varSum / Double(max(1, audio.count)) + 1e-7)
        let normScale: Float = std > 0.002 ? Float(1.0 / std) : 0.0
        let meanF = Float(mean)

        let prefixSamples = silentPrefix * 640
        let splitLen = 6480 // chunksize=(3,5,2)
        let padPre = splitLen - (5 + 2) * 640 // 2000
        var padded = [Float](repeating: 0, count: padPre + prefixSamples + audio.count + splitLen)
        if normScale > 0 {
            let dstStart = padPre + prefixSamples
            for idx in 0..<audio.count {
                padded[dstStart + idx] = (audio[idx] - meanF) * normScale
            }
        }

        guard let inArr = try? MLMultiArray(shape: [1, 6480], dataType: .float32) else { return false }
        let inPtr = inArr.dataPointer.assumingMemoryBound(to: Float.self)

        var frames = [[Float]]()

        var i = 0
        func extendFeatures(to end: Int) -> Bool {
            while i < end {
                guard isTokenCurrent(token) else { return false }
                let sss = i * 640
                _ = padded.withUnsafeBufferPointer { buf in
                    memcpy(inPtr, buf.baseAddress!.advanced(by: sss), splitLen * 4)
                }
                guard let out = try? rt.modelHuBERT.prediction(from: MLDictionaryFeatureProvider(dictionary: ["audio_chunk": inArr])),
                      let feat = out.featureValue(for: "feat")?.multiArrayValue else { return false }
                let fPtr = feat.dataPointer.assumingMemoryBound(to: Float16.self)
                let s1 = feat.strides[1].intValue, s2 = feat.strides[2].intValue
                for t in 0..<5 {
                    var row = [Float](repeating: 0, count: 1024)
                    let base = t * s1
                    for d in 0..<1024 { row[d] = Float(fPtr[base + d * s2]) }
                    frames.append(row)
                }
                i += 5
            }
            return true
        }
        let seqLen = 80, overlap = 10, validLen = seqLen - overlap
        let cfg = rt.cfg

        // Natural Neutral+Warm emotion matching official Ditto v0.4 distribution (~83% Neutral, ~14% Happy)
        let emo: [Float] = [0.03, 0.0, 0.0, 0.14, 0.83, 0.0, 0.0, 0.0]

        guard let xArr = try? MLMultiArray(shape: [1, 80, 265], dataType: .float16),
              let cfArr = try? MLMultiArray(shape: [1, 265], dataType: .float16),
              let ceArr = try? MLMultiArray(shape: [1, 80, 1103], dataType: .float16),
              let tcArr = try? MLMultiArray(shape: [1], dataType: .int32) else { return false }

        let xPtr = xArr.dataPointer.assumingMemoryBound(to: Float16.self)
        let cfPtr = cfArr.dataPointer.assumingMemoryBound(to: Float16.self)
        let cePtr = ceArr.dataPointer.assumingMemoryBound(to: Float16.self)
        let tcPtr = tcArr.dataPointer.assumingMemoryBound(to: Int32.self)
        let xS1 = xArr.strides[1].intValue, xS2 = xArr.strides[2].intValue
        let ceS1 = ceArr.strides[1].intValue, ceS2 = ceArr.strides[2].intValue

        // DDIM time pairs
        var times = [Int]()
        for s in 0...steps {
            let v = -1.0 + Double(s) * 1000.0 / Double(steps)
            times.append(Int(v))
        }
        times.reverse()

        // Deterministic fast Box-Muller Gaussian RNG for clean repeatable motion
        var rngState: UInt64 = 0x9E3779B97F4A7C15
        func nextNormal() -> Float {
            func nextU() -> Float {
                rngState = rngState &* 6364136223846793005 &+ 1442695040888963407
                return max(1e-7, Float((rngState >> 40) & 0xFFFFFF) / Float(0x1000000))
            }
            return sqrt(-2.0 * log(nextU())) * cos(2.0 * .pi * nextU())
        }

        var kpCond = cfg.xs0
        var resSeq = ArraySlice<[Float]>()
        var pos = 0

        while pos < numFrames25 {
            guard isTokenCurrent(token) else { return false }
            guard extendFeatures(to: min(numFrames25, pos + seqLen)) else { return false }
            for d in 0..<265 { cfPtr[d] = Float16(kpCond[d]) }
            for t in 0..<seqLen {
                let af = frames[min(numFrames25 - 1 - pos, t)]
                let row = t * ceS1
                for d in 0..<1024 { cePtr[row + d * ceS2] = Float16(af[d]) }
                for d in 0..<8    { cePtr[row + (1024 + d) * ceS2] = Float16(emo[d]) }
                for d in 0..<2    { cePtr[row + (1032 + d) * ceS2] = Float16(cfg.eyeOpen[d]) }
                for d in 0..<6    { cePtr[row + (1034 + d) * ceS2] = Float16(cfg.eyeBall[d]) }
                for d in 0..<63   { cePtr[row + (1040 + d) * ceS2] = Float16(cfg.sc[d]) }
            }

            var xCur = [Float](repeating: 0, count: seqLen * 265)
            for k in 0..<xCur.count { xCur[k] = nextNormal() }

            for sIdx in 0..<steps {
                guard isTokenCurrent(token) else { return false }
                let tCur = max(0, min(999, times[sIdx]))
                let tNext = times[sIdx + 1]
                tcPtr[0] = Int32(tCur)
                for t in 0..<seqLen {
                    let row = t * xS1, base = t * 265
                    for d in 0..<265 { xPtr[row + d * xS2] = Float16(xCur[base + d]) }
                }
                guard let out = try? rt.modelLMDM.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                    "x": xArr, "cond_frame": cfArr, "cond": ceArr, "time_cond": tcArr
                ])),
                let xsArr = out.featureValue(for: "x_start")?.multiArrayValue else { return false }
                let xsPtr = xsArr.dataPointer.assumingMemoryBound(to: Float16.self)
                let oS1 = xsArr.strides[1].intValue, oS2 = xsArr.strides[2].intValue

                let alpha = rt.alphasCumprod[tCur]
                let aRecip = sqrt(1.0 / max(1e-6, 1.0 - alpha))
                let bRecip = sqrt(max(1e-6, 1.0 / max(1e-6, alpha) - 1.0))

                if tNext < 0 {
                    for t in 0..<seqLen {
                        let row = t * oS1, base = t * 265
                        for d in 0..<265 { xCur[base + d] = Float(xsPtr[row + d * oS2]) }
                    }
                } else {
                    let alphaNext = rt.alphasCumprod[max(0, min(999, tNext))]
                    let sigma = sqrt(max(0.0, (1.0 - alpha / alphaNext) * (1.0 - alphaNext) / max(1e-6, 1.0 - alpha)))
                    let c = sqrt(max(0.0, 1.0 - alphaNext - sigma * sigma))
                    let sqNext = sqrt(alphaNext)
                    for t in 0..<seqLen {
                        let row = t * oS1, base = t * 265
                        for d in 0..<265 {
                            let x0 = Float(xsPtr[row + d * oS2])
                            let predNoise = aRecip * xCur[base + d] - x0 / bRecip
                            xCur[base + d] = x0 * sqNext + c * predNoise + sigma * nextNormal()
                        }
                    }
                }
            }

            var clipFrames = [[Float]]()
            clipFrames.reserveCapacity(seqLen)
            for t in 0..<seqLen {
                let base = t * 265
                clipFrames.append(Array(xCur[base..<(base + 265)]))
            }
            if resSeq.isEmpty {
                resSeq = clipFrames[...]
            } else {
                let rStart = resSeq.endIndex - overlap
                for k in 0..<overlap {
                    let alpha = Float(k) / Float(overlap)
                    for d in 0..<265 {
                        resSeq[rStart + k][d] = resSeq[rStart + k][d] * (1.0 - alpha) + clipFrames[k][d] * alpha
                    }
                }
                resSeq.append(contentsOf: clipFrames[overlap...])
            }
            let idxCond = resSeq.endIndex - overlap - 1
            kpCond = cfg.xs0
            for d in 0..<202 { kpCond[d] = resSeq[idxCond][d] }
            // The next window rewrites ten overlapping frames. Hold four more
            // for the symmetric brow filter and interpolate across the boundary.
            let final = resSeq.endIndex >= numFrames25
            let start = max(0, pos - 4)
            let end = final ? numFrames25 : pos + validLen - 4
            for i in pos..<min(numFrames25, resSeq.endIndex) {
                for d in 202..<265 {
                    resSeq[i][d] = min(cfg.vMax[d], max(cfg.vMin[d], resSeq[i][d]))
                }
            }
            guard consume(resSeq, start, end) else { return false }
            if final { return true }
            pos += validLen
            frames.removeFirst(validLen)
            // Retain the overlap, brow history and a left interpolation sample.
            resSeq.removeFirst(pos - 9 - resSeq.startIndex)
        }
        return true
    }

    private func buildFullFaceKeypoints(
        rt: LoadedRuntime,
        pCtx: PortraitContext,
        motions: [[Float]],
        d0: [Float],
        offset: Int, numFrames25: Int
    ) -> [[SIMD3<Float>]] {
        guard !motions.isEmpty else { return [] }
        let n = motions.count
        let scaleRatio = rt.cfg.scaleA / max(0.1, pCtx.scale)
        let yawS = Self.bin66ToDeg(pCtx.yaw66)
        let pitchS = Self.bin66ToDeg(pCtx.pitch66)
        let rollS = Self.bin66ToDeg(pCtx.roll66)

        // The renderer applies head motion to all layers after lip synthesis.
        let lipIndices: Set<Int> = [6, 12, 14, 17, 19, 20]
        let fadeN = min(4, max(1, numFrames25 / 4))
        var out = [[SIMD3<Float>]]()
        out.reserveCapacity(n)

        for i in 0..<n {
            let m = motions[i]
            let edge = min(i + offset, numFrames25 - 1 - i - offset)
            var env = min(1, Float(edge + 1) / Float(fadeN))
            env = env * env * (3.0 - 2.0 * env)

            // The renderer already fades the face at both ends of the utterance.
            var expV = (0..<21).map { kp in
                SIMD3(pCtx.exp63[kp * 3], pCtx.exp63[kp * 3 + 1], pCtx.exp63[kp * 3 + 2])
            }
            let lipW = scaleRatio * 1.05
            for kp in lipIndices {
                let bx = 202 + kp * 3
                expV[kp] += SIMD3(
                    (m[bx]     - d0[bx])     * lipW,
                    (m[bx + 1] - d0[bx + 1]) * lipW,
                    (m[bx + 2] - d0[bx + 2]) * lipW
                )
            }
            // Smooth symmetric LMDM brow intonation (9-frame window, 0.55x, zero head wobble!)
            let bLo = max(0, i - 4), bHi = min(n - 1, i + 4)
            let bInv = 1.0 / Float(bHi - bLo + 1)
            for kp in [1, 2, 3, 7] {
                let weight = scaleRatio * (kp < 3 ? 0.55 : 0.32) * env
                let bx = 202 + kp * 3
                var sx: Float = 0, sy: Float = 0, sz: Float = 0
                for j in bLo...bHi {
                    sx += motions[j][bx] - d0[bx]
                    sy += motions[j][bx + 1] - d0[bx + 1]
                    sz += motions[j][bx + 2] - d0[bx + 2]
                }
                expV[kp] += SIMD3(sx * bInv * weight, sy * bInv * weight, sz * bInv * weight)
            }

            out.append(Self.transformKP(kpC: pCtx.kpC, exp: expV, pitchDeg: pitchS, yawDeg: yawS, rollDeg: rollS, scale: pCtx.scale, t: SIMD2(pCtx.tVec[0], pCtx.tVec[1])))
        }
        return out
    }

    private func runStageANE(rt: LoadedRuntime, pCtx: PortraitContext, kpDIn: [SIMD3<Float>], slot: Int) -> Bool {
        let kpD = kpDIn
        // Skip S.mlmodelc global dtx/dty stitching when head pose == source so hair, eyes & shoulders stay rock-solid!

        var hgP = LPSpeechHGParamsSwift(s: pCtx.kpS, d: kpD, cs: pCtx.compStrides, os: rt.hgInArr.strides.map(\.intValue))
        if let cmd = rt.queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() {
            enc.setComputePipelineState(rt.buildPSO)
            enc.setBuffer(pCtx.compBuf, offset: 0, index: 0); enc.setBuffer(rt.hgInBuf, offset: 0, index: 1)
            enc.setBytes(&hgP, length: MemoryLayout<LPSpeechHGParamsSwift>.stride, index: 2)
            enc.dispatchThreads(MTLSize(width: 64, height: 64, depth: 16), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 2))
            enc.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
            guard cmd.status == .completed else { return false }
        } else { return false }
        guard (try? rt.modelWcore.prediction(from: MLDictionaryFeatureProvider(dictionary: ["hg_in": rt.hgInArr]), options: rt.wcoreOpts)) != nil else { return false }

        var wP = LPSpeechWarpParamsSwift(s: pCtx.kpS, d: kpD, fs: pCtx.fsStrides, ms: rt.maskArr.strides.map(\.intValue), os: rt.warpedArr.strides.map(\.intValue))
        if let cmd = rt.queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() {
            enc.setComputePipelineState(rt.warpPSO)
            enc.setBuffer(pCtx.fsBuf, offset: 0, index: 0); enc.setBuffer(rt.maskBuf, offset: 0, index: 1); enc.setBuffer(rt.warpedBuf, offset: 0, index: 2)
            enc.setBytes(&wP, length: MemoryLayout<LPSpeechWarpParamsSwift>.stride, index: 3)
            enc.dispatchThreads(MTLSize(width: 64, height: 64, depth: 16), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 2))
            enc.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
            guard cmd.status == .completed else { return false }
        } else { return false }
        guard (try? rt.modelWtail.prediction(from: MLDictionaryFeatureProvider(dictionary: ["warped": rt.warpedArr]), options: rt.wtailOpts[slot])) != nil else { return false }

        var oP = LPSpeechOccParamsSwift(
            featStrideC: UInt32(rt.featArrs[slot].strides[1].intValue),
            featStrideH: UInt32(rt.featArrs[slot].strides[2].intValue),
            featStrideW: UInt32(rt.featArrs[slot].strides[3].intValue),
            occStrideH: UInt32(rt.occArr.strides[2].intValue),
            occStrideW: UInt32(rt.occArr.strides[3].intValue)
        )
        if let cmd = rt.queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() {
            enc.setComputePipelineState(rt.occPSO)
            enc.setBuffer(rt.featBufs[slot], offset: 0, index: 0); enc.setBuffer(rt.occBuf, offset: 0, index: 1)
            enc.setBytes(&oP, length: MemoryLayout<LPSpeechOccParamsSwift>.stride, index: 2)
            enc.dispatchThreads(MTLSize(width: 64, height: 64, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
            guard cmd.status == .completed else { return false }
        } else { return false }
        return true
    }

    private func runStageGPU(rt: LoadedRuntime, pCtx: PortraitContext, slot: Int) -> MTLTexture? {
        guard (try? rt.modelG.prediction(from: MLDictionaryFeatureProvider(dictionary: ["feature": rt.featArrs[slot]]), options: rt.gOpts[slot])) != nil else {
            return nil
        }
        let tex: MTLTexture
        stateLock.lock()
        let recycled = freeTextures.popLast()
        stateLock.unlock()
        if let r = recycled {
            tex = r
        } else {
            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 512, height: 512, mipmapped: false)
            td.usage = [.shaderRead, .shaderWrite]
            td.storageMode = .private
            guard let t = rt.device.makeTexture(descriptor: td) else { return nil }
            tex = t
        }
        var cP = LPSpeechCopyParamsSwift(
            strideC: UInt32(rt.imgArrs[slot].strides[1].intValue),
            strideH: UInt32(rt.imgArrs[slot].strides[2].intValue),
            strideW: UInt32(rt.imgArrs[slot].strides[3].intValue),
            pad: 0,
            gain: pCtx.gain,
            bias: pCtx.bias
        )
        if let cmd = rt.queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() {
            enc.setComputePipelineState(rt.copyPSO)
            enc.setBuffer(rt.imgBufs[slot], offset: 0, index: 0)
            enc.setTexture(tex, index: 0)
            enc.setBytes(&cP, length: MemoryLayout<LPSpeechCopyParamsSwift>.stride, index: 1)
            enc.dispatchThreads(MTLSize(width: 512, height: 512, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
            guard cmd.status == .completed else { return nil }
        } else { return nil }
        return tex
    }

    private func computeFlowPair(rt: LoadedRuntime, texA: MTLTexture, texB: MTLTexture) -> MTLTexture? {
        let outFlow: MTLTexture
        stateLock.lock()
        let recycled = freeFlowTextures.popLast()
        stateLock.unlock()
        if let r = recycled {
            outFlow = r
        } else {
            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Snorm, width: 64, height: 64, mipmapped: false)
            td.usage = [.shaderRead, .shaderWrite]
            td.storageMode = .private
            guard let t = rt.device.makeTexture(descriptor: td) else { return nil }
            outFlow = t
        }
        if let cmd = rt.queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() {
            enc.setComputePipelineState(rt.flowCalcPSO)
            enc.setTexture(texA, index: 0)
            enc.setTexture(texB, index: 1)
            enc.setTexture(rt.flowTmpTex, index: 2)
            enc.dispatchThreads(MTLSize(width: 64, height: 64, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            enc.setComputePipelineState(rt.flowSmoothPSO)
            enc.setTexture(rt.flowTmpTex, index: 0)
            enc.setTexture(outFlow, index: 1)
            enc.dispatchThreads(MTLSize(width: 64, height: 64, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            enc.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
            guard cmd.status == .completed else { return nil }
        } else { return nil }
        return outFlow
    }

    // MARK: - Math & Audio Helpers

    private static func decodeAudioTo16kMono(_ data: Data) -> [Float]? {
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("dots-ditto-\(UUID().uuidString).audio")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        guard (try? data.write(to: tmpURL, options: .atomic)) != nil,
              let file = try? AVAudioFile(forReading: tmpURL),
              file.length > 0,
              let dstFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: file.processingFormat, to: dstFmt) else { return nil }
        guard let srcFrames = AVAudioFrameCount(exactly: file.length) else { return nil }
        let dstCap = AVAudioFrameCount(ceil(Double(srcFrames) * (16000.0 / file.processingFormat.sampleRate))) + 256
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: srcFrames),
              let outBuf = AVAudioPCMBuffer(pcmFormat: dstFmt, frameCapacity: dstCap),
              (try? file.read(into: inBuf)) != nil else { return nil }
        var err: NSError?
        var done = false
        conv.convert(to: outBuf, error: &err) { _, st in
            if done { st.pointee = .endOfStream; return nil }
            done = true; st.pointee = .haveData; return inBuf
        }
        guard let ch = outBuf.floatChannelData?[0], outBuf.frameLength > 0 else { return nil }
        return Array(UnsafeBufferPointer(start: ch, count: Int(outBuf.frameLength)))
    }

    private static func calibrateDetailStrength(orig512: [UInt8], genArr: MLMultiArray, gain: SIMD3<Float>, bias: SIMD3<Float>) -> Float {
        let p = genArr.dataPointer.assumingMemoryBound(to: Float16.self)
        let sC = genArr.strides[1].intValue, sH = genArr.strides[2].intValue, sW = genArr.strides[3].intValue
        func origLum(_ x: Int, _ y: Int) -> Float {
            let idx = (y * 512 + x) * 4
            return (0.299 * Float(orig512[idx]) + 0.587 * Float(orig512[idx + 1]) + 0.114 * Float(orig512[idx + 2])) / 255.0
        }
        func genLum(_ x: Int, _ y: Int) -> Float {
            let b = y * sH + x * sW
            let r = min(1.0, max(0.0, Float(p[0 * sC + b]) * gain.x + bias.x))
            let g = min(1.0, max(0.0, Float(p[1 * sC + b]) * gain.y + bias.y))
            let bl = min(1.0, max(0.0, Float(p[2 * sC + b]) * gain.z + bias.z))
            return 0.299 * r + 0.587 * g + 0.114 * bl
        }
        var sumOrig: Double = 0, sumGen: Double = 0
        for y in stride(from: 136, to: 376, by: 4) {
            for x in stride(from: 136, to: 376, by: 4) {
                let lo = 4.0 * origLum(x, y) - origLum(x - 2, y) - origLum(x + 2, y) - origLum(x, y - 2) - origLum(x, y + 2)
                let lg = 4.0 * genLum(x, y)  - genLum(x - 2, y)  - genLum(x + 2, y)  - genLum(x, y - 2)  - genLum(x, y + 2)
                sumOrig += Double(lo * lo)
                sumGen += Double(lg * lg)
            }
        }
        let ratio = Float(sqrt(max(1e-6, sumOrig) / max(1e-6, sumGen)))
        return min(0.92, max(0.22, (ratio - 0.98) * 0.85))
    }

    // Ditto stores pitch, yaw and roll as three consecutive 66-bin distributions.
    private static func headAngles(_ m: [Float]) -> SIMD3<Float> {
        SIMD3(bin66ToDeg(m[1..<67]), bin66ToDeg(m[67..<133]), bin66ToDeg(m[133..<199]))
    }

    private static func bin66ToDeg(_ v: some Collection<Float>) -> Float {
        let peak = v.max() ?? 0
        var sum: Float = 0, moment: Float = 0
        for (i, logit) in v.enumerated() {
            let weight = exp(logit - peak)
            sum += weight
            moment += weight * Float(i)
        }
        return 3 * moment / max(sum, 1e-8) - 97.5
    }

    private static func transformKP(kpC: [SIMD3<Float>], exp: [SIMD3<Float>], pitchDeg: Float, yawDeg: Float, rollDeg: Float, scale: Float, t: SIMD2<Float>) -> [SIMD3<Float>] {
        let p = pitchDeg * .pi / 180, y = yawDeg * .pi / 180, r = rollDeg * .pi / 180
        let rx = simd_float3x3(rows: [SIMD3(1,0,0), SIMD3(0,cos(p),-sin(p)), SIMD3(0,sin(p),cos(p))])
        let ry = simd_float3x3(rows: [SIMD3(cos(y),0,sin(y)), SIMD3(0,1,0), SIMD3(-sin(y),0,cos(y))])
        let rz = simd_float3x3(rows: [SIMD3(cos(r),-sin(r),0), SIMD3(sin(r),cos(r),0), SIMD3(0,0,1)])
        let rot = rz * ry * rx
        return (0..<21).map { i in
            var v = (rot * kpC[i]) + exp[i]
            v *= scale
            v.x += t.x; v.y += t.y
            return v
        }
    }

    private static func rgbStats(rgba b: [UInt8], count: Int) -> (SIMD3<Float>, SIMD3<Float>) {
        var sr = 0.0, sg = 0.0, sb = 0.0, s2r = 0.0, s2g = 0.0, s2b = 0.0, n = 0.0
        for i in stride(from: 0, to: count, by: max(1, count / 8192)) {
            let p = i * 4
            let r = Double(b[p]) / 255, g = Double(b[p + 1]) / 255, bl = Double(b[p + 2]) / 255
            sr += r; sg += g; sb += bl; s2r += r * r; s2g += g * g; s2b += bl * bl; n += 1
        }
        let mr = sr / n, mg = sg / n, mb = sb / n
        return (SIMD3(Float(mr), Float(mg), Float(mb)),
                SIMD3(Float(sqrt(max(1e-4, s2r / n - mr * mr))), Float(sqrt(max(1e-4, s2g / n - mg * mg))), Float(sqrt(max(1e-4, s2b / n - mb * mb)))))
    }

    private static func f16ImgStats(_ arr: MLMultiArray) -> (SIMD3<Float>, SIMD3<Float>) {
        let p = arr.dataPointer.assumingMemoryBound(to: Float16.self)
        let sC = arr.strides[1].intValue, sH = arr.strides[2].intValue, sW = arr.strides[3].intValue
        var sr = 0.0, sg = 0.0, sb = 0.0, s2r = 0.0, s2g = 0.0, s2b = 0.0, n = 0.0
        for y in stride(from: 0, to: 512, by: 8) {
            for x in stride(from: 0, to: 512, by: 8) {
                let b = y * sH + x * sW
                let r = min(1.0, max(0.0, Double(p[0 * sC + b])))
                let g = min(1.0, max(0.0, Double(p[1 * sC + b])))
                let bl = min(1.0, max(0.0, Double(p[2 * sC + b])))
                sr += r; sg += g; sb += bl; s2r += r * r; s2g += g * g; s2b += bl * bl; n += 1
            }
        }
        let mr = sr / n, mg = sg / n, mb = sb / n
        return (SIMD3(Float(mr), Float(mg), Float(mb)),
                SIMD3(Float(sqrt(max(1e-4, s2r / n - mr * mr))), Float(sqrt(max(1e-4, s2g / n - mg * mg))), Float(sqrt(max(1e-4, s2b / n - mb * mb)))))
    }
}
