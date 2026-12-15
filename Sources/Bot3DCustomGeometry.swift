import AppKit
import SceneKit
import simd

struct BotBodyMetrics {
    let shellScale: SCNVector3
    let topY: CGFloat
    let sideX: CGFloat
    let frontZ: CGFloat
    let backAccentZ: CGFloat
    let visorY: CGFloat
    let visorZOffset: CGFloat
    let visorScale: CGFloat
    let topRingPos: SCNVector3
    let armX: CGFloat
    let armY: CGFloat
    let earAnchorX: CGFloat
    let earAnchorY: CGFloat
    let earAnchorZ: CGFloat
    let headphoneX: CGFloat
    let headphoneY: CGFloat
    let headphoneTopY: CGFloat
    let foreheadPos: SCNVector3
    let foreheadPitch: CGFloat
    let outfitY: CGFloat

    static func forShape(_ shape: CustomBodyShape) -> BotBodyMetrics {
        switch shape {
        case .classic:
            return BotBodyMetrics(
                shellScale: SCNVector3(1.04, 0.94, 0.86),
                topY: 0.922,
                sideX: 0.853,
                frontZ: 0.705,
                backAccentZ: -0.70,
                visorY: 0.16,
                visorZOffset: 0.0,
                visorScale: 1.0,
                topRingPos: SCNVector3(0, 0.82, 0.32),
                armX: 0.84,
                armY: -0.04,
                earAnchorX: 0.42,
                earAnchorY: 0.68,
                earAnchorZ: -0.02,
                headphoneX: 0.82,
                headphoneY: 0.22,
                headphoneTopY: 0.968,
                foreheadPos: SCNVector3(0, 0.61, 0.565),
                foreheadPitch: -0.58,
                outfitY: -0.34
            )
        case .round:
            return BotBodyMetrics(
                shellScale: SCNVector3(1.08, 0.86, 0.88),
                topY: 0.846,
                sideX: 0.886,
                frontZ: 0.722,
                backAccentZ: -0.715,
                visorY: 0.12,
                visorZOffset: 0.032,
                visorScale: 1.02,
                topRingPos: SCNVector3(0, 0.755, 0.31),
                armX: 0.875,
                armY: -0.06,
                earAnchorX: 0.45,
                earAnchorY: 0.62,
                earAnchorZ: -0.02,
                headphoneX: 0.85,
                headphoneY: 0.18,
                headphoneTopY: 0.892,
                foreheadPos: SCNVector3(0, 0.56, 0.575),
                foreheadPitch: -0.60,
                outfitY: -0.34
            )
        case .tall:
            return BotBodyMetrics(
                shellScale: SCNVector3(0.94, 1.08, 0.84),
                topY: 1.057,
                sideX: 0.771,
                frontZ: 0.689,
                backAccentZ: -0.685,
                visorY: 0.24,
                visorZOffset: 0.032,
                visorScale: 0.95,
                topRingPos: SCNVector3(0, 0.945, 0.31),
                armX: 0.765,
                armY: -0.06,
                earAnchorX: 0.39,
                earAnchorY: 0.75,
                earAnchorZ: -0.02,
                headphoneX: 0.745,
                headphoneY: 0.28,
                headphoneTopY: 1.102,
                foreheadPos: SCNVector3(0, 0.71, 0.57),
                foreheadPitch: -0.52,
                outfitY: -0.30
            )
        case .chibi:
            return BotBodyMetrics(
                shellScale: SCNVector3(1.12, 0.80, 0.86),
                topY: 0.788,
                sideX: 0.918,
                frontZ: 0.705,
                backAccentZ: -0.70,
                visorY: 0.10,
                visorZOffset: 0.026,
                visorScale: 1.06,
                topRingPos: SCNVector3(0, 0.705, 0.305),
                armX: 0.905,
                armY: -0.08,
                earAnchorX: 0.47,
                earAnchorY: 0.57,
                earAnchorZ: -0.02,
                headphoneX: 0.88,
                headphoneY: 0.16,
                headphoneTopY: 0.835,
                foreheadPos: SCNVector3(0, 0.535, 0.55),
                foreheadPitch: -0.62,
                outfitY: -0.34
            )
        case .pearl:
            return BotBodyMetrics(
                shellScale: SCNVector3(1.02, 0.96, 0.92),
                topY: 0.884,
                sideX: 0.918,
                frontZ: 0.828,
                backAccentZ: -0.825,
                visorY: 0.12,
                visorZOffset: 0.095,
                visorScale: 1.0,
                topRingPos: SCNVector3(0, 0.81, 0.34),
                armX: 0.91,
                armY: -0.06,
                earAnchorX: 0.45,
                earAnchorY: 0.66,
                earAnchorZ: -0.02,
                headphoneX: 0.89,
                headphoneY: 0.18,
                headphoneTopY: 0.93,
                foreheadPos: SCNVector3(0, 0.585, 0.635),
                foreheadPitch: -0.64,
                outfitY: -0.36
            )
        }
    }
}

struct Bot3DMaterialSet {
    let ceramic: SCNMaterial
    let titanium: SCNMaterial
    let accent: SCNMaterial
    let cushion: SCNMaterial
    let emissiveAccent: SCNMaterial
}

enum Bot3DCustomGeometry {
    // Helper to align a node's local +Y axis cleanly along any 3D direction vector
    private static func alignYAxis(_ node: SCNNode, dx: CGFloat, dy: CGFloat, dz: CGFloat) {
        let v = simd_float3(Float(dx), Float(dy), Float(dz))
        let len = simd_length(v)
        guard len > 0.0001 else { return }
        let dir = v / len
        let up = simd_float3(0, 1, 0)
        let dotVal = simd_dot(up, dir)
        if dotVal < -0.9995 {
            node.simdOrientation = simd_quatf(angle: .pi, axis: simd_float3(1, 0, 0))
        } else {
            node.simdOrientation = simd_quatf(from: up, to: dir)
        }
    }

