// Offline experiment. swift scripts/bake-dental-arches.swift <portrait.dotsportrait> [preview.obj]
// Coordinates are mouth widths, +y down, +z towards camera. Only visible crowns.
import Foundation
import simd

typealias V = SIMD3<Float>
struct Vertex {
    var p: V
    var n: V = .zero
    var enamel: Float
}
struct Crown {
    var vertices = [Vertex]()
    var triangles = [SIMD3<Int>]()
    let lower: Bool
    let name: String
    let tone: Float

    init(lower: Bool, side: Float, index: Int, offset: Float, width: Float) {
        self.lower = lower
        name = (lower ? "Mandibular" : "Maxillary") + (side > 0 ? "_L_" : "_R_") +
            ["central", "lateral", "canine", "premolar"][index]
        tone = [Float(1), 0.96, 0.88, 0.85][index] + side * (index == 0 ? 0.008 : -0.015)
        let radius: Float = lower ? 0.414 : 0.450
        let arc = side * (offset + width * 0.5) / radius
        let incisor = !lower && index < 2
        let central = index == 0
        let a = arc + (incisor ? (central ? 0.038 : -0.042) : 0.024 * sin(Float(index * 7) + side))
        let height: Float = (lower ? 0.175 : 0.21) * [1, 0.91, 1.04, 0.88][index]
        let dir: Float = lower ? 1 : -1
        // Keep the bite centred. The laterals recede into the arch, with
        // slightly different lengths and inclinations on the two sides.
        let step: Float = incisor ? (central ? -0.003 + 0.006 * side : 0.020 - 0.003 * side)
                                   : [0,0.012,0.004,0.015][index] + 0.002 * side
        let origin = V(radius * sin(arc), dir * step, radius * (cos(arc) - 1))
        let rings = 20, count = 48
        // Sculpt the cutting edge, labial convexity, cervical taper and cusp.
        for j in 0...rings {
            let t = Float(j) / Float(rings)
            let taper = 0.94 + 0.075 * sin(4.5 * t) - 0.09 * t * t
            let depth = (0.020 + 0.046 * (1 - exp(-5 * t))) * (index < 2 ? 1 : 1.3)
            let round = 1 - 0.20 * exp(-t * 32)
            for k in 0..<count {
                let theta = Float(k) * (2 * .pi / Float(count))
                let u = copysign(pow(abs(sin(theta)), 0.65), sin(theta))
                let v = copysign(pow(abs(cos(theta)), 0.62), cos(theta))
                let cusp: Float = index == 2 ? 0.039 * abs(u) : 0.006 * pow(abs(u), 4)
                var edge = cusp + 0.003 * u * side + 0.0012 * cos(u * 9.5)
                var profile = round
                if incisor {
                    // Positive q points away from the midline on either side.
                    // Preserve the central contact and round the outer corners.
                    let q = u * side
                    let distal = max(0, q), mesial = max(0, -q)
                    let tilt: Float = central ? 0.004 - 0.004 * side : 0.005 + 0.002 * side
                    edge = tilt * q + (central ? 0.022 - 0.004 * side : 0.022) * pow(distal, 2.5)
                    edge += (central ? 0.013 : 0.015) * pow(mesial, 3)
                    edge += 0.0013 * cos(8 * q + side + Float(index))
                    profile = 1 - (0.12 + 0.07 * q) * exp(-t * 24)
                }
                let x = width * (0.5 * u * taper * profile + 0.035 * t * side)
                let y = dir * (height * t + edge * (1-t))
                let ridge = 0.00075 * cos(u * 9 + t) * (1 - t)
                var z = depth * (v * profile - 1) + 0.009 * sin(4.0 * t) - 0.009 * u * u + ridge
                if incisor {
                    z += (central ? 0.0015 * side : -0.006) * (1 - t)
                    if central {
                        let q = u * side
                        z -= (0.007 + 0.002 * side) * q * q * q * (1 - t)
                    }
                }
                var p = origin + V(cos(a)*x + sin(a)*z, y, cos(a)*z - sin(a)*x)
                if incisor && central {
                    // Round each facing surface towards the same contact plane.
                    // Keep the two crowns separate even on the back of the arch.
                    let distance = p.x * side - 0.009 * max(0, -u * side) * exp(-4 * t)
                    let contact = 0.5 * (distance + sqrt(distance * distance + 0.000016))
                    p.x = 0.003 + 0.045 * p.y + side * contact
                }
                vertices.append(Vertex(p: p, enamel: exp(-8 * t)))
            }
        }
        func triangle(_ a: Int, _ b: Int, _ c: Int) {
            let ids = lower ? SIMD3(a,b,c) : SIMD3(a,c,b)
            triangles.append(ids)
            let n = simd_cross(vertices[ids.y].p - vertices[a].p, vertices[ids.z].p - vertices[a].p)
            vertices[ids.x].n += n
            vertices[ids.y].n += n
            vertices[ids.z].n += n
        }
        for k in 0..<count {
            let next = (k+1) % count
            for j in 0..<rings {
                let i = j * count
                triangle(i+k, i+next, i+k+count)
                triangle(i+next, i+next+count, i+k+count)
            }
        }
        for j in [0, rings] {
            let cap = vertices.count, start = j * count
            let center = vertices[start..<start+count].reduce(V.zero) { $0 + $1.p } / Float(count)
            vertices.append(Vertex(p: center, enamel: j == 0 ? 1 : 0))
            for k in 0..<count {
                let a = start+k, b = start+(k+1)%count
                if j == 0 { triangle(cap,b,a) } else { triangle(cap,a,b) }
            }
        }
        for i in vertices.indices { vertices[i].n = simd_normalize(vertices[i].n) }
    }
}

