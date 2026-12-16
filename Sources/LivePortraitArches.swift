import Foundation
import Metal

/// Optional pre-rendered 3D crowns for one portrait. See scripts/bake-dental-arches.swift.
enum LivePortraitArches {
    static func url(for pack: URL) -> URL { pack.appendingPathExtension("arches1") }

    static func texture(device: MTLDevice, pack: URL) -> MTLTexture? {
        let path = url(for: pack)
        let w = 192, h = 80, layers = 45
        let stride = w * h * 4
        guard let date = try? path.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              let built = try? pack.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              date >= built, let bytes = try? Data(contentsOf: path, options: .mappedIfSafe),
              bytes.count == stride * layers else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        desc.textureType = .type2DArray
        desc.arrayLength = layers
        desc.usage = .shaderRead
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        bytes.withUnsafeBytes { raw in
            for slice in 0..<layers {
                texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, slice: slice,
                                withBytes: raw.baseAddress!.advanced(by: stride * slice),
                                bytesPerRow: w * 4, bytesPerImage: stride)
            }
        }
        return texture
    }

    static let metal = """
    // Four views around the current head pose. The centre of the bite is
    // stationary in every slice, so camera interpolation cannot move it.
    inline float4 lpArchView(texture2d_array<float> arches, sampler s, float2 uv, float2 angle, uint base) {
        uint2 a = min(uint2(angle), uint2(1));
        uint i = base + a.y * 3 + a.x;
        float2 f = angle - float2(a);
        return mix(mix(arches.sample(s, uv, i), arches.sample(s, uv, i+1), f.x),
                   mix(arches.sample(s, uv, i+3), arches.sample(s, uv, i+4), f.x), f.y);
    }

    inline float3 lpRenderArches(texture2d_array<float> arches, sampler s, constant LPRenderUniforms &u,
                                 float2 p, float lowerEdge, float3 live, float mask) {
        float2 direction = select(float2(1), float2(-1), (u.speechFlow & uint2(1)) != uint2(0));
        float2 angle = clamp(1.0f + direction * u.speechTravel * float2(0.50f, 0.65f), 0.0f, 2.0f);
        float x = p.x - u.teeth.x;
        float gap = max(0.0f, lowerEdge - u.dental.z);
        float upperY = p.y - u.dental.z - 0.006f;
        float lowerY = upperY - gap + 0.006f;
        float4 top = float4(0), bottom = float4(0);
        if (u.dentalSlices.x != 0 && upperY < 0.035f) {
            float2 uv = float2(x + 0.36f, upperY + 0.255f) / float2(0.72f, 0.30f);
            top = lpArchView(arches, s, uv, angle, 0);
        }
        if (lowerY > -0.035f && lowerY < 0.22f) {
            float spread = min(3.0f, gap / 0.068f);
            uint k = min(uint(spread), 2u);
            float2 uv = float2(x + 0.37f, lowerY + 0.045f) / float2(0.72f, 0.30f);
            bottom = mix(lpArchView(arches, s, uv, angle, 9u * (1u+k)),
                         lpArchView(arches, s, uv, angle, 9u * (2u+k)), spread - float(k));
        }
        // Distances in mouth widths, using the same curved opening as the lips.
        // A narrow opening blocks the key light even in the centre of the bite.
        float aperture = u.lipTravel.z * max(0.0f, 1.0f - 3.5f*p.x*p.x);
        float fromLower = aperture + 0.022f - p.y;
        float edge = min(p.y, fromLower);
        float openLight = smoothstep(0.018f, 0.114f, aperture);
        float fromUpper = p.y + 0.018f * x + 0.013f * openLight;
        float upperLight = smoothstep(0.006f, 0.064f, fromUpper);
        float lowerLight = smoothstep(0.0f, 0.057f, fromLower);
        float keyLight = upperLight * lowerLight;
        // Warm reflected light survives in the penumbra. The lower arch is
        // set back and receives less direct light until the jaw drops.
        float3 fill = float3(0.75f, 0.68f, 0.64f);
        float3 light = mix(fill, float3(1.0f), keyLight) * (0.91f + 0.09f * openLight);
        float lowerGain = (0.58f + 0.19f * smoothstep(0.0f, 0.080f, gap)) * (0.78f + 0.22f * lowerLight);
        if (u.dentalSlices.x == 0) {
            // No upper arch casting shade. Preserve the portrait's exposure
            // and apply the relief of the moving crowns in premultiplied light.
            float luma = dot(bottom.rgb, float3(0.299f, 0.587f, 0.114f));
            float diffuse = mix(0.56f, 0.70f, smoothstep(-0.01f, 0.04f, lowerY));
            float relief = clamp(luma - bottom.a * diffuse, -0.18f, 0.17f);
            float visible = mask * smoothstep(-0.008f, 0.016f, edge);
            return saturate(live + relief * visible * mix(0.18f, 0.44f, keyLight));
        }
        float3 enamel = top.rgb + (1.0f - top.a) * bottom.rgb * lowerGain;
        float alpha = top.a + (1.0f - top.a) * bottom.a;
        float value = dot(live, float3(0.299f, 0.587f, 0.114f));
        float exposure = clamp(value * 0.73f + 0.243f, 0.245f, 0.72f);
        float3 warm = float3(1.30f, 1.15f, 1.045f);
        // Carry the portrait's right-hand light across the curved crowns.
        float key = 1.0f + clamp(0.48f * x, -0.08f, 0.10f);
        float3 surface = enamel * warm * light * (exposure * key);
        float coverage = mask * smoothstep(0.07f, 0.22f, value) * smoothstep(-0.012f, 0.016f, edge);
        // Attenuate the original incisal edge in the inter-arch gap.
        float3 interior = live * mix(0.95f, 0.68f, smoothstep(0.006f, 0.045f, gap));
        float3 lit = surface + (1.0f - alpha) * interior;
        // Preserve lip highlights at the lateral boundary and damp the
        // residual dark line where a generated tooth meets a mesh edge.
        float3 change = clamp(lit - live, -0.145f, 0.115f);
        return live + change * (0.78f * coverage);
    }
    """
}
