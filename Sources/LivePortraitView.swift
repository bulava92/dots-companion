import AppKit
import SwiftUI
import Metal
import MetalKit
import simd

// MARK: - Live portrait view
final class LivePortraitMTKView: MTKView, MTKViewDelegate {
    fileprivate let display = LivePortraitDisplay()
    private enum PlaybackState {
        case yawTracking
        case centeringForSpeech
        case lipSync
    }

    private var gesture = LivePortraitExpression()
    private var idleStarted = 0.0
    private var lastFastFrame: CFTimeInterval = 0

    private struct PipelineSet {
        let pipeline, trackingPipeline, fourPosePipeline: MTLRenderPipelineState
        let reactionPipeline, singlePosePipeline: MTLRenderPipelineState
        let plainTurnPipeline, plainFourPipeline: MTLRenderPipelineState
    }

    private let commandQueue: MTLCommandQueue
    private let shaderLibrary: MTLLibrary
    private let sdrPipelines: PipelineSet
    private var hdrPipelines: PipelineSet?
    private var appliedHDR = false
    private let zeroFlowTex: MTLTexture
    private let dummyReactionFlowTex: MTLTexture
    private let colorLUTTex: MTLTexture
    private var lastLUTKey: (LivePortraitFilter, Double, LivePortraitAdjustments)?
    private var hasColorLUT = false

    var pack: LivePortraitPack {
        didSet {
            trackingMotion = LivePortraitTracking(eyes: pack.poseEyes)
            gesture = LivePortraitExpression()
            burstMood = 0
            burstUntil = 0
            idleBag = []
            autoIdleMood = 0
            autoIdleUntil = 0
            idlePhase = .resting(until: CACurrentMediaTime() + 3.5)
            idleLook = .zero; idleLookVel = .zero; idleLookGoal = .zero
            idleRoll = 0; idleRollVel = 0; idleRollGoal = 0
            idlePosesSinceReaction = 0
            reactionWaitStarted = 0
            preview = .inactive
        }
    }
    var colorFilter: LivePortraitFilter = .original
    var colorStrength: Double = 0
    var colorAdjustments = LivePortraitAdjustments()
    var frameStyle: LivePortraitFrameStyle = .circle
    var idleEmotionsEnabled: Bool = true
    var hairPhysicsEnabled: Bool = true
    var motionSensorEnabled: Bool = true
    var lipSyncEnabled: Bool = true
    var hdrEnabled: Bool = false
    var hdrHighlights: Float = 0.75
    var hdrFrameGlow: Float = 0.85
    var externalDragTiltDeg: Float = 0
    var externalHovered: Bool = false

    private var playback: PlaybackState = .yawTracking
    private var trackingMotion: LivePortraitTracking
    private var gridPos: SIMD2<Float> { trackingMotion.position }
    private var gridVel: SIMD2<Float> { trackingMotion.velocity }
    private var hairPos = SIMD2<Float>(0, 0)
    private var hairVel = SIMD2<Float>(0, 0)
    private var smoothTilt = SIMD2<Float>(0, 0)
    private var glassTilt = SIMD2<Float>(0, 0)
    private var smoothHover: Float = 0
    private var smoothMicroAmt: Float = 0
    private var clickPulse: Float = 0
    private var smoothLipOpen: Float = 0
    private var lipShape: Float = 0
    private var wasTTSLoading = false

    private var lastMousePos = NSPoint.zero
    private var lastMouseMoveTime = CACurrentMediaTime()
    private var attention: Float = 1.0
    private enum IdlePhase {
        case resting(until: CFTimeInterval)
        case pose(until: CFTimeInterval)
        case settlingForReaction(LivePortraitReaction)
    }
    private var idlePhase: IdlePhase = .resting(until: CACurrentMediaTime() + 3.5)
    private var idleLook = SIMD2<Float>.zero
    private var idleLookVel = SIMD2<Float>.zero
    private var idleLookGoal = SIMD2<Float>.zero
    private var idleRoll: Float = 0
    private var idleRollVel: Float = 0
    private var idleRollGoal: Float = 0
    private var idleLastSide: Float = 1
    private var idlePosesSinceReaction: Int = 0
    private var idleCenterReturnAt: CFTimeInterval = -10
    private var wasMouseIdle = false

    private var idleBag: [Int] = []
    private var autoIdleMood: Int = 0
    private var autoIdleUntil: CFTimeInterval = 0
    private enum Preview {
        case inactive, centering(LivePortraitReaction), playing
    }
    private var preview = Preview.inactive
    private var burstMood: Int = 0
    private var burstUntil: CFTimeInterval = 0
    private var reactionWaitStarted: CFTimeInterval = 0
    private var heartStartTime: CFTimeInterval = -10
    private var heartOrigin = SIMD2<Float>(0, 0.22)
    private var heartDriftSign: Float = 1.0
    private var heartTriggeredForBurst: Bool = false

    private var startTime = CACurrentMediaTime()
    private var lastFrameTime = CACurrentMediaTime()
    private var headTarget = SIMD3<Float>.zero
    private var headPose = SIMD3<Float>.zero
    private var usesSpeechFlow = false
    private var speechWeight: Float = 0
    private var speechEnergy: Float = 0
    private var speechBaseline: Float = 0
    private var speechAffect = SIMD2<Float>.zero
    private var smoothSpeechBrowAsym: Float = 0
    private var gazeJitter = SIMD2<Float>.zero
    private var nextSaccade: Double = 0
    private var gaze = SIMD2<Float>.zero
    private var speechReactionToken: UUID?
    private var speechMood: Int = 0
    private var speechMoodStarted: Double = 0
    private var speechMoodUntil: Double = 0
    private var nextSpeechMoodAt: Double = 0
    private var burstStarted: Double = 0
    private var blink = LivePortraitBlink()
    private var lastExpression = SIMD4<Float>.zero
    private var focus = LivePortraitAttention()
    private var lastShakeToken: UInt64 = MacMotionSensor.shared.snapshot().shakeToken
    private var lastLidWakeToken: UInt64 = MacMotionSensor.shared.snapshot().lidWakeToken
    private var shakeToggle = false

    private static func buildPipelines(device dev: MTLDevice, library lib: MTLLibrary, pixelFormat: MTLPixelFormat) -> PipelineSet? {
        func makePipeline(tracking: Bool, fourPoses: Bool = false, plain: Bool = false, single: Bool = false, reaction: Bool = false) throws -> MTLRenderPipelineState {
            let constants = MTLFunctionConstantValues()
            for (index, flag) in [tracking, fourPoses, plain, single, reaction].enumerated() {
                var enabled = flag
                constants.setConstantValue(&enabled, type: .bool, index: index)
            }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = lib.makeFunction(name: "lpScreen")
            descriptor.fragmentFunction = try lib.makeFunction(name: "lpFace", constantValues: constants)
            descriptor.colorAttachments[0].pixelFormat = pixelFormat
            return try dev.makeRenderPipelineState(descriptor: descriptor)
        }
        guard let pso = try? makePipeline(tracking: false, reaction: true),
              let reaction = try? makePipeline(tracking: true, reaction: true),
              let single = try? makePipeline(tracking: true, single: true),
              let grid = try? makePipeline(tracking: true),
              let turn = try? makePipeline(tracking: true, plain: true),
              let turnFour = try? makePipeline(tracking: true, fourPoses: true, plain: true),
              let four = try? makePipeline(tracking: true, fourPoses: true) else { return nil }
        return PipelineSet(
            pipeline: pso, trackingPipeline: grid, fourPosePipeline: four,
            reactionPipeline: reaction, singlePosePipeline: single,
            plainTurnPipeline: turn, plainFourPipeline: turnFour
        )
    }

