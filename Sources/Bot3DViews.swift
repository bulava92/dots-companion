import AppKit
import SwiftUI
import Combine
import QuartzCore
import SceneKit
import Metal

enum BotHDRMode {
    static let key = "bot-hdr-glow"
    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }
}

@MainActor
final class HDRMetalBotView: NSView {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let bot = Bot3DScene()
    private let renderer: SCNRenderer
    private let metalLayer = CAMetalLayer()
    private var msaaColorTex: MTLTexture?
    private var msaaDepthTex: MTLTexture?
    private var lastTexSize: (Int, Int) = (0, 0)
    private var lastPose: Bot3DPose?
    private var lastCustomPet: CustomPetSpec?

    init?(metal: Void) {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let q = dev.makeCommandQueue() else { return nil }
        self.device = dev
        self.commandQueue = q
        self.renderer = SCNRenderer(device: dev, options: nil)
        self.renderer.scene = bot.scene
        bot.scene.lightingEnvironment.intensity = 1.18
        for node in bot.scene.rootNode.childNodes {
            if let light = node.light, light.type == .directional {
                light.intensity *= 1.55
            }
        }
        super.init(frame: .zero)

        wantsLayer = true
        layer = metalLayer
        metalLayer.device = dev
        metalLayer.isOpaque = false
        metalLayer.backgroundColor = CGColor.clear
        metalLayer.pixelFormat = .rgba16Float
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        metalLayer.wantsExtendedDynamicRangeContent = true
        metalLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        metalLayer.contentsScale = scale
        let w = max(1, Int(bounds.width * scale))
        let h = max(1, Int(bounds.height * scale))
        metalLayer.drawableSize = CGSize(width: w, height: h)
        if let pose = lastPose {
            render(pose: pose, customPet: lastCustomPet)
        }
    }

    private func ensureAttachments(width: Int, height: Int) {
        if lastTexSize.0 == width && lastTexSize.1 == height && msaaColorTex != nil { return }
        lastTexSize = (width, height)
        let cDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: width,
            height: height,
            mipmapped: false
        )
        cDesc.textureType = .type2DMultisample
        cDesc.sampleCount = 4
        cDesc.usage = .renderTarget
        cDesc.storageMode = .private
        msaaColorTex = device.makeTexture(descriptor: cDesc)

        let dDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: width,
            height: height,
            mipmapped: false
        )
        dDesc.textureType = .type2DMultisample
        dDesc.sampleCount = 4
        dDesc.usage = .renderTarget
        dDesc.storageMode = .private
        msaaDepthTex = device.makeTexture(descriptor: dDesc)
    }

    func render(pose: Bot3DPose, customPet: CustomPetSpec? = nil) {
        lastPose = pose
        lastCustomPet = customPet
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        if metalLayer.contentsScale != scale { metalLayer.contentsScale = scale }
        let w = max(1, Int(bounds.width * scale))
        let h = max(1, Int(bounds.height * scale))
        if w <= 4 || h <= 4 { return }
        if Int(metalLayer.drawableSize.width) != w || Int(metalLayer.drawableSize.height) != h {
            metalLayer.drawableSize = CGSize(width: w, height: h)
        }
        ensureAttachments(width: w, height: h)
        guard let drawable = metalLayer.nextDrawable(),
              let msaaColor = msaaColorTex,
              let msaaDepth = msaaDepthTex,
              let cmd = commandQueue.makeCommandBuffer() else { return }

        let effectiveCustom = customPet ?? CustomPetStore.currentOverride
        bot.apply(pose, customPet: effectiveCustom)

        if !pose.nightDim {
            let maxEDR = Double(window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? NSScreen.main?.maximumExtendedDynamicRangeColorComponentValue ?? 2.0)
            let boost = min(3.0, max(1.45, maxEDR * 1.15))
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            bot.visorEyeMaterial.emission.intensity = CGFloat(1.25 * boost)
            bot.amberMaterial.emission.intensity = CGFloat((1.4 + pose.workingGlow * 2.0) * boost)
            bot.emissiveAccentMaterial.emission.intensity = CGFloat(1.65 * boost)
            SCNTransaction.commit()
        }

        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = msaaColor
        rp.colorAttachments[0].resolveTexture = drawable.texture
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rp.colorAttachments[0].storeAction = .multisampleResolve
        rp.depthAttachment.texture = msaaDepth
        rp.depthAttachment.loadAction = .clear
        rp.depthAttachment.clearDepth = 1.0
        rp.depthAttachment.storeAction = .dontCare

        renderer.render(
            atTime: CACurrentMediaTime(),
            viewport: CGRect(x: 0, y: 0, width: w, height: h),
            commandBuffer: cmd,
            passDescriptor: rp
        )
        cmd.present(drawable)
        cmd.commit()
    }
}

