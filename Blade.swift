import Cocoa
import SceneKit
import simd

// The sheathed weapon is authored in metres, +Y toward the pommel. The sword
// can be reparented as a unit while the scabbard remains attached to the body.
func installBlade(on blade: SCNNode) {
    let craft = XYBladeCraft()
    craft.build()
    let scabbard = craft.scabbard.flattenedClone()
    scabbard.name = "Scabbard"
    blade.addChildNode(scabbard)
    let sword = SCNNode()
    sword.name = "DrawnSword"
    let hilt = craft.hilt.flattenedClone()
    hilt.name = "Hilt"
    sword.addChildNode(hilt)
    let cuttingEdge = craft.cuttingEdge
    cuttingEdge.name = "Edge"
    cuttingEdge.simdPosition = BV(0, 0.274, 0)
    cuttingEdge.isHidden = true
    sword.addChildNode(cuttingEdge)
    blade.addChildNode(sword)
}

private typealias BV = SIMD3<Float>
private typealias BP = SIMD2<Float>

private func bladeColor(_ h: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((h >> 16) & 255)/255, green: CGFloat((h >> 8) & 255)/255,
            blue: CGFloat(h & 255)/255, alpha: 1)
}

private final class XYBladeCraft {
    let scabbard = SCNNode(), hilt = SCNNode(), cuttingEdge = SCNNode()
    private var root = SCNNode()
    let titanium: SCNMaterial, edge: SCNMaterial, steel: SCNMaterial
    let black: SCNMaterial, leather: SCNMaterial, pink: SCNMaterial, core: SCNMaterial, crystal: SCNMaterial

    init() {
        func surface(_ name: String, _ color: Int, _ metal: CGFloat, _ rough: CGFloat) -> SCNMaterial {
            let m = SCNMaterial(); m.name = name
            m.lightingModel = .physicallyBased; m.diffuse.contents = bladeColor(color)
            m.metalness.contents = metal; m.roughness.contents = rough
            m.isDoubleSided = false
            return m
        }
        titanium = surface("黑钛 · 细拉丝", 0x24232b, 0.72, 0.31)
        edge = surface("铣切钛钢", 0x666b78, 0.78, 0.26)
        steel = surface("抛光银钢", 0xbcc3d0, 0.86, 0.22)
        black = surface("内嵌碳陶", 0x090a10, 0.28, 0.5)
        leather = surface("交织防滑皮革", 0x232027, 0.08, 0.74)
        pink = surface("品红晶体", 0xd71b6a, 0.3, 0.18)
        pink.emission.contents = bladeColor(0xe92c87); pink.emission.intensity = 0.7
        crystal = surface("深粉晶石", 0x7f1548, 0.26, 0.16)
        crystal.emission.contents = bladeColor(0x9b164e); crystal.emission.intensity = 0.17
        core = surface("晶体导光芯", 0xffd7ef, 0.1, 0.18)
        core.emission.contents = bladeColor(0xff5ab8); core.emission.intensity = 1.6
        titanium.diffuse.contents = texture(base: 0x292830, leather: false)
        leather.diffuse.contents = texture(base: 0x242127, leather: true)
        for m in [titanium,leather] {
            m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat
            m.diffuse.mipFilter = .linear; m.diffuse.minificationFilter = .linear
            m.diffuse.maxAnisotropy = 8
        }
    }

