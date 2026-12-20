import Foundation
import AppKit
import SceneKit
import simd

/// A body-relative luminous ink surface for the real index fingertip.
/// One mesh carries the entire drawing; a second mesh is the live nib.
/// Call on the Avatar's presentation thread with its measured fingertip.
final class AirInk {
    private struct Sample {
        let position:V, distance:Float
        var begins:Bool
    }

    private struct Mesh {
        var vertices=[SCNVector3](),colors=[SIMD4<Float>](),faces=[Int32]()

        mutating func vertex(_ p:V,_ color:SIMD4<Float>)->Int32 {
            let index=Int32(vertices.count)
            vertices.append(SCNVector3(p));colors.append(color)
            return index
        }

        mutating func quad(_ a:Int32,_ b:Int32,_ c:Int32,_ d:Int32){
            faces.append(a);faces.append(b);faces.append(c)
            faces.append(a);faces.append(c);faces.append(d)
        }

        mutating func triangle(_ a:Int32,_ b:Int32,_ c:Int32){
            faces.append(a);faces.append(b);faces.append(c)
        }

        func geometry(_ material:SCNMaterial)->SCNGeometry {
            let source=SCNGeometrySource(data:colors.withUnsafeBytes{Data($0)},semantic:.color,
                vectorCount:colors.count,usesFloatComponents:true,componentsPerVector:4,
                bytesPerComponent:4,dataOffset:0,dataStride:16)
            let geometry=SCNGeometry(sources:[SCNGeometrySource(vertices:vertices),source],
                elements:[SCNGeometryElement(indices:faces,primitiveType:.triangles)])
            geometry.materials=[material]
            return geometry
        }
    }

    private let root=SCNNode(),trail=SCNNode(),nib=SCNNode()
    private let inkMaterial=SCNMaterial()
    private var samples=[Sample](),activeStroke:Int?
    private var total:Float=0,nibTick:Float=0
    // The longest centerline plan needs at most 2,041 samples at 120 Hz.
    private let limitCount=2400
    private static let halfWidth:Float=0.0115
    private static let bands:[Float]=[-1,-0.62,-0.33,-0.17,-0.085,0,0.085,0.17,0.33,0.62,1]
    private static let alphas:[Float]=[0,0.13,0.43,0.88,0.99,1,0.99,0.88,0.43,0.13,0]

    /// Useful for skeletal tests and for sizing the bounded drawing buffer.
    var pointCount:Int {samples.count}
    var strokeCount:Int {samples.reduce(0){$0+($1.begins ? 1:0)}}

    init(_ body:Avatar){
        root.name="AirInk";trail.name="AirInkTrail";nib.name="AirInkNib"
        body.torso.addChildNode(root);root.addChildNode(trail);root.addChildNode(nib)
        root.isHidden=true;trail.isHidden=true;nib.isHidden=true
        trail.renderingOrder=90;nib.renderingOrder=91
        inkMaterial.lightingModel = .constant
        inkMaterial.diffuse.contents=NSColor.white
        inkMaterial.isDoubleSided=true
        inkMaterial.blendMode = .alpha
        inkMaterial.writesToDepthBuffer=false
        inkMaterial.readsFromDepthBuffer=true
        let starMaterial=SCNMaterial()
        starMaterial.lightingModel = .constant
        starMaterial.diffuse.contents=NSColor.white
        starMaterial.isDoubleSided=true
        starMaterial.blendMode = .alpha
        starMaterial.writesToDepthBuffer=false
        // The bloom surrounding an actual fingertip remains legible when
        // several fingers occupy the same screen pixels.
        starMaterial.readsFromDepthBuffer=false
        nib.geometry=Self.makeNib(starMaterial)
        nib.constraints=[SCNBillboardConstraint()]
        samples.reserveCapacity(min(limitCount,950))
    }