    // Helper to build a smooth oriented capsule segment between two 3D points
    private static func addTubeSegment(
        from p0: SCNVector3,
        to p1: SCNVector3,
        radius: CGFloat,
        scaleZ: CGFloat = 1.0,
        material: SCNMaterial,
        parent: SCNNode
    ) {
        let dx = p1.x - p0.x
        let dy = p1.y - p0.y
        let dz = p1.z - p0.z
        let dist = sqrt(dx * dx + dy * dy + dz * dz)
        guard dist > 0.0005 else { return }
        let geo = SCNCapsule(capRadius: radius, height: dist + radius * 2.0)
        geo.radialSegmentCount = 20
        geo.capSegmentCount = 10
        geo.materials = [material]
        let node = SCNNode(geometry: geo)
        node.position = SCNVector3((p0.x + p1.x) * 0.5, (p0.y + p1.y) * 0.5, (p0.z + p1.z) * 0.5)
        alignYAxis(node, dx: dx, dy: dy, dz: dz)
        if scaleZ != 1.0 {
            node.scale = SCNVector3(1.0, 1.0, scaleZ)
        }
        parent.addChildNode(node)
    }

    static func buildEars(
        style: CustomEarStyle,
        scale: Double,
        innerColor: String? = nil,
        metrics: BotBodyMetrics,
        leftPivot: SCNNode,
        rightPivot: SCNNode,
        headbandNode: SCNNode,
        mats: Bot3DMaterialSet
    ) {
        leftPivot.childNodes.forEach { $0.removeFromParentNode() }
        rightPivot.childNodes.forEach { $0.removeFromParentNode() }
        headbandNode.childNodes.forEach { $0.removeFromParentNode() }

        let s = CGFloat(max(0.7, min(1.5, scale)))

        let earMat = mats.ceramic.copy() as! SCNMaterial
        let curRough = (mats.ceramic.roughness.contents as? NSNumber)?.doubleValue ?? 0.28
        let curCoat = (mats.ceramic.clearCoat.contents as? NSNumber)?.doubleValue ?? 0.35
        earMat.roughness.contents = max(0.34, curRough)
        earMat.clearCoat.contents = min(0.28, curCoat)
        earMat.clearCoatRoughness.contents = 0.38

        let innerEarMat: SCNMaterial
        if let hex = innerColor, let col = NSColor(hexString: hex) {
            let m = SCNMaterial()
            m.lightingModel = .physicallyBased
            m.diffuse.contents = col
            m.metalness.contents = 0.04
            m.roughness.contents = 0.46
            m.clearCoat.contents = 0.10
            m.clearCoatRoughness.contents = 0.42
            innerEarMat = m
        } else {
            innerEarMat = mats.accent
        }

        if style == .headphones {
            buildHeadphones(scale: s, metrics: metrics, parent: headbandNode, mats: mats)
            return
        }

        for side in [-1.0, 1.0] {
            let pivot = side < 0 ? leftPivot : rightPivot
            let sf = CGFloat(side)
            pivot.position = SCNVector3(sf * metrics.earAnchorX, metrics.earAnchorY, metrics.earAnchorZ)
            pivot.scale = SCNVector3(s, s, s)

            switch style {
            case .none, .headphones:
                break

            case .classic:
                let earGeo = SCNBox(width: 0.40, height: 0.34, length: 0.28, chamferRadius: 0.10)
                earGeo.chamferSegmentCount = 16
                earGeo.materials = [mats.ceramic]
                let earNode = SCNNode(geometry: earGeo)
                earNode.position = SCNVector3(sf * 0.04, 0.10, 0.0)
                earNode.eulerAngles = SCNVector3(-0.10, sf * 0.20, -sf * 0.34)
                pivot.addChildNode(earNode)

            case .cat:
                let root = SCNNode()
                root.position = SCNVector3(sf * 0.05, 0.02, 0.01)
                root.eulerAngles = SCNVector3(-0.07, sf * 0.20, -sf * 0.36)

                // Sculpted flattened cat ear shell with softly rounded tip
                let outer = SCNCone(topRadius: 0.044, bottomRadius: 0.215, height: 0.42)
                outer.radialSegmentCount = 32
                outer.materials = [earMat]
                let outerNode = SCNNode(geometry: outer)
                outerNode.scale = SCNVector3(1.06, 1.0, 0.46)
                outerNode.position = SCNVector3(0, 0.18, 0)
                root.addChildNode(outerNode)

                let tipCap = SCNSphere(radius: 0.045)
                tipCap.segmentCount = 20
                tipCap.materials = [earMat]
                let tipNode = SCNNode(geometry: tipCap)
                tipNode.scale = SCNVector3(1.06, 0.92, 0.46)
                tipNode.position = SCNVector3(0, 0.39, 0)
                root.addChildNode(tipNode)

                // Vibrant satin inner ear scoop nestled cleanly inside front face
                let inner = SCNCone(topRadius: 0.024, bottomRadius: 0.135, height: 0.27)
                inner.radialSegmentCount = 28
                inner.materials = [innerEarMat]
                let innerNode = SCNNode(geometry: inner)
                innerNode.scale = SCNVector3(0.95, 1.0, 0.28)
                innerNode.position = SCNVector3(0, 0.145, 0.048)
                root.addChildNode(innerNode)

                let innerTip = SCNSphere(radius: 0.024)
                innerTip.segmentCount = 16
                innerTip.materials = [innerEarMat]
                let innerTipNode = SCNNode(geometry: innerTip)
                innerTipNode.scale = SCNVector3(0.95, 0.9, 0.28)
                innerTipNode.position = SCNVector3(0, 0.28, 0.044)
                root.addChildNode(innerTipNode)

                pivot.addChildNode(root)

            case .bunny:
                // Seamless sculpted plump bunny ears (left perky, right subtly tilted for charm)
                let base = SCNNode()
                base.position = SCNVector3(sf * 0.02, 0.04, -0.02)
                let tiltZ: CGFloat = side > 0 ? -0.26 : 0.13
                let tiltX: CGFloat = side > 0 ? 0.12 : -0.06
                base.eulerAngles = SCNVector3(tiltX, sf * 0.14, tiltZ)

                let earGeo = SCNCapsule(capRadius: 0.124, height: 0.72)
                earGeo.radialSegmentCount = 36
                earGeo.capSegmentCount = 24
                earGeo.materials = [earMat]
                let earNode = SCNNode(geometry: earGeo)
                earNode.scale = SCNVector3(1.02, 1.0, 0.66)
                earNode.position = SCNVector3(0, 0.31, 0)
                base.addChildNode(earNode)

                // Continuous smooth pastel satin inner ear pad (zero seam!)
                let innerGeo = SCNCapsule(capRadius: 0.068, height: 0.54)
                innerGeo.radialSegmentCount = 28
                innerGeo.capSegmentCount = 16
                innerGeo.materials = [innerEarMat]
                let innerNode = SCNNode(geometry: innerGeo)
                innerNode.scale = SCNVector3(0.96, 1.0, 0.30)
                innerNode.position = SCNVector3(0, 0.29, 0.068)
                base.addChildNode(innerNode)

                pivot.addChildNode(base)

            case .fox:
                let root = SCNNode()
                root.position = SCNVector3(sf * 0.05, 0.01, -0.02)
                root.eulerAngles = SCNVector3(-0.08, sf * 0.18, -sf * 0.46)

                // Swept lower fox ear (main ceramic shell frames the inner ear cleanly)
                let lower = SCNCone(topRadius: 0.090, bottomRadius: 0.235, height: 0.36)
                lower.radialSegmentCount = 32
                lower.materials = [earMat]
                let lowerNode = SCNNode(geometry: lower)
                lowerNode.scale = SCNVector3(1.10, 1.0, 0.40)
                lowerNode.position = SCNVector3(0, 0.16, 0)
                root.addChildNode(lowerNode)

                // Sleek contrasting tip cap aligned seamlessly on the ear axis
                let tip = SCNCone(topRadius: 0.024, bottomRadius: 0.092, height: 0.21)
                tip.radialSegmentCount = 28
                tip.materials = [mats.titanium]
                let tipNode = SCNNode(geometry: tip)
                tipNode.scale = SCNVector3(1.10, 1.0, 0.40)
                tipNode.position = SCNVector3(0, 0.44, 0)
                root.addChildNode(tipNode)

                let tipBall = SCNSphere(radius: 0.024)
                tipBall.segmentCount = 16
                tipBall.materials = [mats.titanium]
                let tipBallNode = SCNNode(geometry: tipBall)
                tipBallNode.scale = SCNVector3(1.10, 1.0, 0.40)
                tipBallNode.position = SCNVector3(0, 0.545, 0)
                root.addChildNode(tipBallNode)

                // Refined recessed inner ear scoop (framed cleanly inside the outer ear border)
                let inner = SCNCone(topRadius: 0.020, bottomRadius: 0.125, height: 0.27)
                inner.radialSegmentCount = 24
                inner.materials = [innerEarMat]
                let innerNode = SCNNode(geometry: inner)
                innerNode.scale = SCNVector3(0.92, 1.0, 0.24)
                innerNode.position = SCNVector3(0, 0.145, 0.048)
                root.addChildNode(innerNode)

                pivot.addChildNode(root)

            case .bear:
                let root = SCNNode()
                root.position = SCNVector3(sf * 0.07, 0.11, -0.02)
                root.eulerAngles = SCNVector3(-0.08, sf * 0.18, -sf * 0.32)

                let outer = SCNSphere(radius: 0.215)
                outer.segmentCount = 32
                outer.materials = [earMat]
                let outerNode = SCNNode(geometry: outer)
                outerNode.scale = SCNVector3(1.06, 0.96, 0.48)
                root.addChildNode(outerNode)

                let inner = SCNSphere(radius: 0.132)
                inner.segmentCount = 24
                inner.materials = [innerEarMat]
                let innerNode = SCNNode(geometry: inner)
                innerNode.scale = SCNVector3(1.0, 0.92, 0.30)
                innerNode.position = SCNVector3(0, -0.01, 0.068)
                root.addChildNode(innerNode)

                pivot.addChildNode(root)

            case .antenna:
                let root = SCNNode()
                root.position = SCNVector3(sf * 0.02, 0.02, -0.01)
                root.eulerAngles = SCNVector3(0.05, 0, -sf * 0.24)

                // Flush metallic socket base
                let socket = SCNCylinder(radius: 0.072, height: 0.065)
                socket.radialSegmentCount = 24
                socket.materials = [mats.titanium]
                let socketNode = SCNNode(geometry: socket)
                socketNode.position = SCNVector3(0, 0.02, 0)
                root.addChildNode(socketNode)

                // Tapered metallic mast
                let mast = SCNCone(topRadius: 0.014, bottomRadius: 0.028, height: 0.40)
                mast.radialSegmentCount = 20
                mast.materials = [mats.titanium]
                let mastNode = SCNNode(geometry: mast)
                mastNode.position = SCNVector3(0, 0.22, 0)
                root.addChildNode(mastNode)

                // Two fine collar rings along the mast
                for ry in [0.15, 0.25] {
                    let collar = SCNTorus(ringRadius: 0.030, pipeRadius: 0.008)
                    collar.ringSegmentCount = 20
                    collar.materials = [mats.accent]
                    let cNode = SCNNode(geometry: collar)
                    cNode.position = SCNVector3(0, CGFloat(ry), 0)
                    root.addChildNode(cNode)
                }

                // Glowing energy orb attached cleanly to exact mast tip
                let orb = SCNSphere(radius: 0.070)
                orb.segmentCount = 24
                orb.materials = [mats.emissiveAccent]
                let orbNode = SCNNode(geometry: orb)
                orbNode.position = SCNVector3(0, 0.435, 0)
                root.addChildNode(orbNode)

                // Delicate tilted orbital ring around the orb
                let orbit = SCNTorus(ringRadius: 0.105, pipeRadius: 0.011)
                orbit.ringSegmentCount = 28
                orbit.materials = [mats.titanium]
                let orbitNode = SCNNode(geometry: orbit)
                orbitNode.position = SCNVector3(0, 0.435, 0)
                orbitNode.eulerAngles = SCNVector3(0.38, 0, sf * 0.35)
                root.addChildNode(orbitNode)

                pivot.addChildNode(root)

            case .horns:
                // Sculpted curved oni/imp horns built from smooth overlapping tapered segments
                let root = SCNNode()
                root.position = SCNVector3(sf * 0.04, 0.02, 0.04)
                root.eulerAngles = SCNVector3(0.10, sf * 0.14, 0)

                // Metallic base cuff
                let cuff = SCNTorus(ringRadius: 0.105, pipeRadius: 0.022)
                cuff.ringSegmentCount = 24
                cuff.materials = [mats.titanium]
                let cuffNode = SCNNode(geometry: cuff)
                cuffNode.position = SCNVector3(sf * 0.02, 0.04, 0)
                cuffNode.eulerAngles = SCNVector3(0.08, 0, -sf * 0.52)
                root.addChildNode(cuffNode)

                // Smooth curve points: sweeps outward, then curls gracefully upward & slightly inward
                let pts: [(SCNVector3, CGFloat)] = [
                    (SCNVector3(0.0, 0.01, 0.0), 0.102),
                    (SCNVector3(sf * 0.11, 0.10, 0.02), 0.082),
                    (SCNVector3(sf * 0.19, 0.21, 0.03), 0.058),
                    (SCNVector3(sf * 0.21, 0.34, 0.02), 0.034),
                    (SCNVector3(sf * 0.165, 0.44, 0.01), 0.012)
                ]
                for i in 0..<(pts.count - 1) {
                    let p0 = pts[i].0
                    let p1 = pts[i + 1].0
                    let r0 = pts[i].1
                    let r1 = pts[i + 1].1
                    let dx = p1.x - p0.x
                    let dy = p1.y - p0.y
                    let dz = p1.z - p0.z
                    let dist = sqrt(dx * dx + dy * dy + dz * dz)
                    let seg = SCNCone(topRadius: r1, bottomRadius: r0, height: dist)
                    seg.radialSegmentCount = 24
                    seg.materials = [mats.accent]
                    let sn = SCNNode(geometry: seg)
                    sn.position = SCNVector3((p0.x + p1.x) * 0.5, (p0.y + p1.y) * 0.5, (p0.z + p1.z) * 0.5)
                    alignYAxis(sn, dx: dx, dy: dy, dz: dz)
                    root.addChildNode(sn)

                    // Smooth sphere joint at each bend
                    let joint = SCNSphere(radius: r1)
                    joint.segmentCount = 18
                    joint.materials = [mats.accent]
                    let jn = SCNNode(geometry: joint)
                    jn.position = p1
                    root.addChildNode(jn)
                }

                pivot.addChildNode(root)
            }
        }
    }