private struct HDRBotPoseView: NSViewRepresentable {
    let pose: Bot3DPose
    let customPet: CustomPetSpec?

    func makeNSView(context: Context) -> NSView {
        let v = HDRMetalBotView(metal: ()) ?? NSView()
        (v as? HDRMetalBotView)?.render(pose: pose, customPet: customPet)
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? HDRMetalBotView)?.render(pose: pose, customPet: customPet)
    }
}

func botGazeAngles(lookX lx: Double, lookY ly: Double) -> (yaw: Double, pitch: Double, roll: Double) {
    let r = hypot(lx, ly)
    let clampedR = min(1.0, r)
    let boost = 1.0 + 0.45 * clampedR * clampedR
    return (
        yaw: lx * 18.5 * boost,
        pitch: ly * 11.5 * boost,
        roll: -lx * 3.5 * clampedR
    )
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
    var customPet: CustomPetSpec? = nil
    var hdrEnabled: Bool = false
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
        let px = size <= 66 ? 192 : (size <= 96 ? 256 : (size <= 126 ? 320 : (size <= 165 ? 384 : 480)))
        Group {
            if hdrEnabled && !nightDim {
                HDRBotPoseView(pose: pose, customPet: customPet)
            } else if let snap = Bot3DSnapshot.render(pose: pose, side: px, customPet: customPet) {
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
    var hdrEnabled: Bool = false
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
            BotBodyFace(size: size, mood: .music(0.5), skin: skin, eyeColor: eyeColor, visorLabel: visorLabel, ringAlert: ringAlert, workingGlow: workingGlow, nightDim: nightDim, hdrEnabled: hdrEnabled)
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
                let entryAngles = botGazeAngles(lookX: Double(entryLook.x), lookY: Double(entryLook.y))
                BotBodyFace(
                    size: size,
                    mood: mood,
                    skin: skin,
                    eyeColor: eyeColor,
                    visorLabel: visorLabel,
                    ringAlert: ringAlert,
                    yaw: entryAngles.yaw * entryRem + 11.0 * sway * mix,
                    pitch: entryAngles.pitch * entryRem - 4.5 * abs(beat) * mix,
                    roll: entryAngles.roll * entryRem - 5.0 * sway * mix,
                    scaleY: 1 + 0.025 * abs(beat) * mix,
                    workingGlow: workingGlow,
                    nightDim: nightDim,
                    hdrEnabled: hdrEnabled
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
    var hdrEnabled: Bool = false

    @MainActor final class Coordinator {
        var config: LiveGazeFace
        weak var targetView: NSView?
        weak var targetLayer: CALayer?
        var hdrView: HDRMetalBotView?
        private var cancellable: AnyCancellable?
        private var customPetCancellable: AnyCancellable?
        private var lastCustomSig: String = CustomPetStore.currentOverride?.signature ?? ""

        init(_ config: LiveGazeFace) {
            self.config = config
            self.customPetCancellable = NotificationCenter.default.publisher(for: .customPetDidChange)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    guard let self else { return }
                    self.lastCustomSig = CustomPetStore.currentOverride?.signature ?? ""
                    self.draw(head: self.config.gaze.look, eye: self.config.gaze.eyeLook)
                }
        }

        func bind(view: NSView, layer: CALayer, gaze: GazeState) {
            self.targetView = view
            self.targetLayer = layer
            cancellable = gaze.$look.sink { [weak self, weak gaze] look in
                self?.draw(head: look, eye: gaze?.eyeLook ?? look)
            }
            draw(head: gaze.look, eye: gaze.eyeLook)
        }

        func update(_ newConfig: LiveGazeFace) {
            let gazeChanged = config.gaze !== newConfig.gaze
            let currentCustomSig = CustomPetStore.currentOverride?.signature ?? ""
            let customChanged = currentCustomSig != lastCustomSig
            let visualChanged =
                customChanged ||
                config.size != newConfig.size ||
                config.skin != newConfig.skin ||
                config.eyeColor != newConfig.eyeColor ||
                config.visorLabel != newConfig.visorLabel ||
                config.ringAlert != newConfig.ringAlert ||
                config.sleepy != newConfig.sleepy ||
                config.blink != newConfig.blink ||
                config.sly != newConfig.sly ||
                config.workingGlow != newConfig.workingGlow ||
                config.nightDim != newConfig.nightDim ||
                config.hdrEnabled != newConfig.hdrEnabled
            lastCustomSig = currentCustomSig
            config = newConfig
            if gazeChanged, let view = targetView, let layer = targetLayer {
                bind(view: view, layer: layer, gaze: newConfig.gaze)
            } else if visualChanged {
                draw(head: config.gaze.look, eye: config.gaze.eyeLook)
            }
        }

        func draw(head: CGPoint, eye: CGPoint) {
            guard let layer = targetLayer else { return }
            let hx = Double(head.x)
            let hy = Double(head.y)
            let ex = Double(eye.x)
            let ey = Double(eye.y)
            let angles = botGazeAngles(lookX: hx, lookY: hy)
            let pose = Bot3DPose(
                mood: config.sleepy ? .sleepy(0.72) : .neutral(blink: config.blink ? 1.0 : 0.0, lookX: ex, lookY: ey, sly: config.sly),
                skin: config.skin,
                eyeColor: config.eyeColor,
                visorLabel: config.visorLabel,
                ringAlert: config.ringAlert,
                yaw: angles.yaw,
                pitch: angles.pitch + (config.sleepy ? 8.0 : 0.0),
                roll: angles.roll,
                workingGlow: config.workingGlow,
                nightDim: config.nightDim
            )
            if config.hdrEnabled && !config.nightDim, let host = targetView {
                if hdrView == nil, let hv = HDRMetalBotView(metal: ()) {
                    hv.autoresizingMask = [.width, .height]
                    hv.frame = host.bounds
                    host.addSubview(hv)
                    hdrView = hv
                }
                if let hv = hdrView {
                    hv.isHidden = false
                    hv.frame = host.bounds
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    layer.contents = nil
                    CATransaction.commit()
                    hv.render(pose: pose)
                    return
                }
            } else if let hv = hdrView {
                hv.isHidden = true
            }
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
            context.coordinator.bind(view: view, layer: layer, gaze: gaze)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if context.coordinator.targetLayer == nil, let layer = nsView.layer {
            layer.contentsGravity = .resizeAspect
            layer.magnificationFilter = .trilinear
            layer.minificationFilter = .trilinear
            context.coordinator.bind(view: nsView, layer: layer, gaze: gaze)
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
        let angles = botGazeAngles(lookX: lx, lookY: ly)
        BotBodyFace(
            size: size,
            mood: sleepy ? .sleepy(0.72) : .neutral(blink: blink ? 1.0 : 0.0, lookX: lx, lookY: ly, sly: sly),
            skin: skin,
            eyeColor: eyeColor,
            visorLabel: visorLabel,
            ringAlert: ringAlert,
            yaw: angles.yaw,
            pitch: angles.pitch + (sleepy ? 8.0 : 0.0),
            roll: angles.roll,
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
    var skin: BotSkin = .obsidian
    var eyeColor: BotEyeColor = .ice
    var nightDim: Bool = false
    var hdrEnabled: Bool = false
    var body: some View {
        BotBodyFace(size: size, mood: expression.mood, skin: skin, eyeColor: eyeColor, nightDim: nightDim, hdrEnabled: hdrEnabled)
    }
}
