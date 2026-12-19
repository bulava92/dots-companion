import simd

let livePortraitRenderMetalSource = """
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
    float lowerDiagonal, upperLift;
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
    float4 hdrParams; // x = portrait highlights, y = frame glow, z = max headroom, w = enabled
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

inline float lpDither(float2 pixelPos) {
    float2 p = floor(pixelPos);
    float r1 = fract(sin(dot(p, float2(12.9898f, 78.233f))) * 43758.5453f);
    float r2 = fract(sin(dot(p + float2(37.2f, 17.1f), float2(39.346f, 11.135f))) * 43758.5453f);
    return (r1 - r2) / 255.0f;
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

// Fast 5-tap Catmull-Rom bicubic + symmetric ±1-texel CAS (crisp on sub-pixel flow warps, C1-smooth).
inline float4 lpSampleCrisp(
    texture2d_array<float> tex, sampler samp, float2 uv, uint sl, float casAmt
) {
    const float2 texSize = float2(512.0f);
    const float2 invSize = float2(1.0f / 512.0f);
    float2 clampedUV = clamp(uv, 0.002f, 0.998f);
    float2 pos = clampedUV * texSize;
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
        float3 cn = tex.sample(samp, clampedUV + float2(0.0f, -invSize.y), sl).rgb;
        float3 cs = tex.sample(samp, clampedUV + float2(0.0f,  invSize.y), sl).rgb;
        float3 cw = tex.sample(samp, clampedUV + float2(-invSize.x, 0.0f), sl).rgb;
        float3 ce = tex.sample(samp, clampedUV + float2( invSize.x, 0.0f), sl).rgb;
        float3 mn = min(rgb, min(min(cn, cs), min(ce, cw)));
        float3 mx = max(rgb, max(max(cn, cs), max(ce, cw)));
        float3 amp = sqrt(clamp(min(mn, 1.0f - mx) / max(mx, float3(1e-4f)), 0.0f, 1.0f));
        float3 weight = -amp * mix(0.0f, 0.14f, clamp(casAmt, 0.0f, 1.0f));
        rgb = clamp((rgb + (cn + cs + ce + cw) * weight) / max(float3(0.20f), 1.0f + 4.0f * weight), 0.0f, 1.0f);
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

inline float lpAlphaRow(
    texture2d_array<float> fgMasks, texture2d_array<float> flows, sampler samp,
    float2 uv, uint2 slices, uint2 flow, float x
) {
    float left = (x < 0.998f) ? fgMasks.sample(samp, lpWarp(flows, samp, uv, flow.x, x), slices.x).r : 0.0f;
    if (x <= 0.002f) return left;
    float right = fgMasks.sample(samp, lpWarp(flows, samp, uv, flow.y, 1.0f - x), slices.y).r;
    return (x >= 0.998f) ? right : mix(left, right, x);
}

inline float lpSampleAlpha(
    texture2d_array<float> fgMasks, texture2d_array<float> flows, sampler samp,
    float2 uv, uint4 sl, uint4 fH, uint4 fV, float2 f, float is2D
) {
    if (is2D < 0.5f) {
        return (f.x <= 0.002f) ? fgMasks.sample(samp, uv, sl.x).r
            : ((f.x >= 0.998f) ? fgMasks.sample(samp, uv, sl.y).r
            : mix(fgMasks.sample(samp, uv, sl.x).r, fgMasks.sample(samp, uv, sl.y).r, f.x));
    }
    float top = (f.y < 0.998f)
        ? lpAlphaRow(fgMasks, flows, samp, lpWarpRow(flows, samp, uv, fV.xz, f.x, f.y), sl.xy, fH.xy, f.x)
        : 0.0f;
    if (f.y <= 0.002f) return top;
    float bot = lpAlphaRow(fgMasks, flows, samp, lpWarpRow(flows, samp, uv, fV.yw, f.x, 1.0f - f.y), sl.zw, fH.zw, f.x);
    return (f.y >= 0.998f) ? bot : mix(top, bot, f.y);
}

inline float4 lpSampleCrisp2D(texture2d<float> tex, sampler samp, float2 uv, float casAmt) {
    const float2 texSize = float2(512.0f);
    const float2 invSize = float2(1.0f / 512.0f);
    float2 clampedUV = clamp(uv, 0.002f, 0.998f);
    float2 pos = clampedUV * texSize;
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
        float3 cn = tex.sample(samp, clampedUV + float2(0.0f, -invSize.y)).rgb;
        float3 cs = tex.sample(samp, clampedUV + float2(0.0f,  invSize.y)).rgb;
        float3 cw = tex.sample(samp, clampedUV + float2(-invSize.x, 0.0f)).rgb;
        float3 ce = tex.sample(samp, clampedUV + float2( invSize.x, 0.0f)).rgb;
        float3 mn = min(rgb, min(min(cn, cs), min(ce, cw)));
        float3 mx = max(rgb, max(max(cn, cs), max(ce, cw)));
        float3 amp = sqrt(clamp(min(mn, 1.0f - mx) / max(mx, float3(1e-4f)), 0.0f, 1.0f));
        float3 weight = -amp * mix(0.0f, 0.14f, clamp(casAmt, 0.0f, 1.0f));
        rgb = clamp((rgb + (cn + cs + ce + cw) * weight) / max(float3(0.20f), 1.0f + 4.0f * weight), 0.0f, 1.0f);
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
    if (u.hdrParams.w > 0.5f && u.hdrParams.y > 0.001f) {
        float hdrGain = max(0.0f, u.hdrParams.z - 1.0f);
        ringCol *= 1.0f + u.hdrParams.y * min(hdrGain, 2.2f);
    }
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
    texture2d_array<float> reactionFrames [[texture(9)]],
    texture3d<float> colorLUT [[texture(10)]],
    texture2d_array<float> reactionFlows [[texture(11)]],
    texture2d<float> bgPlate [[texture(12)]],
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
    float2 frameUV = uv;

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
        frameUV = (uv - float2(0.5f, 0.50f)) * 1.06f + float2(0.5f, 0.465f);
        // Foreground portrait shifts slightly forward toward the cursor for 3D depth separation.
        uv = frameUV - u.tilt * float2(0.011f, 0.008f) * (1.0f - u.reactionFrames.w);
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
        frameUV = (uv - float2(0.5f, 0.50f)) * 1.04f + float2(0.5f, 0.47f);
        uv = frameUV - u.tilt * float2(0.010f, 0.007f) * (1.0f - u.reactionFrames.w);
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
    if (!lpPlainTurn && (any(abs(u.speechExpression.xy) > 0.001f) || abs(u.gesture.y) > 0.001f)) {
        float2 cheek = (abs(face) - float2(0.40f, 0.73f)) / float2(0.33f, 0.40f);
        float lift = exp(-dot(cheek, cheek)) * smoothstep(0.0f, 0.30f, face.y);
        float2 brow = (float2(abs(face.x), face.y) - float2(0.48f, -0.32f)) / float2(0.46f, 0.19f);
        float raise = exp(-dot(brow, brow));
        float tension = clamp(u.speechExpression.x, -0.65f, 0.65f);
        float2 offset = float2(-face.x * lift * 0.020f, lift * 0.022f) * tension;
        // Keep ALL brow, brow-asymmetry and frown warps strictly ABOVE the upper eyelid crease
        // so eyeballs and eyelids are NEVER stretched or squashed during speech.
        float browMask = smoothstep(0.16f, 0.30f, -face.y);
        float2 lid = (abs(face) - float2(0.49f, 0.098f)) / float2(0.19f, 0.105f);
        float lidMask = exp(-dot(lid, lid)) * (1.0f - u.blinkT);
        float smile = max(0.0f, u.speechExpression.x);
        float concern = max(0.0f, -u.speechExpression.x);
        float inner = 1.0f - smoothstep(0.20f, 0.61f, abs(face.x));
        offset.y += raise * concern * (inner * 0.085f - 0.022f) * browMask;
        if (face.y > 0.05f) {
            offset.y += 0.022f * min(smile, 0.80f) * lidMask * smoothstep(0.05f, 0.14f, face.y);
        }
        float surprise = clamp(u.speechExpression.y + u.gesture.y * sign(face.x), -0.95f, 1.05f);
        offset.y += raise * surprise * 0.068f * browMask;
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
    if (!lpPlainTurn && (any(u.lipSupport != 0.0f) || u.lipTravel.z > 0.0f || u.contacts.x > 0.0f || abs(u.speechExpression.x) > 0.001f)) {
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
        // Ease the lip corners gently without kinking the upper lip or pinching when the mouth opens.
        float openSoften = 1.0f - 0.72f * smoothstep(0.02f, 0.14f, u.lipTravel.z);
        float lipAffect = clamp(u.speechExpression.x, -0.30f, 0.34f);
        float smileCorner = side * smoothstep(0.18f, 0.48f, x) * lipAffect * openSoften;
        sampleUV += (down * 0.024f - axis * (0.014f * sign(p.x))) * smileCorner;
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
    float fgAlpha = lpSampleAlpha(fgMasks, flows, samp, sampleUV, u.slices, u.flowH, u.flowV, u.cellFrac, u.is2D);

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
        float rxSharp = lpFaceSharpen(q, u);
        uint sA = uint(k.x), sB = uint(k.y);
        float2 uvA = q, uvB = q;
        if (u.adjustmentsExtra.z > 0.5f && sA >= \(LivePortraitLayout.speechSlices)u && sB == sA + 1u) {
            uint pair = sA - \(LivePortraitLayout.speechSlices)u;
            if (pair < \(LivePortraitPackIO.reactionFlowPairsPerCycle)u) {
                float frac = k.z;
                const float rxScale = 16.0f / 512.0f;
                if (frac > 0.002f) {
                    float2 fA = reactionFlows.sample(samp, clamp(q, 0.004f, 0.996f), pair * 2u).rg * rxScale;
                    float2 eA = q - fA * frac;
                    uvA = clamp(q - reactionFlows.sample(samp, clamp(eA, 0.004f, 0.996f), pair * 2u).rg * rxScale * frac, 0.0f, 1.0f);
                }
                if (frac < 0.998f) {
                    float2 fB = reactionFlows.sample(samp, clamp(q, 0.004f, 0.996f), pair * 2u + 1u).rg * rxScale;
                    float2 eB = q - fB * (1.0f - frac);
                    uvB = clamp(q - reactionFlows.sample(samp, clamp(eB, 0.004f, 0.996f), pair * 2u + 1u).rg * rxScale * (1.0f - frac), 0.0f, 1.0f);
                }
            }
        }
        float3 a = (sA >= \(LivePortraitLayout.speechSlices)u)
            ? lpSampleCrisp(reactionFrames, samp, uvA, sA - \(LivePortraitLayout.speechSlices)u, rxSharp).rgb
            : lpSampleCrisp(frames, samp, q, sA, rxSharp).rgb;
        float3 b = (sB >= \(LivePortraitLayout.speechSlices)u)
            ? lpSampleCrisp(reactionFrames, samp, uvB, sB - \(LivePortraitLayout.speechSlices)u, rxSharp).rgb
            : lpSampleCrisp(frames, samp, q, sB, rxSharp).rgb;
        col = mix(col, mix(a, b, k.z), k.w);
    }
    // Layered 3D depth parallax: smoothly fades in with real tilt (1:1 match at rest & during reactions,
    // zero background jump) and rescues fine hair strands/earrings missed by 256px person segmentation.
    if (u.mode < 1.5f) {
        float2 pTilt = u.tilt * (1.0f - u.reactionFrames.w);
        float parallaxAmt = smoothstep(0.03f, 0.28f, length(pTilt)) * (1.0f - u.reactionFrames.w);
        if (parallaxAmt > 0.002f) {
            float2 refUV = clamp(sampleUV, 0.004f, 0.996f);
            float4 bgRef = bgPlate.sample(samp, refUV);
            float nearHead = max(smoothstep(0.01f, 0.28f, bgRef.a), smoothstep(0.01f, 0.25f, fgAlpha));
            float strandRescue = smoothstep(0.048f, 0.145f, length(col - bgRef.rgb)) * nearHead;
            float fg = max(smoothstep(0.05f, 0.78f, fgAlpha), strandRescue);
            if (fg < 0.995f) {
                float2 bgUV = clamp(frameUV + pTilt * float2(0.036f, 0.026f), 0.004f, 0.996f);
                float3 bgCol = bgPlate.sample(samp, bgUV).rgb;
                float2 shUV = clamp(sampleUV - float2(0.008f, 0.012f) - pTilt * float2(0.024f, 0.016f), 0.004f, 0.996f);
                float sh = bgPlate.sample(samp, shUV).a;
                bgCol *= (1.0f - smoothstep(0.06f, 0.90f, sh) * 0.16f * parallaxAmt);
                col = mix(col, mix(bgCol, col, fg), parallaxAmt);
            }
        }
    }
    // Grade the finished face before adding the frame, shadows and reactions.
    if (u.adjustmentsExtra.y > 0.5f) {
        float3 lutUV = (saturate(col) * 32.0f + 0.5f) / 33.0f;
        col = colorLUT.sample(samp, lutUV).rgb;
    }
    float g = lpDither(position.xy);
    float hdrHeadroom = max(1.0f, u.hdrParams.z);
    float hdrGain = max(0.0f, hdrHeadroom - 1.0f);
    bool hdrOn = u.hdrParams.w > 0.5f && hdrGain > 0.001f;
    float3 baseRGB;
    float baseA;

    if (u.mode >= 1.5f) {
        float inBounds = step(0.004f, uv.x) * step(uv.x, 0.996f) * step(0.004f, uv.y) * step(uv.y, 0.996f);
        float bCurve = uv.y + pow(abs(uv.x - 0.5f) * 1.32f, 2.0f) * 0.17f;
        float bottomFade = 1.0f - smoothstep(0.79f, 0.96f, bCurve);
        float silA = smoothstep(0.18f, 0.88f, fgAlpha) * bottomFade * inBounds;
        float2 shUV = clamp(baseUV - float2(0.0f, 0.024f), 0.002f, 0.998f);
        float shA = lpSampleAlpha(fgMasks, flows, samp, shUV, u.slices, u.flowH, u.flowV, u.cellFrac, u.is2D);
        shA = smoothstep(0.20f, 0.85f, shA) * bottomFade * 0.30f * (1.0f - silA);
        col = max(col + g, 0.0f);
        if (hdrOn && u.hdrParams.x > 0.001f) {
            float lum = dot(col, float3(0.2126f, 0.7152f, 0.0722f));
            float hi = smoothstep(0.42f, 0.95f, lum);
            col = min(col * (1.0f + (hi * hi) * u.hdrParams.x * min(hdrGain, 1.8f)), float3(hdrHeadroom));
        } else {
            col = min(col, 1.0f);
        }
        baseA = silA + shA;
        baseRGB = (col * silA) / max(baseA, 1e-4f);
    } else {
        float vig = (1.0f - smoothstep(0.58f, 0.94f, length(p)) * 0.10f) * (1.0f - innerShadow);
        // Keep the glass reflection on the frame. Across a moving face its
        // additive light would brighten a different iris with each turn.
        if (lpTracking) glassSpec *= mix(1.0f, smoothstep(0.65f, 1.62f, length(face)), u.turn.y);
        float3 litCol = max(col * vig + g, 0.0f);
        if (hdrOn && u.hdrParams.x > 0.001f) {
            float lum = dot(litCol, float3(0.2126f, 0.7152f, 0.0722f));
            float hi = smoothstep(0.42f, 0.95f, lum);
            litCol *= 1.0f + (hi * hi) * u.hdrParams.x * min(hdrGain, 1.8f);
        }
        float specGain = (hdrOn && u.hdrParams.y > 0.001f) ? (1.0f + u.hdrParams.y * min(hdrGain, 2.2f)) : 1.0f;
        col = litCol + float3(1.0f, 0.97f, 0.94f) * (glassSpec + innerBevel * 0.36f) * specGain;
        col = hdrOn ? min(col, float3(hdrHeadroom)) : min(col, 1.0f);
        float4 framed = lpFrame(col, p, frameMask, borderRing, outerShadow, u);
        baseRGB = hdrOn ? min(framed.rgb, float3(hdrHeadroom)) : min(framed.rgb, 1.0f);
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
            if (hdrOn) {
                float hBoost = 1.0f + max(u.hdrParams.x, u.hdrParams.y) * 0.45f * min(hdrGain, 1.6f);
                heartCol = min(heartCol * hBoost, float3(hdrHeadroom));
                glowCol = min(glowCol * hBoost, float3(hdrHeadroom));
            }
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

struct LPRenderUniformsSwift {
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
    var lowerDiagonal, upperLift: Float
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
    var hdrParams: SIMD4<Float> = .zero
}