    init?(frame: NSRect, pack: LivePortraitPack) {
        let dev = pack.frames.device
        guard let queue = dev.makeCommandQueue(),
              let lib = try? dev.makeLibrary(source: livePortraitRenderMetalSource, options: nil),
              let sdr = Self.buildPipelines(device: dev, library: lib, pixelFormat: .bgra8Unorm) else { return nil }
        let ztd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Snorm, width: 1, height: 1, mipmapped: false)
        ztd.usage = [.shaderRead]
        guard let zTex = dev.makeTexture(descriptor: ztd) else { return nil }
        var zeroPx: [Int8] = [0, 0, 0, 0]
        zTex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zeroPx, bytesPerRow: 4)
        let rfd = MTLTextureDescriptor()
        rfd.textureType = .type2DArray
        rfd.pixelFormat = .rg8Snorm
        rfd.width = 1
        rfd.height = 1
        rfd.arrayLength = 2
        rfd.usage = [.shaderRead]
        rfd.storageMode = .shared
        guard let rfTex = dev.makeTexture(descriptor: rfd) else { return nil }
        var zeroRF: [Int8] = [0, 0]
        for sl in 0..<2 {
            rfTex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, slice: sl, withBytes: &zeroRF, bytesPerRow: 2, bytesPerImage: 2)
        }
        let ltd = MTLTextureDescriptor()
        ltd.textureType = .type3D
        ltd.pixelFormat = .rgba16Unorm
        ltd.width = LivePortraitLUT.size
        ltd.height = LivePortraitLUT.size
        ltd.depth = LivePortraitLUT.size
        ltd.mipmapLevelCount = 1
        ltd.usage = [.shaderRead]
        ltd.storageMode = .shared
        guard let lutTex = dev.makeTexture(descriptor: ltd) else { return nil }

        self.commandQueue = queue
        self.shaderLibrary = lib
        self.sdrPipelines = sdr
        self.zeroFlowTex = zTex
        self.dummyReactionFlowTex = rfTex
        self.colorLUTTex = lutTex
        self.pack = pack
        trackingMotion = LivePortraitTracking(eyes: pack.poseEyes)
        super.init(frame: frame, device: dev)
        self.framebufferOnly = true
        self.autoResizeDrawable = false
        self.delegate = self
        self.colorPixelFormat = .bgra8Unorm
        self.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        self.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        self.preferredFramesPerSecond = 30
        self.isPaused = false
        self.enableSetNeedsDisplay = false
        self.wantsLayer = true
        self.layer?.isOpaque = false
        (self.layer as? CAMetalLayer)?.isOpaque = false
        self.layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        display.observeVisibility(of: self)
        MacMotionSensor.shared.setEnabled(motionSensorEnabled && window != nil)
        self.wantsLayer = true
        self.layer?.isOpaque = false
        (self.layer as? CAMetalLayer)?.isOpaque = false
        self.layer?.backgroundColor = NSColor.clear.cgColor
        syncHDRMode()
    }

    func syncHDRMode() {
        let wantHDR = hdrEnabled
        if wantHDR && hdrPipelines == nil, let dev = device {
            hdrPipelines = Self.buildPipelines(device: dev, library: shaderLibrary, pixelFormat: .rgba16Float)
        }
        let activeHDR = wantHDR && hdrPipelines != nil
        let targetFmt: MTLPixelFormat = activeHDR ? .rgba16Float : .bgra8Unorm
        let metalLayer = self.layer as? CAMetalLayer
        if appliedHDR != activeHDR || colorPixelFormat != targetFmt || metalLayer?.wantsExtendedDynamicRangeContent != activeHDR {
            appliedHDR = activeHDR
            colorPixelFormat = targetFmt
            colorspace = activeHDR
                ? CGColorSpace(name: CGColorSpace.extendedSRGB)
                : CGColorSpace(name: CGColorSpace.sRGB)
            framebufferOnly = !activeHDR
            metalLayer?.wantsExtendedDynamicRangeContent = activeHDR
            metalLayer?.pixelFormat = targetFmt
            metalLayer?.colorspace = colorspace
        }
    }

    deinit {
        MacMotionSensor.shared.setEnabled(false)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    // Pass all mouse/drag/drop/right-click events directly to Dots Companion's DragHost!
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // Only an explicit button press may bring the head back to centre.
    func previewReaction(_ reaction: LivePortraitReaction) {
        guard reaction != .none else { return }
        if lipSyncEnabled && VoiceTTSManager.shared.isSpeaking {
            preview = .inactive
            startReaction(reaction, now: CACurrentMediaTime(), manual: true)
            return
        }
        if let idx = LivePortraitLayout.cycles.firstIndex(of: reaction) {
            guard pack.reactionStream.supportsCycle(idx) else { return }
            _ = pack.reactionStream.ensureLoaded(idx, allowUpload: gesture.frames.w == 0)
        }
        autoIdleMood = 0
        burstUntil = 0
        preview = .centering(reaction)
    }

    func trigger(_ reaction: LivePortraitReaction) {
        guard case .inactive = preview, reaction != .none else { return }
        // Reactions are baked from the frontal pose: bring a turned head back first, don't drop the event.
        if simd_length(trackingMotion.offset) < 0.55, simd_length(gridVel) < 3 {
            startReaction(reaction, now: CACurrentMediaTime(), manual: false)
        } else {
            previewReaction(reaction)
        }
    }

    private static func reactionDuration(for reaction: LivePortraitReaction, manual: Bool) -> Double {
        switch reaction {
        case .kiss:                    return 2.5
        case .airKiss:                 return 2.9
        case .wink, .winkRight:        return manual ? 1.8 : 2.3
        case .surprised:               return 1.85
        case .eyeRoll:                 return 2.5
        case .thinking:                return manual ? 3.2 : 3.6
        case .laugh:                   return manual ? 2.8 : 3.2
        case .sleepy:                  return manual ? 3.5 : 4.2
        case .stern, .angry, .annoyed: return manual ? 1.85 : 2.2
        case .dreamy, .awe:            return manual ? 1.9 : 2.3
        case .smirk, .plead:           return manual ? 2.1 : 2.5
        case .bored:                   return manual ? 2.8 : 3.4
        case .nod:                     return manual ? 2.1 : 2.3
        case .shakeHead:               return manual ? 2.4 : 2.6
        case .sigh:                    return manual ? 3.0 : 3.4
        case .sad:                     return manual ? 2.7 : 3.2
        case .sneeze:                  return manual ? 2.5 : 2.7
        case .sultry:                  return manual ? 2.9 : 3.4
        case .headTilt:                return manual ? 2.5 : 3.0
        case .tease:                   return manual ? 2.4 : 2.8
        case .stifledLaugh, .flustered: return manual ? 2.2 : 2.6
        case .skeptical, .sly, .pout:  return manual ? 2.1 : 2.5
        case .smile:                   return manual ? 3.0 : Double.random(in: 3.2...4.4)
        default:                       return manual ? 2.2 : Double.random(in: 2.4...3.2)
        }
    }

    private func startReaction(_ reaction: LivePortraitReaction, now: Double, manual: Bool) {
        autoIdleMood = 0
        reactionWaitStarted = 0
        burstStarted = now
        burstMood = reaction.rawValue
        heartTriggeredForBurst = false
        burstUntil = now + Self.reactionDuration(for: reaction, manual: manual)
        if manual { clickPulse = 0.7 }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard window?.isVisible == true else {
            MacMotionSensor.shared.setEnabled(false)
            return
        }
        MacMotionSensor.shared.setEnabled(motionSensorEnabled)
        let motion = motionSensorEnabled ? MacMotionSensor.shared.snapshot() : .zero
        if motion.shakeToken != lastShakeToken {
            lastShakeToken = motion.shakeToken
            trigger(shakeToggle ? .flustered : .surprised)
            shakeToggle.toggle()
        }
        if motion.lidWakeToken != lastLidWakeToken {
            lastLidWakeToken = motion.lidWakeToken
            trigger(.smile)
        }
        let now = CACurrentMediaTime()
        let rawDt = now - lastFrameTime
        let dt = Float(min(0.05, max(0.001, rawDt)))
        lastFrameTime = now

        var cursorTilt = SIMD2<Float>(0, 0)
        var distance: Float = .infinity
        if let win = window {
            let m = NSEvent.mouseLocation
            if hypot(m.x - lastMousePos.x, m.y - lastMousePos.y) > 2.5 {
                lastMousePos = m
                lastMouseMoveTime = now
            }
            let viewRectInWin = convert(bounds, to: nil)
            let screenRect = win.convertToScreen(viewRectInWin)
            let baseFrame = win.screen?.frame ?? NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1512, height: 982)
            let desktopFrame = NSScreen.screens.reduce(baseFrame) { $0.union($1.frame) }
            let dx = Float(m.x - screenRect.midX), dy = Float(screenRect.midY - m.y)
            distance = hypot(dx, dy) / max(1, Float(min(screenRect.width, screenRect.height)) * 0.44)
            let spanX = dx < 0 ? screenRect.midX - desktopFrame.minX : desktopFrame.maxX - screenRect.midX
            let spanY = dy < 0 ? desktopFrame.maxY - screenRect.midY : screenRect.midY - desktopFrame.minY
            cursorTilt = SIMD2(LivePortraitTracking.cursorAxis(dx, span: Float(spanX)),
                               LivePortraitTracking.cursorAxis(dy, span: Float(spanY)))
        }

        let t = Float(now - startTime)
        let mouseIdleSec = now - lastMouseMoveTime
        let isIdleNow = mouseIdleSec >= 0.75 + 0.38 * Double(simd_length_squared(cursorTilt)) && !externalHovered

        let tts = VoiceTTSManager.shared
        if tts.isLoading && !wasTTSLoading && lipSyncEnabled {
            LivePortraitStore.shared.prewarmSpeechIfNeeded()
        }
        wasTTSLoading = tts.isLoading
        let preCenterForSpeech = lipSyncEnabled && tts.isLoading && !tts.isSpeaking && LivePortraitStore.shared.usesPortraitAudio
        let presentLead = 1.0 / Double(max(1, preferredFramesPerSecond))
        let playbackTime = tts.playbackTime(presentLead: presentLead)
        let mouth = tts.mouthPose(at: playbackTime)
        let dittoFrame = (lipSyncEnabled && !LivePortraitStore.shared.bakedLips)
            ? LivePortraitSpeechEngine.shared.currentSpeechFrame(at: playbackTime, isSpeaking: tts.isSpeaking)
            : nil
        let realSpeaking = lipSyncEnabled && tts.isSpeaking
        let liveMouthRaw: Float = realSpeaking ? mouth.open : 0
        let liveShape: Float = realSpeaking ? mouth.shape : lipShape
        let headSpeed = simd_length(gridVel)
        if realSpeaking || preCenterForSpeech {
            if preCenterForSpeech { burstUntil = 0 }
            else if case .playing = preview { burstUntil = 0 }
            preview = .inactive
        }
        switch preview {
        case .centering(let reaction):
            if gesture.frames.w == 0, let idx = LivePortraitLayout.cycles.firstIndex(of: reaction) {
                if case .failed = pack.reactionStream.ensureLoaded(idx, allowUpload: true) {
                    preview = .inactive
                    break
                }
            }
            if simd_length(trackingMotion.offset) < 0.18 && headSpeed < 4 && gesture.frames.w == 0 {
                preview = .playing
                startReaction(reaction, now: now, manual: true)
            }
        case .playing where now >= burstUntil:
            preview = .inactive
        default: break
        }
        let previewing: Bool
        if case .inactive = preview { previewing = false } else { previewing = true }
        let winking = now < burstUntil && (burstMood == LivePortraitReaction.wink.rawValue ||
                                            burstMood == LivePortraitReaction.winkRight.rawValue)
        let blinkT = blink.update(now: now, position: gridPos, speed: headSpeed,
                                  speaking: realSpeaking || preCenterForSpeech, cue: realSpeaking && mouth.blinkCue > 0.5,
                                  ownsLids: winking || gesture.frames.w > 0)
        let blinkActive = blink.isActive(at: now)
        let settlingFromSpeech: Bool = {
            if case .lipSync = playback { return !realSpeaking }
            return false
        }()
        // Hold the portrait centered while a baked reaction burst (fling, click, or manual)
        // is playing so a parked off-center cursor never yanks the head away or aborts the emotion mid-play.
        // Auto-idle emotions (burstMood == 0) still yield immediately to cursor movement.
        if now >= burstUntil && gesture.frames.w <= 0.001 { burstMood = 0 }
        let holdingBurst = !realSpeaking && (now < burstUntil || (burstMood != 0 && gesture.frames.w > 0.001))
        let holdingIdleReaction = !realSpeaking && isIdleNow && (autoIdleMood != 0 || gesture.frames.w > 0.001)
        trackingMotion.updateSpeech(active: realSpeaking || preCenterForSpeech || settlingFromSpeech || holdingBurst, dt: dt)

        // Critically damped spring helper (C1-continuous velocity, zero pop on target switches).
        func spring2(_ value: inout SIMD2<Float>, _ vel: inout SIMD2<Float>, to target: SIMD2<Float>, omega: Float, h: Float) {
            let d = value - target
            let travel = (vel + d * omega) * h
            let decay = exp(-omega * h)
            value = target + (d + travel) * decay
            vel = (vel - travel * omega) * decay
        }
        func spring1(_ value: inout Float, _ vel: inout Float, to target: Float, omega: Float, h: Float) {
            let d = value - target
            let travel = (vel + d * omega) * h
            let decay = exp(-omega * h)
            value = target + (d + travel) * decay
            vel = (vel - travel * omega) * decay
        }
        func nextIdleReaction() -> LivePortraitReaction? {
            if idleBag.isEmpty {
                idleBag = [1, 1, 5, 5, 6, 2, 11, 9, 10, 7, 8,
                           LivePortraitReaction.sly.rawValue, LivePortraitReaction.pout.rawValue,
                           LivePortraitReaction.flustered.rawValue, LivePortraitReaction.skeptical.rawValue,
                           LivePortraitReaction.stifledLaugh.rawValue, LivePortraitReaction.eyeRoll.rawValue,
                           LivePortraitReaction.thinking.rawValue, LivePortraitReaction.laugh.rawValue,
                           LivePortraitReaction.sleepy.rawValue, LivePortraitReaction.stern.rawValue,
                           LivePortraitReaction.smirk.rawValue, LivePortraitReaction.annoyed.rawValue,
                           LivePortraitReaction.plead.rawValue, LivePortraitReaction.awe.rawValue,
                           LivePortraitReaction.bored.rawValue,
                           LivePortraitReaction.sigh.rawValue,
                           LivePortraitReaction.sultry.rawValue,
                           LivePortraitReaction.headTilt.rawValue,
                           LivePortraitReaction.headTilt.rawValue,
                           LivePortraitReaction.tease.rawValue].filter { raw in
                    guard let r = LivePortraitReaction(rawValue: raw),
                          let idx = LivePortraitLayout.cycles.firstIndex(of: r) else { return false }
                    return pack.reactionStream.supportsCycle(idx)
                }.shuffled()
            }
            guard !idleBag.isEmpty else { return nil }
            return LivePortraitReaction(rawValue: idleBag.removeFirst())
        }

        // Single coordinated idle conductor: only starts natural head tilts / glances after 3s of real
        // stillness (so brief reading pauses while working never twitch the head), never interrupts an
        // in-progress pose, and always settles both offset and neck roll cleanly to zero before a baked reaction.
        let deepIdle = isIdleNow && mouseIdleSec >= 2.8
        let canConductIdle = !previewing && !realSpeaking && !preCenterForSpeech && !holdingBurst
        if !isIdleNow || !canConductIdle {
            if autoIdleMood != 0 { autoIdleMood = 0 }
            idleLookGoal = .zero
            idleRollGoal = 0
            idlePhase = .resting(until: now + Double.random(in: 2.2...3.8))
            idlePosesSinceReaction = 0
        } else {
            if !wasMouseIdle {
                idleLook = smoothTilt
                idleLookVel = .zero
                idleLookGoal = .zero
                idleRollGoal = 0
                idlePhase = .resting(until: now + Double.random(in: 2.2...3.6))
            }
            if autoIdleMood != 0 {
                idleLookGoal = .zero
                idleRollGoal = 0
                if now >= autoIdleUntil && gesture.frames.w <= 0.001 {
                    autoIdleMood = 0
                    idlePosesSinceReaction = 0
                    idlePhase = .resting(until: now + Double.random(in: 3.4...5.8))
                }
            } else if deepIdle {
                switch idlePhase {
                case .resting(let until):
                    idleLookGoal = .zero
                    idleRollGoal = 0
                    if now >= until {
                        let wantsReaction = idleEmotionsEnabled && (idlePosesSinceReaction >= 2 || (idlePosesSinceReaction >= 1 && Float.random(in: 0...1) < 0.55))
                        if wantsReaction, let pick = nextIdleReaction() {
                            if let idx = LivePortraitLayout.cycles.firstIndex(of: pick) {
                                _ = pack.reactionStream.ensureLoaded(idx, allowUpload: gesture.frames.w == 0)
                            }
                            idlePhase = .settlingForReaction(pick)
                        } else {
                            // Alternate natural stillness beats: attentive head tilt facing viewer OR gentle thoughtful look aside.
                            idleLastSide = Float.random(in: 0...1) < 0.72 ? -idleLastSide : idleLastSide
                            if Float.random(in: 0...1) < 0.48 {
                                // Attentive head tilt while still looking toward the user.
                                idleLookGoal = SIMD2(idleLastSide * Float.random(in: 0.02...0.06), Float.random(in: -0.04...0.03))
                                idleRollGoal = idleLastSide * Float.random(in: 0.045...0.072)
                                idlePhase = .pose(until: now + Double.random(in: 2.8...4.6))
                            } else {
                                // Calm glance slightly aside within the crisp inner grid cells + gentle matched neck tilt.
                                let gx = idleLastSide * Float.random(in: 0.16...0.27)
                                let gy = Float.random(in: -0.10...0.08)
                                idleLookGoal = SIMD2(gx, gy)
                                idleRollGoal = -idleLastSide * Float.random(in: 0.028...0.052)
                                idlePhase = .pose(until: now + Double.random(in: 2.4...3.9))
                            }
                            idlePosesSinceReaction += 1
                        }
                    }
                case .pose(let until):
                    if now >= until {
                        let wasLookingAside = simd_length(idleLook) > 0.12
                        idleLookGoal = .zero
                        idleRollGoal = 0
                        if wasLookingAside { idleCenterReturnAt = now + 0.55 }
                        idlePhase = .resting(until: now + Double.random(in: 2.2...3.8))
                    }
                case .settlingForReaction(let reaction):
                    idleLookGoal = .zero
                    idleRollGoal = 0
                    if !idleEmotionsEnabled {
                        idlePhase = .resting(until: now + 3.0)
                    } else if simd_length(trackingMotion.offset) < 0.14 && simd_length(gridVel) < 0.9 && abs(idleRoll) < 0.004 && gesture.frames.w <= 0.001 {
                        idleStarted = now
                        autoIdleMood = reaction.rawValue
                        heartTriggeredForBurst = false
                        autoIdleUntil = now + Self.reactionDuration(for: reaction, manual: false)
                        idlePhase = .resting(until: autoIdleUntil + 3.0)
                    }
                }
            }
        }
        wasMouseIdle = isIdleNow

        let idleStep = min(dt, 1.0 / 30)
        spring2(&idleLook, &idleLookVel, to: idleLookGoal, omega: isIdleNow ? 3.2 : 7.5, h: idleStep)
        spring1(&idleRoll, &idleRollVel, to: idleRollGoal, omega: isIdleNow ? 2.9 : 6.8, h: idleStep)
        let idleMoving = simd_length(idleLookVel) > 0.045 || abs(idleRollVel) > 0.015

        let targetAtt: Float = isIdleNow ? 0.0 : 1.0
        attention += (targetAtt - attention) * (1.0 - exp(-dt * 7.5))
        let db = max(Float(0), sin(t * 0.13 + 0.8))
        let db2 = db * db
        let deepBreath: Float = db2 * db2 * db2 * db2 * 0.55 * (1.0 - attention)
        let breathCentered: Float = sin(t * 1.44) + deepBreath
        let idleAmt = 1.0 - attention
        let swayDamp: Float = holdingIdleReaction ? 0 : 1
        let idleSway = SIMD2<Float>(
            (sin(t * 0.27) * 0.032 + cos(t * 0.16 + 1.1) * 0.020) * idleAmt * swayDamp,
            (sin(t * 0.34 + 0.7) * 0.022 - breathCentered * 0.018) * idleAmt * swayDamp
        )
        let goalTilt: SIMD2<Float> = (previewing || holdingIdleReaction)
            ? .zero
            : simd_clamp(cursorTilt * attention + idleLook * idleAmt + idleSway + motion.tilt * 0.65,
                         SIMD2(repeating: -1), SIMD2(repeating: 1))
        smoothTilt = simd_mix(smoothTilt, goalTilt, SIMD2<Float>(repeating: 1.0 - exp(-dt * (isIdleNow ? 10.0 : 28.0))))
        let glassGoal: SIMD2<Float> = previewing
            ? .zero
            : simd_clamp(cursorTilt * attention + motion.tilt * 1.0, SIMD2(repeating: -1), SIMD2(repeating: 1))
        glassTilt = simd_mix(glassTilt, glassGoal, SIMD2<Float>(repeating: 1.0 - exp(-dt * (motion.active ? 14.0 : 7.0))))
        smoothHover += ((externalHovered ? 1.0 : 0.0) - smoothHover) * (1.0 - exp(-dt * 10.0))
        clickPulse = max(0, clickPulse - dt * 2.4)

        let fast = previewing || realSpeaking || preCenterForSpeech || settlingFromSpeech || holdingBurst || holdingIdleReaction ||
            trackingMotion.returning || blinkActive || mouseIdleSec < 0.07 || trackingMotion.moving ||
            abs(externalDragTiltDeg) > 0.5 || motion.active

        let facingForward = simd_length(trackingMotion.offset) < 0.73 && simd_length(gridVel) < 4
        if !facingForward && !holdingBurst { burstUntil = 0 }

        if realSpeaking && !tts.hasLipTimeline {
            if speechReactionToken != tts.speechReactionToken {
                speechReactionToken = tts.speechReactionToken
                let inferred = tts.currentSpeechReaction
                let chosen: LivePortraitReaction = inferred != .none
                    ? inferred
                    : ([.smile, .curious, .coySmile, .thinking, .smirk].randomElement() ?? .smile)
                speechMood = chosen.rawValue
                speechMoodStarted = now
                speechMoodUntil = now + max(2.2, Self.reactionDuration(for: chosen, manual: false))
                nextSpeechMoodAt = speechMoodUntil + Double.random(in: 0.9...1.8)
            } else if speechMood != 0 && now >= speechMoodUntil {
                speechMood = 0
            } else if speechMood == 0 && idleEmotionsEnabled && now >= nextSpeechMoodAt {
                let pool: [LivePortraitReaction] = [.smile, .curious, .coySmile, .thinking, .smirk, .nod]
                let chosen = pool.randomElement() ?? .smile
                speechMood = chosen.rawValue
                speechMoodStarted = now
                speechMoodUntil = now + max(1.9, Self.reactionDuration(for: chosen, manual: false))
                nextSpeechMoodAt = speechMoodUntil + Double.random(in: 1.2...2.4)
            }
        } else {
            speechMood = 0
            if realSpeaking { speechReactionToken = tts.speechReactionToken }
        }

        let manual = now < burstUntil
        // During live speech (or while pre-centering for speech), keep one unified speaking face
        // so any running idle emotion smoothly unwinds before lips open; full 31-emotion baked
        // cycles play on idle, clicks, flings, and manual previews.
        let rawMood: LivePortraitReaction = (realSpeaking || preCenterForSpeech)
            ? .none
            : (LivePortraitReaction(rawValue: manual ? burstMood : autoIdleMood) ?? .none)
        var mood = rawMood
        if let cycleIndex = LivePortraitLayout.cycles.firstIndex(of: rawMood) {
            func abortReaction() {
                reactionWaitStarted = 0
                if manual {
                    burstMood = 0
                    burstUntil = 0
                    preview = .inactive
                } else {
                    autoIdleMood = 0
                    autoIdleUntil = 0
                }
            }
            switch pack.reactionStream.ensureLoaded(cycleIndex, allowUpload: gesture.frames.w == 0) {
            case .ready:
                reactionWaitStarted = 0
            case .loading:
                mood = .none
                if gesture.frames.w == 0 {
                    if reactionWaitStarted == 0 { reactionWaitStarted = now }
                    if now - reactionWaitStarted < 0.6 {
                        if manual {
                            let dur = burstUntil - burstStarted
                            burstStarted = now
                            burstUntil = now + dur
                        } else {
                            let dur = autoIdleUntil - idleStarted
                            idleStarted = now
                            autoIdleUntil = now + dur
                        }
                    } else {
                        abortReaction()
                    }
                }
            case .failed:
                mood = .none
                abortReaction()
            }
        } else {
            reactionWaitStarted = 0
        }
        let start = manual ? burstStarted : idleStarted
        let until = manual ? burstUntil : autoIdleUntil
        let gestureTime = Float(now - start)
        gesture.update(mood, elapsed: gestureTime, duration: Float(until - start), dt: dt)
        var slices = SIMD4<UInt32>(repeating: LivePortraitLayout.neutralSlice)
        var flowH = SIMD4<UInt32>(repeating: 0)
        var flowV = SIMD4<UInt32>(repeating: UInt32(LivePortraitLayout.vFlowBase))
        var cellFrac = SIMD2<Float>(0, 0)
        var is2D: Float = 0
        let neutralEyes = pack.poseEyes[LivePortraitLayout.centerRow][LivePortraitLayout.centerCol]
        var eyeBox = neutralEyes
        var talkGlow: Float = 0
        var lips = LivePortraitLipMotion()

        func sampleGridAt(_ gp: SIMD2<Float>) {
            let maxC = Float(LivePortraitLayout.gridCols - 1), maxR = Float(LivePortraitLayout.gridRows - 1)
            let cx = min(maxC - 0.001, max(0.0, gp.x))
            let ry = min(maxR - 0.001, max(0.0, gp.y))
            let c0 = Int(cx), r0 = Int(ry)
            let fx = cx - Float(c0), fy = ry - Float(r0)
            let cols = LivePortraitLayout.gridCols
            slices = SIMD4<UInt32>(UInt32(r0 * cols + c0), UInt32(r0 * cols + c0 + 1),
                                   UInt32((r0 + 1) * cols + c0), UInt32((r0 + 1) * cols + c0 + 1))
            let hRow0 = r0 * (cols - 1) + c0
            let hRow1 = (r0 + 1) * (cols - 1) + c0
            let vCol0 = r0 * cols + c0
            let vCol1 = r0 * cols + c0 + 1
            let vBase = LivePortraitLayout.vFlowBase
            flowH = SIMD4<UInt32>(UInt32(hRow0 * 2), UInt32(hRow0 * 2 + 1),
                                  UInt32(hRow1 * 2), UInt32(hRow1 * 2 + 1))
            flowV = SIMD4<UInt32>(UInt32(vBase + vCol0 * 2), UInt32(vBase + vCol0 * 2 + 1),
                                  UInt32(vBase + vCol1 * 2), UInt32(vBase + vCol1 * 2 + 1))
            cellFrac = SIMD2(fx, fy)
            is2D = 1.0
            let e00 = pack.poseEyes[r0][c0], e10 = pack.poseEyes[r0][c0 + 1]
            let e01 = pack.poseEyes[r0 + 1][c0], e11 = pack.poseEyes[r0 + 1][c0 + 1]
            func bilerp(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, _ d: SIMD2<Float>) -> SIMD2<Float> {
                (a*(1-fx) + b*fx)*(1-fy) + (c*(1-fx) + d*fx)*fy
            }
            eyeBox = LivePortraitEyePoseBox(
                leftCenter: bilerp(e00.leftCenter, e10.leftCenter, e01.leftCenter, e11.leftCenter),
                leftRadius: bilerp(e00.leftRadius, e10.leftRadius, e01.leftRadius, e11.leftRadius),
                rightCenter: bilerp(e00.rightCenter, e10.rightCenter, e01.rightCenter, e11.rightCenter),
                rightRadius: bilerp(e00.rightRadius, e10.rightRadius, e01.rightRadius, e11.rightRadius),
                eyeTilt: ((e00.eyeTilt*(1-fx) + e10.eyeTilt*fx)*(1-fy) + (e01.eyeTilt*(1-fx) + e11.eyeTilt*fx)*fy)
            )
        }

        let cellsPerTurn = SIMD2<Float>(13, 11)
        // Button previews use the normal portrait grid even while centering.
        if realSpeaking, case .yawTracking = playback {
            burstUntil = 0
            playback = .centeringForSpeech
        }
        switch playback {
        case .yawTracking:
            if previewing || holdingBurst || holdingIdleReaction {
                trackingMotion.center(omega: previewing ? 25 : 14, dt: dt)
            } else {
                trackingMotion.track(goalTilt, idle: isIdleNow, preparing: preCenterForSpeech, dt: dt)
            }
            sampleGridAt(gridPos)
        case .centeringForSpeech:
            if realSpeaking {
                trackingMotion.center(omega: 21, dt: dt)
                let radius: Float = 0.09
                if simd_length(trackingMotion.offset) <= radius && gesture.frames.w <= 0.001 {
                    smoothLipOpen = 0
                    lipShape = liveShape
                    playback = .lipSync
                }
            } else { playback = .yawTracking }
            sampleGridAt(gridPos)
        case .lipSync: trackingMotion.center(omega: 21, dt: dt)
        }
        if case .lipSync = playback {
            slices = SIMD4<UInt32>(repeating: LivePortraitLayout.neutralSlice)
            cellFrac = .zero
            is2D = 0
            if let df = dittoFrame {
                talkGlow = df.talkGlow
                smoothLipOpen = 0
            } else {
                // Limit jaw travel without adding an audio buffer or delaying closures.
                let maxRise = min(0.28, dt * 13)
                smoothLipOpen = realSpeaking
                    ? min(liveMouthRaw, smoothLipOpen + maxRise)
                    : smoothLipOpen * exp(-dt * 36)
                if !realSpeaking && smoothLipOpen < 0.006
                    && simd_length(headPose) < 0.005 && speechWeight < 0.10 {
                    burstUntil = 0
                    burstMood = 0
                    playback = .yawTracking
                }
                let amount = min(1, max(0, smoothLipOpen))
                lipShape = amount < 0.10 ? liveShape : lipShape + (liveShape - lipShape) * (1 - exp(-dt * 38))
                lips = LivePortraitLipMotion(amount: amount, shape: lipShape, voice: realSpeaking ? mouth : nil,
                                             calibration: pack.lipCalibration, sealCorrection: pack.sealCorrection)
                talkGlow = realSpeaking ? min(1, 0.35 + amount * 0.75) : 0
            }
        }

        // Register each eyelid to the current pose. Distance from the baked
        // anchor must never reduce closure or leave a translucent pupil.
        // Fade out inside the centre cell, including when a fast turn
        // interrupts a wink.
        let centerGate = 1 - LivePortraitVoicePose.ramp(simd_length(trackingMotion.offset), 0.18, 0.73)
        let bestAnchor = is2D > 0.5 ? blink.anchor : 0
        let (br, bc) = LivePortraitLayout.blinkAnchors[bestAnchor]
        let refEye = pack.poseEyes[br][bc]
        let blinkShiftL = refEye.leftCenter - eyeBox.leftCenter
        let blinkShiftR = refEye.rightCenter - eyeBox.rightCenter
        let blinkScale = eyeBox.blinkScale(relativeTo: refEye)

        if hairPhysicsEnabled {
            let extRollRad = (externalDragTiltDeg + motion.gravityRollDeg * 0.85) * .pi / 180.0
            let inertia = trackingMotion.hairLag
            let hairDrive = SIMD2<Float>(0.038 * tanh(inertia.x * 1.65) - extRollRad * 0.24,
                                         -0.007 * tanh(inertia.y * 1.5))
            let lag = headPose - headTarget
            let speechDrag = SIMD2(lag.x + 1.42 * lag.z, lag.y) * SIMD2<Float>(0.34, 0.12)
            let hairTarget = hairDrive + speechDrag
            let omegaH: Float = 15, zetaH: Float = 0.85
            let hairAccel = (hairTarget - hairPos) * (omegaH * omegaH) - hairVel * (2.0 * zetaH * omegaH)
            hairVel += hairAccel * dt
            hairPos += hairVel * dt
            hairPos.x = max(-0.046, min(0.046, hairPos.x))
            hairPos.y = max(-0.009, min(0.009, hairPos.y))
        } else {
            hairPos = .zero; hairVel = .zero
        }

        let textureBlend = LivePortraitTracking.textureBlend(offset: trackingMotion.offset, fraction: cellFrac)
        let midX = 4.0 * textureBlend.x * (1.0 - textureBlend.x)
        let midY = is2D > 0.5 ? (4.0 * textureBlend.y * (1.0 - textureBlend.y)) : 0.0
        let mid2D = is2D > 0.5 ? (0.52 * max(midX, midY) + 0.48 * (midX * midY)) : (midX * 0.45)
        // Baked outer views have less fine detail even at an exact grid
        // point. Keep their sharpness independent of interpolation weight.
        let extent = simd_abs(trackingMotion.facing)
        let outer = max(extent.x, extent.y * 1.5)
        let detail = is2D * LivePortraitVoicePose.ramp(outer, 0.48, 1) * 0.34
        let dynSharpen = min(0.76, 0.44 + detail * 0.65 + mid2D * (0.28 - detail * 0.35))

        let line = dittoFrame?.lipLine ?? (is2D > 0.5 ? pack.mouthGrid.sample(slices, cellFrac) : pack.lipLine)
        if centerGate > 0.5 && mood == .airKiss && gestureTime >= 0.66 && !heartTriggeredForBurst {
            heartTriggeredForBurst = true
            heartStartTime = now
            heartOrigin = line.z > 0 ? (SIMD2(line.x, line.y) - 0.5) * (2 / 1.05) : SIMD2(0, 0.22)
            heartDriftSign = abs(heartOrigin.x) > 0.08 ? (heartOrigin.x > 0 ? 1 : -1) : (Bool.random() ? 1 : -1)
        }
        let heartElapsed = now - heartStartTime
        let heartProg: Float = (heartElapsed >= 0 && heartElapsed < 1.30) ? Float(heartElapsed / 1.30) : 0.0

        let speechParams = dittoFrame.map { SIMD2<Float>($0.mixAlpha * centerGate, $0.blend) } ?? .zero
        if let df = dittoFrame, centerGate > 0.25 {
            talkGlow = max(talkGlow, df.talkGlow * centerGate)
        }

        // A slow envelope follows phrases. The difference from the baseline
        // produces a small nod on accents without following every phoneme.
        let inLipSync: Bool = {
            if case .lipSync = playback { return true }
            return false
        }()
        let talking: Float = (realSpeaking && inLipSync) ? centerGate : 0
        let speechWeightRate: Float = talking > speechWeight ? 10 : 14
        speechWeight += (talking - speechWeight) * (1 - exp(-dt * speechWeightRate))
        speechEnergy += (liveMouthRaw - speechEnergy) * (1 - exp(-dt * 7))
        speechBaseline += (speechEnergy - speechBaseline) * (1 - exp(-dt * 2.3))
        let accent = max(-0.35, min(0.45, speechEnergy - speechBaseline))
        if now >= nextSaccade {
            gazeJitter = SIMD2(Float.random(in: -0.003...0.003), Float.random(in: -0.0015...0.0015))
            nextSaccade = now + Double.random(in: 0.38...1.45)
        }
        // Expressive whole-face procedural emotions during speech on the unified speaking face:
        // real 3D parallax head turns via speechFlow, head roll, gaze, brows, winks, cheek lift & smile corners.
        let activeSpeechReaction: LivePortraitReaction? = {
            guard realSpeaking else { return nil }
            if now < burstUntil, let r = LivePortraitReaction(rawValue: burstMood), r != .none { return r }
            if speechMood != 0, now < speechMoodUntil, let r = LivePortraitReaction(rawValue: speechMood) { return r }
            return nil
        }()
        let rxStart = (now < burstUntil) ? burstStarted : speechMoodStarted
        let rxDuration = max(0.4, (now < burstUntil) ? (burstUntil - burstStarted) : (speechMoodUntil - speechMoodStarted))
        let rxProgress = Float(min(1, max(0, (now - rxStart) / rxDuration)))
        func rxEnv(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float {
            let up = min(1, max(0, (rxProgress - a) / max(0.01, b - a)))
            let dn = 1 - min(1, max(0, (rxProgress - c) / max(0.01, d - c)))
            return (up * up * (3 - 2 * up)) * (dn * dn * (3 - 2 * dn))
        }
        let env = activeSpeechReaction != nil ? rxEnv(0.0, 0.20, 0.74, 1.0) : 0
        var speechHeadDelta = SIMD3<Float>.zero // (turn, nod, roll)
        var speechGazeDelta = SIMD2<Float>.zero
        var speechBrowAsym: Float = 0
        var affectDelta = SIMD2<Float>.zero

        if let r = activeSpeechReaction, env > 0.001 {
            // Mouth-corner UV warp is safely clamped in the shader, so affectDelta.x freely drives
            // warm Duchenne eye-smile, cheek lift, and inner-brow concern alongside 3D head motion & brows.
            switch r {
            case .smile, .laugh, .stifledLaugh:
                affectDelta = SIMD2(0.78, 0.42) * env
                speechHeadDelta = SIMD3(0.024, -0.014, -0.056) * env
            case .coySmile:
                affectDelta = SIMD2(0.68, 0.34) * env
                speechBrowAsym = 0.58 * env
                speechHeadDelta = SIMD3(0.040, 0.018, 0.078) * env
                speechGazeDelta = SIMD2(-0.026, 0.010) * env
            case .shySmile, .flustered:
                affectDelta = SIMD2(0.60, 0.28) * env
                speechHeadDelta = SIMD3(-0.038, 0.026, -0.060) * env
                speechGazeDelta = SIMD2(0.028, -0.020) * env
            case .wink, .winkRight, .airKiss:
                affectDelta = SIMD2(0.72, 0.36) * env
                let dir: Float = (r == .winkRight) ? -1 : 1
                speechBrowAsym = 0.56 * dir * env
                speechHeadDelta = SIMD3(-0.030 * dir, 0.014, 0.064 * dir) * env
            case .curious:
                affectDelta = SIMD2(0.28, 0.96) * env
                speechBrowAsym = 0.85 * env
                speechHeadDelta = SIMD3(0.036, -0.016, -0.088) * env
            case .thinking:
                affectDelta = SIMD2(-0.18, 0.52) * env
                speechBrowAsym = 0.62 * env
                speechHeadDelta = SIMD3(-0.042, -0.018, 0.072) * env
                speechGazeDelta = SIMD2(0.034, 0.026) * env
            case .surprised, .awe:
                affectDelta = SIMD2(r == .awe ? 0.45 : -0.05, 1.32) * env
                speechHeadDelta = SIMD3(0, -0.030, -0.032) * env
            case .stern, .angry, .annoyed:
                let k: Float = (r == .angry) ? 1.0 : 0.82
                affectDelta = SIMD2(-0.78 * k, -1.12 * k) * env
                speechHeadDelta = SIMD3(0, 0.032 * k, -0.034 * k) * env
            case .skeptical:
                affectDelta = SIMD2(-0.46, -0.30) * env
                speechBrowAsym = 0.95 * env
                speechHeadDelta = SIMD3(0.030, 0.014, 0.072) * env
                speechGazeDelta = SIMD2(0.030, 0) * env
            case .smirk, .sly:
                affectDelta = SIMD2(0.54, 0.34) * env
                speechBrowAsym = (r == .sly ? -0.72 : 0.72) * env
                speechHeadDelta = SIMD3(-0.036, 0.012, 0.064) * env
                speechGazeDelta = SIMD2(r == .sly ? -0.032 : 0.024, 0) * env
            case .sad, .pout, .plead, .sigh:
                affectDelta = SIMD2(r == .plead ? -0.62 : -0.76, r == .plead ? 0.78 : 0.24) * env
                speechHeadDelta = SIMD3(0.022, 0.032, 0.068) * env
            case .nod:
                let n1 = sin(min(1, rxProgress * 2.0) * .pi)
                let n2 = rxProgress > 0.45 ? sin(min(1, (rxProgress - 0.45) * 2.1) * .pi) * 0.7 : 0
                speechHeadDelta = SIMD3(0, 0.062 * (n1 + n2), 0.024 * env)
                affectDelta = SIMD2(0.58, 0.32) * env
            case .shakeHead:
                let wave = sin(rxProgress * 2.0 * .pi) * env
                speechHeadDelta = SIMD3(0.068 * wave, 0.010 * env, -0.028 * env)
                affectDelta = SIMD2(-0.40, -0.24) * env
            case .eyeRoll:
                let up = rxEnv(0.08, 0.26, 0.66, 0.90)
                let arcX = -cos(rxProgress * .pi) * up
                speechGazeDelta = SIMD2(0.034 * arcX, 0.042 * up)
                speechHeadDelta = SIMD3(0, -0.020 * up, 0.044 * up)
            case .sleepy, .bored:
                speechHeadDelta = SIMD3(0.026, 0.028, -0.058) * env
                affectDelta = SIMD2(-0.34, -0.36) * env
            case .sultry:
                affectDelta = SIMD2(0.46, 0.18) * env
                speechBrowAsym = -0.45 * env
                speechHeadDelta = SIMD3(0.032, -0.022, -0.072) * env
                speechGazeDelta = SIMD2(-0.020, -0.012) * env
            case .headTilt:
                affectDelta = SIMD2(0.44, 0.62) * env
                speechBrowAsym = 0.72 * env
                speechHeadDelta = SIMD3(0.026, -0.010, 0.098) * env
            case .tease:
                affectDelta = SIMD2(0.56, 0.34) * env
                speechBrowAsym = 0.92 * env
                speechHeadDelta = SIMD3(-0.038, 0.020, -0.078) * env
                speechGazeDelta = SIMD2(0.030, 0.018) * env
            default:
                break
            }
        }
        let timelineBrowAsym: Float = (realSpeaking && inLipSync) ? mouth.browAsym : 0
        let targetBrowAsym = max(-1, min(1, timelineBrowAsym + speechBrowAsym))
        smoothSpeechBrowAsym += (targetBrowAsym - smoothSpeechBrowAsym) * (1 - exp(-dt * 12))

        // Follow the speaker's changes in pose, independent of the source
        // photo's orientation. Bound travel in eye spans and roll in radians.
        let angles = dittoFrame?.headAngles ?? mouth.head
        let speechGesture = dittoFrame?.gestureWeight ?? 1
        let baked = realSpeaking && dittoFrame == nil
        let turn = speechGesture * 0.062 * tanh(angles.y * 0.80) + smoothTilt.x * (baked ? 0.014 : 0.025) + speechHeadDelta.x
        let nod = speechGesture * (0.058 * tanh(angles.x * 0.62) + accent * (baked ? 0.034 : 0.044))
                  + smoothTilt.y * 0.016 + breathCentered * 0.005 + speechHeadDelta.y
        let roll = speechGesture * 0.048 * tanh(angles.z * 1.45) - smoothTilt.x * 0.012 + speechHeadDelta.z
        // Two stages soften changes of velocity; settle briskly after audio ends for a clean exit.
        let follow = realSpeaking
            ? SIMD3<Float>(1 - exp(-dt * 16), 1 - exp(-dt * 19), 1 - exp(-dt * 13))
            : SIMD3<Float>(1 - exp(-dt * 20), 1 - exp(-dt * 22), 1 - exp(-dt * 18))
        headTarget += (SIMD3(turn, nod, roll) * talking - headTarget) * follow
        headPose += (headTarget - headPose) * follow
        let idleNeckRoll: Float = (previewing || realSpeaking || preCenterForSpeech) ? 0
            : idleRoll * (1 - speechWeight) * (1 - gesture.frames.w) * is2D
        let pose = SIMD4<Float>(headPose.x, headPose.y, headPose.z + idleNeckRoll, speechWeight)
        // In each edge pair, even slices move right/down, odd ones left/up.
        var speechFlow = SIMD2<UInt32>.zero
        var speechTravel = SIMD2<Float>.zero
        // Keep the same deformation while the neck settles after the last syllable.
        if realSpeaking {
            if case .lipSync = playback { usesSpeechFlow = baked }
        } else if max(abs(headPose.x), abs(headPose.y)) < 0.0002 {
            usesSpeechFlow = false
        }
        if usesSpeechFlow {
            var displacement = SIMD2(headPose.x, headPose.y) * cellsPerTurn
            if case .lipSync = playback { displacement += trackingMotion.offset }
            let cols = LivePortraitLayout.gridCols
            let r = LivePortraitLayout.centerRow, c = LivePortraitLayout.centerCol
            let horizontal = 2 * (r * (cols - 1) + c)
            let vertical = LivePortraitLayout.vFlowBase + 2 * (r * cols + c)
            speechFlow = SIMD2(UInt32(horizontal - (displacement.x < 0 ? 1 : 0)),
                               UInt32(vertical - (displacement.y < 0 ? 2 * cols - 1 : 0)))
            speechTravel = simd_min(SIMD2(repeating: 1), simd_abs(displacement))
        }
        let counterGaze = SIMD2(headPose.x, headPose.y) * 0.16
        let cue = realSpeaking ? mouth.expression : .zero
        let glance = SIMD2(cue.z, cue.w)
        let gazeGoal = smoothTilt * SIMD2<Float>(0.016, 0.009) + glance + speechGazeDelta + gazeJitter * 0.55 - counterGaze
        gaze += (gazeGoal - gaze) * (1 - exp(-dt * 32))
        let baseSmile = cue.x < 0 ? cue.x : min(1, 0.06 + cue.x + max(0, accent) * 0.22)
        let baseBrow = cue.y != 0 ? (cue.y + max(0, accent) * 0.28) : max(0, accent) * 0.56
        let affect = SIMD2<Float>(
            max(-1, min(1, baseSmile + affectDelta.x)),
            max(-1, min(1.25, baseBrow + affectDelta.y))
        )
        let smileRate: Float = affect.x > speechAffect.x ? 12 : 7
        speechAffect += (affect - speechAffect) * SIMD2(1 - exp(-dt * smileRate), 1 - exp(-dt * 17))
        let idleLeadDelta = simd_clamp(idleLookGoal - idleLook, SIMD2(repeating: -0.10), SIMD2(repeating: 0.10)) * (0.55 * idleAmt)
        let look: SIMD2<Float> = previewing ? .zero : trackingMotion.headDirection(goalTilt + idleLeadDelta)
        focus.update(cursor: cursorTilt, target: look, facing: trackingMotion.facing, distance: distance,
                     still: Float(mouseIdleSec), jitter: gazeJitter, dt: dt,
                     active: is2D > 0.5 && !preCenterForSpeech && !trackingMotion.returning)
        let targetMicroAmt: Float = (previewing || mood != .none) ? 0 : (1 - min(1, speechWeight)) * (1 - gesture.frames.w)
        smoothMicroAmt += (targetMicroAmt - smoothMicroAmt) * (1 - exp(-dt * 8))
        let microAmt = smoothMicroAmt
        let returnWarmth = LivePortraitVoicePose.ramp(Float(now - idleCenterReturnAt), 0.0, 0.35)
            * (1.0 - LivePortraitVoicePose.ramp(Float(now - idleCenterReturnAt), 0.95, 2.2)) * idleAmt
        let microSmile = (0.045 + 0.045 * sin(t * 0.43 + 0.5) + 0.025 * sin(t * 0.19) + 0.16 * returnWarmth) * microAmt
        let microBrow = (0.075 * sin(t * 0.58 + 1.4) + 0.045 * sin(t * 0.27) + 0.08 * returnWarmth) * microAmt
        let microLid = (0.025 + 0.025 * sin(t * 0.37 + 2.1) + 0.05 * returnWarmth) * microAmt
        let micro: SIMD4<Float> = previewing ? .zero : SIMD4<Float>(microSmile, microBrow, microLid, microLid)
        let activeResting: SIMD4<Float> = previewing ? .zero : SIMD4<Float>(focus.smile, focus.brow, 0, 0)
        let resting = activeResting + micro
        let voiced = SIMD4<Float>(speechAffect.x, speechAffect.y, 0, 0)
        let activeExpression = (voiced * speechWeight + activeResting * (1 - speechWeight)) * centerGate
        var expression = (voiced * speechWeight + resting * (1 - speechWeight)) * centerGate
        expression.x = max(-1, min(1, expression.x))
        expression.y = max(-1, min(1.28, expression.y))
        let animatingFace = simd_distance(activeExpression, lastExpression) > 0.05 * dt
        lastExpression = activeExpression
        // At 120 Hz a missed refresh during a 30 fps hold costs 41.7 ms.
        // Use three refreshes per pose until the cursor and spring settle.
        // Avoid a short dip just as tracking resumes. Give the spring
        // a few frames at full cadence after it crosses the motion threshold.
        if fast || animatingFace { lastFastFrame = now }
        let shortHold = (mouseIdleSec < 2.5 || headSpeed > 0.25) &&
            window?.screen?.maximumFramesPerSecond == 120
        let displayCatchingUp = shortHold && display.catchingUp
        let targetFPS = (fast || animatingFace || displayCatchingUp || (shortHold && now - lastFastFrame < 0.10))
            ? 60 : (shortHold ? 40 : (idleMoving ? 30 : 20))
        if preferredFramesPerSecond != targetFPS {
            preferredFramesPerSecond = targetFPS
        }

        // Follow the actual pose so a fast sweep cannot correct a still-centred face.
        let facing = trackingMotion.facing
        let rollOffset = trackingMotion.rollCorrection(tilt: eyeBox.eyeTilt, neutral: neutralEyes.eyeTilt, dt: dt)
        let shoulders = trackingMotion.shoulders
        let glare = LivePortraitVoicePose.ramp(simd_length(facing), 0.12, 0.75)
        let trackingTurn = SIMD4(rollOffset, glare, shoulders.x, shoulders.y) * (1 - speechWeight) * is2D
        let corner = LivePortraitVoicePose.ramp(abs(facing.x), 0.40, 0.80)
                   * LivePortraitVoicePose.ramp(facing.y, 0.36, 0.83) * is2D
        let silentLead = focus.lead(for: eyeBox, lowerDiagonal: corner, glance: .zero)
        let eyeLead = silentLead * (1 - speechWeight) + gaze * speechWeight

        var reactionFrames = gesture.frames
        reactionFrames.w *= 1 - LivePortraitVoicePose.ramp(simd_length(trackingMotion.offset), 0.55, 0.73)

        let lutKey = (colorFilter, colorStrength, colorAdjustments)
        if lastLUTKey.map({ $0 != lutKey }) ?? true {
            lastLUTKey = lutKey
            hasColorLUT = !LivePortraitLUT.isIdentity(filter: colorFilter, strength: colorStrength, adjustments: colorAdjustments)
            if hasColorLUT {
                let n = LivePortraitLUT.size
                var lutData = LivePortraitLUT.buildRGBA16Unorm(filter: colorFilter, strength: colorStrength, adjustments: colorAdjustments)
                colorLUTTex.replace(
                    region: MTLRegionMake3D(0, 0, 0, n, n, n),
                    mipmapLevel: 0,
                    slice: 0,
                    withBytes: &lutData,
                    bytesPerRow: n * 8,
                    bytesPerImage: n * n * 8
                )
            }
        }

        var u = LPRenderUniformsSwift(
            tilt: glassTilt, cellFrac: cellFrac, slices: slices,
            textureBlend: textureBlend,
            blinkShiftL: blinkShiftL, blinkShiftR: blinkShiftR,
            blinkSlice: LivePortraitLayout.blinkBase + UInt32(bestAnchor),
            blinkT: blinkT,
            breath: breathCentered, mode: Float(frameStyle.rawValue), hover: smoothHover,
            talk: trackingMotion.rimGlow(talkGlow, dt: dt), clickPulse: clickPulse, eyeTilt: eyeBox.eyeTilt, is2D: is2D,
            sharpen: dynSharpen,
            leftEyeCenter: eyeBox.leftCenter, leftEyeRadius: eyeBox.leftRadius,
            rightEyeCenter: eyeBox.rightCenter, rightEyeRadius: eyeBox.rightRadius,
            time: t, hoverScale: 1.0,
            eyeLead: eyeLead, turn: trackingTurn,
            lowerDiagonal: (facing.x < 0 ? -corner : corner) * (1 - speechWeight),
            upperLift: LivePortraitVoicePose.ramp(-facing.y, 0.25, 0.95) * is2D * (1 - speechWeight),
            contourScale: corner > 0 ? LivePortraitFaceFit.contourScale(rest: neutralEyes, pose: eyeBox,
                neutralMouth: pack.lipLine, mouth: line) : .zero,
            speechParams: speechParams, lipSlices: lips.slices, lipBlend: lips.blend,
            contacts: lips.contacts, extraContacts: lips.extra,
            lipLine: line,
            teeth: dittoFrame == nil && lips.travel.z > 0 ? pack.lipCalibration.teeth : .zero,
            dental: pack.lipCalibration.dental.geometry, openings: lips.openings,
            dentalSlices: pack.lipCalibration.dental.slices,
            hasMouthDetail: pack.lipCalibration.mouthDetail == nil ? 0 : 1,
            hasArches: pack.lipCalibration.arches == nil ? 0 : 1,
            speechPose: pose, speechExpression: expression,
            gesture: SIMD4<Float>(0, smoothSpeechBrowAsym, 0, 0) * speechWeight * centerGate, neutralMouth: pack.lipLine,
            rimColor: pack.rimColor, blinkTransform: blinkScale,
            hairSway: hairPos,
            kissHeart: SIMD4(heartProg, heartDriftSign, heartOrigin.x, heartOrigin.y), reactionFrames: reactionFrames,
            flowH: flowH, flowV: flowV,
            speechFlow: speechFlow, speechTravel: speechTravel,
            lipSupport: lips.support, lipTravel: lips.travel, lipRegistration: lips.registration,
            extraRegistration: lips.extraRegistration,
            vowelCorners: lips.vowelCorners, contactCorners: lips.contactCorners, extraCorners: lips.extraCorners,
            colorGrade: LivePortraitFilter.original.matrix(strength: 0),
            adjustments: .zero,
            adjustmentsExtra: SIMD4(0, hasColorLUT ? 1 : 0, pack.reactionStream.hasFlows ? 1 : 0, 0),
            hdrParams: SIMD4(
                hdrHighlights,
                hdrFrameGlow,
                appliedHDR ? min(max(Float(window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1.0), 1.0), 4.0) : 1.0,
                appliedHDR ? 1 : 0
            )
        )

        // A Spaces transition can hold every drawable. Advance the springs,
        // eyelids and speech on every tick and submit only the newest pose.
        display.request(for: self) { [weak self, pack] drawable in
            guard let self, let cmd = self.commandQueue.makeCommandBuffer() else { return nil }
            let target = drawable.texture
            let tracking = u.is2D > 0.5 && dittoFrame == nil
            func interior(_ v: SIMD2<Float>) -> Bool {
                min(v.x, v.y) > 0.002 && max(v.x, v.y) < 0.998
            }
            let full = tracking && interior(u.textureBlend) && interior(u.cellFrac)
            let plain = tracking && u.speechPose == .zero && u.speechTravel == .zero &&
                u.speechExpression == .zero && u.gesture == .zero
            func atCorner(_ f: Float, _ w: Float) -> Bool {
                (f <= 0.002 && w <= 0.002) || (1 - f <= 0.002 && w >= 0.998)
            }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return nil }
            var size = SIMD2(UInt32(target.width), UInt32(target.height))
            enc.setFragmentBytes(&size, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 4)
            let pset = (target.pixelFormat == .rgba16Float ? hdrPipelines : nil) ?? sdrPipelines
            if tracking && u.reactionFrames.w > 0 {
                enc.setRenderPipelineState(pset.reactionPipeline)
            } else if tracking && atCorner(u.cellFrac.x, u.textureBlend.x) && atCorner(u.cellFrac.y, u.textureBlend.y) {
                enc.setRenderPipelineState(pset.singlePosePipeline)
            } else if plain {
                enc.setRenderPipelineState(full ? pset.plainFourPipeline : pset.plainTurnPipeline)
            } else {
                enc.setRenderPipelineState(full ? pset.fourPosePipeline : (tracking ? pset.trackingPipeline : pset.pipeline))
            }
            enc.setFragmentTexture(pack.frames, index: 0)
            enc.setFragmentTexture(pack.hairMask, index: 1)
            enc.setFragmentTexture(pack.fgMasks, index: 2)
            enc.setFragmentTexture(pack.flows, index: 3)
            enc.setFragmentTexture(pack.reactionStream.texture, index: 9)
            enc.setFragmentTexture(colorLUTTex, index: 10)
            enc.setFragmentTexture(pack.reactionStream.flowTexture ?? dummyReactionFlowTex, index: 11)
            enc.setFragmentTexture(pack.bgPlate, index: 12)
            enc.setFragmentBytes(&u, length: MemoryLayout<LPRenderUniformsSwift>.stride, index: 0)
            if !tracking {
                enc.setFragmentTexture(pack.lipCalibration.arches ?? pack.frames, index: 8)
                enc.setFragmentTexture(pack.lipCalibration.mouthDetail ?? pack.hairMask, index: 7)
                enc.setFragmentTexture(dittoFrame?.texA ?? pack.hairMask, index: 4)
                enc.setFragmentTexture(dittoFrame?.texB ?? pack.hairMask, index: 5)
                enc.setFragmentTexture(dittoFrame?.flowAB ?? zeroFlowTex, index: 6)
                let neutralEdges = dittoFrame?.neutralEdges ?? LivePortraitArticulation.emptyEdges
                neutralEdges.withUnsafeBytes { enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 3) }
                let edgesA = dittoFrame?.edgesA ?? LivePortraitArticulation.emptyEdges
                let edgesB = dittoFrame?.edgesB ?? LivePortraitArticulation.emptyEdges
                edgesA.withUnsafeBytes { enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
                edgesB.withUnsafeBytes { enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) }
            }
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            cmd.present(drawable)
            return cmd
        }
    }
}

