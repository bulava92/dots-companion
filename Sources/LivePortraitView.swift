import AppKit
import SwiftUI
import Metal
import MetalKit
import simd

// MARK: - 120Hz Metal Renderer Shader

private let livePortraitRenderMetalSource = """
#include <metal_stdlib>
using namespace metal;

struct LPRenderUniforms {
    float2 tilt;
    float2 cellFrac;
    uint4 slices;
    float2 shift00;
    float2 shift10;
    float2 shift01;
    float2 shift11;
    float2 blinkShiftL;
    float2 blinkShiftR;
    uint blinkSlice;
    float blinkT;
    float breath;
    float mode;
    float hover;
    float talk;
    float clickPulse;
    float eyeTilt;
    float is2D;
    float sharpen;
    float2 leftEyeCenter;
    float2 leftEyeRadius;
    float2 rightEyeCenter;
    float2 rightEyeRadius;
    float time;
    float hoverScale;
    float2 eyeLead;
    float2 motionTilt;
    float2 speechParams; // x = Ditto live speech mixAlpha, y = frame blend (texA -> texB)
    float4 rimColor;
    float4 rotDelta;
    float4 hairSway;
    float4 kissHeart;
    uint4 flowH;
    uint4 flowV;
};

struct LPVOut {
    float4 position [[position]];
    float2 uv;
};

vertex LPVOut lpVertex(uint vid [[vertex_id]]) {
    float2 pos[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    float2 uv[4]  = { float2(0, 1),   float2(1, 1),  float2(0, 0),  float2(1, 0) };
    LPVOut o;
    o.position = float4(pos[vid], 0, 1);
    o.uv = uv[vid];
    return o;
}

float lpSdRBox(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + r;
    return min(max(q.x, q.y), 0.0f) + length(max(q, 0.0f)) - r;
}

float2 lpRot2d(float2 p, float a) {
    float c = cos(a), s = sin(a);
    return float2(p.x * c - p.y * s, p.x * s + p.y * c);
}

float lpSdHeart(float2 p) {
    p.x = abs(p.x);
    if (p.y + p.x > 1.0f) {
        float2 d = p - float2(0.25f, 0.75f);
        return sqrt(dot(d, d)) - 0.35355339f;
    }
    float2 d1 = p - float2(0.0f, 1.0f);
    float2 d2 = p - 0.5f * max(p.x + p.y, 0.0f);
    return sqrt(min(dot(d1, d1), dot(d2, d2))) * sign(p.x - p.y);
}

inline float lpFilmGrain(float2 uv, float t) {
    float f = floor(t * 24.0f);
    float2 p = floor(uv * 380.0f) + float2(f * 17.3f, f * 31.7f);
    float h = fract(sin(dot(p, float2(12.9898f, 78.233f))) * 43758.5453f);
    return (h - 0.5f) * 2.0f;
}

inline float lpEyeBlendMask(float2 uv, float2 center, float2 rad, float tilt) {
    float2 rel = lpRot2d(uv - center, -tilt);
    float yRad = (rel.y < 0.0f) ? (rad.y * 1.48f) : (rad.y * 1.62f);
    float2 n = rel / max(float2(rad.x * 1.38f, yRad), float2(0.011f));
    float d = length(n);
    return 1.0f - smoothstep(0.58f, 1.00f, d);
}

inline float2 lpFlowUV(texture2d_array<float> flows, sampler samp, float2 uv, uint sl) {
    // rg8Snorm stores signed displacement in [-24px, +24px] on 512px -> [-24/512, +24/512] UV
    return flows.sample(samp, clamp(uv, 0.004f, 0.996f), sl).rg * (24.0f / 512.0f);
}

// Fast 5-tap Catmull-Rom bicubic + zero-extra-tap integrated CAS (crisp on sub-pixel flow warps, C1-smooth!)
inline float4 lpSampleCrisp(
    texture2d_array<float> tex, sampler samp, float2 uv, uint sl, float casAmt
) {
    const float2 texSize = float2(512.0f);
    const float2 invSize = float2(1.0f / 512.0f);
    float2 pos = clamp(uv, 0.002f, 0.998f) * texSize;
    float2 center = floor(pos - 0.5f) + 0.5f;
    float2 f = pos - center;
    float2 f2 = f * f;
    float2 f3 = f2 * f;

    float2 w0 = f2 - 0.5f * (f3 + f);
    float2 w1 = 1.5f * f3 - 2.5f * f2 + 1.0f;
    float2 w3 = 0.5f * (f3 - f2);
    float2 w2 = 1.0f - w0 - w1 - w3;

    float2 w12 = w1 + w2;
    float2 tc0 = (center - 1.0f) * invSize;
    float2 tc12 = (center + w2 / max(w12, float2(1e-5f))) * invSize;
    float2 tc3 = (center + 2.0f) * invSize;

    float4 n = tex.sample(samp, float2(tc12.x, tc0.y),  sl);
    float4 w = tex.sample(samp, float2(tc0.x,  tc12.y), sl);
    float4 c = tex.sample(samp, float2(tc12.x, tc12.y), sl);
    float4 e = tex.sample(samp, float2(tc3.x,  tc12.y), sl);
    float4 s = tex.sample(samp, float2(tc12.x, tc3.y),  sl);

    float wSum = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
    float4 bicubic = (n * (w12.x * w0.y) + w * (w0.x * w12.y) + c * (w12.x * w12.y)
                    + e * (w3.x * w12.y) + s * (w12.x * w3.y)) / max(wSum, 1e-4f);
    float3 rgb = clamp(bicubic.rgb, 0.0f, 1.0f);

    if (casAmt > 0.01f) {
        float3 dc = c.rgb;
        float3 mn = min(dc, min(min(n.rgb, s.rgb), min(e.rgb, w.rgb)));
        float3 mx = max(dc, max(max(n.rgb, s.rgb), max(e.rgb, w.rgb)));
        float3 amp = sqrt(clamp(min(mn, 1.0f - mx) / max(mx, float3(1e-4f)), 0.0f, 1.0f));
        float3 weight = -amp * mix(0.0f, 0.21f, clamp(casAmt, 0.0f, 1.0f));
        float3 sharpDelta = ((dc + (n.rgb + s.rgb + e.rgb + w.rgb) * weight) / max(float3(0.20f), 1.0f + 4.0f * weight)) - dc;
        rgb = clamp(rgb + sharpDelta, 0.0f, 1.0f);
    }
    return float4(rgb, clamp(bicubic.a, 0.0f, 1.0f));
}

inline float4 lpSampleCAS(
    texture2d_array<float> frames, texture2d_array<float> flows, sampler samp, float2 uv,
    uint4 sl, uint4 fH, uint4 fV, float2 f, float is2D, float amount
) {
    if (is2D < 0.5f) {
        if (f.x <= 0.002f) return lpSampleCrisp(frames, samp, uv, sl.x, amount);
        if (f.x >= 0.998f) return lpSampleCrisp(frames, samp, uv, sl.y, amount);
        return mix(lpSampleCrisp(frames, samp, uv, sl.x, amount),
                   lpSampleCrisp(frames, samp, uv, sl.y, amount), f.x);
    }

    if (f.x <= 0.002f && f.y <= 0.002f) {
        return lpSampleCrisp(frames, samp, uv, sl.x, amount);
    }

    // 1-step midpoint-refined vertical flow to top row (r0) and bottom row (r1)
    float2 pTop = uv;
    float2 pBot = uv;
    if (f.y > 0.002f) {
        float2 vDown0 = mix(lpFlowUV(flows, samp, uv, fV.x), lpFlowUV(flows, samp, uv, fV.z), f.x);
        float2 vUp0   = mix(lpFlowUV(flows, samp, uv, fV.y), lpFlowUV(flows, samp, uv, fV.w), f.x);
        float2 pTopEst = uv - vDown0 * f.y;
        float2 pBotEst = uv - vUp0 * (1.0f - f.y);
        float2 vDown = mix(lpFlowUV(flows, samp, pTopEst, fV.x), lpFlowUV(flows, samp, pTopEst, fV.z), f.x);
        float2 vUp   = mix(lpFlowUV(flows, samp, pBotEst, fV.y), lpFlowUV(flows, samp, pBotEst, fV.w), f.x);
        pTop = uv - vDown * f.y;
        pBot = uv - vUp * (1.0f - f.y);
    }

    // Horizontal bidirectional flow along top row
    float4 top;
    if (f.x <= 0.002f) {
        top = lpSampleCrisp(frames, samp, pTop, sl.x, amount);
    } else if (f.x >= 0.998f) {
        top = lpSampleCrisp(frames, samp, pTop, sl.y, amount);
    } else {
        float2 hT0 = lpFlowUV(flows, samp, pTop, fH.x);
        float2 hT1 = lpFlowUV(flows, samp, pTop, fH.y);
        float2 hTAB = lpFlowUV(flows, samp, pTop - hT0 * f.x, fH.x);
        float2 hTBA = lpFlowUV(flows, samp, pTop - hT1 * (1.0f - f.x), fH.y);
        float2 uv00 = clamp(pTop - hTAB * f.x, 0.001f, 0.999f);
        float2 uv10 = clamp(pTop - hTBA * (1.0f - f.x), 0.001f, 0.999f);
        top = mix(lpSampleCrisp(frames, samp, uv00, sl.x, amount),
                  lpSampleCrisp(frames, samp, uv10, sl.y, amount), f.x);
    }

    if (f.y <= 0.002f) return top;

    // Horizontal bidirectional flow along bottom row
    float4 bot;
    if (f.x <= 0.002f) {
        bot = lpSampleCrisp(frames, samp, pBot, sl.z, amount);
    } else if (f.x >= 0.998f) {
        bot = lpSampleCrisp(frames, samp, pBot, sl.w, amount);
    } else {
        float2 hB0 = lpFlowUV(flows, samp, pBot, fH.z);
        float2 hB1 = lpFlowUV(flows, samp, pBot, fH.w);
        float2 hBAB = lpFlowUV(flows, samp, pBot - hB0 * f.x, fH.z);
        float2 hBBA = lpFlowUV(flows, samp, pBot - hB1 * (1.0f - f.x), fH.w);
        float2 uv01 = clamp(pBot - hBAB * f.x, 0.001f, 0.999f);
        float2 uv11 = clamp(pBot - hBBA * (1.0f - f.x), 0.001f, 0.999f);
        bot = mix(lpSampleCrisp(frames, samp, uv01, sl.z, amount),
                  lpSampleCrisp(frames, samp, uv11, sl.w, amount), f.x);
    }

    return (f.y >= 0.998f) ? bot : mix(top, bot, f.y);
}

inline float lpSampleAlpha(
    texture2d_array<float> fgMasks, sampler samp, float2 uv, uint4 sl, float2 f, float is2D
) {
    float top = (f.x <= 0.002f) ? fgMasks.sample(samp, uv, sl.x).r
        : ((f.x >= 0.998f) ? fgMasks.sample(samp, uv, sl.y).r
        : mix(fgMasks.sample(samp, uv, sl.x).r, fgMasks.sample(samp, uv, sl.y).r, f.x));
    if (is2D < 0.5f || f.y <= 0.002f) return top;
    float bot = (f.x <= 0.002f) ? fgMasks.sample(samp, uv, sl.z).r
        : ((f.x >= 0.998f) ? fgMasks.sample(samp, uv, sl.w).r
        : mix(fgMasks.sample(samp, uv, sl.z).r, fgMasks.sample(samp, uv, sl.w).r, f.x));
    return (f.y >= 0.998f) ? bot : mix(top, bot, f.y);
}

inline float4 lpSampleCrisp2D(texture2d<float> tex, sampler samp, float2 uv, float casAmt) {
    const float2 texSize = float2(512.0f);
    const float2 invSize = float2(1.0f / 512.0f);
    float2 pos = clamp(uv, 0.002f, 0.998f) * texSize;
    float2 center = floor(pos - 0.5f) + 0.5f;
    float2 f = pos - center;
    float2 f2 = f * f;
    float2 f3 = f2 * f;
    float2 w0 = f2 - 0.5f * (f3 + f);
    float2 w1 = 1.5f * f3 - 2.5f * f2 + 1.0f;
    float2 w3 = 0.5f * (f3 - f2);
    float2 w2 = 1.0f - w0 - w1 - w3;
    float2 w12 = w1 + w2;
    float2 tc0 = (center - 1.0f) * invSize;
    float2 tc12 = (center + w2 / max(w12, float2(1e-5f))) * invSize;
    float2 tc3 = (center + 2.0f) * invSize;
    float4 n = tex.sample(samp, float2(tc12.x, tc0.y));
    float4 w = tex.sample(samp, float2(tc0.x,  tc12.y));
    float4 c = tex.sample(samp, float2(tc12.x, tc12.y));
    float4 e = tex.sample(samp, float2(tc3.x,  tc12.y));
    float4 s = tex.sample(samp, float2(tc12.x, tc3.y));
    float wSum = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
    float4 bicubic = (n * (w12.x * w0.y) + w * (w0.x * w12.y) + c * (w12.x * w12.y)
                    + e * (w3.x * w12.y) + s * (w12.x * w3.y)) / max(wSum, 1e-4f);
    float3 rgb = clamp(bicubic.rgb, 0.0f, 1.0f);
    if (casAmt > 0.01f) {
        float3 dc = c.rgb;
        float3 mn = min(dc, min(min(n.rgb, s.rgb), min(e.rgb, w.rgb)));
        float3 mx = max(dc, max(max(n.rgb, s.rgb), max(e.rgb, w.rgb)));
        float3 amp = sqrt(clamp(min(mn, 1.0f - mx) / max(mx, float3(1e-4f)), 0.0f, 1.0f));
        float3 weight = -amp * mix(0.0f, 0.21f, clamp(casAmt, 0.0f, 1.0f));
        float3 sharpDelta = ((dc + (n.rgb + s.rgb + e.rgb + w.rgb) * weight) / max(float3(0.20f), 1.0f + 4.0f * weight)) - dc;
        rgb = clamp(rgb + sharpDelta, 0.0f, 1.0f);
    }
    return float4(rgb, 1.0f);
}

fragment float4 lpFragment(
    LPVOut in [[stage_in]],
    texture2d_array<float> frames [[texture(0)]],
    texture2d<float> hairMask [[texture(1)]],
    texture2d_array<float> fgMasks [[texture(2)]],
    texture2d_array<float> flows [[texture(3)]],
    texture2d<float> speechTexA [[texture(4)]],
    texture2d<float> speechTexB [[texture(5)]],
    texture2d<float> speechFlow [[texture(6)]],
    constant LPRenderUniforms &u [[buffer(0)]]
) {
    constexpr sampler samp(mag_filter::linear, min_filter::linear, address::clamp_to_edge);

    float2 pRaw = (in.uv * 2.0f - 1.0f) / max(0.85f, u.hoverScale);
    float sq = u.motionTilt.y;
    pRaw *= float2(1.0f - sq, 1.0f + sq);
    if (abs(u.motionTilt.x) > 0.0005f) {
        pRaw = lpRot2d(pRaw, u.motionTilt.x);
    }
    float2 p = pRaw * 1.05f;
    float2 pInner = p;
    if (u.mode < 1.5f) {
        float aY = u.tilt.x * 0.115f;
        float aX = u.tilt.y * 0.100f;
        float cy = cos(aY), sy = sin(aY), cx = cos(aX), sx = sin(aX);
        float3 U = float3(cy, 0.0f, sy);
        float3 V = float3(-sy * sx, cx, cy * sx);
        float3 N = float3(-sy * cx, -sx, cy * cx);
        float D = 3.8f;
        float3 ro = float3(0.0f, 0.0f, -D);
        float3 rd = float3(pRaw.x, pRaw.y, D);
        float denom = max(0.25f, dot(rd, N));
        float tFront = (D * N.z) / denom;
        float3 hitFront = ro + tFront * rd;
        p = float2(dot(hitFront, U), dot(hitFront, V)) * 1.04f;
        float depthOffset = 0.045f;
        float tInner = (D * N.z + depthOffset) / denom;
        float3 hitInner = ro + tInner * rd - N * depthOffset;
        pInner = float2(dot(hitInner, U), dot(hitInner, V)) * 1.028f;
    }

    float frameMask = 1.0f, borderRing = 0.0f, innerBevel = 0.0f, innerShadow = 0.0f, outerShadow = 0.0f, glassSpec = 0.0f;
    float2 uv = pInner * 0.5f + 0.5f;

    if (u.mode < 0.5f) {
        float radius = 0.82f;
        float dist = length(p);
        frameMask = 1.0f - smoothstep(radius - 0.009f, radius + 0.007f, dist);
        borderRing = exp(-pow((dist - radius) / 0.018f, 2.0f));
        innerBevel = exp(-pow((dist - (radius - 0.020f)) / 0.009f, 2.0f)) * frameMask * 0.24f;
        float2 inShP = p - u.tilt * float2(0.032f, 0.028f);
        innerShadow = smoothstep(radius - 0.14f, radius, length(inShP)) * 0.24f * frameMask;
        float2 shOff = float2(-u.tilt.x * 0.028f, 0.046f - u.tilt.y * 0.024f);
        outerShadow = (1.0f - smoothstep(radius - 0.02f, radius + 0.14f, length(p - shOff))) * 0.46f * (1.0f - frameMask);
        uv = (uv - float2(0.5f, 0.48f)) * 0.94f + float2(0.5f, 0.48f);
        float2 lp = float2(-0.32f, -0.38f) + u.tilt * 0.25f;
        float dome = exp(-dot(p - lp, p - lp) * 4.4f);
        float rimG = smoothstep(0.64f, 0.82f, dist) * max(0.0f, dot(normalize(p + 1e-4f), normalize(lp)));
        glassSpec = (dome * 0.075f + rimG * 0.20f) * frameMask;
    } else if (u.mode < 1.5f) {
        float2 hs = float2(0.73f, 0.84f);
        float d = lpSdRBox(p, hs, 0.22f);
        frameMask = 1.0f - smoothstep(-0.009f, 0.007f, d);
        borderRing = exp(-pow(d / 0.017f, 2.0f));
        innerBevel = exp(-pow((d + 0.020f) / 0.009f, 2.0f)) * frameMask * 0.22f;
        float dIn = lpSdRBox(p - u.tilt * float2(0.028f, 0.024f), hs, 0.22f);
        innerShadow = smoothstep(-0.13f, 0.0f, dIn) * 0.22f * frameMask;
        float2 shOff = float2(-u.tilt.x * 0.024f, 0.044f - u.tilt.y * 0.022f);
        outerShadow = (1.0f - smoothstep(-0.01f, 0.14f, lpSdRBox(p - shOff, hs, 0.22f))) * 0.44f * (1.0f - frameMask);
        uv = (uv - float2(0.5f, 0.48f)) * 0.94f + float2(0.5f, 0.48f);
        float2 lp = float2(-0.30f, -0.44f) + u.tilt * 0.23f;
        glassSpec = exp(-dot(p - lp, p - lp) * 4.2f) * 0.07f * frameMask;
    } else {
        float levY = sin(u.time * 1.45f) * 0.007f + u.breath * 0.003f;
        uv = (p * 0.5f + 0.5f);
        uv = (uv - float2(0.5f, 0.50f)) * 1.05f + float2(0.5f, 0.50f + levY);
    }

    float torsoW = smoothstep(0.73f, 0.96f, uv.y);
    uv.y += u.breath * 0.0028f * torsoW;
    float2 baseUV = clamp(uv, 0.002f, 0.998f);
    float2 eyeMid = (u.leftEyeCenter + u.rightEyeCenter) * 0.5f;
    float eyeSpan = max(0.08f, length(u.rightEyeCenter - u.leftEyeCenter));

    float2 sampleUV = baseUV;
    float hw = 0.0f;
    if (abs(u.hairSway.x) > 0.0005f || abs(u.hairSway.y) > 0.0005f || abs(u.hairSway.z) > 0.01f) {
        float2 relLive = lpRot2d(baseUV - eyeMid, -u.eyeTilt);
        float2 liveEll = float2(relLive.x / (eyeSpan * 1.18f), (relLive.y - eyeSpan * 0.36f) / (eyeSpan * 1.52f));
        float liveFaceGuard = smoothstep(0.95f, 1.32f, length(liveEll));
        float2 maskUV = clamp(baseUV - (eyeMid - float2(0.50f, 0.38f)) * 0.45f, 0.002f, 0.998f);
        hw = hairMask.sample(samp, maskUV).r * liveFaceGuard;
        if (hw > 0.003f) {
            float sideT = smoothstep(eyeMid.x - eyeSpan * 0.55f, eyeMid.x + eyeSpan * 0.55f, baseUV.x);
            float2 pivot = mix(eyeMid + float2(-eyeSpan * 0.58f, -eyeSpan * 0.52f),
                               eyeMid + float2( eyeSpan * 0.58f, -eyeSpan * 0.52f), sideT);
            float swingAng = u.hairSway.x * (1.0f + (sideT - 0.5f) * 0.22f) * hw;
            sampleUV = clamp(pivot + lpRot2d(baseUV - pivot, -swingAng) - float2(0.0f, u.hairSway.y * hw), 0.002f, 0.998f);
        }
    }

    float4 col4 = lpSampleCAS(frames, flows, samp, sampleUV, u.slices, u.flowH, u.flowV, u.cellFrac, u.is2D, u.sharpen);
    float3 col = col4.rgb;
    if (u.speechParams.x > 0.002f) {
        float tSp = clamp(u.speechParams.y, 0.0f, 1.0f);
        float spSharp = 0.16f + 4.0f * tSp * (1.0f - tSp) * 0.24f;
        float3 spCol;
        if (tSp <= 0.002f) {
            spCol = lpSampleCrisp2D(speechTexA, samp, baseUV, spSharp).rgb;
        } else if (tSp >= 0.998f) {
            spCol = lpSampleCrisp2D(speechTexB, samp, baseUV, spSharp).rgb;
        } else {
            // Bidirectional GPU optical flow warp -> silky 120fps jaw/lip motion with zero ghosting!
            float4 fl = speechFlow.sample(samp, baseUV);
            float2 uvA = clamp(baseUV - fl.xy * (12.0f / 512.0f) * tSp, 0.002f, 0.998f);
            float2 uvB = clamp(baseUV - fl.zw * (12.0f / 512.0f) * (1.0f - tSp), 0.002f, 0.998f);
            float3 spA = lpSampleCrisp2D(speechTexA, samp, uvA, spSharp).rgb;
            float3 spB = lpSampleCrisp2D(speechTexB, samp, uvB, spSharp).rgb;
            spCol = mix(spA, spB, tSp);
        }
        col = mix(col, spCol, u.speechParams.x);
    }
    float fgAlpha = (u.mode >= 1.5f)
        ? lpSampleAlpha(fgMasks, samp, sampleUV, u.slices, u.cellFrac, u.is2D)
        : 1.0f;

    if (hw > 0.05f && (abs(u.hairSway.z) > 0.02f || abs(u.tilt.x) > 0.05f)) {
        float waveBand = sin(sampleUV.y * 12.0f - u.hairSway.x * 18.0f + (sampleUV.x - 0.5f) * 3.0f);
        float sheenAmt = clamp((u.hairSway.z * 0.12f + u.tilt.x * 0.05f) * (0.5f + 0.5f * waveBand), -0.04f, 0.06f) * hw;
        col = clamp(col * (1.0f + sheenAmt), 0.0f, 1.0f);
    }

    if (u.blinkT > 0.01f) {
        float mL = lpEyeBlendMask(baseUV, u.leftEyeCenter, u.leftEyeRadius, u.eyeTilt);
        float mR = lpEyeBlendMask(baseUV, u.rightEyeCenter, u.rightEyeRadius, u.eyeTilt);
        uint halfSlice = u.blinkSlice;
        uint fullSlice = u.blinkSlice + 9;
        float bRot = u.rotDelta.x;
        if (mL > 0.002f) {
            float2 uvL = clamp(u.leftEyeCenter + lpRot2d(baseUV - u.leftEyeCenter, bRot) + u.blinkShiftL, 0.002f, 0.998f);
            float3 bL = (u.blinkT < 0.5f)
                ? mix(col, frames.sample(samp, uvL, halfSlice).rgb, u.blinkT * 2.0f)
                : mix(frames.sample(samp, uvL, halfSlice).rgb, frames.sample(samp, uvL, fullSlice).rgb, (u.blinkT - 0.5f) * 2.0f);
            col = mix(col, bL, mL);
        }
        if (mR > 0.002f) {
            float2 uvR = clamp(u.rightEyeCenter + lpRot2d(baseUV - u.rightEyeCenter, bRot) + u.blinkShiftR, 0.002f, 0.998f);
            float3 bR = (u.blinkT < 0.5f)
                ? mix(col, frames.sample(samp, uvR, halfSlice).rgb, u.blinkT * 2.0f)
                : mix(frames.sample(samp, uvR, halfSlice).rgb, frames.sample(samp, uvR, fullSlice).rgb, (u.blinkT - 0.5f) * 2.0f);
            col = mix(col, bR, mR);
        }
    }

    float g = lpFilmGrain(baseUV, u.time) * 0.0045f;
    float3 baseRGB;
    float baseA;

    if (u.mode >= 1.5f) {
        float inBounds = step(0.004f, uv.x) * step(uv.x, 0.996f) * step(0.004f, uv.y) * step(uv.y, 0.996f);
        float bCurve = uv.y + pow(abs(uv.x - 0.5f) * 1.32f, 2.0f) * 0.17f;
        float bottomFade = 1.0f - smoothstep(0.79f, 0.96f, bCurve);
        float silA = smoothstep(0.18f, 0.88f, fgAlpha) * bottomFade * inBounds;
        float2 shUV = clamp(baseUV - float2(0.0f, 0.024f), 0.002f, 0.998f);
        float shA = lpSampleAlpha(fgMasks, samp, shUV, u.slices, u.cellFrac, u.is2D);
        shA = smoothstep(0.20f, 0.85f, shA) * bottomFade * 0.30f * (1.0f - silA);
        col = clamp(col + g, 0.0f, 1.0f);
        baseA = silA + shA;
        baseRGB = (col * silA) / max(baseA, 1e-4f);
    } else {
        float vig = (1.0f - smoothstep(0.58f, 0.94f, length(p)) * 0.10f) * (1.0f - innerShadow);
        col = clamp(col * vig + g + float3(1.0f, 0.97f, 0.94f) * (glassSpec + innerBevel * 0.36f), 0.0f, 1.0f);
        float3 accent = mix(u.rimColor.rgb, float3(0.36f, 0.95f, 0.78f), clamp(u.talk * 0.80f, 0.0f, 1.0f));
        float ringAlpha = borderRing * (0.66f + u.hover * 0.22f + u.talk * 0.26f + u.clickPulse * 0.28f);
        float ang = atan2(p.y, p.x);
        float sheen = 0.68f + 0.32f * cos(ang + 2.1f - u.tilt.x * 1.5f);
        float3 ringCol = mix(float3(0.94f, 0.90f, 0.86f), accent, 0.55f + 0.30f * u.talk) * sheen * 1.12f;
        float3 comp = mix(col * frameMask, ringCol, clamp(ringAlpha, 0.0f, 1.0f));
        float compA = max(frameMask, ringAlpha * 0.95f);
        baseA = compA + outerShadow * (1.0f - compA);
        baseRGB = comp / max(baseA, 1e-4f);
    }

    if (u.kissHeart.x > 0.002f && u.kissHeart.x < 0.998f) {
        float hp = u.kissHeart.x;
        float drift = u.kissHeart.y;
        float appear = smoothstep(0.0f, 0.14f, hp);
        float vanish = 1.0f - smoothstep(0.62f, 1.0f, hp);
        float hAlpha = appear * vanish;
        if (hAlpha > 0.002f) {
            float ease = 1.0f - pow(1.0f - hp, 2.2f);
            float2 hCenter = float2(0.08f * drift + sin(hp * 5.2f) * 0.06f * drift + ease * 0.34f * drift, 0.22f - ease * 0.62f);
            float hScale = (0.065f + ease * 0.085f) * (0.7f + 0.3f * appear);
            float2 hpLocal = lpRot2d(pRaw - hCenter, sin(hp * 6.0f) * 0.22f * drift) / max(0.01f, hScale);
            hpLocal.y = -hpLocal.y + 0.45f;
            float hd = lpSdHeart(hpLocal);
            float fill = (1.0f - smoothstep(-0.04f, 0.05f, hd)) * hAlpha * 0.88f;
            float glow = exp(-max(0.0f, hd) * 3.4f) * hAlpha * 0.36f;
            float spec = exp(-dot(hpLocal - float2(-0.22f, 0.72f), hpLocal - float2(-0.22f, 0.72f)) * 12.0f) * fill * 0.55f;
            float3 heartCol = float3(1.0f, 0.36f, 0.48f) + float3(0.45f, 0.35f, 0.35f) * spec;
            float3 glowCol = float3(1.0f, 0.48f, 0.58f);
            float addA = clamp(fill + glow, 0.0f, 1.0f);
            float3 addPremul = heartCol * fill + glowCol * glow * (1.0f - fill);
            float finalA = addA + baseA * (1.0f - addA);
            float3 finalPremul = addPremul + (baseRGB * baseA) * (1.0f - addA);
            return float4(finalPremul, finalA);
        }
    }
    return float4(baseRGB * baseA, baseA);
}
"""

