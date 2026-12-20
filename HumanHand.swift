import Cocoa
import SceneKit
import simd

/// Anatomical hand in metres. +Z is the palm; -Y follows the fingers.
/// The root is the wrist crease. +1 is the character's left hand.
/// All geometry is continuous, tapered, smoothly skinned surface geometry.
final class HumanHand {
    let root = SCNNode()
    private(set) var joints: [String: SCNNode] = [:]
    var jointNames: [String] { joints.keys.sorted() }
    private let side: Float
    private let prefix: String
    private var bones: [SCNNode] = []
    private var fingers: [HHFinger] = []
    private let palm = SCNNode()
    private var lastPose: [Float] = []

    init(side: Float,surfaces:Bool=true) {
        self.side = side >= 0 ? 1 : -1
        self.prefix = side >= 0 ? "L." : "R."
        root.name = prefix + "hand"
        palm.name = prefix + "palm"
        root.addChildNode(palm)
        bones.append(palm)
        buildSkeleton()
        if surfaces {buildSurfaces()}
        pose(fist: 0, digits: [0,0,0,0,0], splay: 0)
    }

    /// -1 extends; 0 relaxes; +1 closes. Digit offsets add before clamping.
    /// Digits are thumb, index, middle, ring, little. Splay is clamped to -1...1.
    func pose(fist: Float, digits: [Float], splay: Float) {
        let values = (0..<5).map { hhClamp(fist + ($0 < digits.count ? digits[$0] : 0), -1, 1) }
        let spread = hhClamp(splay, -1, 1)
        let cache = values + [spread]
        if cache == lastPose { return }
        lastPose = cache
        for (i, f) in fingers.enumerated() {
            let c = values[i]
            let relax: Float = i == 0 ? 0.13 : [0,0.10,0.15,0.19,0.23][i]
            let curl = c >= 0 ? relax + c * (1-relax) : relax * (1+c)
            if i == 0 {
                // CMC is a saddle joint: abduction, flexion and axial opposition.
                let close = max(0,c)
                let angle = side * (0.86 + spread * 0.19 * (1-close) - close * 0.71)
                let opposition = side * (-0.10 - close * 1.10)
                f.nodes[0].simdOrientation = hhQuat(angle, SIMD3(0,0,1))
                    * hhQuat(-0.08 - close * 0.87, SIMD3(1,0,0))
                    * hhQuat(opposition, SIMD3(0,1,0))
                f.nodes[1].simdOrientation = hhQuat(-curl * 0.85, SIMD3(1,0,0))
                f.nodes[2].simdOrientation = hhQuat(-curl * 0.40, SIMD3(1,0,0))
            } else {
                let fan: [Float] = [0,0.19,0.035,-0.095,-0.24]
                let restingFan: [Float] = [0,0.035,0,-0.025,-0.065]
                let convergence: [Float] = [0,-0.055,-0.015,0.025,0.07]
                let closing = max(0,c)
                let angle = side * ((restingFan[i] + spread * fan[i]) * (1-closing)
                    + convergence[i] * closing)
                f.nodes[0].simdOrientation = hhQuat(angle, SIMD3(0,0,1))
                    * hhQuat(-curl * 1.30, SIMD3(1,0,0))
                f.nodes[1].simdOrientation = hhQuat(-curl * 1.66, SIMD3(1,0,0))
                f.nodes[2].simdOrientation = hhQuat(-curl * 1.12, SIMD3(1,0,0))
            }
        }
    }

