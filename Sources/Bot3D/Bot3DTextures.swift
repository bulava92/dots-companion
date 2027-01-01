import AppKit
import ImageIO
import SwiftUI

struct Face: View {
    let wink: Bool
    let blink: Bool
    let size: Double
    static let art = Bundle.main.url(forResource:"avatar",withExtension:"png").flatMap {NSImage(contentsOf:$0)}
    @ViewBuilder func eye(_ left:Bool,_ art:NSImage) -> some View {
        let closed = blink || (left && wink)
        let x = left ? 0.423 : 0.582
        let y = 0.586
        if closed {
            Image(nsImage:art).resizable().scaledToFit().frame(width:size,height:size)
                .offset(x:(0.5-x)*size,y:(0.5-y-0.080)*size)
                .frame(width:size*0.145,height:size*0.105).clipped()
                .position(x:size*x,y:size*y)
            Capsule()
                .fill(Color(red:0.12,green:0.06,blue:0.18))
                .frame(width:size*(left && wink ? 0.102 : 0.068),height:max(1.4,size*0.022))
                .rotationEffect(.degrees(left ? 8 : -8))
                .position(x:size*x,y:size*y+size*0.010)
        }
    }
    var body: some View {
        ZStack {
            if let art=Self.art {
                Image(nsImage:art).resizable().scaledToFit()
                eye(true,art);eye(false,art)
            } else {Circle().fill(.purple.gradient)}
        }.frame(width:size,height:size)
        .animation(.easeInOut(duration:blink ? 0.055 : 0.105),value:blink)
        .animation(.easeInOut(duration:0.125),value:wink)
        .accessibilityLabel(wink ? L("\(CompanionBranding.name()) подмигивает", "\(CompanionBranding.name()) winks") : CompanionBranding.name())
    }
}
enum BotAssets {
    static let folder = Bundle.main.resourceURL?.appendingPathComponent("BotAssets")
    private static func load(_ name: String) -> CGImage? {
        guard let url = folder?.appendingPathComponent(name),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        return img
    }
    static let body: CGImage? = load("body-hi.heic") ?? load("body-hi.png")
    static let neutral: CGImage? = load("neutral-hi.heic") ?? load("neutral-hi.png")
}

enum VisorMood: Hashable {
    case neutral(blink: Double, lookX: Double, lookY: Double, sly: Double)
    case wink(Double)
    case happy(Double)
    case sleepy(Double)
    case heart(Double)
    case music(Double)
    case scan(Double)
    case thinking(Double)
    case rainbow(Double)
}

enum BotSkin: String, CaseIterable {
    case obsidian, ceramic, copper, smoked
    static let key = "bot-skin"
    static func selected(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .obsidian
    }
    var title: String {
        switch self {
        case .obsidian: return LT("Обсидиан + Титан")
        case .ceramic: return LT("Матовая керамика")
        case .copper: return LT("Тёмная медь")
        case .smoked: return LT("Дымчатый прозрачный")
        }
    }
}

enum BotEyeColor: String, CaseIterable {
    case ice, amber, mint, lavender
    static let key = "bot-eye-color"
    static func selected(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .ice
    }
    var title: String {
        switch self {
        case .ice: return LT("Ледяной белый")
        case .amber: return LT("Янтарный")
        case .mint: return LT("Мятный")
        case .lavender: return LT("Лавандовый")
        }
    }
    var primaryCG: CGColor {
        switch self {
        case .ice: return CGColor(red: 0.90, green: 0.95, blue: 1.0, alpha: 1)
        case .amber: return CGColor(red: 1.0, green: 0.84, blue: 0.48, alpha: 1)
        case .mint: return CGColor(red: 0.62, green: 0.98, blue: 0.90, alpha: 1)
        case .lavender: return CGColor(red: 0.88, green: 0.78, blue: 1.0, alpha: 1)
        }
    }
    var glowCG: CGColor {
        switch self {
        case .ice: return CGColor(red: 0.72, green: 0.68, blue: 1.0, alpha: 0.9)
        case .amber: return CGColor(red: 1.0, green: 0.60, blue: 0.14, alpha: 0.95)
        case .mint: return CGColor(red: 0.24, green: 0.88, blue: 0.76, alpha: 0.95)
        case .lavender: return CGColor(red: 0.66, green: 0.44, blue: 1.0, alpha: 0.95)
        }
    }
    var swiftUIColor: Color {
        switch self {
        case .ice: return Color(red: 0.74, green: 0.88, blue: 1.0)
        case .amber: return Color(red: 1.0, green: 0.76, blue: 0.30)
        case .mint: return Color(red: 0.40, green: 0.95, blue: 0.80)
        case .lavender: return Color(red: 0.78, green: 0.66, blue: 1.0)
        }
    }
    func uiAccent(for scheme: ColorScheme) -> Color {
        guard scheme == .light else { return swiftUIColor }
        switch self {
        case .ice: return Color(red: 0.14, green: 0.44, blue: 0.86)
        case .amber: return Color(red: 0.78, green: 0.44, blue: 0.04)
        case .mint: return Color(red: 0.04, green: 0.56, blue: 0.46)
        case .lavender: return Color(red: 0.48, green: 0.28, blue: 0.82)
        }
    }
}