private struct LPRenderUniformsSwift {
    var tilt: SIMD2<Float>
    var cellFrac: SIMD2<Float>
    var slices: SIMD4<UInt32>
    var shift00: SIMD2<Float>
    var shift10: SIMD2<Float>
    var shift01: SIMD2<Float>
    var shift11: SIMD2<Float>
    var blinkShiftL: SIMD2<Float>
    var blinkShiftR: SIMD2<Float>
    var blinkSlice: UInt32
    var blinkT: Float
    var breath: Float
    var mode: Float
    var hover: Float
    var talk: Float
    var clickPulse: Float
    var eyeTilt: Float
    var is2D: Float
    var sharpen: Float
    var leftEyeCenter: SIMD2<Float>
    var leftEyeRadius: SIMD2<Float>
    var rightEyeCenter: SIMD2<Float>
    var rightEyeRadius: SIMD2<Float>
    var time: Float
    var hoverScale: Float
    var eyeLead: SIMD2<Float>
    var motionTilt: SIMD2<Float>
    var speechParams: SIMD2<Float> = .zero
    var rimColor: SIMD4<Float>
    var rotDelta: SIMD4<Float>
    var hairSway: SIMD4<Float>
    var kissHeart: SIMD4<Float>
    var flowH: SIMD4<UInt32>
    var flowV: SIMD4<UInt32>
}

