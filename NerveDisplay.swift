import Cocoa
import SceneKit
import simd

/// Approximate CNS / major peripheral pathways, registered to the Avatar rig.
/// Pink-gold travels outwards; cyan travels towards the CNS. These are 12 region
/// activity displays, not individual human axons or an anatomically complete atlas.
/// Call on the same thread as Avatar.draw, after constructing the avatar. No timer,
/// action, random source, driver, muscle actuation or independent neural simulation.
final class NerveDisplay {
    private typealias Vec = SIMD3<Float>
    private struct Anchor {
        let bone: Int
        let position: Vec
    }
    private struct Route {
        let channels: [Int]
        let material: SCNMaterial
        var descending: Float = -1
        var ascending: Float = -1
    }
    private let root = SCNNode()
    private var routes = [Route]()
    private let epoch = CACurrentMediaTime()
    private var shown = false

    init(_ avatar: Avatar) {
        root.name = "神经通路 · 近似示意"
        root.isHidden = true
        avatar.pose.addChildNode(root)

        func a(_ name: String, _ offset: Vec = .zero) -> Anchor {
            Anchor(bone: avatar.map[name], position: avatar.rest(name) + offset)
        }
        func path(_ name: String, _ channels: [Int], _ anchors: [Anchor],
                  radius: Float = 0.0017, origin: Float = 0) {
            guard anchors.count > 1 else { return }
            let mesh = Self.mesh(anchors, radius: radius, origin: origin)
            let material = Self.material()
            mesh.geometry.firstMaterial = material
            let node = SCNNode(geometry: mesh.geometry)
            node.name = name
            node.renderingOrder = 3200
            node.castsShadow = false
            // Virtual anchor binding: the base vertex is only a tube cross-section
            // offset. Each binding adds that anchor's local offset, then SceneKit
            // applies the real joint transform. Weighted ring centres therefore
            // lie exactly between posed anchors, even at a fully flexed elbow.
            // Blending a conventional rest-space limb mesh would bow off the limb.
            let inverses = anchors.map { anchor -> NSValue in
                let offset = anchor.position-avatar.map.bones[anchor.bone].origin
                var matrix = matrix_identity_float4x4
                matrix.columns.3 = SIMD4(offset.x,offset.y,offset.z,1)
                return NSValue(scnMatrix4:SCNMatrix4(matrix))
            }
            let skinner = SCNSkinner(baseGeometry: mesh.geometry, bones: anchors.map {avatar.joints[$0.bone]},
                                    boneInverseBindTransforms: inverses,
                                    boneWeights: mesh.weights, boneIndices: mesh.indices)
            skinner.skeleton = avatar.joints[0]
            node.skinner = skinner
            // Base cross-sections are near the origin; override their tiny static
            // bound so the renderer cannot incorrectly cull a raised hand/foot.
            node.boundingBox = (SCNVector3(-2,-1,-2),SCNVector3(2,3,2))
            root.addChildNode(node)
            routes.append(Route(channels: channels, material: material))
        }

        // Keep the spinal canal behind the vertebral centres. X-ray display is
        // intentional: depth reads/writes are disabled rather than shifting it
        // towards the camera, so rotating the body preserves registration.
        let canal = Vec(0, 0, -0.018)
        let neck = ["head", "C1", "C2", "C3", "C4", "C5", "C6", "C7"]
        let trunk = ["C7", "T1", "T2", "T3", "T4", "T5", "T6", "T7",
                     "T8", "T9", "T10", "T11", "T12", "L1"]
        let lumbar = ["L1", "L2", "L3", "L4", "L5", "pelvis"]
        // Central trunks show max(activity in their supplied regions). This is
        // explicit signal aggregation, not extra activity invented by the display.
        path("颈髓 / cervical cord", Array(1...11), neck.map { a($0, canal) }, radius: 0.0022)
        path("胸髓—圆锥 / cord to L1", [2,3,8,9,10,11], trunk.map { a($0, canal) }, radius: 0.0022, origin: 0.106)
        path("马尾示意 / cauda equina", [3,8,9,10,11], lumbar.map { a($0, canal) }, radius: 0.0018, origin: 0.391)

        for (p, side, upper, lower, thigh, calf) in [
            ("L.", Float(1), 4, 5, 8, 9), ("R.", Float(-1), 6, 7, 10, 11)
        ] {
            path(p + "眼面支 / cranial face", [0], [a("head", canal),
                 a("head", Vec(side*0.022,0.035,0.025)), a(p+"eye", Vec(0,0,-0.004))], radius: 0.0014)
            path(p + "颌面支 / cranial jaw", [0], [a("head", canal),
                 a("jaw", Vec(side*0.033,-0.020,0.020)), a(p+"lip",Vec(0,0,-0.008))], radius: 0.0014)
            path(p + "颈支 / cervical branch", [1], [a("C3",canal),
                 a("C5",Vec(side*0.035,0,0.005)), a(p+"clavicle",Vec(0,0,0.004))], radius: 0.0013, origin: 0.045)
            // Sparse paired intercostal / abdominal branches; no fabricated organs.
            for (level, width) in [("T4",Float(0.095)),("T8",Float(0.082)),("T12",Float(0.062))] {
                path(p + level + " 躯干支 / trunk", [2], [a(level,canal),
                     a(level,Vec(side*width*0.55,-0.008,0.005)),
                     a(level,Vec(side*width,-0.025,0.042))], radius: 0.00125, origin: 0.18)
            }
            path(p + "臂丛—上臂 / brachial", [upper,lower],
                 [a("C5",canal),a("C7",Vec(side*0.026,0,-0.010)),
                  a(p+"clavicle",Vec(side*0.020,-0.005,0)),
                  a(p+"shoulder",Vec(-side*0.009,-0.008,0.008)),
                  a(p+"elbow",Vec(-side*0.005,0,0.010))], origin: 0.075)
            path(p + "前臂—手 / forearm hand", [lower],
                 [a(p+"elbow",Vec(-side*0.005,0,0.010)),
                  a(p+"radius",Vec(0,0,0.010)), a(p+"wrist",Vec(0,0,0.009)),
                  a(p+"wrist",Vec(side*0.008,-0.065,0.004))], origin: 0.425)
            path(p + "手掌支 / palm", [lower],
                 [a(p+"wrist",Vec(0,0,0.009)),a(p+"wrist",Vec(side*0.028,-0.041,0.008))], radius: 0.0013, origin: 0.66)
            path(p + "腰骶支 / lumbosacral", [3,thigh,calf],
                 [a("L3",canal),a("L5",Vec(side*0.025,0,-0.015)),
                  a("pelvis",Vec(side*0.040,0,-0.015)),
                  a(p+"hip",Vec(0,-0.012,-0.010))], origin: 0.437)
            path(p + "大腿支 / thigh", [thigh,calf],
                 [a(p+"hip",Vec(0,-0.012,-0.010)),
                  a(p+"knee",Vec(side*0.007,0,-0.014))], radius: 0.0018, origin: 0.62)
            path(p + "小腿—足 / lower leg foot", [calf],
                 [a(p+"knee",Vec(side*0.007,0,-0.014)),
                  a(p+"ankle",Vec(-side*0.008,0,0)),
                  a(p+"subtalar",Vec(0,0,0.015)),
                  a(p+"toe3.1",Vec(0,0.007,0)),
                  a(p+"toe3.3",Vec(0,0.005,0))], origin: 1.02)
            path(p + "足内侧支 / medial foot", [calf],
                 [a(p+"subtalar",Vec(0,0,0.015)),
                  a(p+"hallux.1",Vec(0,0.007,0)),a(p+"hallux.2",Vec(0,0.005,0))], radius: 0.0013, origin: 1.52)
        }
    }