    /// Optional direct joint control, radians. Positive flexion closes the palm.
    /// Calling pose() again restores coordinated motion. Names come from jointNames.
    @discardableResult
    func setJoint(_ name: String, flexion: Float, abduction: Float = 0,
                  opposition: Float = 0) -> Bool {
        guard let joint = joints[name] else { return false }
        lastPose = []
        let thumb = name.contains("thumb")
        let isBase = name.hasSuffix("mcp") || name.hasSuffix("cmc")
        let limit: Float = name.hasSuffix("pip") ? 1.83 : name.hasSuffix("dip") ? 1.40 : thumb ? 1.22 : 1.57
        let flex = hhClamp(flexion, -0.12, limit)
        let abd = isBase ? hhClamp(abduction, -0.30, 0.40) * side : 0
        let opp = name.hasSuffix("cmc") ? hhClamp(opposition, -1.35, 0.8) * side : 0
        let base = name.hasSuffix("cmc") ? side * 0.86 : 0
        joint.simdOrientation = hhQuat(base+abd, SIMD3(0,0,1))
            * hhQuat(-flex, SIMD3(1,0,0)) * hhQuat(opp, SIMD3(0,1,0))
        return true
    }

    private func buildSkeleton() {
        let specifications: [(String, SIMD3<Float>, [Float], Float, Float)] = [
            ("thumb", SIMD3(0.027,-0.030,0.0015), [0.027,0.022,0.019],0.0100,0.0082),
            ("index", SIMD3(0.029,-0.074,0), [0.037,0.025,0.021],0.0090,0.0074),
            ("middle",SIMD3(0.0095,-0.079,0),[0.041,0.028,0.022],0.0093,0.0077),
            ("ring",SIMD3(-0.011,-0.076,0),[0.038,0.026,0.021],0.0087,0.0071),
            ("little",SIMD3(-0.029,-0.067,0),[0.029,0.021,0.018],0.0073,0.0062)
        ]
        for (i,spec) in specifications.enumerated() {
            var nodes: [SCNNode] = []
            var indices: [Int] = []
            let terms = i == 0 ? ["cmc","mcp","ip"] : ["mcp","pip","dip"]
            for j in 0..<3 {
                let node = SCNNode()
                node.name = prefix + spec.0 + "." + terms[j]
                joints[node.name!] = node
                if j == 0 {
                    node.simdPosition = SIMD3(spec.1.x * side,spec.1.y,spec.1.z)
                    if i == 0 { node.simdOrientation = hhQuat(side * 0.86, SIMD3(0,0,1)) }
                    palm.addChildNode(node)
                } else {
                    node.simdPosition.y = -spec.2[j-1]
                    nodes[j-1].addChildNode(node)
                }
                indices.append(bones.count)
                nodes.append(node)
                bones.append(node)
            }
            fingers.append(HHFinger(name: spec.0, lengths:spec.2, width:spec.3,
                                    depth:spec.4,nodes:nodes,indices:indices,
                                    bind:nodes[0].simdWorldTransform))
        }
    }

    private func buildSurfaces() {
        var skin = HHMesh()
        var glove = HHMesh()
        // A flattened, softly convex palm with a tapered wrist and a rounded heel.
        let stations: [(Float,Float,Float,Float)] = [
            (0.006,0.0254,0.0120,0), (0.001,0.0273,0.0128,0),
            (-0.010,0.0280,0.0131,0.0003),(-0.025,0.0315,0.0137,0.0012),
            (-0.040,0.0367,0.0147,0.0014),(-0.054,0.0392,0.0139,0.0003),
            (-0.066,0.0390,0.0116,-0.0007),(-0.073,0.0348,0.0090,-0.0008),
            (-0.079,0.0235,0.0062,-0.0006),(-0.082,0.004,0.0012,0)
        ]
        hhPalm(mesh:&glove, stations:stations, side:side)
        hhThumbWeb(mesh:&glove,finger:fingers[0],side:side)
        for (i,f) in fingers.enumerated() {
            // Skin is a single tube over all three articulated phalanges, including tip.
            hhDigit(mesh:&skin, finger:f, start:i == 0 ? 0.015 : 0.010,
                    end:f.total, glove:false)
            // Rolled, stitched, fingerless glove openings end before each PIP.
            hhDigit(mesh:&glove, finger:f, start:-0.007,
                    end:i == 0 ? 0.027 : 0.0205,glove:true)
            addNail(finger:f)
            addCutEdge(finger:f, distance:i == 0 ? 0.027 : 0.0205)
        }
        attach(mesh:skin, material:Self.skinMaterial, name:"skin")
        attach(mesh:glove, material:Self.leatherMaterial, name:"glove")
        addPalmDetails()
    }