    private static func buildHeadphones(
        scale: CGFloat,
        metrics: BotBodyMetrics,
        parent: SCNNode,
        mats: Bot3DMaterialSet
    ) {
        let cupScale = 0.88 + 0.16 * max(0.7, min(1.5, scale))
        let cupX = metrics.headphoneX
        let cupY = metrics.headphoneY
        let bandZ: CGFloat = -0.02
        let archRx = cupX + 0.072 * cupScale
        let archRy = (metrics.headphoneTopY - cupY) + 0.02 * (cupScale - 1.0)

        // 1. Sleek elliptical metallic headband arch hugging the crown cleanly
        let steps = 26
        var prevPt: SCNVector3? = nil
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let ang = -0.02 + t * (CGFloat.pi + 0.04)
            let x = cos(ang) * archRx
            let y = cupY + sin(ang) * archRy
            let pt = SCNVector3(x, y, bandZ)
            if let prev = prevPt {
                addTubeSegment(from: prev, to: pt, radius: 0.028, scaleZ: 2.15, material: mats.titanium, parent: parent)
            }
            prevPt = pt
        }

        // 2. Soft dark-matte top cushion pad nestled cleanly along the upper arch underside
        let padSteps = 12
        var prevPad: SCNVector3? = nil
        for i in 0...padSteps {
            let t = CGFloat(i) / CGFloat(padSteps)
            let ang = CGFloat.pi * (0.24 + 0.52 * t)
            let x = cos(ang) * (archRx - 0.030)
            let y = cupY + sin(ang) * (archRy - 0.028)
            let pt = SCNVector3(x, y, bandZ)
            if let prev = prevPad {
                addTubeSegment(from: prev, to: pt, radius: 0.031, scaleZ: 1.95, material: mats.cushion, parent: parent)
            }
            prevPad = pt
        }

