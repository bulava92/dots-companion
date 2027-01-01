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


struct MotionClip {
    let marker = UUID()
    let start = ProcessInfo.processInfo.systemUptime
    let kind: Effect
    static let supported: Set<Effect> = [
        .wink, .inspect, .typing, .painting, .thinking, .wave, .nod,
        .hop, .bow, .doubleBlink, .tilt, .eyeSmile, .pirouette, .backflip
    ]
    static func supports(_ kind: Effect) -> Bool { supported.contains(kind) }
    var duration: Double {
        switch kind {
        case .wink: return 0.95
        case .doubleBlink: return 0.85
        case .nod: return 0.95
        case .hop: return 0.95
        case .bow: return 1.15
        case .eyeSmile: return 1.45
        case .tilt: return 1.45
        case .wave: return 1.45
        case .pirouette: return 1.15
        case .backflip: return 1.05
        case .inspect, .typing, .painting, .thinking: return 2.1
        default: return 1.2
        }
    }
}

struct OriginalMotionFace: View {
    let clip: MotionClip
    let size: Double
    var skin: BotSkin = .obsidian
    var eyeColor: BotEyeColor = .ice
    var visorLabel: String? = nil
    var ringAlert: Bool = false
    var workingGlow: Double = 0
    var nightDim: Bool = false
    var gaze: GazeState? = nil
    var hdrEnabled: Bool = false
    var musicActive: Bool = false
    var musicStartedAt: TimeInterval = 0
    var musicStoppedAt: TimeInterval? = nil
    var musicStopStartMix: Double = 1.0
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tick in
            let elapsed = max(0, ProcessInfo.processInfo.systemUptime - clip.start)
            let t = min(1.0, elapsed / clip.duration)
            let rawFade = min(1.0, t * 5.0, (1.0 - t) * 5.0)
            let fade = rawFade * rawFade * (3.0 - 2.0 * rawFade)
            let baseMix = 1.0 - fade
            let gx = Double(gaze?.look.x ?? 0)
            let gy = Double(gaze?.look.y ?? 0)
            let gAngles = botGazeAngles(lookX: gx, lookY: gy)
            let groove = musicActive
                ? MusicGrooveSample.sample(startedAt: musicStartedAt, stoppedAt: musicStoppedAt, stopStartMix: musicStopStartMix, at: tick.date.timeIntervalSinceReferenceDate)
                : nil
            let baseYaw = groove?.yaw ?? gAngles.yaw
            let basePitch = groove?.pitch ?? gAngles.pitch
            let baseRoll = groove?.roll ?? gAngles.roll
            let baseScaleY = groove?.scaleY ?? 1.0
            let pose = Self.sample(clip.kind, t: t, fade: fade)
            let blendedMood: VisorMood = {
                if let gr = groove, baseMix > 0.65 && gr.mix >= 0.20 {
                    return .music(gr.dt)
                }
                if case .neutral(let b, let lx, let ly, let s) = pose.mood {
                    return .neutral(blink: b, lookX: lx * fade + gx * baseMix, lookY: ly * fade + gy * baseMix, sly: s)
                }
                return pose.mood
            }()
            BotBodyFace(
                size: size,
                mood: blendedMood,
                skin: skin,
                eyeColor: eyeColor,
                visorLabel: visorLabel,
                ringAlert: ringAlert,
                yaw: pose.yaw + baseYaw * baseMix,
                pitch: pose.pitch + basePitch * baseMix,
                roll: pose.roll + baseRoll * baseMix,
                scaleX: pose.scaleX,
                scaleY: pose.scaleY * (1.0 - baseMix) + baseScaleY * baseMix,
                dx: pose.dx,
                dy: pose.dy,
                workingGlow: workingGlow,
                nightDim: nightDim,
                earL: pose.earL,
                earR: pose.earR,
                armL: pose.armL,
                armR: pose.armR,
                hdrEnabled: hdrEnabled,
                liveMetal: true
            )
        }
        .frame(width: size, height: size)
        .accessibilityLabel(L("Анимация \(CompanionBranding.name())", "\(CompanionBranding.name()) animation"))
    }

    private struct Pose {
        var mood: VisorMood
        var yaw: Double = 0
        var pitch: Double = 0
        var roll: Double = 0
        var scaleX: Double = 1
        var scaleY: Double = 1
        var dx: Double = 0
        var dy: Double = 0
        var earL: Double = 0
        var earR: Double = 0
        var armL: Double = 0
        var armR: Double = 0
    }

    private static func sample(_ kind: Effect, t: Double, fade: Double) -> Pose {
        switch kind {
        case .wink:
            let w = sin(t * .pi)
            return Pose(mood: .wink(w), yaw: 12 * w, pitch: -4 * w, roll: 8 * w, scaleX: 1 + 0.02 * w, scaleY: 1 - 0.02 * w, dy: -0.02 * w)
        case .doubleBlink:
            let b1 = exp(-pow((t - 0.24) / 0.065, 2))
            let b2 = exp(-pow((t - 0.56) / 0.065, 2))
            let b = min(1, max(b1, b2))
            return Pose(mood: .neutral(blink: b, lookX: 0, lookY: 0, sly: 0), pitch: 4 * b, scaleY: 1 - 0.02 * b)
        case .eyeSmile:
            let a = sin(t * .pi)
            return Pose(mood: .happy(a), yaw: 10 * sin(t * 2 * .pi) * fade, pitch: -5 * a, roll: -4 * sin(t * 2 * .pi) * fade, scaleX: 1 + 0.03 * a, scaleY: 1 - 0.02 * a, dy: -0.03 * a)
        case .tilt:
            let a = sin(t * .pi)
            return Pose(mood: .neutral(blink: 0, lookX: 0.65 * a, lookY: -0.15 * a, sly: 0.45 * a), yaw: 18 * a, roll: -14 * a, earL: 0.42 * a, earR: -0.28 * a, armL: 0.32 * a, armR: -0.15 * a)
        case .nod:
            let n = abs(sin(t * 2 * .pi)) * fade
            return Pose(mood: .neutral(blink: 0, lookX: 0, lookY: 0.35 * n, sly: 0.2 * fade), pitch: 18 * n, scaleX: 1 + 0.02 * n, scaleY: 1 - 0.04 * n, dy: 0.02 * n, earL: -0.22 * n, earR: -0.22 * n)
        case .wave:
            let rock = sin(t * 3 * .pi) * fade
            let waveHand = (0.85 + 0.45 * sin(t * 6 * .pi)) * fade
            return Pose(mood: .happy(fade), yaw: 20 * rock, roll: -11 * rock, dx: 0.02 * rock, dy: -0.025 * abs(rock), earL: 0.20 * fade, earR: 0.45 * fade, armL: 0.15 * fade, armR: waveHand)
        case .hop:
            if t < 0.18 {
                let q = sin((t / 0.18) * .pi)
                return Pose(mood: .neutral(blink: 0, lookX: 0, lookY: 0.2 * q, sly: 0), pitch: 8 * q, scaleX: 1 + 0.11 * q, scaleY: 1 - 0.12 * q, earL: -0.35 * q, earR: -0.35 * q, armL: -0.25 * q, armR: -0.25 * q)
            } else if t < 0.74 {
                let q = (t - 0.18) / 0.56
                let arc = sin(q * .pi)
                return Pose(mood: .happy(arc), pitch: -10 * arc, scaleX: 1 - 0.07 * arc, scaleY: 1 + 0.09 * arc, dy: -0.22 * arc, earL: 0.55 * arc, earR: 0.55 * arc, armL: 0.85 * arc, armR: 0.85 * arc)
            } else {
                let q = sin(((t - 0.74) / 0.26) * .pi)
                return Pose(mood: .happy(1 - (t - 0.74) / 0.26), pitch: 6 * q, scaleX: 1 + 0.10 * q, scaleY: 1 - 0.10 * q, earL: -0.20 * q, earR: -0.20 * q, armL: 0.25 * q, armR: 0.25 * q)
            }
        case .bow:
            let b = sin(t * .pi)
            return Pose(mood: .happy(b), pitch: 28 * b, scaleX: 1 + 0.03 * b, scaleY: 1 - 0.05 * b, dy: 0.04 * b, earL: -0.30 * b, earR: -0.30 * b, armL: -0.35 * b, armR: -0.35 * b)
        case .pirouette:
            let eased = t * t * (3 - 2 * t)
            let arc = sin(t * .pi)
            return Pose(mood: .happy(arc), yaw: 360.0 * eased, pitch: -6 * arc, scaleX: 1 - 0.03 * arc, scaleY: 1 + 0.04 * arc, dy: -0.14 * arc, earL: 0.35 * arc, earR: 0.35 * arc, armL: 0.90 * arc, armR: 0.90 * arc)
        case .backflip:
            let arc = sin(t * .pi)
            let flip = t < 0.15 ? 0 : min(1, (t - 0.15) / 0.68)
            let eased = flip * flip * (3 - 2 * flip)
            return Pose(mood: .happy(arc), pitch: -360.0 * eased, scaleX: 1 - 0.04 * arc, scaleY: 1 + 0.05 * arc, dy: -0.18 * arc, earL: 0.45 * arc, earR: 0.45 * arc, armL: 0.80 * arc, armR: 0.80 * arc)
        case .typing:
            let sf = fade * fade * (3 - 2 * fade)
            let bob = (0.5 - 0.5 * cos(t * 6 * .pi)) * sf
            return Pose(mood: .scan(t), yaw: 6 * sin(t * 2 * .pi) * sf, pitch: 6 * sf + 2.2 * bob, scaleY: 1 - 0.012 * bob)
        case .thinking:
            let a = sin(t * .pi)
            return Pose(mood: .thinking(t * 2.1), yaw: 20 * a, pitch: -12 * a, roll: 7 * a)
        case .inspect:
            let lean = sin(t * .pi)
            return Pose(mood: .scan(t), yaw: 16 * sin(t * 2 * .pi) * fade, pitch: 8 * lean, scaleX: 1 + 0.05 * lean, scaleY: 1 + 0.05 * lean)
        case .painting:
            let sw = sin(t * 3 * .pi) * fade
            return Pose(mood: .rainbow(t * 1.5), yaw: 16 * sw, roll: -8 * sw)
        default:
            return Pose(mood: .happy(fade))
        }
    }
}

