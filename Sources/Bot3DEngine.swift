import AppKit
import SwiftUI
import Darwin
import Combine
import ImageIO
import ServiceManagement
import QuartzCore
import CoreAudio
import Carbon.HIToolbox
import SceneKit
import IOKit.ps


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
        .accessibilityLabel(wink ? "\(CompanionBranding.name()) подмигивает" : CompanionBranding.name())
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

struct VisorOverlay: View {
    let mood: VisorMood
    let size: Double
    let workingGlow: Double
    var body: some View {
        Canvas { ctx, extent in
            let w = extent.width, h = extent.height
            let eyeCol = Color(red: 0.90, green: 0.94, blue: 1.0)
            let glowCol = Color(red: 0.76, green: 0.70, blue: 1.0)

            // Subtle amber pulse over the top ring when working
            if workingGlow > 0.01 {
                var ring = ctx
                ring.opacity = workingGlow * 0.85
                ring.addFilter(.shadow(color: .orange.opacity(0.9), radius: max(2, size * 0.045)))
                let rRect = CGRect(x: w * 0.483, y: h * 0.114, width: w * 0.034, height: h * 0.020)
                ring.stroke(Path(ellipseIn: rRect), with: .color(Color(red: 1.0, green: 0.78, blue: 0.28)), lineWidth: max(1.1, size * 0.014))
            }

            // Clip eyes cleanly inside the curved visor interior
            var vCtx = ctx
            let visorRect = CGRect(x: w * 0.23, y: h * 0.20, width: w * 0.54, height: h * 0.37)
            vCtx.clip(to: Path(roundedRect: visorRect, cornerRadius: w * 0.20))

            func drawPill(cx: Double, cy: Double, pw: Double, ph: Double, color: Color = eyeCol, glow: Color = glowCol, tilt: Double = 0, topCut: Double = 0) {
                let actualH = max(size * 0.016, ph)
                var layer = vCtx
                layer.translateBy(x: cx, y: cy)
                if tilt != 0 { layer.rotate(by: .degrees(tilt)) }
                layer.addFilter(.shadow(color: glow.opacity(0.65), radius: max(2.2, size * 0.045)))
                let rect = CGRect(x: -pw / 2, y: -actualH / 2 + topCut, width: pw, height: max(size * 0.016, actualH - topCut))
                let cr = min(rect.width, rect.height) * 0.48
                layer.fill(Path(roundedRect: rect, cornerRadius: cr), with: .color(color))
            }

            func drawHappyArc(cx: Double, cy: Double, aw: Double, ah: Double, color: Color = eyeCol, glow: Color = glowCol) {
                var p = Path()
                p.move(to: CGPoint(x: cx - aw * 0.52, y: cy + ah * 0.18))
                p.addQuadCurve(to: CGPoint(x: cx + aw * 0.52, y: cy + ah * 0.18),
                               control: CGPoint(x: cx, y: cy - ah * 0.72))
                var layer = vCtx
                layer.addFilter(.shadow(color: glow.opacity(0.70), radius: max(2.2, size * 0.042)))
                layer.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: max(2.0, size * 0.032), lineCap: .round))
            }

            func drawWinkChevron(cx: Double, cy: Double, aw: Double, ah: Double) {
                var p = Path()
                p.move(to: CGPoint(x: cx - aw * 0.48, y: cy - ah * 0.34))
                p.addQuadCurve(to: CGPoint(x: cx + aw * 0.42, y: cy), control: CGPoint(x: cx + aw * 0.12, y: cy - ah * 0.16))
                p.addQuadCurve(to: CGPoint(x: cx - aw * 0.48, y: cy + ah * 0.34), control: CGPoint(x: cx + aw * 0.12, y: cy + ah * 0.16))
                var layer = vCtx
                layer.addFilter(.shadow(color: glowCol.opacity(0.70), radius: max(2.2, size * 0.042)))
                layer.stroke(p, with: .color(eyeCol), style: StrokeStyle(lineWidth: max(2.0, size * 0.030), lineCap: .round, lineJoin: .round))
            }

            let lx = w * 0.412, rx = w * 0.596, ey = h * 0.398
            let pw = w * 0.078, ph = h * 0.132

            switch mood {
            case .neutral(let blink, let lookX, let lookY, let sly):
                let dx = lookX * w * 0.055, dy = lookY * h * 0.040
                let open = max(0.08, 1.0 - blink * 0.92)
                drawPill(cx: lx + dx, cy: ey + dy, pw: pw, ph: ph * open)
                drawPill(cx: rx + dx, cy: ey + dy + sly * h * 0.008, pw: pw, ph: ph * open, topCut: sly * ph * 0.24 * open)

            case .wink(let a):
                drawPill(cx: lx, cy: ey, pw: pw * (1 + 0.06 * a), ph: ph * (1 + 0.05 * a))
                if a > 0.35 {
                    drawWinkChevron(cx: rx, cy: ey, aw: pw * 1.15, ah: ph * 0.72)
                } else {
                    drawPill(cx: rx, cy: ey, pw: pw, ph: ph * max(0.14, 1 - a * 2.4))
                }

            case .happy(let a):
                let mintGlow = Color(red: 0.64, green: 0.94, blue: 0.92)
                if a > 0.25 {
                    drawHappyArc(cx: lx, cy: ey, aw: pw * 1.35, ah: ph * 0.75 * a, color: eyeCol, glow: mintGlow)
                    drawHappyArc(cx: rx, cy: ey, aw: pw * 1.35, ah: ph * 0.75 * a, color: eyeCol, glow: mintGlow)
                } else {
                    drawPill(cx: lx, cy: ey, pw: pw, ph: ph * (1 - a * 2.2))
                    drawPill(cx: rx, cy: ey, pw: pw, ph: ph * (1 - a * 2.2))
                }

            case .sleepy(let a):
                let open = max(0.10, 1.0 - a * 0.90)
                let dim = eyeCol.opacity(1.0 - a * 0.35)
                drawPill(cx: lx, cy: ey + a * h * 0.025, pw: pw * (1 + 0.14 * a), ph: ph * open, color: dim)
                drawPill(cx: rx, cy: ey + a * h * 0.025, pw: pw * (1 + 0.14 * a), ph: ph * open, color: dim)

            case .heart(let a):
                let pink = Color(red: 1.0, green: 0.56, blue: 0.80)
                let side = max(6, size * (0.115 + 0.025 * sin(a * .pi)))
                for x in [lx, rx] {
                    var layer = vCtx
                    layer.opacity = max(0.25, a)
                    layer.addFilter(.shadow(color: pink.opacity(0.75), radius: max(2.5, size * 0.05)))
                    var sym = layer.resolve(Image(systemName: "heart.fill"))
                    sym.shading = .color(pink)
                    layer.draw(sym, in: CGRect(x: x - side / 2, y: ey - side / 2, width: side, height: side))
                }

            case .music(let t):
                let bars = 5
                let totalW = w * 0.36
                let barW = totalW / Double(bars * 2 - 1)
                let startX = w * 0.50 - totalW / 2
                let colors: [Color] = [.mint, .cyan, Color(red: 0.80, green: 0.72, blue: 1.0), .pink, .mint]
                for i in 0..<bars {
                    let wave = 0.25 + 0.75 * abs(sin(t * 7.5 + Double(i) * 0.95))
                    let bh = h * 0.16 * wave
                    let bx = startX + Double(i) * barW * 2
                    var layer = vCtx
                    layer.addFilter(.shadow(color: colors[i].opacity(0.65), radius: max(2, size * 0.035)))
                    layer.fill(Path(roundedRect: CGRect(x: bx, y: ey + h * 0.07 - bh, width: barW, height: bh), cornerRadius: barW / 2),
                               with: .color(colors[i]))
                }

            case .scan(let t):
                let cyan = Color(red: 0.55, green: 0.95, blue: 1.0)
                let sweep = sin(t * 2 * .pi * 1.4)
                let dx = sweep * w * 0.045
                drawPill(cx: lx + dx, cy: ey, pw: pw * 0.92, ph: ph * 0.62, color: cyan, glow: cyan)
                drawPill(cx: rx + dx, cy: ey, pw: pw * 0.92, ph: ph * 0.62, color: cyan, glow: cyan)
                // Sleek scanner beam
                let bx = w * (0.50 + sweep * 0.20)
                var beam = vCtx
                beam.opacity = 0.45
                beam.addFilter(.shadow(color: cyan, radius: max(2, size * 0.04)))
                beam.fill(Path(roundedRect: CGRect(x: bx - 1.2, y: h * 0.24, width: 2.4, height: h * 0.29), cornerRadius: 1.2), with: .color(cyan))

            case .thinking(let t):
                let dx = w * 0.042, dy = -h * 0.032
                drawPill(cx: lx + dx, cy: ey + dy, pw: pw * 0.92, ph: ph * 0.88)
                drawPill(cx: rx + dx, cy: ey + dy, pw: pw * 0.92, ph: ph * 0.88, topCut: ph * 0.16)
                for i in 0..<3 {
                    let pulse = 0.3 + 0.7 * max(0, sin(t * 6.0 - Double(i) * 1.1))
                    let r = max(1.3, size * 0.017)
                    var dot = vCtx
                    dot.opacity = pulse
                    dot.fill(Path(ellipseIn: CGRect(x: w * (0.43 + Double(i) * 0.07) - r, y: h * 0.50 - r, width: r * 2, height: r * 2)),
                             with: .color(glowCol))
                }

            case .rainbow(let t):
                let hue = t.truncatingRemainder(dividingBy: 1.0)
                let c1 = Color(hue: hue, saturation: 0.55, brightness: 1.0)
                let c2 = Color(hue: (hue + 0.25).truncatingRemainder(dividingBy: 1.0), saturation: 0.55, brightness: 1.0)
                drawPill(cx: lx, cy: ey, pw: pw, ph: ph * 0.95, color: c1, glow: c1)
                drawPill(cx: rx, cy: ey, pw: pw, ph: ph * 0.95, color: c2, glow: c2)
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }
}