struct LivePortraitOverlayHost: NSViewRepresentable {
    let renderSize: Double
    let pack: LivePortraitPack
    @ObservedObject var colors: LivePortraitColors
    let frameStyle: LivePortraitFrameStyle
    let idleEmotionsEnabled, hairPhysicsEnabled, motionSensorEnabled, lipSyncEnabled: Bool
    let hdrEnabled: Bool
    let hdrHighlights: Double
    let hdrFrameGlow: Double
    let dragTiltDeg: Double
    let hovered: Bool
    let reactionRequest: (id: UUID, reaction: LivePortraitReaction)?
    let companionEventToken: String

    final class Coordinator {
        var lastReactionId: UUID?
        var lastEventToken: String = ""
        var lastPackId: String = ""
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        if let v = LivePortraitMTKView(frame: .zero, pack: pack) {
            context.coordinator.lastPackId = pack.id
            context.coordinator.lastReactionId = reactionRequest?.id
            applyState(to: v, coordinator: context.coordinator)
            return v
        }
        return NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let v = nsView as? LivePortraitMTKView else { return }
        if v.pack.frames !== pack.frames || context.coordinator.lastPackId != pack.id {
            v.pack = pack
            context.coordinator.lastPackId = pack.id
        }
        applyState(to: v, coordinator: context.coordinator)
    }