    func visible(_ show: Bool) {
        guard shown != show else { return }
        shown = show
        root.isHidden = !show
        // Do not briefly replay stale activity when this overlay is reopened.
        if show { update(descending: [], ascending: []) }
    }

    /// Channels: face, neck, trunk, pelvis, left upper arm, left forearm/hand,
    /// right upper arm, right forearm/hand, left thigh, left calf/foot, right
    /// thigh, right calf/foot. Values clamp to 0...1; missing/nonfinite = zero.
    func update(descending: [Float], ascending: [Float]) {
        guard shown else { return } // No clock reads, allocation, uniforms or jobs.
        func value(_ input: [Float], _ channel: Int) -> Float {
            guard channel < input.count, input[channel].isFinite else { return 0 }
            return min(1, max(0, input[channel]))
        }
        let phase = Float((CACurrentMediaTime()-epoch).truncatingRemainder(dividingBy: 8)) * 0.625
        for i in routes.indices {
            let down = routes[i].channels.reduce(Float(0)) { max($0, value(descending,$1)) }
            let up = routes[i].channels.reduce(Float(0)) { max($0, value(ascending,$1)) }
            let material = routes[i].material
            if routes[i].descending != down {
                material.setValue(NSNumber(value: down), forKey: "nerveDown")
                routes[i].descending = down
            }
            if routes[i].ascending != up {
                material.setValue(NSNumber(value: up), forKey: "nerveUp")
                routes[i].ascending = up
            }
            // Time controls transport only. Signal amplitude is entirely input.
            if down > 0 || up > 0 { material.setValue(NSNumber(value: phase), forKey: "nervePhase") }
        }
    }

