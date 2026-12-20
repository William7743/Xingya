import Cocoa
import SceneKit
import simd

// The field is a collection of transparent celestial objects in SceneKit
// space. Its root follows the character in the camera plane. There is no
// opaque back surface, UI canvas, external texture or asynchronous action.
private typealias SFColor = SIMD4<Float>
private func sfColor(_ hex:Int,_ alpha:Float=1)->SFColor {
    func channel(_ part:Int)->Float {pow(Float(part&255)/255,2.2)}
    return SFColor(channel(hex>>16),channel(hex>>8),channel(hex),alpha)
}

private struct SFMesh {
    var vertices=[SCNVector3](),colors=[SFColor](),indices=[Int32]()

    mutating func vertex(_ point:V,_ color:SFColor)->Int32 {
        let index=Int32(vertices.count)
        vertices.append(SCNVector3(point));colors.append(color)
        return index
    }
    mutating func quad(_ a:V,_ b:V,_ c:V,_ d:V,_ ca:SFColor,_ cb:SFColor,_ cc:SFColor,_ cd:SFColor){
        let i=vertex(a,ca)
        _=vertex(b,cb);_=vertex(c,cc);_=vertex(d,cd)
        indices += [i,i+1,i+2,i,i+2,i+3]
    }
    mutating func rings(_ center:V,_ radii:[Float],_ tints:[SFColor],
                        from:Float=0,to:Float=2*Float.pi,steps:Int=64,
                        ellipse:SIMD2<Float>=SIMD2(1,1),angle:Float=0,depth:Float=0) {
        precondition(radii.count==tints.count)
        let n=radii.count
        let base=Int32(vertices.count),c=cos(angle),s=sin(angle)
        for k in 0...steps {
            let a=from+(to-from)*Float(k)/Float(steps)
            for i in 0..<n {
                let radius=radii[i]
                let x=cos(a)*radius*ellipse.x
                let y=sin(a)*radius*ellipse.y
                let local=V(x*c-y*s,x*s+y*c,depth*sin(a))
                _=vertex(center+local,tints[i])
            }
            if k==0 {continue}
            let previous=base+Int32((k-1)*n),next=previous+Int32(n)
            for i in 0..<(n-1){
                let a=previous+Int32(i),b=next+Int32(i)
                indices += [a,b,b+1,a,b+1,a+1]
            }
        }
    }
    mutating func flare(_ center:V,_ x:Float,_ y:Float,_ waist:Float,_ angle:Float,_ middle:SFColor,_ rim:SFColor) {
        let first=vertex(center,middle),c=cos(angle),s=sin(angle)
        for i in 0..<8 {
            let axis=Float(i)*Float.pi/4
            let r:Float=i%2==0 ? 1:waist
            let u=x*cos(axis)*r,v=y*sin(axis)*r
            _=vertex(center+V(u*c-v*s,u*s+v*c,0),rim)
        }
        for i in 0..<8 {indices += [first,first+1+Int32(i),first+1+Int32((i+1)%8)]}
    }
    mutating func stroke(_ a:V,_ b:V,_ half:Float,_ color:SFColor) {
        let d=b-a,len=simd_length(SIMD2(d.x,d.y))
        guard len>0.00001 else{return}
        let normal=V(-d.y/len,d.x/len,0)*half
        quad(a-normal,a+normal,b+normal,b-normal,color,color,color,color)
    }
    func geometry(_ material:SCNMaterial)->SCNGeometry? {
        guard !indices.isEmpty else{return nil}
        let data=colors.withUnsafeBytes {Data($0)}
        let source=SCNGeometrySource(data:data,semantic:.color,vectorCount:colors.count,
                                     usesFloatComponents:true,componentsPerVector:4,bytesPerComponent:4,
                                     dataOffset:0,dataStride:16)
        let element=SCNGeometryElement(indices:indices,primitiveType:.triangles)
        let g=SCNGeometry(sources:[SCNGeometrySource(vertices:vertices),source],elements:[element])
        g.firstMaterial=material
        return g
    }
}

/// Converts a square numerical world to a floating celestial field. Geometry
/// follows the camera's right/up basis, never the anatomical arm's sign.
/// The caller owns all star dynamics, predictions and hit decisions.
final class StarField {
    private unowned let avatar:Avatar
    private let root=SCNNode(),ambient=SCNNode(),trail=SCNNode(),targetNode=SCNNode(),prediction=SCNNode()
    private let phase=SCNNode(),starNode=SCNNode(),hitRing=SCNNode()
    private let material=SCNMaterial()
    private let span:Float=0.187
    private struct TrailSample {let p:SIMD2<Float>;let t:Double}
    private var samples=[TrailSample]()
    private var lastTime:Double?,lastLeft:Bool?,lastGoal:SIMD2<Float>?,lastProgress:Float=0
    private var hitAt:Double?,lastHit=false