    private func applyState(to v: LivePortraitMTKView, coordinator: Coordinator) {
        v.display.renderSize = renderSize
        v.colorFilter = colors.filter
        v.colorStrength = colors.strength
        v.colorAdjustments = colors.adjustments
        v.frameStyle = frameStyle
        v.idleEmotionsEnabled = idleEmotionsEnabled
        v.hairPhysicsEnabled = hairPhysicsEnabled
        v.motionSensorEnabled = motionSensorEnabled
        v.lipSyncEnabled = lipSyncEnabled
        v.hdrEnabled = hdrEnabled
        v.hdrHighlights = Float(hdrHighlights)
        v.hdrFrameGlow = Float(hdrFrameGlow)
        v.syncHDRMode()
        v.externalDragTiltDeg = Float(dragTiltDeg)
        v.externalHovered = hovered

        if let req = reactionRequest, req.id != coordinator.lastReactionId {
            coordinator.lastReactionId = req.id
            v.previewReaction(req.reaction)
        }
        if !companionEventToken.isEmpty && companionEventToken != coordinator.lastEventToken {
            coordinator.lastEventToken = companionEventToken
            if companionEventToken.hasPrefix("heart") { v.trigger(.airKiss) }
            else if companionEventToken.hasPrefix("wink") { v.trigger(.wink) }
            else if companionEventToken.hasPrefix("pet") { v.trigger(.smile) }
            else if companionEventToken.hasPrefix("smile") { v.trigger(.coySmile) }
            else if companionEventToken.hasPrefix("doze") { v.trigger(.dreamy) }
            else if companionEventToken.hasPrefix("surp") { v.trigger(.surprised) }
            else if companionEventToken.hasPrefix("kiss") { v.trigger(.kiss) }
        }
    }
}
