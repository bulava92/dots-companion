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

    static func visor(mood: VisorMood, eyeColor: BotEyeColor = .ice, label: String? = nil, customVisor: CustomPetVisor? = nil) -> CGImage {
        let w: CGFloat = 256, h: CGFloat = 192
        let texScale: CGFloat = 1
        let ctx = CGContext(data: nil, width: Int(w * texScale), height: Int(h * texScale), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Flip to top-left origin so drawing matches VisorOverlay intuition
        ctx.translateBy(x: 0, y: h * texScale)
        ctx.scaleBy(x: texScale, y: -texScale)

        let effectiveVisor = customVisor ?? CustomPetStore.currentOverride?.visor
        let eyeCol: CGColor = effectiveVisor.flatMap({ NSColor(hexString: $0.eyeColor)?.cgColor }) ?? eyeColor.primaryCG
        let glowCol: CGColor = effectiveVisor.flatMap({ NSColor(hexString: $0.eyeGlow)?.cgColor }) ?? eyeColor.glowCG
        let showBlush = effectiveVisor?.blush ?? false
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

final class Bot3DScene {
    let scene = SCNScene()
    let rigNode = SCNNode()
    let ceramicMaterial = SCNMaterial()
    let titaniumMaterial = SCNMaterial()
    let accentMaterial = SCNMaterial()
    let cushionMaterial = SCNMaterial()
    let emissiveAccentMaterial = SCNMaterial()
    let visorEyeMaterial = SCNMaterial()
    let amberMaterial = SCNMaterial()
    let shadowNode = SCNNode()
    let innerCoreNode = SCNNode()
    let eyeNode = SCNNode()
    let bezelNode = SCNNode()
    let backScreenNode = SCNNode()
    let domeNode = SCNNode()
    let topRingNode = SCNNode()
    let backAccentNode = SCNNode()
    let leftEarNode = SCNNode()
    let rightEarNode = SCNNode()
    let headbandNode = SCNNode()
    let leftArmNode = SCNNode()
    let rightArmNode = SCNNode()
    let shellNode = SCNNode()
    let accessoryNode = SCNNode()
    let customV2Node = SCNNode()
    private var currentSkin: BotSkin = .obsidian
    private var lastCustomSig: String = ""
    private var appliedBodyShape: CustomBodyShape = .classic
    private var appliedEarStyle: CustomEarStyle = .classic
    private var appliedEarScale: Double = 1.0
    private var appliedEarInnerColor: String? = nil
    private var appliedAccessories: [CustomAccessoryStyle] = []
    private var appliedArmStyle: CustomArmStyle = .classic
    private var currentMetrics: BotBodyMetrics = .forShape(.classic)
    private var materialSet: Bot3DMaterialSet {
        Bot3DMaterialSet(
            ceramic: ceramicMaterial,
            titanium: titaniumMaterial,
            accent: accentMaterial,
            cushion: cushionMaterial,
            emissiveAccent: emissiveAccentMaterial
        )
    }
    private var lastVisorKey: (VisorMood, BotEyeColor, String?, String)?
    private var visorCache: [String: CGImage] = [:]
    private var visorCacheOrder: [String] = []
    private let maxVisorCacheEntries = 6
    private func quantizeMood(_ mood: VisorMood) -> VisorMood {
        switch mood {
        case .neutral(let b, _, _, let s):
            return .neutral(
                blink: (b * 10).rounded() / 10,
                lookX: 0,
                lookY: 0,
                sly: (s * 4).rounded() / 4
            )
        case .wink(let v): return .wink((v * 12).rounded() / 12)
        case .happy(let v): return .happy((v * 12).rounded() / 12)
        case .sleepy(let v): return .sleepy((v * 12).rounded() / 12)
        case .heart(let v): return .heart((v * 12).rounded() / 12)
        case .music(let v): return .music((v * 12).rounded() / 12)
        case .scan(let v): return .scan((v * 40).rounded() / 40)
        case .thinking(let v): return .thinking((v * 12).rounded() / 12)
        case .rainbow(let v): return .rainbow((v * 12).rounded() / 12)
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

    static let viewportOverscan: Double = 1.52

    init() {
        scene.lightingEnvironment.contents = Bot3DTextures.studioEnv
        scene.lightingEnvironment.intensity = 0.78

        // Camera framed cleanly with overscan margin so tall ears, wings, and orbiting parts never clip
        let camNode = SCNNode()
        let cam = SCNCamera()
        cam.fieldOfView = 30
        cam.zNear = 0.5
        cam.zFar = 22
        camNode.camera = cam
        camNode.position = SCNVector3(0, 0.08, Float(5.45 * Self.viewportOverscan))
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

        // PBR Materials — dynamically switched by applySkin() / applyCustomPet()
        ceramicMaterial.lightingModel = .physicallyBased
        titaniumMaterial.lightingModel = .physicallyBased
        accentMaterial.lightingModel = .physicallyBased
        accentMaterial.diffuse.contents = NSColor(red: 1.0, green: 0.45, blue: 0.78, alpha: 1)
        accentMaterial.metalness.contents = 0.08
        accentMaterial.roughness.contents = 0.34
        accentMaterial.clearCoat.contents = 0.35
        accentMaterial.clearCoatRoughness.contents = 0.25

        cushionMaterial.lightingModel = .physicallyBased
        cushionMaterial.diffuse.contents = NSColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1)
        cushionMaterial.metalness.contents = 0.04
        cushionMaterial.roughness.contents = 0.86

        emissiveAccentMaterial.lightingModel = .constant
        emissiveAccentMaterial.diffuse.contents = NSColor(red: 0.75, green: 0.92, blue: 1.0, alpha: 1)
        emissiveAccentMaterial.emission.contents = NSColor(red: 0.48, green: 0.82, blue: 1.0, alpha: 1)
        emissiveAccentMaterial.emission.intensity = 1.65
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

        // Sleek sculpted cat-owl ear ridges on animated base pivots + static headband mount
        rebuildEars(style: .classic, scale: 1.0)
        rigNode.addChildNode(leftEarNode)
        rigNode.addChildNode(rightEarNode)
        rigNode.addChildNode(headbandNode)
        rigNode.addChildNode(accessoryNode)
        rigNode.addChildNode(customV2Node)

        // Side titanium pod-arms on shoulder pivots
        Bot3DCustomPartsV2.buildArms(
            style: .classic,
            metrics: currentMetrics,
            leftArm: leftArmNode,
            rightArm: rightArmNode,
            mats: materialSet
        )
        rigNode.addChildNode(leftArmNode)
        rigNode.addChildNode(rightArmNode)

        // Rear subtle titanium spine accent (visible on 360° pirouette)
        let backAccentGeo = SCNCapsule(capRadius: 0.048, height: 0.48)
        backAccentGeo.materials = [titaniumMaterial]
        backAccentNode.geometry = backAccentGeo
        backAccentNode.scale = SCNVector3(1.0, 1.0, 0.32)
        backAccentNode.position = SCNVector3(0, 0.06, -0.70)
        rigNode.addChildNode(backAccentNode)

        // Top amber LED status ring
        let ringGeo = SCNTorus(ringRadius: 0.068, pipeRadius: 0.017)
        ringGeo.ringSegmentCount = 36
        ringGeo.materials = [amberMaterial]
        topRingNode.geometry = ringGeo
        topRingNode.position = SCNVector3(0, 0.82, 0.32)
        topRingNode.eulerAngles = SCNVector3(0.42, 0, 0)
        rigNode.addChildNode(topRingNode)

        // Flush titanium visor bezel (note: SCNTorus lies in XZ, rotated pi/2 around X => local Z is vertical Y!)
        let bezelGeo = SCNTorus(ringRadius: 0.64, pipeRadius: 0.022)
        bezelGeo.ringSegmentCount = 96
        bezelGeo.materials = [titaniumMaterial]
        bezelNode.geometry = bezelGeo
        bezelNode.scale = SCNVector3(1.04, 0.42, 0.82)
        bezelNode.position = SCNVector3(0, 0.16, 0.612)
        bezelNode.eulerAngles = SCNVector3(Double.pi / 2 - 0.09, 0, 0)
        rigNode.addChildNode(bezelNode)

        // Recessed matte black visor backing (tilted with the bezel so white ceramic NEVER pokes through!)
        let backScreenGeo = SCNSphere(radius: 0.67)
        backScreenGeo.segmentCount = 80
        backScreenGeo.materials = [darkScreen]
        backScreenNode.geometry = backScreenGeo
        backScreenNode.scale = SCNVector3(0.98, 0.78, 0.25)
        backScreenNode.position = SCNVector3(0, 0.16, 0.598)
        backScreenNode.eulerAngles = SCNVector3(-0.09, 0, 0)
        rigNode.addChildNode(backScreenNode)

        // Glowing LED eye plane — clearly visible inside the smoked-glass dome!
        let eyePlaneGeo = SCNPlane(width: 0.94, height: 0.70)
        eyePlaneGeo.materials = [visorEyeMaterial]
        eyeNode.geometry = eyePlaneGeo
        eyeNode.position = SCNVector3(0, 0.16, 0.778)
        eyeNode.renderingOrder = 10
        rigNode.addChildNode(eyeNode)

        // Outer curved smoked-glass dome OVER the LED eyes (catches real 3D specular highlights!)
        let domeGeo = SCNSphere(radius: 0.69)
        domeGeo.segmentCount = 80
        domeGeo.materials = [glassDome]
        domeNode.geometry = domeGeo
        domeNode.scale = SCNVector3(0.98, 0.79, 0.34)
        domeNode.position = SCNVector3(0, 0.16, 0.618)
        domeNode.eulerAngles = SCNVector3(-0.09, 0, 0)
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
        ceramicMaterial.clearCoat.contents = 0.0
        ceramicMaterial.clearCoatRoughness.contents = 0.25
        ceramicMaterial.emission.contents = NSColor.black
        ceramicMaterial.emission.intensity = 0.0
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

    private func applyBodyMetrics(_ metrics: BotBodyMetrics) {
        currentMetrics = metrics
        shellNode.scale = metrics.shellScale
        let vs = metrics.visorScale
        let vy = metrics.visorY
        let vz = metrics.visorZOffset
        bezelNode.position = SCNVector3(0, vy, 0.612 + vz)
        bezelNode.eulerAngles = SCNVector3(Double.pi / 2 - 0.09, 0, 0)
        bezelNode.scale = SCNVector3(1.04 * vs, 0.42, 0.82 * vs)
        backScreenNode.position = SCNVector3(0, vy, 0.598 + vz)
        backScreenNode.eulerAngles = SCNVector3(-0.09, 0, 0)
        backScreenNode.scale = SCNVector3(0.98 * vs, 0.78 * vs, 0.25)
        eyeNode.scale = SCNVector3(vs, vs, 1.0)
        domeNode.position = SCNVector3(0, vy, 0.618 + vz)
        domeNode.eulerAngles = SCNVector3(-0.09, 0, 0)
        domeNode.scale = SCNVector3(0.98 * vs, 0.79 * vs, 0.34)
        topRingNode.position = metrics.topRingPos
        backAccentNode.position = SCNVector3(0, 0.06, metrics.backAccentZ)
    }

    private func rebuildEars(style: CustomEarStyle, scale: Double, innerColor: String? = nil) {
        appliedEarStyle = style
        appliedEarScale = scale
        appliedEarInnerColor = innerColor
        Bot3DCustomGeometry.buildEars(
            style: style,
            scale: scale,
            innerColor: innerColor,
            metrics: currentMetrics,
            leftPivot: leftEarNode,
            rightPivot: rightEarNode,
            headbandNode: headbandNode,
            mats: materialSet
        )
    }

    private func rebuildAccessories(_ styles: [CustomAccessoryStyle]) {
        appliedAccessories = styles
        Bot3DCustomGeometry.buildAccessories(
            styles: styles,
            metrics: currentMetrics,
            parent: accessoryNode,
            mats: materialSet
        )
    }

    private var customPartAnimState = Bot3DCustomPartsV2.CustomPartAnimState()

    private func applyCustomPet(_ spec: CustomPetSpec?) {
        let sig = spec?.signature ?? ""
        guard sig != lastCustomSig else { return }
        lastCustomSig = sig
        guard let spec else {
            customPartAnimState = .init()
            appliedBodyShape = .classic
            Bot3DCustomPartsV2.updateShellGeometry(for: .classic, shellNode: shellNode, ceramicMaterial: ceramicMaterial)
            applyBodyMetrics(.forShape(.classic))
            if appliedEarStyle != .classic || appliedEarScale != 1.0 || appliedEarInnerColor != nil {
                rebuildEars(style: .classic, scale: 1.0, innerColor: nil)
            }
            if !appliedAccessories.isEmpty { rebuildAccessories([]) }
            customV2Node.childNodes.forEach { $0.removeFromParentNode() }
            appliedArmStyle = .classic
            Bot3DCustomPartsV2.buildArms(style: .classic, metrics: currentMetrics, leftArm: leftArmNode, rightArm: rightArmNode, mats: materialSet)
            applySkin(currentSkin)
            return
        }
        let shapeChanged = appliedBodyShape != spec.body.shape
        appliedBodyShape = spec.body.shape
        Bot3DCustomPartsV2.updateShellGeometry(for: spec.body.shape, shellNode: shellNode, ceramicMaterial: ceramicMaterial)
        applyBodyMetrics(.forShape(spec.body.shape))
        Bot3DCustomPartsV2.applyMaterials(
            spec: spec,
            ceramic: ceramicMaterial,
            titanium: titaniumMaterial,
            accent: accentMaterial,
            emissiveAccent: emissiveAccentMaterial
        )
        innerCoreNode.isHidden = spec.body.opacity > 0.85

        if shapeChanged || appliedEarStyle != spec.ears.style || appliedEarScale != spec.ears.scale || appliedEarInnerColor != spec.ears.innerColor {
            rebuildEars(style: spec.ears.style, scale: spec.ears.scale, innerColor: spec.ears.innerColor)
        }
        let nextAccs = spec.effectiveAccessories
        if shapeChanged || appliedAccessories != nextAccs {
            rebuildAccessories(nextAccs)
        }
        let nextArmStyle = spec.arms?.style ?? .classic
        appliedArmStyle = nextArmStyle
        Bot3DCustomPartsV2.buildArms(style: nextArmStyle, metrics: currentMetrics, leftArm: leftArmNode, rightArm: rightArmNode, mats: materialSet)

        customV2Node.childNodes.forEach { $0.removeFromParentNode() }
        Bot3DCustomPartsV2.buildForehead(forehead: spec.forehead, metrics: currentMetrics, parent: customV2Node)
        Bot3DCustomPartsV2.buildOutfit(outfit: spec.outfit, metrics: currentMetrics, parent: customV2Node, mats: materialSet)
        customPartAnimState = Bot3DCustomPartsV2.buildCustomParts(parts: spec.parts, metrics: currentMetrics, bodyRoot: customV2Node, leftArm: leftArmNode, rightArm: rightArmNode)
    }

    func apply(_ pose: Bot3DPose, customPet: CustomPetSpec? = nil) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        let customSpec = customPet ?? CustomPetStore.currentOverride
        if let customSpec {
            applyCustomPet(customSpec)
            if !customPartAnimState.isEmpty {
                Bot3DCustomPartsV2.updateAnimations(customPartAnimState, at: CACurrentMediaTime())
            }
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
        let eyeBaseY = Double(currentMetrics.visorY)
        let eyeBaseZ = 0.778 + Double(currentMetrics.visorZOffset)
        if case .neutral(_, let lx, let ly, _) = pose.mood, pose.visorLabel == nil {
            let vs = Double(currentMetrics.visorScale)
            let cx = max(-1.0, min(1.0, lx))
            let cy = max(-1.0, min(1.0, ly))
            eyeNode.position = SCNVector3(cx * 0.118 * vs, eyeBaseY - cy * 0.078 * vs, eyeBaseZ + 0.004)
            eyeNode.eulerAngles = SCNVector3(cy * 0.05, cx * 0.08, 0)
        } else {
            eyeNode.position = SCNVector3(0, eyeBaseY, eyeBaseZ)
            eyeNode.eulerAngles = SCNVector3(0, 0, 0)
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

        let armBaseX = Double(currentMetrics.armX)
        let armBaseY = Double(currentMetrics.armY) - (appliedEarStyle == .headphones ? 0.10 : 0.0)
        leftArmNode.eulerAngles = SCNVector3(-aFwdL, 0.08 * clAL, -0.62 * clAL)
        rightArmNode.eulerAngles = SCNVector3(-aFwdR, -0.08 * clAR, 0.62 * clAR)
        leftArmNode.position = SCNVector3(-armBaseX - clAL * 0.04, armBaseY + clAL * 0.06, aFwdL * 0.07)
        rightArmNode.position = SCNVector3(armBaseX + clAR * 0.04, armBaseY + clAR * 0.06, aFwdR * 0.07)
        let qMood = quantizeMood(pose.mood)
        let customVisorSig = customSpec.map { "\($0.visor.eyeColor)|\($0.visor.eyeGlow)|\($0.visor.eyeStyle.rawValue)|\($0.visor.blush)" } ?? ""
        if lastVisorKey == nil || lastVisorKey!.0 != qMood || lastVisorKey!.1 != pose.eyeColor || lastVisorKey!.2 != pose.visorLabel || lastVisorKey!.3 != customVisorSig {
            let tex: CGImage
            let cacheKeyStr = visorCacheKey(qMood, pose.eyeColor, pose.visorLabel).map { "\($0)|\(customVisorSig)" }
            if let key = cacheKeyStr, let cached = visorCache[key] {
                tex = cached
            } else {
                tex = Bot3DTextures.visor(mood: qMood, eyeColor: pose.eyeColor, label: pose.visorLabel, customVisor: customSpec?.visor)
                if let key = cacheKeyStr {
                    visorCache[key] = tex
                    visorCacheOrder.append(key)
                    if visorCacheOrder.count > maxVisorCacheEntries {
                        visorCache.removeValue(forKey: visorCacheOrder.removeFirst())
                    }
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
    private static var cache: [CacheKey: CGImage] = [:]
    private static var cacheOrder: [CacheKey] = []
    private static let maxCacheEntries = 8
    private static var uiCache: [CacheKey: CGImage] = [:]
    private static var uiCacheOrder: [CacheKey] = []
    private static let maxUICacheEntries = 16
    static var cacheHitCount: Int = 0
    static var cacheMissCount: Int = 0

    static func render(pose: Bot3DPose = Bot3DPose(mood: .neutral(blink: 0, lookX: 0, lookY: 0, sly: 0.35)), side: Int = 256, customPet: CustomPetSpec? = nil) -> CGImage? {
        let effectiveCustom = customPet ?? CustomPetStore.currentOverride
        let key = CacheKey(pose: pose, side: side, customSig: effectiveCustom?.signature ?? "")
        let isUIThumb = side <= 384
        if let hit = (isUIThumb ? uiCache[key] : cache[key]) {
            cacheHitCount += 1
            return hit
        }
        guard let renderer = Bot3DMetalSnapshotRenderer.shared else { return nil }
        cacheMissCount += 1
        let cg: CGImage? = autoreleasepool {
            renderer.render(pose: pose, side: side, customPet: effectiveCustom)
        }
        guard let cg else { return nil }
        if isUIThumb {
            uiCache[key] = cg
            uiCacheOrder.append(key)
            if uiCacheOrder.count > maxUICacheEntries {
                uiCache.removeValue(forKey: uiCacheOrder.removeFirst())
            }
        } else {
            cache[key] = cg
            cacheOrder.append(key)
            if cacheOrder.count > maxCacheEntries {
                cache.removeValue(forKey: cacheOrder.removeFirst())
            }
        }
        return cg
    }

    static var neutralPicture: CGImage? { render(side: 512) }
}
