import simd

/// Measure the same pair of incisors in several open poses. Only accept a
/// narrow valley with brighter, less red enamel on both sides, stable in x.
enum LivePortraitTeeth {
    private struct Peak {
        let slice: Int
        let profile: SIMD4<Float>
        let edge: Float
    }

    // A fixed upper row and a moving lower row can have the same colour.
    // Track the seam and the edge facing the oral cavity across jaw poses.
    private static func peaks(_ samples: [SIMD2<Float>], stride: Int, lower: Bool) -> [Peak] {
        var matches: [Peak] = []
        for slice in (lower ? 4...8 : 3...7) {
            let origin = slice * stride + 26 * 128 + 64
            func pixel(_ x: Int, _ y: Int) -> SIMD2<Float> {
                let v = samples[origin + y * 128 + x]
                return SIMD2(v.x, v.y / 1.5)
            }
            func row(_ y: Int) -> SIMD2<Float> {
                var value = SIMD2<Float>.zero
                for x in -11...11 { value += pixel(x, y) }
                return value / 23
            }
            let lip = (row(-7).y + row(-4).y) * 0.5
            // Stop at the first brightness peak. The next one may be the
            // lower teeth or the highlight on the lower lip.
            guard let peak = (1...(lower ? 25 : 14)).first(where: { y in
                let v = row(y)
                return v.y < lip - 0.065 && v.x > 0.18 && v.x >= row(y - 1).x && v.x > row(y + 1).x
            }) else { continue }
            func column(_ x: Int) -> Float {
                (pixel(x, peak - 1).x + pixel(x, peak).x + pixel(x, peak + 1).x) / 3
            }
            var best: Float = 0.044, gap = 0
            for x in -10...10 {
                let depth = min(column(x - 5), column(x + 5)) - column(x)
                if depth > best { best = depth; gap = x }
            }
            guard best > 0.044 else { continue }
            let enamel = row(peak)
            var edge: Float = 0
            if lower {
                guard peak >= 5, enamel.x > 0.35,
                      let trough = (0...(peak - 3)).min(by: { row($0).x < row($1).x }),
                      row(trough).x < 0.66 * enamel.x else { continue }
                let half = (row(trough).x + enamel.x) * 0.5
                var y = peak
                while y > trough && row(y - 1).x > half { y -= 1 }
                guard y > trough else { continue }
                edge = (Float(y) - (row(y).x - half) / max(0.0001, row(y).x - row(y-1).x)) * 0.01
            }
            let profile = SIMD4(Float(gap) * 0.0105, Float(peak) * 0.01, enamel.y, lip)
            matches.append(Peak(slice: slice, profile: profile, edge: edge))
        }
        guard matches.count >= 3 else { return [] }
        let median = matches.map { $0.profile.x }.sorted()[matches.count / 2]
        return matches.filter { abs($0.profile.x - median) < 0.025 }
    }

    static func profile(_ samples: [SIMD2<Float>], stride: Int) -> SIMD4<Float> {
        let matches = peaks(samples, stride: stride, lower: false)
        guard matches.count >= 3 else { return .zero }
        return matches.reduce(.zero) { $0 + $1.profile } / Float(matches.count)
    }

    // A single visible row needs a measured jaw trajectory, not a fictitious
    // upper texture. Ignore stationary highlights and inconsistent edges.
    static func lowerArch(_ samples: [SIMD2<Float>], stride: Int, heights: [Float])
        -> (SIMD4<Float>, Reference)? {
        let rows = peaks(samples, stride: stride, lower: true)
        guard rows.count >= 3, let first = rows.first, let last = rows.last,
              heights[last.slice] - heights[first.slice] > 0.055,
              last.profile.y - first.profile.y > 0.032 else { return nil }
        let n = Float(rows.count)
        let opening = rows.reduce(Float(0)) { $0 + heights[$1.slice] } / n
        let edge = rows.reduce(Float(0)) { $0 + $1.edge } / n
        var variance: Float = 0, covariance: Float = 0
        for r in rows {
            let dx = heights[r.slice] - opening
            variance += dx * dx
            covariance += dx * (r.edge - edge)
        }
        let slope = covariance / max(1e-6, variance)
        guard (0.25...1.15).contains(slope), rows.allSatisfy({
            abs($0.edge - edge - slope * (heights[$0.slice] - opening)) < 0.022
        }) else { return nil }
        let profile = rows.reduce(SIMD4<Float>.zero) { $0 + $1.profile } / n
        let source = LivePortraitLayout.lipOpenBase + UInt32(rows[rows.count / 2].slice - 1)
        return (profile, Reference(slices: SIMD2(0, source), geometry: SIMD4(slope, opening, 0, edge)))
    }