    /// Position is measured in the torso frame. A nil stroke lifts the nib
    /// while retaining earlier ink. Reusing a stroke ID after lifting
    /// starts a new segment, as does changing the ID with no intervening nil.
    func draw(_ position:V,stroke:Int?,opacity:Float){
        let alpha=opacity.isFinite ? max(0,min(1,opacity)):0
        root.opacity=CGFloat(alpha)
        root.isHidden=alpha<=0
        guard let stroke=stroke,position.x.isFinite,position.y.isFinite,position.z.isFinite else {
            activeStroke=nil;nib.isHidden=true
            return
        }

        nib.simdPosition=position
        nibTick+=1
        let pulse:Float=1+0.045*sin(nibTick*0.13)
        nib.simdScale=V(repeating:pulse)
        nib.isHidden=false
        let begins=activeStroke != stroke || samples.isEmpty
        activeStroke=stroke
        if let last=samples.last,!begins {
            let movement=simd_length(position-last.position)
            // Less than half an antialiased pixel on a compact desktop pet.
            guard movement>=0.0012 else{return}
            total+=movement
        }
        samples.append(Sample(position:position,distance:total,begins:begins))
        if samples.count>limitCount {
            samples.removeFirst(samples.count-limitCount)
            samples[0].begins=true
        }
        rebuild()
    }

    func clear(){
        samples.removeAll(keepingCapacity:true)
        activeStroke=nil;total=0;nibTick=0
        trail.geometry=nil;trail.isHidden=true
        nib.isHidden=true;root.isHidden=true
    }

    private static func tint(_ distance:Float)->V {
        // A stable gradient in the actual path distance, unaffected by new
        // points, changing stroke IDs, or a slow stationary finger.
        let wave:Float=0.5-0.5*cos(distance*2*Float.pi/0.74)
        let aqua=V(0.10,0.78,1.0),pink=V(1.0,0.22,0.59)
        return aqua+(pink-aqua)*wave
    }

    private static func inkColor(_ radius:Float,_ hue:V,_ alpha:Float)->SIMD4<Float>{
        let fraction=max(0,1-radius/0.36)
        let color=hue+(V(1,0.98,1)-hue)*(0.18+0.70*fraction)
        return SIMD4(color.x,color.y,color.z,alpha)
    }

    private static func unitXY(_ delta:V)->V {
        let planar=V(delta.x,delta.y,0)
        let length=simd_length(planar)
        return length>0.000001 ? planar/length:V.zero
    }
    private static func normal(_ tangent:V)->V {V(-tangent.y,tangent.x,0)}

    private static func cap(_ center:V,_ direction:V,_ hue:V,_ full:Bool,_ mesh:inout Mesh){
        // Only the exposed half of an endpoint gets triangles. A solitary
        // sample gets a complete radial dot without an accidental bridge.
        let levels:[Float]=[0,0.085,0.17,0.33,0.62,1]
        let opacity:[Float]=[1,0.99,0.88,0.43,0.13,0]
        let forward=simd_length_squared(direction)>0.5 ? direction:V(1,0,0)
        let across=normal(forward),segments=full ? 16:8
        let arc:Float=full ? 2*Float.pi:Float.pi
        let phase:Float=full ? 0:-Float.pi/2
        let start=Int32(mesh.vertices.count)
        for (ring,fraction) in levels.enumerated(){
            for i in 0...segments {
                let angle=phase+arc*Float(i)/Float(segments)
                let ray=forward*cos(angle)+across*sin(angle)
                _=mesh.vertex(center+ray*(halfWidth*fraction),inkColor(fraction,hue,opacity[ring]))
                if ring>0 && i>0 {
                    let current=start+Int32(ring*(segments+1)+i)
                    let previous=current-Int32(segments+1)
                    mesh.quad(previous-1,previous,current,current-1)
                }
            }
        }
    }

