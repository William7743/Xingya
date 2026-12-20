import SceneKit
import simd

/// Experimental fitted 3D globes, iris caps and morphing upper/lower lids.
/// Original atlas is sampled directly; no bitmap is created or modified.
final class EyeGlobeStudy {
    private struct Sample {let p:V,uv:SIMD2<Float>}
    private unowned let avatar:Avatar
    private let hybrid:Bool,faceMaterial:SCNMaterial
    private var globes=[N](),lids=[SCNMorpher]()
    private var lidNodes=[N](),uvCentres=[SIMD2<Float>]()
    private var savedModifier=[SCNShaderModifierEntryPoint:String](),active=true
    private var angles=[SIMD2<Float>](repeating:.zero,count:2),started=false,lastClock:Float=0
    private let radius:Float=0.016,depth:Float=0.0092
    private var source=[Sample]()
    private var triangles=[(Sample,Sample,Sample)]()
    private var centres=[V]()
    init?(_ avatar:Avatar,hybrid:Bool=true){
        guard avatar["head"].childNode(withName:"eye-globe--1",recursively:false)==nil,
              let mesh=avatar.flesh.geometry,let material=mesh.firstMaterial,
              let points=mesh.sources(for:.vertex).first,let tex=mesh.sources(for:.texcoord).first,
              material.shaderModifiers==nil else{return nil}
        self.avatar=avatar;self.hybrid=hybrid;faceMaterial=material
        var all=[Sample]()
        all.reserveCapacity(points.vectorCount)
        points.data.withUnsafeBytes {pp in tex.data.withUnsafeBytes {tt in
            for i in 0..<points.vectorCount {
                let o=points.dataOffset+i*points.dataStride,t=tex.dataOffset+i*tex.dataStride
                let p=V(pp.loadUnaligned(fromByteOffset:o,as:Float.self),pp.loadUnaligned(fromByteOffset:o+4,as:Float.self),pp.loadUnaligned(fromByteOffset:o+8,as:Float.self))
                let uv=SIMD2<Float>(tt.loadUnaligned(fromByteOffset:t,as:Float.self),tt.loadUnaligned(fromByteOffset:t+4,as:Float.self))
                let y=1766-p.y*1000
                all.append(Sample(p:p,uv:uv))
                if y>136 && y<169 && abs(p.x)<0.058 && p.z>0.06 && uv.y<0.17 {source.append(Sample(p:p,uv:uv))}
            }
        }}
        let element=mesh.elements[0]
        element.data.withUnsafeBytes { data in
            for i in stride(from:0,to:element.primitiveCount*3,by:3) {
                let a=all[Int(data.loadUnaligned(fromByteOffset:i*4,as:UInt32.self))]
                let b=all[Int(data.loadUnaligned(fromByteOffset:(i+1)*4,as:UInt32.self))]
                let c=all[Int(data.loadUnaligned(fromByteOffset:(i+2)*4,as:UInt32.self))]
                let mid=(a.p+b.p+c.p)/3,y=1766-mid.y*1000
                if y>135 && y<170 && abs(mid.x)<0.060 && mid.z>0.060 && a.uv.y<0.17 {triangles.append((a,b,c))}
            }
        }
        guard source.count>64,triangles.count>64 else{return nil}
        let lidMaterial=material.copy() as! SCNMaterial
        lidMaterial.name="original atlas eyelids";lidMaterial.isDoubleSided=true
        let irisMaterial=material.copy() as! SCNMaterial
        irisMaterial.name="original iris atlas";irisMaterial.isDoubleSided=false
        var polygons=[[SIMD2<Float>]]()
        for side in [-1,1] {
            let x=Float(side)*31,referenceY:Float=151.8
            let sample=front(x,referenceY)
            uvCentres.append(sample.uv)
            let centre=V(x*0.001,(1766-referenceY)*0.001,sample.p.z-depth+0.00015)
            centres.append(centre)
            let globe=N();globe.name="eye-globe-\(side)"
            globe.simdPosition=centre-avatar.rest("head");avatar["head"].addChildNode(globe);globes.append(globe)
            let white=material.copy() as! SCNMaterial
            white.name="original eye texture on globe";white.isDoubleSided=false
            let sphere=globeGeometry(x,referenceY);sphere.firstMaterial=white
            globe.addChildNode(N(geometry:sphere))
            let iris=irisGeometry(x,referenceY);iris.firstMaterial=irisMaterial
            globe.addChildNode(N(geometry:iris))
            let (open,closed,polygon)=lidGeometry(x,referenceY,centre)
            open.firstMaterial=lidMaterial;closed.firstMaterial=lidMaterial
            let lidNode=N(geometry:open);lidNode.simdPosition = -avatar.rest("head")
            let morph=SCNMorpher();morph.targets=[closed];morph.calculationMode = .normalized
            lidNode.morpher=morph;avatar["head"].addChildNode(lidNode);lids.append(morph)
            lidNodes.append(lidNode)
            polygons.append(polygon)
        }
        // A material aperture keeps all original vertex/index buffers intact,
        // so 93-bone contact sampling remains valid. The hole is in 3D depth.
        func literal(_ p:SIMD2<Float>)->String{"float2(\(p.x),\(p.y))"}
        let a=polygons[0].map(literal).joined(separator:","),b=polygons[1].map(literal).joined(separator:",")
        material.shaderModifiers=[.surface:"""
        #pragma arguments
        float apertureR;
        float apertureL;
        #pragma body
        float2 eyeUV = _surface.diffuseTexcoord;
        if (eyeUV.x>0.100 && eyeUV.x<0.153 && eyeUV.y>0.093 && eyeUV.y<0.109) {
            float2 polygonR[32] = {\(a)};
            float2 polygonL[32] = {\(b)};
            bool right = eyeUV.x<0.1265;
            float amount = right ? apertureR:apertureL;
            float2 centre = right ? \(literal(uvCentres[0])):\(literal(uvCentres[1]));
            eyeUV = centre+(eyeUV-centre)/max(0.001,amount);
            bool inside = true;
            for (int i=0;i<32;i++) {
                float2 p = right ? polygonR[i]:polygonL[i];
                float2 q = right ? polygonR[(i+1)%32]:polygonL[(i+1)%32];
                inside = inside && ((q.x-p.x)*(eyeUV.y-p.y)-(q.y-p.y)*(eyeUV.x-p.x)>=0.00000002);
            }
            if (inside && amount>0.001) { discard_fragment(); }
        }
        """]
        material.setValue(Float(1),forKey:"apertureR");material.setValue(Float(1),forKey:"apertureL")
        savedModifier=material.shaderModifiers ?? [:]
        source.removeAll(keepingCapacity:false);triangles.removeAll(keepingCapacity:false)
    }
    private func front(_ x:Float,_ y:Float)->Sample {
        let target=SIMD2<Float>(x*0.001,(1766-y)*0.001)
        for (a,b,c) in triangles {
            let aa=SIMD2<Float>(a.p.x,a.p.y),bb=SIMD2<Float>(b.p.x,b.p.y),cc=SIMD2<Float>(c.p.x,c.p.y)
            let v0=bb-aa,v1=cc-aa,v2=target-aa
            let denominator=v0.x*v1.y-v1.x*v0.y
            if abs(denominator)<1e-12 {continue}
            let u=(v2.x*v1.y-v1.x*v2.y)/denominator,v=(v0.x*v2.y-v2.x*v0.y)/denominator
            if u >= -0.00001 && v >= -0.00001 && u+v<=1.00001 {
                return Sample(p:V(target.x,target.y,a.p.z+(b.p.z-a.p.z)*u+(c.p.z-a.p.z)*v),uv:a.uv+(b.uv-a.uv)*u+(c.uv-a.uv)*v)
            }
        }
        var nearest=[(Float,Sample)]()
        for p in source {
            let delta=SIMD2<Float>(p.p.x,p.p.y)-target,d=simd_length_squared(delta)
            if nearest.count<4 || d<nearest.last!.0 {nearest.append((d,p));nearest.sort{$0.0<$1.0};if nearest.count>4 {nearest.removeLast()}}
        }
        var z:Float=0,uv=SIMD2<Float>.zero,total:Float=0
        for (d,p) in nearest {let w=1/(d+0.00000004);z+=p.p.z*w;uv+=p.uv*w;total+=w}
        return Sample(p:V(target.x,target.y,z/total),uv:uv/total)
    }
    private func geometry(_ points:[V],_ uv:[SIMD2<Float>],_ indices:[Int32])->SCNGeometry {
        var normals=[V](repeating:.zero,count:points.count)
        for i in stride(from:0,to:indices.count,by:3) {
            let a=Int(indices[i]),b=Int(indices[i+1]),c=Int(indices[i+2])
            let n=simd_cross(points[b]-points[a],points[c]-points[a])
            normals[a]+=n;normals[b]+=n;normals[c]+=n
        }
        let n=normals.map{simd_length_squared($0)>1e-16 ? simd_normalize($0):V(0,0,1)}
        return SCNGeometry(sources:[SCNGeometrySource(vertices:points.map(SCNVector3.init)),SCNGeometrySource(normals:n.map(SCNVector3.init)),
            SCNGeometrySource(textureCoordinates:uv.map{CGPoint(x:CGFloat($0.x),y:CGFloat($0.y))})],elements:[SCNGeometryElement(indices:indices,primitiveType:.triangles)])
    }
    private func irisGeometry(_ x:Float,_ y:Float)->SCNGeometry {
        let count=48,rings=6
        var p=[V](),uv=[SIMD2<Float>](),idx=[Int32]()
        for r in 0...rings {
            let radius:Float=0.0058*Float(r)/Float(rings)
            for j in 0...count {
                let theta=Float(j)/Float(count)*2*Float.pi,dx=radius*cos(theta),dy=radius*sin(theta)
                let z=depth*sqrt(max(0,1-pow(dx/self.radius,2)-pow(dy/(self.radius*0.88),2)))+0.00006
                p.append(V(dx,dy,z));uv.append(front(x+dx*1000,y-dy*1000).uv)
                if r>0 && j>0 {let d=Int32(r*(count+1)+j),c=d-1,b=d-Int32(count+1),a=b-1;idx += [a,c,b,b,c,d]}
            }
        }
        return geometry(p,uv,idx)
    }
    private func globeGeometry(_ x:Float,_ y:Float)->SCNGeometry {
        let columns=40,rows=20
        var p=[V](),uv=[SIMD2<Float>](),indices=[Int32]()
        for r in 0...rows {
            let phi=Float(r)/Float(rows)*Float.pi-Float.pi/2
            for j in 0...columns {
                let theta=Float(j)/Float(columns)*2*Float.pi
                let dx=radius*cos(phi)*sin(theta),dy=radius*0.88*sin(phi),z=depth*cos(phi)*cos(theta)
                p.append(V(dx,dy,z));uv.append(front(x+dx*1000,y-dy*1000).uv)
                if r>0 && j>0 {let d=Int32(r*(columns+1)+j),c=d-1,b=d-Int32(columns+1),a=b-1;indices += [a,b,c,b,d,c]}
            }
        }
        return geometry(p,uv,indices)
    }
    private func lidGeometry(_ x:Float,_ y:Float,_ centre:V)->(SCNGeometry,SCNGeometry,[SIMD2<Float>]) {
        let count=32,rows=5,side:Float=x<0 ? -1:1
        var open=[V](),closed=[V](),uv=[SIMD2<Float>](),idx=[Int32](),polygon=[SIMD2<Float>]()
        for j in 0...count {
            let theta=Float(j)/Float(count)*2*Float.pi,c=cos(theta),s=sin(theta)
            let ox:Float=16*c,oy:Float=9*s-0.10*side*ox
            let ix:Float=13.6*c,iy:Float=5.5*s-0.10*side*ix
            let shutY:Float=2*abs(s)-0.10*side*ix+(s<0 ? 0.12:-0.12)*abs(s)
            let outer=front(x+ox,y+oy),inner=front(x+ix,y+iy)
            if j<count {polygon.append(outer.uv)}
            func sphere(_ dy:Float)->V {
                let dx=ix*0.001,dy = -dy*0.001
                let z=depth*sqrt(max(0.001,1-pow(dx/radius,2)-pow(dy/(radius*0.88),2)))+0.00012
                return centre+V(dx,dy,z)
            }
            let a=sphere(iy),b=sphere(shutY)
            for row in 0...rows {
                let t=Float(row)/Float(rows)
                open.append(outer.p+(a-outer.p)*t+V(0,0,0.00010))
                closed.append(outer.p+(b-outer.p)*t+V(0,0,0.00010))
                uv.append(outer.uv+(inner.uv-outer.uv)*t)
                if j>0 && row>0 {let d=Int32(j*(rows+1)+row),c=d-1,b=d-Int32(rows+1),a=b-1;idx += [a,b,c,b,d,c]}
            }
        }
        return (geometry(open,uv,idx),geometry(closed,uv,idx),polygon)
    }
    func update(_ f:Frame,worldTarget:V?=nil,enabled:Bool=true){
        if enabled != active {active=enabled;faceMaterial.shaderModifiers=enabled ? savedModifier:nil}
        guard enabled else {
            for node in globes+lidNodes {node.isHidden=true}
            started=false
            return
        }
        let dt=f.dt.isFinite ? limit(f.dt,0,0.05):0
        let reset = !started || f.t<lastClock-0.05 || f.dt>0.25
        let follow:Float=1-exp(-dt/0.025)
        lastClock=f.t;started=true
        func fade(_ value:Float,_ a:Float,_ b:Float)->Float{let u=limit((value-a)/(b-a),0,1);return u*u*(3-2*u)}
        func unit(_ value:Float)->Float{value.isFinite ? limit(value,0,1):0}
        for (i,prefix) in BodyMap.prefixes.enumerated(){
            let shut=max(unit(f.sleep),unit(f.blink),unit(f["eyes"]),unit(f[i==0 ? "rwink":"lwink"]))
            let amount:Float=hybrid ? 1-fade(shut,0.12,0.58):1
            faceMaterial.setValue(amount,forKey:i==0 ? "apertureR":"apertureL")
            globes[i].opacity=CGFloat(hybrid ? 1-fade(shut,0.24,0.62):1)
            globes[i].isHidden=hybrid && shut>=0.62
            lidNodes[i].opacity=CGFloat(hybrid ? 1-fade(shut,0.10,0.48):1)
            lidNodes[i].isHidden=hybrid && shut>=0.48
            var yaw=(f.eyeX.isFinite ? limit(f.eyeX,-0.9,0.9):0)*0.18,pitch=(f.eyeY.isFinite ? limit(f.eyeY,-0.8,0.8):0)*0.095
            if let target=worldTarget,target.x.isFinite && target.y.isFinite && target.z.isFinite {
                let local=avatar["head"].simdConvertPosition(target,from:nil)-(centres[i]-avatar.rest("head"))
                yaw=limit(atan2(local.x,local.z),-0.162,0.162)
                pitch=limit(atan2(local.y,hypot(local.x,local.z)),-0.076,0.076)
            }
            let requested=SIMD2<Float>(yaw,pitch)
            angles[i]=reset ? requested:angles[i]+(requested-angles[i])*follow
            globes[i].simdOrientation=simd_quatf(angle:angles[i].x,axis:V(0,1,0))*simd_quatf(angle:-angles[i].y,axis:V(1,0,0))
            lids[i].setWeight(CGFloat(shut),forTargetAt:0)
            for name in ["lid","eye"] {
                // The old eye skin must stay aligned with the new socket while
                // open. Restore its work offset as the old closed lids return.
                let adjust:V=hybrid ? V(0,-unit(f.work)*0.0011*(1-amount)-0.002*shut,0.0003*shut):.zero
                avatar[prefix+name].simdPosition=avatar.rest(prefix+name)-avatar.rest("head")+adjust
                avatar[prefix+name].simdScale=V(1,hybrid ? 1-(name=="lid" ? 0.91:0.90)*shut:1,1)
            }
        }
    }
}