        // 3. Sculpted Over-Ear Cups (Left & Right) with plush earpad, shell, metallic rim, and glowing LED ring
        for side in [-1.0, 1.0] {
            let sf = CGFloat(side)
            let cupRoot = SCNNode()
            cupRoot.position = SCNVector3(sf * cupX, cupY, bandZ)
            cupRoot.eulerAngles = SCNVector3(0, 0, sf * 0.10)
            cupRoot.scale = SCNVector3(cupScale, cupScale, cupScale)

            // Swivel yoke bracket connecting arch to cup
            let yoke = SCNCylinder(radius: 0.024, height: 0.14)
            yoke.radialSegmentCount = 16
            yoke.materials = [mats.titanium]
            let yokeNode = SCNNode(geometry: yoke)
            yokeNode.position = SCNVector3(sf * 0.072, 0.20, 0)
            yokeNode.eulerAngles = SCNVector3(0, 0, -sf * 0.06)
            cupRoot.addChildNode(yokeNode)

            let hingeCap = SCNSphere(radius: 0.034)
            hingeCap.segmentCount = 16
            hingeCap.materials = [mats.titanium]
            let hingeNode = SCNNode(geometry: hingeCap)
            hingeNode.position = SCNVector3(sf * 0.076, 0.26, 0)
            cupRoot.addChildNode(hingeNode)

            // Layer A: Plush dark-matte ear cushion (pressed snugly against chassis!)
            let cushion = SCNTorus(ringRadius: 0.160, pipeRadius: 0.060)
            cushion.ringSegmentCount = 36
            cushion.pipeSegmentCount = 18
            cushion.materials = [mats.cushion]
            let cushionNode = SCNNode(geometry: cushion)
            cushionNode.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2)
            cushionNode.scale = SCNVector3(1.14, 0.88, 1.0)
            cushionNode.position = SCNVector3(sf * 0.015, 0, 0)
            cupRoot.addChildNode(cushionNode)