    private func attach(mesh: HHMesh, material: SCNMaterial, name: String) {
        let geometry = mesh.geometry(material:material)
        let node = SCNNode(geometry:geometry)
        node.name = prefix + name
        let skin = SCNSkinner(baseGeometry:geometry, bones:bones,
            boneInverseBindTransforms:bones.map { NSValue(scnMatrix4:SCNMatrix4Invert($0.worldTransform)) },
            boneWeights:mesh.weightSource, boneIndices:mesh.indexSource)
        skin.skeleton = palm
        node.skinner = skin
        root.addChildNode(node)
    }

    private func addNail(finger: HHFinger) {
        let length = finger.lengths[2]
        let w = finger.width * 0.64
        var mesh = HHMesh()
        let rows = 12, cols = 12
        for j in 0...rows {
            let t = Float(j)/Float(rows)
            let y = -length * (0.20 + t * 0.63)
            let round = pow(max(0, sin(Float.pi * (0.10 + t*0.8))),0.24)
            for k in 0...cols {
                let u = Float(k)/Float(cols)*2-1
                let r = hhFingerRadius(y: finger.lengths[0]+finger.lengths[1]-y, f:finger)
                let x = u*min(w,r.x*0.80)*round
                let z = -r.y * sqrt(max(0.01,1-pow(x/r.x,2))) - 0.00026
                let edge:Float = t > 0.86 ? (t-0.86)/0.14 : 0
                let surfaceNormal=simd_normalize(SIMD3(x/(r.x*r.x),-0.15/r.y,z/(r.y*r.y)))
                mesh.add(SIMD3(x,y,z), normal:surfaceNormal,
                         uv:SIMD2(Float(k)/Float(cols),t), weights:SIMD4(1,0,0,0),indices:SIMD4(0,0,0,0),
                         color:SIMD4(1,1+edge*0.14,1+edge*0.13,1))
                if j>0 && k>0 { mesh.quad((j-1)*(cols+1)+k-1,(j-1)*(cols+1)+k,j*(cols+1)+k,j*(cols+1)+k-1) }
            }
        }
        let node = SCNNode(geometry:mesh.geometry(material:Self.nailMaterial))
        node.name = prefix + finger.name + ".nail"
        finger.nodes[2].addChildNode(node)
    }

    private func addCutEdge(finger: HHFinger, distance: Float) {
        var mesh = HHMesh()
        let r = hhFingerRadius(y:distance,f:finger)
        let ringCount=24
        for row in 0...4 {
            let t=Float(row)/4
            let y = distance - 0.0015 + t*0.0022
            let bump=sin(t*Float.pi)*0.00045
            for k in 0...ringCount {
                let a=Float(k)/Float(ringCount)*2*Float.pi
                let p=SIMD3((r.x+0.00062+bump)*cos(a),-y,(r.y+0.00062+bump)*sin(a))
                let n=SIMD3(cos(a),0,sin(a))
                let g=finger.bind*SIMD4(p,1)
                let gn=finger.bind*SIMD4(n,0)
                let weight=hhWeight(y:y,f:finger)
                mesh.add(SIMD3(g.x,g.y,g.z),normal:SIMD3(gn.x,gn.y,gn.z),uv:SIMD2(Float(k)/24,t),weights:weight.0,indices:weight.1)
                if row>0 && k>0 {mesh.quad((row-1)*25+k-1,(row-1)*25+k,row*25+k,row*25+k-1)}
            }
        }
        attach(mesh:mesh,material:Self.edgeMaterial,name:finger.name+".glove.binding")
    }