enum BotSkin: String, CaseIterable {
    case obsidian, ceramic, copper, smoked
    static let key = "bot-skin"
    static func selected(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .obsidian
    }
    var title: String {
        switch self {
        case .obsidian: return "Обсидиан + Титан"
        case .ceramic: return "Матовая керамика"
        case .copper: return "Тёмная медь"
        case .smoked: return "Дымчатый прозрачный"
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
        case .ice: return "Ледяной белый"
        case .amber: return "Янтарный"
        case .mint: return "Мятный"
        case .lavender: return "Лавандовый"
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
        // Soft overhead key softbox
        ctx.setFillColor(CGColor(red: 0.95, green: 0.97, blue: 1.0, alpha: 0.92))
        ctx.fillEllipse(in: CGRect(x: 34, y: 82, width: 78, height: 28))
        // Cool titanium rim strip
        ctx.setFillColor(CGColor(red: 0.72, green: 0.84, blue: 1.0, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: 162, y: 74, width: 66, height: 22))
        // Subtle warm lower bounce
        ctx.setFillColor(CGColor(red: 0.55, green: 0.48, blue: 0.75, alpha: 0.35))
        ctx.fillEllipse(in: CGRect(x: 80, y: 12, width: 96, height: 24))
        return ctx.makeImage()!
    }()

    static let contactShadow: CGImage = {
        let s = 128
        let ctx = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                              colors: [CGColor(red: 0, green: 0, blue: 0, alpha: 0.52),
                                       CGColor(red: 0, green: 0, blue: 0, alpha: 0.18),
                                       CGColor(red: 0, green: 0, blue: 0, alpha: 0)] as CFArray,
                              locations: [0, 0.52, 1])!
        let c = CGPoint(x: s / 2, y: s / 2)
        ctx.drawRadialGradient(grad, startCenter: c, startRadius: 0, endCenter: c, endRadius: CGFloat(s) / 2, options: [])
        return ctx.makeImage()!
    }()

    static func visor(mood: VisorMood, eyeColor: BotEyeColor = .ice, label: String? = nil) -> CGImage {
        let w: CGFloat = 256, h: CGFloat = 192
        let ctx = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Flip to top-left origin so drawing matches VisorOverlay intuition
        ctx.translateBy(x: 0, y: h)
        ctx.scaleBy(x: 1, y: -1)

        let customVisor = CustomPetStore.currentOverride?.visor
        let eyeCol: CGColor = customVisor.flatMap({ NSColor(hexString: $0.eyeColor)?.cgColor }) ?? eyeColor.primaryCG
        let glowCol: CGColor = customVisor.flatMap({ NSColor(hexString: $0.eyeGlow)?.cgColor }) ?? eyeColor.glowCG
        let showBlush = customVisor?.blush ?? false
        let eyeStyle = customVisor?.eyeStyle ?? .led

        func drawPill(cx: CGFloat, cy: CGFloat, pw: CGFloat, ph: CGFloat, color: CGColor = eyeCol, glow: CGColor = glowCol, topCut: CGFloat = 0) {
            let ah = max(5, ph)
            let rect = CGRect(x: cx - pw / 2, y: cy - ah / 2 + topCut, width: pw, height: max(5, ah - topCut))
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 14, color: glow)
            ctx.setFillColor(color)
            if ah > 14 && eyeStyle == .dots {
                let d = min(rect.width, rect.height) * 0.92
                ctx.fillEllipse(in: CGRect(x: cx - d / 2, y: rect.midY - d / 2, width: d, height: d))
            } else if ah > 14 && eyeStyle == .cat {
                let side: CGFloat = cx < w * 0.5 ? -1 : 1
                ctx.translateBy(x: cx, y: rect.midY)
                ctx.rotate(by: side * 0.22)
                let rx = rect.width * 0.56
                let ry = rect.height * 0.54
                ctx.beginPath()
                ctx.move(to: CGPoint(x: -rx, y: 0))
                ctx.addQuadCurve(to: CGPoint(x: rx, y: 0), control: CGPoint(x: 0, y: -ry * 1.18))
                ctx.addQuadCurve(to: CGPoint(x: -rx, y: 0), control: CGPoint(x: 0, y: ry * 0.85))
                ctx.closePath()
                ctx.fillPath()
            } else if ah > 14 && eyeStyle == .star {
                let r = min(rect.width, rect.height) * 0.68
                let ir = r * 0.34
                ctx.translateBy(x: cx, y: rect.midY)
                ctx.beginPath()
                for i in 0..<8 {
                    let ang = CGFloat(i) * .pi / 4.0 - .pi / 2.0
                    let rad = (i % 2 == 0) ? r : ir
                    let pt = CGPoint(x: cos(ang) * rad, y: sin(ang) * rad)
                    if i == 0 { ctx.move(to: pt) } else { ctx.addLine(to: pt) }
                }
                ctx.closePath()
                ctx.fillPath()
            } else {
                let cr = min(rect.width, rect.height) * 0.48
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: cr, cornerHeight: cr, transform: nil))
                ctx.fillPath()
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
                CGColor(red: 0.38, green: 0.96, blue: 0.82, alpha: 1),
                CGColor(red: 0.40, green: 0.85, blue: 1.0, alpha: 1),
                CGColor(red: 0.80, green: 0.68, blue: 1.0, alpha: 1),
                CGColor(red: 1.0, green: 0.44, blue: 0.76, alpha: 1),
                CGColor(red: 0.38, green: 0.96, blue: 0.82, alpha: 1)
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
            let sweep = CGFloat(sin(t * 2 * .pi * 1.4))
            drawPill(cx: lx + sweep * 18, cy: ey, pw: pw * 0.90, ph: ph * 0.58, color: cyan, glow: cyan)
            drawPill(cx: rx + sweep * 18, cy: ey, pw: pw * 0.90, ph: ph * 0.58, color: cyan, glow: cyan)
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 12, color: cyan)
            ctx.setFillColor(CGColor(red: 0.45, green: 0.95, blue: 1.0, alpha: 0.55))
            ctx.fill(CGRect(x: w / 2 + sweep * 80 - 3, y: 24, width: 6, height: 144))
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
            ctx.saveGState()
            let blushCol = CGColor(red: 1.0, green: 0.42, blue: 0.68, alpha: 0.42)
            ctx.setShadow(offset: .zero, blur: 10, color: blushCol)
            ctx.setFillColor(blushCol)
            ctx.fillEllipse(in: CGRect(x: 42, y: 112, width: 34, height: 15))
            ctx.fillEllipse(in: CGRect(x: w - 76, y: 112, width: 34, height: 15))
            ctx.restoreGState()
        }
        return ctx.makeImage()!
    }
}