    struct Reference: Equatable {
        var slices = SIMD2<UInt32>.zero
        // With only a lower row, x slice is zero and geometry.x is jaw slope.
        // For paired rows, xy = openings of the two sources, zw = facing edges of the
        // incisors in the open pose, measured along the lip normal.
        var geometry = SIMD4<Float>.zero
    }

    static func reference(_ samples: [SIMD2<Float>], stride: Int, heights: [Float],
                          profile: SIMD4<Float>) -> Reference {
        guard profile.w > 0 else { return Reference() }
        let upper = Int((profile.y * 100).rounded())
        // Use the first pose with two distinct rows. Very wide poses can
        // distort the lower arch, and a lip highlight is not a second row.
        for slice in 5...9 {
            let origin = slice * stride + 26 * 128 + 64
            func row(_ y: Int) -> SIMD2<Float> {
                var sum = SIMD2<Float>.zero
                for x in -11...11 { sum += samples[origin + y * 128 + x] }
                return sum / SIMD2<Float>(23, 23 * 1.5)
            }
            let bottom = min(32, Int(heights[slice] * 100) + 2)
            guard bottom >= upper + 6 else { continue }
            let rows = (0...bottom).map(row)
            let top = rows[upper]
            guard top.x > 0.18, top.y < profile.w - 0.05 else { continue }
            guard let trough = (upper + 2...bottom - 3).min(by: { rows[$0].x < rows[$1].x }),
                  let lower = (trough + 2...bottom).filter({ rows[$0].y < profile.w - 0.06 })
                    .max(by: { rows[$0].x < rows[$1].x }) else { continue }
            let dark = rows[trough].x
            guard rows[lower].x > 0.18, dark < 0.43 * min(top.x, rows[lower].x) else { continue }
            func edge(towards peak: Int) -> Float {
                let step = peak > trough ? 1 : -1
                let half = (dark + rows[peak].x) * 0.5
                var y = trough
                while rows[y].x < half { y += step }
                let t = (rows[y].x - half) / (rows[y].x - rows[y - step].x)
                return (Float(y) - Float(step) * t) * 0.01
            }
            // The smaller opening has an uninterrupted upper row without
            // the deep shadow in the wide-open pose. Match it to the bite.
            let bite = edge(towards: upper)
            let candidates = (3..<slice).filter { i in
                let start = i * stride + (26 + upper) * 128 + 64
                let mid = (samples[start - 7] + samples[start + 3]) * 0.5
                return mid.x > 0.18 && mid.y / 1.5 < profile.w - 0.05
            }
            guard let source = candidates.min(by: { abs(heights[$0] - bite) < abs(heights[$1] - bite) }) else { continue }
            let base = LivePortraitLayout.lipOpenBase
            return Reference(slices: SIMD2(base + UInt32(source - 1), base + UInt32(slice - 1)),
                             geometry: SIMD4(heights[source], heights[slice], bite, edge(towards: lower)))
        }
        return Reference()
    }

