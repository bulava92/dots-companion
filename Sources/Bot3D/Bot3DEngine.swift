import AppKit
import QuartzCore
import SceneKit
import SwiftUI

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
    var lastVisorKey: (VisorMood, BotEyeColor, String?, String)?
    var lastVisorHDRKey: (Bool, Bool, Double)?
    private var lastAmberKey: (Bool, Int, Bool)?
    private static let amberAlertDiffuse = NSColor(red: 1.0, green: 0.24, blue: 0.20, alpha: 1)
    private static let amberAlertEmission = NSColor(red: 1.0, green: 0.18, blue: 0.15, alpha: 1)
    private static let amberNormalDiffuse = NSColor(red: 1.0, green: 0.74, blue: 0.22, alpha: 1)
    private static let amberNormalEmission = NSColor(red: 1.0, green: 0.64, blue: 0.14, alpha: 1)
    var visorCache: [String: Any] = [:]
    var visorCacheOrder: [String] = []
    let maxVisorCacheEntries = 24
    func quantizeMood(_ mood: VisorMood) -> VisorMood {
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
        case .music(let v):
            let period = Double.pi / 7.5
            let wrapped = v.truncatingRemainder(dividingBy: period)
            let norm = wrapped < 0 ? wrapped + period : wrapped
            let step = (norm / period * 10.0).rounded().truncatingRemainder(dividingBy: 10.0)
            return .music(step / 10.0 * period)
        case .scan(let v): return .scan((v * 40).rounded() / 40)
        case .thinking(let v): return .thinking((v * 12).rounded() / 12)
        case .rainbow(let v): return .rainbow((v * 12).rounded() / 12)
        }
    }
    func visorCacheKey(_ mood: VisorMood, _ color: BotEyeColor, _ label: String?) -> String? {
        guard label == nil else { return nil }
        switch mood {
        case .neutral(let b, let lx, let ly, let s):
            return "n:\(b):\(lx):\(ly):\(s):\(color.rawValue)"
        case .music(let t):
            return "m:\(Int((t * 1000).rounded())):\(color.rawValue)"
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

    private func applyCustomPet(_ spec: CustomPetSpec?, cachedSignature: String? = nil) {
        let sig = cachedSignature ?? (spec?.signature ?? "")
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

    func apply(_ pose: Bot3DPose, customPet: CustomPetSpec? = nil, edrEnabled: Bool = false, globalHDR: Bool = false) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        let customSpec = customPet ?? CustomPetStore.currentOverride
        let cachedSig: String? = customPet == nil ? CustomPetStore.currentSignature : nil
        if let customSpec {
            applyCustomPet(customSpec, cachedSignature: cachedSig)
            if !customPartAnimState.isEmpty {
                Bot3DCustomPartsV2.updateAnimations(customPartAnimState, at: CACurrentMediaTime())
            }
        } else {
            if !lastCustomSig.isEmpty { applyCustomPet(nil, cachedSignature: "") }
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
            let hasGlasses = appliedAccessories.contains(.glasses)
            let xAmp = hasGlasses ? 0.052 : 0.118
            let yAmp = hasGlasses ? 0.045 : 0.078
            eyeNode.position = SCNVector3(cx * xAmp * vs, eyeBaseY - cy * yAmp * vs, eyeBaseZ + 0.004)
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
        applyVisorTextureAndHDR(pose: pose, customSpec: customSpec, edrEnabled: edrEnabled, globalHDR: globalHDR)
        let amberKey = (pose.ringAlert, Int((pose.workingGlow * 50).rounded()), pose.nightDim)
        if lastAmberKey == nil || lastAmberKey! != amberKey {
            lastAmberKey = amberKey
            if pose.ringAlert {
                amberMaterial.diffuse.contents = Self.amberAlertDiffuse
                amberMaterial.emission.contents = Self.amberAlertEmission
                amberMaterial.emission.intensity = pose.nightDim ? 1.4 : 2.6
            } else {
                amberMaterial.diffuse.contents = Self.amberNormalDiffuse
                amberMaterial.emission.contents = Self.amberNormalEmission
                amberMaterial.emission.intensity = (1.4 + pose.workingGlow * 2.4) * (pose.nightDim ? 0.45 : 1.0)
            }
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