final class Bot3DScene {
    let scene = SCNScene()
    let rigNode = SCNNode()
    let ceramicMaterial = SCNMaterial()
    let titaniumMaterial = SCNMaterial()
    let visorEyeMaterial = SCNMaterial()
    let amberMaterial = SCNMaterial()
    let shadowNode = SCNNode()
    let innerCoreNode = SCNNode()
    let eyeNode = SCNNode()
    let leftEarNode = SCNNode()
    let rightEarNode = SCNNode()
    let leftArmNode = SCNNode()
    let rightArmNode = SCNNode()
    let shellNode = SCNNode()
    let accessoryNode = SCNNode()
    private var currentSkin: BotSkin = .obsidian
    private var lastCustomSig: String = ""
    private var appliedEarStyle: CustomEarStyle = .classic
    private var appliedEarScale: Double = 1.0
    private var appliedAccessory: CustomAccessoryStyle = .none
    private var lastVisorKey: (VisorMood, BotEyeColor, String?, String)?
    private var visorCache: [String: CGImage] = [:]
    private func quantizeMood(_ mood: VisorMood) -> VisorMood {
        switch mood {
        case .neutral(let b, _, _, let s):
            return .neutral(
                blink: (b * 10).rounded() / 10,
                lookX: 0,
                lookY: 0,
                sly: (s * 4).rounded() / 4
            )
        default: return mood
        }
    }
    private func visorCacheKey(_ mood: VisorMood, _ color: BotEyeColor, _ label: String?) -> String? {
        guard label == nil else { return nil }
        switch mood {
        case .neutral(let b, let lx, let ly, let s):
            return "n:\(b):\(lx):\(ly):\(s):\(color.rawValue)"
        default: return nil
        }
    }

    // Real 3D prop rigs
    let cometRoot = SCNNode()
    let cometHead = SCNNode()
    let cometLightNode = SCNNode()
    var cometTrail: [SCNNode] = []

    let coffeeRoot = SCNNode()
    let coffeeMugNode = SCNNode()
    var coffeeSteam: [SCNNode] = []

    let skilletRoot = SCNNode()
    let skilletPanNode = SCNNode()
    let skilletCakeNode = SCNNode()

    init() {
        scene.lightingEnvironment.contents = Bot3DTextures.studioEnv
        scene.lightingEnvironment.intensity = 0.78

        // Camera framed cleanly for a floating 3D silhouette (no bottom clipping on tilt)
        let camNode = SCNNode()
        let cam = SCNCamera()
        cam.fieldOfView = 30
        cam.zNear = 0.5
        cam.zFar = 22
        camNode.camera = cam
        camNode.position = SCNVector3(0, 0.08, 5.45)
        scene.rootNode.addChildNode(camNode)

        // Soft studio directional key + cool rim lights (no harsh omni belly hotspots)
        let keyLight = SCNNode()
        keyLight.light = SCNLight()
        keyLight.light?.type = .directional
        keyLight.light?.color = NSColor(red: 0.98, green: 0.97, blue: 1.0, alpha: 1)
        keyLight.light?.intensity = 820
        keyLight.eulerAngles = SCNVector3(-0.62, -0.48, 0)
        scene.rootNode.addChildNode(keyLight)

        let rimRight = SCNNode()
        rimRight.light = SCNLight()
        rimRight.light?.type = .directional
        rimRight.light?.color = NSColor(red: 0.74, green: 0.86, blue: 1.0, alpha: 1)
        rimRight.light?.intensity = 1050
        rimRight.eulerAngles = SCNVector3(-0.35, 2.35, 0)
        scene.rootNode.addChildNode(rimRight)

        let rimLeft = SCNNode()
        rimLeft.light = SCNLight()
        rimLeft.light?.type = .directional
        rimLeft.light?.color = NSColor(red: 0.78, green: 0.82, blue: 1.0, alpha: 1)
        rimLeft.light?.intensity = 720
        rimLeft.eulerAngles = SCNVector3(-0.28, -2.40, 0)
        scene.rootNode.addChildNode(rimLeft)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = NSColor(red: 0.16, green: 0.18, blue: 0.24, alpha: 1)
        ambient.light?.intensity = 240
        scene.rootNode.addChildNode(ambient)

        // PBR Materials — dynamically switched by applySkin()
        ceramicMaterial.lightingModel = .physicallyBased
        titaniumMaterial.lightingModel = .physicallyBased
        applySkin(.obsidian)

        let darkScreen = SCNMaterial()
        darkScreen.lightingModel = .physicallyBased
        darkScreen.diffuse.contents = NSColor(red: 0.015, green: 0.017, blue: 0.025, alpha: 1)
        darkScreen.roughness.contents = 0.90
        darkScreen.metalness.contents = 0.0

        let glassDome = SCNMaterial()
        glassDome.lightingModel = .physicallyBased
        glassDome.diffuse.contents = NSColor(red: 0.01, green: 0.015, blue: 0.025, alpha: 1)
        glassDome.roughness.contents = 0.05
        glassDome.metalness.contents = 0.15
        glassDome.clearCoat.contents = 1.0
        glassDome.clearCoatRoughness.contents = 0.04
        glassDome.blendMode = .screen
        glassDome.transparency = 0.75
        glassDome.isDoubleSided = false
        glassDome.writesToDepthBuffer = false

        amberMaterial.lightingModel = .physicallyBased
        amberMaterial.diffuse.contents = NSColor(red: 1.0, green: 0.74, blue: 0.22, alpha: 1)
        amberMaterial.emission.contents = NSColor(red: 1.0, green: 0.64, blue: 0.14, alpha: 1)
        amberMaterial.emission.intensity = 1.5
        amberMaterial.roughness.contents = 0.25

        let initialEyes = Bot3DTextures.visor(mood: .neutral(blink: 0, lookX: 0, lookY: 0, sly: 0.35))
        visorEyeMaterial.lightingModel = .constant
        visorEyeMaterial.diffuse.contents = initialEyes
        visorEyeMaterial.emission.contents = initialEyes
        visorEyeMaterial.emission.intensity = 1.2
        visorEyeMaterial.writesToDepthBuffer = false

        // Assemble floating 3D mascot inside rigNode (no ground pedestal or floor shadow)
        scene.rootNode.addChildNode(rigNode)

        // Internal hardware core (visible inside Nothing-style .smoked translucent skin!)
        let coreCyl = SCNCylinder(radius: 0.42, height: 0.92)
        coreCyl.materials = [titaniumMaterial]
        let coreRing = SCNTorus(ringRadius: 0.48, pipeRadius: 0.03)
        coreRing.materials = [amberMaterial]
        innerCoreNode.addChildNode(SCNNode(geometry: coreCyl))
        let crNode = SCNNode(geometry: coreRing)
        crNode.position = SCNVector3(0, -0.18, 0)
        innerCoreNode.addChildNode(crNode)
        innerCoreNode.isHidden = true
        rigNode.addChildNode(innerCoreNode)

        // Main sculpted ceramic shell (sleek rounded floating body)
        let shellGeo = SCNCapsule(capRadius: 0.82, height: 1.92)
        shellGeo.radialSegmentCount = 96
        shellGeo.capSegmentCount = 48
        shellGeo.materials = [ceramicMaterial]
        shellNode.geometry = shellGeo
        shellNode.scale = SCNVector3(1.04, 0.94, 0.86)
        shellNode.position = SCNVector3(0, 0.02, 0)
        rigNode.addChildNode(shellNode)

        // Sleek sculpted cat-owl ear ridges on animated base pivots
        rebuildEars(style: .classic, scale: 1.0)
        rigNode.addChildNode(leftEarNode)
        rigNode.addChildNode(rightEarNode)
        rigNode.addChildNode(accessoryNode)

        // Side titanium pod-arms on shoulder pivots
        for side in [-1.0, 1.0] {
            let armPivot = side < 0 ? leftArmNode : rightArmNode
            armPivot.position = SCNVector3(side * 0.84, -0.04, 0.0)

            let podRimGeo = SCNCapsule(capRadius: 0.16, height: 0.60)
            podRimGeo.radialSegmentCount = 32
            podRimGeo.materials = [titaniumMaterial]
            let podRim = SCNNode(geometry: podRimGeo)
            podRim.scale = SCNVector3(0.40, 1.0, 0.82)
            podRim.position = SCNVector3(0.0, -0.14, 0.0)
            podRim.eulerAngles = SCNVector3(0, 0, side * 0.08)
            armPivot.addChildNode(podRim)

            let podCapGeo = SCNCapsule(capRadius: 0.14, height: 0.52)
            podCapGeo.materials = [ceramicMaterial]
            let podCap = SCNNode(geometry: podCapGeo)
            podCap.scale = SCNVector3(0.38, 0.94, 0.78)
            podCap.position = SCNVector3(side * 0.022, -0.14, 0.0)
            podCap.eulerAngles = SCNVector3(0, 0, side * 0.08)
            armPivot.addChildNode(podCap)

            rigNode.addChildNode(armPivot)
        }

        // Rear subtle titanium spine accent (visible on 360° pirouette)
        let backAccentGeo = SCNCapsule(capRadius: 0.048, height: 0.48)
        backAccentGeo.materials = [titaniumMaterial]
        let backAccent = SCNNode(geometry: backAccentGeo)
        backAccent.scale = SCNVector3(1.0, 1.0, 0.32)
        backAccent.position = SCNVector3(0, 0.06, -0.70)
        rigNode.addChildNode(backAccent)

        // Top amber LED status ring
        let ringGeo = SCNTorus(ringRadius: 0.068, pipeRadius: 0.017)
        ringGeo.ringSegmentCount = 36
        ringGeo.materials = [amberMaterial]
        let ringNode = SCNNode(geometry: ringGeo)
        ringNode.position = SCNVector3(0, 0.82, 0.32)
        ringNode.eulerAngles = SCNVector3(0.42, 0, 0)
        rigNode.addChildNode(ringNode)

        // Flush titanium visor bezel
        let bezelGeo = SCNTorus(ringRadius: 0.64, pipeRadius: 0.022)
        bezelGeo.ringSegmentCount = 96
        bezelGeo.materials = [titaniumMaterial]
        let bezelNode = SCNNode(geometry: bezelGeo)
        bezelNode.scale = SCNVector3(1.04, 0.82, 0.42)
        bezelNode.position = SCNVector3(0, 0.16, 0.59)
        bezelNode.eulerAngles = SCNVector3(Double.pi / 2, 0, 0)
        rigNode.addChildNode(bezelNode)

        // Recessed matte black visor backing (cleanly in front of shellNode z=0.705 so white ceramic never pokes through!)
        let backScreenGeo = SCNSphere(radius: 0.67)
        backScreenGeo.segmentCount = 80
        backScreenGeo.materials = [darkScreen]
        let backScreenNode = SCNNode(geometry: backScreenGeo)
        backScreenNode.scale = SCNVector3(0.96, 0.76, 0.26)
        backScreenNode.position = SCNVector3(0, 0.16, 0.57)
        rigNode.addChildNode(backScreenNode)

        // Glowing LED eye plane — clearly visible inside the smoked-glass dome!
        let eyePlaneGeo = SCNPlane(width: 0.94, height: 0.70)
        eyePlaneGeo.materials = [visorEyeMaterial]
        eyeNode.geometry = eyePlaneGeo
        eyeNode.position = SCNVector3(0, 0.16, 0.765)
        eyeNode.renderingOrder = 10
        rigNode.addChildNode(eyeNode)

        // Outer curved smoked-glass dome OVER the LED eyes (catches real 3D specular highlights!)
        let domeGeo = SCNSphere(radius: 0.69)
        domeGeo.segmentCount = 80
        domeGeo.materials = [glassDome]
        let domeNode = SCNNode(geometry: domeGeo)
        domeNode.scale = SCNVector3(0.96, 0.77, 0.34)
        domeNode.position = SCNVector3(0, 0.16, 0.60)
        domeNode.renderingOrder = 20
        rigNode.addChildNode(domeNode)

        build3DProps()
    }