    init(_ avatar:Avatar){
        self.avatar=avatar
        material.lightingModel = .constant
        material.diffuse.contents=NSColor.white
        material.isDoubleSided=true
        material.blendMode = .alpha
        material.writesToDepthBuffer=false
        material.readsFromDepthBuffer=true
        root.name="StarField";root.isHidden=true
        avatar.scene.rootNode.addChildNode(root)
        let layers:[(SCNNode,String,Int)]=[
            (ambient,"StarField.Ambient",72),(trail,"StarField.Trail",73),
            (prediction,"StarField.Predicted",74),(targetNode,"StarField.Target",75),
            (hitRing,"StarField.Hit",76),(phase,"StarField.Phase",77),(starNode,"StarField.Star",78)]
        for (node,name,order) in layers {
            node.name=name;node.renderingOrder=order;root.addChildNode(node)
        }
        ambient.geometry=Self.space().geometry(material)
        targetNode.geometry=Self.ring().geometry(material)
        prediction.geometry=Self.forecast().geometry(material)
        phase.geometry=Self.phasePearl().geometry(material)
        starNode.geometry=Self.star().geometry(material)
        hitRing.geometry=Self.success().geometry(material)
        hitRing.isHidden=true;prediction.isHidden=true;trail.isHidden=true
        samples.reserveCapacity(26)
    }
    deinit {root.removeFromParentNode()}

    /// All inputs use screen-oriented x, upward y and a bounded unit square.
    /// The two hands choose a field location only. The axis convention never
    /// changes, and no effect model or gesture classifier is part of rendering.
    func draw(left:Bool, star:SIMD2<Double>, target:SIMD2<Double>, predicted:SIMD2<Double>?,
              progress:Float, hit:Bool, time:Double){
        guard let point=Self.finite(star),let goal=Self.finite(target) else{clear();return}
        let t=time.isFinite ? time:(lastTime ?? 0)
        let u=progress.isFinite ? max(0,min(1,progress)):0
        let rewind=lastTime.map{t<$0 || t-$0>0.80} ?? false
        let changedGoal=lastGoal.map{simd_length($0-goal)>0.16} ?? false
        let phaseReset=u+0.24<lastProgress
        let changedHand=lastLeft.map{$0 != left} ?? false
        let jumped=samples.last.map{simd_length($0.p-point)>0.54} ?? false
        if rewind || changedGoal || phaseReset || changedHand || jumped {
            samples.removeAll(keepingCapacity:true)
            hitAt=nil;lastHit=false
        }
        lastTime=t;lastLeft=left;lastGoal=goal;lastProgress=u

        locate(left)
        root.isHidden=false
        starNode.simdPosition=local(point,0.012)
        targetNode.simdPosition=local(goal,0.001)
        if let v=predicted.flatMap(Self.finite){
            prediction.isHidden=false;prediction.simdPosition=local(v,-0.009)
        }else{prediction.isHidden=true}

        if hit && !lastHit {hitAt=t}
        lastHit=hit
        let age=hitAt.map{max(0,t-$0)} ?? 20
        let bloom:Float=age<1.15 ? Float(exp(-2.35*age)):0
        hitRing.isHidden=bloom<=0.015
        hitRing.opacity=CGFloat(bloom)
        hitRing.simdPosition=local(goal,0.006)
        hitRing.simdScale=V(repeating:1+min(0.18,Float(age)*0.21))
        starNode.simdEulerAngles=V(0,0,0.20*sin(Float(t.truncatingRemainder(dividingBy:30))*1.8))
        let starPulse:Float=1+0.055*sin(Float(t.truncatingRemainder(dividingBy:30))*3.2)+0.090*bloom
        starNode.simdScale=V(repeating:starPulse)
        // A small pearl on the outer target orbit marks the supplied gesture
        // phase without shifting the actual ring or implying a hit tolerance.
        let a=2*Float.pi*u+Float.pi/2
        phase.simdPosition=local(goal,0.005)+V(0.070*cos(a),0.070*sin(a),0)
        phase.opacity=CGFloat(0.67+0.26*bloom)
        ambient.simdEulerAngles=V(0,0,0.04*sin(Float(t.truncatingRemainder(dividingBy:44))*0.52))
        updateTrail(point,t)
    }

    func clear(){
        root.isHidden=true
        trail.geometry=nil;trail.isHidden=true
        prediction.isHidden=true;hitRing.isHidden=true
        samples.removeAll(keepingCapacity:true)
        lastTime=nil;lastLeft=nil;lastGoal=nil;lastProgress=0;hitAt=nil;lastHit=false
    }