    private func addPalmDetails() {
        // Leather cuff and raised seam strips follow the palm instead of floating bands.
        var cuff=HHMesh()
        hhPalm(mesh:&cuff,stations:[(0.005,0.0263,0.0128,0),(-0.001,0.0283,0.0138,0),
            (-0.010,0.0291,0.0141,0.0003),(-0.013,0.0297,0.0143,0.0005)],side:side)
        attach(mesh:cuff,material:Self.edgeMaterial,name:"glove.wriststrap")
        // Broad tailored dorsal reinforcement with recessed edge stitching.
        let dorsal = [SIMD3<Float>(-0.022,-0.018,-0.0099),SIMD3(-0.026,-0.037,-0.0108),
            SIMD3(-0.024,-0.059,-0.0106),SIMD3(-0.015,-0.066,-0.0108),
            SIMD3(0.020,-0.065,-0.0108),SIMD3(0.027,-0.047,-0.0108),
            SIMD3(0.019,-0.022,-0.0118)]
        addSeam(points:dorsal,close:true,palmar:false)
        // Curved thenar/palmar reinforcement: supple pad at the thumb base.
        addSeam(points:[SIMD3<Float>(0.018,-0.018,0.0125),SIMD3(0.027,-0.029,0.0121),
            SIMD3(0.025,-0.047,0.0128),SIMD3(0.011,-0.057,0.0137),
            SIMD3(-0.008,-0.054,0.0145),SIMD3(-0.022,-0.045,0.0129)],close:false,palmar:true)
        for x:Float in [-0.019,0,0.019] {
            addSeam(points:[SIMD3(x,-0.041,-0.0133),SIMD3(x*1.12,-0.055,-0.0128),
                SIMD3(x*1.18,-0.067,-0.0107)],close:false,palmar:false)
        }
        let clasp=SCNBox(width:0.012,height:0.0042,length:0.0015,chamferRadius:0.001)
        clasp.materials=[Self.metalMaterial]
        let buckle=SCNNode(geometry:clasp)
        buckle.name=prefix+"glove.cuff.clasp"
        buckle.position=SCNVector3(side * -0.010,-0.005,-0.0143)
        palm.addChildNode(buckle)
    }

    private func addSeam(points: [SIMD3<Float>],close:Bool,palmar:Bool) {
        let mirrored=points.map { p -> SIMD3<Float> in
            // Keep stitching on the actual superelliptic leather surface.
            let t=hhClamp((-p.y-0.010)/0.056,0,1)
            let width:Float=0.028+0.011*sin(t*Float.pi/2)
            let depth:Float=0.0131+0.0013*sin(t*Float.pi)
            let ca=pow(min(0.98,abs(p.x)/width),1/0.78)
            let z=depth*pow(sqrt(max(0.01,1-ca*ca)),0.83)
            return SIMD3(p.x*side,p.y,(palmar ? 1 : -1)*(z+0.00045))
        }
        var mesh=HHMesh()
        let path=close ? mirrored+[mirrored[0]] : mirrored
        for k in 0..<path.count-1 {
            let a=path[k], b=path[k+1]
            let d=b-a
            let length=simd_length(d)
            let direction=d/length
            let cross=simd_normalize(simd_cross(direction,SIMD3<Float>(0,0,1))) * 0.00035
            let steps=max(2,Int(length/0.0022))
            for j in 0..<steps {
                let t0=Float(j)/Float(steps), t1=min(1,t0+0.52/Float(steps))
                let p=a+d*t0,q=a+d*t1
                let base=mesh.positions.count
                for v in [p-cross,p+cross,q+cross,q-cross] {
                    mesh.add(v,normal:SIMD3(0,0,palmar ? 1 : -1),uv:.zero,weights:SIMD4(1,0,0,0),indices:.zero)
                }
                mesh.quad(base,base+1,base+2,base+3,reverse:!palmar)
            }
        }
        let node=SCNNode(geometry:mesh.geometry(material:Self.threadMaterial))
        node.name=prefix+"glove.stitching"
        palm.addChildNode(node)
    }