    private func build3DProps() {
        // 1. Real 3D Orbiting Comet (casts moving golden light on the visor & ceramic!)
        let starMat = SCNMaterial()
        starMat.lightingModel = .constant
        starMat.diffuse.contents = NSColor(red: 1.0, green: 0.90, blue: 0.42, alpha: 1)
        starMat.emission.contents = NSColor(red: 1.0, green: 0.82, blue: 0.25, alpha: 1)
        cometHead.geometry = SCNSphere(radius: 0.085)
        cometHead.geometry?.materials = [starMat]
        cometRoot.addChildNode(cometHead)

        cometLightNode.light = SCNLight()
        cometLightNode.light?.type = .omni
        cometLightNode.light?.color = NSColor(red: 1.0, green: 0.84, blue: 0.42, alpha: 1)
        cometLightNode.light?.intensity = 650
        cometLightNode.light?.attenuationEndDistance = 3.2
        cometHead.addChildNode(cometLightNode)

        for i in 0..<10 {
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            let col = i % 2 == 0
                ? NSColor(red: 0.74, green: 0.52, blue: 1.0, alpha: 1)
                : NSColor(red: 0.38, green: 0.94, blue: 0.82, alpha: 1)
            mat.diffuse.contents = col
            mat.emission.contents = col
            let r = max(0.018, 0.062 * (1.0 - Double(i) / 11.0))
            let node = SCNNode(geometry: SCNSphere(radius: r))
            node.geometry?.materials = [mat]
            cometTrail.append(node)
            cometRoot.addChildNode(node)
        }
        cometRoot.isHidden = true
        scene.rootNode.addChildNode(cometRoot)

        // 2. Real 3D Ceramic Coffee Mug + Steam
        let mugMat = SCNMaterial()
        mugMat.lightingModel = .physicallyBased
        mugMat.diffuse.contents = NSColor(red: 0.94, green: 0.92, blue: 0.97, alpha: 1)
        mugMat.roughness.contents = 0.22
        mugMat.metalness.contents = 0.05
        let espressoMat = SCNMaterial()
        espressoMat.lightingModel = .physicallyBased
        espressoMat.diffuse.contents = NSColor(red: 0.22, green: 0.12, blue: 0.07, alpha: 1)
        espressoMat.roughness.contents = 0.12
        let stripeMat = SCNMaterial()
        stripeMat.lightingModel = .physicallyBased
        stripeMat.diffuse.contents = NSColor(red: 0.94, green: 0.48, blue: 0.68, alpha: 1)

        let bodyCyl = SCNCylinder(radius: 0.21, height: 0.34)
        bodyCyl.materials = [mugMat]
        coffeeMugNode.addChildNode(SCNNode(geometry: bodyCyl))
        let topDisc = SCNCylinder(radius: 0.185, height: 0.02)
        topDisc.materials = [espressoMat]
        let topNode = SCNNode(geometry: topDisc)
        topNode.position = SCNVector3(0, 0.165, 0)
        coffeeMugNode.addChildNode(topNode)
        let handle = SCNTorus(ringRadius: 0.105, pipeRadius: 0.026)
        handle.materials = [mugMat]
        let handleNode = SCNNode(geometry: handle)
        handleNode.position = SCNVector3(0.21, 0.0, 0)
        handleNode.eulerAngles = SCNVector3(Double.pi / 2, 0, 0)
        coffeeMugNode.addChildNode(handleNode)
        let band = SCNCylinder(radius: 0.214, height: 0.055)
        band.materials = [stripeMat]
        coffeeMugNode.addChildNode(SCNNode(geometry: band))
        coffeeRoot.addChildNode(coffeeMugNode)

        for _ in 0..<3 {
            let sMat = SCNMaterial()
            sMat.lightingModel = .constant
            sMat.diffuse.contents = NSColor.white.withAlphaComponent(0.7)
            sMat.writesToDepthBuffer = false
            let puff = SCNNode(geometry: SCNSphere(radius: 0.048))
            puff.geometry?.materials = [sMat]
            coffeeSteam.append(puff)
            coffeeRoot.addChildNode(puff)
        }
        coffeeRoot.isHidden = true
        scene.rootNode.addChildNode(coffeeRoot)

        // 3. Real 3D Skillet + Flipping Golden Pancake
        let panMat = SCNMaterial()
        panMat.lightingModel = .physicallyBased
        panMat.diffuse.contents = NSColor(red: 0.18, green: 0.14, blue: 0.26, alpha: 1)
        panMat.metalness.contents = 0.72
        panMat.roughness.contents = 0.30
        let handleMat = SCNMaterial()
        handleMat.lightingModel = .physicallyBased
        handleMat.diffuse.contents = NSColor(red: 0.56, green: 0.34, blue: 0.92, alpha: 1)
        handleMat.roughness.contents = 0.35
        let cakeMat = SCNMaterial()
        cakeMat.lightingModel = .physicallyBased
        cakeMat.diffuse.contents = NSColor(red: 0.96, green: 0.66, blue: 0.22, alpha: 1)
        cakeMat.roughness.contents = 0.55

        let panCyl = SCNCylinder(radius: 0.27, height: 0.07)
        panCyl.materials = [panMat]
        skilletPanNode.addChildNode(SCNNode(geometry: panCyl))
        let panHandle = SCNCapsule(capRadius: 0.032, height: 0.42)
        panHandle.materials = [handleMat]
        let phNode = SCNNode(geometry: panHandle)
        phNode.position = SCNVector3(0.36, 0.02, 0)
        phNode.eulerAngles = SCNVector3(0, 0, Double.pi / 2 - 0.15)
        skilletPanNode.addChildNode(phNode)
        skilletRoot.addChildNode(skilletPanNode)

        let cakeCyl = SCNCylinder(radius: 0.19, height: 0.045)
        cakeCyl.materials = [cakeMat]
        skilletCakeNode.geometry = cakeCyl
        skilletRoot.addChildNode(skilletCakeNode)
        skilletRoot.isHidden = true
        scene.rootNode.addChildNode(skilletRoot)
    }