// MARK: - 120Hz MTKView (Transparent hitTest so DragHost handles drag/fling/drop/menu!)

final class LivePortraitMTKView: MTKView, MTKViewDelegate {
    private enum PlaybackState {
        case yawTracking
        case centeringFor(targetMood: Int)
        case reaction(mood: Int, progress: Float)
        case lipSync(openAmt: Float, viseme: Int)
    }

    private struct ReactionSpec {
        let base: UInt32
        let maxIdx: Float
        let enterSpeed: Float
        let exitSpeed: Float
        let isOneWay: Bool
    }

    private let commandQueue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let zeroFlowTex: MTLTexture

    var pack: LivePortraitPack
    var frameStyle: LivePortraitFrameStyle = .circle
    var idleEmotionsEnabled: Bool = true
    var hairPhysicsEnabled: Bool = true
    var lipSyncEnabled: Bool = true
    var externalDragTiltDeg: Float = 0
    var externalHovered: Bool = false

    private var playback: PlaybackState = .yawTracking
    private var gridPos = SIMD2<Float>(Float(LivePortraitLayout.centerCol), Float(LivePortraitLayout.centerRow))
    private var gridVel = SIMD2<Float>(0, 0)
    private var prevGridVel = SIMD2<Float>(0, 0)
    private var hairPos = SIMD2<Float>(0, 0)
    private var hairVel = SIMD2<Float>(0, 0)
    private var smoothTilt = SIMD2<Float>(0, 0)
    private var glassTilt = SIMD2<Float>(0, 0)
    private var smoothHover: Float = 0
    private var clickPulse: Float = 0
    private var smoothLipOpen: Float = 0
    private var activeLipViseme: Int = 0
    private var wasTTSLoading = false

