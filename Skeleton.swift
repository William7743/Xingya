import Cocoa
import SceneKit
import simd

private struct BoneMeshRecord:Decodable {
    let id:String,vertices:Int,triangles:Int
}
private struct BoneKey:Decodable {let id:String}
struct SkeletalLink:Decodable {
    let id:String,a:String,b:String,group:String,kind:String,type:String,name:String
}
private struct RawShape {
    var vertices:[V],faces:[UInt32]
}
private func vectorMix(_ a:V,_ b:V,_ f:Float)->V{a+(b-a)*f}
private func channel(_ y:Float,_ lo:Float,_ hi:Float)->Float{limit((y-lo)/(hi-lo),0,1)}
private struct Binding {
    let node:N
    let point:(V)->V
}
private struct DisplayBone {
    let node:N,center:V,radius:Float
}
private func longAxis(_ points:[V],_ outward:V)->(V,Float,Float,V){
    let mid=points.reduce(V.zero,+)/Float(points.count)
    var a=simd_normalize(outward)
    for _ in 0..<10{
        var sum=V.zero
        for v in points {let d=v-mid;sum+=d*simd_dot(d,a)}
        if simd_length_squared(sum)>0.0000000001 {a=simd_normalize(sum)}
    }
    if simd_dot(a,outward)<0{a = -a}
    let dots=points.map{simd_dot($0-mid,a)}
    return (mid,dots.min()!,dots.max()!,a)
}
// Retarget individual BodyParts3D surfaces into Xingya's rest coordinates.
// CC BY-SA 2.1 Japan osteology meshes remain distinct from the outer character.
final class SkeletonDisplay {
    private unowned let person:Avatar
    private var objects=[String:DisplayBone](),handSurfaces=[N]()
    private var shown=0,selected=[String](),focusCenter=V(0,0.954,5)
    private var ordinary=SCNMaterial(),chosen=SCNMaterial(),secondary=SCNMaterial()
    private(set) var boneIDs=Set<String>(),teeth=Set<String>()
    private(set) var relations=[SkeletalLink](),groups=[String:[SkeletalLink]]()
    private(set) var loaded=false
    private var breathing=[(N,Float)](),kneeCaps=[(N,N)]()
    private var cosmos:N?{person.scene.rootNode.childNode(withName:"银河",recursively:false)}
    private weak var skin:SCNMaterial?
    private var requested=0
    var count:Int {objects.count}
    func element(_ id:String)->N? {objects[id]?.node}
    init(_ avatar:Avatar){
        person=avatar
        ordinary.diffuse.contents=rgb(0xd6e4f9);ordinary.specular.contents=rgb(0x7988a7)
        ordinary.emission.contents=rgb(0x1e2b38);ordinary.lightingModel = .blinn;ordinary.shininess=0.22
        chosen.diffuse.contents=rgb(0xff92bc);chosen.emission.contents=rgb(0x87365f)
        secondary.diffuse.contents=rgb(0x8ce9ee);secondary.emission.contents=rgb(0x195d68)
        for m in [ordinary,chosen,secondary]{m.isDoubleSided=true;m.locksAmbientWithDiffuse=true}
        for m in [chosen,secondary]{m.readsFromDepthBuffer=false;m.writesToDepthBuffer=true}
        let dir=resourceURL.deletingLastPathComponent()
        func read<T:Decodable>(_ p:String,_ type:T.Type)throws->T{
            let data=try Data(contentsOf:dir.appendingPathComponent(p))
            return try JSONDecoder().decode(type,from:data)
        }
        skin=person.flesh.geometry?.firstMaterial
        for hand in person.hands{
            hand.root.enumerateChildNodes{ n,_ in if n.geometry != nil {self.handSurfaces.append(n)} }
        }
        do{
            boneIDs=Set(try read("Atlas/bones.json",[BoneKey].self).map{$0.id})
            teeth=Set(try read("Atlas/teeth.json",[BoneKey].self).map{$0.id})
            relations=try read("Atlas/joints.json",[SkeletalLink].self)
            let links=relations.filter{boneIDs.contains($0.a) && boneIDs.contains($0.b)}
            groups=Dictionary(grouping:links,by:{$0.group})
            var shapes=[String:RawShape]()
            for (index,bin) in [("meshes","bones"),("Extras/meshes","Extras/bones"),("Extras/sacrum","Extras/sacrum")] {
                let records=try read("Osteology/"+index+".json",[BoneMeshRecord].self)
                let bytes=try Data(contentsOf:dir.appendingPathComponent("Osteology/"+bin+".mesh"),options:.mappedIfSafe)
                guard records.reduce(0,{$0+($1.vertices+$1.triangles)*12})==bytes.count else{return}
                bytes.withUnsafeBytes{ raw in
                    let fs=raw.bindMemory(to:Float.self),isrc=raw.bindMemory(to:UInt32.self)
                    var off=0
                    for m in records {
                        var vertices=[V]()
                        vertices.reserveCapacity(m.vertices)
                        for _ in 0..<m.vertices {
                            vertices.append(V(fs[off],fs[off+1],fs[off+2]));off+=3
                        }
                        let end=off+3*m.triangles,idx=Array(isrc[off..<end])
                        if idx.allSatisfy({$0<UInt32(vertices.count)}) {shapes[m.id]=RawShape(vertices:vertices,faces:idx)}
                        off=end
                    }
                }
            }
            guard boneIDs.count==206,teeth.count==32,groups.count==352,Set(shapes.keys)==boneIDs.union(teeth) else{return}
            for id in shapes.keys.sorted(){if let s=shapes[id]{attach(id,s)}}
            loaded=objects.count==238 && relations.allSatisfy{objects[$0.a] != nil && objects[$0.b] != nil}
        }catch{NSLog("Anatomy resources unavailable: %@",error.localizedDescription)}
    }
    private func fingerBinding(_ id:String,_ p:String,_ points:[V],_ side:Float)->Binding?{
        guard let digit=id.last?.wholeNumberValue,digit>0,digit<=5 else{return nil}
        let k=digit-1
        let finger=["thumb","index","middle","ring","little"][k]
        let hand=person.hands[side>0 ? 1:0]
        let parts=k==0 ? ["cmc","mcp","ip"]:["mcp","pip","dip"]
        let names=parts.map{p+finger+"."+$0}
        let lengths:[[Float]]=[[0.027,0.022,0.019],[0.037,0.025,0.021],[0.041,0.028,0.022],[0.038,0.026,0.021],[0.029,0.021,0.018]]
        let bone:N
        let destination:V
        var start=V.zero
        if id.hasPrefix("metacarpal") && k>0 {
            bone=person[p+"wrist"]
            start=V(hand.joints[names[0]]!.simdPosition.x*0.62,-0.021,0)
            destination=hand.joints[names[0]]!.simdPosition-start
        }else{
            let j:Int
            if id.hasPrefix("metacarpal"){j=0}
            else if id.contains("proximal"){j=k==0 ? 1:0}
            else if id.contains("middle"){j=1}
            else {j=2}
            bone=hand.joints[names[j]]!
            destination=V(0,-lengths[k][j],0)
        }
        return fit(points,bone,from:start,to:start+destination,direction:V(k==0 ? 0.48*side:0.11*side,-0.80,0.37),width:0.71)
    }
    private func fit(_ points:[V],_ bone:N,from begin:V,to finish:V,direction:V,width:Float)->Binding{
        let (center,lo,hi,source)=longAxis(points,direction)
        let axis=finish-begin
        let q=simd_quatf(from:source,to:simd_normalize(axis))
        return Binding(node:bone,point:{p in
            let delta=p-center,proj=simd_dot(delta,source)
            return begin+axis*((proj-lo)/(hi-lo))+q.act((delta-proj*source)*width)
        })
    }
    private func binding(_ full:String,_ points:[V])->Binding{
        let p=full.hasPrefix("L.") ? "L.":full.hasPrefix("R.") ? "R.":""
        let id=String(full.dropFirst(p.count)),s:Float=p=="R." ? -1:1
        func under(_ driver:String,_ transform:@escaping(V)->V)->Binding {
            let origin=person.rest(driver)
            return Binding(node:person[driver],point:{transform($0)-origin})
        }
        func axial(_ v:V)->V{
            let y=v.y
            let height:Float
            if y<1.10 {height=1.018+0.694*(y-0.854)}
            else if y<1.435 {height=1.1887+0.748*(y-1.10)}
            else {height=1.4393+1.016*(y-1.435)}
            let z=0.018+0.020*channel(y,1.345,1.43)-0.018*channel(y,1.46,1.54)
            return V(v.x*(0.96-0.036*channel(y,1.435,1.55)),height,v.z*0.945+z)
        }
        if id.hasPrefix("hand_") || id.hasPrefix("metacarpal"){
            return fingerBinding(id,p,points,s)!
        }
        if id.hasPrefix("foot_") || id.hasPrefix("metatarsal") {
            let digit=id.last!.wholeNumberValue!-1
            let name=p+BodyMap.toeNames[digit]+"."
            let root=person.rest(name+"1")
            if id.hasPrefix("metatarsal"){
                let base=person.rest(p+"subtalar")
                let begin=V(s*(0.15+BodyMap.footX[digit]*0.00072),0.097,0.046)
                return fit(points,person[p+"subtalar"],from:begin-base,to:root-base,direction:V(0,-0.22,1),width:0.92)
            }
            let n=BodyMap.toeCount(digit)
            let seg=id.contains("proximal") ? 1:id.contains("middle") ? 2:n
            let length=BodyMap.toeLength[digit]*0.001/Float(n)
            return fit(points,person[name+String(seg)],from:.zero,to:V(0,0,length),direction:V(0,0,1),width:0.92)
        }
        if ["femur","patella","tibia","fibula"].contains(id) {
            let part=id=="femur" || id=="patella" ? "hip":"knee"
            return under(p+part){v in
                let top=v.y>=0.418
                let f=top ? ((0.854-v.y)/0.436):((0.418-v.y)/0.354)
                let start=top ? V(0.086*s,1.018,0):V(0.120*s,0.620,0.027)
                let end=top ? V(0.120*s,0.620,0.027):V(0.15*s,0.156,0)
                let center=vectorMix(start,end,f)
                let srcX:Float=top ? 0.087-0.007*f:0.080+0.002*f
                let srcZ:Float=top ? -0.033-0.011*f:-0.044-0.006*f
                return center+V((v.x-s*srcX)*0.82,0,(v.z-srcZ)*0.91)
            }
        }
        if id=="hip" || id=="sacrum" || id=="coccyx" {return under("pelvis",axial)}
        if ["talus","calcaneus","navicular","cuboid","medial_cuneiform","intermediate_cuneiform","lateral_cuneiform"].contains(id) {
            return under(p+(id=="talus" ? "ankle":"subtalar")){v in
                V(0.15*s+(v.x-0.086*s)*0.91,0.056+1.47*v.y,0.046+v.z)
            }
        }
        if id=="humerus" || id=="radius" || id=="ulna" {
            let joint=id=="humerus" ? "shoulder":id=="radius" ? "radius":"elbow"
            return under(p+joint){v in
                let high=v.y>=1.093
                let a=high ? V(0.164*s,1.378,-0.039):V(0.223*s,1.093,-0.049)
                let b=high ? V(0.223*s,1.093,-0.049):V(0.259*s,0.850,0.002)
                let f=(v.y-a.y)/(b.y-a.y)
                let ref=vectorMix(a,b,f)
                let start=high ? V(0.154*s,1.410,0):V(0.221*s,1.201,0.002)
                let end=high ? V(0.221*s,1.201,0.002):V(0.306*s,0.972,0.014)
                return vectorMix(start,end,f)+(v-ref)*0.82
            }
        }
        if ["scaphoid","lunate","triquetrum","pisiform","trapezium","trapezoid","capitate","hamate"].contains(id) {
            return Binding(node:person[p+"wrist"],point:{v in V(v.x-0.264*s,v.y-0.854,v.z-0.010)*0.84})
        }
        if id=="clavicle" || id=="scapula"{return under(full,axial)}
        if id.hasPrefix("rib"){return under("T"+String(id.dropFirst(3)),axial)}
        if id=="sternum" {return under("T5",axial)}
        if BodyMap.spineNames.contains(id){return under(id,axial)}
        if id=="hyoid"{return under("C3",axial)}
        if id=="mandible" || id.hasPrefix("tooth3") || id.hasPrefix("tooth4"){return under("jaw",axial)}
        return under("head",axial)
    }
    private func attach(_ id:String,_ shape:RawShape){
        let b=binding(id,shape.vertices)
        let points=shape.vertices.map(b.point)
        let count=points.count
        var normal=[V](repeating:.zero,count:count)
        let faces=shape.faces
        for i in stride(from:0,to:faces.count,by:3){
            let a=Int(faces[i]),j=Int(faces[i+1]),c=Int(faces[i+2])
            let v=simd_cross(points[j]-points[a],points[c]-points[a])
            normal[a]+=v;normal[j]+=v;normal[c]+=v
        }
        let normals=normal.map{simd_length_squared($0)>0 ? simd_normalize($0):V(0,1,0)}
        let pts=SCNGeometrySource(vertices:points.map(SCNVector3.init))
        let ns=SCNGeometrySource(normals:normals.map(SCNVector3.init))
        let element=SCNGeometryElement(indices:faces,primitiveType:.triangles)
        let geom=SCNGeometry(sources:[pts,ns],elements:[element]);geom.materials=[ordinary]
        let node=N(geometry:geom)
        node.name="anatomy."+id
        node.isHidden=true;b.node.addChildNode(node)
        let ctr=points.reduce(V.zero,+)/Float(count)
        let radius=points.map{simd_length($0-ctr)}.max() ?? 0
        objects[id]=DisplayBone(node:node,center:ctr,radius:radius)
        if id.contains(".rib"){breathing.append((node,id.hasPrefix("L.") ? 1:-1))}
        if id.hasSuffix(".patella"){
            let prefix=String(id.prefix(2))
            let joint=person[prefix+"knee"]
            node.pivot=SCNMatrix4MakeTranslation(joint.position.x,joint.position.y,joint.position.z)
            node.simdPosition=joint.simdPosition
            kneeCaps.append((node,joint))
        }
    }
    func mode(_ index:Int){
        guard loaded else{return}
        let i=max(0,min(index,2));shown=i
        for (_,a) in objects{a.node.isHidden=i==0}
        person.blade.isHidden=i != 0
        cosmos?.opacity=i==0 ? 1:0.19
        let alpha:G=i==0 ? 1:i==1 ? 0.125:0
        person.flesh.opacity=alpha
        person.flesh.isHidden=i==2;skin?.writesToDepthBuffer=i==0
        person.flesh.renderingOrder=i==0 ? 0:9
        for n in handSurfaces{n.opacity=alpha;n.isHidden=i==2}
        for n in person.oralSurfaces{n.opacity=alpha;n.isHidden=i==2}
        if i==0 {highlight([]);person.focus(portraitMode)}
        else if selected.isEmpty {person.focus(false)}
    }
    func highlight(_ ids:[String]){
        for key in selected{objects[key]?.node.geometry?.firstMaterial=ordinary;objects[key]?.node.renderingOrder=0}
        selected=ids.filter{objects[$0] != nil}
        for (i,key) in selected.enumerated(){
            objects[key]?.node.geometry?.firstMaterial=i==0 ? chosen:secondary
            objects[key]?.node.renderingOrder=40+i
        }
        if shown>0 && selected.isEmpty {person.focus(false)}
    }
    func follow(_ frame:Frame){
        let rise=0.008*frame.breathing
        for (rib,side) in breathing {rib.simdEulerAngles=V(-rise,0,rise*side)}
        for (cap,joint) in kneeCaps {
            cap.simdOrientation=simd_slerp(simd_quatf(angle:0,axis:V(1,0,0)),joint.simdOrientation,0.51)
        }
        guard shown>0,!selected.isEmpty else{return}
        let targets=selected.compactMap{objects[$0]}
        let centers=targets.map{$0.node.simdConvertPosition($0.center,to:nil)}
        guard !targets.isEmpty else{return}
        let center=centers.reduce(V.zero,+)/Float(centers.count)
        var radius:Float=0.041
        for (i,x) in targets.enumerated(){radius=max(radius,simd_length(centers[i]-center)+x.radius)}
        person.camera.simdPosition=V(center.x,center.y,5)
        person.camera.camera?.orthographicScale=Double(max(0.094,min(1.019,radius*1.74)))
    }
}
