import Cocoa
import SceneKit
import simd

// The two articulated spars of each wing sit behind the back-scabbard.
// Each primary and secondary has a shaft, two concave vanes, angled barbs,
// a swept luminous rim and inlaid points. Vertices are in metres.
private typealias WC=SIMD4<Float>
private func wingColor(_ hex:Int,_ alpha:Float=1)->WC {
    func linear(_ c:Int)->Float {pow(Float(c & 255)/255,2.2)}
    return WC(linear(hex>>16),linear(hex>>8),linear(hex),alpha)
}
private func wingBlend(_ x:WC,_ y:WC,_ s:Float)->WC {x+(y-x)*limit(s,0,1)}
private func wingZ(_ a:Float)->simd_quatf {simd_quatf(angle:a,axis:V(0,0,1))}
private func wingY(_ a:Float)->simd_quatf {simd_quatf(angle:a,axis:V(0,1,0))}
private func wingX(_ a:Float)->simd_quatf {simd_quatf(angle:a,axis:V(1,0,0))}
private struct WingMesh {
    var xyz=[SCNVector3](),color=[WC](),faces=[Int32]()
    mutating func strip(_ n:Int,_ f:(Int,Float)->(V,V,WC,WC)){
        let off=Int32(xyz.count)
        for k in 0...n {
            let (p,q,c,d)=f(k,Float(k)/Float(n))
            xyz.append(SCNVector3(p));xyz.append(SCNVector3(q))
            color.append(c);color.append(d)
            if k>0 {
                let i=off+2*Int32(k)
                faces += [i-2,i-1,i,i,i-1,i+1]
            }
        }
    }
    mutating func kite(_ p:V,_ h:Float,_ w:Float,_ c:WC,_ a:Float=0){
        let long=V(cos(a),sin(a),0)*h,short=V(-sin(a),cos(a),0)*w
        let i=Int32(xyz.count)
        for v in [p-long,p-short,p+long,p+short] {xyz.append(SCNVector3(v));color.append(c)}
        faces += [i,i+1,i+2,i,i+2,i+3]
    }
    func geometry(_ m:SCNMaterial)->SCNGeometry {
        let bytes=color.withUnsafeBytes{Data($0)}
        let colors=SCNGeometrySource(data:bytes,semantic:.color,vectorCount:color.count,usesFloatComponents:true,componentsPerVector:4,bytesPerComponent:4,dataOffset:0,dataStride:16)
        let g=SCNGeometry(sources:[SCNGeometrySource(vertices:xyz),colors],elements:[SCNGeometryElement(indices:faces,primitiveType:.triangles)])
        g.materials=[m];return g
    }
    static func quill(_ length:Float,_ width:Float,_ variety:Int,_ colorway:Int,_ material:SCNMaterial)->SCNGeometry {
        var mesh=WingMesh()
        let salt=Float(variety)*1.91
        let upper=wingColor(0x8285cd,0.92),ink=wingColor(0x120f2b,0.97)
        let deep=wingColor(0x2a2f6b,0.88),blue=wingColor(0x56efff,0.97)
        let rose=wingColor(0xfd78cb,0.96),pale=wingColor(0xf2f1ff,0.96)
        let tint=wingBlend(rose,blue,Float(colorway)/9)
        let glint=wingBlend(tint,pale,0.59)
        let curve:Float=Float(variety%3)*0.011+0.040
        func loc(_ s:Float,_ u:Float,_ height:Float)->V {
            let t=limit(s,0,1)
            let arch=sin(pi*t)
            let w=width*(0.019+pow(max(0,arch),0.64))*(1.12-0.24*t)
            let notch=0.965+0.035*sin(t*144+salt)
            let dy=w*(u>0 ? 0.83:1.14)*u*(abs(u)>0.975 ? notch:1)
            let y=length*(-curve*arch+0.025*sin(pi*t*2)*t)+dy
            let z=0.061*length*arch+0.014*arch*(1-abs(u))-dy*0.14+height
            return V(length*t,y,z)
        }
        let segments=38
        for side:Float in [-1,1] {
            for (u,v) in [(Float(0),Float(0.17)),(0.17,0.79),(0.79,1.0)] {
                mesh.strip(segments){ _,s in
                    func shade(_ x:Float)->WC{
                        let from=wingBlend(ink,deep,0.25+0.6*x)
                        var c=wingBlend(from,upper,(side>0 ? 0.30:0.05)+0.21*sin(s*3.14159))
                        if x<0.16 {c=wingBlend(c,ink,0.52)}
                        if x>0.7 {c=wingBlend(c,tint,side>0 ? 0.24:0.095)}
                        if x>0.95 {c=wingBlend(c,ink,0.44)}
                        c=wingBlend(c,tint,pow(s,4)*0.72)
                        c.w=0.84+0.13*(1-s)
                        return c
                    }
                    return (loc(s,u*side,0),loc(s,v*side,0),shade(u),shade(v))
                }
            }
            mesh.strip(segments){ _,s in
                let light=wingBlend(tint,glint,0.19+0.66*pow(s,5))
                let base=loc(s,side*0.98,0.001)
                let thin:Float=side>0 ? 0.00155:0.00082
                return (base-V(0,thin,0),base+V(0,thin,0),light,light)
            }
            // Individual barbs etched at a shallow angle into the glass.
            for j in 0..<23 {
                let t=Float(j)/27+0.046
                let end=min(0.986,t+0.089+0.024*cos(salt+t*6))
                mesh.strip(3){_,s in
                    let p=loc(t+(end-t)*s,side*(0.09+0.88*s),0.002)
                    let c=wingBlend(upper,tint,s)
                    let a:Float=j%4==0 ? 0.69:0.28
                    let line=WC(c.x,c.y,c.z,a)
                    return(p,p+V(0,j%4==0 ? 0.00165:0.00085,0),line,line)
                }
            }
        }
        mesh.strip(segments){_,s in
            let p=loc(s,0,0.0025)
            let tangent=V(0,0.0014+0.0037*(1-s),0)
            return(p-tangent,p+tangent,wingBlend(ink,tint,s),wingBlend(upper,pale,s))
        }
        mesh.strip(19){_,s in
            let p=loc(0.13+s*0.85,0,0.003)
            return(p,p+V(0,0.0015,0),tint,glint)
        }
        for j in 0..<(length>0.48 ? 14:7) {
            let k=Float(j)
            let u=sin(salt+8.02*k)*0.83
            let p=loc(0.21+0.70*abs(sin(salt*1.3+16.21*k)),u,0.003)
            let d:Float=j%5==0 ? 0.0042:0.0018
            mesh.kite(p,d,d*0.6,j%3==0 ? glint:pale)
            if j%5==0 {mesh.kite(p,d*2.15,d*0.32,glint,pi*0.5)}
        }
        return mesh.geometry(material)
    }
    static func armour(_ length:Float,_ w:Float,_ m:SCNMaterial)->SCNGeometry {
        var mesh=WingMesh()
        let dark=wingColor(0x141528),gray=wingColor(0x434866),lit=wingColor(0xd6d6f0),pink=wingColor(0xff83c5)
        for j in 0..<8{
            let a=Float(j)*pi/4,b=Float(j+1)*pi/4
            let lights=[gray,lit,gray,dark,gray,lit,gray,dark]
            mesh.strip(10){_,u in
                let r=w*(0.56+0.42*sin(u*pi))
                let p=V(length*u,0.006*sin(u*pi),0)
                let c=lights[j]
                return (p+V(0,r*cos(a),r*sin(a)),p+V(0,r*cos(b),r*sin(b)),c,c)
            }
        }
        for sign:Float in [-1,1] {
            for j in 0..<3 {
                mesh.strip(4){_,u in
                    let s=0.12+0.263*Float(j)+u*0.225
                    let p=V(s*length,0.008*sin(s*pi),sign*w)
                    return (p,p+V(0,w*0.17,0),pink,lit)
                }
            }
        }
        return mesh.geometry(m)
    }
}
private final class WingSide {
    let root=N(),arm=N(),elbow=N(),wrist=N()
    var fittings=[N]()
    var primary=[N](),secondary=[N](),covert=[N]()
    var opening:Float=0.34,velocity:Float=0,flap:Float=0,flapV:Float=0
    var signedLoad:Float=0
    let sign:Float
    init(_ torso:N,_ sign:Float,_ metal:SCNMaterial,_ glass:SCNMaterial){
        self.sign=sign
        root.name=sign>0 ? "左翼":"右翼"
        torso.addChildNode(root)
        root.simdScale=V(sign,1,1);root.simdPosition=V(0.088*sign,0.042,-0.262)
        // Telescoping mount, rigid to the upper back, clear of the sheath.
        let mount=child(torso,V(0.108*sign,0.06,-0.19))
        rod(mount,V(0.02*sign,0.059,0.103),V(-0.02*sign,-0.018,-0.072),0.024,0x242735,0.033)
        rod(mount,V(0.014*sign,0.031,0.044),V(0,-0.012,-0.052),0.026,0x5b5c76,0.028)
        box(mount,V(0.015*sign,0.032,0.074),V(0.064,0.124,0.036),0x25263a,0.011)
        fittings.append(mount)
        root.addChildNode(arm);arm.addChildNode(elbow);elbow.addChildNode(wrist)
        elbow.simdPosition=V(0.204,0,0)
        wrist.simdPosition=V(0.288,0,0)
        arm.geometry=WingMesh.armour(0.204,0.032,metal)
        elbow.geometry=WingMesh.armour(0.288,0.026,metal)
        for (k,n) in [arm,elbow,wrist].enumerated(){
            let d:Float = k==0 ? 0.042:k==1 ? 0.039:0.034
            let disk=SCNCylinder(radius:G(d),height:G(d*1.34));disk.radialSegmentCount=16
            let hub=child(n,V.zero,disk,0x252438)
            hub.simdOrientation=wingX(pi/2)
            for s:Float in [-1,1] {
                let p=V(0,0,s*d*0.71)
                let edge=ring(n,p,d*0.79,0.0037,0xb8b7da);edge.simdOrientation=wingX(pi/2)
                let core=orb(n,p,V(d*0.49,d*0.49,0.0038),0xf799ca)
                emissive(core,k==1 ? 0xb9faff:0xff91c4,0.90)
            }
        }
        for j in 0..<10 {
            let t=Float(j)/9
            let length:Float=0.776-0.195*t+0.022*sin(Float(j)*1.83)
            let g=WingMesh.quill(length,0.062-0.009*t,j,j,glass)
            let n=N(geometry:g);n.name="主羽 "+String(j+1)
            n.simdPosition=V(-0.045*t,-0.012*t,0.005*Float(j)-0.058)
            n.renderingOrder=16+j
            wrist.addChildNode(n);primary.append(n)
        }
        for j in 0..<8 {
            let u=Float(j)/7
            let g=WingMesh.quill(0.505-0.144*u,0.045,j+12,9-j/2,glass)
            let n=N(geometry:g);n.name="次羽 "+String(j+1)
            n.simdPosition=V(0.269-0.243*u,-0.003,0.001+0.0028*Float(j))
            n.renderingOrder=30+j
            elbow.addChildNode(n);secondary.append(n)
        }
        for j in 0..<7 {
            let t=Float(j)/6
            let g=WingMesh.quill(0.405-0.129*t,0.047-0.01*t,20+j,j+1,glass)
            let n=N(geometry:g);n.name="覆羽 "+String(j+1)
            n.simdPosition=V(0.024-0.087*t,0.011-0.013*t,0.046+0.002*Float(j))
            n.renderingOrder=40+j
            wrist.addChildNode(n);covert.append(n)
        }
    }
    func pose(_ f:Frame,_ wanted:Float,_ force:Float,_ neural:Float) {
        let dt=limit(f.dt,1/240,1/18)
        // Exact critically damped driven hinges, with slower distal response.
        func spring(_ p:inout Float,_ v:inout Float,_ goal:Float,_ omega:Float) {
            let e=exp(-omega*dt),delta=p-goal,j=v+omega*delta
            p=goal+(delta+j*dt)*e;v=(v-j*omega*dt)*e
        }
        spring(&opening,&velocity,wanted,10.8)
        spring(&flap,&flapV,limit(force,-1,1),22)
        let t=limit(opening,0,1),breath=0.018*f.breathing
        let sway=0.018*f.speed*sin(f.stride+(sign<0 ? pi:0))
        let flapBody=flap*(0.15+0.19*t)+breath+sway
        let yaw=0.14+0.29*(1-t)+0.16*flapBody-0.09*neural
        root.simdOrientation=wingY(sign*yaw)*wingX(0.055+0.024*f.breathing)
        let a=(-0.86+0.82*t)+0.42*flapBody
        let b=(1.305-0.51*t)+0.21*flapBody
        arm.simdOrientation=wingZ(a)
        elbow.simdOrientation=wingZ(b-a)
        wrist.simdOrientation=wingZ(-b)
        let range=0.68+0.98*t
        let start=(-1.051+1.465*t)+min(0.053,0.76*flapBody)
        for (j,n) in primary.enumerated() {
            let u=Float(j)/9
            let trail=0.009*flapV*u+0.008*velocity*(0.3+u)
            let q=start-u*range-trail
            n.simdOrientation=wingZ(q)*wingY(0.075+0.095*u+0.11*flap)
        }
        for (j,n) in secondary.enumerated(){
            let u=Float(j)/7
            let q=(-1.225+0.21*t)-0.58*u+0.27*flapBody
            n.simdOrientation=wingZ(q-b)*wingY(0.15+0.059*u)
        }
        for (j,n) in covert.enumerated(){
            let u=Float(j)/6
            n.simdOrientation=wingZ(start+0.078-u*range*0.92)*wingY(0.049+0.087*u)
        }
        signedLoad=limit(velocity*0.12+flapV*0.048,-1,1)
    }
}

