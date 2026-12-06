import AppKit
import SwiftUI
import Combine
import QuartzCore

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
            if let snap = Bot3DSnapshot.render(pose: pose, side: px, customPet: customPet) {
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

        func bind(layer: CALayer, gaze: GazeState) {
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
                config.nightDim != newConfig.nightDim
            lastCustomSig = currentCustomSig
            config = newConfig
            if gazeChanged, let layer = targetLayer {
                bind(layer: layer, gaze: newConfig.gaze)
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
    var body: some View {
        BotBodyFace(size: size, mood: expression.mood)
    }
}