    private static let skinMaterial: SCNMaterial = {
        let m=SCNMaterial(); m.lightingModel = .blinn
        m.diffuse.contents=NSColor(calibratedRed:0.80,green:0.66,blue:0.61,alpha:1)
        m.locksAmbientWithDiffuse=false
        m.ambient.contents=NSColor(calibratedRed:0.68,green:0.52,blue:0.48,alpha:1)
        m.specular.contents=NSColor(calibratedWhite:0.12,alpha:1);m.shininess=0.18
        m.fresnelExponent=1.6; m.isDoubleSided=true
        return m
    }()
    private static let leatherMaterial: SCNMaterial = {
        let m=SCNMaterial(); m.lightingModel = .physicallyBased
        m.diffuse.contents=hhLeatherTexture(); m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat
        m.roughness.contents=0.61; m.metalness.contents=0.02
        m.isDoubleSided=true; return m
    }()
    private static let edgeMaterial: SCNMaterial = {
        let m=SCNMaterial(); m.lightingModel = .physicallyBased
        m.diffuse.contents=NSColor(calibratedWhite:0.052,alpha:1)
        m.roughness.contents=0.51; m.isDoubleSided=true;return m
    }()
    private static let nailMaterial: SCNMaterial = {
        let m=SCNMaterial();m.lightingModel = .blinn
        m.diffuse.contents=NSColor(calibratedRed:0.82,green:0.70,blue:0.66,alpha:1)
        m.locksAmbientWithDiffuse=false
        m.ambient.contents=NSColor(calibratedRed:0.70,green:0.56,blue:0.51,alpha:1)
        m.specular.contents=NSColor(calibratedWhite:0.28,alpha:1);m.shininess=0.34
        m.isDoubleSided=true;return m
    }()
    private static let threadMaterial: SCNMaterial = {
        let m=SCNMaterial();m.lightingModel = .physicallyBased
        m.diffuse.contents=NSColor(calibratedRed:0.20,green:0.17,blue:0.16,alpha:1)
        m.roughness.contents=0.90;m.isDoubleSided=true;return m
    }()
    private static let metalMaterial: SCNMaterial = {
        let m=SCNMaterial();m.lightingModel = .physicallyBased
        m.diffuse.contents=NSColor(calibratedWhite:0.29,alpha:1)
        m.metalness.contents=0.82;m.roughness.contents=0.32;return m
    }()
}

private struct HHFinger {
    let name:String
    let lengths:[Float]
    let width:Float
    let depth:Float
    let nodes:[SCNNode]
    let indices:[Int]
    let bind:simd_float4x4
    var total:Float {lengths.reduce(0,+)}
}