    private static func material() -> SCNMaterial {
        let m = SCNMaterial()
        m.name = "下传粉金 · 回传青蓝 / directed region activity"
        m.lightingModel = .constant
        m.isDoubleSided = true
        m.readsFromDepthBuffer = false
        m.writesToDepthBuffer = false
        m.blendMode = .alpha
        m.setValue(NSNumber(value: 0), forKey: "nerveDown")
        m.setValue(NSNumber(value: 0), forKey: "nerveUp")
        m.setValue(NSNumber(value: 0), forKey: "nervePhase")
        m.shaderModifiers = [.fragment: """
        #pragma arguments
        float nerveDown;
        float nerveUp;
        float nervePhase;
        #pragma transparent
        #pragma body
        float lane = step(0.5, _surface.diffuseTexcoord.y);
        float activity = mix(nerveDown, nerveUp, lane);
        float direction = mix(1.0, -1.0, lane);
        float cycle = fract((_surface.diffuseTexcoord.x - direction * nervePhase) / 0.25);
        float packet = pow(max(0.0, 1.0 - abs(cycle - 0.5) * 3.8), 3.0);
        float3 tint = mix(float3(1.0, 0.48, 0.37), float3(0.12, 0.72, 1.0), lane);
        float luminance = 0.16 + 0.45 * activity + 0.78 * activity * packet;
        _output.color = float4(tint * luminance, 0.86 + 0.14 * activity);
        """]
        return m
    }

    /// One low-poly twin-tube skinned mesh per route. Ring endpoints have 100%
    /// joint weights; intermediate rings blend the adjacent anchors. Every spinal
    /// level is an anchor, so bending cannot leave a straight floating centreline.
    private static func mesh(_ anchors: [Anchor], radius: Float, origin: Float)
        -> (geometry: SCNGeometry, weights: SCNGeometrySource, indices: SCNGeometrySource) {
        var vertices = [SCNVector3](), normals = [SCNVector3](), uv = [CGPoint]()
        var weights = [SIMD4<Float>](), bones = [SIMD4<UInt16>](), triangles = [Int32]()
        let sides = 6
        for lane in 0...1 {
            var distance = origin
            var previousRing: Int?
            for segment in 0..<(anchors.count-1) {
                let start = anchors[segment], end = anchors[segment+1]
                let delta = end.position-start.position
                let length = simd_length(delta)
                guard length > 0.000001 else { continue }
                let tangent = delta/length
                let reference = abs(tangent.z) < 0.88 ? Vec(0,0,1) : Vec(1,0,0)
                let across = simd_normalize(simd_cross(tangent,reference))
                let perpendicular = simd_cross(tangent,across)
                let count = max(1,Int(ceil(length/0.018)))
                // Include both ends per segment to preserve each joint's weights.
                for j in 0...count {
                    let t = Float(j)/Float(count)
                    let centre = across * (lane == 0 ? -0.0032 : 0.0032)
                    let ring = vertices.count
                    for k in 0..<sides {
                        let angle = Float(k)/Float(sides)*2*Float.pi
                        let normal = across*cos(angle)+perpendicular*sin(angle)
                        vertices.append(SCNVector3(centre+normal*radius))
                        normals.append(SCNVector3(normal))
                        uv.append(CGPoint(x:CGFloat(distance+length*t),y:CGFloat(lane)))
                        weights.append(SIMD4(1-t,t,0,0))
                        bones.append(SIMD4(UInt16(segment),UInt16(segment+1),0,0))
                    }
                    if let previous = previousRing {
                        for k in 0..<sides {
                            let a=Int32(previous+k), b=Int32(previous+(k+1)%sides)
                            let c=Int32(ring+k), d=Int32(ring+(k+1)%sides)
                            triangles += [a,b,c,b,d,c]
                        }
                    }
                    previousRing = ring
                }
                distance += length
            }
        }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices:vertices),
            SCNGeometrySource(normals:normals),SCNGeometrySource(textureCoordinates:uv)],
            elements:[SCNGeometryElement(indices:triangles,primitiveType:.triangles)])
        let weightData = weights.withUnsafeBytes { Data($0) }
        let boneData = bones.withUnsafeBytes { Data($0) }
        let weightSource = SCNGeometrySource(data:weightData,semantic:.boneWeights,
            vectorCount:weights.count,usesFloatComponents:true,componentsPerVector:4,
            bytesPerComponent:4,dataOffset:0,dataStride:MemoryLayout<SIMD4<Float>>.stride)
        let boneSource = SCNGeometrySource(data:boneData,semantic:.boneIndices,
            vectorCount:bones.count,usesFloatComponents:false,componentsPerVector:4,
            bytesPerComponent:2,dataOffset:0,dataStride:MemoryLayout<SIMD4<UInt16>>.stride)
        return (geometry,weightSource,boneSource)
    }
}
