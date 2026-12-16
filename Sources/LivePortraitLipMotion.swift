import simd

/// Align vowels and contacts in mouth widths before blending. Only poses
/// with nonzero weights need texture samples in the fragment shader.
struct LivePortraitLipMotion {
    var slices = SIMD4<UInt32>(repeating: LivePortraitLayout.neutralSlice)
    var blend = SIMD4<Float>.zero
    var contacts = SIMD4<Float>.zero
    var extra = SIMD4<Float>.zero
    var travel = SIMD4<Float>.zero
    var support = SIMD2<Float>.zero
    var openings = SIMD4<Float>.zero
    var registration = SIMD4<Float>.zero
    var extraRegistration = SIMD4<Float>.zero

    var vowelCorners = simd_float4x4(diagonal: .zero)
    var contactCorners = simd_float3x4(columns: (.zero, .zero, .zero))
    var extraCorners = simd_float3x4(columns: (.zero, .zero, .zero))

    init() {}

    init(amount: Float, shape: Float, voice: LivePortraitVoicePose?,
         calibration: LivePortraitLipCalibration, sealCorrection: Float) {
        let rounded = shape < 0
        let mix = min(1, abs(shape) * 1.25)
        let a = amount * 9.0
        let b = min(8, amount * (rounded ? 8.5 : 6.9))
        let other = rounded ? LivePortraitLayout.lipRoundBase : LivePortraitLayout.lipWideBase
        func pair(_ base: UInt32, _ position: Float, _ count: Int) -> SIMD2<UInt32> {
            let lo = min(Int(position), count - 1)
            let first = lo == 0 ? LivePortraitLayout.neutralSlice : base + UInt32(lo - 1)
            return SIMD2(first, base + UInt32(lo))
        }
        let ab = pair(LivePortraitLayout.lipOpenBase, a, 10)
        let cd = pair(other, b, 8)
        slices = SIMD4(ab.x, ab.y, cd.x, cd.y)
        blend = SIMD4(a - floor(a), b - min(floor(b), 7), mix * mix * (3 - 2 * mix), amount > 0 ? 1 : 0)
        guard let voice else { return }

        let open = calibration.travel(a, base: LivePortraitLayout.lipOpenBase)
        let shaped = calibration.travel(b, base: other)
        let a0 = open.x - blend.x * open.y
        let b0 = shaped.x - blend.y * shaped.y
        openings = SIMD4(a0, a0 + open.y, b0, b0 + shaped.y)
        let edge = open.x + (shaped.x - open.x) * blend.z
        let weight = voice.contacts(sealCorrection: sealCorrection, count: calibration.consonantCount)
        // Register each contributing corner to the same weighted position.
        // Store the two within-strip steps separately from the strip offsets.
        let first = calibration.corners(of: slices.x)
        let second = calibration.corners(of: slices.z)
        vowelCorners[2] = calibration.corners(of: slices.y) - first
        vowelCorners[3] = calibration.corners(of: slices.w) - second
        let plain = first + vowelCorners[2] * blend.x
        let shapedPose = second + vowelCorners[3] * blend.y
        let remaining = max(0, 1 - weight.sum())
        var target = (plain + (shapedPose - plain) * blend.z) * remaining
        var jaw = edge * remaining
        for i in 0..<calibration.consonantCount where weight[i] > 0 {
            let height = calibration.contact(i)
            jaw += height * weight[i]
            let corner = calibration.corners(of: UInt32(LivePortraitLayout.baseSlices + i))
            target += corner * weight[i]
            if i < 3 {
                contactCorners[i] = corner
                contacts[i] = weight[i]
                contacts.w = Float(LivePortraitLayout.baseSlices)
                registration[i] = height
            } else {
                extraCorners[i - 3] = corner
                extra[i - 3] = weight[i]
                extra.w = Float(LivePortraitLayout.legacyConsonantSlices)
                extraRegistration[i - 3] = height
            }
        }
        vowelCorners[0] = plain - target
        vowelCorners[1] = shapedPose - target
        for i in 0..<3 {
            contactCorners[i] -= target
            extraCorners[i] -= target
        }
        registration.w = edge
        // A seal still compresses before release. Curl the lower lip towards
        // the incisors for В/Ф while retaining an air channel for С/Ц.
        let pressure = 0.009 * weight[0] * voice.sealPressure
        let curl = 0.38 * weight[1] + 0.62 * voice.lipTension.x
        let tuck = 0.033 * curl + 0.006 * (weight[2] + weight[5])
        registration = (registration - jaw) * 0.78 + (pressure + tuck)
        extraRegistration = (extraRegistration - jaw) * 0.78 + (pressure + tuck)
        let lag = (voice.support.x * 0.24 - jaw) * 0.57
        let width = voice.support.y * (voice.support.y < 0 ? 0.022 : 0.019)
            + 0.017 * voice.lipTension.y
        support = SIMD2(min(0.054, max(-0.054, lag)), width)
        travel = SIMD4(open.y * 0.86, shaped.y * 0.86, max(0, jaw), open.x - shaped.x)
    }
}