private struct HHMesh {
    var positions:[SCNVector3]=[]
    var normals:[SCNVector3]=[]
    var uvs:[CGPoint]=[]
    var colors:[Float]=[]
    var weights:[Float]=[]
    var indices:[UInt16]=[]
    var triangles:[UInt32]=[]
    mutating func add(_ p:SIMD3<Float>,normal:SIMD3<Float>,uv:SIMD2<Float>,
                      weights w:SIMD4<Float>,indices b:SIMD4<UInt16>,color:SIMD4<Float>=SIMD4(1,1,1,1)) {
        positions.append(SCNVector3(p.x,p.y,p.z));normals.append(SCNVector3(normal.x,normal.y,normal.z))
        uvs.append(CGPoint(x:CGFloat(uv.x),y:CGFloat(uv.y)))
        weights.append(contentsOf:[w.x,w.y,w.z,w.w]);indices.append(contentsOf:[b.x,b.y,b.z,b.w])
        colors.append(contentsOf:[color.x,color.y,color.z,color.w])
    }
    mutating func quad(_ a:Int,_ b:Int,_ c:Int,_ d:Int,reverse:Bool=false) {
        triangles.append(contentsOf:(reverse ? [a,c,b,a,d,c] : [a,b,c,a,c,d]).map(UInt32.init))
    }
    /// Derivatives of the actual longitudinal surface, including its taper.
    /// The duplicated circumferential seam receives one continuous normal.
    mutating func smoothGrid(base:Int,rows:Int,columns:Int) {
        func point(_ row:Int,_ column:Int)->SIMD3<Float> {
            let v=positions[base+row*(columns+1)+column]
            return SIMD3(Float(v.x),Float(v.y),Float(v.z))
        }
        for row in 0...rows {for column in 0...columns {
            let k=column==columns ? 0:column
            let across=point(row,(k+1)%columns)-point(row,(k+columns-1)%columns)
            let along=point(min(rows,row+1),k)-point(max(0,row-1),k)
            let n=simd_cross(across,along)
            if simd_length_squared(n)>1e-16 {
                let u=simd_normalize(n);normals[base+row*(columns+1)+column]=SCNVector3(u.x,u.y,u.z)
            }
        }}
    }
    var weightSource:SCNGeometrySource {
        let data=weights.withUnsafeBufferPointer {Data(buffer:$0)}
        return SCNGeometrySource(data:data,semantic:.boneWeights,vectorCount:positions.count,
            usesFloatComponents:true,componentsPerVector:4,bytesPerComponent:4,dataOffset:0,dataStride:16)
    }
    var indexSource:SCNGeometrySource {
        let data=indices.withUnsafeBufferPointer {Data(buffer:$0)}
        return SCNGeometrySource(data:data,semantic:.boneIndices,vectorCount:positions.count,
            usesFloatComponents:false,componentsPerVector:4,bytesPerComponent:2,dataOffset:0,dataStride:8)
    }
    func geometry(material:SCNMaterial)->SCNGeometry {
        let colorData=colors.withUnsafeBufferPointer {Data(buffer:$0)}
        let colorSource=SCNGeometrySource(data:colorData,semantic:.color,vectorCount:positions.count,
            usesFloatComponents:true,componentsPerVector:4,bytesPerComponent:4,dataOffset:0,dataStride:16)
        let g=SCNGeometry(sources:[SCNGeometrySource(vertices:positions),SCNGeometrySource(normals:normals),
            SCNGeometrySource(textureCoordinates:uvs),colorSource],elements:[SCNGeometryElement(indices:triangles,primitiveType:.triangles)])
        g.materials=[material];return g
    }
}

private func hhClamp(_ x:Float,_ lo:Float,_ hi:Float)->Float {min(hi,max(lo,x))}
private func hhQuat(_ a:Float,_ v:SIMD3<Float>)->simd_quatf {simd_quatf(angle:a,axis:v)}

private func hhFingerRadius(y:Float,f:HHFinger)->SIMD2<Float> {
    let t=hhClamp(y/f.total,0,1)
    let joint1=f.lengths[0]/f.total,joint2=(f.lengths[0]+f.lengths[1])/f.total
    let bulge:Float = 0.095 * exp(-pow((t-joint1)/0.070,2)) + 0.060 * exp(-pow((t-joint2)/0.060,2))
    var taper:Float = 1 - 0.24*t + bulge
    // Hemisphere-like soft tip, joined tangentially to the shaft.
    let capStart:Float=0.87
    if t>capStart {taper *= sqrt(max(0.0001,1-pow((t-capStart)/(1-capStart),2)))}
    let pad:Float=0.045 * exp(-pow((t-0.82)/0.10,2))
    return SIMD2(f.width*taper,f.depth*(taper+pad))
}

private func hhWeight(y:Float,f:HHFinger)->(SIMD4<Float>,SIMD4<UInt16>) {
    let a=f.lengths[0],b=a+f.lengths[1]
    let blend:Float=0.0042
    if y<a-blend {return (SIMD4(1,0,0,0),SIMD4(UInt16(f.indices[0]),0,0,0))}
    if y<a+blend {
        let t=hhClamp((y-a+blend)/(2*blend),0,1)
        return (SIMD4(1-t,t,0,0),SIMD4(UInt16(f.indices[0]),UInt16(f.indices[1]),0,0))
    }
    if y<b-blend {return (SIMD4(1,0,0,0),SIMD4(UInt16(f.indices[1]),0,0,0))}
    if y<b+blend {
        let t=hhClamp((y-b+blend)/(2*blend),0,1)
        return (SIMD4(1-t,t,0,0),SIMD4(UInt16(f.indices[1]),UInt16(f.indices[2]),0,0))
    }
    return (SIMD4(1,0,0,0),SIMD4(UInt16(f.indices[2]),0,0,0))
}