    func applySkin(_ skin: BotSkin) {
        currentSkin = skin
        switch skin {
        case .obsidian:
            ceramicMaterial.diffuse.contents = NSColor(red: 0.085, green: 0.092, blue: 0.115, alpha: 1)
            ceramicMaterial.roughness.contents = 0.66
            ceramicMaterial.metalness.contents = 0.06
            ceramicMaterial.transparency = 1.0
            titaniumMaterial.diffuse.contents = NSColor(red: 0.34, green: 0.37, blue: 0.43, alpha: 1)
            titaniumMaterial.metalness.contents = 0.82
            titaniumMaterial.roughness.contents = 0.34
            innerCoreNode.isHidden = true
        case .ceramic:
            ceramicMaterial.diffuse.contents = NSColor(red: 0.88, green: 0.88, blue: 0.86, alpha: 1)
            ceramicMaterial.roughness.contents = 0.48
            ceramicMaterial.metalness.contents = 0.02
            ceramicMaterial.transparency = 1.0
            titaniumMaterial.diffuse.contents = NSColor(red: 0.68, green: 0.71, blue: 0.76, alpha: 1)
            titaniumMaterial.metalness.contents = 0.86
            titaniumMaterial.roughness.contents = 0.24
            innerCoreNode.isHidden = true
        case .copper:
            ceramicMaterial.diffuse.contents = NSColor(red: 0.13, green: 0.095, blue: 0.085, alpha: 1)
            ceramicMaterial.roughness.contents = 0.58
            ceramicMaterial.metalness.contents = 0.14
            ceramicMaterial.transparency = 1.0
            titaniumMaterial.diffuse.contents = NSColor(red: 0.74, green: 0.44, blue: 0.26, alpha: 1)
            titaniumMaterial.metalness.contents = 0.88
            titaniumMaterial.roughness.contents = 0.28
            innerCoreNode.isHidden = true
        case .smoked:
            ceramicMaterial.diffuse.contents = NSColor(red: 0.14, green: 0.16, blue: 0.22, alpha: 1)
            ceramicMaterial.roughness.contents = 0.18
            ceramicMaterial.metalness.contents = 0.12
            ceramicMaterial.transparency = 0.54
            titaniumMaterial.diffuse.contents = NSColor(red: 0.56, green: 0.60, blue: 0.68, alpha: 1)
            titaniumMaterial.metalness.contents = 0.85
            titaniumMaterial.roughness.contents = 0.28
            innerCoreNode.isHidden = false
        }
    }

    private func rebuildEars(style: CustomEarStyle, scale: Double) {
        appliedEarStyle = style
        appliedEarScale = scale
        let s = CGFloat(scale)
        for side in [-1.0, 1.0] {
            let pivot = side < 0 ? leftEarNode : rightEarNode
            pivot.childNodes.forEach { $0.removeFromParentNode() }
            pivot.position = SCNVector3(side * 0.42, 0.68, -0.02)
            pivot.scale = SCNVector3(s, s, s)
            switch style {
            case .none:
                break
            case .classic:
                let earGeo = SCNBox(width: 0.40, height: 0.34, length: 0.28, chamferRadius: 0.10)
                earGeo.chamferSegmentCount = 16
                earGeo.materials = [ceramicMaterial]
                let earNode = SCNNode(geometry: earGeo)
                earNode.position = SCNVector3(side * 0.04, 0.10, 0.0)
                earNode.eulerAngles = SCNVector3(-0.10, side * 0.20, -side * 0.34)
                pivot.addChildNode(earNode)
            case .cat:
                let earGeo = SCNCone(topRadius: 0.04, bottomRadius: 0.22, height: 0.50)
                earGeo.radialSegmentCount = 24
                earGeo.materials = [ceramicMaterial]
                let earNode = SCNNode(geometry: earGeo)
                earNode.position = SCNVector3(side * 0.06, 0.18, 0.0)
                earNode.eulerAngles = SCNVector3(-0.08, side * 0.18, -side * 0.32)
                pivot.addChildNode(earNode)
                let inner = SCNCone(topRadius: 0.02, bottomRadius: 0.12, height: 0.32)
                inner.materials = [titaniumMaterial]
                let innerNode = SCNNode(geometry: inner)
                innerNode.position = SCNVector3(side * 0.06, 0.15, 0.08)
                innerNode.eulerAngles = earNode.eulerAngles
                pivot.addChildNode(innerNode)
            case .bunny:
                let earGeo = SCNCapsule(capRadius: 0.12, height: 0.86)
                earGeo.radialSegmentCount = 28
                earGeo.materials = [ceramicMaterial]
                let earNode = SCNNode(geometry: earGeo)
                earNode.scale = SCNVector3(0.95, 1.0, 0.58)
                earNode.position = SCNVector3(side * 0.02, 0.36, -0.02)
                earNode.eulerAngles = SCNVector3(-0.08, side * 0.12, -side * 0.14)
                pivot.addChildNode(earNode)
            case .antenna:
                let stem = SCNCylinder(radius: 0.026, height: 0.42)
                stem.materials = [titaniumMaterial]
                let stemNode = SCNNode(geometry: stem)
                stemNode.position = SCNVector3(side * 0.04, 0.18, 0)
                stemNode.eulerAngles = SCNVector3(0, 0, -side * 0.22)
                pivot.addChildNode(stemNode)
                let orb = SCNSphere(radius: 0.095)
                orb.materials = [titaniumMaterial]
                let orbNode = SCNNode(geometry: orb)
                orbNode.position = SCNVector3(side * 0.10, 0.38, 0)
                pivot.addChildNode(orbNode)
            case .headphones:
                let cup = SCNCylinder(radius: 0.26, height: 0.16)
                cup.materials = [titaniumMaterial]
                let cupNode = SCNNode(geometry: cup)
                cupNode.position = SCNVector3(side * 0.44, -0.52, 0.04)
                cupNode.eulerAngles = SCNVector3(0, 0, Double.pi / 2)
                pivot.addChildNode(cupNode)
            case .fox:
                let earGeo = SCNCone(topRadius: 0.02, bottomRadius: 0.23, height: 0.66)
                earGeo.radialSegmentCount = 24
                earGeo.materials = [ceramicMaterial]
                let earNode = SCNNode(geometry: earGeo)
                earNode.position = SCNVector3(side * 0.10, 0.26, -0.02)
                earNode.eulerAngles = SCNVector3(-0.08, side * 0.16, -side * 0.42)
                pivot.addChildNode(earNode)
                let tip = SCNCone(topRadius: 0.02, bottomRadius: 0.12, height: 0.26)
                tip.materials = [titaniumMaterial]
                let tipNode = SCNNode(geometry: tip)
                tipNode.position = SCNVector3(side * 0.18, 0.44, -0.01)
                tipNode.eulerAngles = earNode.eulerAngles
                pivot.addChildNode(tipNode)
            case .horns:
                let horn = SCNCone(topRadius: 0.02, bottomRadius: 0.13, height: 0.42)
                horn.radialSegmentCount = 20
                horn.materials = [titaniumMaterial]
                let hornNode = SCNNode(geometry: horn)
                hornNode.position = SCNVector3(side * 0.06, 0.16, 0.04)
                hornNode.eulerAngles = SCNVector3(0.18, 0, -side * 0.46)
                pivot.addChildNode(hornNode)
            }
        }
    }