/// Idle "alive" motion, rendered by Core Animation on the GPU (no per-frame SwiftUI work).
struct AmbientKeyframes {
    let breath: (CATransform3D, CATransform3D)
    let float: (CATransform3D, CATransform3D)
    let sway: (CATransform3D, CATransform3D)
    static let breathLeg = 1.8, floatLeg = 2.35, swayLeg = 3.15
}
func ambientKeyframes(pivot: CGPoint, anchor: CGPoint, up: CGFloat) -> AmbientKeyframes {
    let d = CGPoint(x: pivot.x - anchor.x, y: pivot.y - anchor.y)
    func about(_ m: CATransform3D) -> CATransform3D {
        CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-d.x, -d.y, 0), m),
                            CATransform3DMakeTranslation(d.x, d.y, 0))
    }
    let tilt = 1.1 * Double.pi / 180
    return AmbientKeyframes(
        breath: (about(CATransform3DMakeScale(1.005, 0.988, 1)), about(CATransform3DMakeScale(0.995, 1.012, 1))),
        float: (CATransform3DMakeTranslation(0, -1.3 * up, 0), CATransform3DMakeTranslation(0, 1.3 * up, 0)),
        sway: (about(CATransform3DMakeRotation(-tilt, 0, 0, 1)), about(CATransform3DMakeRotation(tilt, 0, 0, 1))))
}
func applyTransform(_ m: CATransform3D, _ v: CGPoint) -> CGPoint {
    CGPoint(x: v.x * m.m11 + v.y * m.m21 + m.m41, y: v.x * m.m12 + v.y * m.m22 + m.m42)
}
func hash01(_ i:Int,_ k:Double)->Double {
    let v=sin(Double(i)*12.9898+k*78.233)*43758.5453
    return v-floor(v)
}
func smoothstep(_ a:Double,_ b:Double,_ x:Double)->Double {
    let t=min(1,max(0,(x-a)/(b-a)))
    return t*t*(3-2*t)
}
/// Particle sizes scale with the figure but stay inside the transparent panel.
func particleScale(_ size:Double)->Double { min(1.0,max(0.56,size/96)) }
struct Confetti: View {
    let size:Double
    var elapsedOverride:Double?=nil
    static let duration=1.75
    @State private var start=Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let colors:[Color]=[.purple,.mint,.yellow,.pink,.orange,.cyan,Color(red:0.80,green:0.69,blue:0.98)]
    var body: some View {
        if reduceMotion {
            EmptyView()
        } else {
            TimelineView(.animation(minimumInterval:1.0/60.0)) { tick in
                let T=max(0,elapsedOverride ?? tick.date.timeIntervalSince(start))
                Canvas { ctx,box in Self.draw(ctx,box:box,T:T,k:particleScale(size)) }
            }
            .frame(width:240,height:240)
            .accessibilityHidden(true)
            .onAppear {start=Date()}
        }
    }
    static func draw(_ ctx:GraphicsContext,box:CGSize,T:Double,k:Double) {
        let t=T/duration
        guard t<1 else {return}
        let cx=box.width/2, cy=box.height/2
        // Soft pop ring at launch.
        if T<0.32 {
            let q=T/0.32
            var ring=ctx
            ring.opacity=(1-q)*0.55
            let r=(10+34*(1-pow(1-q,3)))*k
            ring.stroke(Path(ellipseIn:CGRect(x:cx-r,y:cy-r,width:r*2,height:r*2)),
                        with:.color(Color(red:0.86,green:0.78,blue:1.0)),lineWidth:max(0.8,2.2*(1-q)))
        }
        let drag=2.3, gravity=78.0*k
        let decay=(1-exp(-drag*T))/drag
        for i in 0..<34 {
            let r1=hash01(i,1), r2=hash01(i,2), r3=hash01(i,3), r4=hash01(i,4)
            let a = -Double.pi/2+(r1-0.5)*Double.pi*1.3
            let speed=(92+78*r2)*k
            let vx=cos(a)*speed, vy=sin(a)*speed-26*k
            let x=cx+vx*decay+sin(T*(4+3*r3)+r4*6)*3*k*T
            let y=cy+vy*decay+0.5*gravity*T*T
            let alpha=min(1,T*14)*(1-smoothstep(0.62,1,t+r4*0.08))
            guard alpha>0.01 else {continue}
            var p=ctx
            p.opacity=alpha
            p.translateBy(x:x,y:y)
            p.rotate(by:.degrees(r3*360+T*(r4>0.5 ? 420 : -360)))
            // Paper flutter: fake 3D tumble by squashing one axis.
            p.scaleBy(x:max(0.18,abs(cos(T*(5+5*r2)+r1*3))),y:1)
            let color=colors[i%colors.count]
            switch i%5 {
            case 0:
                let d=4.6*k
                p.fill(Path(ellipseIn:CGRect(x:-d/2,y:-d/2,width:d,height:d)),with:.color(color))
            case 1:
                let s=5.0*k
                var star=Path()
                star.move(to:CGPoint(x:0,y:-s));star.addLine(to:CGPoint(x:s*0.28,y:-s*0.28))
                star.addLine(to:CGPoint(x:s,y:0));star.addLine(to:CGPoint(x:s*0.28,y:s*0.28))
                star.addLine(to:CGPoint(x:0,y:s));star.addLine(to:CGPoint(x:-s*0.28,y:s*0.28))
                star.addLine(to:CGPoint(x:-s,y:0));star.addLine(to:CGPoint(x:-s*0.28,y:-s*0.28))
                star.closeSubpath()
                p.fill(star,with:.color(.yellow))
            default:
                let w=(i%3==0 ? 3.2 : 4.0)*k, h=(i%3==0 ? 9.0 : 7.0)*k
                p.fill(Path(roundedRect:CGRect(x:-w/2,y:-h/2,width:w,height:h),cornerRadius:1.2*k),with:.color(color))
            }
        }
    }
}
struct PetHearts: View {
    let size:Double
    var elapsedOverride:Double?=nil
    @State private var start=Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let items:[(symbol:String,color:Color,dx:Double,lift:Double,scale:Double,sway:Double,delay:Double)]=[
        ("heart.fill",.pink,-22,40,0.92,5,0.00),
        ("sparkle",.yellow,4,50,0.86,-4,0.07),
        ("heart.fill",Color(red:0.80,green:0.65,blue:1.0),22,36,0.84,6,0.12),
        ("heart.fill",Color(red:1.0,green:0.52,blue:0.78),-9,54,0.74,-5,0.20),
        ("sparkle",.mint,15,44,0.78,4,0.26),
        ("heart.fill",.pink,2,58,0.66,-3,0.33)
    ]
    var body: some View {
        TimelineView(.animation(minimumInterval:1.0/60.0)) { tick in
            let elapsed=max(0,elapsedOverride ?? tick.date.timeIntervalSince(start))
            let k=particleScale(size)
            ZStack {
                ForEach(items.indices,id:\.self) { i in
                    let item=items[i]
                    let p=min(1.0,max(0.0,(elapsed-item.delay)/1.2))
                    let eased=1-pow(1-p,2.4)
                    let wave=reduceMotion ? 0 : sin(p * .pi*2.4)*item.sway*k
                    // Pop in with a slight overshoot, then drift and fade.
                    let pop=p<0.18 ? (p/0.18)*1.18 : 1.18-0.18*smoothstep(0.18,0.4,p)
                    Image(systemName:item.symbol)
                        .font(.system(size:14*item.scale*k,weight:.semibold))
                        .foregroundStyle(item.color)
                        .shadow(color:item.color.opacity(0.45),radius:2.5*k)
                        .scaleEffect(p==0 ? 0.01 : pop*(1-0.25*p))
                        .offset(x:item.dx*k*(0.3+0.7*eased)+wave,y:-item.lift*k*eased)
                        .opacity(p==0 ? 0 : min(1,p*6)*(1-smoothstep(0.55,1,p)))
                }
            }
            .frame(width:200,height:200)
        }
        .accessibilityHidden(true)
        .onAppear {start=Date()}
    }
}
struct PetGestureDetector {
    private var lastAngle: Double?
    private var lastTime: TimeInterval = 0
    private var sweepStart: TimeInterval = 0
    private var accumulatedAngle: Double = 0
    private var lastDirection = 0
    private var lastTriggerAt: TimeInterval = -.infinity
    mutating func reset() {
        lastAngle = nil
        accumulatedAngle = 0
        lastDirection = 0
        sweepStart = 0
    }
    mutating func feed(point: CGPoint?, center: CGPoint?, now: TimeInterval) -> Bool {
        guard let point, let center else { reset(); return false }
        if now - lastTriggerAt < 4.0 { reset(); return false }
        if lastAngle != nil && now - lastTime > 0.45 { reset() }
        let dx = Double(point.x - center.x)
        let dy = Double(point.y - center.y)
        let radius = hypot(dx, dy)
        guard radius >= 8.0 else { return false }
        let angle = atan2(dy, dx)
        lastTime = now
        guard let prev = lastAngle else {
            lastAngle = angle
            sweepStart = now
            return false
        }
        lastAngle = angle
        var delta = angle - prev
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        if abs(delta) < 0.04 { return false }
        if abs(delta) > 1.6 { reset(); lastAngle = angle; sweepStart = now; return false }
        let dir = delta > 0 ? 1 : -1
        if lastDirection != 0 && dir != lastDirection {
            accumulatedAngle = delta
            lastDirection = dir
            sweepStart = now
            return false
        }
        if lastDirection == 0 {
            lastDirection = dir
            sweepStart = now
        }
        accumulatedAngle += delta
        if now - sweepStart > 2.6 {
            accumulatedAngle = delta
            sweepStart = now
            return false
        }
        if abs(accumulatedAngle) >= 2 * .pi * 1.15 {
            reset()
            lastTriggerAt = now
            return true
        }
        return false
    }
}
struct Regions: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { _, b in b } }
}
extension View {
    func region(_ name: String) -> some View {
        background(GeometryReader { g in Color.clear.preference(key: Regions.self, value: [name:g.frame(in:.named("overlay"))]) })
    }
}
struct OverlayView: View {
    @ObservedObject var app: Companion
    @ObservedObject private var petLink = PetLinkManager.shared
    @ObservedObject private var livePortrait = LivePortraitStore.shared
    let regions: ([String: CGRect]) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var activeVisualSize: Double {
        livePortrait.expectsPortraitOnScreen ? livePortrait.portraitSize : app.size
    }
    private var portraitEventToken: String {
        if let run = app.signature {
            switch run.motion {
            case .heart: return "heart-\(run.id)"
            case .doze: return "doze-\(run.id)"
            default: return "smile-\(run.id)"
            }
        }
        if let clip = app.originalClip {
            switch clip.kind {
            case .wink: return "wink-\(clip.marker)"
            case .hop, .pirouette, .backflip, .confetti: return "smile-\(clip.marker)"
            default: return "kiss-\(clip.marker)"
            }
        }
        if app.petHearts { return "pet-hearts" }
        if app.burst { return "smile-burst" }
        return ""
    }
    var body: some View {
        let sz = activeVisualSize
        let still = reduceMotion || app.dragging
        let hovered = !still && app.hoveringFace
        let dropHot = !reduceMotion && app.dropTargeted
        let hoverScale = dropHot ? 1.09 : (hovered ? 1.02 : 1.0)
        let hoverLift = dropHot ? -6.0 : (hovered ? -3.0 : 0.0)
        let popScale = (!reduceMotion && app.burst) ? 1.03 : 1.0
        let bounceX = (!reduceMotion && app.landingBounce) ? 1.06 : 1.0
        let bounceY = (!reduceMotion && app.landingBounce) ? 0.93 : 1.0
        VStack(alignment: .trailing, spacing: 8) {
            ZStack(alignment:.bottomTrailing) {
                Group {
                    if livePortrait.enabled, let pack = livePortrait.loadedPack {
                        LivePortraitOverlayHost(
                            renderSize: sz * max(1, hoverScale * popScale * max(bounceX * app.impactScaleX, bounceY * app.impactScaleY)),
                            pack: pack,
                            colors: livePortrait.colors(for: pack.id),
                            frameStyle: livePortrait.frameStyle,
                            idleEmotionsEnabled: livePortrait.idleEmotionsEnabled,
                            hairPhysicsEnabled: livePortrait.hairPhysicsEnabled,
                            motionSensorEnabled: livePortrait.motionSensorEnabled,
                            lipSyncEnabled: livePortrait.lipSyncEnabled,
                            hdrEnabled: livePortrait.hdrEnabled,
                            hdrHighlights: livePortrait.hdrHighlights,
                            hdrFrameGlow: livePortrait.hdrFrameGlow,
                            dragTiltDeg: reduceMotion ? 0 : app.dragTilt,
                            hovered: hovered,
                            reactionRequest: livePortrait.reactionRequest,
                            companionEventToken: portraitEventToken
                        )
                        .frame(width: sz, height: sz)
                        .accessibilityLabel(pack.name)
                        .transition(.identity)
                    } else if livePortrait.expectsPortraitOnScreen {
                        Color.clear
                            .frame(width: sz, height: sz)
                            .transition(.identity)
                    } else {
                        let isMusicMode = app.musicVisible && !app.onCallIndicator && !app.lowBattery
                        if let run=app.signature { SignatureFace(run:run,size:app.size,skin:app.skin,eyeColor:app.effectiveEyeColor,visorLabel:app.activeVisorLabel,ringAlert:app.ringAlertActive,nightDim:app.nightVisorActive,gaze:app.gaze,hdrEnabled:app.hdrGlow,musicActive:isMusicMode,musicStartedAt:app.musicStartedAt,musicStoppedAt:app.musicStoppedAt,musicStopStartMix:app.musicStopStartMix).id(run.id).transition(.identity) }
                        else if let clip=app.originalClip { OriginalMotionFace(clip:clip,size:app.size,skin:app.skin,eyeColor:app.effectiveEyeColor,visorLabel:app.activeVisorLabel,ringAlert:app.ringAlertActive,workingGlow:app.isWorking ? 1 : 0,nightDim:app.nightVisorActive,gaze:app.gaze,hdrEnabled:app.hdrGlow,musicActive:isMusicMode,musicStartedAt:app.musicStartedAt,musicStoppedAt:app.musicStoppedAt,musicStopStartMix:app.musicStopStartMix).id(clip.marker).transition(.identity) }
                        else if let e=app.stillExpression { ExpressionFace(expression:e,size:app.size,skin:app.skin,eyeColor:app.effectiveEyeColor,nightDim:app.nightVisorActive,hdrEnabled:app.hdrGlow).transition(.identity) }
                        else if app.petHearts {
                            let a = botGazeAngles(lookX: Double(app.gaze.look.x), lookY: Double(app.gaze.look.y))
                            BotBodyFace(size:app.size,mood:.happy(1),skin:app.skin,eyeColor:app.effectiveEyeColor,visorLabel:app.activeVisorLabel,ringAlert:app.ringAlertActive,yaw:a.yaw,pitch:a.pitch,roll:a.roll,workingGlow:app.isWorking ? 1 : 0,nightDim:app.nightVisorActive,hdrEnabled:app.hdrGlow,hdrIntensity:app.hdrIntensity,liveMetal:true).transition(.identity)
                        }
                        else if isMusicMode {
                            MusicGrooveFace(size:app.size,skin:app.skin,eyeColor:app.effectiveEyeColor,visorLabel:app.activeVisorLabel,ringAlert:app.ringAlertActive,workingGlow:app.isWorking ? 1 : 0,playing:app.musicPlaying,entryLook:app.musicEntryLook,startedAt:app.musicStartedAt,stoppedAt:app.musicStoppedAt,stopStartMix:app.musicStopStartMix,nightDim:app.nightVisorActive,hdrEnabled:app.hdrGlow,hdrIntensity:app.hdrIntensity).transition(.identity)
                        }
                        else {
                            LiveGazeFace(size:app.size,skin:app.skin,eyeColor:app.effectiveEyeColor,visorLabel:app.activeVisorLabel,ringAlert:app.ringAlertActive,sleepy:app.lowBattery,blink:app.blink,sly:(hovered || app.dropTargeted) ? 0.92 : 0.35,gaze:app.gaze,workingGlow:app.isWorking ? 1 : 0,nightDim:app.nightVisorActive,hdrEnabled:app.hdrGlow,hdrIntensity:app.hdrIntensity)
                                .frame(width:app.size,height:app.size)
                                .accessibilityLabel(CompanionBranding.name())
                                .transition(.identity)
                        }
                    }
                }
                .transaction { tx in tx.disablesAnimations = false }
                .region("face")
                .scaleEffect(x: hoverScale * popScale * bounceX * app.impactScaleX, y: hoverScale * popScale * bounceY * app.impactScaleY, anchor: .center)
                .rotationEffect(.degrees(reduceMotion ? 0 : app.dragTilt), anchor: .top)
                .offset(y: hoverLift)
                .animation(.spring(response: 0.30, dampingFraction: 0.72), value: hovered)
                .animation(.interactiveSpring(response: 0.20, dampingFraction: 0.62), value: app.dragTilt)
                .animation(.spring(response: 0.32, dampingFraction: 0.46), value: app.landingBounce)
                .animation(.spring(response: 0.24, dampingFraction: 0.44), value: app.impactScaleX)
                .animation(.spring(response: 0.36, dampingFraction: 0.55), value: app.burst)
                .overlay {
                    ZStack {
                        if app.dropTargeted {
                            let ringColor = app.dropSendMode
                                ? Color(red: 0.22, green: 0.74, blue: 1.0)
                                : Color(red: 1.0, green: 0.72, blue: 0.24)
                            let ringDiameter = sz * hoverScale * 1.10
                            let ringCenterY = hoverLift - (hoverScale - 1.0) * sz * 0.5
                            Circle()
                                .strokeBorder(ringColor.opacity(0.92), style: StrokeStyle(lineWidth: app.dropSendMode ? 3.0 : 2.2, dash: app.dropSendMode ? [] : [6, 4]))
                                .frame(width: ringDiameter, height: ringDiameter)
                                .shadow(color: ringColor.opacity(0.75), radius: app.dropSendMode ? 14 : 10)
                                .offset(y: ringCenterY)
                                .transition(.scale(scale: 0.82).combined(with: .opacity))
                            if !app.dropBadgeText.isEmpty {
                                HStack(spacing: 4) {
                                    Image(systemName: app.dropSendMode ? "paperplane.fill" : "tray.and.arrow.down.fill")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(ringColor)
                                    Text(app.dropBadgeText)
                                        .font(.system(size: 10, weight: .semibold))
                                        .lineLimit(1)
                                }
                                .fixedSize()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule()
                                        .fill(Color.black.opacity(0.82))
                                        .overlay(Capsule().fill(ringColor.opacity(0.18)))
                                )
                                .overlay(Capsule().strokeBorder(ringColor.opacity(0.92), lineWidth: 1.2))
                                .shadow(color: ringColor.opacity(0.50), radius: 7)
                                .offset(y: ringCenterY - ringDiameter * 0.5 - 17)
                                .transition(.opacity.combined(with: .scale(scale: 0.88)))
                            }
                        } else if let progress = app.transferRingProgress {
                            let ringColor = Color(red: 0.22, green: 0.74, blue: 1.0)
                            let ringDiameter = sz * hoverScale * 1.10
                            let ringCenterY = hoverLift - (hoverScale - 1.0) * sz * 0.5
                            let remaining = max(0.0, min(1.0, 1.0 - progress))
                            ZStack {
                                Circle()
                                    .stroke(ringColor.opacity(0.14), lineWidth: 2.0)
                                Circle()
                                    .trim(from: 0, to: remaining)
                                    .stroke(ringColor.opacity(0.92), style: StrokeStyle(lineWidth: 3.0, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                    .shadow(color: ringColor.opacity(0.75), radius: 12)
                                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: remaining)
                            }
                            .frame(width: ringDiameter, height: ringDiameter)
                            .offset(y: ringCenterY)
                            .transition(.opacity)
                        }
                        if app.burst { Confetti(size: sz).offset(y: -sz * 0.12) }
                        if app.petHearts { PetHearts(size: sz).offset(y: -sz * 0.22) }
                    }
                    .allowsHitTesting(false)
                }
                .animation(.spring(response: 0.24, dampingFraction: 0.72), value: app.dropTargeted)
                .animation(.spring(response: 0.22, dampingFraction: 0.74), value: app.dropSendMode)
                if petLink.unreadCount > 0 && !app.dropTargeted && app.transferRingProgress == nil {
                    let badgeH: CGFloat = sz <= 48 ? 16 : (sz <= 76 ? 19 : 22)
                    let label = petLink.unreadCount > 9 ? "9+" : "\(petLink.unreadCount)"
                    let badgeY = hoverLift - (hoverScale - 1.0) * sz * 0.5 - sz + badgeH * 0.85
                    Group {
                        if app.hdrUnreadBadge && !app.nightVisorActive {
                            let badgeW = HDRUnreadBadgeView.badgeWidth(label: label, badgeH: badgeH)
                            let pad = HDRUnreadBadgeView.glowPad
                            Color.clear
                                .frame(width: badgeW, height: badgeH)
                                .overlay {
                                    HDRUnreadBadgeView(
                                        label: label,
                                        badgeH: badgeH,
                                        intensity: app.hdrIntensity,
                                        nightDim: app.nightVisorActive
                                    )
                                    .frame(width: badgeW + pad * 2, height: badgeH + pad * 2)
                                }
                        } else {
                            Text(label)
                                .font(.system(size: badgeH * 0.58, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, label.count > 1 ? 5 : 0)
                                .frame(minWidth: badgeH, minHeight: badgeH)
                                .background(
                                    Capsule()
                                        .fill(Color(red: 1.0, green: 0.28, blue: 0.36))
                                )
                                .overlay(Capsule().stroke(Color.white.opacity(0.90), lineWidth: 1.5))
                                .shadow(color: Color(red: 1.0, green: 0.28, blue: 0.36).opacity(0.68), radius: 7, y: 1)
                        }
                    }
                    .offset(x: 2, y: badgeY)
                    .allowsHitTesting(false)
                    .transition(.scale(scale: 0.55).combined(with: .opacity))
                }
                if app.dictating {
                    DictationBadge(size: sz <= 48 ? 16 : (sz <= 76 ? 19 : 22))
                        .offset(x: 2, y: 2)
                        .allowsHitTesting(false)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else if app.micMuted {
                    let badgeSize: CGFloat = sz <= 48 ? 16 : (sz <= 76 ? 19 : 22)
                    ZStack {
                        Circle()
                            .fill(Color(red: 0.92, green: 0.22, blue: 0.24))
                            .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.5))
                            .shadow(color: Color.red.opacity(0.55), radius: 5, y: 1)
                        Image(systemName: "mic.slash.fill")
                            .font(.system(size: badgeSize * 0.52, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: badgeSize, height: badgeSize)
                    .offset(x: 2, y: 2)
                    .allowsHitTesting(false)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }.frame(width:max(150,sz+24),height:max(138,sz+12),alignment:.bottomTrailing)
            .animation(.spring(response: 0.24, dampingFraction: 0.72), value: app.micMuted)
            .animation(.spring(response: 0.24, dampingFraction: 0.72), value: app.dictating)
            .animation(.spring(response: 0.24, dampingFraction: 0.68), value: petLink.unreadCount)
        }.padding(.trailing, livePortrait.expectsPortraitOnScreen ? 20 : 83).padding(.bottom, livePortrait.expectsPortraitOnScreen ? 16 : 35)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottomTrailing)
        .coordinateSpace(name:"overlay")
        .onPreferenceChange(Regions.self,perform:regions)
    }
}
final class DragHost: NSHostingView<OverlayView> {
    var left: ((NSEvent) -> Void)?
    var drag: (() -> Void)?
    var up: (() -> Void)?
    var right: ((NSEvent) -> Void)?
    var onDropHoverChanged: ((Bool) -> Void)?
    var onDropPasteboard: ((NSPasteboard) -> Bool)?

    required init(rootView: OverlayView) {
        super.init(rootView: rootView)
        registerForDraggedTypes([.fileURL, .png, .tiff, .URL, .string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) { left?(event) }
    override func mouseDragged(with event:NSEvent) {drag?()}
    override func mouseUp(with event:NSEvent) {up?()}
    override func rightMouseDown(with event: NSEvent) { right?(event) }
    override func hitTest(_ point: NSPoint) -> NSView? { self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var suppressedActivationForDrag = false

    private func beginDragActivationGuard() {
        guard !suppressedActivationForDrag, !NSApp.isActive, NSApp.activationPolicy() == .accessory else { return }
        if NSApp.setActivationPolicy(.prohibited) {
            suppressedActivationForDrag = true
        }
    }

    private func endDragActivationGuard() {
        guard suppressedActivationForDrag else { return }
        suppressedActivationForDrag = false
        _ = NSApp.setActivationPolicy(.accessory)
        if let w = window {
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            w.level = .petOverlay
            w.orderFrontRegardless()
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        beginDragActivationGuard()
        onDropHoverChanged?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        beginDragActivationGuard()
        onDropHoverChanged?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        endDragActivationGuard()
        onDropHoverChanged?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        endDragActivationGuard()
        onDropHoverChanged?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let handled = onDropPasteboard?(sender.draggingPasteboard) ?? false
        endDragActivationGuard()
        onDropHoverChanged?(false)
        return handled
    }
}
final class FloatingFigure: NSPanel {
    var allowsKeyFocus = false
    var onResignKey: (() -> Void)?
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?)->NSRect {frameRect}
    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }
    override func cancelOperation(_ sender: Any?) {
        if let onEscape { onEscape() } else { super.cancelOperation(sender) }
    }
    override func orderOut(_ sender: Any?) {
        allowsKeyFocus = false
        onResignKey = nil
        onEscape = nil
        super.orderOut(sender)
    }
}
let resultTailHeight:CGFloat=8
struct ResultTail:Equatable {
    var x:CGFloat=34
    var pointsDown=true
}
struct SpeechBubbleShape:Shape {
    let tail:ResultTail
    func path(in rect:CGRect)->Path {
        let w=rect.width,h=rect.height-resultTailHeight
        guard w>44,h>32 else {return Path(roundedRect:rect,cornerRadius:12)}
        let r:CGFloat=16, x=min(max(tail.x,24),w-24)
        func pt(_ xx:CGFloat,_ yy:CGFloat)->CGPoint {
            CGPoint(x:rect.minX+xx,y:rect.minY+(tail.pointsDown ? yy : rect.height-yy))
        }
        return Path { p in
            p.move(to:pt(r,0));p.addLine(to:pt(w-r,0))
            p.addQuadCurve(to:pt(w,r),control:pt(w,0));p.addLine(to:pt(w,h-r))
            p.addQuadCurve(to:pt(w-r,h),control:pt(w,h));p.addLine(to:pt(x+9,h))
            p.addCurve(to:pt(x+2,h+resultTailHeight-1),control1:pt(x+5,h),control2:pt(x+4,h+resultTailHeight-1))
            p.addQuadCurve(to:pt(x-2,h+resultTailHeight-1),control:pt(x,h+resultTailHeight+1))
            p.addCurve(to:pt(x-8,h),control1:pt(x-4,h+resultTailHeight-1),control2:pt(x-4,h))
            p.addLine(to:pt(r,h));p.addQuadCurve(to:pt(0,h-r),control:pt(0,h))
            p.addLine(to:pt(0,r));p.addQuadCurve(to:pt(r,0),control:pt(0,0))
            p.closeSubpath()
        }
    }
}
final class ResultCardMotion:ObservableObject {
    @Published var tail=ResultTail()
    @Published var hovering=false
    @Published var closeHovering=false
    @Published var copyHovering=false
    @Published var canCopy=true
    @Published var speakHovering=false
    @Published var canSpeak=false
    @Published var speakTextValue:String?=nil
    @Published var copied=false
    @Published var pressing=false
    @Published var chatHovering=false
    @Published var chatPressing=false
    @Published var canReply=false
    @Published var canOpenChat=false
    @Published var cardHovering=false
    @Published var replyOpen=false
    var onSendReply:((String) -> Void)?
    var onCloseReply:(() -> Void)?
}
let resultInset:CGFloat=17
let resultButtonHeight:CGFloat=33
let resultButtonWidth:CGFloat=158
struct ResultVibrancy:NSViewRepresentable {
    func makeNSView(context:Context)->NSVisualEffectView {
        let v=NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance=NSAppearance(named:.darkAqua)
        return v
    }
    func updateNSView(_ view:NSVisualEffectView,context:Context) {}
}
struct Bubble: View {
    let text: String
    let width: CGFloat
    let style:CardStyle
    var targetName:String?=nil
    var eyeColor:BotEyeColor = .ice
    var lifetime:Double?=nil
    var postedAt:Date?=nil
    var senderName:String?=nil
    var showReplyButton:Bool=false
    var allowChatAction:Bool=true
    var reactionEffect:String?=nil
    var opensFinder:Bool {targetName != nil}
    var messageLines:(primary:String,secondary:String?) {
        let parts=text.split(separator:"\n",maxSplits:1,omittingEmptySubsequences:false)
        return (parts.first.map(String.init) ?? text,parts.count>1 ? String(parts[1]) : nil)
    }
    var actionTitle:String {opensFinder ? LT("Показать в Finder") : LT("Открыть чат")}
    private let ink=Color(red:0.96,green:0.97,blue:0.99)
    private let muted=Color(red:0.68,green:0.71,blue:0.78)
    private var ledAccent: Color {
        switch style {
        case .note: return eyeColor.swiftUIColor
        case .praise: return Color(red:0.40,green:0.95,blue:0.76)
        case .reminder: return Color(red:0.56,green:0.80,blue:1.0)
        case .important: return Color(red:1.0,green:0.68,blue:0.32)
        case .result: return eyeColor.swiftUIColor
        }
    }
    @ObservedObject var motion=ResultCardMotion()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var resultCard:some View {
        VStack(alignment:.leading,spacing:7) {
            CardHeaderRow(style:.result,accent:ledAccent,postedAt:postedAt,motion:motion)
            VStack(alignment:.leading,spacing:2) {
                Text(verbatim:messageLines.primary)
                    .font(.system(size:13.5,weight:.medium,design:.rounded)).foregroundStyle(ink)
                    .lineSpacing(2).frame(maxWidth:.infinity,alignment:.leading)
                    .fixedSize(horizontal:false,vertical:true)
                if let secondary=messageLines.secondary {
                    Text(verbatim:secondary).font(.system(size:12,design:.rounded)).foregroundStyle(muted)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            if let targetName {
                HStack(spacing:7) {
                    Image(systemName:targetName.lowercased().hasSuffix(".zip") ? "doc.zipper" : "doc").font(.system(size:12))
                        .foregroundStyle(muted)
                        .accessibilityHidden(true)
                    Text(verbatim:targetName).font(.system(size:11.5))
                        .foregroundStyle(muted).lineLimit(1).truncationMode(.middle)
                        .help(targetName)
                    Spacer(minLength:0)
                }
                .padding(.top,1)
            }
            if opensFinder || allowChatAction {
                HStack(spacing:0) {
                    HStack(spacing:7) {
                        if opensFinder {
                            Image(nsImage:NSWorkspace.shared.icon(forFile:"/System/Library/CoreServices/Finder.app"))
                                .resizable().scaledToFit().frame(width:15,height:15)
                                .saturation(0).opacity(0.88).accessibilityHidden(true)
                        } else {
                            Image(systemName:"bubble.left").font(.system(size:11)).accessibilityHidden(true)
                        }
                        Text(actionTitle).font(.system(size:11.5,weight:.medium)).lineLimit(1).layoutPriority(2)
                        Spacer(minLength:1)
                    }
                    .padding(.horizontal,10)
                    .frame(width:min(resultButtonWidth,max(0,width-2*resultInset)),height:resultButtonHeight)
                    .foregroundStyle(motion.hovering || motion.pressing ? Color.white : ink)
                    .background {
                        let btnShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                        let accent = eyeColor.swiftUIColor
                        btnShape
                            .fill(Color.white.opacity(motion.pressing ? 0.22 : motion.hovering ? 0.16 : 0.06))
                            .overlay(btnShape.fill(accent.opacity(motion.pressing ? 0.24 : motion.hovering ? 0.16 : 0)))
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                (motion.hovering || motion.pressing ? eyeColor.swiftUIColor : Color.white)
                                    .opacity(motion.pressing ? 0.78 : motion.hovering ? 0.62 : 0.18),
                                lineWidth: motion.hovering || motion.pressing ? 1.0 : 0.8
                            )
                    )
                    .shadow(color: eyeColor.swiftUIColor.opacity(motion.hovering || motion.pressing ? 0.38 : 0), radius: 5)
                    .accessibilityElement(children:.combine)
                    .accessibilityAddTraits(.isButton)
                    Spacer(minLength:0)
                }
                .padding(.top,2)
            }
        }
        .padding(resultInset).frame(width:width)
        .padding(motion.tail.pointsDown ? .bottom : .top,resultTailHeight)
        .background(VisorGlass(shape:SpeechBubbleShape(tail:motion.tail),accent:eyeColor.swiftUIColor))
        .modifier(CardEntrance(tail:motion.tail,width:width))
        .animation(reduceMotion ? nil : .easeOut(duration:0.14),value:motion.cardHovering)
        .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:motion.hovering)
        .animation(reduceMotion ? nil : .easeOut(duration:0.10),value:motion.pressing)
        .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:motion.closeHovering)
        .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:motion.copyHovering)
        .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:motion.copied)
    }
    @ViewBuilder var body: some View {
        if style == .result {
            resultCard.accessibilityIdentifier("companion-card")
        } else {
            NoteCardView(text:text,width:width,style:style,accent:ledAccent,lifetime:lifetime,postedAt:postedAt,senderName:senderName,showReplyButton:showReplyButton,reactionEffect:reactionEffect,motion:motion)
                .accessibilityIdentifier("companion-card")
        }
    }
}
func bubbleFrame(avatar:CGRect,bounds:CGRect,size:CGSize,gap:CGFloat=9,avoid:[CGRect]=[])->CGRect {
    let inset:CGFloat=7
    let safe=bounds.insetBy(dx:inset,dy:inset)
    let w=min(size.width,safe.width),h=min(size.height,safe.height)
    let avoidAbove=avoid.filter{$0.midY >= avatar.midY}
    let avoidBelow=avoid.filter{$0.midY < avatar.midY}
    let aboveAnchor=avoidAbove.map(\.maxY).max() ?? avatar.maxY
    let belowAnchor=avoidBelow.map(\.minY).min() ?? avatar.minY
    let above=max(avatar.maxY,aboveAnchor)+gap
    let below=min(avatar.minY,belowAnchor)-gap-h
    let aboveFits = above+h <= safe.maxY
    let belowFits = below >= safe.minY
    let y:CGFloat
    if avoidAbove.isEmpty && !avoidBelow.isEmpty && aboveFits {
        y = above
    } else if avoidBelow.isEmpty && !avoidAbove.isEmpty && belowFits {
        y = below
    } else if aboveFits {
        y = above
    } else if belowFits {
        y = below
    } else {
        y = (safe.maxY - aboveAnchor > belowAnchor - safe.minY) ? above : below
    }
    let x=min(max(avatar.midX-w/2,safe.minX),safe.maxX-w)
    return CGRect(x:x,y:min(max(y,safe.minY),safe.maxY-h),width:w,height:h)
}
func speechPlacement(avatar:CGRect,bounds:CGRect,size:CGSize,avoid:[CGRect]=[])->(frame:CGRect,tail:ResultTail) {
    var frame=bubbleFrame(avatar:avatar,bounds:bounds,size:size,gap:4,avoid:avoid)
    let safe=bounds.insetBy(dx:7,dy:7)
    frame.origin.x=min(max(safe.minX,avatar.midX-34),safe.maxX-frame.width)
    let x=min(max(avatar.midX-frame.minX,24),max(24,frame.width-24))
    return (frame,ResultTail(x:x,pointsDown:frame.midY>=avatar.midY))
}
func resultCardBounds(_ bounds:NSRect,flipped:Bool,tail:ResultTail)->NSRect {
    let insetAtMinY=flipped ? !tail.pointsDown : tail.pointsDown
    return NSRect(x:bounds.minX,y:bounds.minY+(insetAtMinY ? resultTailHeight : 0),
                  width:bounds.width,height:max(0,bounds.height-resultTailHeight))
}
func resultFooterRect(_ bounds:NSRect, flipped:Bool,tail:ResultTail) -> NSRect {
    let card=resultCardBounds(bounds,flipped:flipped,tail:tail)
    let width=min(resultButtonWidth,max(0,card.width-2*resultInset))
    return NSRect(x:card.minX+resultInset,
           y:flipped ? card.maxY-resultInset-resultButtonHeight : card.minY+resultInset,
           width:width,height:resultButtonHeight)
}
final class CardHost: NSHostingView<Bubble> {
    var dismiss:(() -> Void)?
    var onCardTap:(() -> Void)?
    var onHoverChanged:((Bool) -> Void)?
    var showResult:(() -> Void)?
    var openMiniChat:(() -> Void)?
    var copyText:(() -> Void)?
    var speakText:(() -> Void)?
    private var resultPressed=false
    private var chatPressed=false
    private var bodyPressed=false
    private var buttonCursor=false
    private var hoverArea:NSTrackingArea?
    private var copiedResetTask:Task<Void,Never>?
    private func headerSlotRect(_ slotFromRight: Int) -> NSRect {
        let inset: CGFloat = rootView.style == .result ? resultInset : 14
        let topInset: CGFloat = rootView.style == .result ? resultInset : 12
        let card = resultCardBounds(bounds, flipped: isFlipped, tail: rootView.motion.tail)
        let x = card.maxX - inset - 22 - CGFloat(slotFromRight) * 26
        let y = isFlipped ? card.minY + topInset : card.maxY - topInset - 22
        return NSRect(x: x, y: y, width: 22, height: 22)
    }
    private var closeRect: NSRect { headerSlotRect(0) }
    private var copyRect: NSRect { headerSlotRect(1) }
    private var speakRect: NSRect { headerSlotRect(copyText != nil ? 2 : 1) }
    private var peerChatRect: NSRect {
        headerSlotRect(1 + (copyText != nil ? 1 : 0) + (speakText != nil ? 1 : 0))
    }
    private var peerReplyRect: NSRect {
        let base = 1 + (copyText != nil ? 1 : 0) + (speakText != nil ? 1 : 0)
        return headerSlotRect(base + (openMiniChat != nil ? 1 : 0))
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        if speakText != nil { addCursorRect(speakRect,cursor:.pointingHand) }
        if copyText != nil { addCursorRect(copyRect,cursor:.pointingHand) }
        if showResult != nil || dismiss != nil { addCursorRect(closeRect,cursor:.pointingHand) }
        if onCardTap != nil && !rootView.motion.replyOpen { addCursorRect(resultCardBounds(bounds,flipped:isFlipped,tail:rootView.motion.tail),cursor:.pointingHand) }
        if openMiniChat != nil && rootView.style != .result { addCursorRect(peerChatRect,cursor:.pointingHand) }
        guard showResult != nil else {return}
        addCursorRect(rootView.style == .result ? resultFooterRect(bounds,flipped:isFlipped,tail:rootView.motion.tail) : peerReplyRect,cursor:.pointingHand)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea {removeTrackingArea(hoverArea);self.hoverArea=nil}
        if showResult != nil || copyText != nil || speakText != nil || dismiss != nil {
            let area=NSTrackingArea(rect:.zero,options:[.activeAlways,.inVisibleRect,.mouseMoved,.mouseEnteredAndExited],owner:self)
            addTrackingArea(area);hoverArea=area
        }
        window?.invalidateCursorRects(for:self)
    }
    override func mouseEntered(with event:NSEvent) { trackPointer(NSEvent.mouseLocation) }
    override func mouseMoved(with event:NSEvent) { trackPointer(NSEvent.mouseLocation) }
    override func mouseExited(with event:NSEvent) { trackPointer(nil) }
    func trackPointer(_ screenPoint:CGPoint?) {
        let point:CGPoint?
        if let screenPoint,let window,window.isVisible,window.frame.contains(screenPoint) {
            point=convert(window.convertPoint(fromScreen:screenPoint),from:nil)
        } else {point=nil}
        let onResult=point.map(targetsResult) ?? false
        let onChat=point.map(targetsChat) ?? false
        let onClose=point.map(targetsClose) ?? false
        let onCopy=point.map(targetsCopy) ?? false
        let onSpeak=point.map(targetsSpeak) ?? false
        let inside=point.map { resultCardBounds(bounds,flipped:isFlipped,tail:rootView.motion.tail).contains($0) } ?? false
        if rootView.motion.cardHovering != inside {
            rootView.motion.cardHovering = inside
            onHoverChanged?(inside)
        }
        if rootView.motion.hovering != onResult {rootView.motion.hovering=onResult}
        if rootView.motion.chatHovering != onChat {rootView.motion.chatHovering=onChat}
        if rootView.motion.closeHovering != onClose {rootView.motion.closeHovering=onClose}
        if rootView.motion.copyHovering != onCopy {rootView.motion.copyHovering=onCopy}
        if rootView.motion.speakHovering != onSpeak {rootView.motion.speakHovering=onSpeak}
        if onResult || onChat || onClose || onCopy || onSpeak || (inside && onCardTap != nil && !rootView.motion.replyOpen) {
            if !buttonCursor { DotsScrollCoordinator.setPointer(true); buttonCursor = true }
        } else {restoreCursor()}
    }
    private func restoreCursor() {
        if buttonCursor {DotsScrollCoordinator.setPointer(false);buttonCursor=false}
    }
    func targetsClose(_ p:NSPoint)->Bool {(showResult != nil || dismiss != nil) && closeRect.contains(p)}
    func targetsCopy(_ p:NSPoint)->Bool {copyText != nil && copyRect.contains(p)}
    func targetsSpeak(_ p:NSPoint)->Bool {speakText != nil && speakRect.contains(p)}
    func targetsChat(_ point:NSPoint) -> Bool {
        openMiniChat != nil && rootView.style != .result && peerChatRect.contains(point)
    }
    func targetsResult(_ point:NSPoint) -> Bool {
        guard showResult != nil else { return false }
        return rootView.style == .result
            ? resultFooterRect(bounds,flipped:isFlipped,tail:rootView.motion.tail).contains(point)
            : peerReplyRect.contains(point)
    }
    override func mouseDown(with event:NSEvent) {
        let pt=convert(event.locationInWindow,from:nil)
        if targetsSpeak(pt) {
            speakText?()
            return
        }
        if targetsCopy(pt) {
            copyText?()
            rootView.motion.copied=true
            copiedResetTask?.cancel()
            copiedResetTask=Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds:1_100_000_000)
                self?.rootView.motion.copied=false
            }
            return
        }
        if targetsClose(pt) {
            restoreCursor()
            dismiss?()
            return
        }
        resultPressed=targetsResult(pt)
        chatPressed = !resultPressed && targetsChat(pt)
        rootView.motion.pressing=resultPressed
        rootView.motion.chatPressing=chatPressed
        if !resultPressed && !chatPressed && rootView.motion.replyOpen {
            bodyPressed=false
            super.mouseDown(with:event)
            return
        }
        bodyPressed = !resultPressed && !chatPressed
        if bodyPressed && onCardTap == nil {
            bodyPressed=false
            restoreCursor()
            dismiss?()
        }
    }
    override func mouseUp(with event:NSEvent) {
        let wasBody = bodyPressed
        let wasChat = chatPressed
        let wasResult = resultPressed
        defer {resultPressed=false;chatPressed=false;bodyPressed=false;rootView.motion.pressing=false;rootView.motion.chatPressing=false}
        if !wasResult && !wasChat && !wasBody && rootView.motion.replyOpen {
            super.mouseUp(with:event)
            return
        }
        let pt = convert(event.locationInWindow,from:nil)
        if wasResult && targetsResult(pt) {restoreCursor();showResult?();return}
        if wasChat && targetsChat(pt) {restoreCursor();openMiniChat?();return}
        if wasBody && resultCardBounds(bounds,flipped:isFlipped,tail:rootView.motion.tail).contains(pt) {
            restoreCursor()
            if let onCardTap { onCardTap() } else { dismiss?() }
        }
    }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool {true}
    override func hitTest(_ point:NSPoint) -> NSView? {
        if rootView.motion.replyOpen {
            let local = superview != nil ? convert(point, from: superview) : point
            if !targetsClose(local) && !targetsCopy(local) && !targetsSpeak(local) && !targetsChat(local) && !targetsResult(local) {
                return super.hitTest(point)
            }
        }
        return self
    }
}