private func hhDigit(mesh:inout HHMesh,finger f:HHFinger,start:Float,end:Float,glove:Bool) {
    let around=28
    let capStart=f.total*0.87
    let shaftEnd=glove ? end : capStart
    let shaftSteps=max(10,Int((shaftEnd-start)/0.0014))
    let capSteps=glove ? 0 : 12
    let along=shaftSteps+capSteps
    let base=mesh.positions.count
    for j in 0...along {
        let y:Float = j<=shaftSteps ? start+(shaftEnd-start)*Float(j)/Float(shaftSteps)
            : capStart+(end-capStart)*sin(Float(j-shaftSteps)/Float(capSteps)*Float.pi/2)
        let r=hhFingerRadius(y:y,f:f)
        let pad:Float=glove ? 0.00065 : 0
        let dr=(hhFingerRadius(y:y+0.0001,f:f)-hhFingerRadius(y:y-0.0001,f:f))/0.0002
        for k in 0...around {
            let a=Float(k)/Float(around)*2*Float.pi
            let palmar=max(0,sin(a)),t=y/f.total
            let crease1=exp(-pow((y-f.lengths[0])/0.00065,2))
            let crease2=exp(-pow((y-f.lengths[0]-f.lengths[1])/0.00055,2))
            let pulp:Float=glove ? 0:0.00035*exp(-pow((t-0.82)/0.13,2))*palmar*palmar
            let fold:Float=glove ? 0:0.00018*pow(palmar,4)*(crease1+0.7*crease2)
            let x=(r.x+pad)*cos(a),z=(r.y+pad)*sin(a)+pulp-fold
            let p=f.bind*SIMD4<Float>(x,-y,z,1)
            var n=simd_normalize(SIMD3<Float>(cos(a)/(r.x+pad),dr.x*cos(a)*cos(a)/(r.x+pad)+dr.y*sin(a)*sin(a)/(r.y+pad),sin(a)/(r.y+pad)))
            let g=f.bind*SIMD4<Float>(n,0);n=SIMD3(g.x,g.y,g.z)
            let weight=hhWeight(y:y,f:f)
            let crease:Float = glove ? 0 : max(0,sin(a))*(crease1+crease2)*0.10
            let warm:Float=glove ? 0:0.025*palmar*exp(-pow((t-0.82)/0.20,2))
            mesh.add(SIMD3(p.x,p.y,p.z),normal:n,uv:SIMD2(Float(k)/Float(around),y*18),weights:weight.0,indices:weight.1,
                color:SIMD4(1-crease*0.7,1-crease-warm,1-crease-warm*0.8,1))
            if j>0 && k>0 {mesh.quad(base+(j-1)*(around+1)+k-1,base+(j-1)*(around+1)+k,base+j*(around+1)+k,base+j*(around+1)+k-1)}
        }
    }
    mesh.smoothGrid(base:base,rows:along,columns:around)
}

