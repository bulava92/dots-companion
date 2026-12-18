import AppKit
import SwiftUI
import Combine
import CoreText
import QuartzCore
import SceneKit
import Metal

enum BotHDRMode {
    static let key = "bot-hdr-glow"
    static let intensityKey = "bot-hdr-intensity"
    static let unreadBadgeKey = "bot-hdr-unread-badge"
    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }
    static func isUnreadBadgeEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: unreadBadgeKey)
    }
    static func intensity(in defaults: UserDefaults = .standard) -> Double {
        guard defaults.object(forKey: intensityKey) != nil else { return 1.0 }
        return min(2.0, max(0.5, defaults.double(forKey: intensityKey)))
    }
}

@MainActor
private final class SharedHDRMetalPipeline {
    static let shared = SharedHDRMetalPipeline()
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let bot = Bot3DScene()
    let renderer: SCNRenderer
    let edrPipeline: MTLComputePipelineState?

    private static let edrShaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct EDRParams {
        float maxEDR;
        float intensity;
        float isNight;
    };

    kernel void edrBoost(
        texture2d<half, access::read> inTex [[texture(0)]],
        texture2d<half, access::write> outTex [[texture(1)]],
        constant EDRParams &p [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;
        float4 c = float4(inTex.read(gid));
        float a = clamp(c.a, 0.0f, 1.0f);
        if (a <= 0.001f || p.isNight > 0.5f) {
            outTex.write(half4(float4(c.rgb, a)), gid);
            return;
        }
        float3 rgb = c.rgb / max(a, 0.001f);
        float ceiling = max(1.0f, p.maxEDR);
        // When intensity < 0.05 (per-part/eye HDR only, global HDR off), pass scene linear HDR values straight
        // through without boosting non-HDR body/eyes, clamping uniformly only to display EDR headroom.
        if (p.intensity < 0.05f) {
            float outMax = max(rgb.r, max(rgb.g, rgb.b));
            float3 outRgb = outMax > ceiling ? rgb * (ceiling / outMax) : rgb;
            outTex.write(half4(float4(outRgb * a, a)), gid);
            return;
        }
        float peak = max(rgb.r, max(rgb.g, rgb.b));
        float mn = min(rgb.r, min(rgb.g, rgb.b));
        float sat = peak > 0.001f ? (peak - mn) / peak : 0.0f;

        float glowMask = smoothstep(0.24f, 0.88f, peak) * (0.35f + 0.65f * smoothstep(0.08f, 0.50f, sat));
        float specMask = smoothstep(0.84f, 0.99f, peak);
        // Attenuate EDR boost on semi-transparent silhouette edges so AA stays razor-smooth
        float edgeSafe = smoothstep(0.60f, 0.98f, c.a);
        float mask = max(glowMask, specMask * 0.72f) * edgeSafe;

        // Preserve chromaticity under EDR: deepen saturation on bright colored glow so pastels don't wash to white
        float lum = dot(rgb, float3(0.2126f, 0.7152f, 0.0722f));
        float chromaBoost = 1.0f + 0.30f * glowMask * smoothstep(0.12f, 0.45f, sat) * edgeSafe;
        float3 satRgb = max(mix(float3(lum), rgb, chromaBoost), float3(0.0f));

        float headroom = max(0.0f, p.maxEDR - 1.0f);
        float t = clamp((p.intensity - 0.5f) / 1.5f, 0.0f, 1.0f);
        float factor = mix(0.20f, 0.92f, t * t * 0.35f + t * 0.65f);
        float gain = 1.0f + headroom * factor * mask;

        float3 outRgb = satRgb * gain;
        // Scale uniformly if any channel exceeds current display EDR ceiling to prevent per-channel white clipping
        float outMax = max(outRgb.r, max(outRgb.g, outRgb.b));
        if (outMax > ceiling) {
            outRgb *= (ceiling / outMax);
        }
        outTex.write(half4(float4(outRgb * c.a, c.a)), gid);
    }
    """

    private init?() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let q = dev.makeCommandQueue() else { return nil }
        self.device = dev
        self.commandQueue = q
        self.renderer = SCNRenderer(device: dev, options: nil)
        self.renderer.scene = bot.scene
        if let lib = try? dev.makeLibrary(source: Self.edrShaderSource, options: nil),
           let fn = lib.makeFunction(name: "edrBoost") {
            self.edrPipeline = try? dev.makeComputePipelineState(function: fn)
        } else {
            self.edrPipeline = nil
        }
        bot.scene.lightingEnvironment.intensity = 1.12
        for node in bot.scene.rootNode.childNodes {
            if let light = node.light, light.type == .directional {
                light.intensity *= 1.15
            }
        }
    }
}

private struct EDRParams {
    var maxEDR: Float
    var intensity: Float
    var isNight: Float
}

@MainActor
final class HDRMetalBotView: NSView {
    private let pipeline: SharedHDRMetalPipeline
    private let ownBot: Bot3DScene?
    private let ownRenderer: SCNRenderer?
    private let metalLayer = CAMetalLayer()
    private var msaaColorTex: MTLTexture?
    private var resolveColorTex: MTLTexture?
    private var msaaDepthTex: MTLTexture?
    private var lastTexSize: (Int, Int) = (0, 0)
    private var lastPose: Bot3DPose?
    private var lastCustomSig: String = ""
    private var lastCustomPet: CustomPetSpec?
    private var lastIntensity: Double = BotHDRMode.intensity()
    private var lastRenderedSize: (Int, Int) = (0, 0)
    private var lastRenderedEDRKey: Int = -1
    private var lastEDREnabled: Bool = true
    private var hasRenderedFrame = false

    init?(metal: Void, isolatedScene: Bool = false) {
        guard let shared = SharedHDRMetalPipeline.shared else { return nil }
        self.pipeline = shared
        if isolatedScene {
            let b = Bot3DScene()
            b.scene.lightingEnvironment.intensity = 1.12
            for node in b.scene.rootNode.childNodes {
                if let light = node.light, light.type == .directional {
                    light.intensity *= 1.15
                }
            }
            let r = SCNRenderer(device: shared.device, options: nil)
            r.scene = b.scene
            self.ownBot = b
            self.ownRenderer = r
        } else {
            self.ownBot = nil
            self.ownRenderer = nil
        }
        super.init(frame: .zero)

        wantsLayer = true
        layer = metalLayer
        metalLayer.device = shared.device
        metalLayer.isOpaque = false
        metalLayer.backgroundColor = CGColor.clear
        metalLayer.pixelFormat = .rgba16Float
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        metalLayer.wantsExtendedDynamicRangeContent = true
        metalLayer.framebufferOnly = false
        metalLayer.maximumDrawableCount = 2
        metalLayer.presentsWithTransaction = false
        metalLayer.minificationFilter = .linear
        metalLayer.magnificationFilter = .linear
        metalLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
    }

    required init?(coder: NSCoder) { nil }

    private func targetDrawableSize(scale: CGFloat) -> (Int, Int) {
        let baseW = Int((bounds.width * scale).rounded())
        let baseH = Int((bounds.height * scale).rounded())
        guard baseW > 4, baseH > 4 else { return (0, 0) }
        // Exact 2x2 SSAA on top of 4x MSAA so thin specular highlights on ears/glasses never grain or alias.
        let w = min(1024, max(256, baseW * 2))
        let h = min(1024, max(256, baseH * 2))
        return (w, h)
    }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        if metalLayer.contentsScale != scale {
            metalLayer.contentsScale = scale
        }
        let (w, h) = targetDrawableSize(scale: scale)
        guard w > 4, h > 4 else { return }
        let sizeChanged = lastRenderedSize.0 != w || lastRenderedSize.1 != h
        if Int(metalLayer.drawableSize.width) != w || Int(metalLayer.drawableSize.height) != h {
            metalLayer.drawableSize = CGSize(width: w, height: h)
        }
        if (sizeChanged || !hasRenderedFrame), let pose = lastPose {
            _ = render(pose: pose, customPet: lastCustomPet, intensity: lastIntensity, edrEnabled: lastEDREnabled)
        }
    }

    func releaseAttachments() {
        msaaColorTex = nil
        resolveColorTex = nil
        msaaDepthTex = nil
        lastTexSize = (0, 0)
        lastRenderedSize = (0, 0)
        hasRenderedFrame = false
    }

    private func ensureAttachments(width: Int, height: Int, edrEnabled: Bool) {
        let colorFmt: MTLPixelFormat = edrEnabled ? .rgba16Float : .bgra8Unorm_srgb
        let needsResolveTex = edrEnabled
        if lastTexSize.0 == width &&
            lastTexSize.1 == height &&
            msaaColorTex?.pixelFormat == colorFmt &&
            (!needsResolveTex || resolveColorTex != nil) {
            return
        }
        lastTexSize = (width, height)
        let transientStorage: MTLStorageMode = pipeline.device.supportsFamily(.apple4) ? .memoryless : .private
        let cDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: colorFmt,
            width: width,
            height: height,
            mipmapped: false
        )
        cDesc.textureType = .type2DMultisample
        cDesc.sampleCount = 4
        cDesc.usage = .renderTarget
        cDesc.storageMode = transientStorage
        msaaColorTex = pipeline.device.makeTexture(descriptor: cDesc)

        if needsResolveTex {
            let rDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float,
                width: width,
                height: height,
                mipmapped: false
            )
            rDesc.usage = [.renderTarget, .shaderRead]
            rDesc.storageMode = .private
            resolveColorTex = pipeline.device.makeTexture(descriptor: rDesc)
        } else {
            resolveColorTex = nil
        }

        let dDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: width,
            height: height,
            mipmapped: false
        )
        dDesc.textureType = .type2DMultisample
        dDesc.sampleCount = 4
        dDesc.usage = .renderTarget
        dDesc.storageMode = transientStorage
        msaaDepthTex = pipeline.device.makeTexture(descriptor: dDesc)
    }

    @discardableResult
    func render(pose: Bot3DPose, customPet: CustomPetSpec? = nil, intensity: Double = BotHDRMode.intensity(), edrEnabled: Bool = true, forceRender: Bool = false) -> Bool {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        if metalLayer.contentsScale != scale { metalLayer.contentsScale = scale }
        let (w, h) = targetDrawableSize(scale: scale)
        if w <= 4 || h <= 4 {
            lastPose = pose
            lastCustomPet = customPet
            lastIntensity = intensity
            lastEDREnabled = edrEnabled
            return false
        }
        let effectiveCustom = customPet ?? CustomPetStore.currentOverride
        let customSig = customPet == nil ? CustomPetStore.currentSignature : (customPet?.signature ?? "")
        let screen = window?.screen ?? NSScreen.main
        let currentEDR = edrEnabled ? Double(screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1.0) : 1.0
        let maxEDR = edrEnabled ? min(3.5, max(1.0, currentEDR)) : 1.0
        let edrKey = edrEnabled ? Int((maxEDR * 20).rounded()) : 0
        let clampedIntensity = edrEnabled ? (intensity < 0.05 ? 0.0 : min(2.0, max(0.5, intensity))) : 0.0
        let hasAnimated = customPet == nil ? CustomPetStore.currentHasAnimatedParts : (effectiveCustom?.hasAnimatedParts == true)

        if !forceRender && !hasAnimated,
           hasRenderedFrame,
           lastPose == pose,
           lastCustomSig == customSig,
           lastEDREnabled == edrEnabled,
           abs(lastIntensity - clampedIntensity) < 0.001,
           lastRenderedSize.0 == w,
           lastRenderedSize.1 == h,
           lastRenderedEDRKey == edrKey {
            return true
        }

        let targetFmt: MTLPixelFormat = edrEnabled ? .rgba16Float : .bgra8Unorm_srgb
        if lastEDREnabled != edrEnabled || metalLayer.wantsExtendedDynamicRangeContent != edrEnabled || metalLayer.pixelFormat != targetFmt {
            metalLayer.wantsExtendedDynamicRangeContent = edrEnabled
            metalLayer.pixelFormat = targetFmt
            metalLayer.colorspace = edrEnabled
                ? CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
                : CGColorSpace(name: CGColorSpace.sRGB)
            metalLayer.framebufferOnly = !edrEnabled
        }

        lastPose = pose
        lastCustomPet = customPet
        lastCustomSig = customSig
        lastIntensity = clampedIntensity
        lastEDREnabled = edrEnabled
        if Int(metalLayer.drawableSize.width) != w || Int(metalLayer.drawableSize.height) != h {
            metalLayer.drawableSize = CGSize(width: w, height: h)
        }
        ensureAttachments(width: w, height: h, edrEnabled: edrEnabled)
        guard let drawable = metalLayer.nextDrawable(),
              let msaaColor = msaaColorTex,
              let msaaDepth = msaaDepthTex,
              let cmd = pipeline.commandQueue.makeCommandBuffer() else { return false }

        let useEDRPass = edrEnabled && pipeline.edrPipeline != nil && resolveColorTex != nil
        let bot = ownBot ?? pipeline.bot
        bot.apply(pose, customPet: effectiveCustom, edrEnabled: useEDRPass, globalHDR: clampedIntensity >= 0.05)

        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = msaaColor
        rp.colorAttachments[0].resolveTexture = useEDRPass ? resolveColorTex! : drawable.texture
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rp.colorAttachments[0].storeAction = .multisampleResolve
        rp.depthAttachment.texture = msaaDepth
        rp.depthAttachment.loadAction = .clear
        rp.depthAttachment.clearDepth = 1.0
        rp.depthAttachment.storeAction = .dontCare

        (ownRenderer ?? pipeline.renderer).render(
            atTime: CACurrentMediaTime(),
            viewport: CGRect(x: 0, y: 0, width: w, height: h),
            commandBuffer: cmd,
            passDescriptor: rp
        )

        if useEDRPass,
           let edrPipe = pipeline.edrPipeline,
           let srcTex = resolveColorTex,
           let enc = cmd.makeComputeCommandEncoder() {
            var params = EDRParams(
                maxEDR: Float(maxEDR),
                intensity: Float(clampedIntensity),
                isNight: pose.nightDim ? 1.0 : 0.0
            )
            enc.setComputePipelineState(edrPipe)
            enc.setTexture(srcTex, index: 0)
            enc.setTexture(drawable.texture, index: 1)
            enc.setBytes(&params, length: MemoryLayout<EDRParams>.stride, index: 0)
            let tw = max(1, edrPipe.threadExecutionWidth)
            let th = max(1, edrPipe.maxTotalThreadsPerThreadgroup / tw)
            let threads = MTLSize(width: w, height: h, depth: 1)
            let group = MTLSize(width: tw, height: th, depth: 1)
            enc.dispatchThreads(threads, threadsPerThreadgroup: group)
            enc.endEncoding()
        }

        cmd.present(drawable)
        cmd.commit()
        lastRenderedSize = (w, h)
        lastRenderedEDRKey = edrKey
        hasRenderedFrame = true
        return true
    }
}

@MainActor
final class Bot3DMetalSnapshotRenderer {
    static let shared: Bot3DMetalSnapshotRenderer? = Bot3DMetalSnapshotRenderer()

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let renderer: SCNRenderer
    private let bot = Bot3DScene()
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var lastSide: Int = 0
    private var msaaColorTex: MTLTexture?
    private var msaaDepthTex: MTLTexture?
    private var resolveTex: MTLTexture?

    private init?() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue() else { return nil }
        self.device = dev
        self.commandQueue = queue
        self.renderer = SCNRenderer(device: dev, options: nil)
        self.renderer.scene = bot.scene
    }

    private func ensureTextures(side: Int) {
        if lastSide == side && resolveTex != nil { return }
        lastSide = side
        let samples = device.supportsTextureSampleCount(4) ? 4 : (device.supportsTextureSampleCount(2) ? 2 : 1)
        let transientStorage: MTLStorageMode = device.supportsFamily(.apple4) ? .memoryless : .private

        if samples > 1 {
            let cDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm_srgb,
                width: side,
                height: side,
                mipmapped: false
            )
            cDesc.textureType = .type2DMultisample
            cDesc.sampleCount = samples
            cDesc.usage = .renderTarget
            cDesc.storageMode = transientStorage
            msaaColorTex = device.makeTexture(descriptor: cDesc)
        } else {
            msaaColorTex = nil
        }

        let dDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: side,
            height: side,
            mipmapped: false
        )
        if samples > 1 {
            dDesc.textureType = .type2DMultisample
            dDesc.sampleCount = samples
        }
        dDesc.usage = .renderTarget
        dDesc.storageMode = transientStorage
        msaaDepthTex = device.makeTexture(descriptor: dDesc)

        let rDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb,
            width: side,
            height: side,
            mipmapped: false
        )
        rDesc.usage = .renderTarget
        rDesc.storageMode = .shared
        resolveTex = device.makeTexture(descriptor: rDesc)
    }

    func render(pose: Bot3DPose, side: Int, customPet: CustomPetSpec?) -> CGImage? {
        let clamped = max(32, min(1024, side))
        ensureTextures(side: clamped)
        guard let target = resolveTex,
              let depth = msaaDepthTex,
              let cmd = commandQueue.makeCommandBuffer() else { return nil }

        bot.apply(pose, customPet: customPet)

        let rp = MTLRenderPassDescriptor()
        if let msaa = msaaColorTex {
            rp.colorAttachments[0].texture = msaa
            rp.colorAttachments[0].resolveTexture = target
            rp.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            rp.colorAttachments[0].texture = target
            rp.colorAttachments[0].storeAction = .store
        }
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rp.depthAttachment.texture = depth
        rp.depthAttachment.loadAction = .clear
        rp.depthAttachment.clearDepth = 1.0
        rp.depthAttachment.storeAction = .dontCare

        renderer.render(
            atTime: CACurrentMediaTime(),
            viewport: CGRect(x: 0, y: 0, width: clamped, height: clamped),
            commandBuffer: cmd,
            passDescriptor: rp
        )
        cmd.commit()
        cmd.waitUntilCompleted()

        let bpr = clamped * 4
        var bytes = Data(count: bpr * clamped)
        bytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            target.getBytes(base, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, clamped, clamped), mipmapLevel: 0)
        }
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(
            width: clamped,
            height: clamped,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bpr,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}

struct HDRUnreadBadgeView: NSViewRepresentable {
    let label: String
    let badgeH: CGFloat
    let intensity: Double
    let nightDim: Bool

    static let glowPad: CGFloat = 14

    static func badgeWidth(label: String, badgeH: CGFloat) -> CGFloat {
        label.count > 1 ? max(badgeH, badgeH + 7) : badgeH
    }

    final class BadgeHostView: NSView {
        private var lastKey: String = ""

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.wantsExtendedDynamicRangeContent = true
            layer?.contentsFormat = .RGBA16Float
            layer?.backgroundColor = CGColor.clear
            layer?.isOpaque = false
        }

        required init?(coder: NSCoder) { nil }

        func update(label: String, badgeH: CGFloat, intensity: Double, nightDim: Bool) {
            let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
            let screen = window?.screen ?? NSScreen.main
            let screenEDR = Double(screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1.0)
            let clamped = min(2.0, max(0.5, intensity))
            let desiredGain = nightDim ? 1.0 : (1.0 + 1.45 * clamped)
            let gain = nightDim ? 1.0 : min(max(1.0, screenEDR), min(3.8, desiredGain))
            let key = "\(label)|\(Int(badgeH))|\(Int((gain * 20).rounded()))|\(Int(scale))"
            if key == lastKey { return }
            lastKey = key

            let pad = HDRUnreadBadgeView.glowPad
            let capW = HDRUnreadBadgeView.badgeWidth(label: label, badgeH: badgeH)
            let totalW = capW + pad * 2
            let totalH = badgeH + pad * 2
            let pxW = max(1, Int((totalW * scale).rounded()))
            let pxH = max(1, Int((totalH * scale).rounded()))

            guard let cs = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3),
                  let ctx = CGContext(
                    data: nil,
                    width: pxW,
                    height: pxH,
                    bitsPerComponent: 32,
                    bytesPerRow: pxW * 16,
                    space: cs,
                    bitmapInfo: CGBitmapInfo.floatComponents.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return }

            ctx.scaleBy(x: scale, y: scale)
            let capRect = CGRect(x: pad, y: pad, width: capW, height: badgeH)
            let radius = badgeH * 0.5
            let path = CGPath(roundedRect: capRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

            let g = CGFloat(gain)
            let redFill = CGColor(colorSpace: cs, components: [1.0 * g, 0.075 * g, 0.12 * g, 1.0])!
            let redGlow = CGColor(colorSpace: cs, components: [1.0 * g, 0.07 * g, 0.11 * g, 0.80])!
            let ringGain = CGFloat(min(gain, 2.3))
            let whiteRing = CGColor(colorSpace: cs, components: [0.92 * ringGain, 0.92 * ringGain, 0.92 * ringGain, 0.96])!
            let textGain = CGFloat(min(gain, 2.6))
            let whiteText = CGColor(colorSpace: cs, components: [1.0 * textGain, 1.0 * textGain, 1.0 * textGain, 1.0])!

            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 8, color: redGlow)
            ctx.addPath(path)
            ctx.setFillColor(redFill)
            ctx.fillPath()
            ctx.restoreGState()

            ctx.saveGState()
            ctx.addPath(path)
            ctx.setStrokeColor(whiteRing)
            ctx.setLineWidth(1.5)
            ctx.strokePath()
            ctx.restoreGState()

            let fontSize = badgeH * 0.58
            let baseDesc = NSFont.systemFont(ofSize: fontSize, weight: .bold).fontDescriptor
            let font = baseDesc.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: fontSize) }
                ?? NSFont.systemFont(ofSize: fontSize, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): whiteText,
            ]
            let attrStr = NSAttributedString(string: label, attributes: attrs)
            let line = CTLineCreateWithAttributedString(attrStr)
            let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            let tx = capRect.midX - glyphBounds.midX
            let ty = capRect.midY - glyphBounds.midY
            ctx.saveGState()
            ctx.textPosition = CGPoint(x: tx, y: ty)
            CTLineDraw(line, ctx)
            ctx.restoreGState()

            if let cg = ctx.makeImage(), let layer = self.layer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.wantsExtendedDynamicRangeContent = true
                layer.contentsFormat = .RGBA16Float
                layer.contentsScale = scale
                layer.contents = cg
                CATransaction.commit()
            }
        }
    }

    func makeNSView(context: Context) -> BadgeHostView {
        let v = BadgeHostView(frame: .zero)
        v.update(label: label, badgeH: badgeH, intensity: intensity, nightDim: nightDim)
        return v
    }

    func updateNSView(_ nsView: BadgeHostView, context: Context) {
        nsView.update(label: label, badgeH: badgeH, intensity: intensity, nightDim: nightDim)
    }
}

private struct HDRBotPoseView: NSViewRepresentable {
    let pose: Bot3DPose
    let customPet: CustomPetSpec?
    let intensity: Double
    var edrEnabled: Bool = true
    var isolatedScene: Bool = false
    var animTick: Double = 0

    func makeNSView(context: Context) -> NSView {
        let v = HDRMetalBotView(metal: (), isolatedScene: isolatedScene) ?? NSView()
        (v as? HDRMetalBotView)?.render(pose: pose, customPet: customPet, intensity: intensity, edrEnabled: edrEnabled, forceRender: animTick > 0)
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? HDRMetalBotView)?.render(pose: pose, customPet: customPet, intensity: intensity, edrEnabled: edrEnabled, forceRender: animTick > 0)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        (nsView as? HDRMetalBotView)?.releaseAttachments()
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
    var hdrIntensity: Double = BotHDRMode.intensity()
    var liveMetal: Bool = false
    var isolatedScene: Bool = false
    var animTick: Double = 0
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
        let overscan = Bot3DScene.viewportOverscan
        let renderSize = size * overscan
        let basePx = size <= 96 ? 256 : (size <= 126 ? 384 : (size <= 165 ? 512 : 640))
        let px = min(1024, Int((Double(basePx) * overscan).rounded()))
        let effectiveCustom = customPet ?? CustomPetStore.currentOverride
        let hasCustomHDR = effectiveCustom?.hasHDRElements == true
        let useEDR = (hdrEnabled || hasCustomHDR) && !nightDim
        let effectiveIntensity = hdrEnabled ? hdrIntensity : 0.0
        Color.clear
            .frame(width: size, height: size)
            .overlay {
                Group {
                    if liveMetal || useEDR {
                        HDRBotPoseView(
                            pose: pose,
                            customPet: customPet,
                            intensity: effectiveIntensity,
                            edrEnabled: useEDR,
                            isolatedScene: isolatedScene,
                            animTick: animTick
                        )
                    } else if let snap = Bot3DSnapshot.render(pose: pose, side: px, customPet: customPet) {
                        Image(decorative: snap, scale: 1).resizable().interpolation(.high)
                    } else {
                        Face(wink: false, blink: false, size: size)
                    }
                }
                .frame(width: renderSize, height: renderSize)
                .allowsHitTesting(false)
            }
            .accessibilityLabel(CompanionBranding.name())
    }
}

struct MusicGrooveSample {
    let dt: Double
    let mix: Double
    let entryRem: Double
    let yaw: Double
    let pitch: Double
    let roll: Double
    let scaleY: Double

    static func sample(startedAt: TimeInterval, stoppedAt: TimeInterval?, stopStartMix: Double, at now: TimeInterval) -> MusicGrooveSample {
        let dt = max(0, now - startedAt)
        let enter = smoothstep(0, 0.65, dt)
        let entryRem = stoppedAt == nil ? (1.0 - enter) : 0.0
        let mix: Double
        if let s = stoppedAt {
            mix = stopStartMix * (1.0 - smoothstep(0, 0.65, now - s))
        } else {
            mix = enter
        }
        let beat = sin(dt * 4.6)
        let sway = sin(dt * 2.3)
        return MusicGrooveSample(
            dt: dt,
            mix: mix,
            entryRem: entryRem,
            yaw: 11.0 * sway * mix,
            pitch: -4.5 * abs(beat) * mix,
            roll: -5.0 * sway * mix,
            scaleY: 1.0 + 0.025 * abs(beat) * mix
        )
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
    var startedAt: TimeInterval = 0
    var stoppedAt: TimeInterval? = nil
    var stopStartMix: Double = 1.0
    var nightDim: Bool = false
    var hdrEnabled: Bool = false
    var hdrIntensity: Double = BotHDRMode.intensity()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            BotBodyFace(size: size, mood: .music(0.5), skin: skin, eyeColor: eyeColor, visorLabel: visorLabel, ringAlert: ringAlert, workingGlow: workingGlow, nightDim: nightDim, hdrEnabled: hdrEnabled, hdrIntensity: hdrIntensity, liveMetal: true)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { tick in
                let now = tick.date.timeIntervalSinceReferenceDate
                let baseStart = startedAt > 0 ? startedAt : now
                let g = MusicGrooveSample.sample(startedAt: baseStart, stoppedAt: stoppedAt, stopStartMix: stopStartMix, at: now)
                let mood: VisorMood = g.mix < 0.20
                    ? .neutral(blink: 0, lookX: Double(entryLook.x) * g.entryRem, lookY: Double(entryLook.y) * g.entryRem, sly: 0.35)
                    : .music(g.dt)
                let entryAngles = botGazeAngles(lookX: Double(entryLook.x), lookY: Double(entryLook.y))
                BotBodyFace(
                    size: size,
                    mood: mood,
                    skin: skin,
                    eyeColor: eyeColor,
                    visorLabel: visorLabel,
                    ringAlert: ringAlert,
                    yaw: entryAngles.yaw * g.entryRem + g.yaw,
                    pitch: entryAngles.pitch * g.entryRem + g.pitch,
                    roll: entryAngles.roll * g.entryRem + g.roll,
                    scaleY: g.scaleY,
                    workingGlow: workingGlow,
                    nightDim: nightDim,
                    hdrEnabled: hdrEnabled,
                    hdrIntensity: hdrIntensity,
                    liveMetal: true
                )
            }
        }
    }
}

struct LiveGazeFace: View {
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
    var hdrIntensity: Double = BotHDRMode.intensity()

    var body: some View {
        let renderSize = size * Bot3DScene.viewportOverscan
        Color.clear
            .frame(width: size, height: size)
            .overlay {
                LiveGazeHost(
                    size: renderSize,
                    skin: skin,
                    eyeColor: eyeColor,
                    visorLabel: visorLabel,
                    ringAlert: ringAlert,
                    sleepy: sleepy,
                    blink: blink,
                    sly: sly,
                    gaze: gaze,
                    workingGlow: workingGlow,
                    nightDim: nightDim,
                    hdrEnabled: hdrEnabled,
                    hdrIntensity: hdrIntensity
                )
                .frame(width: renderSize, height: renderSize)
                .allowsHitTesting(false)
            }
    }
}

private struct LiveGazeHost: NSViewRepresentable {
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
    var hdrIntensity: Double = BotHDRMode.intensity()

    @MainActor final class Coordinator {
        var config: LiveGazeHost
        weak var targetView: NSView?
        weak var targetLayer: CALayer?
        var hdrView: HDRMetalBotView?
        private var cancellable: AnyCancellable?
        private var customPetCancellable: AnyCancellable?
        private var lastCustomSig: String = CustomPetStore.currentOverride?.signature ?? ""
        private var lastRenderedPose: Bot3DPose?
        private var lastRenderedPx: Int = 0
        private var lastRenderedHDR: Bool = false
        private var lastRenderedHDRIntensity: Double = -1
        private var lastRenderedCustomSig: String = ""
        private var partAnimTimer: Timer?

        init(_ config: LiveGazeHost) {
            self.config = config
            self.customPetCancellable = NotificationCenter.default.publisher(for: .customPetDidChange)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    guard let self else { return }
                    self.lastCustomSig = CustomPetStore.currentSignature
                    self.draw(head: self.config.gaze.look, eye: self.config.gaze.eyeLook, force: true)
                }
        }

        deinit {
            partAnimTimer?.invalidate()
            partAnimTimer = nil
        }

        func stopPartAnimTimer() {
            partAnimTimer?.invalidate()
            partAnimTimer = nil
        }

        private func syncPartAnimTimer() {
            let needsAnim = CustomPetStore.currentHasAnimatedParts
            if needsAnim && partAnimTimer == nil {
                let t = Timer(timeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if DotsScrollCoordinator.scrolling { return }
                        if let win = self.targetView?.window, !win.occlusionState.contains(.visible) { return }
                        self.draw(head: self.config.gaze.look, eye: self.config.gaze.eyeLook, force: true)
                    }
                }
                t.tolerance = 0.012
                RunLoop.main.add(t, forMode: .default)
                partAnimTimer = t
            } else if !needsAnim && partAnimTimer != nil {
                stopPartAnimTimer()
            }
        }

        func bind(view: NSView, layer: CALayer, gaze: GazeState) {
            self.targetView = view
            self.targetLayer = layer
            self.lastRenderedPose = nil
            cancellable = gaze.$look.sink { [weak self, weak gaze] look in
                self?.draw(head: look, eye: gaze?.eyeLook ?? look)
            }
            draw(head: gaze.look, eye: gaze.eyeLook)
        }

        func update(_ newConfig: LiveGazeHost) {
            let gazeChanged = config.gaze !== newConfig.gaze
            let currentCustomSig = CustomPetStore.currentSignature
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
                config.hdrEnabled != newConfig.hdrEnabled ||
                config.hdrIntensity != newConfig.hdrIntensity
            lastCustomSig = currentCustomSig
            config = newConfig
            if gazeChanged, let view = targetView, let layer = targetLayer {
                bind(view: view, layer: layer, gaze: newConfig.gaze)
            } else if visualChanged {
                draw(head: config.gaze.look, eye: config.gaze.eyeLook)
            }
            syncPartAnimTimer()
        }

        func draw(head: CGPoint, eye: CGPoint, force: Bool = false) {
            guard let layer = targetLayer else { return }
            syncPartAnimTimer()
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
            let hasCustomHDR = CustomPetStore.currentOverride?.hasHDRElements == true
            let useHDR = (config.hdrEnabled || hasCustomHDR) && !config.nightDim
            let effectiveIntensity = config.hdrEnabled ? config.hdrIntensity : 0.0
            let px = config.size <= 96 ? 256 : (config.size <= 126 ? 384 : (config.size <= 165 ? 512 : 640))
            if !force &&
                lastRenderedPose == pose &&
                lastRenderedPx == px &&
                lastRenderedHDR == useHDR &&
                (!useHDR || lastRenderedHDRIntensity == effectiveIntensity) &&
                lastRenderedCustomSig == lastCustomSig {
                return
            }
            // Always render live gaze via async Metal CAMetalLayer (both HDR and SDR)
            // so gaze updates never call synchronous `cmd.waitUntilCompleted()` on the main thread.
            if let host = targetView {
                if hdrView == nil, let hv = HDRMetalBotView(metal: ()) {
                    hv.autoresizingMask = [.width, .height]
                    hv.frame = host.bounds
                    host.addSubview(hv)
                    hdrView = hv
                }
                if let hv = hdrView {
                    if hv.frame != host.bounds { hv.frame = host.bounds }
                    let rendered = hv.render(pose: pose, intensity: effectiveIntensity, edrEnabled: useHDR, forceRender: force)
                    if rendered {
                        lastRenderedPose = pose
                        lastRenderedPx = px
                        lastRenderedHDR = useHDR
                        lastRenderedHDRIntensity = useHDR ? effectiveIntensity : -1
                        lastRenderedCustomSig = lastCustomSig
                        if hv.isHidden || layer.contents != nil {
                            CATransaction.begin()
                            CATransaction.setDisableActions(true)
                            hv.isHidden = false
                            layer.contents = nil
                            CATransaction.commit()
                        }
                        return
                    }
                }
            }
            guard let snap = Bot3DSnapshot.render(pose: pose, side: px) else { return }
            lastRenderedPose = pose
            lastRenderedPx = px
            lastRenderedHDR = false
            lastRenderedHDRIntensity = -1
            lastRenderedCustomSig = lastCustomSig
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
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stopPartAnimTimer()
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
        BotBodyFace(size: size, mood: expression.mood, skin: skin, eyeColor: eyeColor, nightDim: nightDim, hdrEnabled: hdrEnabled, liveMetal: true)
    }
}