final class StarWings {
    private let sides:[WingSide]
    private(set) var extensionLeft:Float=0,extensionRight:Float=0
    private(set) var sensoryLeft:Float=0,sensoryRight:Float=0
    private var mode:[Float?]=[nil,nil]
    var automatic:Bool {mode[0]==nil && mode[1]==nil}
    var pins:[Float?] {mode}
    var hidden=false {didSet {for s in sides{s.root.isHidden=hidden;for m in s.fittings {m.isHidden=hidden}}}}
    private var tucked:Float=0
    func retract(_ v:Float){
        guard tucked != v else{return}
        tucked=v
        for side in sides {
            let opacity=CGFloat(1-v)
            side.root.opacity=opacity
            for m in side.fittings {m.opacity=opacity}
        }
    }
    var roots:[N] {sides.map{$0.root}}
    init(_ avatar:Avatar) {
        func surface(_ name:String,_ clear:Bool)->SCNMaterial {
            let m=SCNMaterial()
            m.name=name;m.lightingModel = .constant
            m.isDoubleSided=true;m.diffuse.contents=NSColor.white
            m.blendMode = .alpha;m.writesToDepthBuffer = !clear
            m.transparencyMode = .aOne
            if clear {m.transparency=0.93}
            return m
        }
        let trim=surface("翼甲",false),glass=surface("星辉羽片",true)
        sides=[WingSide(avatar.torso,-1,trim,glass),WingSide(avatar.torso,1,trim,glass)]
    }
    func set(left:Float?,right:Float?) {mode=[right,left]}
    func pin(_ key:String,_ value:Float) {
        let v:Float?=abs(value)<0.01 ? nil:value>0 ? limit(value,0,1):0
        if key=="wings" || key=="lwing" {mode[1]=v}
        if key=="wings" || key=="rwing" {mode[0]=v}
    }
    func update(_ f:Frame,signalL:Float=0,signalR:Float=0,alert:Float=0,manual:Bool=false) {
        if hidden {return}
        let reflex=limit(max(f.alert,alert),0,1),rush=limit(f["jump"],0,1)
        for (i,s) in sides.enumerated() {
            let prefix=i==0 ? "r":"l"
            let neural=i==0 ? signalR:signalL
            let tension=limit(0.09*abs(f.dx)+0.11*f.work+0.16*f.talk+0.045*f.breathing,0,0.24)
            let idle:Float=0.54+tension+0.08*sin(f.t*0.63+0.25*s.sign)
            let fold=limit(f.speed*0.94+0.66*max(0,f["bend"])+0.53*max(0,f["squat"]),0,1)
            let natural=limit(idle+neural*0.24,0.025,1)
            var aim=mode[i] ?? natural
            if !manual || (abs(f["wings"])+abs(f[prefix+"wing"])<0.002) {aim*=1-0.81*fold}
            let beat=limit(f["flap"]+f[prefix+"flap"],-1,1)
            let demand=f["wings"]+f[prefix+"wing"]
            if abs(demand)>0.001 {aim=demand>0 ? max(aim,demand):min(aim,1+demand)}
            let dynamic=manual ? 0:reflex
            let lift=limit(max(rush,dynamic,abs(beat)),0,1)
            aim=limit(max(aim,lift*0.95)*(1-f.sleep),0,1)
            let turn=limit(s.sign*f.dx*neural,-1,1)*0.096
            let drive=beat+0.72*rush+dynamic*0.85+turn-0.092*s.signedLoad
            s.pose(f,aim,drive,neural)
        }
        extensionLeft=sides[1].opening;extensionRight=sides[0].opening
        sensoryLeft=abs(sides[1].signedLoad);sensoryRight=abs(sides[0].signedLoad)
    }
}