            // Layer B: Sculpted outer earcup housing (plump oval studio cup)
            let housing = SCNSphere(radius: 0.212)
            housing.segmentCount = 36
            housing.materials = [mats.ceramic]
            let housingNode = SCNNode(geometry: housing)
            housingNode.scale = SCNVector3(0.48, 1.14, 0.98)
            housingNode.position = SCNVector3(sf * 0.080, 0, 0)
            cupRoot.addChildNode(housingNode)

            // Layer C: Brushed metallic outer bezel ring
            let rim = SCNTorus(ringRadius: 0.184, pipeRadius: 0.022)
            rim.ringSegmentCount = 36
            rim.pipeSegmentCount = 14
            rim.materials = [mats.titanium]
            let rimNode = SCNNode(geometry: rim)
            rimNode.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2)
            rimNode.scale = SCNVector3(1.12, 1.0, 0.96)
            rimNode.position = SCNVector3(sf * 0.136, 0, 0)
            cupRoot.addChildNode(rimNode)

            // Layer D: Matte dark acoustic face disc
            let disc = SCNCylinder(radius: 0.164, height: 0.022)
            disc.radialSegmentCount = 32
            disc.materials = [mats.cushion]
            let discNode = SCNNode(geometry: disc)
            discNode.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2)
            discNode.scale = SCNVector3(1.10, 1.0, 0.94)
            discNode.position = SCNVector3(sf * 0.145, 0, 0)
            cupRoot.addChildNode(discNode)

            // Layer E: Glowing neon LED accent ring on outer earcup face!
            let ledRing = SCNTorus(ringRadius: 0.116, pipeRadius: 0.015)
            ledRing.ringSegmentCount = 36
            ledRing.pipeSegmentCount = 14
            ledRing.materials = [mats.emissiveAccent]
            let ledNode = SCNNode(geometry: ledRing)
            ledNode.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2)
            ledNode.scale = SCNVector3(1.10, 1.0, 0.94)
            ledNode.position = SCNVector3(sf * 0.160, 0, 0)
            cupRoot.addChildNode(ledNode)

            // Layer F: Metallic center medallion
            let badge = SCNCylinder(radius: 0.048, height: 0.018)
            badge.radialSegmentCount = 20
            badge.materials = [mats.titanium]
            let badgeNode = SCNNode(geometry: badge)
            badgeNode.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2)
            badgeNode.position = SCNVector3(sf * 0.158, 0, 0)
            cupRoot.addChildNode(badgeNode)

            parent.addChildNode(cupRoot)
        }
    }

    static func buildAccessory(
        style: CustomAccessoryStyle,
        metrics: BotBodyMetrics,
        parent: SCNNode,
        mats: Bot3DMaterialSet
    ) {
        buildAccessories(styles: [style], metrics: metrics, parent: parent, mats: mats)
    }

    static func buildAccessories(
        styles: [CustomAccessoryStyle],
        metrics: BotBodyMetrics,
        parent: SCNNode,
        mats: Bot3DMaterialSet
    ) {
        parent.childNodes.forEach { $0.removeFromParentNode() }
        for style in styles where style != .none {
            appendAccessory(style: style, metrics: metrics, parent: parent, mats: mats)
        }
    }

    private static func appendAccessory(
        style: CustomAccessoryStyle,
        metrics: BotBodyMetrics,
        parent: SCNNode,
        mats: Bot3DMaterialSet
    ) {
        let topY = metrics.topY

        switch style {
        case .none:
            break

        case .halo:
            let haloRoot = SCNNode()
            haloRoot.position = SCNVector3(0, topY + 0.24, -0.02)
            haloRoot.eulerAngles = SCNVector3(-0.14, 0, 0)

            let coreMat = SCNMaterial()
            coreMat.lightingModel = .constant
            coreMat.diffuse.contents = NSColor(red: 1.0, green: 0.92, blue: 0.56, alpha: 1)
            coreMat.emission.contents = NSColor(red: 1.0, green: 0.84, blue: 0.36, alpha: 1)
            coreMat.emission.intensity = 1.65

            let coreRing = SCNTorus(ringRadius: 0.38, pipeRadius: 0.022)
            coreRing.ringSegmentCount = 56
            coreRing.pipeSegmentCount = 18
            coreRing.materials = [coreMat]
            haloRoot.addChildNode(SCNNode(geometry: coreRing))

            let auraMat = SCNMaterial()
            auraMat.lightingModel = .constant
            auraMat.diffuse.contents = NSColor(red: 1.0, green: 0.86, blue: 0.42, alpha: 0.24)
            auraMat.emission.contents = NSColor(red: 1.0, green: 0.82, blue: 0.35, alpha: 1)
            auraMat.emission.intensity = 0.85
            auraMat.transparency = 0.24
            auraMat.writesToDepthBuffer = false

            let auraRing = SCNTorus(ringRadius: 0.38, pipeRadius: 0.044)
            auraRing.ringSegmentCount = 48
            auraRing.materials = [auraMat]
            haloRoot.addChildNode(SCNNode(geometry: auraRing))

            parent.addChildNode(haloRoot)

        case .crown:
            let crownRoot = SCNNode()
            crownRoot.position = SCNVector3(0, topY - 0.01, 0.02)
            crownRoot.eulerAngles = SCNVector3(0.08, 0, 0)

            let goldMat = SCNMaterial()
            goldMat.lightingModel = .physicallyBased
            goldMat.diffuse.contents = NSColor(red: 1.0, green: 0.82, blue: 0.28, alpha: 1)
            goldMat.metalness.contents = 0.90
            goldMat.roughness.contents = 0.18

            let velvetMat = SCNMaterial()
            velvetMat.lightingModel = .physicallyBased
            velvetMat.diffuse.contents = NSColor(red: 0.46, green: 0.08, blue: 0.18, alpha: 1)
            velvetMat.metalness.contents = 0.04
            velvetMat.roughness.contents = 0.82

            // Solid flared gold band
            let band = SCNCone(topRadius: 0.245, bottomRadius: 0.205, height: 0.125)
            band.radialSegmentCount = 40
            band.materials = [goldMat]
            let bandNode = SCNNode(geometry: band)
            bandNode.position = SCNVector3(0, 0.062, 0)
            crownRoot.addChildNode(bandNode)

            // Bottom & top rolled rims
            let botRim = SCNTorus(ringRadius: 0.208, pipeRadius: 0.022)
            botRim.ringSegmentCount = 40
            botRim.materials = [goldMat]
            let botRimNode = SCNNode(geometry: botRim)
            botRimNode.position = SCNVector3(0, 0.01, 0)
            crownRoot.addChildNode(botRimNode)

            let topRim = SCNTorus(ringRadius: 0.242, pipeRadius: 0.016)
            topRim.ringSegmentCount = 40
            topRim.materials = [goldMat]
            let topRimNode = SCNNode(geometry: topRim)
            topRimNode.position = SCNVector3(0, 0.124, 0)
            crownRoot.addChildNode(topRimNode)

            // Inner royal velvet cap
            let cap = SCNSphere(radius: 0.20)
            cap.segmentCount = 24
            cap.materials = [velvetMat]
            let capNode = SCNNode(geometry: cap)
            capNode.scale = SCNVector3(1.0, 0.52, 1.0)
            capNode.position = SCNVector3(0, 0.11, 0)
            crownRoot.addChildNode(capNode)

            // 5 sculpted crown spikes with pearl tips
            for i in 0..<5 {
                let ang = CGFloat(i) * (2.0 * CGFloat.pi / 5.0)
                let sx = sin(ang) * 0.232
                let sz = cos(ang) * 0.232
                let isFront = (i == 0)
                let h: CGFloat = isFront ? 0.165 : 0.135

                let prong = SCNCone(topRadius: 0.012, bottomRadius: 0.056, height: h)
                prong.radialSegmentCount = 16
                prong.materials = [goldMat]
                let pn = SCNNode(geometry: prong)
                pn.position = SCNVector3(sx, 0.12 + h * 0.45, sz)
                pn.eulerAngles = SCNVector3(cos(ang) * 0.16, 0, -sin(ang) * 0.16)
                crownRoot.addChildNode(pn)

                let pearl = SCNSphere(radius: isFront ? 0.030 : 0.024)
                pearl.segmentCount = 16
                pearl.materials = [goldMat]
                let pearlNode = SCNNode(geometry: pearl)
                pearlNode.position = SCNVector3(sx * 1.07, 0.12 + h * 0.94, sz * 1.07)
                crownRoot.addChildNode(pearlNode)
            }

            // 3 glowing gems along the front of the crown band
            for deg in [-38.0, 0.0, 38.0] {
                let rad = CGFloat(deg * Double.pi / 180.0)
                let gem = SCNSphere(radius: deg == 0 ? 0.028 : 0.022)
                gem.segmentCount = 16
                gem.materials = [mats.emissiveAccent]
                let gn = SCNNode(geometry: gem)
                gn.position = SCNVector3(sin(rad) * 0.228, 0.065, cos(rad) * 0.228)
                gn.scale = SCNVector3(1.0, 1.15, 0.65)
                crownRoot.addChildNode(gn)
            }

            parent.addChildNode(crownRoot)

        case .bow:
            let bowRoot = SCNNode()
            bowRoot.position = SCNVector3(0, topY + 0.005, 0.21)
            bowRoot.eulerAngles = SCNVector3(-0.22, 0, 0)
            bowRoot.scale = SCNVector3(1.16, 1.16, 1.16)

            // Two plump sculpted satin ribbon loops (NOT cones!)
            for side in [-1.0, 1.0] {
                let sf = CGFloat(side)
                let loop = SCNSphere(radius: 0.145)
                loop.segmentCount = 28
                loop.materials = [mats.accent]
                let ln = SCNNode(geometry: loop)
                ln.scale = SCNVector3(1.34, 0.90, 0.56)
                ln.position = SCNVector3(sf * 0.175, 0.04, 0)
                ln.eulerAngles = SCNVector3(0.06, -sf * 0.22, sf * 0.22)
                bowRoot.addChildNode(ln)

                // Soft ribbon crease fold matching the silk material
                let fold = SCNCapsule(capRadius: 0.018, height: 0.11)
                fold.radialSegmentCount = 14
                fold.materials = [mats.accent]
                let fn = SCNNode(geometry: fold)
                fn.position = SCNVector3(sf * 0.095, 0.032, 0.066)
                fn.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2 + sf * 0.20)
                bowRoot.addChildNode(fn)

                // Short trailing ribbon tail
                let tail = SCNCapsule(capRadius: 0.048, height: 0.23)
                tail.radialSegmentCount = 18
                tail.materials = [mats.accent]
                let tn = SCNNode(geometry: tail)
                tn.scale = SCNVector3(1.05, 1.0, 0.34)
                tn.position = SCNVector3(sf * 0.105, -0.085, -0.02)
                tn.eulerAngles = SCNVector3(-0.18, 0, sf * 0.42)
                bowRoot.addChildNode(tn)
            }

            // Plump wrapped satin center knot
            let knot = SCNBox(width: 0.12, height: 0.12, length: 0.11, chamferRadius: 0.044)
            knot.chamferSegmentCount = 10
            knot.materials = [mats.accent]
            let kn = SCNNode(geometry: knot)
            kn.position = SCNVector3(0, 0.028, 0.022)
            bowRoot.addChildNode(kn)

            parent.addChildNode(bowRoot)

        case .glasses:
            let gRoot = SCNNode()
            let vz = metrics.frontZ + 0.145 + metrics.visorZOffset
            gRoot.position = SCNVector3(0, metrics.visorY + 0.008, vz)
            let gs = metrics.visorScale
            gRoot.scale = SCNVector3(gs, gs, gs)

            let lensMat = SCNMaterial()
            lensMat.lightingModel = .physicallyBased
            lensMat.diffuse.contents = NSColor(red: 0.72, green: 0.88, blue: 1.0, alpha: 0.18)
            lensMat.roughness.contents = 0.04
            lensMat.metalness.contents = 0.12
            lensMat.clearCoat.contents = 1.0
            lensMat.transparency = 0.18
            lensMat.writesToDepthBuffer = false

            for side in [-1.0, 1.0] {
                let sf = CGFloat(side)
                // Sleek round designer frames
                let frame = SCNTorus(ringRadius: 0.185, pipeRadius: 0.019)
                frame.ringSegmentCount = 40
                frame.pipeSegmentCount = 14
                frame.materials = [mats.titanium]
                let fn = SCNNode(geometry: frame)
                fn.position = SCNVector3(sf * 0.235, 0, 0)
                fn.eulerAngles = SCNVector3(CGFloat.pi / 2, sf * 0.14, 0)
                gRoot.addChildNode(fn)

                // Ultra-clean glossy tinted glass lens
                let lens = SCNCylinder(radius: 0.175, height: 0.008)
                lens.radialSegmentCount = 32
                lens.materials = [lensMat]
                let ln = SCNNode(geometry: lens)
                ln.position = SCNVector3(sf * 0.235, 0, 0)
                ln.eulerAngles = SCNVector3(CGFloat.pi / 2, sf * 0.14, 0)
                ln.renderingOrder = 25
                gRoot.addChildNode(ln)

                // Slim temple arm curving cleanly from outer frame back to chassis side
                addTubeSegment(
                    from: SCNVector3(sf * 0.415, 0.015, -0.02),
                    to: SCNVector3(sf * 0.67, 0.03, -0.34),
                    radius: 0.014,
                    material: mats.titanium,
                    parent: gRoot
                )
            }

            // Curved nose bridge connecting the two frames
            let bridge = SCNCapsule(capRadius: 0.015, height: 0.12)
            bridge.radialSegmentCount = 12
            bridge.materials = [mats.titanium]
            let bn = SCNNode(geometry: bridge)
            bn.position = SCNVector3(0, 0.025, 0.02)
            bn.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2)
            gRoot.addChildNode(bn)

            parent.addChildNode(gRoot)

        case .sprout:
            let sRoot = SCNNode()
            sRoot.position = SCNVector3(0, topY - 0.01, 0.02)

            let leafMat = SCNMaterial()
            leafMat.lightingModel = .physicallyBased
            leafMat.diffuse.contents = NSColor(red: 0.34, green: 0.86, blue: 0.46, alpha: 1)
            leafMat.roughness.contents = 0.32
            leafMat.metalness.contents = 0.06
            leafMat.clearCoat.contents = 0.45

            let stemMat = SCNMaterial()
            stemMat.lightingModel = .physicallyBased
            stemMat.diffuse.contents = NSColor(red: 0.24, green: 0.70, blue: 0.36, alpha: 1)
            stemMat.roughness.contents = 0.42

            // Gently curved little stem
            addTubeSegment(
                from: SCNVector3(0, 0.0, 0),
                to: SCNVector3(0.015, 0.13, 0.01),
                radius: 0.020,
                material: stemMat,
                parent: sRoot
            )
            addTubeSegment(
                from: SCNVector3(0.015, 0.13, 0.01),
                to: SCNVector3(0.0, 0.24, 0.0),
                radius: 0.017,
                material: stemMat,
                parent: sRoot
            )

            // Two sculpted organic glossy leaves
            for side in [-1.0, 1.0] {
                let sf = CGFloat(side)
                let leaf = SCNSphere(radius: 0.115)
                leaf.segmentCount = 24
                leaf.materials = [leafMat]
                let ln = SCNNode(geometry: leaf)
                ln.scale = SCNVector3(1.55, 0.62, 0.26)
                ln.position = SCNVector3(sf * 0.145, 0.275, 0.01)
                ln.eulerAngles = SCNVector3(0.12, sf * 0.18, sf * 0.38)
                sRoot.addChildNode(ln)
            }

            // Tiny glowing dewdrop bud between the leaves
            let bud = SCNSphere(radius: 0.030)
            bud.segmentCount = 16
            bud.materials = [mats.emissiveAccent]
            let budNode = SCNNode(geometry: bud)
            budNode.position = SCNVector3(0, 0.265, 0.015)
            sRoot.addChildNode(budNode)

            parent.addChildNode(sRoot)

        case .tiara:
            let tRoot = SCNNode()
            tRoot.position = SCNVector3(0, topY - 0.04, 0.16)
            tRoot.eulerAngles = SCNVector3(-0.18, 0, 0)

            let silverMat = SCNMaterial()
            silverMat.lightingModel = .physicallyBased
            silverMat.diffuse.contents = NSColor(red: 0.92, green: 0.94, blue: 0.99, alpha: 1)
            silverMat.metalness.contents = 0.88
            silverMat.roughness.contents = 0.14
            silverMat.clearCoat.contents = 0.7

            // Delicate crescent headband arc across the front crown
            let arcSteps = 16
            var prevArc: SCNVector3? = nil
            for i in 0...arcSteps {
                let t = CGFloat(i) / CGFloat(arcSteps)
                let ang = -0.95 + t * 1.90
                let x = sin(ang) * 0.34
                let z = (cos(ang) - 1.0) * 0.26
                let y = (1.0 - abs(ang) / 1.1) * 0.03
                let pt = SCNVector3(x, y, z)
                if let prev = prevArc {
                    addTubeSegment(from: prev, to: pt, radius: 0.016, material: silverMat, parent: tRoot)
                }
                prevArc = pt
            }

            // 5 delicate tiara spires (tall center peak + flanking peaks)
            let peaks: [(ang: CGFloat, h: CGFloat, r: CGFloat)] = [
                (-0.62, 0.085, 0.018),
                (-0.32, 0.13, 0.022),
                (0.0, 0.19, 0.028),
                (0.32, 0.13, 0.022),
                (0.62, 0.085, 0.018)
            ]
            for pk in peaks {
                let x = sin(pk.ang) * 0.34
                let z = (cos(pk.ang) - 1.0) * 0.26
                let spire = SCNCone(topRadius: 0.005, bottomRadius: pk.r, height: pk.h)
                spire.radialSegmentCount = 16
                spire.materials = [silverMat]
                let sn = SCNNode(geometry: spire)
                sn.position = SCNVector3(x, 0.02 + pk.h * 0.5, z)
                sn.eulerAngles = SCNVector3(0.14, 0, -pk.ang * 0.28)
                tRoot.addChildNode(sn)

                let tipPearl = SCNSphere(radius: pk.ang == 0 ? 0.022 : 0.014)
                tipPearl.segmentCount = 14
                tipPearl.materials = [pk.ang == 0 ? mats.emissiveAccent : silverMat]
                let pn = SCNNode(geometry: tipPearl)
                pn.position = SCNVector3(x * 1.02, 0.02 + pk.h + 0.006, z + 0.015)
                tRoot.addChildNode(pn)
            }

            // Center sparkling gem
            let centerGem = SCNSphere(radius: 0.032)
            centerGem.segmentCount = 18
            centerGem.materials = [mats.emissiveAccent]
            let gn = SCNNode(geometry: centerGem)
            gn.scale = SCNVector3(0.85, 1.25, 0.55)
            gn.position = SCNVector3(0, 0.085, 0.018)
            tRoot.addChildNode(gn)

            parent.addChildNode(tRoot)

        case .wings:
            let wRoot = SCNNode()
            wRoot.position = SCNVector3(0, 0.08, metrics.backAccentZ - 0.02)

            let wingMat = SCNMaterial()
            wingMat.lightingModel = .physicallyBased
            wingMat.diffuse.contents = NSColor(red: 0.96, green: 0.95, blue: 1.0, alpha: 0.88)
            wingMat.emission.contents = NSColor(red: 0.85, green: 0.80, blue: 1.0, alpha: 1)
            wingMat.emission.intensity = 0.22
            wingMat.metalness.contents = 0.08
            wingMat.roughness.contents = 0.26
            wingMat.clearCoat.contents = 0.65
            wingMat.transparency = 0.88

            for side in [-1.0, 1.0] {
                let sf = CGFloat(side)
                let wingSide = SCNNode()
                wingSide.position = SCNVector3(sf * 0.16, 0.04, 0)
                wingSide.eulerAngles = SCNVector3(0.08, -sf * 0.42, sf * 0.18)

                // 3 layered graceful feathers sweeping outward & upward
                let feathers: [(x: CGFloat, y: CGFloat, z: CGFloat, sx: CGFloat, sy: CGFloat, rz: CGFloat)] = [
                    (0.32, 0.20, 0.0, 1.75, 0.54, 0.44),
                    (0.36, 0.02, -0.015, 1.55, 0.48, 0.16),
                    (0.28, -0.15, -0.025, 1.25, 0.42, -0.16)
                ]
                for f in feathers {
                    let geo = SCNSphere(radius: 0.165)
                    geo.segmentCount = 24
                    geo.materials = [wingMat]
                    let fn = SCNNode(geometry: geo)
                    fn.scale = SCNVector3(f.sx, f.sy, 0.16)
                    fn.position = SCNVector3(sf * f.x, f.y, f.z)
                    fn.eulerAngles = SCNVector3(0, 0, sf * f.rz)
                    wingSide.addChildNode(fn)
                }

                // Subtle metallic wing hinge clasp
                let clasp = SCNSphere(radius: 0.045)
                clasp.segmentCount = 16
                clasp.materials = [mats.titanium]
                let cn = SCNNode(geometry: clasp)
                cn.position = SCNVector3(sf * 0.04, 0.02, 0.02)
                wingSide.addChildNode(cn)

                wRoot.addChildNode(wingSide)
            }

            parent.addChildNode(wRoot)
        }
    }
}