private func hhPalm(mesh:inout HHMesh,stations:[(Float,Float,Float,Float)],side:Float) {
    let around=48, subdivisions=5
    let base=mesh.positions.count
    let total=(stations.count-1)*subdivisions
    for j in 0...total {
        let index=min(stations.count-2,j/subdivisions)
        let t=Float(j-index*subdivisions)/Float(subdivisions)
        let p0=stations[max(0,index-1)],p1=stations[index],p2=stations[index+1],p3=stations[min(stations.count-1,index+2)]
        func cm(_ a:Float,_ b:Float,_ c:Float,_ d:Float)->Float {
            0.5*((2*b)+(-a+c)*t+(2*a-5*b+4*c-d)*t*t+(-a+3*b-3*c+d)*t*t*t)
        }
        let y=cm(p0.0,p1.0,p2.0,p3.0),w=max(0.001,cm(p0.1,p1.1,p2.1,p3.1))
        let depth=max(0.001,cm(p0.2,p1.2,p2.2,p3.2)),offset=cm(p0.3,p1.3,p2.3,p3.3)
        for k in 0...around {
            let a=Float(k)/Float(around)*2*Float.pi
            let ca=cos(a),sa=sin(a)
            // A superellipse makes the palm flatter across its width, with rounded edges.
            let x=w*copysign(pow(abs(ca),0.78),ca)
            let z=depth*copysign(pow(abs(sa),0.83),sa)+offset
            var n=simd_normalize(SIMD3<Float>(ca/w,0,sa/depth))
            if j==total {n=simd_normalize(n+SIMD3(0,-2,0))}
            mesh.add(SIMD3(x,y,z),normal:n,uv:SIMD2(Float(k)/Float(around)*2,-y*18),weights:SIMD4(1,0,0,0),indices:.zero)
            if j>0 && k>0 {mesh.quad(base+(j-1)*(around+1)+k-1,base+(j-1)*(around+1)+k,base+j*(around+1)+k,base+j*(around+1)+k-1)}
        }
    }
    mesh.smoothGrid(base:base,rows:total,columns:around)
}

/// Rounded first-web-space leather. Both end loops are buried inside the
/// original palm/thumb volumes; only the connecting web becomes visible.
private func hhThumbWeb(mesh:inout HHMesh,finger:HHFinger,side:Float) {
    let rows=16,around=28,base=mesh.positions.count
    let palmDistal=SIMD3<Float>(side*0.025,-0.064,0.001)
    let palmProximal=SIMD3<Float>(side*0.025,-0.037,0.001)
    let a=finger.bind*SIMD4<Float>(0,-0.025,0,1)
    let b=finger.bind*SIMD4<Float>(0,-0.008,0,1)
    let thumbDistal=SIMD3<Float>(a.x,a.y,a.z),thumbProximal=SIMD3<Float>(b.x,b.y,b.z)
    for row in 0...rows {
        let t=Float(row)/Float(rows)
        let distal=palmDistal+(thumbDistal-palmDistal)*t
        let proximal=palmProximal+(thumbProximal-palmProximal)*t
        let center=(distal+proximal)*0.5,across=(distal-proximal)*0.5
        let blend=t*t*(3-2*t)
        for k in 0...around {
            let a=Float(k)/Float(around)*2*Float.pi
            let ca:Float=cos(a),sa:Float=sin(a)
            let hollow:Float=0.003*sin(t*Float.pi)*pow(max(0,ca),2)
            let p:SIMD3<Float>=center+across*ca+SIMD3<Float>(0,hollow,-side*0.0072*sa)
            let n=SIMD3<Float>(0,0,sa>=0 ? -side:side)
            mesh.add(p,normal:n,uv:SIMD2(Float(k)/Float(around)*1.5,t*1.2),weights:SIMD4(1-blend,blend,0,0),indices:SIMD4(0,UInt16(finger.indices[0]),0,0))
            if row>0 && k>0 {mesh.quad(base+(row-1)*(around+1)+k-1,base+(row-1)*(around+1)+k,base+row*(around+1)+k,base+row*(around+1)+k-1)}
        }
    }
    mesh.smoothGrid(base:base,rows:rows,columns:around)
}

private func hhLeatherTexture()->NSImage {
    let n=128
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,
        hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:n*4,bitsPerPixel:32)!
    var seed:UInt32=71429
    let bytes=rep.bitmapData!
    for y in 0..<n {for x in 0..<n {
        seed=1664525 &* seed &+ 1013904223
        let noise=Int((seed>>24)&31)
        let crease = ((x*7+y*3)%29 == 0) ? -5 : 0
        let v=UInt8(max(4,15+noise/3+crease))
        let p=(y*n+x)*4;bytes[p]=v;bytes[p+1]=v;bytes[p+2]=v+1;bytes[p+3]=255
    }}
    let image=NSImage(size:NSSize(width:n,height:n));image.addRepresentation(rep);return image
}
