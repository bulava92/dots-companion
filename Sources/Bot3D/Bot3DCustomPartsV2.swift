import AppKit
import Metal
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

    // MARK: - Puffy 3D Balloon Meshes (Heart / Star / Crescent)

    private static func buildSmoothMesh(
        positions: [SIMD3<Float>],
        indices: [UInt32],
        material: SCNMaterial
    ) -> SCNGeometry {
        var normals = [SIMD3<Float>](repeating: .zero, count: positions.count)
        var i = 0
        while i + 2 < indices.count {
            let a = Int(indices[i])
            let b = Int(indices[i + 1])
            let c = Int(indices[i + 2])
            let n = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
            normals[a] += n
            normals[b] += n
            normals[c] += n
            i += 3
        }
        for idx in 0..<normals.count {
            let len = simd_length(normals[idx])
            normals[idx] = len > 1e-6 ? (normals[idx] / len) : SIMD3<Float>(0, 0, 1)
        }

        let posData = positions.withUnsafeBufferPointer { Data(buffer: $0) }
        let normData = normals.withUnsafeBufferPointer { Data(buffer: $0) }
        let idxData = indices.withUnsafeBufferPointer { Data(buffer: $0) }

        let posSrc = SCNGeometrySource(
            data: posData,
            semantic: .vertex,
            vectorCount: positions.count,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let normSrc = SCNGeometrySource(
            data: normData,
            semantic: .normal,
            vectorCount: normals.count,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let elem = SCNGeometryElement(
            data: idxData,
            primitiveType: .triangles,
            primitiveCount: indices.count / 3,
            bytesPerIndex: MemoryLayout<UInt32>.size
        )
        let geo = SCNGeometry(sources: [posSrc, normSrc], elements: [elem])
        geo.materials = [material]
        return geo
    }

    private static func makeInflatedBalloonMesh(
        contour rawContour: [SIMD2<Float>],
        center: SIMD2<Float>,
        halfThickness: Float,
        puffExponent: Float,
        rings: Int = 11,
        material: SCNMaterial
    ) -> SCNGeometry {
        // Ensure counter-clockwise winding in XY so front (+Z) and back (-Z) faces always point outward.
        var area: Float = 0
        for i in 0..<rawContour.count {
            let p = rawContour[i]
            let q = rawContour[(i + 1) % rawContour.count]
            area += p.x * q.y - q.x * p.y
        }
        let contour = area < 0 ? Array(rawContour.reversed()) : rawContour
        let n = contour.count

        var positions: [SIMD3<Float>] = []
        positions.reserveCapacity(2 + (2 * rings - 1) * n)

        let frontPole: UInt32 = 0
        positions.append(SIMD3<Float>(center.x, center.y, halfThickness))

        // Front rings k = 1...rings (k == rings is the shared equator at z = 0)
        for k in 1...rings {
            let phi = (Float(k) / Float(rings)) * (.pi * 0.5)
            let r = sin(phi)
            let z = (k == rings) ? Float(0) : halfThickness * pow(max(0, cos(phi)), puffExponent)
            for p in contour {
                let x = center.x + (p.x - center.x) * r
                let y = center.y + (p.y - center.y) * r
                positions.append(SIMD3<Float>(x, y, z))
            }
        }
        let eqRingStart = 1 + (rings - 1) * n

        // Back rings k = rings-1 down to 1
        let backRingsStart = positions.count
        for k in stride(from: rings - 1, through: 1, by: -1) {
            let phi = (Float(k) / Float(rings)) * (.pi * 0.5)
            let r = sin(phi)
            let z = -halfThickness * pow(max(0, cos(phi)), puffExponent)
            for p in contour {
                let x = center.x + (p.x - center.x) * r
                let y = center.y + (p.y - center.y) * r
                positions.append(SIMD3<Float>(x, y, z))
            }
        }
        let backPole = UInt32(positions.count)
        positions.append(SIMD3<Float>(center.x, center.y, -halfThickness))

        var indices: [UInt32] = []
        indices.reserveCapacity((2 * rings) * n * 6)

        // Front pole fan
        for i in 0..<n {
            let j = (i + 1) % n
            indices.append(frontPole)
            indices.append(UInt32(1 + i))
            indices.append(UInt32(1 + j))
        }
        // Front strips (ring k to k+1, outward toward +Z)
        for k in 0..<(rings - 1) {
            let r0 = 1 + k * n
            let r1 = 1 + (k + 1) * n
            for i in 0..<n {
                let j = (i + 1) % n
                let a = UInt32(r0 + i), b = UInt32(r1 + i)
                let c = UInt32(r1 + j), d = UInt32(r0 + j)
                indices.append(contentsOf: [a, b, c, a, c, d])
            }
        }
        // Back strips (equator -> back rings -> back pole, outward toward -Z)
        for step in 0..<(rings - 1) {
            let r0 = (step == 0) ? eqRingStart : (backRingsStart + (step - 1) * n)
            let r1 = backRingsStart + step * n
            for i in 0..<n {
                let j = (i + 1) % n
                let a = UInt32(r0 + i), b = UInt32(r1 + i)
                let c = UInt32(r1 + j), d = UInt32(r0 + j)
                indices.append(contentsOf: [a, b, c, a, c, d])
            }
        }
        // Back pole fan
        let lastBackRing = backRingsStart + (rings - 2) * n
        for i in 0..<n {
            let j = (i + 1) % n
            indices.append(backPole)
            indices.append(UInt32(lastBackRing + j))
            indices.append(UInt32(lastBackRing + i))
        }

        return buildSmoothMesh(positions: positions, indices: indices, material: material)
    }

    static func makePuffyHeartGeometry(size: CGFloat, material: SCNMaterial) -> SCNGeometry {
        let steps = 64
        let s = Float(size / 16.0)
        var contour: [SIMD2<Float>] = []
        contour.reserveCapacity(steps)
        for i in 0..<steps {
            let t = Float(i) * (2.0 * .pi / Float(steps))
            let sinT = sin(t)
            let x = 16.0 * sinT * sinT * sinT * s
            let y = (13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t) + 2.4) * s
            contour.append(SIMD2<Float>(x, y))
        }
        return makeInflatedBalloonMesh(
            contour: contour,
            center: SIMD2<Float>(0, Float(size) * 0.08),
            halfThickness: Float(size) * 0.44,
            puffExponent: 0.80,
            rings: 12,
            material: material
        )
    }

    static func makePuffyStarGeometry(outerRadius: CGFloat, innerRadius: CGFloat, material: SCNMaterial) -> SCNGeometry {
        let points = 5
        let totalCorners = points * 2
        var raw: [SIMD2<Float>] = []
        let subPerEdge = 7
        for i in 0..<totalCorners {
            let r0 = Float((i % 2 == 0) ? outerRadius : innerRadius)
            let r1 = Float(((i + 1) % 2 == 0) ? outerRadius : innerRadius)
            let a0 = Float.pi * 0.5 + Float(i) * (Float.pi / Float(points))
            let a1 = Float.pi * 0.5 + Float(i + 1) * (Float.pi / Float(points))
            let p0 = SIMD2<Float>(cos(a0) * r0, sin(a0) * r0)
            let p1 = SIMD2<Float>(cos(a1) * r1, sin(a1) * r1)
            for s in 0..<subPerEdge {
                let u = Float(s) / Float(subPerEdge)
                raw.append(p0 + (p1 - p0) * u)
            }
        }
        // Softly round tips and valleys so the inflated star looks plump and plush rather than sharp.
        var contour = raw
        for _ in 0..<3 {
            var next = contour
            let n = contour.count
            for i in 0..<n {
                next[i] = contour[(i + n - 1) % n] * 0.22 + contour[i] * 0.56 + contour[(i + 1) % n] * 0.22
            }
            contour = next
        }
        return makeInflatedBalloonMesh(
            contour: contour,
            center: .zero,
            halfThickness: Float(outerRadius) * 0.46,
            puffExponent: 0.78,
            rings: 11,
            material: material
        )
    }

    static func makePuffyCrescentGeometry(radius: CGFloat, material: SCNMaterial) -> SCNGeometry {
        let r = Float(radius)
        let slices = 44
        let segs = 22
        let maxAng: Float = 0.76 * .pi
        let innerCenterX = r * 0.36
        let topOut = SIMD2<Float>(-cos(maxAng) * r, sin(maxAng) * r)
        let botOut = SIMD2<Float>(-cos(-maxAng) * r, sin(-maxAng) * r)
        let innerR = hypot(topOut.x - innerCenterX, topOut.y)
        let gammaTop = atan2(topOut.y, topOut.x - innerCenterX)
        let gammaBot = 2.0 * .pi - gammaTop
        let shiftX = r * 0.22

        var positions: [SIMD3<Float>] = []
        positions.reserveCapacity(2 + (slices - 1) * segs)

        let botTipIdx: UInt32 = 0
        positions.append(SIMD3<Float>(botOut.x + shiftX, botOut.y, 0))

        for i in 1..<slices {
            let u = Float(i) / Float(slices)
            let ang = -maxAng + 2.0 * maxAng * u
            let pOut = SIMD2<Float>(-cos(ang) * r, sin(ang) * r)
            let gamma = gammaBot + (gammaTop - gammaBot) * u
            let pIn = SIMD2<Float>(innerCenterX + cos(gamma) * innerR, sin(gamma) * innerR)
            let center = (pOut + pIn) * 0.5
            let halfW = (pOut - pIn) * 0.5
            let zAmp = simd_length(halfW) * 0.94
            for k in 0..<segs {
                let beta = Float(k) * (2.0 * .pi / Float(segs))
                let cb = cos(beta), sb = sin(beta)
                let xy = center + halfW * cb
                positions.append(SIMD3<Float>(xy.x + shiftX, xy.y, sb * zAmp))
            }
        }
        let topTipIdx = UInt32(positions.count)
        positions.append(SIMD3<Float>(topOut.x + shiftX, topOut.y, 0))

        var indices: [UInt32] = []
        indices.reserveCapacity(slices * segs * 6)

        // Bottom horn cap
        for k in 0..<segs {
            let kn = (k + 1) % segs
            indices.append(botTipIdx)
            indices.append(UInt32(1 + kn))
            indices.append(UInt32(1 + k))
        }
        // Body rings
        for i in 0..<(slices - 2) {
            let r0 = 1 + i * segs
            let r1 = 1 + (i + 1) * segs
            for k in 0..<segs {
                let kn = (k + 1) % segs
                let a = UInt32(r0 + k), b = UInt32(r0 + kn)
                let c = UInt32(r1 + kn), d = UInt32(r1 + k)
                indices.append(contentsOf: [a, b, c, a, c, d])
            }
        }
        // Top horn cap
        let lastRing = 1 + (slices - 2) * segs
        for k in 0..<segs {
            let kn = (k + 1) % segs
            indices.append(topTipIdx)
            indices.append(UInt32(lastRing + k))
            indices.append(UInt32(lastRing + kn))
        }

        return buildSmoothMesh(positions: positions, indices: indices, material: material)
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
            ? max(0.15, 0.31 - effCoat * 0.18)
            : (spec.body.opacity < 0.9 ? 0.14 : 0.24)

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
            let yLocal = (metrics.outfitY - 0.02) / max(0.2, metrics.shellScale.y)
            let capDy = max(0, abs(yLocal) - 0.14)
            let sliceFactor = sqrt(max(0.25, 1.0 - (capDy / 0.82) * (capDy / 0.82)))
            let bodyX = metrics.sideX * sliceFactor
            let bodyZ = metrics.frontZ * sliceFactor
            let ringR = bodyX + 0.012
            let band = SCNTorus(ringRadius: ringR, pipeRadius: 0.052)
            band.ringSegmentCount = 52
            band.materials = [fabricMat]
            let bn = SCNNode(geometry: band)
            bn.scale = SCNVector3(1.0, 0.72, (bodyZ + 0.012) / max(0.1, ringR))
            bn.eulerAngles = SCNVector3(0.16, 0, 0)
            root.addChildNode(bn)

            // Two crisp front collar lapels seated cleanly outside the shell
            for side in [-1.0, 1.0] {
                let sf = CGFloat(side)
                let lapel = SCNBox(width: 0.22, height: 0.14, length: 0.035, chamferRadius: 0.016)
                lapel.materials = [fabricMat]
                let ln = SCNNode(geometry: lapel)
                ln.position = SCNVector3(sf * 0.16, -0.045, bodyZ * 0.975 + 0.032)
                ln.eulerAngles = SCNVector3(0.22, sf * 0.24, sf * 0.34)
                root.addChildNode(ln)
            }

            if let pinNode = buildPinNode(out.pin, material: pinMat) {
                pinNode.position = SCNVector3(0, -0.045, bodyZ + 0.058)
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
            mat.lightingModel = .physicallyBased
            mat.diffuse.contents = col
            mat.metalness.contents = max(0, min(1, p.metalness))
            mat.roughness.contents = max(0.05, min(1, p.roughness))
            mat.clearCoat.contents = (p.emissive || p.hdrGlow == true) ? 0.92 : (p.roughness < 0.35 ? 0.65 : 0.28)
            mat.clearCoatRoughness.contents = 0.08
            mat.transparency = op
            if p.hdrGlow == true {
                mat.emission.contents = col
                mat.emission.intensity = 1.65
            } else if p.emissive {
                mat.emission.contents = col
                mat.emission.intensity = 0.45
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
                geo = makePuffyStarGeometry(outerRadius: 0.50, innerRadius: 0.24, material: mat)
            case .heart:
                geo = makePuffyHeartGeometry(size: 0.48, material: mat)
            case .crescent:
                geo = makePuffyCrescentGeometry(radius: 0.50, material: mat)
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

extension Bot3DScene {
    private static let visorMetalDevice: MTLDevice? = MTLCreateSystemDefaultDevice()

    private static func uploadVisorTexture(_ cgImage: CGImage) -> Any {
        guard let device = visorMetalDevice,
              let cfData = cgImage.dataProvider?.data,
              let src = CFDataGetBytePtr(cfData) else {
            return cgImage
        }
        let w = cgImage.width
        let h = cgImage.height
        let srcBpr = cgImage.bytesPerRow
        let dstBpr = w * 4
        var straight = [UInt8](repeating: 0, count: dstBpr * h)
        // SceneKit samples MTLTexture as straight alpha; unpremultiply CGContext premultipliedLast bytes once on cache miss.
        for y in 0..<h {
            let sRow = y * srcBpr
            let dRow = y * dstBpr
            for x in 0..<w {
                let si = sRow + x * 4
                let di = dRow + x * 4
                let a = Int(src[si + 3])
                if a == 255 {
                    straight[di] = src[si]
                    straight[di + 1] = src[si + 1]
                    straight[di + 2] = src[si + 2]
                    straight[di + 3] = 255
                } else if a > 0 {
                    let half = a >> 1
                    straight[di] = UInt8(min(255, (Int(src[si]) * 255 + half) / a))
                    straight[di + 1] = UInt8(min(255, (Int(src[si + 1]) * 255 + half) / a))
                    straight[di + 2] = UInt8(min(255, (Int(src[si + 2]) * 255 + half) / a))
                    straight[di + 3] = UInt8(a)
                }
            }
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb,
            width: w,
            height: h,
            mipmapped: false
        )
        desc.usage = .shaderRead
        desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let tex = device.makeTexture(descriptor: desc) else { return cgImage }
        straight.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            tex.replace(
                region: MTLRegionMake2D(0, 0, w, h),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: dstBpr
            )
        }
        return tex
    }

    private func cachedVisorTexture(
        qMood: VisorMood,
        eyeColor: BotEyeColor,
        label: String?,
        customVisor: CustomPetVisor?,
        sig: String,
        includeBlush: Bool
    ) -> Any {
        let cacheKeyStr = visorCacheKey(qMood, eyeColor, label).map { "\($0)|\(sig)|\(includeBlush ? 1 : 0)" }
        if let key = cacheKeyStr, let cached = visorCache[key] {
            return cached
        }
        let cg = Bot3DTextures.visor(
            mood: qMood,
            eyeColor: eyeColor,
            label: label,
            customVisor: customVisor,
            includeBlush: includeBlush
        )
        let tex = Self.uploadVisorTexture(cg)
        if let key = cacheKeyStr {
            visorCache[key] = tex
            visorCacheOrder.append(key)
            if visorCacheOrder.count > maxVisorCacheEntries {
                visorCache.removeValue(forKey: visorCacheOrder.removeFirst())
            }
        }
        return tex
    }

    func applyVisorTextureAndHDR(
        pose: Bot3DPose,
        customSpec: CustomPetSpec?,
        edrEnabled: Bool,
        globalHDR: Bool
    ) {
        let qMood = quantizeMood(pose.mood)
        let eyeHDR = !pose.nightDim && (customSpec?.visor.hdrGlow == true)
        let splitBlush = eyeHDR && (customSpec?.visor.blush == true)
        let baseVisorSig = customSpec.map {
            "\($0.visor.eyeColor)|\($0.visor.eyeGlow)|\($0.visor.eyeStyle.rawValue)|\($0.visor.blush)"
        } ?? ""
        let customVisorSig = "\(baseVisorSig)|\(splitBlush ? 1 : 0)"
        if lastVisorKey == nil ||
            lastVisorKey!.0 != qMood ||
            lastVisorKey!.1 != pose.eyeColor ||
            lastVisorKey!.2 != pose.visorLabel ||
            lastVisorKey!.3 != customVisorSig {
            let diffuseTex = cachedVisorTexture(
                qMood: qMood,
                eyeColor: pose.eyeColor,
                label: pose.visorLabel,
                customVisor: customSpec?.visor,
                sig: baseVisorSig,
                includeBlush: true
            )
            let emissionTex: Any
            if splitBlush {
                emissionTex = cachedVisorTexture(
                    qMood: qMood,
                    eyeColor: pose.eyeColor,
                    label: pose.visorLabel,
                    customVisor: customSpec?.visor,
                    sig: baseVisorSig,
                    includeBlush: false
                )
            } else {
                emissionTex = diffuseTex
            }
            visorEyeMaterial.diffuse.contents = diffuseTex
            visorEyeMaterial.emission.contents = emissionTex
            lastVisorKey = (qMood, pose.eyeColor, pose.visorLabel, customVisorSig)
        }

        let targetIntensity: Double
        if pose.nightDim {
            targetIntensity = 0.12
        } else if eyeHDR {
            let eyeInt = customSpec?.visor.effectiveHDRIntensity ?? 1.2
            targetIntensity = edrEnabled
                ? (globalHDR ? (0.95 + (eyeInt - 0.5) * 1.20) : (0.65 + (eyeInt - 0.5) * 1.50))
                : 1.35
        } else {
            // When EDR is active only for custom HDR parts (global HDR off, eye HDR off), keep eyes strictly SDR
            targetIntensity = (edrEnabled && !globalHDR) ? 0.0 : 1.2
        }
        let hdrKey = (pose.nightDim, eyeHDR, (targetIntensity * 100).rounded())
        if lastVisorHDRKey == nil || lastVisorHDRKey! != hdrKey {
            lastVisorHDRKey = hdrKey
            visorEyeMaterial.multiply.contents = pose.nightDim
                ? NSColor(red: 0.92, green: 0.50, blue: 0.24, alpha: 1.0)
                : NSColor.white
            visorEyeMaterial.emission.intensity = CGFloat(targetIntensity)
            visorEyeMaterial.transparency = 1.0
        }
    }
}