    private func rebuild(){
        var mesh=Mesh()
        let bands=Self.bands,count=bands.count,stride=Int32(count)
        mesh.vertices.reserveCapacity(samples.count*count+256)
        mesh.colors.reserveCapacity(samples.count*count+256)
        mesh.faces.reserveCapacity(samples.count*(count-1)*6+1280)
        var start=0
        while start<samples.count {
            var end=start+1
            while end<samples.count && !samples[end].begins {end+=1}
            let first=samples[start]
            if end==start+1 {
                Self.cap(first.position,.zero,Self.tint(first.distance),true,&mesh)
            }else{
                let offset=Int32(mesh.vertices.count)
                for index in start..<end {
                    let sample=samples[index],p=sample.position
                    let before=index>start ? Self.unitXY(p-samples[index-1].position):V.zero
                    let after=index+1<end ? Self.unitXY(samples[index+1].position-p):V.zero
                    var tangent=Self.unitXY(before+after)
                    if tangent == .zero {tangent=before == .zero ? after:before}
                    if tangent == .zero {tangent=V(1,0,0)}
                    let side=Self.normal(tangent)
                    let edgeDirection=after == .zero ? before:after
                    let miter:Float=1/max(0.63,abs(simd_dot(side,Self.normal(edgeDirection))))
                    let width=Self.halfWidth*min(1.48,miter)
                    let hue=Self.tint(sample.distance)
                    for (j,band) in bands.enumerated(){
                        let axis=side*(width*band)
                        _=mesh.vertex(p+axis,Self.inkColor(abs(band),hue,Self.alphas[j]))
                        if index>start && j>0 {
                            let i=offset+Int32((index-start)*count+j)
                            mesh.quad(i-stride-1,i-stride,i,i-1)
                        }
                    }
                }
                let last=samples[end-1]
                let headDirection=Self.unitXY(first.position-samples[start+1].position)
                let tailDirection=Self.unitXY(last.position-samples[end-2].position)
                Self.cap(first.position,headDirection,Self.tint(first.distance),false,&mesh)
                Self.cap(last.position,tailDirection,Self.tint(last.distance),false,&mesh)
            }
            start=end
        }
        trail.geometry=mesh.geometry(inkMaterial)
        trail.isHidden=false
    }

    private static func makeNib(_ material:SCNMaterial)->SCNGeometry{
        var mesh=Mesh()
        // Smooth radial halo in the same geometry as the sculpted star.
        let rings:[Float]=[0,0.0028,0.0057,0.0107,0.0175]
        let color:[SIMD4<Float>]=[
            SIMD4(0.98,1,1,1),SIMD4(0.79,0.97,1,0.96),SIMD4(0.21,0.78,1,0.61),
            SIMD4(0.88,0.31,0.80,0.20),SIMD4(0.55,0.55,1,0)
        ]
        let count=32
        for (ring,radius) in rings.enumerated(){
            for i in 0...count {
                let angle=Float(i)*2*Float.pi/Float(count)
                _=mesh.vertex(V(cos(angle)*radius,sin(angle)*radius,0),color[ring])
                if ring>0 && i>0 {
                    let a=Int32(ring*(count+1)+i),b=a-Int32(count+1)
                    mesh.quad(b-1,b,a,a-1)
                }
            }
        }
        let center=mesh.vertex(V(0,0,0.00012),SIMD4(1,1,1,1))
        let base=Int32(mesh.vertices.count)
        // Four long rays and four tiny diagonal facets. The outer points
        // fade, while the kite facets retain a white luminous center.
        for i in 0..<16 {
            let angle=Float(i)*Float.pi/8
            let radius:Float=i%4==0 ? (i%8==0 ? 0.0108:0.0147):(i%2==0 ? 0.0058:0.0027)
            let white=SIMD4<Float>(0.91,0.98,1,i%4==0 ? 0.72:1)
            _=mesh.vertex(V(cos(angle)*radius,sin(angle)*radius,0.00012),white)
        }
        for i:Int32 in 0..<16 {mesh.triangle(center,base+i,base+(i+1)%16)}
        return mesh.geometry(material)
    }
}