    private func rebuildAccessory(_ style: CustomAccessoryStyle) {
        appliedAccessory = style
        accessoryNode.childNodes.forEach { $0.removeFromParentNode() }
        switch style {
        case .none:
            break
        case .halo:
            let haloMat = SCNMaterial()
            haloMat.diffuse.contents = NSColor(red: 1.0, green: 0.88, blue: 0.45, alpha: 1)
            haloMat.emission.contents = NSColor(red: 1.0, green: 0.82, blue: 0.35, alpha: 1)
            haloMat.emission.intensity = 1.6
            let ring = SCNTorus(ringRadius: 0.42, pipeRadius: 0.036)
            ring.ringSegmentCount = 48
            ring.materials = [haloMat]
            let n = SCNNode(geometry: ring)
            n.position = SCNVector3(0, 1.18, 0)
            n.eulerAngles = SCNVector3(-0.12, 0, 0)
            accessoryNode.addChildNode(n)
        case .crown:
            let goldMat = SCNMaterial()
            goldMat.lightingModel = .physicallyBased
            goldMat.diffuse.contents = NSColor(red: 1.0, green: 0.80, blue: 0.26, alpha: 1)
            goldMat.metalness.contents = 0.92
            goldMat.roughness.contents = 0.20
            let band = SCNTorus(ringRadius: 0.24, pipeRadius: 0.048)
            band.materials = [goldMat]
            let bandNode = SCNNode(geometry: band)
            bandNode.position = SCNVector3(0, 0.96, 0.02)
            accessoryNode.addChildNode(bandNode)
            for i in 0..<5 {
                let ang = Double(i) * (2.0 * Double.pi / 5.0)
                let spike = SCNCone(topRadius: 0.01, bottomRadius: 0.07, height: 0.22)
                spike.materials = [goldMat]
                let sn = SCNNode(geometry: spike)
                sn.position = SCNVector3(sin(ang) * 0.22, 1.07, cos(ang) * 0.22 + 0.02)
                accessoryNode.addChildNode(sn)
            }
        case .bow:
            for side in [-1.0, 1.0] {
                let wing = SCNCone(topRadius: 0.03, bottomRadius: 0.14, height: 0.24)
                wing.materials = [titaniumMaterial]
                let wn = SCNNode(geometry: wing)
                wn.position = SCNVector3(side * 0.13, 0.96, 0.18)
                wn.eulerAngles = SCNVector3(0, 0, side * Double.pi / 2)
                accessoryNode.addChildNode(wn)
            }
            let knot = SCNSphere(radius: 0.065)
            knot.materials = [titaniumMaterial]
            let kn = SCNNode(geometry: knot)
            kn.position = SCNVector3(0, 0.96, 0.18)
            accessoryNode.addChildNode(kn)
        }
    }

    private func applyCustomPet(_ spec: CustomPetSpec?) {
        let sig = spec?.signature ?? ""
        guard sig != lastCustomSig else { return }
        lastCustomSig = sig
        guard let spec else {
            shellNode.scale = SCNVector3(1.04, 0.94, 0.86)
            if appliedEarStyle != .classic || appliedEarScale != 1.0 {
                rebuildEars(style: .classic, scale: 1.0)
            }
            if appliedAccessory != .none { rebuildAccessory(.none) }
            applySkin(currentSkin)
            return
        }
        switch spec.body.shape {
        case .classic: shellNode.scale = SCNVector3(1.04, 0.94, 0.86)
        case .round:   shellNode.scale = SCNVector3(1.12, 0.86, 0.96)
        case .tall:    shellNode.scale = SCNVector3(0.96, 1.06, 0.84)
        case .chibi:   shellNode.scale = SCNVector3(1.16, 0.82, 0.94)
        }
        if appliedEarStyle != spec.ears.style || appliedEarScale != spec.ears.scale {
            rebuildEars(style: spec.ears.style, scale: spec.ears.scale)
        }
        if appliedAccessory != spec.accessory {
            rebuildAccessory(spec.accessory)
        }
        ceramicMaterial.diffuse.contents = NSColor(hexString: spec.body.color) ?? NSColor(red: 0.12, green: 0.12, blue: 0.16, alpha: 1)
        ceramicMaterial.roughness.contents = spec.body.roughness
        ceramicMaterial.metalness.contents = spec.body.metalness
        ceramicMaterial.transparency = CGFloat(spec.body.opacity)
        titaniumMaterial.diffuse.contents = NSColor(hexString: spec.body.trimColor) ?? NSColor(red: 0.55, green: 0.60, blue: 0.72, alpha: 1)
        titaniumMaterial.metalness.contents = max(0.55, spec.body.metalness)
        titaniumMaterial.roughness.contents = min(0.36, spec.body.roughness)
        innerCoreNode.isHidden = spec.body.opacity > 0.85
    }

    func apply(_ pose: Bot3DPose) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        let customSpec = CustomPetStore.currentOverride
        if let customSpec {
            applyCustomPet(customSpec)
        } else {
            if !lastCustomSig.isEmpty { applyCustomPet(nil) }
            if currentSkin != pose.skin { applySkin(pose.skin) }
        }
        rigNode.eulerAngles = SCNVector3(
            pose.pitch * Double.pi / 180,
            pose.yaw * Double.pi / 180,
            pose.roll * Double.pi / 180
        )
        rigNode.scale = SCNVector3(pose.scaleX, pose.scaleY, pose.scaleZ)
        rigNode.position = SCNVector3(pose.dx * 1.75, -pose.dy * 1.55, 0)
        let lift = max(0, -pose.dy)
        let shadowScale = max(0.55, 1.0 - lift * 1.4)
        shadowNode.scale = SCNVector3(shadowScale, shadowScale, 1)
        shadowNode.opacity = max(0.25, 1.0 - lift * 2.2)
        if case .neutral(_, let lx, let ly, _) = pose.mood, pose.visorLabel == nil {
            eyeNode.position = SCNVector3(lx * 0.082, 0.16 - ly * 0.055, 0.765)
        } else {
            eyeNode.position = SCNVector3(0, 0.16, 0.765)
        }

        // Expressive animated ears & floating pod-arms
        var eL = pose.earL
        var eR = pose.earR
        var aL = pose.armL
        var aR = pose.armR
        var aFwdL = pose.workingGlow * 0.22
        var aFwdR = pose.workingGlow * 0.22

        switch pose.mood {
        case .neutral(let blink, let lx, let ly, _):
            let perk = -ly * 0.18 - blink * 0.12
            eL += perk - lx * 0.16
            eR += perk + lx * 0.16
            let sway = pose.roll * 0.015 + pose.yaw * 0.004
            aL += max(-0.25, min(0.45, -sway + lift * 2.2))
            aR += max(-0.25, min(0.45, sway + lift * 2.2))
            aFwdL += lx * 0.14
            aFwdR -= lx * 0.14
        case .wink(let a):
            eL += -0.45 * a
            eR += 0.24 * a
            aL += -0.10 * a
            aR += 0.42 * a
            aFwdR += 0.20 * a
        case .happy(let a), .heart(let a):
            eL += 0.36 * a
            eR += 0.36 * a
            aL += 0.62 * a + lift * 1.8
            aR += 0.62 * a + lift * 1.8
            aFwdL += 0.18 * a
            aFwdR += 0.18 * a
        case .sleepy(let a):
            eL += -0.52 * a
            eR += -0.52 * a
            aL += -0.26 * a
            aR += -0.26 * a
        case .music(let phase):
            let beat = sin(phase * 2.0 * .pi)
            let bounce = abs(cos(phase * 2.0 * .pi))
            let mAmp = max(0.0, min(1.0, (abs(pose.yaw) + abs(pose.roll) * 2.0 + abs(pose.pitch) * 2.0) / 10.0))
            eL += (0.14 + 0.30 * beat) * mAmp
            eR += (0.14 - 0.30 * beat) * mAmp
            aL += (0.38 + 0.28 * beat + 0.10 * bounce) * mAmp
            aR += (0.38 - 0.28 * beat + 0.10 * bounce) * mAmp
            aFwdL += 0.16 * beat * mAmp
            aFwdR -= 0.16 * beat * mAmp
        case .scan(let t):
            let s = sin(t * 2.0 * .pi)
            eL += 0.25 + 0.15 * s
            eR += 0.25 - 0.15 * s
            aL += 0.20; aR += 0.20
            aFwdL += 0.26; aFwdR += 0.26
        case .thinking(let t):
            let s = sin(t * 2.0 * .pi)
            eL += 0.32; eR += -0.18 + 0.12 * s
            aL += 0.15 + 0.10 * s; aR += 0.30
            aFwdR += 0.24
        case .rainbow(let t):
            let s = sin(t * 2.0 * .pi)
            eL += 0.28 + 0.22 * s
            eR += 0.28 - 0.22 * s
            aL += 0.42 + 0.28 * s
            aR += 0.42 - 0.28 * s
        }