func makeCrowns() -> [Crown] {
    var teeth = [Crown]()
    for lower in [false,true] {
        for side in [Float(-1),1] {
            let widths: [Float] = lower ? [0.112,0.119,0.133,0.137] : [0.166,0.134,0.151,0.143]
            var offset: Float = 0
            for (index, width) in widths.enumerated() {
                teeth.append(Crown(lower: lower, side: side, index: index, offset: offset, width: width))
                offset += width * 0.986
            }
        }
    }
    return teeth
}

func obj(_ crowns: [Crown]) -> String {
    var text = "# Two articulated dental arches, millimetres, y up\n"
    var base = 1
    for crown in crowns {
        text += "o \(crown.name)\n"
        for v in crown.vertices {
            let pos = v.p + (crown.lower ? V(-0.010,0.055,-0.035) : .zero)
            text += "v \(pos.x*52) \(-pos.y*52) \(pos.z*52)\n"
        }
        for v in crown.vertices { text += "vn \(v.n.x) \(-v.n.y) \(v.n.z)\n" }
        for t in crown.triangles {
            let a = base+t.x, b = base+t.z, c = base+t.y
            text += "f \(a)//\(a) \(b)//\(b) \(c)//\(c)\n"
        }
        base += crown.vertices.count
    }
    return text
}

