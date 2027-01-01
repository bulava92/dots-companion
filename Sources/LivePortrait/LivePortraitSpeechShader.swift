let lpSpeechMetalSource = """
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