enum Bot3DProp: Hashable {
    case none
    case comet(t: Double, amount: Double)
    case coffee(t: Double, amount: Double)
    case skillet(t: Double, amount: Double)
}

struct Bot3DPose: Hashable {
    var mood: VisorMood
    var skin: BotSkin = .obsidian
    var eyeColor: BotEyeColor = .ice
    var prop: Bot3DProp = .none
    var visorLabel: String? = nil
    var ringAlert: Bool = false
    var yaw: Double = 0
    var pitch: Double = 0
    var roll: Double = 0
    var scaleX: Double = 1
    var scaleY: Double = 1
    var scaleZ: Double = 1
    var dx: Double = 0
    var dy: Double = 0
    var workingGlow: Double = 0
    var nightDim: Bool = false
    var earL: Double = 0
    var earR: Double = 0
    var armL: Double = 0
    var armR: Double = 0
}

enum Bot3DTextures {
    static let studioEnv: CGImage = {
        let w = 256, h = 128
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Dark studio gradient
        let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                              colors: [CGColor(red: 0.14, green: 0.16, blue: 0.22, alpha: 1),
                                       CGColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1)] as CFArray,
                              locations: [0, 1])!
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: CGFloat(h)), end: CGPoint(x: 0, y: 0), options: [])
        let drawSoftbox: (CGPoint, CGFloat, CGFloat, CGColor, CGColor) -> Void = { center, rx, ry, inner, outer in
            ctx.saveGState()
            ctx.translateBy(x: center.x, y: center.y)
            ctx.scaleBy(x: 1.0, y: ry / rx)
            if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  colors: [inner, outer] as CFArray, locations: [0, 1]) {
                ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: rx, options: [])
            }
            ctx.restoreGState()
        }
        // Soft radial studio softboxes (no hard white edges that alias into dotted rim lines on thin ears)
        drawSoftbox(CGPoint(x: 73, y: 96), 46, 20,
                    CGColor(red: 0.92, green: 0.95, blue: 1.0, alpha: 0.80),
                    CGColor(red: 0.92, green: 0.95, blue: 1.0, alpha: 0))
        drawSoftbox(CGPoint(x: 195, y: 85), 40, 16,
                    CGColor(red: 0.72, green: 0.84, blue: 1.0, alpha: 0.65),
                    CGColor(red: 0.72, green: 0.84, blue: 1.0, alpha: 0))
        drawSoftbox(CGPoint(x: 128, y: 24), 56, 16,
                    CGColor(red: 0.55, green: 0.48, blue: 0.75, alpha: 0.30),
                    CGColor(red: 0.55, green: 0.48, blue: 0.75, alpha: 0))
        return ctx.makeImage()!
    }()

    static func visor(mood: VisorMood, eyeColor: BotEyeColor = .ice, label: String? = nil, customVisor: CustomPetVisor? = nil, includeBlush: Bool = true) -> CGImage {
        let w: CGFloat = 256, h: CGFloat = 192
        let texScale: CGFloat = 1
        let ctx = CGContext(data: nil, width: Int(w * texScale), height: Int(h * texScale), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Flip to top-left origin for visor drawing
        ctx.translateBy(x: 0, y: h * texScale)
        ctx.scaleBy(x: texScale, y: -texScale)

        let effectiveVisor = customVisor ?? CustomPetStore.currentOverride?.visor
        let eyeCol: CGColor = effectiveVisor.flatMap({ NSColor(hexString: $0.eyeColor)?.cgColor }) ?? eyeColor.primaryCG
        let glowCol: CGColor = effectiveVisor.flatMap({ NSColor(hexString: $0.eyeGlow)?.cgColor }) ?? eyeColor.glowCG
        let showBlush = includeBlush && (effectiveVisor?.blush ?? false)
        let eyeStyle = effectiveVisor?.eyeStyle ?? .led

        func drawPill(cx: CGFloat, cy: CGFloat, pw: CGFloat, ph: CGFloat, color: CGColor = eyeCol, glow: CGColor = glowCol, topCut: CGFloat = 0) {
            let ah = max(5, ph)
            let rect = CGRect(x: cx - pw / 2, y: cy - ah / 2 + topCut, width: pw, height: max(5, ah - topCut))
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 15, color: glow)
            ctx.setFillColor(color)
            if ah > 14 && eyeStyle == .dots {
                let d = min(rect.width * 1.12, rect.height * 0.94)
                let er = CGRect(x: cx - d / 2, y: rect.midY - d / 2, width: d, height: d)
                ctx.fillEllipse(in: er)
                // Kawaii dual specular catchlights
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.90))
                let sp1 = d * 0.28
                ctx.fillEllipse(in: CGRect(x: er.minX + d * 0.18, y: er.minY + d * 0.16, width: sp1, height: sp1))
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.55))
                let sp2 = d * 0.14
                ctx.fillEllipse(in: CGRect(x: er.maxX - d * 0.30, y: er.maxY - d * 0.30, width: sp2, height: sp2))
            } else if ah > 14 && eyeStyle == .cat {
                let side: CGFloat = cx < w * 0.5 ? -1 : 1
                ctx.translateBy(x: cx, y: rect.midY)
                ctx.rotate(by: side * 0.22)
                let rx = rect.width * 0.72
                let ry = rect.height * 0.54
                // Expressive slanted feline eye with sharp outer corner
                ctx.beginPath()
                ctx.move(to: CGPoint(x: -rx * 0.95, y: ry * 0.18))
                ctx.addCurve(
                    to: CGPoint(x: rx * 1.12, y: -ry * 0.26),
                    control1: CGPoint(x: -rx * 0.35, y: -ry * 1.12),
                    control2: CGPoint(x: rx * 0.48, y: -ry * 1.08)
                )
                ctx.addCurve(
                    to: CGPoint(x: -rx * 0.95, y: ry * 0.18),
                    control1: CGPoint(x: rx * 0.52, y: ry * 0.88),
                    control2: CGPoint(x: -rx * 0.35, y: ry * 0.82)
                )
                ctx.closePath()
                ctx.fillPath()
                // Crisp dark vertical feline slit pupil + bright catchlight sparkle
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
                ctx.setFillColor(CGColor(red: 0.04, green: 0.04, blue: 0.07, alpha: 0.86))
                let sw = rx * 0.28
                let sh = ry * 1.08
                ctx.beginPath()
                ctx.move(to: CGPoint(x: 0, y: -sh * 0.52))
                ctx.addQuadCurve(to: CGPoint(x: 0, y: sh * 0.52), control: CGPoint(x: sw, y: 0))
                ctx.addQuadCurve(to: CGPoint(x: 0, y: -sh * 0.52), control: CGPoint(x: -sw, y: 0))
                ctx.closePath()
                ctx.fillPath()
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.92))
                ctx.fillEllipse(in: CGRect(x: -rx * 0.38, y: -ry * 0.44, width: rx * 0.28, height: ry * 0.32))
            } else if ah > 14 && eyeStyle == .star {
                let r = min(rect.width * 1.15, rect.height * 0.88) * 0.64
                ctx.translateBy(x: cx, y: rect.midY)
                // Crisp radiant 4-point concave sparkle star
                ctx.beginPath()
                ctx.move(to: CGPoint(x: 0, y: -r))
                ctx.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: r * 0.20, y: -r * 0.20))
                ctx.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: r * 0.20, y: r * 0.20))
                ctx.addQuadCurve(to: CGPoint(x: -r, y: 0), control: CGPoint(x: -r * 0.20, y: r * 0.20))
                ctx.addQuadCurve(to: CGPoint(x: 0, y: -r), control: CGPoint(x: -r * 0.20, y: -r * 0.20))
                ctx.closePath()
                ctx.fillPath()
                // Bright white inner star core + tiny companion twinkle
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
                let cr = r * 0.34
                ctx.fillEllipse(in: CGRect(x: -cr / 2, y: -cr / 2, width: cr, height: cr))
                let sr = r * 0.22
                ctx.fillEllipse(in: CGRect(x: r * 0.62, y: -r * 0.78, width: sr, height: sr))
            } else {
                let cr = min(rect.width, rect.height) * 0.48
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: cr, cornerHeight: cr, transform: nil))
                ctx.fillPath()
                // Subtle OLED bright inner core sheen
                if ah > 22 {
                    ctx.setShadow(offset: .zero, blur: 0, color: nil)
                    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
                    let hiRect = CGRect(
                        x: rect.minX + rect.width * 0.20,
                        y: rect.minY + rect.height * 0.12,
                        width: rect.width * 0.34,
                        height: rect.height * 0.36
                    )
                    let hcr = min(hiRect.width, hiRect.height) * 0.48
                    ctx.addPath(CGPath(roundedRect: hiRect, cornerWidth: hcr, cornerHeight: hcr, transform: nil))
                    ctx.fillPath()
                }
            }
            ctx.restoreGState()
        }

        func drawHappyArc(cx: CGFloat, cy: CGFloat, aw: CGFloat, ah: CGFloat, color: CGColor = eyeCol, glow: CGColor = CGColor(red: 0.58, green: 0.96, blue: 0.92, alpha: 0.95)) {
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 13, color: glow)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(11)
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx - aw * 0.52, y: cy + ah * 0.16))
            ctx.addQuadCurve(to: CGPoint(x: cx + aw * 0.52, y: cy + ah * 0.16),
                             control: CGPoint(x: cx, y: cy - ah * 0.72))
            ctx.strokePath()
            ctx.restoreGState()
        }

        func drawWinkChevron(cx: CGFloat, cy: CGFloat, aw: CGFloat, ah: CGFloat) {
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 13, color: glowCol)
            ctx.setStrokeColor(eyeCol)
            ctx.setLineWidth(10)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx - aw * 0.46, y: cy - ah * 0.32))
            ctx.addQuadCurve(to: CGPoint(x: cx + aw * 0.42, y: cy), control: CGPoint(x: cx + aw * 0.12, y: cy - ah * 0.14))
            ctx.addQuadCurve(to: CGPoint(x: cx - aw * 0.46, y: cy + ah * 0.32), control: CGPoint(x: cx + aw * 0.12, y: cy + ah * 0.14))
            ctx.strokePath()
            ctx.restoreGState()
        }

        func drawHeart(cx: CGFloat, cy: CGFloat, r: CGFloat, color: CGColor) {
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 15, color: color)
            ctx.setFillColor(color)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx, y: cy + r * 0.85))
            ctx.addCurve(to: CGPoint(x: cx - r, y: cy - r * 0.15),
                         control1: CGPoint(x: cx - r * 0.85, y: cy + r * 0.45),
                         control2: CGPoint(x: cx - r, y: cy + r * 0.15))
            ctx.addCurve(to: CGPoint(x: cx, y: cy - r * 0.32),
                         control1: CGPoint(x: cx - r, y: cy - r * 0.85),
                         control2: CGPoint(x: cx - r * 0.15, y: cy - r * 0.85))
            ctx.addCurve(to: CGPoint(x: cx + r, y: cy - r * 0.15),
                         control1: CGPoint(x: cx + r * 0.15, y: cy - r * 0.85),
                         control2: CGPoint(x: cx + r, y: cy - r * 0.85))
            ctx.addCurve(to: CGPoint(x: cx, y: cy + r * 0.85),
                         control1: CGPoint(x: cx + r, y: cy + r * 0.15),
                         control2: CGPoint(x: cx + r * 0.85, y: cy + r * 0.45))
            ctx.closePath()
            ctx.fillPath()
            ctx.restoreGState()
        }

        let lx: CGFloat = 86, rx: CGFloat = 170, ey: CGFloat = 96
        let pw: CGFloat = 34, ph: CGFloat = 60

        switch mood {
        case .neutral(let blink, let lookX, let lookY, let sly):
            let dx = CGFloat(lookX) * 20, dy = CGFloat(lookY) * 14
            let open = CGFloat(max(0.08, 1.0 - blink * 0.92))
            drawPill(cx: lx + dx, cy: ey + dy, pw: pw, ph: ph * open)
            drawPill(cx: rx + dx, cy: ey + dy + CGFloat(sly) * 3, pw: pw, ph: ph * open, topCut: CGFloat(sly) * ph * 0.24 * open)

        case .wink(let a):
            let f = CGFloat(a)
            drawPill(cx: lx, cy: ey, pw: pw * (1 + 0.06 * f), ph: ph * (1 + 0.06 * f))
            if a > 0.35 {
                drawWinkChevron(cx: rx, cy: ey, aw: pw * 1.2, ah: ph * 0.72)
            } else {
                drawPill(cx: rx, cy: ey, pw: pw, ph: ph * max(0.14, 1 - f * 2.4))
            }

        case .happy(let a):
            let f = CGFloat(a)
            if a > 0.25 {
                drawHappyArc(cx: lx, cy: ey, aw: pw * 1.4, ah: ph * 0.78 * f)
                drawHappyArc(cx: rx, cy: ey, aw: pw * 1.4, ah: ph * 0.78 * f)
            } else {
                drawPill(cx: lx, cy: ey, pw: pw, ph: ph * (1 - f * 2.2))
                drawPill(cx: rx, cy: ey, pw: pw, ph: ph * (1 - f * 2.2))
            }

        case .sleepy(let a):
            let f = CGFloat(a)
            let open = max(0.10, 1.0 - f * 0.90)
            let dim = CGColor(red: 0.84, green: 0.88, blue: 1.0, alpha: 1.0 - f * 0.35)
            drawPill(cx: lx, cy: ey + f * 10, pw: pw * (1 + 0.16 * f), ph: ph * open, color: dim)
            drawPill(cx: rx, cy: ey + f * 10, pw: pw * (1 + 0.16 * f), ph: ph * open, color: dim)

        case .heart(let a):
            let pink = CGColor(red: 1.0, green: 0.48, blue: 0.76, alpha: CGFloat(max(0.3, a)))
            let r = CGFloat(24 + 5 * sin(a * .pi))
            drawHeart(cx: lx, cy: ey, r: r, color: pink)
            drawHeart(cx: rx, cy: ey, r: r, color: pink)

        case .music(let t):
            let bars = 5
            let totalW: CGFloat = 152
            let barW = totalW / CGFloat(bars * 2 - 1)
            let startX = w / 2 - totalW / 2
            let cols: [CGColor] = [
                CGColor(red: 0.14, green: 0.96, blue: 0.74, alpha: 1),
                CGColor(red: 0.16, green: 0.78, blue: 1.0, alpha: 1),
                CGColor(red: 0.64, green: 0.38, blue: 1.0, alpha: 1),
                CGColor(red: 1.0, green: 0.24, blue: 0.68, alpha: 1),
                CGColor(red: 0.14, green: 0.96, blue: 0.74, alpha: 1)
            ]
            for i in 0..<bars {
                let wave = CGFloat(0.24 + 0.76 * abs(sin(t * 7.5 + Double(i) * 0.95)))
                let bh = 74 * wave
                let bx = startX + CGFloat(i) * barW * 2
                let rect = CGRect(x: bx, y: ey + 34 - bh, width: barW, height: bh)
                ctx.saveGState()
                ctx.setShadow(offset: .zero, blur: 12, color: cols[i])
                ctx.setFillColor(cols[i])
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil))
                ctx.fillPath()
                ctx.restoreGState()
            }

        case .scan(let t):
            let cyan = CGColor(red: 0.45, green: 0.95, blue: 1.0, alpha: 1)
            let sweep = CGFloat(sin(t * 2 * .pi))
            drawPill(cx: lx + sweep * 14, cy: ey, pw: pw * 0.90, ph: ph * 0.62, color: cyan, glow: cyan)
            drawPill(cx: rx + sweep * 14, cy: ey, pw: pw * 0.90, ph: ph * 0.62, color: cyan, glow: cyan)
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 14, color: cyan)
            ctx.setFillColor(CGColor(red: 0.45, green: 0.95, blue: 1.0, alpha: 0.44))
            let bar = CGPath(roundedRect: CGRect(x: w / 2 + sweep * 74 - 2, y: 28, width: 4, height: 136), cornerWidth: 2, cornerHeight: 2, transform: nil)
            ctx.addPath(bar)
            ctx.fillPath()
            ctx.restoreGState()

        case .thinking(let t):
            drawPill(cx: lx + 16, cy: ey - 14, pw: pw * 0.92, ph: ph * 0.88)
            drawPill(cx: rx + 16, cy: ey - 14, pw: pw * 0.92, ph: ph * 0.88, topCut: ph * 0.16)
            for i in 0..<3 {
                let pulse = CGFloat(0.28 + 0.72 * max(0, sin(t * 6.0 - Double(i) * 1.1)))
                ctx.saveGState()
                ctx.setFillColor(CGColor(red: 0.78, green: 0.72, blue: 1.0, alpha: pulse))
                let r: CGFloat = 7
                ctx.fillEllipse(in: CGRect(x: 98 + CGFloat(i) * 30 - r, y: 152 - r, width: r * 2, height: r * 2))
                ctx.restoreGState()
            }

        case .rainbow(let t):
            let h1 = CGFloat(t.truncatingRemainder(dividingBy: 1.0))
            let h2 = CGFloat((t + 0.28).truncatingRemainder(dividingBy: 1.0))
            let c1 = NSColor(hue: h1, saturation: 0.55, brightness: 1.0, alpha: 1).cgColor
            let c2 = NSColor(hue: h2, saturation: 0.55, brightness: 1.0, alpha: 1).cgColor
            drawPill(cx: lx, cy: ey, pw: pw, ph: ph * 0.95, color: c1, glow: c1)
            drawPill(cx: rx, cy: ey, pw: pw, ph: ph * 0.95, color: c2, glow: c2)
        }

        if let label, !label.isEmpty {
            // Draw crisp glowing digital readout (e.g. Pomodoro "24:59" or "MIC") at bottom of visor
            ctx.saveGState()
            ctx.translateBy(x: 0, y: h)
            ctx.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            let isAlert = label == "MIC" || label == "LOW" || label == "MUTE"
            let textColor = isAlert
                ? NSColor(red: 1.0, green: 0.42, blue: 0.36, alpha: 0.96)
                : NSColor(cgColor: eyeCol) ?? .white
            let shadow = NSShadow()
            shadow.shadowBlurRadius = 6
            shadow.shadowColor = isAlert ? NSColor.red.withAlphaComponent(0.7) : NSColor(cgColor: glowCol)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 28, weight: .bold),
                .foregroundColor: textColor,
                .shadow: shadow
            ]
            let str = NSAttributedString(string: label, attributes: attrs)
            let sz = str.size()
            str.draw(at: NSPoint(x: (w - sz.width) / 2, y: 20))
            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()
        }
        if showBlush {
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            if let blushGrad = CGGradient(
                colorsSpace: cs,
                colors: [
                    CGColor(red: 1.0, green: 0.44, blue: 0.72, alpha: 0.58),
                    CGColor(red: 1.0, green: 0.44, blue: 0.72, alpha: 0.18),
                    CGColor(red: 1.0, green: 0.44, blue: 0.72, alpha: 0.0)
                ] as CFArray,
                locations: [0.0, 0.55, 1.0]
            ) {
                for bx in [CGFloat(56), w - CGFloat(56)] {
                    ctx.saveGState()
                    ctx.translateBy(x: bx, y: 128)
                    ctx.scaleBy(x: 1.55, y: 0.78)
                    ctx.drawRadialGradient(
                        blushGrad,
                        startCenter: .zero,
                        startRadius: 0,
                        endCenter: .zero,
                        endRadius: 17,
                        options: []
                    )
                    ctx.restoreGState()
                }
            }
        }
        return ctx.makeImage()!
    }
}