    private static func finite(_ p:SIMD2<Double>)->SIMD2<Float>? {
        guard p.x.isFinite,p.y.isFinite else{return nil}
        return SIMD2(Float(max(-1,min(1,p.x))),Float(max(-1,min(1,p.y))))
    }
    private func local(_ point:SIMD2<Float>,_ z:Float=0)->V {
        V(point.x*span,point.y*span,z)
    }
    private func locate(_ left:Bool){
        let camera=avatar.camera
        let scale=Float(camera.camera?.orthographicScale ?? 1.019)
        let width:Float=scale.isFinite && scale>0 ? scale:1.019
        let wide=avatar.torso.childNode(withName:"左翼",recursively:false).map{!$0.isHidden} ?? false
        // Keep the ring visible also in the narrower unwinged desktop
        // silhouette. The larger winged figure leaves more air at either side.
        let cameraFactor=max(0.48,min(1.0,width/0.92))
        let factor=cameraFactor*(wide ? 1:0.86)
        let chest=camera.simdConvertPosition(avatar.torso.simdWorldPosition,from:nil)
        let offset:Float=(wide ? 0.65:0.55)*cameraFactor
        let extent:Float=0.294*factor
        let aspect:Float=wide ? 1.36:0.793
        let xLimit=max(0.025,width*aspect-extent-0.017)
        let x=max(-xLimit,min(xLimit,chest.x+(left ? offset:-offset)))
        let yLimit=max(0.025,width-extent-0.025)
        let yOffset:Float=(wide ? 0.47:0.41)*cameraFactor
        let depth:Float=(wide ? 0.21:0.080)*cameraFactor
        let y=max(-yLimit,min(yLimit,chest.y-yOffset))
        let position=V(x,y,chest.z+depth)
        root.simdWorldPosition=camera.simdConvertPosition(position,to:nil)
        root.simdWorldOrientation=camera.simdWorldOrientation
        root.simdScale=V(repeating:factor)
    }
    private func updateTrail(_ point:SIMD2<Float>,_ time:Double){
        // Store only a short history of observed positions. A return to
        // another trial or a discontinuous sample is handled in draw().
        if samples.last.map({simd_length($0.p-point)>0.006}) ?? true {
            samples.append(.init(p:point,t:time))
        }
        samples.removeAll{time-$0.t>0.36}
        if samples.count>26 {samples.removeFirst(samples.count-26)}
        guard samples.count>1 else{trail.geometry=nil;trail.isHidden=true;return}
        var m=SFMesh()
        let bands:[Float]=[-1,-0.42,-0.14,0.14,0.42,1]
        let weights:[Float]=[0,0.38,0.92,0.92,0.38,0]
        var previous:Int32?
        let core=sfColor(0xffeac7),glow=sfColor(0x81d8f9)
        for i in samples.indices {
            let p=samples[i]
            let before=samples[max(0,i-1)].p,after=samples[min(samples.count-1,i+1)].p
            let tangent=after-before,len=simd_length(tangent)
            guard len>0.00001 else{continue}
            let normal=V(-tangent.y/len,tangent.x/len,0)
            let life=max(0,min(1,Float(1-(time-p.t)/0.36)))
            let half:Float=0.0035+0.0065*life
            let index=Int32(m.vertices.count)
            for j in bands.indices{
                var tint=j==2 || j==3 ? core:glow
                tint.w=weights[j]*life*0.68
                _=m.vertex(local(p.p,-0.002)+normal*bands[j]*half,tint)
            }
            if let prev=previous{
                for j in 0..<(bands.count-1){
                    let a=prev+Int32(j),b=index+Int32(j)
                    m.indices += [a,b,b+1,a,b+1,a+1]
                }
            }
            previous=index
        }
        trail.geometry=m.geometry(material);trail.isHidden=trail.geometry==nil
    }

