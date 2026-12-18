import AppKit
import SwiftUI
import Metal
import MetalKit
import simd

private let livePortraitRenderMetalSource = """
#include <metal_stdlib>
using namespace metal;

// Specialize the same shader for frames without speech or reaction strips.
constant bool lpTracking [[function_constant(0)]];
constant bool lpFourPoses [[function_constant(1)]];
constant bool lpReaction [[function_constant(4)]];
constant bool lpSinglePose [[function_constant(3)]];
constant bool lpPlainTurn [[function_constant(2)]];

struct LPRenderUniforms {
    float2 tilt, cellFrac;
    uint4 slices;
    float2 textureBlend;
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
    float4 turn; // Head roll correction, glare suppression, shoulder yaw and pitch.
    float lowerDiagonal, cheekLift;
    float lipPress, upperLift;
    float2 contourScale;
    float2 speechParams; // x = Ditto live speech mixAlpha, y = frame blend (texA -> texB)
    uint4 lipSlices;
    float4 lipBlend;
    float4 contacts; // xyz = contact weights, w = first consonant slice
    float4 extraContacts;
    float4 lipLine, teeth, dental, openings;
    uint2 dentalSlices;
    uint hasMouthDetail, hasArches;
    float4 speechPose;
    float4 speechExpression, gesture, neutralMouth;
    float4 rimColor;
    float4 blinkTransform;
    float2 hairSway;
    float4 kissHeart, reactionFrames;
    uint4 flowH;
    uint4 flowV;
    uint2 speechFlow;
    float2 speechTravel, lipSupport;
    float4 lipTravel, lipRegistration, extraRegistration;
    float4x4 vowelCorners;
    float3x4 contactCorners, extraCorners;
    float4x4 colorGrade;
    float4 adjustments;
    float4 adjustmentsExtra;
    float4 rxMouthLine;
};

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

inline float2 lpCorner(float4 uv, float2 weight) {
    return uv.xy * weight.x + uv.zw * weight.y;
}

\(LivePortraitArches.metal)
\(LivePortraitTeeth.metal)

// Register neighbouring vowel poses at the moving lower lip before mixing.
// The teeth and upper lip remain in the head's coordinate system.
// Flow follows the actual pose even when one texture supplies all the colour.
inline float2 lpWarp(texture2d_array<float> flows, sampler samp, float2 uv, uint index, float travel) {
    if (!lpFourPoses && travel <= 0.002f) return uv;
    float2 estimate = uv - lpFlowUV(flows, samp, uv, index) * travel;
    return uv - lpFlowUV(flows, samp, estimate, index) * travel;
}

inline float4 lpPoseRow(texture2d_array<float> frames, texture2d_array<float> flows, sampler samp,
                        float2 uv, uint2 slices, uint2 flow, float x, float weight, float amount) {
    float4 left = 0;
    if (lpFourPoses || weight < 0.998f)
        left = lpSampleCrisp(frames, samp, lpWarp(flows, samp, uv, flow.x, x), slices.x, amount);
    if (!lpFourPoses && weight <= 0.002f) return left;
    float4 right = lpSampleCrisp(frames, samp, lpWarp(flows, samp, uv, flow.y, 1 - x), slices.y, amount);
    return !lpFourPoses && weight >= 0.998f ? right : mix(left, right, weight);
}

inline float2 lpWarpRow(texture2d_array<float> flows, sampler samp, float2 uv, uint2 flow, float x, float travel) {
    if (!lpFourPoses && travel <= 0.002f) return uv;
    if (!lpFourPoses && x == 0.0f) return lpWarp(flows, samp, uv, flow.x, travel);
    if (!lpFourPoses && x == 1.0f) return lpWarp(flows, samp, uv, flow.y, travel);
    float2 estimate = uv - mix(lpFlowUV(flows, samp, uv, flow.x), lpFlowUV(flows, samp, uv, flow.y), x) * travel;
    return uv - mix(lpFlowUV(flows, samp, estimate, flow.x), lpFlowUV(flows, samp, estimate, flow.y), x) * travel;
}

inline float lpFaceSharpen(float2 uv, constant LPRenderUniforms &u) {
    float2 eyeMid = (u.leftEyeCenter + u.rightEyeCenter) * 0.5f;
    float eyeSpan = max(0.08f, length(u.rightEyeCenter - u.leftEyeCenter));
    float2 fLocal = lpRot2d(uv - eyeMid, -u.eyeTilt) / eyeSpan;
    float faceDist = length((fLocal - float2(0.0f, 0.36f)) / float2(1.02f, 1.38f));
    float faceMask = 1.0f - smoothstep(0.82f, 1.30f, faceDist);
    return u.sharpen * mix(0.22f, 1.0f, faceMask);
}

inline float4 lpSampleCAS(
    texture2d_array<float> frames, texture2d_array<float> flows, sampler samp, float2 uv,
    uint4 sl, uint4 fH, uint4 fV, float2 f, float is2D, constant LPRenderUniforms &u, float2 opening, float2 travel
) {
    float amount = lpFaceSharpen(uv, u);
    if (lpSinglePose) {
        uint corner = (f.x > 0.5f ? 1u : 0u) + (f.y > 0.5f ? 2u : 0u);
        return lpSampleCrisp(frames, samp, uv, sl[corner], amount);
    }
    if (!lpTracking && is2D < 0.5f) {
        if (f.x <= 0.002f) return lpMouthSample(frames, samp, uv, sl.x, opening.x, u);
        if (f.x >= 0.998f) return lpMouthSample(frames, samp, uv, sl.y, opening.y, u);
        return mix(lpMouthSample(frames, samp, uv - travel * f.x, sl.x, opening.x, u),
                   lpMouthSample(frames, samp, uv + travel * (1.0f - f.x), sl.y, opening.y, u), f.x);
    }

    float2 w = u.textureBlend;
    float4 top = 0;
    if (lpFourPoses || w.y < 0.998f) {
        float2 p = lpWarpRow(flows, samp, uv, fV.xz, f.x, f.y);
        top = lpPoseRow(frames, flows, samp, p, sl.xy, fH.xy, f.x, w.x, amount);
    }
    if (!lpFourPoses && w.y <= 0.002f) return top;
    float2 p = lpWarpRow(flows, samp, uv, fV.yw, f.x, 1 - f.y);
    float4 bottom = lpPoseRow(frames, flows, samp, p, sl.zw, fH.zw, f.x, w.x, amount);
    return !lpFourPoses && w.y >= 0.998f ? bottom : mix(top, bottom, w.y);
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

// Nine cross-sections from LivePortraitArticulation, in mouth widths.
constant float lpLipStep = 0.09f;

inline float2 lpLipEdges(constant float2 *edges, float x) {
    float index = clamp(x / lpLipStep + 4.0f, 0.0f, 8.0f);
    uint i = min(uint(index), 7u);
    return mix(edges[i], edges[i + 1], index - float(i));
}

// Translate each lip outside the opening. Use a single linear map inside:
// a second inset at the edge squeezes teeth into a bright one-pixel stripe.
inline float lpLipOffset(float y, float2 target, float2 source) {
    float gap = max(0.00001f, target.y - target.x);
    float v = clamp((y - target.x) / gap, 0.0f, 1.0f);
    return mix(source.x - target.x, source.y - target.y, v);
}

inline float3 lpSampleLip(texture2d<float> tex, sampler samp, float2 uv,
                          constant float2 *edges, float4 line, float2 down,
                          float x, float crease, float shade) {
    float3 color = lpSampleCrisp2D(tex, samp, uv, 0.16f).rgb;
    // Do not spread the central teeth into an already closed corner.
    crease *= 1.0f - smoothstep(0.001f, 0.007f, edges[4].y - edges[4].x);
    if (crease < 0.001f) return color;
    // Sample the measured crease at three points along the mouth and
    // interpolate the shadow without magnifying individual texels.
    float span = 3.0f * lpLipStep;
    float3 left = tex.sample(samp, line.xy - span * line.zw + down * edges[1].x).rgb;
    float3 mid = tex.sample(samp, line.xy + down * edges[4].x).rgb;
    float3 right = tex.sample(samp, line.xy + span * line.zw + down * edges[7].x).rgb;
    float t = clamp(0.5f + x / (2.0f * span), 0.0f, 1.0f);
    float3 shadow = mix(mix(left, mid, t), mix(mid, right, t), t);
    return mix(color, shadow * shade, crease);
}

inline float4 lpFrame(float3 col, float2 p, float frameMask, float borderRing,
                      float outerShadow, constant LPRenderUniforms &u) {
    float3 accent = mix(u.rimColor.rgb, float3(0.36f, 0.95f, 0.78f), clamp(u.talk * 0.80f, 0.0f, 1.0f));
    float ringAlpha = borderRing * (0.66f + u.hover * 0.22f + u.talk * 0.26f + u.clickPulse * 0.28f);
    float ang = atan2(p.y, p.x);
    float sheen = 0.68f + 0.32f * cos(ang + 2.1f - u.tilt.x * 1.5f);
    float3 ringCol = mix(float3(0.94f, 0.90f, 0.86f), accent, 0.55f + 0.30f * u.talk) * sheen * 1.12f;
    float3 comp = mix(col * frameMask, ringCol, clamp(ringAlpha, 0.0f, 1.0f));
    float compA = max(frameMask, ringAlpha * 0.95f);
    float baseA = compA + outerShadow * (1.0f - compA);
    return float4(comp / max(baseA, 1e-4f), baseA);
}

// One full-screen triangle covers the drawable, including transparent pixels.
vertex float4 lpScreen(uint id [[vertex_id]]) {
    return float4(id == 1 ? 3.0f : -1.0f, id == 2 ? 3.0f : -1.0f, 0.0f, 1.0f);
}

fragment float4 lpFace(
    float4 position [[position]],
    constant uint2 &targetSize [[buffer(4)]],
    texture2d_array<float> frames [[texture(0)]],
    texture2d<float> hairMask [[texture(1)]],
    texture2d_array<float> fgMasks [[texture(2)]],
    texture2d_array<float> flows [[texture(3)]],
    texture2d<float> speechTexA [[texture(4)]],
    texture2d<float> speechTexB [[texture(5)]],
    texture2d<float> speechFlow [[texture(6)]],
    texture2d<float> mouthDetail [[texture(7)]],
    texture2d_array<float> arches [[texture(8)]],
    constant float2 *neutralEdges [[buffer(3)]],
    constant float2 *edgesA [[buffer(1)]],
    constant float2 *edgesB [[buffer(2)]],
    constant LPRenderUniforms &u [[buffer(0)]]
) {
    constexpr sampler samp(mag_filter::linear, min_filter::linear, address::clamp_to_edge);

    // A single pass writes every pixel, including the transparent border.
    float2 uvCenter = position.xy / float2(targetSize);
    float2 pRaw = (uvCenter * 2.0f - 1.0f) / max(0.85f, u.hoverScale);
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
        uv = (uv - float2(0.5f, 0.50f)) * 1.06f + float2(0.5f, 0.465f);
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
        uv = (uv - float2(0.5f, 0.50f)) * 1.04f + float2(0.5f, 0.47f);
        float2 lp = float2(-0.30f, -0.44f) + u.tilt * 0.23f;
        glassSpec = exp(-dot(p - lp, p - lp) * 4.2f) * 0.07f * frameMask;
    } else {
        float levY = sin(u.time * 1.45f) * 0.007f + u.breath * 0.003f;
        uv = (p * 0.5f + 0.5f);
        uv = (uv - float2(0.5f, 0.50f)) * 1.05f + float2(0.5f, 0.50f + levY);
    }

    // Outside the frame only the shadow remains once the rim drops below
    // one BGRA8 step. A kiss can extend beyond the frame and needs compositing.
    bool kiss = u.kissHeart.x > 0.002f && u.kissHeart.x < 0.998f;
    if (frameMask == 0.0f && borderRing < 0.0001f && !kiss) {
        return float4(0.0f, 0.0f, 0.0f, outerShadow);
    }

    // Outside the portrait, the rim multiplies the face by exactly zero.
    // Draw its full highlight and shadow without fetching any pose textures.
    if (frameMask == 0.0f && !kiss) {
        float4 rim = lpFrame(float3(0), p, frameMask, borderRing, outerShadow, u);
        return float4(rim.rgb * rim.a, rim.a);
    }

    float torsoW = smoothstep(0.73f, 0.96f, uv.y);
    uv.y += u.breath * 0.0028f * torsoW;
    float2 baseUV = clamp(uv, 0.002f, 0.998f);
    float2 eyeMid = (u.leftEyeCenter + u.rightEyeCenter) * 0.5f;
    float eyeSpan = max(0.08f, length(u.rightEyeCenter - u.leftEyeCenter));

    if (lpTracking && abs(u.turn.x) > 0.00001f) {
        float2 d = baseUV - eyeMid;
        float head = 1.0f - smoothstep(1.28f, 2.55f, length(d) / eyeSpan);
        baseUV = clamp(eyeMid + lpRot2d(d, -u.turn.x * head), 0.002f, 0.998f);
    }
    if (lpTracking && any(abs(u.turn.zw) > 0.0001f)) {
        // Invert the perspective of a shoulder plane turning around the
        // base of the neck. The jaw stays in the original head coordinates.
        float2 pivot = float2(0.50f, 0.82f);
        float2 body = (baseUV - pivot) / eyeSpan;
        float neck = smoothstep(1.30f, 2.36f, (baseUV.y - eyeMid.y) / eyeSpan);
        float weight = neck * (1.0f - smoothstep(1.64f, 2.70f, abs(body.x)));
        float yaw = u.turn.z * 0.13f;
        float2 local = body - u.turn.zw * float2(0.097f, 0.040f);
        float c = cos(yaw);
        float2 plane = local * float2(1.0f, c) / (c - local.x * sin(yaw) / 11.0f);
        baseUV = clamp(baseUV + (plane - body) * (weight * eyeSpan), 0.002f, 0.998f);
    }
    if (!lpPlainTurn) {
        float2 neck = eyeMid + float2(0.0f, 1.42f * eyeSpan);
        float2 local = (baseUV - eyeMid) / eyeSpan;
        float head = (1.0f - smoothstep(0.86f, 1.90f, local.y))
                   * (1.0f - smoothstep(1.12f, 2.36f, abs(local.x)));
        float2 depthUV = (local - float2(0.0f, 0.32f)) * float2(1.16f, 0.90f);
        float depth = 0.55f + 0.45f * exp(-dot(depthUV, depthUV));
        float2 rotated = neck + lpRot2d(baseUV - neck, -u.speechPose.z * head);
        float2 movement = u.speechPose.xy * eyeSpan * (head * depth);
        if (any(u.speechTravel > 0.0f)) {
            // The centre-to-neighbour fields encode this portrait's own parallax.
            // Move the entire speaking pose, including eyelids and jaw, together.
            float2 turn = lpFlowUV(flows, samp, rotated, u.speechFlow.x);
            float2 nod = lpFlowUV(flows, samp, rotated, u.speechFlow.y);
            movement = mix(movement, turn * u.speechTravel.x + nod * u.speechTravel.y, 0.84f);
        }
        baseUV = clamp(rotated - movement, 0.002f, 0.998f);
    }
    float2 face = lpRot2d(baseUV - eyeMid, -u.eyeTilt) / eyeSpan;
    float2 sampleUV = baseUV;
    // Use the eye line as the local axis. Restore the compressed far cheek
    // below the lid and shorten the chin below the lip, in the same sample.
    if (u.lowerDiagonal != 0.0f && face.y > 0.14f) {
        float side = sign(u.lowerDiagonal);
        float2 cheek = (float2(side * face.x, face.y) - float2(0.69f, 0.49f)) / float2(0.46f, 0.35f);
        float2 chin = (face - float2(0.09f * side, 1.31f)) / float2(0.72f, 0.40f);
        float fullness = max(0.0f, 1.0f - dot(cheek, cheek));
        float lift = max(0.0f, 1.0f - dot(chin, chin));
        float2 offset = float2((side > 0 ? -0.042f : 0.018f) * fullness * fullness,
                               (side > 0 ? 0.018f : 0.036f) * lift * lift);
        sampleUV += lpRot2d(offset * u.contourScale, u.eyeTilt) * (eyeSpan * abs(u.lowerDiagonal));
    }
    // Looking up reveals extra chin below the lower lip; apply a wide, flat
    // vertical lift locked to head pitch (no shoulder lag, no center dent).
    if (u.upperLift > 0.001f && face.y > 1.30f) {
        float wx = 1.0f - smoothstep(0.65f, 1.65f, abs(face.x));
        float wy = smoothstep(1.30f, 1.82f, face.y) * (1.0f - smoothstep(1.95f, 2.75f, face.y));
        sampleUV += lpRot2d(float2(0.0f, 0.052f * wx * wy), u.eyeTilt) * (eyeSpan * u.upperLift);
    }
    // Orient the gaze in screen space. Keep the lid margins fixed and
    // suppress the shift while the blink texture covers the iris.
    if (any(abs(u.eyeLead) > 0.0001f) && abs(face.y) < 0.32f && abs(face.x) < 0.90f) {
        float2 delta = baseUV - (face.x < 0.0f ? u.leftEyeCenter : u.rightEyeCenter);
        float2 radius = face.x < 0.0f ? u.leftEyeRadius : u.rightEyeRadius;
        float r = length(lpRot2d(delta, -u.eyeTilt) / max(radius, float2(0.01f)));
        float eye = 1.0f - smoothstep(mix(0.18f, 0.37f, u.is2D), 0.95f, r);
        sampleUV -= eyeSpan * u.eyeLead * eye * (1.0f - u.blinkT);
        // Only the deepest down-right turn crowds the near iris against
        // the inner corner. Ease it out and give the upper lid a little room.
        if (u.lowerDiagonal > 0.75f && face.x < 0.0f) {
            float amount = smoothstep(0.75f, 1.0f, u.lowerDiagonal) * (1.0f - u.blinkT);
            float2 local = lpRot2d(delta, -u.eyeTilt) / max(radius, float2(0.01f));
            float iris = 1.0f - smoothstep(0.41f, 1.0f, length((local - float2(0.24f, 0.0f)) * float2(1.32f, 1.0f)));
            float lid = 1.0f - smoothstep(0.0f, 1.0f, length((local + float2(0.0f, 0.43f)) * float2(1.06f, 1.65f)));
            sampleUV += lpRot2d(radius * float2(0.090f * iris, 0.095f * lid), u.eyeTilt) * amount;
        }
    }
    if (!lpPlainTurn && any(abs(u.speechExpression.xy) > 0.001f)) {
        float2 cheek = (abs(face) - float2(0.40f, 0.73f)) / float2(0.33f, 0.40f);
        float lift = exp(-dot(cheek, cheek)) * smoothstep(0.0f, 0.30f, face.y);
        float2 brow = (float2(abs(face.x), face.y) - float2(0.48f, -0.32f)) / float2(0.46f, 0.19f);
        float raise = exp(-dot(brow, brow));
        // Keep the cheek on the quiet side relaxed. A pout recruits the
        // chin and inner brows without dragging both cheeks down.
        float smileSide = smoothstep(-0.18f, 0.34f, face.x) * u.cheekLift;
        float tension = u.speechExpression.x + 0.82f * u.gesture.z + 0.61f * smileSide - 0.29f * u.cheekLift;
        float2 offset = float2(-face.x * lift * 0.038f, lift * 0.035f) * tension;
        // Smile with the lower lids and the cheeks. Keep the eye corners
        // still, and release the lids for an upward inflection.
        float2 lid = (abs(face) - float2(0.49f, 0.098f)) / float2(0.19f, 0.105f);
        float lidMask = exp(-dot(lid, lid)) * (1.0f - u.blinkT);
        float smile = max(0.0f, u.speechExpression.x);
        float concern = max(0.0f, -u.speechExpression.x);
        // A worried look raises the inner brow without widening the eyes.
        float inner = 1.0f - smoothstep(0.20f, 0.61f, abs(face.x));
        offset.y += raise * concern * (inner * 0.095f - 0.026f);
        offset.x += sign(face.x) * raise * inner * 0.032f * u.gesture.z;
        if (face.y > 0.0f) {
            offset.y += 0.027f * smileSide * lidMask * smoothstep(0.0f, 0.08f, face.y);
        }
        float surprise = u.speechExpression.y + u.gesture.y * sign(face.x);
        if (face.y < 0) offset.y += min(0.0f, u.gesture.w) * 0.037f * lidMask;
        // A fast pass raises the brow as it crosses the centre cell.
        // Keep that gesture off the pupil while the eyes track the pointer.
        float browMask = lpTracking ? smoothstep(0.045f, 0.18f, -face.y) : 1.0f;
        offset.y += raise * surprise * 0.060f * browMask;
        offset.y += lidMask * (face.y > 0.0f ? 0.019f * smile : 0.012f * surprise * browMask)
                  * smoothstep(0.0f, 0.075f, abs(face.y));
        sampleUV += eyeSpan * lpRot2d(offset, u.eyeTilt);
    }
    if (any(abs(u.hairSway) > 0.0001f)) {
        // Roots move with the baked head. Only the loose lengths trail it.
        float2 ell = (face - float2(0, 0.36f)) / float2(1.18f, 1.52f);
        float loose = smoothstep(0.95f, 1.32f, length(ell)) * smoothstep(-0.54f, 1.48f, face.y);
        float2 maskUV = clamp(baseUV - (eyeMid - float2(0.50f, 0.38f)) * 0.45f, 0.002f, 0.998f);
        float hw = hairMask.sample(samp, maskUV).r * loose;
        if (hw > 0.003f) {
            float side = smoothstep(-0.55f, 0.55f, face.x) * 2.0f - 1.0f;
            float2 pivot = eyeMid + float2(side * 0.58f, -0.52f) * eyeSpan;
            float2 d = sampleUV - pivot;
            sampleUV = clamp(pivot + lpRot2d(d, -u.hairSway.x * hw) - float2(0.0f, u.hairSway.y * hw), 0.002f, 0.998f);
        }
    }

    float2 lower = float2(0), corner = float2(0);
    if (!lpPlainTurn && (any(u.lipSupport != 0.0f) || u.lipTravel.z > 0.0f || u.contacts.x > 0.0f || abs(u.speechExpression.x) > 0.001f || u.lipPress > 0.001f)) {
        float2 axis = u.lipLine.zw;
        float2 down = float2(-axis.y, axis.x);
        float2 delta = sampleUV - u.lipLine.xy;
        float2 p = float2(dot(delta, axis), dot(delta, down)) / max(1e-6f, dot(axis, axis));
        float x = abs(p.x), y = p.y;
        // Let the cheeks follow the corners. Keep the upper incisors still
        // and fade jaw inertia across the chin, short of the neck.
        float cheek = smoothstep(0.24f, 0.51f, x) * (1.0f - smoothstep(0.46f, 1.08f, x))
                      * (1.0f - smoothstep(0.04f, 0.43f, abs(y - 0.04f)));
        float jaw = smoothstep(0.13f, 0.52f, y) * (1.0f - smoothstep(0.68f, 1.25f, y))
                    * (1.0f - smoothstep(0.38f, 0.96f, x));
        float side = smoothstep(0.13f, 0.41f, x) * (1.0f - smoothstep(0.51f, 0.79f, x))
                     * (1.0f - smoothstep(0.08f, 0.32f, abs(y - 0.025f)));
        corner = p.x < 0 ? float2(side, 0) : float2(0, side);
        float tension = cheek * u.lipSupport.y;
        // Ease the lip corners outwards without moving the incisors or seal.
        float smileCorner = mix(side * smoothstep(0.20f, 0.38f, x), cheek * smoothstep(0.05f, 0.40f, x), u.cheekLift)
                          * (u.speechExpression.x + u.gesture.z + sign(p.x) * u.gesture.x);
        sampleUV += (down * 0.047f - axis * (0.024f * sign(p.x))) * smileCorner;
        if (u.lipPress > 0.001f) {
            // Compress both lips towards their common seam without shifting the nose.
            float seal = (1.0f - smoothstep(0.24f, 0.61f, x))
                       * (1.0f - smoothstep(0.10f, 0.32f, abs(y)));
            sampleUV += (down * (0.38f * y) - axis * (0.042f * p.x)) * (seal * u.lipPress);
        }
        if (u.gesture.z > 0.001f) {
            // Gather the corners and roll the lower lip out around the closed seam.
            float seal = (1.0f - smoothstep(0.48f, 0.86f, x))
                       * (1.0f - smoothstep(0.11f, 0.35f, abs(y)));
            float middle = 1.0f - smoothstep(0.06f, 0.56f, x);
            float roll = smoothstep(-0.015f, 0.20f, y);
            float curve = 0.006f - 0.054f * smoothstep(0.0f, 0.58f, x);
            float chin = (1.0f - smoothstep(0.20f, 0.64f, x))
                       * smoothstep(0.18f, 0.39f, y) * (1.0f - smoothstep(0.39f, 0.75f, y));
            sampleUV += down * (0.016f * chin * u.gesture.z);
            sampleUV += (axis * (p.x * 0.19f) + down * (curve - 0.050f * roll * middle)) * seal * u.gesture.z;
        }
        sampleUV -= axis * (sign(p.x) * tension) + down * (jaw * u.lipSupport.x - tension * 0.44f);
        float edge = u.lipTravel.z * max(0.0f, 1.0f - 3.5f * x * x);
        lower = down * (smoothstep(0.0f, 0.066f + edge, y)
                        * (1.0f - smoothstep(0.21f, 0.60f, y - edge))
                        * (1.0f - smoothstep(0.14f, 0.43f, x)));
    }

    float3 col = float3(0);
    float baseWeight = max(0.0f, 1.0f - dot(u.contacts.xyz + u.extraContacts.xyz, float3(1.0f)));
    // Align the lower lip before blending, including a stop over the resting smile.
    float2 vowelUV = sampleUV + lower * u.lipRegistration.w;
    float2 plainUV = vowelUV + lpCorner(u.vowelCorners[0], corner);
    if (lpTracking) {
        // A baked reaction already supplies the entire face.
        if (!lpReaction || u.reactionFrames.w < 1.0f)
            col = lpSampleCAS(frames, flows, samp, sampleUV, u.slices, u.flowH, u.flowV,
                              u.cellFrac, 1, u, float2(0), float2(0)).rgb;
        // Transfer just the opening from this portrait's vowel frames.
        // Work in mouth coordinates so the jaw follows the current turn.
        if (!lpPlainTurn && u.gesture.w > 0.001f && u.neutralMouth.z > 0.001f) {
            float2 axis = u.lipLine.zw;
            float2 delta = sampleUV - u.lipLine.xy;
            float2 local = float2(dot(delta, axis), dot(delta, float2(-axis.y, axis.x))) / max(1e-6f, dot(axis, axis));
            float mask = 1.0f - smoothstep(0.67f, 1.0f, length((local - float2(0, 0.09f)) / float2(0.52f, 0.38f)));
            if (mask > 0.0f) {
                float2 ref = u.neutralMouth.xy + local.x * u.neutralMouth.zw + local.y * float2(-u.neutralMouth.w, u.neutralMouth.z);
                float frame = 10.0f * u.gesture.w;
                uint i = uint(frame);
                uint next = \(LivePortraitLayout.lipOpenBase)u + i;
                uint prev = i == 0 ? \(LivePortraitLayout.neutralSlice)u : next - 1;
                float3 vowel = mix(lpSampleCrisp(frames, samp, ref, prev, u.sharpen).rgb,
                                   lpSampleCrisp(frames, samp, ref, next, u.sharpen).rgb, fract(frame));
                col = mix(col, vowel, mask * smoothstep(0.0f, 1.5f, frame));
            }
        }
    } else if (u.lipBlend.w > 0.5f) {
        float openWeight = baseWeight * (1.0f - u.lipBlend.z);
        float shapedWeight = baseWeight * u.lipBlend.z;
        float2 shift = lower * u.lipTravel.w;
        if (openWeight > 0.0f) {
            col = openWeight * lpSampleCAS(frames, flows, samp, plainUV + shift * u.lipBlend.z,
                u.lipSlices.xyxy, u.flowH, u.flowV, float2(u.lipBlend.x, 0), 0, u, u.openings.xy, lower * u.lipTravel.x + lpCorner(u.vowelCorners[2], corner)).rgb;
        }
        if (shapedWeight > 0.0f) {
            float2 shapedUV = vowelUV + lpCorner(u.vowelCorners[1], corner);
            col += shapedWeight * lpSampleCAS(frames, flows, samp, shapedUV - shift * (1.0f - u.lipBlend.z),
                u.lipSlices.zwzw, u.flowH, u.flowV, float2(u.lipBlend.y, 0), 0, u, u.openings.zw, lower * u.lipTravel.y + lpCorner(u.vowelCorners[3], corner)).rgb;
        }
    } else {
        col = baseWeight * lpSampleCAS(frames, flows, samp, plainUV, u.slices, u.flowH, u.flowV,
                                       u.cellFrac, u.is2D, u, float2(0), float2(0)).rgb;
    }
    if (!lpTracking) {
        for (uint group = 0; group < 2; group++) {
            float4 weights = group == 0 ? u.contacts : u.extraContacts;
            if (weights.w == 0) continue;
            float4 registration = group == 0 ? u.lipRegistration : u.extraRegistration;
            for (uint i = 0; i < 3; i++) {
                if (weights[i] > 0) {
                    float4 offset = group == 0 ? u.contactCorners[i] : u.extraCorners[i];
                    float2 uv = sampleUV + lower * registration[i] + lpCorner(offset, corner);
                    float opening = group == 0 && i == 0 ? 0.0f : 0.055f;
                    col += weights[i] * lpMouthSample(frames, samp, uv, uint(weights.w) + i, opening, u).rgb;
                }
            }
        }
        col = lpAnchorTeeth(frames, mouthDetail, arches, samp, baseUV, col, u);
    }
    // Confine Ditto to the face. The outer contour, hair and background stay in DP03.
    float2 oval = (face - float2(0.0f, 0.36f)) / float2(1.02f, 1.30f);
    float speechMix = u.speechParams.x * (1.0f - smoothstep(0.70f, 1.0f, length(oval)));
    if (!lpTracking && speechMix > 0.002f) {
        float tSp = clamp(u.speechParams.y, 0.0f, 1.0f);
        float spSharp = 0.16f + 4.0f * tSp * (1.0f - tSp) * 0.24f;
        float3 spCol;
        if (tSp <= 0.002f) {
            spCol = lpSampleCrisp2D(speechTexA, samp, sampleUV, spSharp).rgb;
        } else if (tSp >= 0.998f) {
            spCol = lpSampleCrisp2D(speechTexB, samp, sampleUV, spSharp).rgb;
        } else {
            // Warp both frames to the playback timestamp.
            float4 fl = speechFlow.sample(samp, sampleUV);
            float2 uvA = clamp(sampleUV - fl.xy * (12.0f / 512.0f) * tSp, 0.002f, 0.998f);
            float2 uvB = clamp(sampleUV - fl.zw * (12.0f / 512.0f) * (1.0f - tSp), 0.002f, 0.998f);
            float3 spA = lpSampleCrisp2D(speechTexA, samp, uvA, spSharp).rgb;
            float3 spB = lpSampleCrisp2D(speechTexB, samp, uvB, spSharp).rgb;
            spCol = mix(spA, spB, tSp);
        }
        col = mix(col, spCol, speechMix);
        // Include the neutral portrait in the same deformation when speech starts
        // or stops. A flat dissolve at either end would expose two rows of teeth.
        float width = length(u.lipLine.zw);
        if (width > 0.01f && u.is2D < 0.5f) {
            float2 axis = u.lipLine.zw / width;
            float2 down = float2(-axis.y, axis.x);
            float2 rel = sampleUV - u.lipLine.xy;
            float x = dot(rel, axis) / width;
            float y = dot(rel, down);
            float mask = (1.0f - smoothstep(0.28f, 0.48f, abs(x)))
                       * (1.0f - smoothstep(0.23f, 0.49f, abs(y / width - 0.10f)));
            if (mask > 0.001f) {
                float2 a = lpLipEdges(edgesA, x);
                float2 b = lpLipEdges(edgesB, x);
                float2 rest = lpLipEdges(neutralEdges, x);
                float2 spoken = mix(a, b, tSp);
                float2 target = mix(rest, spoken, speechMix);
                float2 delta = max(abs(a - b), abs(spoken - rest) * (1.0f - step(0.999f, speechMix)));
                mask *= smoothstep(0.0015f, 0.009f, max(delta.x, delta.y));
                float3 gaps = float3(a.y - a.x, b.y - b.x, rest.y - rest.x);
                float gap = target.y - target.x;
                float edge = min(y - target.x, target.y - y);
                float3 weights = float3((1.0f - tSp) * speechMix, tSp * speechMix, 1.0f - speechMix);
                // Widen the feather at both edges in proportion to the
                // aperture mismatch of the frames that actually contribute.
                float feather = 0.003f + 0.5f * dot(weights, abs(gaps - gap));
                float inside = smoothstep(0.0f, feather, edge) * smoothstep(0.004f, 0.018f, gap);
                float3 coverage = smoothstep(float3(0.0005f), float3(0.014f), gaps);
                float3 outer = 1.0f - 0.96f * smoothstep(float3(0.0005f), float3(0.019f), gaps - gap);
                // Near a complete seal, keep the lip crease until there is space
                // for the interior. The limit tracks face scale and pixel size.
                float clearance = clamp(width * 0.065f, 2.0f / 512.0f, 6.0f / 512.0f);
                float seal = (1.0f - smoothstep(0.35f, 1.35f, gap / clearance))
                           * smoothstep(0.008f, 0.09f, dot(weights, 1.0f - coverage));
                float3 exposed = mix(outer, 0.005f + coverage, inside);
                weights *= mix(exposed, 1.0f - 0.997f * coverage, seal);
                weights /= max(0.00001f, dot(weights, float3(1.0f)));
                // Only reconstruct a near-closed seam when stretched. The
                // shadow deepens smoothly from both edges to the middle.
                float2 crease = (1.0f - coverage.xy) * smoothstep(float2(0.0f), float2(0.006f), gap - gaps.xy)
                              * smoothstep(-0.001f, 0.002f, edge);
                float depth = 2.0f * edge * (gap - edge) / max(gap, 0.00001f);
                float shade = 1.0f - 0.43f * smoothstep(0.0f, 0.75f * clearance, depth);
                float2 lipA = sampleUV + down * lpLipOffset(y, target, a);
                float2 lipB = sampleUV + down * lpLipOffset(y, target, b);
                float3 lips = lpSampleLip(speechTexA, samp, lipA, edgesA, u.lipLine, down, x, crease.x, shade) * weights.x;
                lips += lpSampleLip(speechTexB, samp, lipB, edgesB, u.lipLine, down, x, crease.y, shade) * weights.y;
                if (weights.z > 0.0f) {
                    lips += frames.sample(samp, sampleUV + down * lpLipOffset(y, target, rest), u.slices.x).rgb * weights.z;
                }
                col = mix(col, lips, mask);
            }
        }
    }
    float fgAlpha = (u.mode >= 1.5f)
        ? lpSampleAlpha(fgMasks, samp, sampleUV, u.slices, u.cellFrac, u.is2D)
        : 1.0f;

    float2 lids = max(float2(u.blinkT), u.speechExpression.zw);
    if (max(lids.x, lids.y) > 0.01f) {
        float mL = lpEyeBlendMask(baseUV, u.leftEyeCenter, u.leftEyeRadius, u.eyeTilt);
        float mR = lpEyeBlendMask(baseUV, u.rightEyeCenter, u.rightEyeRadius, u.eyeTilt);
        uint halfSlice = u.blinkSlice;
        uint fullSlice = u.blinkSlice + 9;
        float refTilt = u.eyeTilt + u.blinkTransform.x;
        if (mL > 0.002f && lids.x > 0.01f) {
            float2 localL = lpRot2d(baseUV - u.leftEyeCenter, -u.eyeTilt) * u.blinkTransform.yw;
            float2 uvL = clamp(u.leftEyeCenter + u.blinkShiftL + lpRot2d(localL, refTilt), 0.002f, 0.998f);
            float3 bL = (lids.x < 0.5f)
                ? mix(col, frames.sample(samp, uvL, halfSlice).rgb, lids.x * 2.0f)
                : mix(frames.sample(samp, uvL, halfSlice).rgb, frames.sample(samp, uvL, fullSlice).rgb, (lids.x - 0.5f) * 2.0f);
            col = mix(col, bL, mL);
        }
        if (mR > 0.002f && lids.y > 0.01f) {
            float2 localR = lpRot2d(baseUV - u.rightEyeCenter, -u.eyeTilt) * u.blinkTransform.zw;
            float2 uvR = clamp(u.rightEyeCenter + u.blinkShiftR + lpRot2d(localR, refTilt), 0.002f, 0.998f);
            float3 bR = (lids.y < 0.5f)
                ? mix(col, frames.sample(samp, uvR, halfSlice).rgb, lids.y * 2.0f)
                : mix(frames.sample(samp, uvR, halfSlice).rgb, frames.sample(samp, uvR, fullSlice).rgb, (lids.y - 0.5f) * 2.0f);
            col = mix(col, bR, mR);
        }
    }

    if (lpReaction && u.reactionFrames.w > 0.0f) {
        float4 k = u.reactionFrames;
        float2 q = baseUV;
        if (lpTracking) {
            bool top = u.slices.x == \(LivePortraitLayout.neutralSlice)u || u.slices.y == \(LivePortraitLayout.neutralSlice)u;
            bool left = u.slices.x == \(LivePortraitLayout.neutralSlice)u || u.slices.z == \(LivePortraitLayout.neutralSlice)u;
            float2 f = u.cellFrac;
            float2 v = lpWarpRow(flows, samp, baseUV, top ? u.flowV.xz : u.flowV.yw, f.x, top ? f.y : 1-f.y);
            q = lpWarp(flows, samp, v, u.flowH[(top ? 0 : 2) + (left ? 0 : 1)], left ? f.x : 1-f.x);
        }
        float2 rxQ = q;
        bool speechRx = !lpTracking && u.speechPose.w > 0.01f
            && length(u.rxMouthLine.zw) > 0.001f && length(u.neutralMouth.zw) > 0.001f;
        float2 rAxis = u.rxMouthLine.zw;
        float2 rDown = float2(-rAxis.y, rAxis.x);
        float2 rLocal = float2(0);
        float jawOpen = 0.0f;
        float mouthActivity = 0.0f;
        if (speechRx) {
            float rLen2 = max(1e-6f, dot(rAxis, rAxis));
            float2 rDelta = q - u.rxMouthLine.xy;
            rLocal = float2(dot(rDelta, rAxis), dot(rDelta, rDown)) / rLen2;
            if (u.speechParams.x > 0.01f) {
                jawOpen = 0.12f * u.speechParams.x;
                mouthActivity = u.speechParams.x;
            } else {
                float contactSum = dot(u.contacts.xyz + u.extraContacts.xyz, float3(1.0f));
                jawOpen = clamp(u.lipTravel.z, 0.0f, 0.30f);
                mouthActivity = smoothstep(0.003f, 0.036f, jawOpen + contactSum * 0.14f + u.lipPress * 0.10f);
            }
            // Drop the baked reaction's own chin & jaw smoothly with the opening mouth
            // so the jaw moves naturally instead of colliding with a frozen chin.
            if (jawOpen > 0.002f && rLocal.y > 0.06f && abs(rLocal.x) < 0.94f) {
                float chinDropW = smoothstep(0.06f, 0.36f, rLocal.y)
                                * (1.0f - smoothstep(0.72f, 1.32f, rLocal.y))
                                * (1.0f - smoothstep(0.32f, 0.92f, abs(rLocal.x)));
                rxQ = clamp(q - rDown * (jawOpen * 0.50f * chinDropW * u.speechPose.w), 0.002f, 0.998f);
            }
        }
        float rxSharp = lpFaceSharpen(rxQ, u);
        float3 a = lpSampleCrisp(frames, samp, rxQ, uint(k.x), rxSharp).rgb;
        float3 b = lpSampleCrisp(frames, samp, rxQ, uint(k.y), rxSharp).rgb;
        float3 rxCol = mix(a, b, k.z);

        // During live speech, keep the entire baked emotion head/eyes/brows/tilt/cheeks intact
        // and project ONLY the tightly masked, fully registered & illumination-matched speaking lips.
        if (speechRx && mouthActivity > 0.002f) {
            float ry = (rLocal.y < 0.0f) ? 0.31f : (0.38f + jawOpen * 1.15f);
            float rxRad = 0.72f + jawOpen * 0.12f;
            float2 mEll = float2(rLocal.x / rxRad, rLocal.y / ry);
            float mouthMask = (1.0f - smoothstep(0.68f, 1.00f, length(mEll))) * u.speechPose.w * mouthActivity;
            if (mouthMask > 0.002f) {
                float4 srcLine = (u.speechParams.x > 0.01f && length(u.lipLine.zw) > 0.01f) ? u.lipLine : u.neutralMouth;
                float2 srcAxis = srcLine.zw;
                float2 srcDown = float2(-srcAxis.y, srcAxis.x);
                float2 srcUV = clamp(srcLine.xy + rLocal.x * srcAxis + rLocal.y * srcDown, 0.002f, 0.998f);
                float3 spoken = rxCol;
                if (u.speechParams.x > 0.01f) {
                    float tSp = clamp(u.speechParams.y, 0.0f, 1.0f);
                    float spSharp = 0.20f + 4.0f * tSp * (1.0f - tSp) * 0.22f;
                    if (tSp <= 0.002f) {
                        spoken = lpSampleCrisp2D(speechTexA, samp, srcUV, spSharp).rgb;
                    } else if (tSp >= 0.998f) {
                        spoken = lpSampleCrisp2D(speechTexB, samp, srcUV, spSharp).rgb;
                    } else {
                        float4 fl = speechFlow.sample(samp, srcUV);
                        float2 uvA = clamp(srcUV - fl.xy * (12.0f / 512.0f) * tSp, 0.002f, 0.998f);
                        float2 uvB = clamp(srcUV - fl.zw * (12.0f / 512.0f) * (1.0f - tSp), 0.002f, 0.998f);
                        spoken = mix(lpSampleCrisp2D(speechTexA, samp, uvA, spSharp).rgb,
                                     lpSampleCrisp2D(speechTexB, samp, uvB, spSharp).rgb, tSp);
                    }
                    float width = length(srcAxis);
                    if (width > 0.01f) {
                        float2 dDown = srcDown / width;
                        float lx = rLocal.x;
                        float ly = rLocal.y * width;
                        float edgeMask = (1.0f - smoothstep(0.28f, 0.48f, abs(lx)))
                                       * (1.0f - smoothstep(0.23f, 0.49f, abs(rLocal.y - 0.10f)));
                        if (edgeMask > 0.001f) {
                            float2 ea = lpLipEdges(edgesA, lx);
                            float2 eb = lpLipEdges(edgesB, lx);
                            float2 er = lpLipEdges(neutralEdges, lx);
                            float2 esp = mix(ea, eb, tSp);
                            float spM = u.speechParams.x;
                            float2 target = mix(er, esp, spM);
                            float2 delta = max(abs(ea - eb), abs(esp - er) * (1.0f - step(0.999f, spM)));
                            edgeMask *= smoothstep(0.0015f, 0.009f, max(delta.x, delta.y));
                            float3 gaps = float3(ea.y - ea.x, eb.y - eb.x, er.y - er.x);
                            float gap = target.y - target.x;
                            float edge = min(ly - target.x, target.y - ly);
                            float3 weights = float3((1.0f - tSp) * spM, tSp * spM, 1.0f - spM);
                            float feather = 0.003f + 0.5f * dot(weights, abs(gaps - gap));
                            float inside = smoothstep(0.0f, feather, edge) * smoothstep(0.004f, 0.018f, gap);
                            float3 coverage = smoothstep(float3(0.0005f), float3(0.014f), gaps);
                            float3 outer = 1.0f - 0.96f * smoothstep(float3(0.0005f), float3(0.019f), gaps - gap);
                            float clearance = clamp(width * 0.065f, 2.0f / 512.0f, 6.0f / 512.0f);
                            float seal = (1.0f - smoothstep(0.35f, 1.35f, gap / clearance))
                                       * smoothstep(0.008f, 0.09f, dot(weights, 1.0f - coverage));
                            float3 exposed = mix(outer, 0.005f + coverage, inside);
                            weights *= mix(exposed, 1.0f - 0.997f * coverage, seal);
                            weights /= max(0.00001f, dot(weights, float3(1.0f)));
                            float2 crease = (1.0f - coverage.xy) * smoothstep(float2(0.0f), float2(0.006f), gap - gaps.xy)
                                          * smoothstep(-0.001f, 0.002f, edge);
                            float depth = 2.0f * edge * (gap - edge) / max(gap, 0.00001f);
                            float shade = 1.0f - 0.43f * smoothstep(0.0f, 0.75f * clearance, depth);
                            float3 lips = lpSampleLip(speechTexA, samp, srcUV + dDown * lpLipOffset(ly, target, ea), edgesA, srcLine, dDown, lx, crease.x, shade) * weights.x;
                            lips += lpSampleLip(speechTexB, samp, srcUV + dDown * lpLipOffset(ly, target, eb), edgesB, srcLine, dDown, lx, crease.y, shade) * weights.y;
                            if (weights.z > 0.0f) {
                                lips += frames.sample(samp, srcUV + dDown * lpLipOffset(ly, target, er), \(LivePortraitLayout.neutralSlice)u).rgb * weights.z;
                            }
                            spoken = mix(spoken, lips, edgeMask);
                        }
                    }
                } else {
                    float ax = abs(rLocal.x), py = rLocal.y;
                    float sCheek = smoothstep(0.24f, 0.51f, ax) * (1.0f - smoothstep(0.46f, 1.08f, ax))
                                 * (1.0f - smoothstep(0.04f, 0.43f, abs(py - 0.04f)));
                    float sJaw = smoothstep(0.13f, 0.52f, py) * (1.0f - smoothstep(0.68f, 1.25f, py))
                               * (1.0f - smoothstep(0.38f, 0.96f, ax));
                    float sSide = smoothstep(0.13f, 0.41f, ax) * (1.0f - smoothstep(0.51f, 0.79f, ax))
                                * (1.0f - smoothstep(0.08f, 0.32f, abs(py - 0.025f)));
                    float2 srcCorner = rLocal.x < 0 ? float2(sSide, 0) : float2(0, sSide);
                    float sTension = sCheek * u.lipSupport.y;
                    float2 mSampleUV = srcUV - srcAxis * (sign(rLocal.x) * sTension)
                                             - srcDown * (sJaw * u.lipSupport.x - sTension * 0.44f);
                    if (u.lipPress > 0.001f) {
                        float seal = (1.0f - smoothstep(0.24f, 0.61f, ax))
                                   * (1.0f - smoothstep(0.10f, 0.32f, abs(py)));
                        mSampleUV += (srcDown * (0.38f * py) - srcAxis * (0.042f * rLocal.x)) * (seal * u.lipPress);
                    }
                    float sEdge = u.lipTravel.z * max(0.0f, 1.0f - 3.5f * ax * ax);
                    float2 srcLower = srcDown * (smoothstep(0.0f, 0.066f + sEdge, py)
                                               * (1.0f - smoothstep(0.21f, 0.60f, py - sEdge))
                                               * (1.0f - smoothstep(0.14f, 0.43f, ax)));
                    float2 mVowelUV = mSampleUV + srcLower * u.lipRegistration.w;
                    float2 mPlainUV = mVowelUV + lpCorner(u.vowelCorners[0], srcCorner);
                    float3 mCol = float3(0);
                    float mBaseW = max(0.0f, 1.0f - dot(u.contacts.xyz + u.extraContacts.xyz, float3(1.0f)));
                    if (u.lipBlend.w > 0.5f) {
                        float openW = mBaseW * (1.0f - u.lipBlend.z);
                        float shapedW = mBaseW * u.lipBlend.z;
                        float2 mShift = srcLower * u.lipTravel.w;
                        if (openW > 0.0f) {
                            mCol += openW * lpSampleCAS(frames, flows, samp, mPlainUV + mShift * u.lipBlend.z,
                                u.lipSlices.xyxy, u.flowH, u.flowV, float2(u.lipBlend.x, 0), 0, u, u.openings.xy,
                                srcLower * u.lipTravel.x + lpCorner(u.vowelCorners[2], srcCorner)).rgb;
                        }
                        if (shapedW > 0.0f) {
                            float2 mShapedUV = mVowelUV + lpCorner(u.vowelCorners[1], srcCorner);
                            mCol += shapedW * lpSampleCAS(frames, flows, samp, mShapedUV - mShift * (1.0f - u.lipBlend.z),
                                u.lipSlices.zwzw, u.flowH, u.flowV, float2(u.lipBlend.y, 0), 0, u, u.openings.zw,
                                srcLower * u.lipTravel.y + lpCorner(u.vowelCorners[3], srcCorner)).rgb;
                        }
                    } else {
                        mCol = mBaseW * lpSampleCrisp(frames, samp, mPlainUV, \(LivePortraitLayout.neutralSlice)u, u.sharpen).rgb;
                    }
                    for (uint group = 0; group < 2; group++) {
                        float4 weights = group == 0 ? u.contacts : u.extraContacts;
                        if (weights.w == 0) continue;
                        float4 registration = group == 0 ? u.lipRegistration : u.extraRegistration;
                        for (uint i = 0; i < 3; i++) {
                            if (weights[i] > 0) {
                                float4 offset = group == 0 ? u.contactCorners[i] : u.extraCorners[i];
                                float2 cUV = mSampleUV + srcLower * registration[i] + lpCorner(offset, srcCorner);
                                float opening = group == 0 && i == 0 ? 0.0f : 0.055f;
                                mCol += weights[i] * lpMouthSample(frames, samp, cUV, uint(weights.w) + i, opening, u).rgb;
                            }
                        }
                    }
                    spoken = lpAnchorTeeth(frames, mouthDetail, arches, samp, srcUV, mCol, u);
                }

                // Match directional cheek/philtrum/chin illumination from the rotated baked emotion
                // onto the projected speaking mouth via 4-point multiplicative gain (keeps dark mouth interior dark).
                uint rxSl = uint(k.x);
                uint nSl = \(LivePortraitLayout.neutralSlice)u;
                float2 nAxis = u.neutralMouth.zw;
                float2 nDown = float2(-nAxis.y, nAxis.x);
                float3 gL = clamp(frames.sample(samp, clamp(u.rxMouthLine.xy - 0.70f * rAxis + 0.04f * rDown, 0.002f, 0.998f), rxSl).rgb
                                / max(frames.sample(samp, clamp(u.neutralMouth.xy - 0.70f * nAxis + 0.04f * nDown, 0.002f, 0.998f), nSl).rgb, float3(0.08f)), 0.76f, 1.32f);
                float3 gR = clamp(frames.sample(samp, clamp(u.rxMouthLine.xy + 0.70f * rAxis + 0.04f * rDown, 0.002f, 0.998f), rxSl).rgb
                                / max(frames.sample(samp, clamp(u.neutralMouth.xy + 0.70f * nAxis + 0.04f * nDown, 0.002f, 0.998f), nSl).rgb, float3(0.08f)), 0.76f, 1.32f);
                float3 gT = clamp(frames.sample(samp, clamp(u.rxMouthLine.xy - 0.31f * rDown, 0.002f, 0.998f), rxSl).rgb
                                / max(frames.sample(samp, clamp(u.neutralMouth.xy - 0.31f * nDown, 0.002f, 0.998f), nSl).rgb, float3(0.08f)), 0.76f, 1.32f);
                float3 gB = clamp(frames.sample(samp, clamp(u.rxMouthLine.xy + 0.46f * rDown, 0.002f, 0.998f), rxSl).rgb
                                / max(frames.sample(samp, clamp(u.neutralMouth.xy + 0.46f * nDown, 0.002f, 0.998f), nSl).rgb, float3(0.08f)), 0.76f, 1.32f);
                float tx = clamp(rLocal.x / 1.40f + 0.5f, 0.0f, 1.0f);
                float ty = clamp((rLocal.y + 0.31f) / 0.77f, 0.0f, 1.0f);
                float3 lightGain = mix(float3(1.0f), mix(mix(gL, gR, tx), mix(gT, gB, ty), 0.5f), 0.85f);
                spoken = saturate(spoken * lightGain);

                rxCol = mix(rxCol, spoken, mouthMask);
            }
        }
        col = mix(col, rxCol, k.w);
    }
    // Grade the finished face before adding the frame, shadows and reactions.
    if (any(u.adjustments != 0.0f) || any(u.adjustmentsExtra != 0.0f)) {
        float4 a = u.adjustments;
        float3 shift = a.x + float3(1.0f, 0.18f, -0.95f) * a.w;
        float3 c = saturate(col + col * (1.0f - col) * shift);
        float l = dot(c, float3(0.299f, 0.587f, 0.114f));
        float sl = l * l * (3.0f - 2.0f * l);
        float tl = clamp(mix(l, sl, a.y), 0.0f, 1.0f);
        float ratio = (l > 1e-4f) ? (tl / l) : 1.0f;
        c = saturate(c * ratio * 0.85f + (c + (tl - l)) * 0.15f);
        if (a.z != 0.0f) {
            float gray = dot(c, float3(0.299f, 0.587f, 0.114f));
            c = saturate(c + (c - gray) * a.z);
        }
        float v = u.adjustmentsExtra.x;
        if (v != 0.0f) {
            float gray = dot(c, float3(0.299f, 0.587f, 0.114f));
            float mx = max(c.r, max(c.g, c.b));
            float mn = min(c.r, min(c.g, c.b));
            float sat = (mx > 1e-4f) ? (mx - mn) / mx : 0.0f;
            float skin = smoothstep(0.0f, 0.14f, c.r - c.g) * smoothstep(0.0f, 0.10f, c.g - c.b);
            float vib = (v > 0.0f) ? (v * (1.0f - sat * 0.55f) * (1.0f - skin * 0.50f))
                                   : (v * (0.45f + sat * 0.55f));
            c = saturate(c + (c - gray) * vib);
        }
        col = c;
    }
    if (u.colorGrade[3].w > 0.0f) {
        float amount = u.colorGrade[3].w;
        float3 shadowTint = u.colorGrade[0].xyz; float contrast = u.colorGrade[0].w;
        float3 midTint    = u.colorGrade[1].xyz; float satMul   = u.colorGrade[1].w;
        float3 highTint   = u.colorGrade[2].xyz; float vibrance = u.colorGrade[2].w;
        float lift = u.colorGrade[3].x, gain = u.colorGrade[3].y, mono = u.colorGrade[3].z;
        float3 c = col;
        if (mono > 0.0f) {
            float pm = dot(c, float3(0.42f, 0.46f, 0.12f));
            c = mix(c, float3(pm), mono);
        }
        float l = dot(c, float3(0.299f, 0.587f, 0.114f));
        float sl = l * l * (3.0f - 2.0f * l);
        float tl = clamp(mix(l, sl, contrast) * gain + lift * (1.0f - l) * (1.0f - l), 0.0f, 1.0f);
        float scale = (l > 1e-4f) ? (tl / l) : 1.0f;
        c = saturate(c * scale * 0.80f + (c + (tl - l)) * 0.20f);
        float l2 = dot(c, float3(0.299f, 0.587f, 0.114f));
        float wS = 1.0f - smoothstep(0.0f, 0.55f, l2); wS *= wS;
        float wH = smoothstep(0.42f, 1.0f, l2); wH *= wH;
        float wM = max(0.0f, 1.0f - wS - wH);
        float env = smoothstep(0.0f, 0.08f, l2) * (1.0f - smoothstep(0.92f, 1.0f, l2));
        c = saturate(c + (shadowTint * wS + midTint * wM + highTint * wH) * (0.25f + 0.75f * env));
        if (mono < 0.99f) {
            float l3 = dot(c, float3(0.299f, 0.587f, 0.114f));
            float mx = max(c.r, max(c.g, c.b));
            float mn = min(c.r, min(c.g, c.b));
            float curSat = (mx > 1e-4f) ? (mx - mn) / mx : 0.0f;
            float skin = smoothstep(0.0f, 0.14f, c.r - c.g) * smoothstep(0.0f, 0.10f, c.g - c.b);
            float effSat = satMul + vibrance * (1.0f - curSat * 0.60f) * (1.0f - skin * 0.55f);
            c = saturate(float3(l3) + (c - l3) * effSat);
        }
        col = mix(col, c, amount);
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
        // Keep the glass reflection on the frame. Across a moving face its
        // additive light would brighten a different iris with each turn.
        if (lpTracking) glassSpec *= mix(1.0f, smoothstep(0.65f, 1.62f, length(face)), u.turn.y);
        col = clamp(col * vig + g + float3(1.0f, 0.97f, 0.94f) * (glassSpec + innerBevel * 0.36f), 0.0f, 1.0f);
        float4 framed = lpFrame(col, p, frameMask, borderRing, outerShadow, u);
        baseRGB = framed.rgb;
        baseA = framed.a;
    }

    if (kiss) {
        float hp = u.kissHeart.x;
        float drift = u.kissHeart.y;
        float appear = smoothstep(0.0f, 0.14f, hp);
        float vanish = 1.0f - smoothstep(0.62f, 1.0f, hp);
        float hAlpha = appear * vanish;
        if (hAlpha > 0.002f) {
            float ease = 1.0f - pow(1.0f - hp, 2.2f);
            float2 hCenter = u.kissHeart.zw + float2((sin(hp * 5.2f) * 0.06f + ease * 0.42f) * drift, -ease * 0.62f);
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
    var textureBlend: SIMD2<Float>
    var blinkShiftL, blinkShiftR: SIMD2<Float>
    var blinkSlice: UInt32
    var blinkT: Float
    var breath, mode, hover, talk: Float
    var clickPulse, eyeTilt, is2D, sharpen: Float
    var leftEyeCenter, leftEyeRadius: SIMD2<Float>
    var rightEyeCenter, rightEyeRadius: SIMD2<Float>
    var time: Float
    var hoverScale: Float
    var eyeLead: SIMD2<Float>
    var turn: SIMD4<Float>
    var lowerDiagonal, cheekLift: Float
    var lipPress, upperLift: Float
    var contourScale: SIMD2<Float>
    var speechParams: SIMD2<Float> = .zero
    var lipSlices: SIMD4<UInt32>
    var lipBlend, contacts, extraContacts, lipLine, teeth, dental, openings: SIMD4<Float>
    var dentalSlices: SIMD2<UInt32>
    var hasMouthDetail, hasArches: UInt32
    var speechPose, speechExpression, gesture, neutralMouth: SIMD4<Float>
    var rimColor, blinkTransform: SIMD4<Float>
    var hairSway: SIMD2<Float>
    var kissHeart, reactionFrames: SIMD4<Float>
    var flowH, flowV: SIMD4<UInt32>
    var speechFlow: SIMD2<UInt32>
    var speechTravel, lipSupport: SIMD2<Float>
    var lipTravel, lipRegistration, extraRegistration: SIMD4<Float>
    var vowelCorners: simd_float4x4
    var contactCorners, extraCorners: simd_float3x4
    var colorGrade: simd_float4x4
    var adjustments: SIMD4<Float>
    var adjustmentsExtra: SIMD4<Float>
    var rxMouthLine: SIMD4<Float>
}

// MARK: - Live portrait view
final class LivePortraitMTKView: MTKView, MTKViewDelegate {
    fileprivate let display = LivePortraitDisplay()
    private enum PlaybackState {
        case yawTracking
        case centeringForSpeech
        case lipSync
    }

    private var gesture = LivePortraitExpression()
    private var idleStarted = 0.0
    private var lastFastFrame: CFTimeInterval = 0

    private let commandQueue: MTLCommandQueue
    private let pipeline, trackingPipeline, fourPosePipeline: MTLRenderPipelineState
    private let reactionPipeline, singlePosePipeline: MTLRenderPipelineState
    private let plainTurnPipeline, plainFourPipeline: MTLRenderPipelineState
    private let zeroFlowTex: MTLTexture

    var pack: LivePortraitPack {
        didSet { trackingMotion = LivePortraitTracking(eyes: pack.poseEyes) }
    }
    var colorGrade = LivePortraitFilter.original.matrix(strength: 0)
    var adjustments = SIMD4<Float>.zero
    var adjustmentsExtra = SIMD4<Float>.zero
    var frameStyle: LivePortraitFrameStyle = .circle
    var idleEmotionsEnabled: Bool = true
    var hairPhysicsEnabled: Bool = true
    var lipSyncEnabled: Bool = true
    var externalDragTiltDeg: Float = 0
    var externalHovered: Bool = false

    private var playback: PlaybackState = .yawTracking
    private var trackingMotion: LivePortraitTracking
    private var gridPos: SIMD2<Float> { trackingMotion.position }
    private var gridVel: SIMD2<Float> { trackingMotion.velocity }
    private var hairPos = SIMD2<Float>(0, 0)
    private var hairVel = SIMD2<Float>(0, 0)
    private var smoothTilt = SIMD2<Float>(0, 0)
    private var glassTilt = SIMD2<Float>(0, 0)
    private var smoothHover: Float = 0
    private var clickPulse: Float = 0
    private var smoothLipOpen: Float = 0
    private var lipShape: Float = 0
    private var wasTTSLoading = false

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
    private enum Preview {
        case inactive, centering(LivePortraitReaction), playing
    }
    private var preview = Preview.inactive
    private var burstMood: Int = 0
    private var burstUntil: CFTimeInterval = 0
    private var heartStartTime: CFTimeInterval = -10
    private var heartOrigin = SIMD2<Float>(0, 0.22)
    private var heartDriftSign: Float = 1.0
    private var heartTriggeredForBurst: Bool = false

    private var startTime = CACurrentMediaTime()
    private var lastFrameTime = CACurrentMediaTime()
    private var headTarget = SIMD3<Float>.zero
    private var headPose = SIMD3<Float>.zero
    private var usesSpeechFlow = false
    private var speechWeight: Float = 0
    private var speechEnergy: Float = 0
    private var speechBaseline: Float = 0
    private var speechAffect = SIMD2<Float>.zero
    private var gazeJitter = SIMD2<Float>.zero
    private var nextSaccade: Double = 0
    private var gaze = SIMD2<Float>.zero
    private var speechReactionToken: UUID?
    private var speechMood: Int = 0
    private var speechMoodStarted: Double = 0
    private var speechMoodUntil: Double = 0
    private var nextSpeechMoodAt: Double = 0
    private var burstStarted: Double = 0
    private var blink = LivePortraitBlink()
    private var lastExpression = SIMD4<Float>.zero
    private var focus = LivePortraitAttention()

    init?(frame: NSRect, pack: LivePortraitPack) {
        let dev = pack.frames.device
        guard let queue = dev.makeCommandQueue(),
              let lib = try? dev.makeLibrary(source: livePortraitRenderMetalSource, options: nil) else { return nil }
        func makePipeline(tracking: Bool, fourPoses: Bool = false, plain: Bool = false, single: Bool = false, reaction: Bool = false) throws -> MTLRenderPipelineState {
            let constants = MTLFunctionConstantValues()
            for (index, flag) in [tracking, fourPoses, plain, single, reaction].enumerated() {
                var enabled = flag
                constants.setConstantValue(&enabled, type: .bool, index: index)
            }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = lib.makeFunction(name: "lpScreen")
            descriptor.fragmentFunction = try lib.makeFunction(name: "lpFace", constantValues: constants)
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try dev.makeRenderPipelineState(descriptor: descriptor)
        }
        guard let pso = try? makePipeline(tracking: false, reaction: true),
              let reaction = try? makePipeline(tracking: true, reaction: true),
              let single = try? makePipeline(tracking: true, single: true),
              let grid = try? makePipeline(tracking: true),
              let turn = try? makePipeline(tracking: true, plain: true),
              let turnFour = try? makePipeline(tracking: true, fourPoses: true, plain: true),
              let four = try? makePipeline(tracking: true, fourPoses: true) else { return nil }
        let ztd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Snorm, width: 1, height: 1, mipmapped: false)
        ztd.usage = [.shaderRead]
        guard let zTex = dev.makeTexture(descriptor: ztd) else { return nil }
        var zeroPx: [Int8] = [0, 0, 0, 0]
        zTex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zeroPx, bytesPerRow: 4)

        self.commandQueue = queue
        self.reactionPipeline = reaction
        self.pipeline = pso
        self.trackingPipeline = grid
        self.fourPosePipeline = four
        self.singlePosePipeline = single
        self.plainTurnPipeline = turn
        self.plainFourPipeline = turnFour
        self.zeroFlowTex = zTex
        self.pack = pack
        trackingMotion = LivePortraitTracking(eyes: pack.poseEyes)
        super.init(frame: frame, device: dev)
        self.framebufferOnly = true
        self.autoResizeDrawable = false
        self.delegate = self
        self.colorPixelFormat = .bgra8Unorm
        self.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        self.preferredFramesPerSecond = 30
        self.isPaused = false
        self.enableSetNeedsDisplay = false
        self.wantsLayer = true
        self.layer?.isOpaque = false
        (self.layer as? CAMetalLayer)?.isOpaque = false
        self.layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        display.observeVisibility(of: self)
        self.wantsLayer = true
        self.layer?.isOpaque = false
        (self.layer as? CAMetalLayer)?.isOpaque = false
        self.layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    // Pass all mouse/drag/drop/right-click events directly to Dots Companion's DragHost!
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // Only an explicit button press may bring the head back to centre.
    func previewReaction(_ reaction: LivePortraitReaction) {
        guard reaction != .none else { return }
        autoIdleMood = 0
        burstUntil = 0
        preview = .centering(reaction)
    }

    func trigger(_ reaction: LivePortraitReaction) {
        guard case .inactive = preview, reaction != .none else { return }
        // Reactions are baked from the frontal pose: bring a turned head back first, don't drop the event.
        if simd_length(trackingMotion.offset) < 0.55, simd_length(gridVel) < 3 {
            startReaction(reaction, now: CACurrentMediaTime(), manual: false)
        } else {
            previewReaction(reaction)
        }
    }

    private static func reactionDuration(for reaction: LivePortraitReaction, manual: Bool) -> Double {
        switch reaction {
        case .kiss:                    return 2.5
        case .airKiss:                 return 2.9
        case .wink, .winkRight:        return manual ? 1.8 : 2.3
        case .surprised:               return 1.85
        case .eyeRoll:                 return 2.5
        case .thinking:                return manual ? 3.2 : 3.6
        case .laugh:                   return manual ? 2.8 : 3.2
        case .sleepy:                  return manual ? 3.5 : 4.2
        case .stern, .angry, .annoyed: return manual ? 1.85 : 2.2
        case .dreamy, .awe:            return manual ? 1.9 : 2.3
        case .smirk, .plead:           return manual ? 2.1 : 2.5
        case .bored:                   return manual ? 2.8 : 3.4
        case .nod:                     return manual ? 2.1 : 2.3
        case .shakeHead:               return manual ? 2.4 : 2.6
        case .sigh:                    return manual ? 3.0 : 3.4
        case .sad:                     return manual ? 2.7 : 3.2
        case .sneeze:                  return manual ? 2.5 : 2.7
        case .stifledLaugh, .flustered: return manual ? 2.2 : 2.6
        case .skeptical, .sly, .pout:  return manual ? 2.1 : 2.5
        case .smile:                   return manual ? 3.0 : Double.random(in: 3.2...4.4)
        default:                       return manual ? 2.2 : Double.random(in: 2.4...3.2)
        }
    }

    private func startReaction(_ reaction: LivePortraitReaction, now: Double, manual: Bool) {
        autoIdleMood = 0
        burstStarted = now
        burstMood = reaction.rawValue
        autoIdlePeakFrac = 1.0
        heartTriggeredForBurst = false
        burstUntil = now + Self.reactionDuration(for: reaction, manual: manual)
        clickPulse = 0.7
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard window?.isVisible == true else { return }
        let now = CACurrentMediaTime()
        let rawDt = now - lastFrameTime
        let dt = Float(min(0.05, max(0.001, rawDt)))
        lastFrameTime = now

        var cursorTilt = SIMD2<Float>(0, 0)
        var distance: Float = .infinity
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
            distance = hypot(dx, dy) / max(1, Float(min(screenRect.width, screenRect.height)) * 0.44)
            let spanX = dx < 0 ? screenRect.midX - desktopFrame.minX : desktopFrame.maxX - screenRect.midX
            let spanY = dy < 0 ? desktopFrame.maxY - screenRect.midY : screenRect.midY - desktopFrame.minY
            cursorTilt = SIMD2(LivePortraitTracking.cursorAxis(dx, span: Float(spanX)),
                               LivePortraitTracking.cursorAxis(dy, span: Float(spanY)))
        }

        let t = Float(now - startTime)
        let mouseIdleSec = now - lastMouseMoveTime
        let isIdleNow = mouseIdleSec >= 0.75 + 0.38 * Double(simd_length_squared(cursorTilt)) && !externalHovered

        let tts = VoiceTTSManager.shared
        if tts.isLoading && !wasTTSLoading && lipSyncEnabled {
            LivePortraitStore.shared.prewarmSpeechIfNeeded()
        }
        wasTTSLoading = tts.isLoading
        let preCenterForSpeech = lipSyncEnabled && tts.isLoading && !tts.isSpeaking && LivePortraitStore.shared.usesPortraitAudio
        let playbackTime = tts.currentPlaybackTime
        let mouth = tts.mouthPose(at: playbackTime)
        let dittoFrame = (lipSyncEnabled && tts.isSpeaking && !LivePortraitStore.shared.bakedLips)
            ? LivePortraitSpeechEngine.shared.currentSpeechFrame(at: playbackTime, isSpeaking: tts.isSpeaking)
            : nil
        let realSpeaking = lipSyncEnabled && tts.isSpeaking
        let liveMouthRaw: Float = realSpeaking ? mouth.open : 0
        let liveShape: Float = realSpeaking ? mouth.shape : lipShape
        let headSpeed = simd_length(gridVel)
        if realSpeaking || preCenterForSpeech {
            if case .playing = preview { burstUntil = 0 }
            preview = .inactive
        }
        switch preview {
        case .centering(let reaction) where simd_length(trackingMotion.offset) < 0.18 && headSpeed < 4 && gesture.frames.w == 0:
            preview = .playing
            startReaction(reaction, now: now, manual: true)
        case .playing where now >= burstUntil:
            preview = .inactive
        default: break
        }
        let previewing: Bool
        if case .inactive = preview { previewing = false } else { previewing = true }
        let winking = now < burstUntil && (burstMood == LivePortraitReaction.wink.rawValue ||
                                            burstMood == LivePortraitReaction.winkRight.rawValue)
        let blinkT = blink.update(now: now, position: gridPos, speed: headSpeed,
                                  speaking: realSpeaking || preCenterForSpeech, cue: realSpeaking && mouth.blinkCue > 0.5,
                                  ownsLids: winking || gesture.frames.w > 0)
        let blinkActive = blink.isActive(at: now)
        trackingMotion.updateSpeech(active: realSpeaking || preCenterForSpeech, dt: dt)
        let fast = previewing || realSpeaking || preCenterForSpeech || trackingMotion.returning || autoIdleMood != 0 || now < burstUntil ||
            blinkActive || mouseIdleSec < 0.07 || trackingMotion.moving || abs(externalDragTiltDeg) > 0.5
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
        let goalTilt: SIMD2<Float> = previewing ? .zero : cursorTilt * attention + glanceCurrent * idleAmt + idleSway
        smoothTilt = simd_mix(smoothTilt, goalTilt, SIMD2<Float>(repeating: 1.0 - exp(-dt * (isIdleNow ? 11.0 : 28.0))))
        glassTilt = simd_mix(glassTilt, previewing ? .zero : cursorTilt, SIMD2<Float>(repeating: 1.0 - exp(-dt * 7.0)))
        smoothHover += ((externalHovered ? 1.0 : 0.0) - smoothHover) * (1.0 - exp(-dt * 10.0))
        clickPulse = max(0, clickPulse - dt * 2.4)

        let facingForward = simd_length(trackingMotion.offset) < 0.73 && simd_length(gridVel) < 4
        if !facingForward { burstUntil = 0 }
        if previewing || !facingForward || !isIdleNow || !idleEmotionsEnabled || realSpeaking || preCenterForSpeech {
            autoIdleMood = 0
            nextIdleActionTime = now + Double.random(in: 3.6...6.0)
        } else if now >= burstUntil {
            if autoIdleMood != 0 && now >= autoIdleUntil {
                autoIdleMood = 0
                nextIdleActionTime = now + Double.random(in: 4.5...9.0)
            } else if autoIdleMood == 0 && now >= nextIdleActionTime {
                if idleBag.isEmpty {
                    idleBag = [1, 1, 5, 5, 6, 2, 11, 9, 10, 7, 8,
                               LivePortraitReaction.sly.rawValue, LivePortraitReaction.pout.rawValue,
                               LivePortraitReaction.flustered.rawValue, LivePortraitReaction.skeptical.rawValue,
                               LivePortraitReaction.stifledLaugh.rawValue, LivePortraitReaction.eyeRoll.rawValue,
                               LivePortraitReaction.thinking.rawValue, LivePortraitReaction.laugh.rawValue,
                               LivePortraitReaction.sleepy.rawValue, LivePortraitReaction.stern.rawValue,
                               LivePortraitReaction.smirk.rawValue, LivePortraitReaction.annoyed.rawValue,
                               LivePortraitReaction.plead.rawValue, LivePortraitReaction.awe.rawValue,
                               LivePortraitReaction.bored.rawValue,
                               LivePortraitReaction.sigh.rawValue].shuffled()
                }
                let pick = idleBag.removeFirst()
                let reaction = LivePortraitReaction(rawValue: pick) ?? .none
                idleStarted = now
                autoIdleMood = pick
                heartTriggeredForBurst = false
                switch reaction {
                case .smile:
                    autoIdlePeakFrac = Float.random(in: 0.45...0.95)
                case .coySmile, .shySmile, .curious, .dreamy:
                    autoIdlePeakFrac = Float.random(in: 0.68...0.95)
                default:
                    autoIdlePeakFrac = 1.0
                }
                autoIdleUntil = now + Self.reactionDuration(for: reaction, manual: false)
            }
        }

        let speechBakedSet: Set<LivePortraitReaction> = [
            .smile, .coySmile, .shySmile, .wink, .winkRight,
            .curious, .dreamy, .flustered, .skeptical, .stifledLaugh,
            .sly, .pout, .eyeRoll, .thinking, .stern, .angry,
            .smirk, .annoyed, .plead, .sad
        ]

        if realSpeaking {
            if speechReactionToken != tts.speechReactionToken {
                speechReactionToken = tts.speechReactionToken
                let inferred = tts.currentSpeechReaction
                let chosen: LivePortraitReaction = inferred != .none
                    ? inferred
                    : ([.smile, .curious, .coySmile, .thinking, .wink].randomElement() ?? .smile)
                speechMood = chosen.rawValue
                speechMoodStarted = now
                speechMoodUntil = now + max(1.8, Self.reactionDuration(for: chosen, manual: false))
                nextSpeechMoodAt = speechMoodUntil + Double.random(in: 1.4...2.8)
            } else if speechMood != 0 && now >= speechMoodUntil {
                speechMood = 0
            } else if speechMood == 0 && idleEmotionsEnabled && now >= nextSpeechMoodAt {
                let pool: [LivePortraitReaction] = [.smile, .curious, .coySmile, .wink, .thinking, .smirk, .nod]
                let chosen = pool.randomElement() ?? .smile
                speechMood = chosen.rawValue
                speechMoodStarted = now
                speechMoodUntil = now + max(1.6, Self.reactionDuration(for: chosen, manual: false))
                nextSpeechMoodAt = speechMoodUntil + Double.random(in: 2.0...3.6)
            }
        } else {
            speechMood = 0
        }

        let manual = now < burstUntil
        let manualReaction = manual ? (LivePortraitReaction(rawValue: burstMood) ?? .none) : .none
        let speechReaction = (realSpeaking && speechMood != 0 && now < speechMoodUntil)
            ? (LivePortraitReaction(rawValue: speechMood) ?? .none) : .none
        let useBakedInSpeech: LivePortraitReaction = {
            if realSpeaking {
                if manual && speechBakedSet.contains(manualReaction) { return manualReaction }
                if !manual && speechBakedSet.contains(speechReaction) { return speechReaction }
                return .none
            }
            return LivePortraitReaction(rawValue: manual ? burstMood : autoIdleMood) ?? .none
        }()
        let mood = useBakedInSpeech
        let rxIsSpeechAuto = realSpeaking && !manual && useBakedInSpeech != .none
        let start = manual ? burstStarted : (rxIsSpeechAuto ? speechMoodStarted : idleStarted)
        let until = manual ? burstUntil : (rxIsSpeechAuto ? speechMoodUntil : autoIdleUntil)
        let gestureTime = Float(now - start)
        gesture.update(mood, elapsed: gestureTime,
                       duration: Float(until - start), peak: rxIsSpeechAuto ? 1.0 : autoIdlePeakFrac, dt: dt, preview: previewing)
        var slices = SIMD4<UInt32>(repeating: LivePortraitLayout.neutralSlice)
        var flowH = SIMD4<UInt32>(repeating: 0)
        var flowV = SIMD4<UInt32>(repeating: UInt32(LivePortraitLayout.vFlowBase))
        var cellFrac = SIMD2<Float>(0, 0)
        var is2D: Float = 0
        let neutralEyes = pack.poseEyes[LivePortraitLayout.centerRow][LivePortraitLayout.centerCol]
        var eyeBox = neutralEyes
        var talkGlow: Float = 0
        var lips = LivePortraitLipMotion()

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
        }

        let cellsPerTurn = SIMD2<Float>(13, 11)
        // Button previews use the normal portrait grid even while centering.
        if realSpeaking, case .yawTracking = playback { playback = .centeringForSpeech }
        switch playback {
        case .yawTracking:
            if previewing {
                trackingMotion.center(omega: 25, dt: dt)
            } else {
                trackingMotion.track(goalTilt, idle: isIdleNow, preparing: preCenterForSpeech, dt: dt)
            }
            sampleGridAt(gridPos)
        case .centeringForSpeech:
            if realSpeaking {
                trackingMotion.center(omega: 21, dt: dt)
                let radius: Float = 0.09
                if simd_length(trackingMotion.offset) <= radius {
                    smoothLipOpen = 0
                    lipShape = liveShape
                    playback = .lipSync
                }
            } else { playback = .yawTracking }
            sampleGridAt(gridPos)
        case .lipSync: trackingMotion.center(omega: 21, dt: dt)
        }
        if case .lipSync = playback {
            slices = SIMD4<UInt32>(repeating: LivePortraitLayout.neutralSlice)
            cellFrac = .zero
            is2D = 0
            if let df = dittoFrame {
                talkGlow = df.talkGlow
                smoothLipOpen = 0
            } else {
                // Limit jaw travel without adding an audio buffer or delaying closures.
                let maxRise = min(0.28, dt * 13)
                smoothLipOpen = realSpeaking
                    ? min(liveMouthRaw, smoothLipOpen + maxRise)
                    : smoothLipOpen * exp(-dt * 36)
                if !realSpeaking && smoothLipOpen < 0.015 {
                    let ending = idleEmotionsEnabled ? tts.consumeSpeechEndingReaction() : .none
                    playback = .yawTracking
                    if ending != .none { startReaction(ending, now: now, manual: false) }
                }
                let amount = min(1, max(0, smoothLipOpen))
                lipShape = amount < 0.10 ? liveShape : lipShape + (liveShape - lipShape) * (1 - exp(-dt * 38))
                lips = LivePortraitLipMotion(amount: amount, shape: lipShape, voice: realSpeaking ? mouth : nil,
                                             calibration: pack.lipCalibration, sealCorrection: pack.sealCorrection)
                talkGlow = realSpeaking ? min(1, 0.35 + amount * 0.75) : 0
            }
        }

        // Register each eyelid to the current pose. Distance from the baked
        // anchor must never reduce closure or leave a translucent pupil.
        // Fade out inside the centre cell, including when a fast turn
        // interrupts a wink.
        let centerGate = 1 - LivePortraitVoicePose.ramp(simd_length(trackingMotion.offset), 0.18, 0.73)
        let gesturing = max(gesture.face.z, gesture.face.w) * centerGate > 0.001
        let anchor = gesturing ? LivePortraitBlink.nearest(to: gridPos) : blink.anchor
        let bestAnchor = is2D > 0.5 ? anchor : 0
        let (br, bc) = LivePortraitLayout.blinkAnchors[bestAnchor]
        let refEye = pack.poseEyes[br][bc]
        let blinkShiftL = refEye.leftCenter - eyeBox.leftCenter
        let blinkShiftR = refEye.rightCenter - eyeBox.rightCenter
        let blinkScale = eyeBox.blinkScale(relativeTo: refEye)

        if hairPhysicsEnabled {
            let extRollRad = externalDragTiltDeg * .pi / 180.0
            let inertia = trackingMotion.hairLag
            let hairDrive = SIMD2<Float>(0.038 * tanh(inertia.x * 1.65) - extRollRad * 0.24,
                                         -0.007 * tanh(inertia.y * 1.5))
            let lag = headPose - headTarget
            let speechDrag = SIMD2(lag.x + 1.42 * lag.z, lag.y) * SIMD2<Float>(0.34, 0.12)
            let hairTarget = hairDrive + speechDrag
            let omegaH: Float = 15, zetaH: Float = 0.85
            let hairAccel = (hairTarget - hairPos) * (omegaH * omegaH) - hairVel * (2.0 * zetaH * omegaH)
            hairVel += hairAccel * dt
            hairPos += hairVel * dt
            hairPos.x = max(-0.046, min(0.046, hairPos.x))
            hairPos.y = max(-0.009, min(0.009, hairPos.y))
        } else {
            hairPos = .zero; hairVel = .zero
        }

        let midX = 4.0 * cellFrac.x * (1.0 - cellFrac.x)
        let midY = is2D > 0.5 ? (4.0 * cellFrac.y * (1.0 - cellFrac.y)) : 0.0
        let mid2D = is2D > 0.5 ? (0.52 * max(midX, midY) + 0.48 * (midX * midY)) : (midX * 0.45)
        // Baked outer views have less fine detail even at an exact grid
        // point. Keep their sharpness independent of interpolation weight.
        let extent = simd_abs(trackingMotion.facing)
        let outer = max(extent.x, extent.y * 1.5)
        let detail = is2D * LivePortraitVoicePose.ramp(outer, 0.48, 1) * 0.40
        let dynSharpen = min(0.92, 0.44 + detail * 0.8 + mid2D * (0.48 - detail * 0.5))

        let line = dittoFrame?.lipLine ?? (is2D > 0.5 ? pack.mouthGrid.sample(slices, cellFrac) : pack.lipLine)
        if centerGate > 0.5 && mood == .airKiss && gestureTime >= 0.66 && !heartTriggeredForBurst {
            heartTriggeredForBurst = true
            heartStartTime = now
            heartOrigin = line.z > 0 ? (SIMD2(line.x, line.y) - 0.5) * (2 / 1.05) : SIMD2(0, 0.22)
            heartDriftSign = abs(heartOrigin.x) > 0.08 ? (heartOrigin.x > 0 ? 1 : -1) : (Bool.random() ? 1 : -1)
        }
        let heartElapsed = now - heartStartTime
        let heartProg: Float = (heartElapsed >= 0 && heartElapsed < 1.30) ? Float(heartElapsed / 1.30) : 0.0

        let speechParams = dittoFrame.map { SIMD2<Float>($0.mixAlpha * centerGate, $0.blend) } ?? .zero
        if let df = dittoFrame, centerGate > 0.25 {
            talkGlow = max(talkGlow, df.talkGlow * centerGate)
        }

        // A slow envelope follows phrases. The difference from the baseline
        // produces a small nod on accents without following every phoneme.
        let talking: Float = realSpeaking ? centerGate : 0
        speechWeight += (talking - speechWeight) * (1 - exp(-dt * 10))
        speechEnergy += (liveMouthRaw - speechEnergy) * (1 - exp(-dt * 7))
        speechBaseline += (speechEnergy - speechBaseline) * (1 - exp(-dt * 2.3))
        let accent = max(-0.35, min(0.45, speechEnergy - speechBaseline))
        if now >= nextSaccade {
            gazeJitter = SIMD2(Float.random(in: -0.003...0.003), Float.random(in: -0.0015...0.0015))
            nextSaccade = now + Double.random(in: 0.38...1.45)
        }
        // Compute cohesive whole-face procedural emotion offsets during speech ONLY when
        // no baked emotion is active (e.g., nod, shakeHead, laugh, surprised, kiss).
        let bakedRxActiveInSpeech = realSpeaking && gesture.frames.w > 0.001
        let activeSpeechReaction: LivePortraitReaction? = {
            if bakedRxActiveInSpeech { return nil }
            if now < burstUntil, let r = LivePortraitReaction(rawValue: burstMood), r != .none { return r }
            if realSpeaking, speechMood != 0, now < speechMoodUntil, let r = LivePortraitReaction(rawValue: speechMood) { return r }
            return nil
        }()
        let rxStart = (now < burstUntil) ? burstStarted : speechMoodStarted
        let rxDuration = max(0.4, (now < burstUntil) ? (burstUntil - burstStarted) : (speechMoodUntil - speechMoodStarted))
        let rxProgress = Float(min(1, max(0, (now - rxStart) / rxDuration)))
        func rxEnv(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float {
            let up = min(1, max(0, (rxProgress - a) / max(0.01, b - a)))
            let dn = 1 - min(1, max(0, (rxProgress - c) / max(0.01, d - c)))
            return (up * up * (3 - 2 * up)) * (dn * dn * (3 - 2 * dn))
        }
        let env = activeSpeechReaction != nil ? rxEnv(0.0, 0.22, 0.74, 1.0) : 0
        var speechHeadDelta = SIMD3<Float>.zero // (turn, nod, roll)
        var speechGazeDelta = SIMD2<Float>.zero
        var speechBrowAsym: Float = 0
        var speechCheekLift: Float = 0
        var affectDelta = SIMD2<Float>.zero
        var wink = SIMD2<Float>.zero

        if let r = activeSpeechReaction, env > 0.001 {
            switch r {
            case .smile, .laugh, .stifledLaugh:
                affectDelta = SIMD2(0.88, 0.28) * env
                speechHeadDelta = SIMD3(0.008, -0.006, -0.022) * env
            case .coySmile:
                affectDelta = SIMD2(0.68, 0.24) * env
                speechBrowAsym = 0.25 * env
                speechHeadDelta = SIMD3(0.018, 0.010, 0.036) * env
                speechGazeDelta = SIMD2(-0.016, 0.006) * env
            case .shySmile, .flustered:
                affectDelta = SIMD2(0.55, 0.16) * env
                speechHeadDelta = SIMD3(-0.018, 0.016, -0.024) * env
                speechGazeDelta = SIMD2(0.018, -0.014) * env
            case .wink, .winkRight, .airKiss:
                let pulse = rxEnv(0.14, 0.30, 0.44, 0.64)
                wink[r == .winkRight ? 1 : 0] = pulse
                affectDelta = SIMD2(0.75, 0.22) * env
                let dir: Float = (r == .winkRight) ? -1 : 1
                speechHeadDelta = SIMD3(-0.012 * dir, 0.008, 0.028 * dir) * env
            case .curious:
                affectDelta = SIMD2(0.18, 0.68) * env
                speechBrowAsym = 0.55 * env
                speechHeadDelta = SIMD3(0.016, -0.008, -0.044) * env
            case .thinking:
                affectDelta = SIMD2(-0.10, 0.32) * env
                speechBrowAsym = 0.35 * env
                speechHeadDelta = SIMD3(-0.018, -0.010, 0.032) * env
                speechGazeDelta = SIMD2(0.022, 0.016) * env
            case .surprised, .awe:
                affectDelta = SIMD2(r == .awe ? 0.35 : -0.05, 1.15) * env
                speechHeadDelta = SIMD3(0, -0.016, -0.012) * env
            case .stern, .angry, .annoyed:
                let k: Float = (r == .angry) ? 1.0 : 0.78
                affectDelta = SIMD2(-0.85 * k, -0.75 * k) * env
                speechHeadDelta = SIMD3(0, 0.018 * k, -0.012 * k) * env
                if r == .annoyed {
                    let p = rxEnv(0.18, 0.36, 0.52, 0.72)
                    wink = SIMD2(repeating: 0.65 * p)
                }
            case .skeptical:
                affectDelta = SIMD2(-0.42, -0.25) * env
                speechBrowAsym = 0.65 * env
                speechHeadDelta = SIMD3(0.010, 0.008, 0.036) * env
                speechGazeDelta = SIMD2(0.018, 0) * env
            case .smirk, .sly:
                affectDelta = SIMD2(0.32, 0.22) * env
                speechCheekLift = 0.85 * env
                speechBrowAsym = (r == .sly ? -0.45 : 0.45) * env
                speechHeadDelta = SIMD3(-0.016, 0.006, 0.026) * env
                speechGazeDelta = SIMD2(r == .sly ? -0.022 : 0.014, 0) * env
            case .sad, .pout, .plead, .sigh:
                affectDelta = SIMD2(r == .plead ? -0.55 : -0.82, r == .plead ? 0.55 : 0.15) * env
                speechHeadDelta = SIMD3(0.008, 0.020, 0.032) * env
                if r == .sigh {
                    let p = rxEnv(0.25, 0.48, 0.66, 0.88)
                    wink = SIMD2(repeating: 0.72 * p)
                }
            case .nod:
                let n1 = sin(min(1, rxProgress * 2.0) * .pi)
                let n2 = rxProgress > 0.45 ? sin(min(1, (rxProgress - 0.45) * 2.1) * .pi) * 0.7 : 0
                speechHeadDelta = SIMD3(0, 0.036 * (n1 + n2), 0.010 * env)
                affectDelta = SIMD2(0.55, 0.20) * env
            case .shakeHead:
                let wave = sin(rxProgress * 2.0 * .pi) * env
                speechHeadDelta = SIMD3(0.042 * wave, 0.006 * env, -0.014 * env)
                affectDelta = SIMD2(-0.28, -0.15) * env
            case .eyeRoll:
                let up = rxEnv(0.08, 0.26, 0.66, 0.90)
                let arcX = -cos(rxProgress * .pi) * up
                speechGazeDelta = SIMD2(0.024 * arcX, 0.032 * up)
                speechHeadDelta = SIMD3(0, -0.012 * up, 0.022 * up)
                speechCheekLift = 0.45 * env
            case .sleepy, .bored:
                wink = SIMD2(repeating: 0.48 * env)
                speechHeadDelta = SIMD3(0.012, 0.018, -0.028) * env
                affectDelta = SIMD2(-0.22, -0.25) * env
            default:
                break
            }
        }

        // Follow the speaker's changes in pose, independent of the source
        // photo's orientation. Bound travel in eye spans and roll in radians.
        let angles = dittoFrame?.headAngles ?? mouth.head
        let speechGesture = dittoFrame?.gestureWeight ?? 1
        let baked = realSpeaking && dittoFrame == nil
        let turn = speechGesture * 0.040 * tanh(angles.y * 0.68) + smoothTilt.x * (baked ? 0.012 : 0.025) + speechHeadDelta.x
        let nod = speechGesture * (0.044 * tanh(angles.x * 0.50) + accent * (baked ? 0.009 : 0.040))
                  + smoothTilt.y * 0.016 + breathCentered * 0.005 + speechHeadDelta.y
        let roll = speechGesture * 0.026 * tanh(angles.z * 1.55) - smoothTilt.x * 0.012 + speechHeadDelta.z
        // Two stages soften changes of velocity, including the release after audio ends.
        let follow = SIMD3<Float>(1 - exp(-dt * 16), 1 - exp(-dt * 19), 1 - exp(-dt * 13))
        headTarget += (SIMD3(turn, nod, roll) * talking - headTarget) * follow
        headPose += (headTarget - headPose) * follow
        let pose = SIMD4<Float>(headPose, speechWeight)
        // In each edge pair, even slices move right/down, odd ones left/up.
        var speechFlow = SIMD2<UInt32>.zero
        var speechTravel = SIMD2<Float>.zero
        // Keep the same deformation while the neck settles after the last syllable.
        if realSpeaking {
            if case .lipSync = playback { usesSpeechFlow = baked }
        } else if max(abs(headPose.x), abs(headPose.y)) < 0.0002 {
            usesSpeechFlow = false
        }
        if usesSpeechFlow {
            var displacement = SIMD2(headPose.x, headPose.y) * cellsPerTurn
            if case .lipSync = playback { displacement += trackingMotion.offset }
            let cols = LivePortraitLayout.gridCols
            let r = LivePortraitLayout.centerRow, c = LivePortraitLayout.centerCol
            let horizontal = 2 * (r * (cols - 1) + c)
            let vertical = LivePortraitLayout.vFlowBase + 2 * (r * cols + c)
            speechFlow = SIMD2(UInt32(horizontal - (displacement.x < 0 ? 1 : 0)),
                               UInt32(vertical - (displacement.y < 0 ? 2 * cols - 1 : 0)))
            speechTravel = simd_min(SIMD2(repeating: 1), simd_abs(displacement))
        }
        let counterGaze = SIMD2(headPose.x, headPose.y) * 0.16
        let cue = realSpeaking ? mouth.expression : .zero
        let glance = SIMD2(cue.z, cue.w)
        let gazeGoal = smoothTilt * SIMD2<Float>(0.016, 0.009) + glance + speechGazeDelta + gazeJitter * 0.55 - counterGaze
        gaze += (gazeGoal - gaze) * (1 - exp(-dt * 32))
        let baseSmile = cue.x < 0 ? cue.x : min(1, 0.08 + cue.x + max(0, accent) * 0.20)
        let baseBrow = cue.y != 0 ? cue.y : max(0, accent) * 0.35
        let affect = SIMD2<Float>(
            max(-1, min(1, baseSmile + affectDelta.x)),
            max(-1, min(1.25, baseBrow + affectDelta.y))
        )
        let smileRate: Float = affect.x > speechAffect.x ? 12 : 7
        speechAffect += (affect - speechAffect) * SIMD2(1 - exp(-dt * smileRate), 1 - exp(-dt * 17))
        let look: SIMD2<Float> = previewing ? .zero : trackingMotion.headDirection(goalTilt + (glanceTo - glanceCurrent) * idleAmt)
        focus.update(cursor: cursorTilt, target: look, facing: trackingMotion.facing, distance: distance,
                     still: Float(mouseIdleSec), jitter: gazeJitter, dt: dt,
                     active: is2D > 0.5 && !preCenterForSpeech && !trackingMotion.returning)
        let attentionWeight: Float = previewing ? 0 : 1 - gesture.detail.z
        let microAmt: Float = (previewing || mood != .none) ? 0 : attentionWeight * (1 - min(1, speechWeight))
        let microSmile = (0.045 + 0.045 * sin(t * 0.43 + 0.5) + 0.025 * sin(t * 0.19)) * microAmt
        let microBrow = (0.075 * sin(t * 0.58 + 1.4) + 0.045 * sin(t * 0.27)) * microAmt
        let microLid = (0.025 + 0.025 * sin(t * 0.37 + 2.1)) * microAmt
        let resting = SIMD4<Float>(focus.smile + microSmile, focus.brow + microBrow, microLid, microLid) * attentionWeight + gesture.face
        let voiced = SIMD4<Float>(speechAffect.x, speechAffect.y, wink.x, wink.y)
        var expression = (voiced * speechWeight + resting * (1 - speechWeight)) * centerGate
        expression.x = max(-1, min(1, expression.x))
        expression.y = max(-1, min(1.28, expression.y))
        let animatingFace = simd_distance(expression, lastExpression) > 0.05 * dt
        lastExpression = expression
        // At 120 Hz a missed refresh during a 30 fps hold costs 41.7 ms.
        // Use three refreshes per pose until the cursor and spring settle.
        // Avoid a short 30 Hz dip just as tracking resumes. Give the spring
        // a few frames at full cadence after it crosses the motion threshold.
        if fast || animatingFace { lastFastFrame = now }
        let shortHold = (mouseIdleSec < 2.5 || headSpeed > 0.25) &&
            window?.screen?.maximumFramesPerSecond == 120
        let displayCatchingUp = shortHold && display.catchingUp
        let targetFPS = (fast || animatingFace || displayCatchingUp || (shortHold && now - lastFastFrame < 0.10)) ? 60 : (shortHold ? 40 : 30)
        if preferredFramesPerSecond != targetFPS {
            preferredFramesPerSecond = targetFPS
        }

        // Follow the actual pose so a fast sweep cannot correct a still-centred face.
        let facing = trackingMotion.facing
        let rollOffset = trackingMotion.rollCorrection(tilt: eyeBox.eyeTilt, neutral: neutralEyes.eyeTilt, dt: dt)
        let shoulders = trackingMotion.shoulders
        let glare = LivePortraitVoicePose.ramp(simd_length(facing), 0.12, 0.75)
        let trackingTurn = SIMD4(rollOffset, glare, shoulders.x, shoulders.y) * (1 - speechWeight) * is2D
        let corner = LivePortraitVoicePose.ramp(abs(facing.x), 0.40, 0.80)
                   * LivePortraitVoicePose.ramp(facing.y, 0.36, 0.83) * is2D
        let silentLead = focus.lead(for: eyeBox, lowerDiagonal: corner, glance: gesture.glance * centerGate)
        let eyeLead = silentLead * (1 - speechWeight) + gaze * speechWeight

        var reactionFrames = gesture.frames
        reactionFrames.w *= 1 - LivePortraitVoicePose.ramp(simd_length(trackingMotion.offset), 0.55, 0.73)

        // Use Vision-measured real mouth coordinates on the active baked reaction frame
        // (pixel-locked through head tilt, smile lift and stitching shifts).
        var rxMouthLine = pack.lipLine
        if let activeCycle = gesture.activeCycle, reactionFrames.w > 0.001 {
            rxMouthLine = pack.lipCalibration.reactionMouth(
                for: activeCycle,
                progress: gesture.cycleProgress,
                fallback: pack.lipLine
            )
        }
        var u = LPRenderUniformsSwift(
            tilt: glassTilt, cellFrac: cellFrac, slices: slices,
            textureBlend: LivePortraitTracking.textureBlend(offset: trackingMotion.offset, fraction: cellFrac),
            blinkShiftL: blinkShiftL, blinkShiftR: blinkShiftR,
            blinkSlice: LivePortraitLayout.blinkBase + UInt32(bestAnchor),
            blinkT: gesturing ? 0 : blinkT,
            breath: breathCentered, mode: Float(frameStyle.rawValue), hover: smoothHover,
            talk: trackingMotion.rimGlow(talkGlow, dt: dt), clickPulse: clickPulse, eyeTilt: eyeBox.eyeTilt, is2D: is2D,
            sharpen: dynSharpen,
            leftEyeCenter: eyeBox.leftCenter, leftEyeRadius: eyeBox.leftRadius,
            rightEyeCenter: eyeBox.rightCenter, rightEyeRadius: eyeBox.rightRadius,
            time: t, hoverScale: 1.0,
            eyeLead: eyeLead, turn: trackingTurn,
            lowerDiagonal: (facing.x < 0 ? -corner : corner) * (1 - speechWeight),
            cheekLift: (gesture.cheekLift * (1 - speechWeight) + speechCheekLift * speechWeight) * centerGate,
            lipPress: gesture.lipPress * centerGate * (1 - speechWeight),
            upperLift: LivePortraitVoicePose.ramp(-facing.y, 0.25, 0.95) * is2D * (1 - speechWeight),
            contourScale: corner > 0 ? LivePortraitFaceFit.contourScale(rest: neutralEyes, pose: eyeBox,
                neutralMouth: pack.lipLine, mouth: line) : .zero,
            speechParams: speechParams, lipSlices: lips.slices, lipBlend: lips.blend,
            contacts: lips.contacts, extraContacts: lips.extra,
            lipLine: line,
            teeth: realSpeaking && dittoFrame == nil && lips.travel.z > 0 ? pack.lipCalibration.teeth : .zero,
            dental: pack.lipCalibration.dental.geometry, openings: lips.openings,
            dentalSlices: pack.lipCalibration.dental.slices,
            hasMouthDetail: pack.lipCalibration.mouthDetail == nil ? 0 : 1,
            hasArches: pack.lipCalibration.arches == nil ? 0 : 1,
            speechPose: pose, speechExpression: expression,
            gesture: (gesture.detail * (1 - speechWeight) + SIMD4<Float>(0, speechBrowAsym, 0, 0) * speechWeight) * centerGate, neutralMouth: pack.lipLine,
            rimColor: pack.rimColor, blinkTransform: blinkScale,
            hairSway: hairPos,
            kissHeart: SIMD4(heartProg, heartDriftSign, heartOrigin.x, heartOrigin.y), reactionFrames: reactionFrames,
            flowH: flowH, flowV: flowV,
            speechFlow: speechFlow, speechTravel: speechTravel,
            lipSupport: lips.support, lipTravel: lips.travel, lipRegistration: lips.registration,
            extraRegistration: lips.extraRegistration,
            vowelCorners: lips.vowelCorners, contactCorners: lips.contactCorners, extraCorners: lips.extraCorners,
            colorGrade: colorGrade, adjustments: adjustments, adjustmentsExtra: adjustmentsExtra,
            rxMouthLine: rxMouthLine
        )

        // A Spaces transition can hold every drawable. Advance the springs,
        // eyelids and speech on every tick and submit only the newest pose.
        display.request(for: self) { [weak self, pack] drawable in
            guard let self, let cmd = self.commandQueue.makeCommandBuffer() else { return nil }
            let target = drawable.texture
            let tracking = u.is2D > 0.5 && dittoFrame == nil
            func interior(_ v: SIMD2<Float>) -> Bool {
                min(v.x, v.y) > 0.002 && max(v.x, v.y) < 0.998
            }
            let full = tracking && interior(u.textureBlend) && interior(u.cellFrac)
            let plain = tracking && u.speechPose == .zero && u.speechTravel == .zero &&
                u.speechExpression == .zero && u.gesture == .zero && u.lipPress == 0
            func atCorner(_ f: Float, _ w: Float) -> Bool {
                (f <= 0.002 && w <= 0.002) || (1 - f <= 0.002 && w >= 0.998)
            }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return nil }
            var size = SIMD2(UInt32(target.width), UInt32(target.height))
            enc.setFragmentBytes(&size, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 4)
            if tracking && u.reactionFrames.w > 0 {
                enc.setRenderPipelineState(reactionPipeline)
            } else if tracking && atCorner(u.cellFrac.x, u.textureBlend.x) && atCorner(u.cellFrac.y, u.textureBlend.y) {
                enc.setRenderPipelineState(singlePosePipeline)
            } else if plain {
                enc.setRenderPipelineState(full ? plainFourPipeline : plainTurnPipeline)
            } else {
                enc.setRenderPipelineState(full ? fourPosePipeline : (tracking ? trackingPipeline : pipeline))
            }
            enc.setFragmentTexture(pack.frames, index: 0)
            enc.setFragmentTexture(pack.hairMask, index: 1)
            enc.setFragmentTexture(pack.fgMasks, index: 2)
            enc.setFragmentTexture(pack.flows, index: 3)
            enc.setFragmentBytes(&u, length: MemoryLayout<LPRenderUniformsSwift>.stride, index: 0)
            if !tracking {
                enc.setFragmentTexture(pack.lipCalibration.arches ?? pack.frames, index: 8)
                enc.setFragmentTexture(pack.lipCalibration.mouthDetail ?? pack.hairMask, index: 7)
                enc.setFragmentTexture(dittoFrame?.texA ?? pack.hairMask, index: 4)
                enc.setFragmentTexture(dittoFrame?.texB ?? pack.hairMask, index: 5)
                enc.setFragmentTexture(dittoFrame?.flowAB ?? zeroFlowTex, index: 6)
                let neutralEdges = dittoFrame?.neutralEdges ?? LivePortraitArticulation.emptyEdges
                neutralEdges.withUnsafeBytes { enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 3) }
                let edgesA = dittoFrame?.edgesA ?? LivePortraitArticulation.emptyEdges
                let edgesB = dittoFrame?.edgesB ?? LivePortraitArticulation.emptyEdges
                edgesA.withUnsafeBytes { enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
                edgesB.withUnsafeBytes { enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) }
            }
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            cmd.present(drawable)
            return cmd
        }
    }
}

struct LivePortraitOverlayHost: NSViewRepresentable {
    let renderSize: Double
    let pack: LivePortraitPack
    @ObservedObject var colors: LivePortraitColors
    let frameStyle: LivePortraitFrameStyle
    let idleEmotionsEnabled, hairPhysicsEnabled, lipSyncEnabled: Bool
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
            context.coordinator.lastReactionId = reactionRequest?.id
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
        v.display.renderSize = renderSize
        v.colorGrade = colors.filter.matrix(strength: colors.strength)
        v.adjustments = colors.adjustments.parameters
        v.adjustmentsExtra = colors.adjustments.extraParameters
        v.frameStyle = frameStyle
        v.idleEmotionsEnabled = idleEmotionsEnabled
        v.hairPhysicsEnabled = hairPhysicsEnabled
        v.lipSyncEnabled = lipSyncEnabled
        v.externalDragTiltDeg = Float(dragTiltDeg)
        v.externalHovered = hovered

        if let req = reactionRequest, req.id != coordinator.lastReactionId {
            coordinator.lastReactionId = req.id
            v.previewReaction(req.reaction)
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