let w = 192, h = 80, aa = 2
func render(_ crowns: [Crown], yaw: Float, pitch: Float, jaw: Float) -> Data {
    let width = w * aa, height = h * aa
    var z = [Float](repeating: -.infinity, count: width * height)
    var pixels = [SIMD4<Float>](repeating: .zero, count: width * height)
    let lower = jaw >= 0
    let angle = pitch + (lower ? jaw : 0)
    let ca = cos(angle), sa = sin(angle), cy = cos(yaw), sy = sin(yaw)
    let light = simd_normalize(V(0.46,-0.38,1))
    // The broad frontal source reflects in the wet enamel. Its reflection
    // moves across each curved crown as the head and jaw turn.
    let half = simd_normalize(V(0.30,-0.07,1) + V(0,0,1))
    func rotate(_ p: V) -> V {
        let d = ca*p.z - sa*p.y
        return V(cy*p.x + sy*d, ca*p.y + sa*p.z, cy*d - sy*p.x)
    }
    for crown in crowns where crown.lower == lower {
        let points = crown.vertices.map { v -> V in
            let p = rotate(v.p)
            return V((p.x + 0.36) * Float(width)/0.72, (p.y + (lower ? 0.045 : 0.255)) * Float(height)/0.30, p.z)
        }
        let normals = crown.vertices.map { rotate($0.n) }
        for t in crown.triangles {
            let a = points[t.x], b = points[t.y], c = points[t.z]
            let ab = b-a, ac = c-a
            let det = ab.x*ac.y - ac.x*ab.y
            guard det > 1e-7 else { continue }
            let x0 = max(0, Int(floor(min(a.x,b.x,c.x)))), x1 = min(width, Int(ceil(max(a.x,b.x,c.x))))
            let y0 = max(0, Int(floor(min(a.y,b.y,c.y)))), y1 = min(height, Int(ceil(max(a.y,b.y,c.y))))
            guard x1 > x0, y1 > y0 else { continue }
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let dx = Float(x)+0.5-a.x, dy = Float(y)+0.5-a.y
                    let u = (dx*ac.y - dy*ac.x)/det, v = (dy*ab.x - dx*ab.y)/det
                    let s = 1-u-v
                    if min(s,u,v) < -0.0001 { continue }
                    let depth = a.z + ab.z*u + ac.z*v
                    let i = y*width+x
                    if z[i] > depth { continue }
                    let n = simd_normalize(normals[t.x]*s + normals[t.y]*u + normals[t.z]*v)
                    let diffuse = 0.48 + 0.52 * max(0, simd_dot(n,light))
                    let tip = s*crown.vertices[t.x].enamel + u*crown.vertices[t.y].enamel + v*crown.vertices[t.z].enamel
                    let visibility = min(1, max(0.50, 1 + depth*1.85))
                    let alignment = max(0, simd_dot(n,half))
                    let sheen = 0.10 * pow(alignment, 24) + 0.21 * pow(alignment, 115)
                    let spec = sheen * visibility * (1 - 0.38 * tip)
                    // Reserve room in all three channels for a neutral highlight.
                    let ivory = V(0.82,0.745,0.66) + V(-0.086,-0.038,0.008) * tip
                    let color = ivory * (diffuse * crown.tone * visibility) + V(0.82,0.96,1.02) * spec
                    pixels[i] = SIMD4(color, 1)
                    z[i] = depth
                }
            }
        }
    }
    // Integrate over roughly one portrait texel before minification.
    // Filtering premultiplied colour keeps the edges free of dark fringes.
    for step in [1, width] {
        let source = pixels
        let radius = 10
        for y in radius..<(height-radius) {
            for x in radius..<(width-radius) {
                let i = y * width + x
                var acc = SIMD4<Float>.zero
                for k in -radius...radius {
                    let weight = Float(radius+1-abs(k))
                    acc += source[i+k*step] * weight
                }
                pixels[i] = acc / Float((radius+1)*(radius+1))
            }
        }
    }
    var image = [UInt8]()
    image.reserveCapacity(w*h*4)
    for y in 0..<h {
        for x in 0..<w {
            var sum = SIMD4<Float>.zero
            for j in 0..<aa {
                for i in 0..<aa { sum += pixels[(y*aa+j)*width+x*aa+i] }
            }
            for c in 0...3 { image.append(UInt8(clamping: Int((sum[c]*255/Float(aa*aa)).rounded()))) }
        }
    }
    return Data(image)
}

guard CommandLine.arguments.count >= 2 else { fatalError("Expected a portrait pack path") }
let pack = URL(fileURLWithPath: CommandLine.arguments[1])
guard FileManager.default.fileExists(atPath: pack.path) else { fatalError("Missing portrait pack") }
let crowns = makeCrowns()
var atlas = Data()
for jaw in [Float(-1),0,0.068,0.136,0.204] {
    for pitch in [Float(-0.12),0,0.12] {
        for yaw in [Float(-0.16),0,0.16] {
            atlas.append(render(crowns, yaw: yaw, pitch: pitch, jaw: jaw))
        }
    }
}
try atlas.write(to: pack.appendingPathExtension("arches1"), options: .atomic)
if CommandLine.arguments.count > 2 {
    try obj(crowns).write(toFile: CommandLine.arguments[2], atomically: true, encoding: .utf8)
}