    // Organic idle attention & varied emotions
    private var lastMousePos = NSPoint.zero
    private var lastMouseMoveTime = CACurrentMediaTime()
    private var attention: Float = 1.0
    private var glanceFrom = SIMD2<Float>(0, 0)
    private var glanceTo = SIMD2<Float>(0, 0)
    private var glanceCurrent = SIMD2<Float>(0, 0)
    private var glanceStartTime: CFTimeInterval = 0
    private var glanceDuration: CFTimeInterval = 0.65
    private var nextGlanceTime = CACurrentMediaTime() + 2.0
    private var wasMouseIdle = false

    private var nextIdleActionTime = CACurrentMediaTime() + 4.0
    private var idleBag: [Int] = []
    private var autoIdleMood: Int = 0
    private var autoIdleUntil: CFTimeInterval = 0
    private var autoIdlePeakFrac: Float = 1.0
    private var burstMood: Int = 0
    private var burstUntil: CFTimeInterval = 0
    private var heartStartTime: CFTimeInterval = -10
    private var heartDriftSign: Float = 1.0
    private var heartTriggeredForBurst: Bool = false

    private var startTime = CACurrentMediaTime()
    private var lastFrameTime = CACurrentMediaTime()
    private var lastHighFPSTime = CACurrentMediaTime()
    private var nextBlinkTime = CACurrentMediaTime() + 2.8
    private var blinkStartTime: CFTimeInterval = -10
    private var blinkDur: Double = 0.15
    private var isDoubleBlink = false
    private var activeBlinkAnchor: Int = 0

