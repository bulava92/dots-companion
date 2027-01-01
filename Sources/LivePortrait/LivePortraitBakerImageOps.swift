import AppKit
import CoreImage
import Vision
import simd

extension LivePortraitBaker {
    // MARK: - Image, Mask & Bokeh Processing

    static func makeRGB512CGImage(_ bytes: [UInt8], interpolate: Bool = false) -> CGImage? {
        guard let prov = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 512 * 4,
            space: livePortraitSRGB,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: prov, decode: nil, shouldInterpolate: interpolate, intent: .defaultIntent
        )
    }

    static func saveThumbnail(rgba512: [UInt8], to url: URL) {
        guard let cg = makeRGB512CGImage(rgba512, interpolate: true),
              let ctx = CGContext(data: nil, width: 160, height: 160, bitsPerComponent: 8, bytesPerRow: 160 * 4,
                                  space: livePortraitSRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 160, height: 160))
        if let small = ctx.makeImage(),
           let png = NSBitmapImageRep(cgImage: small).representation(using: .png, properties: [:]) {
            try? png.write(to: url, options: .atomic)
        }
    }

    static func computeRimColor(fromRGBA b: [UInt8]) -> SIMD4<Float> {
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

    static func buildHairMaskBytes(neutralRGBA b: [UInt8]) -> [UInt8] {
        var eyeMid = SIMD2<Float>(128, 96)
        var eyeSpan: Float = 44
        var eyeTilt: Float = 0
        var chinY: Float = 166
        var faceLeft: Float = 84, faceRight: Float = 172

        if let cg = makeRGB512CGImage(b) {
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

    static func faceYCbCrStats(
        rgba512 b: [UInt8], maskRGBA512 mask: [UInt8], eyes: LivePortraitEyePoseBox
    ) -> (yMean: Float, yStd: Float, cbMean: Float, crMean: Float)? {
        let mid = (eyes.leftCenter + eyes.rightCenter) * 0.5, sp = max(0.08, simd_length(eyes.rightCenter - eyes.leftCenter)) * 512.0
        let cx = max(40, min(472, Int(round(mid.x * 512.0)))), cy = max(40, min(472, Int(round(mid.y * 512.0))))
        let xMin = max(0, cx - Int(sp * 1.15)), xMax = min(512, cx + Int(sp * 1.15))
        let yMin = max(0, cy - Int(sp * 0.65)), yMax = min(512, cy + Int(sp * 1.65))
        var sy = 0.0, s2y = 0.0, scb = 0.0, scr = 0.0, n = 0.0
        for y in stride(from: yMin, to: yMax, by: 2) {
            for x in stride(from: xMin, to: xMax, by: 2) {
                let p = (y * 512 + x) * 4
                guard mask[p + 3] > 200 else { continue }
                let r = Double(b[p]) / 255.0, g = Double(b[p + 1]) / 255.0, bl = Double(b[p + 2]) / 255.0
                let lum = 0.299 * r + 0.587 * g + 0.114 * bl
                sy += lum; s2y += lum * lum; scb += -0.168736 * r - 0.331264 * g + 0.5 * bl; scr += 0.5 * r - 0.418688 * g - 0.081312 * bl; n += 1
            }
        }
        guard n > 0 else { return nil }
        let my = sy / n
        return (Float(my), Float(sqrt(max(1e-4, s2y / n - my * my))), Float(scb / n), Float(scr / n))
    }

    static func applyYCbCrCalibration(_ bytes: inout [UInt8], yGain: Float, yBias: Float, cbBias: Float, crBias: Float) {
        let dGain = yGain - 1.0
        let offR = (yBias + 1.402 * crBias) * 255.0 + 0.5
        let offG = (yBias - 0.344136 * cbBias - 0.714136 * crBias) * 255.0 + 0.5
        let offB = (yBias + 1.772 * cbBias) * 255.0 + 0.5
        for i in 0..<(512 * 512) {
            let p = i * 4
            let r = Float(bytes[p]), g = Float(bytes[p + 1]), b = Float(bytes[p + 2])
            let dy = dGain * (0.299 * r + 0.587 * g + 0.114 * b)
            bytes[p]     = UInt8(min(255, max(0, Int(r + dy + offR))))
            bytes[p + 1] = UInt8(min(255, max(0, Int(g + dy + offG))))
            bytes[p + 2] = UInt8(min(255, max(0, Int(b + dy + offB))))
        }
    }

    static func measureFaceHalvesSharpness(_ b: [UInt8], eyes: LivePortraitEyePoseBox) -> (left: Double, right: Double) {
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

    static func restoreLuminanceDetailAdaptive(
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
            colFine[x] = b * 0.56
            colMed[x] = b * 0.23
        }
        let cap: Float = 0.055
        for y in 0..<512 {
            let row = y * 512
            for x in 0..<512 {
                let i = row + x
                let raw = (lum[i] - bFine[i]) * colFine[x] + (bFine[i] - bMed[i]) * colMed[x]
                let boost = cap * tanh(raw / cap) * 255.0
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

    static func downsampleAlpha256(rgba512 b: [UInt8]) -> [UInt8] {
        let dim = LivePortraitPackIO.fgMaskDim
        var out = [UInt8](repeating: 255, count: dim * dim)
        for y in 0..<dim {
            let row0 = (y * 2) * 512, row1 = row0 + 512
            for x in 0..<dim {
                let sx = x * 2
                let sum = Int(b[(row0 + sx) * 4 + 3]) + Int(b[(row0 + sx + 1) * 4 + 3])
                    + Int(b[(row1 + sx) * 4 + 3]) + Int(b[(row1 + sx + 1) * 4 + 3])
                out[y * dim + x] = UInt8((sum + 2) >> 2)
            }
        }
        return out
    }

    static func embedForegroundAlpha(_ bytes: inout [UInt8]) {
        guard let cg = makeRGB512CGImage(bytes) else { return }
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
                                  space: livePortraitSRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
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
                            space: livePortraitSRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(source512, in: CGRect(x: 0, y: 0, width: 256, height: 256))
        return (ctx.makeImage()!, rgba512)
    }

    private static func applyStudioPortraitBokeh(rgba512 input: [UInt8]) -> CGImage? {
        var withAlpha = input
        embedForegroundAlpha(&withAlpha)
        // Build diffused clean background first so dark hair/shoulders never bleed halos into the bokeh blur!
        let cleanBg = buildCleanBackgroundPlate(neutralRGBA: withAlpha)
        guard let srcCG = makeRGB512CGImage(input),
              let bgCG = makeRGB512CGImage(cleanBg) else {
            return nil
        }
        // Clean semi-transparent hair-fringe matte so sharp background lines (window frames/tiles) never leak past hair!
        var rawMask = [Float](repeating: 0, count: 512 * 512)
        for i in 0..<(512 * 512) { rawMask[i] = Float(withAlpha[i * 4 + 3]) / 255.0 }
        // Vision cuts hair strands with a jagged edge. Smooth the matte before thresholding.
        for _ in 0..<3 {
            var horizontal = rawMask
            for y in 0..<512 {
                for x in 0..<512 {
                    var sum: Float = 0, n: Float = 0
                    for xx in max(0, x - 4)...min(511, x + 4) { sum += rawMask[y * 512 + xx]; n += 1 }
                    horizontal[y * 512 + x] = sum / n
                }
            }
            for y in 0..<512 {
                for x in 0..<512 {
                    var sum: Float = 0, n: Float = 0
                    for yy in max(0, y - 4)...min(511, y + 4) { sum += horizontal[yy * 512 + x]; n += 1 }
                    rawMask[y * 512 + x] = sum / n
                }
            }
        }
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
                let u = min(1.0, max(0.0, (a - 0.03) / (0.30 - 0.03)))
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

}