enum SignatureMotion:String,CaseIterable {
    case skillet, comet, doze, heart, music, coffee
    var duration:Double {
        switch self {
        case .skillet: 2.5
        case .comet: 2.35
        case .doze: 3.1
        case .heart: 2.2
        case .music: 2.6
        case .coffee: 2.7
        }
    }
    var title:String {
        switch self {
        case .skillet: LT("Блин в полёте")
        case .comet: LT("Карманная комета")
        case .doze: LT("Клюнуть носом")
        case .heart: LT("Воздушный поцелуй")
        case .music: LT("В наушниках")
        case .coffee: LT("Кофе-брейк")
        }
    }
    /// Which recorded expression the face wears, and when (normalized time).
    var expression:(face:Expression,from:Double,to:Double) {
        switch self {
        case .skillet: return (.smile,0.66,0.94)
        case .comet: return (.smile,0.68,0.94)
        case .doze: return (.sleepy,0.14,0.73)
        case .heart: return (.wink,0.06,0.52)
        case .music: return (.smile,0.10,0.88)
        case .coffee: return (.smile,0.44,0.70)
        }
    }
    func expressionWeight(_ t:Double)->Double {
        let e=expression, fade=0.09/duration
        let rise=min(1,max(0,(t-e.from)/fade)), fall=min(1,max(0,(e.to-t)/fade))
        let w=min(rise,fall)
        return w*w*(3-2*w)
    }
    var staticIcon:String {
        switch self {
        case .skillet: "frying.pan.fill"
        case .comet: "sparkles"
        case .doze: "moon.zzz.fill"
        case .heart: "heart.fill"
        case .music: "music.note"
        case .coffee: "cup.and.saucer.fill"
        }
    }
}
struct SignatureRun {
    let id=UUID()
    let start=Date()
    let motion:SignatureMotion
}
struct SignatureFrame {
    let t:Double, amount:Double, angle:Double, rise:Double, scale:Double
    init(_ motion:SignatureMotion,elapsed:Double) {
        t=min(1,max(0,elapsed/motion.duration))
        let fade=min(1,t*8,(1-t)*7)
        amount=fade
        switch motion {
        case .skillet:
            angle = -8 * sin(2 * .pi * t) * fade
            rise = 0.055 * sin(2 * .pi * t) * fade
            scale = 1 + fade * 0.025
        case .comet:
            angle = 10 * sin(2 * .pi * t) * fade
            rise = -0.065 * sin(.pi * t)
            scale = 1 + fade * 0.032
        case .doze:
            angle = (19 * sin(.pi * t) - 9 * exp(-pow((t-0.76)/0.07,2))) * fade
            rise = 0.12 * sin(.pi * t) * fade
            scale = 1 - fade * 0.075
        case .heart:
            angle = (-11 * sin(.pi * t) + 4 * sin(3 * .pi * t)) * fade
            rise = -0.055 * sin(.pi * t) * fade
            scale = 1 + 0.045 * sin(.pi * t) * fade
        case .music:
            let beat = sin(6 * .pi * t)
            angle = 9.5 * sin(3 * .pi * t) * fade
            rise = -0.05 * abs(beat) * fade
            scale = 1 + 0.032 * abs(beat) * fade
        case .coffee:
            angle = 5.5 * sin(2 * .pi * t) * fade
            rise = 0.03 * sin(2 * .pi * t) * fade
            scale = 1 + 0.018 * sin(.pi * t) * fade
        }
    }
}
struct SignatureFace:View {
    let run:SignatureRun
    let size:Double
    var skin:BotSkin = .obsidian
    var eyeColor:BotEyeColor = .ice
    var visorLabel:String? = nil
    var ringAlert:Bool = false
    var nightDim:Bool = false
    var gaze:GazeState? = nil
    var hdrEnabled:Bool = false
    var musicActive:Bool = false
    var musicStartedAt:TimeInterval = 0
    var musicStoppedAt:TimeInterval? = nil
    var musicStopStartMix:Double = 1.0
    var elapsedOverride:Double?=nil
    @Environment(\.accessibilityReduceMotion) var reduced
    var body:some View {
        Group {
            if reduced {
                ZStack {
                    OriginalNeutralFace(size:size,skin:skin,eyeColor:eyeColor,visorLabel:visorLabel,ringAlert:ringAlert,nightDim:nightDim)
                    Image(systemName:run.motion.staticIcon).font(.system(size:max(10,size*0.20),weight:.semibold))
                        .foregroundStyle(.yellow).offset(x:size*0.55,y:-size*0.38)
                }
            } else {
                TimelineView(.animation(minimumInterval:1.0/30.0)) { tick in
                    let f=SignatureFrame(run.motion,elapsed:elapsedOverride ?? tick.date.timeIntervalSince(run.start))
                    let canvasW=max(96,size*2.1), canvasH=max(96,size*2.3)
                    let w=run.motion.expressionWeight(f.t)
                    // Face bottom expressed in the larger prop canvas, so props share the head pivot.
                    let pivot=UnitPoint(x:0.5,y:0.5+size/2/canvasH)
                    let prop3D: Bot3DProp = {
                        switch run.motion {
                        case .comet: return .comet(t: f.t, amount: f.amount)
                        case .coffee: return .coffee(t: f.t, amount: f.amount)
                        case .skillet: return .skillet(t: f.t, amount: f.amount)
                        default: return .none
                        }
                    }()
                    ZStack {
                        let gx = Double(gaze?.look.x ?? 0)
                        let gy = Double(gaze?.look.y ?? 0)
                        let sigFade = f.amount * f.amount * (3.0 - 2.0 * f.amount)
                        let baseMix = 1.0 - sigFade
                        let visorMood: VisorMood = {
                            switch run.motion {
                            case .music: return .music(f.t * run.motion.duration)
                            case .heart: return w > 0.15 ? .heart(w) : .neutral(blink: 0, lookX: gx * baseMix, lookY: gy * baseMix, sly: 0.35)
                            case .doze: return .sleepy(w)
                            case .skillet, .comet, .coffee:
                                return w > 0.15 ? .happy(w) : .neutral(blink: 0, lookX: gx * baseMix, lookY: gy * baseMix, sly: 0.35)
                            }
                        }()
                        let (sigYaw, sigPitch): (Double, Double) = {
                            switch run.motion {
                            case .doze: return (8 * f.amount, 22 * f.amount)
                            case .coffee: return (14 * f.amount, 4 * sin(2 * .pi * f.t) * f.amount)
                            case .music: return (16 * sin(3 * .pi * f.t) * f.amount, -6 * abs(sin(6 * .pi * f.t)) * f.amount)
                            case .heart: return (14 * sin(.pi * f.t) * f.amount, -8 * sin(.pi * f.t) * f.amount)
                            case .comet: return (18 * cos((f.t * 1.05 + 0.065) * 2 * .pi) * f.amount, -10 * f.amount)
                            case .skillet: return (12 * f.amount, -8 * sin(2 * .pi * f.t) * f.amount)
                            }
                        }()
                        let (sigEarL, sigEarR, sigArmL, sigArmR): (Double, Double, Double, Double) = {
                            switch run.motion {
                            case .coffee:
                                let sip = exp(-pow((f.t - 0.54) / 0.16, 2))
                                return (0.28 * sip * f.amount, 0.32 * sip * f.amount, 0.12 * f.amount, (0.48 + 0.58 * sip) * f.amount)
                            case .skillet:
                                let toss = exp(-pow((f.t - 0.34) / 0.10, 2))
                                let caught = exp(-pow((f.t - 0.72) / 0.10, 2))
                                return ((0.42 * toss + 0.50 * caught) * f.amount, (0.48 * toss + 0.55 * caught) * f.amount, (0.22 + 0.38 * toss) * f.amount, (0.36 + 0.95 * toss + 0.42 * caught) * f.amount)
                            case .comet:
                                let a = (f.t * 1.15 + 0.08) * 2 * .pi
                                return ((0.20 + 0.30 * cos(a)) * f.amount, (0.20 - 0.30 * cos(a)) * f.amount, (0.46 + 0.36 * sin(a)) * f.amount, (0.46 - 0.36 * sin(a)) * f.amount)
                            case .heart:
                                let kiss = sin(.pi * f.t) * f.amount
                                return (0.22 * kiss, 0.42 * kiss, 0.25 * kiss, 0.98 * kiss)
                            case .doze:
                                let startle = exp(-pow((f.t - 0.76) / 0.07, 2))
                                let drowsy = -0.32 * f.amount + 0.95 * startle
                                return (drowsy, drowsy, -0.22 * f.amount + 0.85 * startle, -0.22 * f.amount + 0.85 * startle)
                            case .music:
                                let beat = sin(6 * .pi * f.t) * f.amount
                                return (0.18 * beat, -0.18 * beat, 0.25 * f.amount + 0.22 * beat, 0.25 * f.amount - 0.22 * beat)
                            }
                        }()
                        let sigGaze = botGazeAngles(lookX: gx, lookY: gy)
                        let sigGroove = musicActive
                            ? MusicGrooveSample.sample(startedAt: musicStartedAt, stoppedAt: musicStoppedAt, stopStartMix: musicStopStartMix, at: tick.date.timeIntervalSinceReferenceDate)
                            : nil
                        let sigBaseYaw = sigGroove?.yaw ?? sigGaze.yaw
                        let sigBasePitch = sigGroove?.pitch ?? sigGaze.pitch
                        let sigBaseRoll = sigGroove?.roll ?? sigGaze.roll
                        let sigBaseScaleY = sigGroove?.scaleY ?? 1.0
                        let finalSigMood: VisorMood = (sigGroove != nil && baseMix > 0.65 && (sigGroove?.mix ?? 0) >= 0.20)
                            ? .music(sigGroove!.dt)
                            : visorMood
                        BotBodyFace(size:size, mood: finalSigMood, skin: skin, eyeColor: eyeColor, prop: prop3D, visorLabel: visorLabel, ringAlert: ringAlert, yaw: sigYaw + sigBaseYaw * baseMix, pitch: sigPitch + sigBasePitch * baseMix, roll: -f.angle + sigBaseRoll * baseMix, scaleX: 1+(1-f.scale)*0.4, scaleY: f.scale * (1.0 - baseMix) + sigBaseScaleY * baseMix, dy: f.rise, nightDim: nightDim, earL: sigEarL, earR: sigEarR, armL: sigArmL, armR: sigArmR, hdrEnabled: hdrEnabled, liveMetal: true)
                        if prop3D == .none {
                            Canvas { ctx,extent in drawProps(ctx,extent,f,behind:false) }
                                .frame(width:canvasW,height:canvasH).allowsHitTesting(false)
                                .rotationEffect(.degrees(f.angle),anchor:pivot)
                                .scaleEffect(x:1+(1-f.scale)*0.4,y:f.scale,anchor:pivot)
                                .offset(y:size*f.rise)
                        }
                    }
                }
            }
        }.frame(width:size,height:size).accessibilityLabel(run.motion.title)
    }
    private func drawProps(_ ctx:GraphicsContext,_ extent:CGSize,_ f:SignatureFrame,behind:Bool) {
        let cx=extent.width/2, cy=extent.height/2
        func point(_ x:Double,_ y:Double)->CGPoint {CGPoint(x:cx+size*x,y:cy+size*y)}
        func glyph(_ name:String,_ color:Color,_ scale:Double,_ pos:CGPoint,_ opacity:Double,rotate:Double=0) {
            let o=min(1,max(0,opacity))
            guard o>0.01 else {return}
            var layer=ctx
            layer.opacity=o
            var symbol=layer.resolve(Image(systemName:name))
            symbol.shading = .color(color)
            let side=max(3,size*scale)
            layer.translateBy(x:pos.x,y:pos.y)
            if rotate != 0 {layer.rotate(by:.degrees(rotate))}
            layer.addFilter(.shadow(color:color.opacity(0.35),radius:side*0.12))
            layer.draw(symbol,in:CGRect(x:-side/2,y:-side/2,width:side,height:side))
        }
        let outline=Color(red:0.36,green:0.24,blue:0.52)
        switch run.motion {
        case .comet:
            // Orbit in 3D: the upper arc passes behind the head, the lower arc in front.
            for i in (0..<16).reversed() {
                let q=f.t-Double(i)*0.014
                guard q>0 else {continue}
                let a=(q*1.05+0.065)*2 * Double.pi
                let isBehind=sin(a)<0
                guard isBehind==behind else {continue}
                let pos=point(0.62*cos(a),0.15*sin(a)-0.34)
                let depth=isBehind ? 0.72 : 1.0
                let strength=f.amount*(1-Double(i)/17)*depth
                if i==0 {glyph("sparkle",.yellow,0.21*(isBehind ? 0.82 : 1),pos,strength,rotate:q*540)}
                else {
                    let r=max(0.65,size*(0.008+0.022*strength))
                    var trail=ctx;trail.opacity=strength
                    trail.fill(Path(ellipseIn:CGRect(x:pos.x-r,y:pos.y-r,width:r*2,height:r*2)),with:.color(i%2==0 ? .purple : .mint))
                }
            }
        default:
            guard !behind else {return}
        }
        switch run.motion {
        case .comet: break
        case .skillet:
            let q=min(1,max(0,(f.t-0.17)/0.51))
            let lift=sin(q * .pi)
            let pan=point(0.50,0.30)
            var layer=ctx
            layer.opacity=f.amount
            layer.translateBy(x:pan.x,y:pan.y)
            layer.rotate(by:.degrees(-10+22*lift))
            layer.fill(Path(roundedRect:CGRect(x:-0.03*size,y:-0.01*size,width:0.32*size,height:0.065*size),cornerRadius:0.027*size),with:.color(.purple))
            layer.fill(Path(ellipseIn:CGRect(x:-0.21*size,y:-0.075*size,width:0.40*size,height:0.17*size)),with:.color(Color(red:0.23,green:0.16,blue:0.32)))
            layer.stroke(Path(ellipseIn:CGRect(x:-0.21*size,y:-0.075*size,width:0.40*size,height:0.17*size)),with:.color(.purple.opacity(0.9)),lineWidth:max(1,0.021*size))
            let cake=point(0.50-0.22*lift,0.27-0.80*lift)
            let h=max(0.032,0.12*abs(cos(2 * .pi * q)))*size
            var cakeLayer=ctx
            cakeLayer.opacity=f.amount
            cakeLayer.translateBy(x:cake.x,y:cake.y)
            cakeLayer.rotate(by:.degrees(24*lift))
            cakeLayer.fill(Path(ellipseIn:CGRect(x:-0.115*size,y:-h/2,width:0.23*size,height:h)),with:.color(.orange))
            cakeLayer.stroke(Path(ellipseIn:CGRect(x:-0.115*size,y:-h/2,width:0.23*size,height:h)),with:.color(.yellow),lineWidth:max(1,0.018*size))
            glyph("sparkle",.yellow,0.115,point(0.72,-0.27),max(0,1-abs(f.t-0.73)*6)*f.amount)
        case .doze:
            for i in 0..<3 {
                let q=min(1,max(0,(f.t-Double(i)*0.12-0.13)/0.53))
                glyph("z.circle.fill",i%2==0 ? .purple : .indigo,0.12+q*0.09,
                      point(0.34+0.24*q+sin(q * .pi*2)*0.03,-0.22-0.40*q),sin(.pi*q)*f.amount,rotate:-12+q*20)
            }
            glyph("sparkle",.yellow,0.16,point(-0.46,-0.28),max(0,1-abs(f.t-0.77)*9)*f.amount)
        case .heart:
            // Kiss leaves the lips, then hearts float up-right with a gentle sway.
            for i in 0..<4 {
                let q=min(1,max(0,(f.t-Double(i)*0.11-0.10)/0.60))
                guard q>0 else {continue}
                let eased=1-pow(1-q,2)
                let arcX=0.10+0.50*eased+sin(q * .pi*2.2)*0.05
                let arcY=0.08-0.62*eased
                let col:Color = i%2==0 ? .pink : Color(red:0.82,green:0.65,blue:1.0)
                let pop=q<0.15 ? q/0.15*1.15 : 1.15-0.15*min(1,(q-0.15)/0.25)
                glyph("heart.fill",col,(0.12+0.06*Double(i%2))*pop,point(arcX,arcY),
                      min(1,q*6)*(1-max(0,(q-0.6)/0.4))*f.amount,rotate:sin(q * .pi*3)*14)
            }
            glyph("sparkle",.yellow,0.14,point(0.58,-0.40),max(0,1-abs(f.t-0.58)*5)*f.amount)
        case .music:
            let notes=["music.note","music.quarternote.3","music.note","music.quarternote.3"]
            let cols:[Color]=[.mint,.purple,.cyan,.pink]
            for i in 0..<4 {
                let q=min(1,max(0,(f.t-Double(i)*0.13-0.05)/0.55))
                guard q>0 else {continue}
                let side:Double = i%2==0 ? 1 : -1
                let nx=side*(0.40+0.18*q)+sin(q * .pi*3)*0.05
                let ny = -0.12-0.48*q
                // Notes bob to the same beat as the head.
                let beat=abs(sin(6 * .pi*f.t))
                glyph(notes[i],cols[i],(0.15+0.03*beat)*(q<0.15 ? q/0.15 : 1),point(nx,ny),
                      min(1,q*6)*(1-max(0,(q-0.65)/0.35))*f.amount,rotate:side*(10+8*sin(q * .pi*4)))
            }
        case .coffee:
            let mug=point(0.52,0.33)
            var cup=ctx
            cup.opacity=f.amount
            cup.translateBy(x:mug.x,y:mug.y)
            let sip=exp(-pow((f.t-0.55)/0.12,2))
            cup.rotate(by:.degrees(-4+5*sin(2 * .pi*f.t)-14*sip))
            let lw=max(1.1,0.022*size)
            let handle=Path(ellipseIn:CGRect(x:0.09*size,y:-0.06*size,width:0.12*size,height:0.13*size))
            cup.stroke(handle,with:.color(outline),lineWidth:lw*2.2)
            cup.stroke(handle,with:.color(Color(red:0.95,green:0.91,blue:0.99)),lineWidth:lw*1.1)
            let body=Path(roundedRect:CGRect(x:-0.13*size,y:-0.10*size,width:0.26*size,height:0.22*size),cornerRadius:0.05*size)
            cup.fill(body,with:.linearGradient(Gradient(colors:[Color(red:0.98,green:0.95,blue:1.0),Color(red:0.84,green:0.78,blue:0.95)]),
                                               startPoint:CGPoint(x:-0.13*size,y:0),endPoint:CGPoint(x:0.13*size,y:0)))
            cup.stroke(body,with:.color(outline),lineWidth:lw)
            cup.fill(Path(ellipseIn:CGRect(x:-0.11*size,y:-0.115*size,width:0.22*size,height:0.055*size)),
                     with:.color(Color(red:0.40,green:0.25,blue:0.16)))
            cup.fill(Path(roundedRect:CGRect(x:-0.07*size,y:0.0,width:0.14*size,height:0.035*size),cornerRadius:0.015*size),
                     with:.color(.pink.opacity(0.75)))
            // Curling steam ribbons.
            for s in 0..<3 {
                let sq=(f.t*1.3+Double(s)*0.33).truncatingRemainder(dividingBy:1.0)
                let baseX=(-0.05+Double(s)*0.05)*size
                var steam=Path()
                let steps=10
                for n in 0...steps {
                    let u=Double(n)/Double(steps)
                    let yy=(-0.13-u*0.22-sq*0.10)*size
                    let xx=baseX+sin(u * .pi*2+sq*6+Double(s))*0.025*size
                    if n==0 {steam.move(to:CGPoint(x:xx,y:yy))} else {steam.addLine(to:CGPoint(x:xx,y:yy))}
                }
                var layer=cup
                layer.opacity=f.amount*sin(.pi*sq)*0.6
                layer.stroke(steam,with:.color(.white),style:StrokeStyle(lineWidth:max(1,0.018*size),lineCap:.round,lineJoin:.round))
            }
        }
    }
}