    // Each contributing pose has its own lower lip boundary before blending.
    static let metal = """
    inline float4 lpMouthSample(texture2d_array<float> frames, sampler s, float2 uv,
                               uint slice, float opening, constant LPRenderUniforms &u) {
        float4 color = lpSampleCrisp(frames, s, uv, slice, u.sharpen);
        float4 profile = u.teeth;
        if (u.dentalSlices.x == 0 && u.dentalSlices.y != 0) return color;
        if (profile.w <= 0.0f || opening <= 0.0f) return color;
        float2 axis = u.lipLine.zw, delta = uv - u.lipLine.xy;
        float2 p = float2(dot(delta, axis), dot(delta, float2(-axis.y, axis.x))) / max(1e-6f, dot(axis, axis));
        float x = abs(p.x - profile.x), y = p.y - profile.y;
        if (x > 0.34f || y < -0.07f || y > 0.23f) return color;
        float red = color.r - color.g;
        float enamel = 1.0f - smoothstep(profile.z, mix(profile.z, profile.w, 0.74f), red);
        float limit = opening * max(0.0f, 1.0f - 3.5f * p.x * p.x);
        enamel *= 1.0f - smoothstep(limit - 0.006f, limit + 0.050f, p.y);
        if (enamel <= 0.0f) return color;
        constexpr float3 lum = float3(0.299f, 0.587f, 0.114f);
        // Sample along the row only. Across it even one texel can be
        // the lip or the dark space between the arches.
        if (x < 0.27f) {
            float2 stepUV = axis * 0.046f;
            float3 left = frames.sample(s, uv - stepUV, slice).rgb;
            float3 right = frames.sample(s, uv + stepUV, slice).rgb;
            float sideRed = max(left.r - left.g, right.r - right.g);
            float support = 1.0f - smoothstep(profile.z, mix(profile.z, profile.w, 0.80f), sideRed);
            float floorY = min(dot(left, lum), dot(right, lum));
            support *= smoothstep(0.045f, 0.18f, floorY) * (1.0f - smoothstep(0.19f, 0.27f, x));
            float value = dot(color.rgb, lum);
            float seam = 1.0f - smoothstep(0.017f, 0.066f, x);
            // Keep a narrow contact shadow. Limit the depth relative to
            // the darker of the two faces, independent of exposure.
            float lowerRow = smoothstep(0.025f, 0.075f, y);
            float lift = clamp(mix(0.935f, 0.84f, lowerRow) * floorY - value, 0.0f, 0.15f);
            lift *= mix(0.26f, 0.97f, seam) * (1.0f - 0.40f * lowerRow);
            float3 mean = (left + right) * 0.5f;
            // Match the shade before transferring chroma into shadow.
            float meanY = dot(mean, lum);
            float3 tint = (mean - meanY) * min(1.0f, value / max(0.06f, meanY));
            float3 diffuse = mix(color.rgb - value, tint, 0.50f);
            float gleam = smoothstep(0.13f, 0.38f, value);
            float3 surface = value + lift + diffuse * (1.0f - 0.13f * gleam);
            color.rgb = mix(color.rgb, saturate(surface), enamel * support);
        }
        // The lower row sits in the shadow of the upper lip and incisors.
        float shadow = smoothstep(0.005f, 0.07f, y) * (1.0f - smoothstep(0.17f, 0.23f, y));
        float arch = 1.0f - smoothstep(0.19f, 0.34f, x);
        color.rgb *= 1.0f - 0.245f * shadow * arch * enamel;
        return color;
    }

    // High-frequency luminance only. Leave the lighting, lipstick and
    // moving occlusion boundaries entirely in the live portrait.
    inline float lpDetail(texture2d<float> atlas, sampler s, float2 xy) {
        float sample = atlas.sample(s, (xy + 0.5f) / float2(512.0f, 384.0f)).r;
        return (sample - 128.0f / 255.0f) * 0.5f;
    }

    // baseUV already incorporates head motion but not cheek, lip or corner
    // offsets. Keep enamel rigid on either side of the moving bite line.
    inline float3 lpAnchorTeeth(texture2d_array<float> frames, texture2d<float> atlas,
                                texture2d_array<float> arches, sampler s, float2 baseUV,
                                float3 live, constant LPRenderUniforms &u) {
        float4 ref = u.dental;
        if (u.dentalSlices.y == 0 || u.teeth.w <= 0.0f || u.contacts.x >= 0.99f) return live;
        float2 axis = u.lipLine.zw, down = float2(-axis.y, axis.x);
        float2 d = baseUV - u.lipLine.xy;
        float2 p = float2(dot(d, axis), dot(d, down)) / max(1e-6f, dot(axis, axis));
        float x = abs(p.x - u.teeth.x);
        float opening = u.lipTravel.z;
        if (u.hasMouthDetail != 0 && abs(p.x) < 0.48f && p.y > -0.18f && p.y < opening + 0.25f) {
            float edge = opening * max(0.0f, 1.0f - 3.5f * p.x * p.x);
            bool bottom = p.y > edge * 0.5f;
            float h = bottom ? p.y - edge : -p.y;
            float area = smoothstep(0.018f, 0.056f, h) * (1.0f - smoothstep(0.116f, 0.19f, h));
            area *= smoothstep(u.teeth.z, u.teeth.w, live.r - live.g);
            area *= (1.0f - smoothstep(0.29f, 0.46f, abs(p.x))) * (1.0f - u.contacts.x);
            area *= smoothstep(0.0f, 0.05f, opening);
            if (area > 0.0f) {
                float2 st = float2(256.0f + 400.0f * p.x, 128.0f + (bottom ? 1.0f : -1.0f) * (10.0f + 400.0f * h));
                live = saturate(live + 0.78f * area * lpDetail(atlas, s, st));
            }
        }
        if (x >= 0.32f || p.y < 0.0f || p.y > opening + 0.045f) return live;

        float jaw = opening + 0.55f * u.lipSupport.x;
        bool lowerOnly = u.dentalSlices.x == 0;
        float shift = (lowerOnly ? ref.x : 0.45f) * (jaw - ref.y);
        float lowerEdge = ref.w + shift;
        float bite = max(ref.z, lowerEdge);

        // Preserve the silhouette and shade cast by the current lips.
        float red = mix(u.teeth.z, u.teeth.w, 0.63f);
        float mask = 1.0f - smoothstep(u.teeth.z, red, live.r - live.g);
        mask *= (1.0f - smoothstep(0.16f, 0.32f, x)) * smoothstep(0.0f, 0.038f, p.y);
        mask *= (1.0f - smoothstep(opening - 0.008f, opening + 0.045f, p.y))
              * smoothstep(0.018f, 0.075f, opening) * (1.0f - u.contacts.x);
        if (mask <= 0.0f) return live;
        if (u.hasArches != 0) return lpRenderArches(arches, s, u, p, lowerEdge, live, mask);
        if (lowerOnly) return live;
        // Treat each row as a rigid surface. Interpolate coverage at the
        // bite, never UVs across the dark space between two rows.
        float3 fixedColor = float3(0);
        float lower = smoothstep(bite - 0.020f, bite + 0.021f, p.y);
        if (lower < 1.0f) {
            float3 upper = lpMouthSample(frames, s, baseUV, u.dentalSlices.x, ref.x, u).rgb;
            float cover = 1.0f - smoothstep(ref.z - 0.006f, ref.z + 0.032f, p.y);
            fixedColor = mix(live, upper, cover) * (1.0f - lower);
        }
        if (lower > 0.0f) {
            float2 jawUV = baseUV - down * shift;
            fixedColor += lower * lpMouthSample(frames, s, jawUV, u.dentalSlices.y, ref.y, u).rgb;
        }
        mask *= 1.0f - smoothstep(u.teeth.z, red, fixedColor.r - fixedColor.g);
        constexpr float3 lum = float3(0.299f, 0.587f, 0.114f);
        float brightness = dot(live, lum);
        mask *= smoothstep(0.075f, 0.235f, brightness);
        float light = clamp(brightness / max(0.08f, dot(fixedColor, lum)), 0.42f, 1.32f);
        float3 result = mix(live, fixedColor * mix(1.0f, light, 0.51f), 0.84f * mask);
        if (u.hasMouthDetail != 0 && x < 0.22f) {
            float top = (p.y - u.teeth.y) / 0.062f + 0.50f;
            float below = (p.y - lowerEdge) / 0.085f;
            float dx = 256.0f + (p.x - u.teeth.x) * 400.0f;
            float upperFine = lpDetail(atlas, s, float2(dx, 256.0f + 63.0f * saturate(top)));
            float lowerFine = lpDetail(atlas, s, float2(256.0f + p.x * 400.0f, 320.0f + 63.0f * saturate(below)));
            float coverage = smoothstep(-0.25f, 0.15f, top) * (1.0f - smoothstep(0.80f, 1.16f, top));
            // Avoid doubling the existing inter-incisor shadow in the pack.
            float seam = smoothstep(0.010f, 0.052f, x);
            float upper = clamp(upperFine, -0.054f, 0.060f) * mix(0.14f, 0.85f, seam);
            // The upper incisors shade the lower ones near contact. The
            // exposed edge catches light before the face of the tooth.
            float clearance = max(0.0f, lowerEdge - ref.z);
            float exposure = smoothstep(0.004f, 0.065f, clearance);
            float depth = smoothstep(-0.10f, 0.36f, below);
            float edge = depth * (1.0f - smoothstep(0.34f, 0.92f, below));
            float falloff = 1.0f - smoothstep(0.62f, 1.0f, below);
            float relief = mix(upper * coverage, lowerFine * 0.72f * depth * falloff, lower);
            float shade = 0.19f * (1.0f - exposure) + 0.17f * depth - 0.115f * edge;
            float3 transmitted = result * float3(0.73f, 1.0f, 1.16f) * shade;
            result += mask * (relief - lower * transmitted) * (1.0f - smoothstep(0.145f, 0.22f, x));
        }
        return saturate(result);
    }
    """
}
