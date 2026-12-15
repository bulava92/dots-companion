import AppKit
import SceneKit

enum Bot3DCustomPartsV2 {
    // MARK: - 2D -> 3D Extruded Shapes (centered at origin)

    static func starPath(outerRadius: CGFloat, innerRadius: CGFloat, points: Int = 5) -> NSBezierPath {
        let path = NSBezierPath()
        let total = points * 2
        for i in 0..<total {
            let r = (i % 2 == 0) ? outerRadius : innerRadius
            let ang = CGFloat.pi / 2.0 + CGFloat(i) * (CGFloat.pi / CGFloat(points))
            let pt = NSPoint(x: cos(ang) * r, y: sin(ang) * r)
            if i == 0 {
                path.move(to: pt)
            } else {
                path.line(to: pt)
            }
        }
        path.close()
        return path
    }

    static func heartPath(size: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        let steps = 48
        let s = size / 16.0
        for i in 0..<steps {
            let t = CGFloat(i) * (2.0 * CGFloat.pi / CGFloat(steps))
            let sinT = sin(t)
            let x = 16.0 * sinT * sinT * sinT * s
            let y = (13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t) + 1.5) * s
            let pt = NSPoint(x: x, y: y)
            if i == 0 {
                path.move(to: pt)
            } else {
                path.line(to: pt)
            }
        }
        path.close()
        return path
    }

    static func crescentPath(radius: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        let outerSteps = 28
        let innerSteps = 24
        let startAng: CGFloat = -0.78 * CGFloat.pi
        let endAng: CGFloat = 0.78 * CGFloat.pi
        // Outer arc (left-facing crescent curve)
        for i in 0...outerSteps {
            let t = CGFloat(i) / CGFloat(outerSteps)
            let ang = startAng + t * (endAng - startAng)
            let pt = NSPoint(x: -cos(ang) * radius, y: sin(ang) * radius)
            if i == 0 {
                path.move(to: pt)
            } else {
                path.line(to: pt)
            }
        }
        // Inner cutout arc returning from top tip to bottom tip
        let topPt = NSPoint(x: -cos(endAng) * radius, y: sin(endAng) * radius)
        let botPt = NSPoint(x: -cos(startAng) * radius, y: sin(startAng) * radius)
        let innerOffsetX = radius * 0.36
        let dx = topPt.x - innerOffsetX
        let dy = topPt.y
        let innerR = sqrt(dx * dx + dy * dy)
        let innerStart = atan2(topPt.y, topPt.x - innerOffsetX)
        let innerEnd = atan2(botPt.y, botPt.x - innerOffsetX)
        for i in 1...innerSteps {
            let t = CGFloat(i) / CGFloat(innerSteps)
            let ang = innerStart + t * (innerEnd - innerStart)
            let pt = NSPoint(x: innerOffsetX + cos(ang) * innerR, y: sin(ang) * innerR)
            path.line(to: pt)
        }
        path.close()
        return path
    }

    static func makeShapeGeometry(path: NSBezierPath, depth: CGFloat, chamfer: CGFloat, material: SCNMaterial) -> SCNGeometry {
        path.flatness = 0.002
        let shape = SCNShape(path: path, extrusionDepth: depth)
        shape.chamferRadius = chamfer
        shape.chamferMode = .both
        shape.materials = [material]
        return shape
    }

    static func makeGemGeometry(radius: CGFloat, height: CGFloat, material: SCNMaterial) -> SCNNode {
        let root = SCNNode()
        let top = SCNCone(topRadius: 0.0, bottomRadius: radius, height: height * 0.52)
        top.radialSegmentCount = 6
        top.materials = [material]
        let tn = SCNNode(geometry: top)
        tn.position = SCNVector3(0, height * 0.26, 0)
        root.addChildNode(tn)

        let bot = SCNCone(topRadius: radius, bottomRadius: 0.0, height: height * 0.48)
        bot.radialSegmentCount = 6
        bot.materials = [material]
        let bn = SCNNode(geometry: bot)
        bn.position = SCNVector3(0, -height * 0.24, 0)
        root.addChildNode(bn)
        return root
    }

    // MARK: - Shell Geometry & v2 Material Application

    static func updateShellGeometry(for shape: CustomBodyShape, shellNode: SCNNode, ceramicMaterial: SCNMaterial) {
        if shape == .pearl {
            if !(shellNode.geometry is SCNSphere) {
                let sphere = SCNSphere(radius: 0.90)
                sphere.segmentCount = 96
                sphere.materials = [ceramicMaterial]
                shellNode.geometry = sphere
            }
        } else {
            if !(shellNode.geometry is SCNCapsule) {
                let cap = SCNCapsule(capRadius: 0.82, height: 1.92)
                cap.radialSegmentCount = 96
                cap.capSegmentCount = 48
                cap.materials = [ceramicMaterial]
                shellNode.geometry = cap
            }
        }
    }

    static func applyMaterials(
        spec: CustomPetSpec,
        ceramic: SCNMaterial,
        titanium: SCNMaterial,
        accent: SCNMaterial,
        emissiveAccent: SCNMaterial
    ) {
        let bodyCol = NSColor(hexString: spec.body.color) ?? NSColor(red: 0.12, green: 0.12, blue: 0.16, alpha: 1)
        let trimCol = NSColor(hexString: spec.body.trimColor) ?? NSColor(red: 0.55, green: 0.60, blue: 0.72, alpha: 1)
        let eyeCol = NSColor(hexString: spec.visor.eyeColor) ?? NSColor(red: 0.78, green: 0.92, blue: 1.0, alpha: 1)
        let glowCol = NSColor(hexString: spec.visor.eyeGlow) ?? eyeCol

        let irid = max(0, min(1, spec.body.iridescence))
        let coat = max(0, min(1, spec.body.clearcoat))
        let sheen = max(0, min(1, spec.body.sheen))

        ceramic.diffuse.contents = bodyCol
        ceramic.roughness.contents = max(0.05, min(1.0, spec.body.roughness))
        ceramic.metalness.contents = max(0.0, min(1.0, spec.body.metalness))
        ceramic.transparency = CGFloat(max(0.35, min(1.0, spec.body.opacity)))

        let defaultCoat = spec.body.opacity < 0.9 ? 0.92 : (spec.body.roughness < 0.25 ? 0.75 : 0.28)
        let effCoat = max(coat > 0.001 ? coat : defaultCoat, irid * 0.72)
        ceramic.clearCoat.contents = effCoat
        ceramic.clearCoatRoughness.contents = (coat > 0.001 || irid > 0.01)
            ? max(0.04, 0.26 - effCoat * 0.20)
            : (spec.body.opacity < 0.9 ? 0.06 : 0.24)

        if irid > 0.01 || sheen > 0.01 {
            let sheenTint = spec.body.sheenColor.flatMap { NSColor(hexString: $0) }
                ?? NSColor(red: 0.90, green: 0.84, blue: 1.0, alpha: 1)
            ceramic.emission.contents = sheenTint
            ceramic.emission.intensity = CGFloat(min(0.42, irid * 0.20 + sheen * 0.24))
        } else {
            ceramic.emission.contents = NSColor.black
            ceramic.emission.intensity = 0.0
        }

        titanium.diffuse.contents = trimCol
        titanium.metalness.contents = max(0.42, min(0.86, spec.body.metalness + 0.28))
        titanium.roughness.contents = max(0.18, min(0.36, spec.body.roughness))

        accent.diffuse.contents = trimCol
        accent.metalness.contents = 0.08
        accent.roughness.contents = 0.34

        emissiveAccent.diffuse.contents = eyeCol
        emissiveAccent.emission.contents = glowCol
        emissiveAccent.emission.intensity = 1.65
    }

    // MARK: - Arms (classic / glow_pods / paws)

    static func buildArms(
        style: CustomArmStyle,
        metrics: BotBodyMetrics,
        leftArm: SCNNode,
        rightArm: SCNNode,
        mats: Bot3DMaterialSet
    ) {
        leftArm.childNodes.forEach { $0.removeFromParentNode() }
        rightArm.childNodes.forEach { $0.removeFromParentNode() }

        for side in [-1.0, 1.0] {
            let sf = CGFloat(side)
            let armPivot = side < 0 ? leftArm : rightArm
            armPivot.position = SCNVector3(sf * metrics.armX, metrics.armY, 0.0)

            switch style {
            case .classic:
                let podRimGeo = SCNCapsule(capRadius: 0.16, height: 0.60)
                podRimGeo.radialSegmentCount = 32
                podRimGeo.materials = [mats.titanium]
                let podRim = SCNNode(geometry: podRimGeo)
                podRim.scale = SCNVector3(0.40, 1.0, 0.82)
                podRim.position = SCNVector3(0.0, -0.14, 0.0)
                podRim.eulerAngles = SCNVector3(0, 0, sf * 0.08)
                armPivot.addChildNode(podRim)

                let podCapGeo = SCNCapsule(capRadius: 0.14, height: 0.52)
                podCapGeo.materials = [mats.ceramic]
                let podCap = SCNNode(geometry: podCapGeo)
                podCap.scale = SCNVector3(0.38, 0.94, 0.78)
                podCap.position = SCNVector3(sf * 0.022, -0.14, 0.0)
                podCap.eulerAngles = SCNVector3(0, 0, sf * 0.08)
                armPivot.addChildNode(podCap)

            case .glow_pods:
                let podGeo = SCNCapsule(capRadius: 0.165, height: 0.58)
                podGeo.radialSegmentCount = 32
                podGeo.materials = [mats.ceramic]
                let podNode = SCNNode(geometry: podGeo)
                podNode.scale = SCNVector3(0.46, 1.0, 0.84)
                podNode.position = SCNVector3(sf * 0.015, -0.14, 0.0)
                podNode.eulerAngles = SCNVector3(0, 0, sf * 0.08)
                armPivot.addChildNode(podNode)

                let rimGeo = SCNCapsule(capRadius: 0.155, height: 0.54)
                rimGeo.radialSegmentCount = 24
                rimGeo.materials = [mats.titanium]
                let rimNode = SCNNode(geometry: rimGeo)
                rimNode.scale = SCNVector3(0.38, 0.96, 0.80)
                rimNode.position = SCNVector3(-sf * 0.01, -0.14, 0.0)
                rimNode.eulerAngles = SCNVector3(0, 0, sf * 0.08)
                armPivot.addChildNode(rimNode)

                // Glowing vertical LED strip along outer face matching eye glow
                let stripGeo = SCNCapsule(capRadius: 0.025, height: 0.34)
                stripGeo.radialSegmentCount = 16
                stripGeo.materials = [mats.emissiveAccent]
                let stripNode = SCNNode(geometry: stripGeo)
                stripNode.scale = SCNVector3(0.65, 1.0, 1.15)
                stripNode.position = SCNVector3(sf * 0.075, -0.14, 0.028)
                stripNode.eulerAngles = SCNVector3(0, 0, sf * 0.08)
                armPivot.addChildNode(stripNode)

            case .paws:
                let pawGeo = SCNSphere(radius: 0.175)
                pawGeo.segmentCount = 28
                pawGeo.materials = [mats.ceramic]
                let pawNode = SCNNode(geometry: pawGeo)
                pawNode.scale = SCNVector3(0.62, 1.24, 0.78)
                pawNode.position = SCNVector3(sf * 0.02, -0.14, 0.02)
                pawNode.eulerAngles = SCNVector3(-0.10, 0, sf * 0.14)
                armPivot.addChildNode(pawNode)

                // Soft paw pad on front face
                let padGeo = SCNSphere(radius: 0.068)
                padGeo.segmentCount = 18
                padGeo.materials = [mats.accent]
                let padNode = SCNNode(geometry: padGeo)
                padNode.scale = SCNVector3(0.75, 0.85, 0.35)
                padNode.position = SCNVector3(sf * 0.04, -0.17, 0.12)
                armPivot.addChildNode(padNode)

                // Three tiny toe beans above the pad
                for bean in [(-0.042, 0.068), (0.0, 0.086), (0.042, 0.068)] {
                    let bGeo = SCNSphere(radius: 0.024)
                    bGeo.segmentCount = 14
                    bGeo.materials = [mats.accent]
                    let bn = SCNNode(geometry: bGeo)
                    bn.scale = SCNVector3(0.85, 1.0, 0.45)
                    bn.position = SCNVector3(sf * 0.04 + CGFloat(bean.0), -0.17 + CGFloat(bean.1), 0.13)
                    armPivot.addChildNode(bn)
                }
            }
        }
    }

    // MARK: - Forehead Emblems

    static func buildForehead(
        forehead: CustomPetForehead?,
        metrics: BotBodyMetrics,
        parent: SCNNode
    ) {
        guard let fh = forehead, fh.style != .none else { return }

        let col = NSColor(hexString: fh.color) ?? NSColor(red: 0.94, green: 0.95, blue: 0.98, alpha: 1)
        let mat = SCNMaterial()
        if fh.glow {
            mat.lightingModel = .constant
            mat.diffuse.contents = col
            mat.emission.contents = col
            mat.emission.intensity = 1.65
        } else {
            mat.lightingModel = .physicallyBased
            mat.diffuse.contents = col
            mat.metalness.contents = 0.62
            mat.roughness.contents = 0.18
            mat.clearCoat.contents = 0.75
        }

        let root = SCNNode()
        root.position = metrics.foreheadPos
        root.eulerAngles = SCNVector3(metrics.foreheadPitch, 0, 0)

        switch fh.style {
        case .none:
            return
        case .crescent:
            let geo = makeShapeGeometry(path: crescentPath(radius: 0.105), depth: 0.024, chamfer: 0.008, material: mat)
            let node = SCNNode(geometry: geo)
            node.eulerAngles = SCNVector3(0, 0, -0.18)
            root.addChildNode(node)
        case .star:
            let geo = makeShapeGeometry(path: starPath(outerRadius: 0.105, innerRadius: 0.046), depth: 0.024, chamfer: 0.007, material: mat)
            root.addChildNode(SCNNode(geometry: geo))
        case .heart:
            let geo = makeShapeGeometry(path: heartPath(size: 0.095), depth: 0.024, chamfer: 0.008, material: mat)
            root.addChildNode(SCNNode(geometry: geo))
        case .gem:
            let gem = makeGemGeometry(radius: 0.068, height: 0.175, material: mat)
            gem.scale = SCNVector3(1.0, 1.0, 0.55)
            root.addChildNode(gem)
        }

        parent.addChildNode(root)
    }

    // MARK: - Outfit (chiffon_scarf / bow_tie / collar / brooch)

    static func buildOutfit(
        outfit: CustomPetOutfit?,
        metrics: BotBodyMetrics,
        parent: SCNNode,
        mats: Bot3DMaterialSet
    ) {
        guard let out = outfit, out.style != .none else { return }

        let fabricCol = NSColor(hexString: out.color) ?? NSColor(red: 0.76, green: 0.60, blue: 0.90, alpha: 1)
        let accentCol = NSColor(hexString: out.accentColor) ?? NSColor(red: 0.94, green: 0.95, blue: 0.98, alpha: 1)
        let op = CGFloat(max(0.1, min(1.0, out.opacity)))

        let fabricMat = SCNMaterial()
        fabricMat.lightingModel = .physicallyBased
        fabricMat.diffuse.contents = fabricCol
        fabricMat.metalness.contents = 0.04
        fabricMat.roughness.contents = 0.58
        fabricMat.clearCoat.contents = 0.18
        fabricMat.transparency = op
        fabricMat.isDoubleSided = true

        let pinMat = SCNMaterial()
        pinMat.lightingModel = .physicallyBased
        pinMat.diffuse.contents = accentCol
        pinMat.metalness.contents = 0.72
        pinMat.roughness.contents = 0.16
        pinMat.clearCoat.contents = 0.85

        let root = SCNNode()
        root.position = SCNVector3(0, metrics.outfitY, 0)

        let frontZ = metrics.frontZ * 0.86

        switch out.style {
        case .none:
            return

        case .chiffon_scarf:
            // Translucent draped chiffon band hugging lower neck/waist
            let ringR = metrics.sideX * 0.84
            let band = SCNTorus(ringRadius: ringR, pipeRadius: 0.105)
            band.ringSegmentCount = 56
            band.pipeSegmentCount = 20
            band.materials = [fabricMat]
            let bandNode = SCNNode(geometry: band)
            bandNode.scale = SCNVector3(1.0, 0.82, (metrics.frontZ / max(0.1, metrics.sideX)) * 0.95)
            bandNode.eulerAngles = SCNVector3(0.14, 0, 0)
            root.addChildNode(bandNode)

            // Secondary soft overlapping chiffon fold in front
            let fold = SCNTorus(ringRadius: ringR * 0.98, pipeRadius: 0.075)
            fold.ringSegmentCount = 48
            fold.pipeSegmentCount = 16
            fold.materials = [fabricMat]
            let foldNode = SCNNode(geometry: fold)
            foldNode.scale = SCNVector3(1.0, 0.70, (metrics.frontZ / max(0.1, metrics.sideX)) * 0.97)
            foldNode.position = SCNVector3(0, -0.055, 0.025)
            foldNode.eulerAngles = SCNVector3(0.20, 0, -0.06)
            root.addChildNode(foldNode)

            // Side knot + flowing chiffon tails on front-right
            let knotPos = SCNVector3(0.32, -0.04, frontZ * 0.95)
            let knot = SCNSphere(radius: 0.095)
            knot.segmentCount = 20
            knot.materials = [fabricMat]
            let kn = SCNNode(geometry: knot)
            kn.scale = SCNVector3(1.15, 0.92, 0.72)
            kn.position = knotPos
            root.addChildNode(kn)

            for idx in 0..<2 {
                let tail = SCNCapsule(capRadius: 0.068, height: idx == 0 ? 0.34 : 0.27)
                tail.radialSegmentCount = 18
                tail.materials = [fabricMat]
                let tn = SCNNode(geometry: tail)
                tn.scale = SCNVector3(1.15, 1.0, 0.26)
                tn.position = SCNVector3(
                    knotPos.x + (idx == 0 ? 0.05 : -0.06),
                    knotPos.y - (idx == 0 ? 0.16 : 0.14),
                    knotPos.z + (idx == 0 ? 0.03 : 0.01)
                )
                tn.eulerAngles = SCNVector3(0.18, idx == 0 ? 0.22 : -0.18, idx == 0 ? 0.28 : -0.22)
                root.addChildNode(tn)
            }

            if let pinNode = buildPinNode(out.pin, material: pinMat) {
                pinNode.position = SCNVector3(knotPos.x, knotPos.y + 0.01, knotPos.z + 0.075)
                pinNode.eulerAngles = SCNVector3(0.12, 0.34, 0)
                root.addChildNode(pinNode)
            }

        case .bow_tie:
            let bowRoot = SCNNode()
            bowRoot.position = SCNVector3(0, -0.02, frontZ + 0.05)
            bowRoot.eulerAngles = SCNVector3(0.18, 0, 0)

            for side in [-1.0, 1.0] {
                let sf = CGFloat(side)
                let wing = SCNSphere(radius: 0.13)
                wing.segmentCount = 24
                wing.materials = [fabricMat]
                let wn = SCNNode(geometry: wing)
                wn.scale = SCNVector3(1.38, 0.86, 0.45)
                wn.position = SCNVector3(sf * 0.155, 0, 0)
                wn.eulerAngles = SCNVector3(0, -sf * 0.16, sf * 0.14)
                bowRoot.addChildNode(wn)
            }

            let center = SCNBox(width: 0.10, height: 0.10, length: 0.085, chamferRadius: 0.036)
            center.materials = [fabricMat]
            bowRoot.addChildNode(SCNNode(geometry: center))

            if let pinNode = buildPinNode(out.pin, material: pinMat) {
                pinNode.position = SCNVector3(0, 0, 0.055)
                root.addChildNode(bowRoot)
                bowRoot.addChildNode(pinNode)
                parent.addChildNode(root)
                return
            }
            root.addChildNode(bowRoot)

        case .collar:
            let ringR = metrics.sideX * 0.83
            let band = SCNTorus(ringRadius: ringR, pipeRadius: 0.055)
            band.ringSegmentCount = 52
            band.materials = [fabricMat]
            let bn = SCNNode(geometry: band)
            bn.scale = SCNVector3(1.0, 0.72, (metrics.frontZ / max(0.1, metrics.sideX)) * 0.94)
            bn.eulerAngles = SCNVector3(0.16, 0, 0)
            root.addChildNode(bn)

            // Two crisp front collar lapels
            for side in [-1.0, 1.0] {
                let sf = CGFloat(side)
                let lapel = SCNBox(width: 0.22, height: 0.14, length: 0.035, chamferRadius: 0.016)
                lapel.materials = [fabricMat]
                let ln = SCNNode(geometry: lapel)
                ln.position = SCNVector3(sf * 0.16, -0.05, frontZ + 0.025)
                ln.eulerAngles = SCNVector3(0.24, sf * 0.22, sf * 0.34)
                root.addChildNode(ln)
            }

            if let pinNode = buildPinNode(out.pin, material: pinMat) {
                pinNode.position = SCNVector3(0, -0.05, frontZ + 0.065)
                pinNode.eulerAngles = SCNVector3(0.18, 0, 0)
                root.addChildNode(pinNode)
            }

        case .brooch:
            let bRoot = SCNNode()
            bRoot.position = SCNVector3(0, 0.0, frontZ + 0.045)
            bRoot.eulerAngles = SCNVector3(0.18, 0, 0)

            let bezel = SCNTorus(ringRadius: 0.105, pipeRadius: 0.022)
            bezel.ringSegmentCount = 32
            bezel.materials = [pinMat]
            let bzNode = SCNNode(geometry: bezel)
            bzNode.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
            bRoot.addChildNode(bzNode)

            let jewel = SCNSphere(radius: 0.095)
            jewel.segmentCount = 24
            jewel.materials = [fabricMat]
            let jn = SCNNode(geometry: jewel)
            jn.scale = SCNVector3(1.0, 1.15, 0.42)
            bRoot.addChildNode(jn)

            if let pinNode = buildPinNode(out.pin, material: pinMat) {
                pinNode.scale = SCNVector3(0.75, 0.75, 0.75)
                pinNode.position = SCNVector3(0, 0, 0.045)
                bRoot.addChildNode(pinNode)
            }
            root.addChildNode(bRoot)
        }

        parent.addChildNode(root)
    }

    private static func buildPinNode(_ pin: CustomPinStyle, material: SCNMaterial) -> SCNNode? {
        switch pin {
        case .none:
            return nil
        case .star:
            let geo = makeShapeGeometry(path: starPath(outerRadius: 0.072, innerRadius: 0.032), depth: 0.018, chamfer: 0.005, material: material)
            return SCNNode(geometry: geo)
        case .heart:
            let geo = makeShapeGeometry(path: heartPath(size: 0.065), depth: 0.018, chamfer: 0.005, material: material)
            return SCNNode(geometry: geo)
        case .moon:
            let geo = makeShapeGeometry(path: crescentPath(radius: 0.072), depth: 0.018, chamfer: 0.005, material: material)
            return SCNNode(geometry: geo)
        }
    }

    // MARK: - Custom Parts[]

    struct CustomPartAnimState {
        struct PartHandle {
            let node: SCNNode
            let anim: CustomPartAnim
            let baseScale: SCNVector3
            let dir: CGFloat
        }
        var orbitAnchor: SCNNode? = nil
        var parts: [PartHandle] = []
        var isEmpty: Bool { orbitAnchor == nil && parts.isEmpty }
    }

    static func updateAnimations(_ state: CustomPartAnimState, at time: Double) {
        if let orbit = state.orbitAnchor {
            let ang = CGFloat((time.truncatingRemainder(dividingBy: 6.5) / 6.5) * 2.0 * Double.pi)
            orbit.eulerAngles = SCNVector3(0, ang, 0)
        }
        for h in state.parts {
            switch h.anim {
            case .none:
                break
            case .float:
                h.node.position = SCNVector3(0, CGFloat(sin(time * (2.0 * Double.pi / 2.7)) * 0.055), 0)
            case .sway:
                h.node.eulerAngles = SCNVector3(0, 0, CGFloat(sin(time * (2.0 * Double.pi / 2.5)) * 0.16) * h.dir)
            case .spin:
                let ang = CGFloat((time.truncatingRemainder(dividingBy: 3.6) / 3.6) * 2.0 * Double.pi)
                h.node.eulerAngles = SCNVector3(0, ang, 0)
            case .pulse:
                let f = CGFloat(1.0 + 0.07 * (1.0 - cos(time * (2.0 * Double.pi / 2.1))))
                h.node.scale = SCNVector3(h.baseScale.x * f, h.baseScale.y * f, h.baseScale.z * f)
            }
        }
    }

    @discardableResult
    static func buildCustomParts(
        parts: [CustomPetPart]?,
        metrics: BotBodyMetrics,
        bodyRoot: SCNNode,
        leftArm: SCNNode,
        rightArm: SCNNode
    ) -> CustomPartAnimState {
        var animState = CustomPartAnimState()
        for arm in [leftArm, rightArm] {
            arm.childNodes.filter { $0.name == "custom-part-arm" }.forEach { $0.removeFromParentNode() }
        }
        guard let parts, !parts.isEmpty else { return animState }

        let headAnchor = SCNNode()
        headAnchor.position = SCNVector3(0, metrics.topY, 0)
        bodyRoot.addChildNode(headAnchor)

        let backAnchor = SCNNode()
        backAnchor.position = SCNVector3(0, 0.06, metrics.backAccentZ)
        bodyRoot.addChildNode(backAnchor)

        let orbitAnchor = SCNNode()
        bodyRoot.addChildNode(orbitAnchor)
        var hasOrbitPart = false

        for p in parts.prefix(24) {
            let col = NSColor(hexString: p.color) ?? .white
            let mat = SCNMaterial()
            let op = CGFloat(max(0.1, min(1.0, p.opacity)))
            if p.emissive || p.hdrGlow == true {
                mat.lightingModel = .constant
                mat.diffuse.contents = col
                mat.emission.contents = col
                mat.emission.intensity = (p.hdrGlow == true) ? 2.6 : 1.45
                mat.transparency = op
            } else {
                mat.lightingModel = .physicallyBased
                mat.diffuse.contents = col
                mat.metalness.contents = max(0, min(1, p.metalness))
                mat.roughness.contents = max(0.05, min(1, p.roughness))
                mat.transparency = op
            }

            let geo: SCNGeometry
            switch p.shape {
            case .sphere:
                let g = SCNSphere(radius: 0.5)
                g.segmentCount = 24
                geo = g
            case .capsule:
                let g = SCNCapsule(capRadius: 0.25, height: 1.0)
                g.radialSegmentCount = 20
                geo = g
            case .cylinder:
                let g = SCNCylinder(radius: 0.4, height: 1.0)
                g.radialSegmentCount = 20
                geo = g
            case .cone:
                let g = SCNCone(topRadius: 0.0, bottomRadius: 0.45, height: 1.0)
                g.radialSegmentCount = 20
                geo = g
            case .torus:
                let g = SCNTorus(ringRadius: 0.42, pipeRadius: 0.12)
                g.ringSegmentCount = 32
                geo = g
            case .box:
                let g = SCNBox(width: 0.85, height: 0.85, length: 0.85, chamferRadius: 0.12)
                geo = g
            case .star:
                geo = makeShapeGeometry(path: starPath(outerRadius: 0.5, innerRadius: 0.22), depth: 0.16, chamfer: 0.04, material: mat)
            case .heart:
                geo = makeShapeGeometry(path: heartPath(size: 0.46), depth: 0.16, chamfer: 0.04, material: mat)
            case .crescent:
                geo = makeShapeGeometry(path: crescentPath(radius: 0.5), depth: 0.16, chamfer: 0.04, material: mat)
            }
            geo.materials = [mat]

            let px = CGFloat(max(-2, min(2, p.pos.count > 0 ? p.pos[0] : 0)))
            let py = CGFloat(max(-2, min(2, p.pos.count > 1 ? p.pos[1] : 0)))
            let pz = CGFloat(max(-2, min(2, p.pos.count > 2 ? p.pos[2] : 0)))

            let rawRx = p.rot.count > 0 ? p.rot[0] : 0
            let rawRy = p.rot.count > 1 ? p.rot[1] : 0
            let rawRz = p.rot.count > 2 ? p.rot[2] : 0
            let rx = CGFloat(CustomPetPart.normalizeAngle(rawRx))
            let ry = CGFloat(CustomPetPart.normalizeAngle(rawRy))
            let rz = CGFloat(CustomPetPart.normalizeAngle(rawRz))

            let sx = CGFloat(max(0.02, min(2.0, p.scale.count > 0 ? p.scale[0] : 0.2)))
            let sy = CGFloat(max(0.02, min(2.0, p.scale.count > 1 ? p.scale[1] : 0.2)))
            let sz = CGFloat(max(0.02, min(2.0, p.scale.count > 2 ? p.scale[2] : 0.2)))

            let attachInstance: (Bool) -> Void = { isMirrored in
                let wrapper = SCNNode()
                wrapper.position = SCNVector3(isMirrored ? -px : px, py, pz)
                wrapper.eulerAngles = SCNVector3(rx, isMirrored ? -ry : ry, isMirrored ? -rz : rz)

                let meshNode = SCNNode(geometry: geo)
                let baseScale = SCNVector3(sx, sy, sz)
                meshNode.scale = baseScale
                wrapper.addChildNode(meshNode)

                if p.anim != .none {
                    animState.parts.append(.init(
                        node: meshNode,
                        anim: p.anim,
                        baseScale: baseScale,
                        dir: isMirrored ? -1.0 : 1.0
                    ))
                }

                let targetAnchor: SCNNode
                switch p.attach {
                case .head:
                    targetAnchor = headAnchor
                case .body:
                    targetAnchor = bodyRoot
                case .leftArm:
                    targetAnchor = isMirrored ? rightArm : leftArm
                case .rightArm:
                    targetAnchor = isMirrored ? leftArm : rightArm
                case .back:
                    targetAnchor = backAnchor
                case .orbit:
                    targetAnchor = orbitAnchor
                    hasOrbitPart = true
                }
                if p.attach == .leftArm || p.attach == .rightArm {
                    wrapper.name = "custom-part-arm"
                }
                targetAnchor.addChildNode(wrapper)
            }

            attachInstance(false)
            if p.mirror {
                attachInstance(true)
            }
        }
        if hasOrbitPart {
            animState.orbitAnchor = orbitAnchor
        }
        return animState
    }
}