    private func texture(base: Int, leather: Bool) -> NSImage {
        let n = 256
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: n*4, bitsPerPixel: 32)!
        var random: UInt32 = 41873
        let bytes = bitmap.bitmapData!
        for y in 0..<n { for x in 0..<n {
            random = random &* 1664525 &+ 1013904223
            let noise = Int((random >> 24) & 15) - 7
            let grain = leather ? (((x+y)%7 == 0 || (x-y+n)%9 == 0) ? -7 : 1) : ((x%11 == 0) ? 4 : 0)
            for c in 0..<3 {
                let v = ((base >> ((2-c)*8)) & 255) + noise + grain
                bytes[(y*n+x)*4+c] = UInt8(max(0,min(255,v)))
            }
            bytes[(y*n+x)*4+3] = 255
        }}
        let image = NSImage(size: NSSize(width:n,height:n)); image.addRepresentation(bitmap)
        return image
    }

    @discardableResult private func put(_ g: SCNGeometry, _ p: BV, _ m: SCNMaterial) -> SCNNode {
        g.materials = [m]
        let n = SCNNode(geometry:g); n.simdPosition=p; root.addChildNode(n); return n
    }
    @discardableResult private func box(_ p: BV, _ s: BV, _ m: SCNMaterial, bevel: CGFloat = 0.001) -> SCNNode {
        let g=SCNBox(width:CGFloat(s.x), height:CGFloat(s.y), length:CGFloat(s.z), chamferRadius:bevel)
        g.chamferSegmentCount=2
        return put(g,p,m)
    }
    private func line(_ a: BV, _ b: BV, _ r: Float, _ m: SCNMaterial, sides: Int = 6) {
        let d=b-a
        let g=SCNCylinder(radius:CGFloat(r), height:CGFloat(simd_length(d))); g.radialSegmentCount=sides
        let n=put(g,(a+b)/2,m); n.simdOrientation=simd_quatf(from:BV(0,1,0),to:simd_normalize(d))
    }
    private func trace(_ points:[BP], z:Float, radius:Float, material:SCNMaterial) {
        for i in 1..<points.count { line(BV(points[i-1].x,points[i-1].y,z),BV(points[i].x,points[i].y,z),radius,material) }
    }
    private func plate(_ outline: [BP], z: Float, thickness: CGFloat, _ m: SCNMaterial,
                       bevel: CGFloat = 0.0005, holes: [[BP]] = []) {
        let path=NSBezierPath(); path.windingRule = .evenOdd
        for polygon in [outline]+holes {
            path.move(to:NSPoint(x:CGFloat(polygon[0].x),y:CGFloat(polygon[0].y)))
            for p in polygon.dropFirst() {path.line(to:NSPoint(x:CGFloat(p.x),y:CGFloat(p.y)))}
            path.close()
        }
        let g=SCNShape(path:path, extrusionDepth:thickness); g.chamferRadius=bevel; g.chamferMode = .both
        put(g,BV(0,0,z),m)
    }

    // Eight planes make the shell an actual chamfered, flattened weapon section.
    private typealias ShellRing = (Float, Float, Float)

    private func shell(_ rings: [ShellRing], _ m: SCNMaterial, centerX:Float=0,
                       bore: [ShellRing] = []) {
        var vs=[SCNVector3](), ns=[SCNVector3](), uv=[CGPoint](), ix=[Int32]()
        let angles:[BP] = [BP(-0.73,1),BP(0.73,1),BP(1,0.58),BP(1,-0.58),BP(0.73,-1),BP(-0.73,-1),BP(-1,-0.58),BP(-1,0.58)]
        func point(_ r: ShellRing, _ a: BP) -> BV {
            BV(centerX+a.x*r.1, r.0, a.y*r.2)
        }
        func quad(_ ps: [BV]) {
            let normal=simd_normalize(simd_cross(ps[1]-ps[0],ps[2]-ps[0]))
            let start=Int32(vs.count)
            for p in ps {vs.append(SCNVector3(p)); ns.append(SCNVector3(normal));uv.append(CGPoint(x:CGFloat(p.x*20+0.5),y:CGFloat(p.y*8)))}
            ix += [start,start+1,start+2,start,start+2,start+3]
        }
        func walls(_ sections: [ShellRing], inside: Bool) {
            for row in 1..<sections.count {
                let lo=sections[row-1], hi=sections[row]
                for j in 0..<8 {
                    let a=angles[j], b=angles[(j+1)%8]
                    let ps=[point(lo,a),point(lo,b),point(hi,b),point(hi,a)]
                    quad(inside ? Array(ps.reversed()) : ps)
                }
            }
        }
        func cap(_ r: ShellRing, up: Bool) {
            let start=Int32(vs.count)
            for p in angles {vs.append(SCNVector3(centerX+p.x*r.1,r.0,p.y*r.2));ns.append(SCNVector3(0,up ? 1:-1,0));uv.append(CGPoint(x:CGFloat(p.x/2+0.5),y:CGFloat(p.y/2+0.5)))}
            for j in 1..<7 {ix += up ? [start,start+Int32(j),start+Int32(j+1)] : [start,start+Int32(j+1),start+Int32(j)]}
        }
        func rim(_ outer: ShellRing, _ inner: ShellRing, up: Bool) {
            for j in 0..<8 {
                let a=angles[j], b=angles[(j+1)%8]
                let ps=[point(outer,a),point(outer,b),point(inner,b),point(inner,a)]
                quad(up ? ps : Array(ps.reversed()))
            }
        }
        walls(rings, inside: false)
        if bore.isEmpty {
            cap(rings.first!, up: false)
            cap(rings.last!, up: true)
        } else {
            walls(bore, inside: true)
            rim(rings.last!, bore.last!, up: true)
            if rings.first!.0 == bore.first!.0 {
                rim(rings.first!, bore.first!, up: false)
            } else {
                cap(rings.first!, up: false)
                cap(bore.first!, up: true)
            }
        }
        let g=SCNGeometry(sources:[SCNGeometrySource(vertices:vs),SCNGeometrySource(normals:ns),SCNGeometrySource(textureCoordinates:uv)],elements:[SCNGeometryElement(indices:ix,primitiveType:.triangles)])
        put(g,.zero,m)
    }

    private func ring(y:Float, width:Float, depth:Float, height:Float, _ m:SCNMaterial,
                      bore: BP? = nil) {
        let inside = bore.map { [(y-height/2,$0.x,$0.y),(y+height/2,$0.x,$0.y)] } ?? []
        shell([(y-height/2,width*0.96,depth*0.96),(y-height*0.27,width,depth),
               (y+height*0.27,width,depth),(y+height/2,width*0.96,depth*0.96)],m,bore:inside)
    }
    private func screw(_ x:Float,_ y:Float,_ z:Float, _ radius:CGFloat = 0.0021) {
        let g=SCNCylinder(radius:radius,height:0.0007);g.radialSegmentCount=8
        let n=put(g,BV(x,y,z),steel);n.eulerAngles.x = .pi/2
        box(BV(x,y,z + (z>0 ? 0.0005:-0.0005)),BV(Float(radius)*1.1,0.00055,0.0004),black,bevel:0.0001)
    }

    private func wrap(y0:Float, turns:Float, direction:Float) {
        var vs=[SCNVector3](),ns=[SCNVector3](),uv=[CGPoint](), ix=[Int32]()
        let count=Int(turns*40)
        for i in 0...count {
            let t=Float(i)/Float(count),a=t*turns*2*Float.pi*direction
            let y=y0+t*0.226, r=0.0244-t*0.002
            for side:Float in [-1,1] {
                let p=BV(sin(a)*r,y+side*0.0047,cos(a)*0.0203)
                vs.append(SCNVector3(p));ns.append(SCNVector3(simd_normalize(BV(sin(a),0,cos(a)))))
                uv.append(CGPoint(x:CGFloat(t*turns*4),y:CGFloat((side+1)*0.5)))
            }
            if i>0 {let k=Int32(i*2);ix += [k-2,k-1,k,k-1,k+1,k]}
        }
        let g=SCNGeometry(sources:[SCNGeometrySource(vertices:vs),SCNGeometrySource(normals:ns),SCNGeometrySource(textureCoordinates:uv)],elements:[SCNGeometryElement(indices:ix,primitiveType:.triangles)])
        leather.isDoubleSided=true
        put(g,.zero,leather)
    }

    private struct BladeSection {
        let y: Float
        let center: Float
        let width: Float
        let depth: Float

        func point(_ x: Float, _ z: Float) -> BV {
            BV(center + x * width, y, z * depth)
        }
    }

    // The bevels, recessed fuller and point are part of one closed metal
    // mesh. Both cutting edges converge to a thin edge in the same plane.
    private func buildCuttingEdge() {
        let sections = [
            BladeSection(y:-0.966,center:0.011,width:0.0032,depth:0.0010),
            BladeSection(y:-0.930,center:0.009,width:0.0090,depth:0.0030),
            BladeSection(y:-0.866,center:0.004,width:0.0210,depth:0.0057),
            BladeSection(y:-0.790,center:0.001,width:0.0250,depth:0.0068),
            BladeSection(y:-0.285,center:0,width:0.0262,depth:0.0077),
            BladeSection(y:-0.125,center:0,width:0.0275,depth:0.0080),
            BladeSection(y:-0.082,center:0,width:0.0272,depth:0.0082),
            BladeSection(y:-0.056,center:0,width:0.0236,depth:0.0090),
            BladeSection(y:-0.024,center:0,width:0.0236,depth:0.0090),
            BladeSection(y:0,center:0,width:0.0260,depth:0.0090)
        ]
        let face = [BP(-1,0), BP(-0.86,0.53), BP(-0.54,0.88), BP(-0.23,1),
                    BP(-0.10,0.68), BP(0.10,0.68), BP(0.23,1), BP(0.54,0.88),
                    BP(0.86,0.53), BP(1,0)]
        let profile = face + face.dropFirst().dropLast().reversed().map { BP($0.x,-$0.y) }
        let honed = steel.copy() as! SCNMaterial
        honed.name = "晶刃 · 精抛冷银锋"
        honed.diffuse.contents = bladeColor(0xd7dfef)
        honed.roughness.contents = 0.16
        let satin = steel.copy() as! SCNMaterial
        satin.name = "晶刃 · 细磨银钢斜面"
        satin.diffuse.contents = texture(base:0xafbbce,leather:false)
        satin.diffuse.wrapS = .repeat; satin.diffuse.wrapT = .repeat
        satin.diffuse.maxAnisotropy = 8
        satin.roughness.contents = 0.31
        let ground = edge.copy() as! SCNMaterial
        ground.name = "晶刃 · 黑钛钢磨脊"
        ground.diffuse.contents = texture(base:0x646a76,leather:false)
        ground.diffuse.wrapS = .repeat; ground.diffuse.wrapT = .repeat
        ground.diffuse.maxAnisotropy = 8
        ground.roughness.contents = 0.36
        let facetMaterials = [0,1,2,3,4,3,2,1,0,0,1,2,3,4,3,2,1,0]
        let materials = [honed, satin, ground, titanium, black, crystal, pink, core]
        var vertices = [SCNVector3](), normals = [SCNVector3](), uv = [CGPoint]()
        var indices = Array(repeating:[Int32](),count:materials.count)

        func polygon(_ points: [BV], material: Int) {
            let normal = simd_normalize(simd_cross(points[1]-points[0],points[2]-points[0]))
            let start = Int32(vertices.count)
            for p in points {
                vertices.append(SCNVector3(p))
                normals.append(SCNVector3(normal))
                uv.append(CGPoint(x:CGFloat(p.x*20+0.5),y:CGFloat(p.y*8)))
            }
            for j in 1..<(points.count-1) {
                indices[material] += [start,start+Int32(j),start+Int32(j+1)]
            }
        }
        for row in 1..<sections.count {
            let lo = sections[row-1], hi = sections[row]
            for j in profile.indices {
                let a = profile[j], b = profile[(j+1)%profile.count]
                let heel = lo.y >= -0.056 && facetMaterials[j] <= 1
                polygon([lo.point(a.x,a.y),lo.point(b.x,b.y),hi.point(b.x,b.y),hi.point(a.x,a.y)],
                        material:heel ? 2 : facetMaterials[j])
            }
        }
        let tip = BV(0.012,-0.980,0)
        let bottom = sections.first!, top = sections.last!
        for j in profile.indices {
            let a = profile[j], b = profile[(j+1)%profile.count]
            polygon([tip,bottom.point(b.x,b.y),bottom.point(a.x,a.y)],material:facetMaterials[j])
        }
        // Close the heel using strips across the cross-section, preserving the
        // concave floor of the fuller. The machined guard overlaps this end.
        for j in 0..<(face.count-1) {
            let a = face[j], b = face[j+1]
            let points = [top.point(a.x,a.y),top.point(b.x,b.y),top.point(b.x,-b.y),top.point(a.x,-a.y)]
            if j == 0 { polygon(Array(points.prefix(3)),material:1) }
            else if j == face.count-2 { polygon([points[0],points[1],points[3]],material:1) }
            else { polygon(points,material:1) }
        }

        func section(at y: Float) -> BladeSection {
            let row = sections.firstIndex { $0.y >= y } ?? sections.count-1
            if row == 0 { return sections[0] }
            let a = sections[row-1], b = sections[row], t = (y-a.y)/(b.y-a.y)
            return BladeSection(y:y,center:a.center+(b.center-a.center)*t,
                                width:a.width+(b.width-a.width)*t,depth:a.depth+(b.depth-a.depth)*t)
        }

        // A faceted crystal lies within the machined channel, its narrow
        // luminous ridge protected by raised titanium on each side.
        let inlay: [(Float,Float)] = [(-0.940,0.008),(-0.922,0.089),(-0.866,0.099),
              (-0.790,0.092),(-0.736,0.079),(-0.713,0.096),(-0.544,0.096),
              (-0.522,0.078),(-0.500,0.096),(-0.331,0.096),(-0.309,0.080),
              (-0.285,0.096),(-0.125,0.096),(-0.082,0.092),(-0.056,0.070),(-0.043,0.008)]
        let crystalProfile = [BP(-1,0.70),BP(-0.56,0.81),BP(-0.16,0.91),
                              BP(0.16,0.91),BP(0.56,0.81),BP(1,0.70)]
        let crystalMaterials = [5,6,7,6,5]
        for sign:Float in [-1,1] {
            for row in 1..<inlay.count {
                let lo = section(at:inlay[row-1].0), hi = section(at:inlay[row].0)
                for j in 0..<(crystalProfile.count-1) {
                    let a = crystalProfile[j], b = crystalProfile[j+1]
                    let points = [lo.point(a.x*inlay[row-1].1,sign*a.y),lo.point(b.x*inlay[row-1].1,sign*b.y),
                                  hi.point(b.x*inlay[row].1,sign*b.y),hi.point(a.x*inlay[row].1,sign*a.y)]
                    polygon(sign > 0 ? points : Array(points.reversed()),material:crystalMaterials[j])
                }
            }
        }
        // Laser-etched heel detail and short contrasting collars wrap both
        // blade faces without obscuring the long polished bevels.
        func surfacePoint(_ x: Float, _ y: Float, _ sign: Float) -> BV {
            let t: Float = (abs(x) - 0.23) / 0.31
            let z: Float = 1 - t * 0.12
            return section(at:y).point(x,sign*z) + BV(0,0,sign*0.00022)
        }
        func engrave(_ a: BV, _ b: BV, width: Float, sign: Float, material: Int) {
            let d = b-a
            let lateral = simd_normalize(BV(-d.y,d.x,0)) * width/2
            let points = [a-lateral,b-lateral,b+lateral,a+lateral]
            polygon(sign > 0 ? points : Array(points.reversed()),material:material)
        }
        for sign:Float in [-1,1] {
            for side:Float in [-1,1] {
                let marks: [BP] = [BP(0.24,-0.032),BP(0.50,-0.048),BP(0.50,-0.073),BP(0.30,-0.102)]
                let points = marks.map { surfacePoint(side*$0.x,$0.y,sign) }
                for i in 1..<points.count { engrave(points[i-1],points[i],width:0.00075,sign:sign,material:4) }
                for i in 0..<3 {
                    let y = -0.14 - Float(i)*0.009
                    engrave(surfacePoint(side*0.29,y,sign),surfacePoint(side*0.44,y-0.004,sign),
                            width:0.00052,sign:sign,material:3)
                }
            }
        }
        let g = SCNGeometry(sources:[SCNGeometrySource(vertices:vertices),SCNGeometrySource(normals:normals),
                                    SCNGeometrySource(textureCoordinates:uv)],
                            elements:indices.map { SCNGeometryElement(indices:$0,primitiveType:.triangles) })
        g.materials = materials
        root.geometry = g
    }

    func build() {
        root = scabbard
        // Continuous carbon/titanium core with a long angular silver chape.
        shell([(-0.749,0.004,0.004),(-0.701,0.0285,0.014),(-0.647,0.034,0.018),
               (0.22,0.0365,0.018),(0.258,0.035,0.017)],titanium,
              bore:[(-0.724,0.006,0.003),(-0.701,0.023,0.010),(-0.647,0.029,0.012),
                    (0.22,0.031,0.012),(0.258,0.030,0.012)])
        let left:[BP] = [BP(-0.027,-0.699),BP(-0.034,-0.647),BP(-0.0365,0.234)]
        let right:[BP] = [BP(0.027,-0.699),BP(0.034,-0.647),BP(0.0365,0.234)]
        for sign:Float in [-1,1] {
            let z=sign*0.0185
            trace(left,z:z*0.63,radius:0.0011,material:steel)
            trace(right,z:z*0.63,radius:0.0011,material:steel)
            // Nested armour leaves and milled rails avoid a plain rectangular face.
            plate([BP(-0.028,0.216),BP(-0.012,0.202),BP(-0.012,-0.459),BP(-0.021,-0.474),
                   BP(-0.016,-0.599),BP(-0.025,-0.642),BP(-0.030,-0.620)],z:z,thickness:0.0017,titanium)
            plate([BP(0.012,0.215),BP(0.027,0.228),BP(0.029,-0.613),BP(0.017,-0.657),
                   BP(0.008,-0.570),BP(0.012,-0.544)],z:z,thickness:0.0017,titanium)
            let energy:[BP] = [BP(-0.003,0.225),BP(-0.003,-0.114),BP(0.003,-0.128),BP(0.003,-0.457),
                              BP(-0.006,-0.482),BP(0.008,-0.510),BP(-0.002,-0.543),BP(0.010,-0.632)]
            trace(energy,z:z-sign*0.0014,radius:0.0038,material:black)
            trace(energy,z:z+sign*0.0021,radius:0.0018,material:pink)
            trace(energy,z:z+sign*0.0037,radius:0.0006,material:core)
            // Angular tip with an inset cavity: the silver is an edge, never a solid cap.
            plate([BP(-0.031,-0.619),BP(-0.036,-0.643),BP(-0.025,-0.701),BP(0.014,-0.758),
                   BP(0.031,-0.692),BP(0.034,-0.618),BP(0.027,-0.634),BP(0.023,-0.685),
                   BP(0.012,-0.710),BP(-0.019,-0.689),BP(-0.025,-0.642)],z:z,thickness:0.0034,steel,bevel:0.00065)
            plate([BP(-0.017,-0.694),BP(0.012,-0.714),BP(0.012,-0.742),BP(-0.024,-0.700)],
                  z:z+sign*0.0006,thickness:0.003,edge)
            trace([BP(0.024,-0.645),BP(0.019,-0.687),BP(0.012,-0.701)],z:z+sign*0.0035,radius:0.00065,material:black)
            // Tiny angled light apertures, fasteners and shallow technical engraving.
            for i in 0..<7 {
                let y=0.174-Float(i)*0.112
                let slot=box(BV(0.021,y,z+sign*0.0017),BV(0.0031,0.017,0.0014),black,bevel:0.0005)
                slot.eulerAngles.z = -0.29
                let diode=box(BV(0.021,y-0.002,z+sign*0.0026),BV(0.0011,0.008,0.001),pink,bevel:0.0002)
                diode.eulerAngles.z = -0.29
                trace([BP(-0.026,y-0.013),BP(-0.017,y-0.026),BP(-0.017,y-0.044)],z:z+sign*0.0015,radius:0.00045,material:edge)
                if i%2 == 0 {screw(-0.025,y+0.018,z+sign*0.003,0.0015)}
            }
            // A compact etched identifier and serial tick marks.
            for i in 0..<11 {
                box(BV(-0.021+Float(i%3)*0.0022,0.125-Float(i/3)*0.003,z+sign*0.002),
                    BV(0.0005,i%3==0 ? 0.0025:0.0012,0.0004),edge,bevel:0.0001)
            }
        }
        // Two substantial retention collars, side bolts and a real open buckle.
        for y:Float in [0.174,-0.182] {
            let opening = BP(0.0318, 0.0128)
            ring(y:y,width:0.0377,depth:0.0211,height:0.022,leather,bore:opening)
            ring(y:y-0.011,width:0.0382,depth:0.0216,height:0.0032,edge,bore:opening)
            ring(y:y+0.011,width:0.0382,depth:0.0216,height:0.0032,edge,bore:opening)
            for s:Float in [-1,1] {
                box(BV(s*0.040,y,0),BV(0.010,0.023,0.024),black,bevel:0.002)
                let outer:[BP]=[BP(-0.014,y-0.012),BP(0.014,y-0.012),BP(0.014,y+0.012),BP(-0.014,y+0.012)]
                let hole:[BP]=[BP(-0.009,y-0.007),BP(0.009,y-0.007),BP(0.009,y+0.007),BP(-0.009,y+0.007)]
                plate(outer,z:s*0.024,thickness:0.0022,steel,bevel:0.0006,holes:[hole])
                line(BV(0,y-0.007,s*0.0254),BV(0,y+0.007,s*0.0254),0.001,edge)
                screw(s*0.032,y,s*0.0235,0.002)
            }
        }
        // Machined throat and a cut-out, swept crossguard.
        ring(y:0.249,width:0.038,depth:0.0205,height:0.028,black,bore:BP(0.0315,0.0132))
        ring(y:0.258,width:0.0389,depth:0.0215,height:0.005,steel,bore:BP(0.0325,0.0140))
        root = hilt
        ring(y:0.274,width:0.029,depth:0.020,height:0.013,edge)
        for s:Float in [-1,1] {
            func mirror(_ points:[BP])->[BP] {points.map{BP($0.x*s,$0.y)}}
            let outline=mirror([BP(0.014,0.275),BP(0.044,0.266),BP(0.089,0.283),BP(0.093,0.299),
                                BP(0.078,0.301),BP(0.070,0.289),BP(0.038,0.283),BP(0.020,0.295)])
            let hole=mirror([BP(0.037,0.275),BP(0.069,0.280),BP(0.080,0.290),BP(0.077,0.294),BP(0.068,0.286),BP(0.040,0.280)])
            plate(outline,z:0,thickness:0.024,black,bevel:0.0012,holes:[hole])
            for z:Float in [-0.0135,0.0135] {
                trace(mirror([BP(0.025,0.274),BP(0.045,0.270),BP(0.087,0.286),BP(0.089,0.295)]),z:z,radius:0.0012,material:steel)
                screw(s*0.027,0.283,z,0.0021)
            }
        }
        // Grip: a narrow oval carbon core, crossed leather bands and diamond recesses.
        let grip=SCNCone(topRadius:0.022,bottomRadius:0.024,height:0.263);grip.radialSegmentCount=32
        let gripNode=put(grip,BV(0,0.4155,0),black);gripNode.simdScale.z=0.833
        wrap(y0:0.308,turns:6.1,direction:1)
        wrap(y0:0.308,turns:6.1,direction:-1)
        for i in 0..<7 {
            let y:Float=0.312+Float(i)*0.034
            // Highlights are restrained inset accents between the dark wrap, not fluorescent hoops.
            for sign:Float in [-1,1] {
                plate([BP(-0.003,y),BP(0,y+0.006),BP(0.003,y),BP(0,y-0.006)],z:sign*0.0207,thickness:0.001,pink,bevel:0.0003)
                box(BV(0,y,sign*0.022),BV(0.001,0.0038,0.0007),core,bevel:0.0002)
            }
            if i==0 || i==6 {ring(y:y,width:0.025,depth:0.021,height:0.006,edge)}
            else if i==3 {ring(y:y,width:0.024,depth:0.0209,height:0.0035,edge)}
        }
        // Lens at the grip heel, framed by a polished hexagonal bezel.
        for sign:Float in [-1,1] {
            let bezel=SCNCylinder(radius:0.010,height:0.003);bezel.radialSegmentCount=12
            let bn=put(bezel,BV(0,0.297,sign*0.0218),steel);bn.eulerAngles.x = .pi/2
            let lens=SCNTorus(ringRadius:0.0068,pipeRadius:0.0018);lens.ringSegmentCount=24;lens.pipeSegmentCount=6
            let ln=put(lens,BV(0,0.297,sign*0.024),core);ln.eulerAngles.x = .pi/2
            let inner=SCNCylinder(radius:0.0049,height:0.0015);inner.radialSegmentCount=12
            let inn=put(inner,BV(0,0.297,sign*0.025),black);inn.eulerAngles.x = .pi/2
        }
        // Illuminated crystal pommel behind a slotted, protective titanium cage.
        ring(y:0.546,width:0.025,depth:0.022,height:0.008,steel)
        shell([(0.550,0.012,0.012),(0.577,0.018,0.014),(0.594,0.012,0.012)],crystal)
        for sign:Float in [-1,1] {
            plate([BP(-0.006,0.554),BP(0.002,0.563),BP(-0.003,0.574),BP(0.006,0.586),BP(0.002,0.591),BP(-0.010,0.576)],z:sign*0.0183,thickness:0.002,core,bevel:0.0008)
            plate([BP(-0.022,0.554),BP(-0.007,0.554),BP(-0.005,0.567),BP(-0.012,0.575),BP(-0.008,0.591),BP(-0.022,0.595)],z:sign*0.0194,thickness:0.003,black,bevel:0.0006)
            plate([BP(0.022,0.554),BP(0.009,0.554),BP(0.005,0.567),BP(0.012,0.580),BP(0.009,0.595),BP(0.022,0.595)],z:sign*0.0194,thickness:0.003,black,bevel:0.0006)
            for x:Float in [-0.020,0.020] {
                box(BV(x,0.575,sign*0.011),BV(0.006,0.044,0.007),black,bevel:0.001)
                line(BV(x,0.557,sign*0.0145),BV(x,0.593,sign*0.0145),0.00065,steel)
            }
            box(BV(0,0.573,sign*0.021),BV(0.042,0.0045,0.003),edge,bevel:0.0006)
        }
        ring(y:0.599,width:0.025,depth:0.022,height:0.012,black)
        ring(y:0.605,width:0.0215,depth:0.0185,height:0.005,steel)
        // Small faceted crystal fin repeats the silhouette in the source costume.
        plate([BP(-0.021,0.570),BP(-0.048,0.566),BP(-0.023,0.585)],z:0,thickness:0.010,pink,bevel:0.0002)
        plate([BP(-0.022,0.570),BP(-0.043,0.568),BP(-0.022,0.578)],z:0.006,thickness:0.001,core,bevel:0)
        root = cuttingEdge
        buildCuttingEdge()
    }
}