        let clEL = max(-0.80, min(0.95, eL))
        let clER = max(-0.80, min(0.95, eR))
        // Arms rest flush against the chassis at 0.0 and always swing outward (>= 0), never inward into the body
        let clAL = max(0.0, min(1.25, aL))
        let clAR = max(0.0, min(1.25, aR))

        leftEarNode.eulerAngles = SCNVector3(-0.08 * clEL, 0.14 * clEL, -0.32 * clEL)
        rightEarNode.eulerAngles = SCNVector3(-0.08 * clER, -0.14 * clER, 0.32 * clER)

        leftArmNode.eulerAngles = SCNVector3(-aFwdL, 0.08 * clAL, -0.62 * clAL)
        rightArmNode.eulerAngles = SCNVector3(-aFwdR, -0.08 * clAR, 0.62 * clAR)
        leftArmNode.position = SCNVector3(-0.84 - clAL * 0.04, -0.04 + clAL * 0.06, aFwdL * 0.07)
        rightArmNode.position = SCNVector3(0.84 + clAR * 0.04, -0.04 + clAR * 0.06, aFwdR * 0.07)
        let qMood = quantizeMood(pose.mood)
        let customVisorSig = CustomPetStore.currentOverride.map { "\($0.visor.eyeColor)|\($0.visor.eyeGlow)|\($0.visor.eyeStyle.rawValue)|\($0.visor.blush)" } ?? ""
        if lastVisorKey == nil || lastVisorKey!.0 != qMood || lastVisorKey!.1 != pose.eyeColor || lastVisorKey!.2 != pose.visorLabel || lastVisorKey!.3 != customVisorSig {
            let tex: CGImage
            let cacheKeyStr = visorCacheKey(qMood, pose.eyeColor, pose.visorLabel).map { "\($0)|\(customVisorSig)" }
            if let key = cacheKeyStr, let cached = visorCache[key] {
                tex = cached
            } else {
                tex = Bot3DTextures.visor(mood: qMood, eyeColor: pose.eyeColor, label: pose.visorLabel)
                if let key = cacheKeyStr {
                    if visorCache.count > 64 { visorCache.removeAll() }
                    visorCache[key] = tex
                }
            }
            visorEyeMaterial.diffuse.contents = tex
            visorEyeMaterial.emission.contents = tex
            lastVisorKey = (qMood, pose.eyeColor, pose.visorLabel, customVisorSig)
        }
        if pose.nightDim {
            visorEyeMaterial.multiply.contents = NSColor(red: 0.92, green: 0.50, blue: 0.24, alpha: 1.0)
            visorEyeMaterial.emission.intensity = 0.12
        } else {
            visorEyeMaterial.multiply.contents = NSColor.white
            visorEyeMaterial.emission.intensity = 1.2
        }
        visorEyeMaterial.transparency = 1.0
        if pose.ringAlert {
            amberMaterial.diffuse.contents = NSColor(red: 1.0, green: 0.24, blue: 0.20, alpha: 1)
            amberMaterial.emission.contents = NSColor(red: 1.0, green: 0.18, blue: 0.15, alpha: 1)
            amberMaterial.emission.intensity = pose.nightDim ? 1.4 : 2.6
        } else {
            amberMaterial.diffuse.contents = NSColor(red: 1.0, green: 0.74, blue: 0.22, alpha: 1)
            amberMaterial.emission.contents = NSColor(red: 1.0, green: 0.64, blue: 0.14, alpha: 1)
            amberMaterial.emission.intensity = (1.4 + pose.workingGlow * 2.4) * (pose.nightDim ? 0.45 : 1.0)
        }

        // Update 3D props
        cometRoot.isHidden = true
        coffeeRoot.isHidden = true
        skilletRoot.isHidden = true
        switch pose.prop {
        case .none:
            break
        case .comet(let t, let amount):
            cometRoot.isHidden = false
            cometRoot.opacity = CGFloat(amount)
            let a = (t * 1.15 + 0.08) * 2 * Double.pi
            cometHead.position = SCNVector3(1.18 * cos(a), 0.34 + 0.26 * sin(a * 1.0), 1.05 * sin(a))
            cometLightNode.light?.intensity = 180 * amount
            for (i, node) in cometTrail.enumerated() {
                let q = max(0, t - Double(i + 1) * 0.018)
                let qa = (q * 1.15 + 0.08) * 2 * Double.pi
                node.position = SCNVector3(1.18 * cos(qa), 0.34 + 0.26 * sin(qa), 1.05 * sin(qa))
                node.opacity = CGFloat(amount * (1.0 - Double(i) / 11.0))
            }
        case .coffee(let t, let amount):
            coffeeRoot.isHidden = false
            coffeeRoot.opacity = CGFloat(amount)
            let sip = exp(-pow((t - 0.55) / 0.13, 2))
            coffeeMugNode.position = SCNVector3(0.86 - 0.14 * sip, -0.44 + 0.22 * sip, 0.52)
            coffeeMugNode.eulerAngles = SCNVector3(0.15, -0.35, 0.10 + 0.32 * sip)
            for (s, puff) in coffeeSteam.enumerated() {
                let sq = (t * 1.4 + Double(s) * 0.33).truncatingRemainder(dividingBy: 1.0)
                puff.position = SCNVector3(
                    coffeeMugNode.position.x + (-0.06 + Double(s) * 0.06) + sin(sq * .pi * 3) * 0.04,
                    coffeeMugNode.position.y + 0.24 + sq * 0.42,
                    coffeeMugNode.position.z
                )
                let sc = 0.6 + sq * 0.9
                puff.scale = SCNVector3(sc, sc, sc)
                puff.opacity = CGFloat(amount * sin(.pi * sq) * 0.55)
            }
        case .skillet(let t, let amount):
            skilletRoot.isHidden = false
            skilletRoot.opacity = CGFloat(amount)
            let q = min(1, max(0, (t - 0.16) / 0.56))
            let lift = sin(q * .pi)
            skilletPanNode.position = SCNVector3(0.76, -0.46 + 0.08 * lift, 0.54)
            skilletPanNode.eulerAngles = SCNVector3(0.22, -0.25, -0.18 + 0.42 * lift)
            skilletCakeNode.position = SCNVector3(0.76 - 0.12 * lift, -0.40 + 1.05 * lift, 0.54)
            skilletCakeNode.eulerAngles = SCNVector3(q * 2 * Double.pi, 0.2, 0.25 * lift)
        }
        SCNTransaction.commit()
    }
}

@MainActor enum Bot3DSnapshot {
    private struct CacheKey: Hashable {
        let pose: Bot3DPose
        let side: Int
        let customSig: String
    }
    private static let sharedBot = Bot3DScene()
    private static let sharedRenderer: SCNRenderer? = {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let r = SCNRenderer(device: device, options: nil)
        r.scene = sharedBot.scene
        return r
    }()
    private static var cache: [CacheKey: CGImage] = [:]
    private static var cacheOrder: [CacheKey] = []
    private static let maxCacheEntries = 24
    static var cacheHitCount: Int = 0
    static var cacheMissCount: Int = 0

