import Cocoa
import SceneKit
import simd
typealias N=SCNNode
let pink=0xff87ac,hair=0xf374a3,darkHair=0xbb426f,lightHair=0xffbacc,skin=0xffd8c5,jacket=0x27293d,trim=0x535574,boot=0x141623,metal=0xa4b2c8,blue=0x43f8ff,hot=0xff3084
private let surfaceLock=NSLock()
private var surfaces=[Int:SCNMaterial]()
func mat(_ color:Int)->SCNMaterial {
    surfaceLock.lock();defer{surfaceLock.unlock()}
    if let m=surfaces[color] {return m}
    let m=SCNMaterial();m.diffuse.contents=rgb(color)
    m.lightingModel = .blinn
    m.specular.contents=rgb([metal,trim].contains(color) ? 0x9999aa:0x292433)
    m.shininess=0.44;m.isDoubleSided=true
    if [blue,hot,0xffffff].contains(color){m.emission.contents=rgb(color);m.specular.contents=C.black}
    surfaces[color]=m
    return m
}
@discardableResult func child(_ p:N,_ at:V = .zero,_ shape:SCNGeometry?=nil,_ color:Int=0)->N {
    let n=N(geometry:shape);n.simdPosition=at;p.addChildNode(n)
    if let s=shape{s.firstMaterial=mat(color)}
    return n
}
@discardableResult func orb(_ p:N,_ a:V,_ size:V,_ c:Int)->N{
    let g=SCNSphere(radius:1);g.segmentCount=20
    let n=child(p,a,g,c);n.simdScale=size;return n
}
@discardableResult func box(_ p:N,_ a:V,_ size:V,_ c:Int,_ r:CGFloat=0.004)->N {
    let g=SCNBox(width:G(size.x),height:G(size.y),length:G(size.z),chamferRadius:r)
    g.chamferSegmentCount=2;return child(p,a,g,c)
}
func segment(_ node:N,_ a:V,_ b:V,_ ref:Float=1){
    let v=b-a;node.simdPosition=a
    node.simdOrientation=simd_quatf(from:V(0,1,0),to:simd_normalize(v))
    node.simdScale.y=simd_length(v)/ref
}
@discardableResult func rod(_ p:N,_ a:V,_ b:V,_ r:Float,_ color:Int,_ end:Float?=nil)->N {
    let g=SCNCone(topRadius:G(end ?? r),bottomRadius:G(r),height:1);g.radialSegmentCount=10
    let n=child(p,.zero,g,color);n.simdPosition=(a+b)*0.5;n.simdOrientation=simd_quatf(from:V(0,1,0),to:simd_normalize(b-a));n.simdScale.y=simd_length(b-a);return n
}
// Elliptical cross sections, stored as center, width and depth radii.
typealias Ring=(Float,Float,Float,Float,Float)
@discardableResult func shell(_ p:N,_ rows:[Ring],_ color:Int,_ sides:Int=20)->N {
    var v=[SCNVector3](),norm=[SCNVector3](),idx=[Int32]()
    for (i,r) in rows.enumerated(){
        for j in 0..<sides {
            let a=Float(j)*2*pi/Float(sides),x=sin(a),z=cos(a)
            v.append(SCNVector3(V(r.0+r.3*x,r.1,r.2+r.4*z)))
            let a1=rows[max(i-1,0)],a2=rows[min(i+1,rows.count-1)]
            let dy=V(a2.0-a1.0+x*(a2.3-a1.3),a2.1-a1.1,a2.2-a1.2+z*(a2.4-a1.4))
            let normal=simd_normalize(simd_cross(V(z*r.3,0,-x*r.4),dy))
            norm.append(SCNVector3(normal))
            if i>0 {
                let a=Int32((i-1)*sides+j),b=Int32((i-1)*sides+(j+1)%sides),c=a+Int32(sides),d=b+Int32(sides)
                idx += [a,b,c,b,d,c]
            }
        }
    }
    let g=SCNGeometry(sources:[SCNGeometrySource(vertices:v),SCNGeometrySource(normals:norm)],elements:[SCNGeometryElement(indices:idx,primitiveType:.triangles)])
    return child(p,.zero,g,color)
}
func profile(_ p:N,_ rs:[(Float,Float,Float)],_ c:Int)->N {
    shell(p,rs.map{(0,$0.0,0,$0.1,$0.2)},c)
}
func ring(_ p:N,_ pos:V,_ r:Float,_ tube:Float,_ color:Int)->N{
    let t=SCNTorus(ringRadius:G(r),pipeRadius:G(tube));t.ringSegmentCount=32;t.pipeSegmentCount=6
    return child(p,pos,t,color)
}
func light(_ root:N,_ pos:V,_ color:Int,_ brightness:G){
    let n=child(root,pos),l=SCNLight();n.light=l;l.color=rgb(color);l.intensity=brightness
    l.type = pos == .zero ? .ambient:.directional
    if pos != .zero {n.look(at:SCNVector3(0,1,0))}
}
final class Avatar {
    let scene=SCNScene(),pose=N(),map=BodyMap(),flesh=N()
    // Contact solvers index the anatomical rig. Render-only facial bones
    // must never appear as indices in those shorter transform arrays.
    private(set) var contactSkin:(boneIndices:SCNGeometrySource,boneWeights:SCNGeometrySource)?
    let blade=N(),camera=N()
    var joints=[N](),hands=[HumanHand]()
    var hairAngle:Float=0,hairV:Float=0,lastYaw:Float=0
    var soleHeight:[Float]=[0,0]
    // A trial body may run offscreen while the desktop body moves. Mutable
    // filters and contact history belong to the specific skeleton.
    lazy var groundSensor=LowerFootContact(self)
    var armFilters=[ObjectIdentifier:UARotationFilter]()
    var vertebrae=[N]()
    var torso:N {self["T8"]}
    subscript(_ name:String)->N{joints[map[name]]}
    func rest(_ name:String)->V {map.bones[map[name]].origin}
    init(rehearsal:Bool=false){
        let root=scene.rootNode
        scene.background.contents=C.clear
        root.addChildNode(camera);camera.camera=SCNCamera()
        camera.camera!.usesOrthographicProjection=true
        camera.camera!.zNear=0.05;camera.camera!.zFar=20
        focus(false)
        light(root,.zero,0xfff4ff,690)
        light(root,V(-2.1,4,4),0xfff6ee,430)
        light(root,V(3,2,-1.8),0x96bdff,680)
        light(root,V(-3.5,2.3,-2.6),0xff82b0,590)
        root.addChildNode(pose)
        for b in map.bones{
            let n=N()
            n.name=b.name
            let parent=b.parent>=0 ? joints[b.parent]:pose
            let parentOrigin=b.parent>=0 ? map.bones[b.parent].origin:V.zero
            n.simdPosition=b.origin-parentOrigin
            parent.addChildNode(n);joints.append(n)
        }
        vertebrae=BodyMap.spineNames.map{self[$0]}
        model(textured:!rehearsal)
        if !rehearsal {installOralCavity()}
        for (i,p) in BodyMap.prefixes.enumerated(){
            let hand=HumanHand(side:i==0 ? -1:1,surfaces:!rehearsal)
            hands.append(hand);self[p+"wrist"].addChildNode(hand.root)
        }
        if !rehearsal {gear()}
    }
    /// A trial never has a renderer to drain deferred SceneKit transactions.
    /// Detach inverse bindings and the graph at the end of a rehearsal.
    func retireTrial(){
        contactSkin=nil;flesh.skinner?.skeleton=nil;flesh.skinner=nil;flesh.geometry=nil
        flesh.removeFromParentNode()
        for hand in hands {hand.root.removeFromParentNode()}
        for node in scene.rootNode.childNodes {node.removeFromParentNode()}
        SCNTransaction.flush()
    }
    func focus(_ portrait:Bool){
        camera.camera?.orthographicScale=portrait ? 0.512:1.019
        camera.simdPosition=V(0,portrait ? 1.335:0.954,5)
        camera.simdOrientation=simd_quatf(angle:0,axis:V(0,1,0))
    }
    func model(textured:Bool=true){
        let dir=resourceURL.deletingLastPathComponent()
        guard let data=try? Data(contentsOf:dir.appendingPathComponent("Xingya.skin"),options:.mappedIfSafe)
        else{fatalError("Required avatar resources unavailable")}
        let header=data.prefix(16).withUnsafeBytes{Array($0.bindMemory(to:UInt32.self))}
        let n=Int(header[1]),count=Int(header[2])
        precondition(header[0]==783206 && Int(header[3])==joints.count && data.count==16+n*64+4*count)
        var off=16
        func source(_ semantic:SCNGeometrySource.Semantic,_ components:Int,_ stride:Int,_ bytes:Int=4)->SCNGeometrySource {
            defer{off+=stride*n}
            return SCNGeometrySource(data:data.subdata(in:off..<off+stride*n),semantic:semantic,vectorCount:n,usesFloatComponents:bytes==4,componentsPerVector:components,bytesPerComponent:bytes,dataOffset:0,dataStride:stride)
        }
        let points=source(.vertex,3,16),normals=source(.normal,3,16),uv=source(.texcoord,2,8)
        let bi=source(.boneIndices,4,8,2),bw=source(.boneWeights,4,16)
        let faces=SCNGeometryElement(data:data.subdata(in:off..<data.count),primitiveType:.triangles,primitiveCount:count/3,bytesPerIndex:4)
        let mesh=SCNGeometry(sources:[points,normals,uv],elements:[faces])
        let cloth=SCNMaterial()
        cloth.name="星芽 · 多视角实景纹理"
        if textured {
            guard let image=NSImage(contentsOf:dir.appendingPathComponent("Surface.png")) else{fatalError("Required avatar texture unavailable")}
            cloth.diffuse.contents=image
        }
        cloth.diffuse.mipFilter = .linear;cloth.diffuse.magnificationFilter = .linear
        cloth.diffuse.minificationFilter = .linear;cloth.diffuse.maxAnisotropy=8
        cloth.lightingModel = .blinn;cloth.isDoubleSided=true
        cloth.specular.contents=rgb(0x242128);cloth.shininess=0.22
        cloth.locksAmbientWithDiffuse=true
        mesh.materials=[cloth]
        flesh.geometry=mesh;flesh.name="衣装与皮肤"
        let inverses=joints.map{NSValue(scnMatrix4:SCNMatrix4Invert($0.worldTransform))}
        let skin=SCNSkinner(baseGeometry:mesh,bones:joints,boneInverseBindTransforms:inverses,boneWeights:bw,boneIndices:bi)
        contactSkin=(bi,bw)
        skin.skeleton=joints[0];flesh.skinner=skin
        pose.addChildNode(flesh)
    }
    func gear(){
        torso.addChildNode(blade);blade.name="归鞘"
        blade.simdPosition=V(0.023,-0.092,-0.213);blade.simdEulerAngles=V(0.01,0.06,0.467)
        installBlade(on:blade)
        cosmos()
    }
}