    init?(frame: NSRect, pack: LivePortraitPack) {
        let dev = pack.frames.device
        guard let queue = dev.makeCommandQueue(),
              let lib = try? dev.makeLibrary(source: livePortraitRenderMetalSource, options: nil),
              let vfn = lib.makeFunction(name: "lpVertex"),
              let ffn = lib.makeFunction(name: "lpFragment") else { return nil }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vfn
        desc.fragmentFunction = ffn
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        desc.colorAttachments[0].isBlendingEnabled = true
        desc.colorAttachments[0].rgbBlendOperation = .add
        desc.colorAttachments[0].alphaBlendOperation = .add
        desc.colorAttachments[0].sourceRGBBlendFactor = .one
        desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        desc.colorAttachments[0].sourceAlphaBlendFactor = .one
        desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pso = try? dev.makeRenderPipelineState(descriptor: desc) else { return nil }
        let ztd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Snorm, width: 1, height: 1, mipmapped: false)
        ztd.usage = [.shaderRead]
        guard let zTex = dev.makeTexture(descriptor: ztd) else { return nil }
        var zeroPx: [Int8] = [0, 0, 0, 0]
        zTex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zeroPx, bytesPerRow: 4)

        self.commandQueue = queue
        self.pipeline = pso
        self.zeroFlowTex = zTex
        self.pack = pack
        super.init(frame: frame, device: dev)
        self.delegate = self
        self.colorPixelFormat = .bgra8Unorm
        self.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        self.preferredFramesPerSecond = 120
        self.isPaused = false
        self.enableSetNeedsDisplay = false
        self.wantsLayer = true
        self.layer?.isOpaque = false
        (self.layer as? CAMetalLayer)?.isOpaque = false
        self.layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.wantsLayer = true
        self.layer?.isOpaque = false
        (self.layer as? CAMetalLayer)?.isOpaque = false
        self.layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    // Pass all mouse/drag/drop/right-click events directly to Dots Companion's DragHost!
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func trigger(_ reaction: LivePortraitReaction) {
        guard reaction != .none else { return }
        let now = CACurrentMediaTime()
        burstMood = reaction.rawValue
        autoIdlePeakFrac = 1.0
        heartTriggeredForBurst = false
        switch reaction {
        case .kiss:      burstUntil = now + 2.4
        case .airKiss:   burstUntil = now + 2.8
        case .wink, .winkRight: burstUntil = now + 2.0
        case .surprised: burstUntil = now + 1.15
        default:         burstUntil = now + 2.2
        }
        clickPulse = 0.7
    }

    private func reactionSpec(for mood: Int) -> ReactionSpec {
        switch mood {
        case 1:  return ReactionSpec(base: LivePortraitLayout.smileBase,   maxIdx: 15, enterSpeed: 15, exitSpeed: 13, isOneWay: false)
        case 2:  return ReactionSpec(base: LivePortraitLayout.winkBase,    maxIdx: 20, enterSpeed: 19, exitSpeed: 28, isOneWay: true)
        case 4:  return ReactionSpec(base: LivePortraitLayout.surpBase,    maxIdx: 11, enterSpeed: 28, exitSpeed: 18, isOneWay: false)
        case 5:  return ReactionSpec(base: LivePortraitLayout.coyBase,     maxIdx: 15, enterSpeed: 14, exitSpeed: 12, isOneWay: false)
        case 6:  return ReactionSpec(base: LivePortraitLayout.shyBase,     maxIdx: 15, enterSpeed: 13, exitSpeed: 12, isOneWay: false)
        case 7:  return ReactionSpec(base: LivePortraitLayout.kissBase,    maxIdx: 24, enterSpeed: 18, exitSpeed: 28, isOneWay: true)
        case 8:  return ReactionSpec(base: LivePortraitLayout.airKissBase, maxIdx: 28, enterSpeed: 17, exitSpeed: 28, isOneWay: true)
        case 9:  return ReactionSpec(base: LivePortraitLayout.curiousBase, maxIdx: 14, enterSpeed: 14, exitSpeed: 12, isOneWay: false)
        case 10: return ReactionSpec(base: LivePortraitLayout.dreamyBase,  maxIdx: 14, enterSpeed: 11, exitSpeed: 11, isOneWay: false)
        case 11: return ReactionSpec(base: LivePortraitLayout.winkRBase,   maxIdx: 20, enterSpeed: 19, exitSpeed: 28, isOneWay: true)
        default: return ReactionSpec(base: LivePortraitLayout.smileBase,   maxIdx: 15, enterSpeed: 15, exitSpeed: 13, isOneWay: false)
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let rawDt = now - lastFrameTime
        let dt = Float(min(0.05, max(0.001, rawDt)))
        lastFrameTime = now

        // Cursor direction relative to the portrait view center on screen
        var cursorTilt = SIMD2<Float>(0, 0)
        if let win = window {
            let m = NSEvent.mouseLocation
            if hypot(m.x - lastMousePos.x, m.y - lastMousePos.y) > 2.5 {
                lastMousePos = m
                lastMouseMoveTime = now
            }
            let viewRectInWin = convert(bounds, to: nil)
            let screenRect = win.convertToScreen(viewRectInWin)
            let baseFrame = win.screen?.frame ?? NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1512, height: 982)
            let desktopFrame = NSScreen.screens.reduce(baseFrame) { $0.union($1.frame) }
            let dx = Float(m.x - screenRect.midX), dy = Float(screenRect.midY - m.y)
            let spanX = max(320.0, Float(dx < 0 ? (screenRect.midX - desktopFrame.minX) : (desktopFrame.maxX - screenRect.midX)))
            let spanY = max(260.0, Float(dy < 0 ? (desktopFrame.maxY - screenRect.midY) : (screenRect.midY - desktopFrame.minY)))
            let normX = max(-1.0, min(1.0, dx / spanX))
            let normY = max(-1.0, min(1.0, dy / spanY))
            let invTanh: Float = 1.0 / tanh(2.1)
            cursorTilt = SIMD2(
                0.46 * tanh(normX * 2.1) * invTanh + 0.54 * normX,
                0.46 * tanh(normY * 2.1) * invTanh + 0.54 * normY
            )
        }

        let t = Float(now - startTime)
        let mouseIdleSec = now - lastMouseMoveTime
        let isIdleNow = (mouseIdleSec >= 0.75 && !externalHovered)

        // Read live TTS audio lip-sync state on MainActor (draw runs on main thread!)
        let tts = VoiceTTSManager.shared
        if tts.isLoading && !wasTTSLoading && lipSyncEnabled {
            LivePortraitStore.shared.prewarmDittoSpeechIfNeeded()
        }
        wasTTSLoading = tts.isLoading
        let preCenterForSpeech = lipSyncEnabled && tts.isLoading && !tts.isSpeaking && LivePortraitStore.shared.canUseDittoSpeech
        let dittoFrame = (lipSyncEnabled && tts.isSpeaking)
            ? LivePortraitSpeechEngine.shared.currentSpeechFrame(at: tts.currentPlaybackTime, isSpeaking: tts.isSpeaking)
            : nil
        let realSpeaking = lipSyncEnabled && tts.isSpeaking
        let previewTalking = (now < burstUntil && burstMood == 3)
        let speakingNow = realSpeaking || previewTalking
        let liveMouthRaw: Float = realSpeaking
            ? tts.liveMouthLevel
            : (previewTalking ? Float(max(0.0, 0.45 + 0.45 * sin(t * 14.5) * (0.65 + 0.35 * cos(t * 6.3)))) : 0)
        let liveViseme: Int = realSpeaking
            ? tts.liveVisemeKind
            : (previewTalking ? (Int(t * 3.2) % 3) : activeLipViseme)

        // Adaptive ProMotion FPS with 6s hysteresis so MTKView never stutters recreating CVDisplayLink on quick pauses!
        let heartActive = (now - heartStartTime) >= 0 && (now - heartStartTime) < 1.35
        let blinkActive = (now - blinkStartTime) >= -0.02 && (now - blinkStartTime) < blinkDur + 0.06
        let glanceActive = (now - glanceStartTime) >= 0 && (now - glanceStartTime) < glanceDuration + 0.08
        let hairMoving = simd_length(hairVel) > 0.015 || simd_length(gridVel) > 0.12
        let needsHighFPS = !isIdleNow || speakingNow || preCenterForSpeech || autoIdleMood != 0 || now < burstUntil || heartActive || blinkActive || glanceActive || hairMoving || abs(externalDragTiltDeg) > 0.5
        if needsHighFPS {
            lastHighFPSTime = now
        }
        let targetFPS = (needsHighFPS || (now - lastHighFPSTime) < 6.0) ? 120 : 60
        if preferredFramesPerSecond != targetFPS {
            preferredFramesPerSecond = targetFPS
        }

        func minJerk(_ u: Float) -> Float {
            let x = min(1.0, max(0.0, u))
            return x * x * x * (10.0 + x * (-15.0 + 6.0 * x))
        }

        if isIdleNow && !wasMouseIdle {
            glanceFrom = smoothTilt
            glanceTo = SIMD2(Float.random(in: -0.07...0.07), Float.random(in: -0.06...0.06))
            glanceStartTime = now
            glanceDuration = 0.62
            nextGlanceTime = now + Double.random(in: 3.8...6.5)
        } else if isIdleNow && now >= nextGlanceTime {
            glanceFrom = glanceCurrent
            glanceTo = SIMD2(Float.random(in: -0.14...0.14), Float.random(in: -0.09...0.09))
            glanceStartTime = now
            glanceDuration = Double.random(in: 0.75...1.10)
            nextGlanceTime = now + glanceDuration + Double.random(in: 3.2...6.0)
        }
        wasMouseIdle = isIdleNow

        let gu = Float((now - glanceStartTime) / max(0.05, glanceDuration))
        glanceCurrent = simd_mix(glanceFrom, glanceTo, SIMD2<Float>(repeating: minJerk(gu)))

        let targetAtt: Float = isIdleNow ? 0.0 : 1.0
        attention += (targetAtt - attention) * (1.0 - exp(-dt * 8.0))
        let breathCentered: Float = sin(t * 1.44)
        let idleAmt = 1.0 - attention
        let idleSway = SIMD2<Float>(
            (sin(t * 0.28) * 0.045 + cos(t * 0.17 + 1.1) * 0.030) * idleAmt,
            (sin(t * 0.36 + 0.7) * 0.032 - breathCentered * 0.022) * idleAmt
        )
        let goalTilt = preCenterForSpeech ? SIMD2<Float>(0, 0) : (cursorTilt * attention + glanceCurrent * idleAmt + idleSway)
        smoothTilt = simd_mix(smoothTilt, goalTilt, SIMD2<Float>(repeating: 1.0 - exp(-dt * (isIdleNow ? 11.0 : 28.0))))
        glassTilt = simd_mix(glassTilt, cursorTilt, SIMD2<Float>(repeating: 1.0 - exp(-dt * 7.0)))
        smoothHover += ((externalHovered ? 1.0 : 0.0) - smoothHover) * (1.0 - exp(-dt * 10.0))
        clickPulse = max(0, clickPulse - dt * 2.4)

        // Idle Personality Engine (weighted shuffle bag: varied smiles, winks, kisses, air-kiss + heart!)
        if !isIdleNow || !idleEmotionsEnabled || speakingNow {
            autoIdleMood = 0
            nextIdleActionTime = now + Double.random(in: 3.6...6.0)
        } else if now >= burstUntil {
            if autoIdleMood != 0 && now >= autoIdleUntil {
                autoIdleMood = 0
                nextIdleActionTime = now + Double.random(in: 4.5...9.0)
            } else if autoIdleMood == 0 && now >= nextIdleActionTime {
                if idleBag.isEmpty {
                    idleBag = [1, 1, 5, 5, 6, 2, 11, 9, 10, 7, 8].shuffled()
                }
                let pick = idleBag.removeFirst()
                autoIdleMood = pick
                heartTriggeredForBurst = false
                switch pick {
                case 1:
                    autoIdlePeakFrac = Float.random(in: 0.45...0.95)
                    autoIdleUntil = now + Double.random(in: 2.2...3.4)
                case 5, 6, 9, 10:
                    autoIdlePeakFrac = Float.random(in: 0.68...0.95)
                    autoIdleUntil = now + Double.random(in: 2.2...3.2)
                case 2, 11:
                    autoIdlePeakFrac = 1.0; autoIdleUntil = now + 2.2
                case 7:
                    autoIdlePeakFrac = 1.0; autoIdleUntil = now + 2.5
                case 8:
                    autoIdlePeakFrac = 1.0; autoIdleUntil = now + 2.8
                default:
                    autoIdlePeakFrac = 1.0; autoIdleUntil = now + 2.2
                }
            }
        }

        let activeMood: Int = speakingNow ? 3 : (now < burstUntil ? burstMood : autoIdleMood)

        // Subtle human blinking (~0.14s every 3.6..7.2s, velocity-safe!)
        func pickClosestBlinkAnchor() -> Int {
            var best = 0, bestD: Float = 1e9
            for (idx, (ar, ac)) in LivePortraitLayout.blinkAnchors.enumerated() {
                let d = hypot(gridPos.x - Float(ac), gridPos.y - Float(ar))
                if d < bestD { bestD = d; best = idx }
            }
            return best
        }
        let headSpeed = simd_length(gridVel)
        if now >= nextBlinkTime {
            if headSpeed < 4.5 {
                blinkStartTime = now
                blinkDur = Double.random(in: 0.135...0.168)
                activeBlinkAnchor = pickClosestBlinkAnchor()
                if isDoubleBlink { isDoubleBlink = false; nextBlinkTime = now + Double.random(in: 4.0...7.4) }
                else if Double.random(in: 0...1) < 0.12 { isDoubleBlink = true; nextBlinkTime = now + blinkDur + 0.10 }
                else { nextBlinkTime = now + Double.random(in: 3.6...7.2) }
            } else {
                nextBlinkTime = now + 0.18
            }
        }
        let be = now - blinkStartTime
        var blinkT: Float = 0
        if be >= 0 && be < blinkDur {
            let u = Float(be / blinkDur)
            if u < 0.28 { let x = u / 0.28; blinkT = x * x }
            else if u < 0.34 { blinkT = 1.0 }
            else { let inv = 1.0 - (u - 0.34) / 0.66; blinkT = inv * inv * (3.0 - 2.0 * inv) }
        }

        var slices = SIMD4<UInt32>(repeating: LivePortraitLayout.neutralSlice)
        var flowH = SIMD4<UInt32>(repeating: 0)
        var flowV = SIMD4<UInt32>(repeating: UInt32(LivePortraitLayout.vFlowBase))
        var shift00 = SIMD2<Float>(0, 0), shift10 = SIMD2<Float>(0, 0)
        var shift01 = SIMD2<Float>(0, 0), shift11 = SIMD2<Float>(0, 0)
        var rotDelta = SIMD4<Float>(0, 0, 0, 0)
        var cellFrac = SIMD2<Float>(0, 0)
        var is2D: Float = 0
        var eyeBox = pack.poseEyes[LivePortraitLayout.centerRow][LivePortraitLayout.centerCol]
        var allowBlink = true
        var talkGlow: Float = 0

        func sliceForStrip(base: UInt32, idx: Int) -> UInt32 {
            idx == 0 ? LivePortraitLayout.neutralSlice : (base + UInt32(idx - 1))
        }

        func sampleGridAt(_ gp: SIMD2<Float>) {
            let maxC = Float(LivePortraitLayout.gridCols - 1), maxR = Float(LivePortraitLayout.gridRows - 1)
            let cx = min(maxC - 0.001, max(0.0, gp.x))
            let ry = min(maxR - 0.001, max(0.0, gp.y))
            let c0 = Int(cx), r0 = Int(ry)
            let fx = cx - Float(c0), fy = ry - Float(r0)
            let cols = LivePortraitLayout.gridCols
            slices = SIMD4<UInt32>(UInt32(r0 * cols + c0), UInt32(r0 * cols + c0 + 1),
                                   UInt32((r0 + 1) * cols + c0), UInt32((r0 + 1) * cols + c0 + 1))
            let hRow0 = r0 * (cols - 1) + c0
            let hRow1 = (r0 + 1) * (cols - 1) + c0
            let vCol0 = r0 * cols + c0
            let vCol1 = r0 * cols + c0 + 1
            let vBase = LivePortraitLayout.vFlowBase
            flowH = SIMD4<UInt32>(UInt32(hRow0 * 2), UInt32(hRow0 * 2 + 1),
                                  UInt32(hRow1 * 2), UInt32(hRow1 * 2 + 1))
            flowV = SIMD4<UInt32>(UInt32(vBase + vCol0 * 2), UInt32(vBase + vCol0 * 2 + 1),
                                  UInt32(vBase + vCol1 * 2), UInt32(vBase + vCol1 * 2 + 1))
            cellFrac = SIMD2(fx, fy)
            is2D = 1.0
            let e00 = pack.poseEyes[r0][c0], e10 = pack.poseEyes[r0][c0 + 1]
            let e01 = pack.poseEyes[r0 + 1][c0], e11 = pack.poseEyes[r0 + 1][c0 + 1]
            func bilerp(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, _ d: SIMD2<Float>) -> SIMD2<Float> {
                (a*(1-fx) + b*fx)*(1-fy) + (c*(1-fx) + d*fx)*fy
            }
            eyeBox = LivePortraitEyePoseBox(
                leftCenter: bilerp(e00.leftCenter, e10.leftCenter, e01.leftCenter, e11.leftCenter),
                leftRadius: bilerp(e00.leftRadius, e10.leftRadius, e01.leftRadius, e11.leftRadius),
                rightCenter: bilerp(e00.rightCenter, e10.rightCenter, e01.rightCenter, e11.rightCenter),
                rightRadius: bilerp(e00.rightRadius, e10.rightRadius, e01.rightRadius, e11.rightRadius),
                eyeTilt: ((e00.eyeTilt*(1-fx) + e10.eyeTilt*fx)*(1-fy) + (e01.eyeTilt*(1-fx) + e11.eyeTilt*fx)*fy)
            )
            let m00 = (e00.leftCenter + e00.rightCenter) * 0.5
            let m10 = (e10.leftCenter + e10.rightCenter) * 0.5
            let m01 = (e01.leftCenter + e01.rightCenter) * 0.5
            let m11 = (e11.leftCenter + e11.rightCenter) * 0.5
            let mCur = bilerp(m00, m10, m01, m11)
            func clampShift(_ v: SIMD2<Float>) -> SIMD2<Float> {
                SIMD2(min(0.045, max(-0.045, v.x)), min(0.045, max(-0.045, v.y)))
            }
            shift00 = clampShift(m00 - mCur); shift10 = clampShift(m10 - mCur)
            shift01 = clampShift(m01 - mCur); shift11 = clampShift(m11 - mCur)
        }

        // State machine (2D tracking / one-way reactions / real audio Lip-Sync!)
        switch playback {
        case .yawTracking:
            if activeMood != 0 {
                playback = .centeringFor(targetMood: activeMood)
            } else {
                let targetCol = min(Float(LivePortraitLayout.gridCols - 1), max(0.0, (goalTilt.x + 1.0) * Float(LivePortraitLayout.centerCol)))
                let targetRow = min(Float(LivePortraitLayout.gridRows - 1), max(0.0, (goalTilt.y + 1.0) * Float(LivePortraitLayout.centerRow)))
                let targetPos = SIMD2<Float>(targetCol, targetRow)
                let omega: Float = preCenterForSpeech ? 24.0 : (isIdleNow ? 9.5 : 18.0)
                let accel = (targetPos - gridPos) * (omega * omega) - gridVel * (2.0 * omega)
                gridVel += accel * dt
                gridPos += gridVel * dt
                gridPos.x = min(Float(LivePortraitLayout.gridCols - 1), max(0.0, gridPos.x))
                gridPos.y = min(Float(LivePortraitLayout.gridRows - 1), max(0.0, gridPos.y))
            }
            sampleGridAt(gridPos)

        case .centeringFor(let targetMood):
            if activeMood == 0 {
                playback = .yawTracking
            } else {
                let center = SIMD2<Float>(Float(LivePortraitLayout.centerCol), Float(LivePortraitLayout.centerRow))
                let diff = center - gridPos
                let dist = simd_length(diff)
                let omega: Float = targetMood == 3 ? 34.0 : 17.0
                let accel = diff * (omega * omega) - gridVel * (2.0 * omega)
                gridVel += accel * dt
                gridPos += gridVel * dt
                let snapDist: Float = targetMood == 3 ? 0.22 : 0.09
                if dist <= snapDist {
                    gridPos = center; gridVel = .zero
                    if targetMood == 3 {
                        smoothLipOpen = 0; activeLipViseme = liveViseme
                        playback = .lipSync(openAmt: 0, viseme: liveViseme)
                    } else {
                        playback = .reaction(mood: targetMood, progress: 0)
                    }
                }
            }
            sampleGridAt(gridPos)

        case .reaction(let rMood, var p):
            let spec = reactionSpec(for: rMood)
            allowBlink = false
            if spec.isOneWay {
                let spd = (speakingNow || (!isIdleNow && activeMood != rMood)) ? (spec.enterSpeed * (speakingNow ? 3.2 : 1.65)) : spec.enterSpeed
                p += dt * spd
                if rMood == 8 && p >= spec.maxIdx * 0.40 && !heartTriggeredForBurst {
                    heartTriggeredForBurst = true
                    heartStartTime = now
                    heartDriftSign = Bool.random() ? 1.0 : -1.0
                }
                if p >= spec.maxIdx + 1.0 {
                    autoIdleMood = 0; burstMood = 0; burstUntil = 0
                    nextIdleActionTime = now + Double.random(in: 4.5...9.0)
                    playback = .yawTracking
                    slices = SIMD4<UInt32>(repeating: LivePortraitLayout.neutralSlice); cellFrac = .zero; is2D = 0
                } else {
                    playback = .reaction(mood: rMood, progress: p)
                    let i0 = Int(p), f = p - Float(i0)
                    let s0 = i0 == 0 ? LivePortraitLayout.neutralSlice : (i0 <= Int(spec.maxIdx) ? (spec.base + UInt32(i0 - 1)) : LivePortraitLayout.neutralSlice)
                    let s1 = (i0 + 1) <= Int(spec.maxIdx) ? (spec.base + UInt32(i0)) : LivePortraitLayout.neutralSlice
                    cellFrac = SIMD2(f, 0); is2D = 0
                    slices = SIMD4<UInt32>(s0, s1, s0, s1)
                }
            } else {
                let targetPeak = spec.maxIdx * autoIdlePeakFrac
                if activeMood == rMood { p = min(targetPeak, p + dt * spec.enterSpeed) }
                else { p = max(0.0, p - dt * spec.exitSpeed * (speakingNow ? 3.5 : (!isIdleNow ? 1.85 : 1.0))) }
                playback = (p <= 0.01 && activeMood != rMood) ? .yawTracking : .reaction(mood: rMood, progress: p)
                let aliveP = (p > targetPeak - 1.2 && activeMood == rMood)
                    ? min(spec.maxIdx, max(targetPeak - 1.4, (targetPeak - 0.5) + breathCentered * 0.45))
                    : p
                let i0 = min(max(0, Int(spec.maxIdx) - 1), max(0, Int(aliveP)))
                cellFrac = SIMD2(min(1.0, max(0.0, aliveP - Float(i0))), 0); is2D = 0
                let s0 = sliceForStrip(base: spec.base, idx: i0), s1 = sliceForStrip(base: spec.base, idx: i0 + 1)
                slices = SIMD4<UInt32>(s0, s1, s0, s1)
            }

        case .lipSync(_, var curVis):
            // Audio-driven 120Hz lip-sync: Ditto CoreML live speech frames take priority over legacy 3-viseme strip!
            if let df = dittoFrame {
                playback = .lipSync(openAmt: 0.5, viseme: 0)
                slices = SIMD4<UInt32>(repeating: LivePortraitLayout.neutralSlice)
                cellFrac = .zero
                is2D = 0
                talkGlow = df.talkGlow
            } else {
                let targetOpen: Float = speakingNow ? liveMouthRaw : 0.0
                let rate: Float = targetOpen > smoothLipOpen ? 38.0 : 26.0
                smoothLipOpen += (targetOpen - smoothLipOpen) * (1.0 - exp(-dt * rate))
                if smoothLipOpen < 0.38 { curVis = liveViseme }
                activeLipViseme = curVis
                if !speakingNow && smoothLipOpen < 0.015 {
                    playback = .yawTracking
                    slices = SIMD4<UInt32>(repeating: LivePortraitLayout.neutralSlice); cellFrac = .zero; is2D = 0
                } else {
                    playback = .lipSync(openAmt: smoothLipOpen, viseme: curVis)
                    let (base, steps): (UInt32, Int) = {
                        switch curVis {
                        case 1: return (LivePortraitLayout.lipRoundBase, 8)
                        case 2: return (LivePortraitLayout.lipWideBase, 8)
                        default: return (LivePortraitLayout.lipOpenBase, 10)
                        }
                    }()
                    let scaled = min(Float(steps) - 0.001, max(0.0, smoothLipOpen * Float(steps)))
                    let i0 = Int(scaled)
                    cellFrac = SIMD2(scaled - Float(i0), 0); is2D = 0
                    let s0 = sliceForStrip(base: base, idx: i0), s1 = sliceForStrip(base: base, idx: i0 + 1)
                    slices = SIMD4<UInt32>(s0, s1, s0, s1)
                    talkGlow = min(1.0, 0.35 + smoothLipOpen * 0.75)
                }
            }
        }

        // Velocity-safe blink alignment
        let bestAnchor = is2D > 0.5 ? activeBlinkAnchor : 0
        let (br, bc) = LivePortraitLayout.blinkAnchors[bestAnchor]
        if is2D > 0.5 && blinkT > 0.005 {
            let anchorDist = hypot(gridPos.x - Float(bc), gridPos.y - Float(br))
            let distFade = anchorDist > 1.0 ? max(0.0, 1.0 - (anchorDist - 1.0) / 1.1) : 1.0
            let velFade = headSpeed > 3.25 ? max(0.0, 1.0 - (headSpeed - 3.25) / 5.0) : 1.0
            blinkT *= min(distFade, velFade)
        }
        let refEye = pack.poseEyes[br][bc]
        let blinkShiftL = SIMD2(min(0.12, max(-0.12, refEye.leftCenter.x - eyeBox.leftCenter.x)),
                                min(0.12, max(-0.12, refEye.leftCenter.y - eyeBox.leftCenter.y)))
        let blinkShiftR = SIMD2(min(0.12, max(-0.12, refEye.rightCenter.x - eyeBox.rightCenter.x)),
                                min(0.12, max(-0.12, refEye.rightCenter.y - eyeBox.rightCenter.y)))
        rotDelta.x = max(-0.14, min(0.14, refEye.eyeTilt - eyeBox.eyeTilt))

        // Secondary 120Hz hair-strand pendulum physics
        let headAccel = (gridVel - prevGridVel) / max(0.004, dt)
        prevGridVel = gridVel
        if hairPhysicsEnabled {
            let normGridX = (gridPos.x - Float(LivePortraitLayout.centerCol)) / Float(LivePortraitLayout.centerCol)
            let gravFollow = SIMD2<Float>(-normGridX * 0.015, 0.0)
            let ambientAir = SIMD2<Float>(sin(t * 0.78) * 0.0045 + cos(t * 0.43 + 0.9) * 0.0030, sin(t * 0.56) * 0.0009)
            let extRollRad = externalDragTiltDeg * .pi / 180.0
            let hairDrive = SIMD2<Float>(
                -gridVel.x * 0.0030 - max(-150, min(150, headAccel.x)) * 0.00030 - extRollRad * 0.24,
                -gridVel.y * 0.00064 - max(-150, min(150, headAccel.y)) * 0.000050
            )
            let hairTarget = gravFollow + ambientAir + hairDrive
            let omegaH: Float = 8.2, zetaH: Float = 0.52
            let hairAccel = (hairTarget - hairPos) * (omegaH * omegaH) - hairVel * (2.0 * zetaH * omegaH)
            hairVel += hairAccel * dt
            hairPos += hairVel * dt
            hairPos.x = max(-0.046, min(0.046, hairPos.x))
            hairPos.y = max(-0.009, min(0.009, hairPos.y))
        } else {
            hairPos = .zero; hairVel = .zero
        }

        guard let drawable = currentDrawable,
              let rpd = currentRenderPassDescriptor,
              let cmd = commandQueue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

        let midX = 4.0 * cellFrac.x * (1.0 - cellFrac.x)
        let midY = is2D > 0.5 ? (4.0 * cellFrac.y * (1.0 - cellFrac.y)) : 0.0
        let mid2D = is2D > 0.5 ? (0.52 * max(midX, midY) + 0.48 * (midX * midY)) : (midX * 0.45)
        let dynSharpen = min(0.90, 0.16 + mid2D * 0.72)

        let heartElapsed = now - heartStartTime
        let heartProg: Float = (heartElapsed >= 0 && heartElapsed < 1.30) ? Float(heartElapsed / 1.30) : 0.0

        let distCenter = hypot(gridPos.x - Float(LivePortraitLayout.centerCol), gridPos.y - Float(LivePortraitLayout.centerRow))
        let cRaw = max(0.0, min(1.0, 1.0 - max(0.0, distCenter - 0.18) / 0.55))
        let centerGate = cRaw * cRaw * (3.0 - 2.0 * cRaw)
        let speechParams = dittoFrame.map { SIMD2<Float>($0.mixAlpha * centerGate, $0.blend) } ?? .zero
        if let df = dittoFrame, centerGate > 0.25 {
            talkGlow = max(talkGlow, df.talkGlow * centerGate)
        }

        var u = LPRenderUniformsSwift(
            tilt: glassTilt, cellFrac: cellFrac, slices: slices,
            shift00: shift00, shift10: shift10, shift01: shift01, shift11: shift11,
            blinkShiftL: blinkShiftL, blinkShiftR: blinkShiftR,
            blinkSlice: LivePortraitLayout.blinkBase + UInt32(bestAnchor),
            blinkT: allowBlink ? blinkT : 0,
            breath: breathCentered, mode: Float(frameStyle.rawValue), hover: smoothHover,
            talk: talkGlow, clickPulse: clickPulse, eyeTilt: eyeBox.eyeTilt, is2D: is2D,
            sharpen: dynSharpen,
            leftEyeCenter: eyeBox.leftCenter, leftEyeRadius: eyeBox.leftRadius,
            rightEyeCenter: eyeBox.rightCenter, rightEyeRadius: eyeBox.rightRadius,
            time: t, hoverScale: 1.0,
            eyeLead: .zero, motionTilt: .zero,
            speechParams: speechParams,
            rimColor: pack.rimColor, rotDelta: rotDelta,
            hairSway: (hairPhysicsEnabled && speechParams.x < 0.5) ? SIMD4(hairPos.x, hairPos.y, max(-1.5, min(1.5, hairVel.x * 3.0)), t) : .zero,
            kissHeart: SIMD4(heartProg, heartDriftSign, 1.0, 0.0),
            flowH: flowH, flowV: flowV
        )

        enc.setRenderPipelineState(pipeline)
        enc.setFragmentTexture(pack.frames, index: 0)
        enc.setFragmentTexture(pack.hairMask, index: 1)
        enc.setFragmentTexture(pack.fgMasks, index: 2)
        enc.setFragmentTexture(pack.flows, index: 3)
        enc.setFragmentTexture(dittoFrame?.texA ?? pack.hairMask, index: 4)
        enc.setFragmentTexture(dittoFrame?.texB ?? pack.hairMask, index: 5)
        enc.setFragmentTexture(dittoFrame?.flowAB ?? zeroFlowTex, index: 6)
        enc.setFragmentBytes(&u, length: MemoryLayout<LPRenderUniformsSwift>.stride, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

// MARK: - SwiftUI Bridge for Dots Companion OverlayView

struct LivePortraitOverlayHost: NSViewRepresentable {
    let pack: LivePortraitPack
    let frameStyle: LivePortraitFrameStyle
    let idleEmotionsEnabled: Bool
    let hairPhysicsEnabled: Bool
    let lipSyncEnabled: Bool
    let dragTiltDeg: Double
    let hovered: Bool
    let reactionRequest: (id: UUID, reaction: LivePortraitReaction)?
    let companionEventToken: String

    final class Coordinator {
        var lastReactionId: UUID?
        var lastEventToken: String = ""
        var lastPackId: String = ""
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        if let v = LivePortraitMTKView(frame: .zero, pack: pack) {
            context.coordinator.lastPackId = pack.id
            applyState(to: v, coordinator: context.coordinator)
            return v
        }
        return NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let v = nsView as? LivePortraitMTKView else { return }
        if v.pack.frames !== pack.frames || context.coordinator.lastPackId != pack.id {
            v.pack = pack
            context.coordinator.lastPackId = pack.id
        }
        applyState(to: v, coordinator: context.coordinator)
    }

    private func applyState(to v: LivePortraitMTKView, coordinator: Coordinator) {
        v.frameStyle = frameStyle
        v.idleEmotionsEnabled = idleEmotionsEnabled
        v.hairPhysicsEnabled = hairPhysicsEnabled
        v.lipSyncEnabled = lipSyncEnabled
        v.externalDragTiltDeg = Float(dragTiltDeg)
        v.externalHovered = hovered

        if let req = reactionRequest, req.id != coordinator.lastReactionId {
            coordinator.lastReactionId = req.id
            v.trigger(req.reaction)
        }
        if !companionEventToken.isEmpty && companionEventToken != coordinator.lastEventToken {
            coordinator.lastEventToken = companionEventToken
            if companionEventToken.hasPrefix("heart") { v.trigger(.airKiss) }
            else if companionEventToken.hasPrefix("wink") { v.trigger(.wink) }
            else if companionEventToken.hasPrefix("pet") { v.trigger(.smile) }
            else if companionEventToken.hasPrefix("smile") { v.trigger(.coySmile) }
            else if companionEventToken.hasPrefix("doze") { v.trigger(.dreamy) }
            else if companionEventToken.hasPrefix("surp") { v.trigger(.surprised) }
            else if companionEventToken.hasPrefix("kiss") { v.trigger(.kiss) }
        }
    }
}