    static func render(pose: Bot3DPose = Bot3DPose(mood: .neutral(blink: 0, lookX: 0, lookY: 0, sly: 0.35)), side: Int = 256) -> CGImage? {
        let key = CacheKey(pose: pose, side: side, customSig: CustomPetStore.currentOverride?.signature ?? "")
        if let hit = cache[key] {
            cacheHitCount += 1
            return hit
        }
        guard let r = sharedRenderer else { return nil }
        cacheMissCount += 1
        sharedBot.apply(pose)
        let img = r.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        cache[key] = cg
        cacheOrder.append(key)
        if cacheOrder.count > maxCacheEntries {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
        return cg
    }

    static let neutralPicture: CGImage? = render(side: 512)
}

struct BotBodyFace: View {
    let size: Double
    let mood: VisorMood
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
    var dx: Double = 0
    var dy: Double = 0
    var workingGlow: Double = 0
    var nightDim: Bool = false
    var earL: Double = 0
    var earR: Double = 0
    var armL: Double = 0
    var armR: Double = 0
    var body: some View {
        let pose = Bot3DPose(
            mood: mood,
            skin: skin,
            eyeColor: eyeColor,
            prop: prop,
            visorLabel: visorLabel,
            ringAlert: ringAlert,
            yaw: yaw,
            pitch: pitch,
            roll: roll,
            scaleX: scaleX,
            scaleY: scaleY,
            scaleZ: (scaleX + scaleY) * 0.5,
            dx: dx,
            dy: dy,
            workingGlow: workingGlow,
            nightDim: nightDim,
            earL: earL,
            earR: earR,
            armL: armL,
            armR: armR
        )
        let px = size <= 66 ? 192 : (size <= 96 ? 256 : (size <= 126 ? 320 : 384))
        Group {
            if let snap = Bot3DSnapshot.render(pose: pose, side: px) {
                Image(decorative: snap, scale: 1).resizable().interpolation(.high)
            } else {
                Face(wink: false, blink: false, size: size)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(CompanionBranding.name())
    }
}

struct MusicGrooveFace: View {
    let size: Double
    let skin: BotSkin
    let eyeColor: BotEyeColor
    let visorLabel: String?
    let ringAlert: Bool
    let workingGlow: Double
    let playing: Bool
    var entryLook: CGPoint = .zero
    var nightDim: Bool = false
    @State private var startedAt: TimeInterval = Date().timeIntervalSinceReferenceDate
    @State private var stoppedAt: TimeInterval? = nil
    @State private var stopStartMix: Double = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func currentMix(at now: TimeInterval) -> Double {
        let enter = smoothstep(0, 0.65, now - startedAt)
        if let s = stoppedAt {
            let exit = 1.0 - smoothstep(0, 0.65, now - s)
            return stopStartMix * exit
        }
        return enter
    }

    var body: some View {
        if reduceMotion {
            BotBodyFace(size: size, mood: .music(0.5), skin: skin, eyeColor: eyeColor, visorLabel: visorLabel, ringAlert: ringAlert, workingGlow: workingGlow, nightDim: nightDim)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { tick in
                let now = tick.date.timeIntervalSinceReferenceDate
                let dt = max(0, now - startedAt)
                let enter = smoothstep(0, 0.65, dt)
                let entryRem = stoppedAt == nil ? (1.0 - enter) : 0.0
                let mix = currentMix(at: now)
                let beat = sin(dt * 4.6)
                let sway = sin(dt * 2.3)
                let mood: VisorMood = mix < 0.20
                    ? .neutral(blink: 0, lookX: Double(entryLook.x) * entryRem, lookY: Double(entryLook.y) * entryRem, sly: 0.35)
                    : .music(dt)
                BotBodyFace(
                    size: size,
                    mood: mood,
                    skin: skin,
                    eyeColor: eyeColor,
                    visorLabel: visorLabel,
                    ringAlert: ringAlert,
                    yaw: Double(entryLook.x) * 18.0 * entryRem + 11.0 * sway * mix,
                    pitch: Double(entryLook.y) * 11.0 * entryRem - 4.5 * abs(beat) * mix,
                    roll: -5.0 * sway * mix,
                    scaleY: 1 + 0.025 * abs(beat) * mix,
                    workingGlow: workingGlow,
                    nightDim: nightDim
                )
            }
            .onChange(of: playing) { _, isPlaying in
                let now = Date().timeIntervalSinceReferenceDate
                if isPlaying {
                    stoppedAt = nil
                    startedAt = now
                } else if stoppedAt == nil {
                    stopStartMix = currentMix(at: now)
                    stoppedAt = now
                }
            }
        }
    }
}

struct LiveGazeFace: NSViewRepresentable {
    let size: Double
    let skin: BotSkin
    let eyeColor: BotEyeColor
    let visorLabel: String?
    let ringAlert: Bool
    let sleepy: Bool
    let blink: Bool
    let sly: Double
    let gaze: GazeState
    let workingGlow: Double
    var nightDim: Bool = false

    @MainActor final class Coordinator {
        var config: LiveGazeFace
        weak var targetLayer: CALayer?
        private var cancellable: AnyCancellable?

        init(_ config: LiveGazeFace) {
            self.config = config
        }

        func bind(layer: CALayer, gaze: GazeState) {
            self.targetLayer = layer
            cancellable = gaze.$look.sink { [weak self] look in
                self?.draw(look: look)
            }
            draw(look: gaze.look)
        }

        func update(_ newConfig: LiveGazeFace) {
            let gazeChanged = config.gaze !== newConfig.gaze
            let visualChanged =
                config.size != newConfig.size ||
                config.skin != newConfig.skin ||
                config.eyeColor != newConfig.eyeColor ||
                config.visorLabel != newConfig.visorLabel ||
                config.ringAlert != newConfig.ringAlert ||
                config.sleepy != newConfig.sleepy ||
                config.blink != newConfig.blink ||
                config.sly != newConfig.sly ||
                config.workingGlow != newConfig.workingGlow ||
                config.nightDim != newConfig.nightDim
            config = newConfig
            if gazeChanged, let layer = targetLayer {
                bind(layer: layer, gaze: newConfig.gaze)
            } else if visualChanged {
                draw(look: config.gaze.look)
            }
        }

        func draw(look: CGPoint) {
            guard let layer = targetLayer else { return }
            let lx = Double(look.x)
            let ly = Double(look.y)
            let pose = Bot3DPose(
                mood: config.sleepy ? .sleepy(0.72) : .neutral(blink: config.blink ? 1.0 : 0.0, lookX: lx, lookY: ly, sly: config.sly),
                skin: config.skin,
                eyeColor: config.eyeColor,
                visorLabel: config.visorLabel,
                ringAlert: config.ringAlert,
                yaw: lx * 18.0,
                pitch: ly * 11.0 + (config.sleepy ? 8.0 : 0.0),
                workingGlow: config.workingGlow,
                nightDim: config.nightDim
            )
            let px = config.size <= 66 ? 192 : (config.size <= 96 ? 256 : (config.size <= 126 ? 320 : 384))
            guard let snap = Bot3DSnapshot.render(pose: pose, side: px) else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contents = snap
            CATransaction.commit()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        if let layer = view.layer {
            layer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
            layer.contentsGravity = .resizeAspect
            layer.magnificationFilter = .trilinear
            layer.minificationFilter = .trilinear
            context.coordinator.bind(layer: layer, gaze: gaze)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if context.coordinator.targetLayer == nil, let layer = nsView.layer {
            layer.contentsGravity = .resizeAspect
            layer.magnificationFilter = .trilinear
            layer.minificationFilter = .trilinear
            context.coordinator.bind(layer: layer, gaze: gaze)
        } else {
            context.coordinator.update(self)
        }
    }
}

struct OriginalNeutralFace: View {
    let size: Double
    var skin: BotSkin = .obsidian
    var eyeColor: BotEyeColor = .ice
    var visorLabel: String? = nil
    var ringAlert: Bool = false
    var sleepy: Bool = false
    var blink: Bool = false
    var sly: Double = 0
    @ObservedObject var gaze: GazeState = GazeState.zero
    var workingGlow: Double = 0
    var nightDim: Bool = false
    static var picture: CGImage? { Bot3DSnapshot.neutralPicture ?? BotAssets.neutral ?? BotAssets.body }
    var body: some View {
        let lx = Double(gaze.look.x)
        let ly = Double(gaze.look.y)
        BotBodyFace(
            size: size,
            mood: sleepy ? .sleepy(0.72) : .neutral(blink: blink ? 1.0 : 0.0, lookX: lx, lookY: ly, sly: sly),
            skin: skin,
            eyeColor: eyeColor,
            visorLabel: visorLabel,
            ringAlert: ringAlert,
            yaw: lx * 18.0,
            pitch: ly * 11.0 + (sleepy ? 8.0 : 0.0),
            workingGlow: workingGlow,
            nightDim: nightDim
        )
    }
}

enum Expression: String, CaseIterable {
    case wink, smile, sleepy
    var mood: VisorMood {
        switch self {
        case .wink: return .wink(1)
        case .smile: return .happy(1)
        case .sleepy: return .sleepy(1)
        }
    }
}

struct ExpressionFace: View {
    let expression: Expression
    let size: Double
    var body: some View {
        BotBodyFace(size: size, mood: expression.mood)
    }
}