    // Open orbital details, quiet enough that neither can be mistaken for
    // the bright mobile star. They have no filled backing plane.
    private static func space()->SFMesh {
        var mesh=SFMesh()
        let tint=sfColor(0x8bbdf8,0.23),rose=sfColor(0xc398df,0.19)
        let gone=sfColor(0x99c9fe,0)
        mesh.rings(V(0,0,-0.021),[0.195,0.198,0.202],[gone,tint,gone],
                   from:0.15,to:2.18,steps:36,ellipse:SIMD2(1,0.62),angle:-0.29,depth:0.018)
        mesh.rings(V(0,0,-0.021),[0.213,0.216,0.219],[gone,rose,gone],
                   from:3.02,to:5.74,steps:40,ellipse:SIMD2(1,0.69),angle:0.45,depth:0.022)
        // Dim, asymmetric points on the orbit, never bright like the game star.
        let positions:[V]=[V(-0.193,0.101,-0.023),V(-0.168,-0.137,-0.021),V(0.171,0.142,-0.026),
                           V(0.193,-0.092,-0.019),V(0.067,-0.180,-0.026),V(-0.104,0.164,-0.019)]
        for (i,p) in positions.enumerated() {
            let core=sfColor(i%2==0 ? 0xa0c9fa:0xf7b5da,0.38)
            mesh.rings(p,[0,0.0038,0.009],[core,core,gone],steps:16)
        }
        return mesh
    }
    private static func ring()->SFMesh {
        var mesh=SFMesh()
        // Dark edge gives the luminous core readable contrast on a light
        // wallpaper; inside the central opening everything is transparent.
        let transparent=sfColor(0x72dce8,0)
        let values:[Float]=[0.035,0.041,0.045,0.048,0.051,0.055,0.058,0.062,0.072]
        let tones:[SFColor]=[transparent,sfColor(0x5ce1ee,0.13),sfColor(0x152b38,0.86),
            sfColor(0x52c7d8,0.86),sfColor(0xdbffff,0.99),sfColor(0x8af8db,0.97),
            sfColor(0x12404e,0.85),sfColor(0x53e5d4,0.28),transparent]
        mesh.rings(.zero,values,tones,steps:72)
        // Short oblique outer orbital arcs with a slight real depth wave.
        for i in 0..<3{
            let a=Float(i)*2*Float.pi/3+0.24
            mesh.rings(V(0,0,0.002),[0.065,0.068,0.072],
                       [transparent,sfColor(0x9dd5f5,0.55),transparent],
                       from:a,to:a+0.83,steps:20,ellipse:SIMD2(1,1),depth:0.005)
        }
        return mesh
    }
    private static func phasePearl()->SFMesh {
        var mesh=SFMesh()
        let clear=sfColor(0x91f8e6,0)
        mesh.rings(.zero,[0,0.0046,0.009],
                   [sfColor(0xf6fff2,0.94),sfColor(0x9afbe7,0.72),clear],steps:24)
        return mesh
    }
    private static func forecast()->SFMesh {
        // Lavender hollow diamond. Four short open sides form a quieter
        // prediction reticle, with no solid center to hide the actual star.
        var mesh=SFMesh()
        let corners=[V(0,0.0315,0),V(0.0315,0,0),V(0,-0.0315,0),V(-0.0315,0,0)]
        for i in 0..<4 {
            let a=corners[i],b=corners[(i+1)%4],c=corners[(i+3)%4]
            let deep=sfColor(0x392a57,0.66),light=sfColor(0xeac4f5,0.74)
            mesh.stroke(a+(b-a)*0.34,a,0.0039,deep)
            mesh.stroke(a,a+(c-a)*0.34,0.0039,deep)
            mesh.stroke(a+(b-a)*0.34,a,0.0020,light)
            mesh.stroke(a,a+(c-a)*0.34,0.0020,light)
        }
        return mesh
    }
    private static func star()->SFMesh {
        var mesh=SFMesh()
        let clear=sfColor(0xffc77b,0)
        mesh.rings(V(0,0,-0.002),[0,0.012,0.027,0.043,0.052],
                   [sfColor(0xffefc6,0.55),sfColor(0xffda91,0.31),sfColor(0xffbf76,0.22),
                    sfColor(0xffb378,0.065),clear],steps:52)
        mesh.flare(V(0,0,0.001),0.034,0.040,0.28,0,sfColor(0x59364c,0.98),sfColor(0x74434c,0.75))
        mesh.flare(V(0,0,0.002),0.031,0.0365,0.26,0,sfColor(0xfffff5),sfColor(0xffdaa0))
        mesh.flare(V(0,0,0.003),0.012,0.015,0.45,Float.pi/4,sfColor(0xffffff),sfColor(0xfff5cd,0.96))
        return mesh
    }
    private static func success()->SFMesh {
        var mesh=SFMesh()
        let clear=sfColor(0xffe6ad,0)
        mesh.rings(.zero,[0.064,0.070,0.075,0.082],
                   [clear,sfColor(0xffdda0,0.56),sfColor(0xdefef1,0.78),clear],steps:64)
        for i in 0..<4 {
            let angle=Float(i)*Float.pi/2+0.42,r:Float=0.080
            let p=V(cos(angle)*r,sin(angle)*r,0.004)
            mesh.flare(p,0.009,0.012,0.33,angle,sfColor(0xfff3be,0.86),sfColor(0xffd598,0.41))
        }
        return mesh
    }
}
