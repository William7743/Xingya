import SceneKit
import simd

/// A reversible floor transfer. The body really lies in the XZ plane, with
/// local +Z facing world +Y. Sitting, load transfer and straightening the legs
/// are separate from the camera. No action is applied to the rendered pixels.
final class RestPose {
    private unowned let a:Avatar
    private var events=[Track](),index=0
    private var seconds:Float=2.35,sleepWhenDown=false
    private(set) var target:Float=0
    private(set) var amount:Float=0
    private(set) var clearance:Float=0
    private var wasDown=false
    private let mount:simd_float4x4
    private weak var sky:N?
    private lazy var support:[FootContactVertex]={
        // Hair and decorative elements may flow around the body. Contact is
        // determined by the actual skinned trunk, head, arms, legs and boots.
        let names=a.map.bones.map{$0.name.contains("tail")}
        return FootContactVertex.load(a,2.5).flatMap{$0}.enumerated().compactMap{ i,p in
            if i%5 != 0 && p.p.y>0.07 {return nil}
            if names[Int(p.ids.x)] || (p.weights.y>0.08 && names[Int(p.ids.y)]) {return nil}
            return p
        }
    }()
    init(_ avatar:Avatar){
        a=avatar;mount=a.blade.simdTransform
        sky=a.scene.rootNode.childNode(withName:"银河",recursively:false)
    }
    var engaged:Bool {amount>0 || target>0 || index<events.count}
    var moving:Bool {abs(amount-target)>0.0001}
    var lying:Bool {amount>0.995 && target==1}
    var cameraMix:Float {ease((amount-0.25)/0.75)}
    var wingFade:Float {ease((amount-0.20)/0.35)}
    var actionLabel:String {lying ? (sleepWhenDown ? "仰卧休息":"平躺"):target>amount ? "躺下":amount>0 ? "起身":""}
    func begin(_ script:Score) {
        events=script.tracks.filter{$0.key=="recline"}.sorted{$0.t<$1.t};index=0
        sleepWhenDown=script.tracks.contains{$0.key=="eyes" && $0.a>0.75 && $0.n==0}
        if events.isEmpty && script.tracks.contains(where:{["walk","drawblade","slash","spin","jump","squat"].contains($0.key)}) {
            stand(1.5)
        }
    }
    func stand(_ duration:Float=2.35){
        events=[];index=0;target=0;seconds=duration;sleepWhenDown=false
    }
    func stop(){
        events=[];index=0
        if amount<0.5 {stand(1.60)}else{target=1}
    }
    func reset(){
        stand();amount=0;clearance=0
        a.pose.simdPosition = .zero
        a.blade.simdTransform=mount
        sky?.simdScale=V(repeating:0.83);sky?.simdPosition=V(0,0.024,0)
        sky?.simdOrientation=simd_quatf(angle:0,axis:V(1,0,0))
        wasDown=false
    }
    func prepare(_ request:Frame,_ elapsed:Float)->Frame {
        while index<events.count && events[index].t<=elapsed {
            let e=events[index];index+=1
            target=e.a>0 ? 1:0;seconds=limit(e.d,0.58,6)
        }
        if amount>0 || wasDown {a.pose.simdPosition = .zero}
        let step=limit(request.dt,0,0.08)/seconds
        amount+=limit(target-amount,-step,step)
        if abs(amount-target)<0.0001 {amount=target}
        if amount==0 {if wasDown {resetBody()};return request}
        wasDown=true
        let p=amount,settle=ease((p-0.34)/0.63)
        let down=ease((p-0.06)/0.33)*(1-ease((p-0.51)/0.41))
        let u=limit(p/0.31,0,1)
        let lock=ease(u+0.80*u*(1-u)*(1-u)*(1-u))
        var f=request
        f.face+=(Float.pi/2-f.face)*lock
        f.work*=1-lock;f.speed*=1-lock;f.alert*=1-lock;f.balance*=1-lock
        f.dx*=1-0.82*lock;f.dy*=1-0.77*lock;f.sleep*=1-lock
        f.values["turn"]=f["turn"]*(1-lock)
        f.values["spin"]=f["spin"]*(1-lock)
        f.values["squat"]=max(f["squat"]*(1-lock),down*0.62)
        f.values["bend"]=f["bend"]+down*0.41-0.025*settle
        f.values["wings"]=min(f["wings"],-lock)
        f.values["nod"]=f["nod"]+0.30*down+0.074*settle
        f.values["yaw"]=f["yaw"]-0.21*settle
        f.values["lspread"]=f["lspread"]+0.19*down+0.049*settle
        f.values["rspread"]=f["rspread"]+0.24*down+0.071*settle
        if sleepWhenDown {f.values["eyes"]=max(f["eyes"],ease((p-0.68)/0.31))}
        return f
    }
    private func resetBody(){
        a.pose.simdPosition = .zero;a.blade.simdTransform=mount;wasDown=false
        sky?.simdScale=V(repeating:0.83);sky?.simdPosition=V(0,0.024,0)
        sky?.simdOrientation=simd_quatf(angle:0,axis:V(1,0,0))
    }
    func apply(_ f:Frame) {
        guard amount>0 else{return}
        let p=amount,x=V(1,0,0),y=V(0,1,0),z=V(0,0,1)
        func pitch(_ val:Float)->simd_quatf{simd_quatf(angle:val,axis:x)}
        let sink=ease((p-0.077)/0.344)
        let back=ease((p-0.34)/0.60)
        let tilt=Float.pi*0.5*back
        let settle=ease((p-0.55)/0.44)
        let weight=ease((p-0.053)/0.184)
        for (i,prefix) in BodyMap.prefixes.enumerated() {
            let side:Float=i==0 ? -1:1
            let k=i==0 ? "r":"l"
            let slip=side*0.024
            let hip=a[prefix+"hip"],knee=a[prefix+"knee"],ankle=a[prefix+"ankle"]
            let extend=ease((p-0.41+slip)/0.54)
            let alpha:Float=1.56*sink*(1-extend)+0.025*extend
            let beta:Float=2.24*sink*(1-ease((p-0.401+slip)/0.535))
            let flex=limit(alpha+1.22*f[k+"hip"]*settle,-0.20,1.69)
            let bend=limit(beta+1.84*f[k+"knee"]*settle,0,2.31)
            let splay=simd_quatf(angle:side*(0.111*sink*(1-extend)+0.56*f[k+"hipout"]*settle),axis:z)
            let roll=simd_quatf(angle:side*(0.10*sink+0.129*extend),axis:y)
            let ankleFlex=limit(flex-bend-tilt*(1-extend)*0.54+0.285*extend-0.44*f[k+"ankle"],-0.65,0.87)
            hip.simdOrientation=simd_slerp(hip.simdOrientation,roll*splay*pitch(-flex),weight)
            knee.simdOrientation=simd_slerp(knee.simdOrientation,pitch(bend),weight)
            ankle.simdOrientation=simd_slerp(ankle.simdOrientation,pitch(ankleFlex),weight)
            // Spread the twin tails around the neck as the head approaches the floor.
            let tail=a[prefix+"tail0"]
            let fan=simd_quatf(angle:side*0.245*settle,axis:z)
            tail.simdOrientation=fan*pitch(-0.409*settle)*tail.simdOrientation
        }
        a.pose.simdOrientation=simd_quatf(angle:tilt,axis:z)*a.pose.simdOrientation
        let pelvis=a["pelvis"].simdWorldPosition
        let mats=a.joints.map{$0.simdWorldTransform}
        var low=Float.greatestFiniteMagnitude
        for v in support {low=min(low,v.posed(mats).y)}
        if !low.isFinite || low>2 {low=0}
        let displacement=0.124*back+0.14*sink*(1-back)
        a.pose.simdPosition=V(-pelvis.x*weight-displacement,-low*weight,0)
        clearance=low+a.pose.simdPosition.y
        // Move the sheathed weapon to her side before weight lands on the back.
        let stow=ease((p-0.13)/0.41)
        a.blade.simdPosition=V(0.023,-0.092,-0.213)+V(0.47,-0.001,0.123)*stow+V(0,0.126,0)*sink*(1-settle)
        a.blade.simdOrientation=simd_slerp(simd_quatf(mount),simd_quatf(angle:-0.085,axis:z),stow)
    }
    /// Keep a long silhouette in view. The field of view also accommodates
    /// a fully extended sword when the user has turned the wings off.
    func frame(_ f:Frame,aspect:Float,sword:Float,winged:Bool) {
        let u=cameraMix
        let rise=limit(f["jump"],0,1)
        let extra:Float=winged ? 0.093*rise+0.066*abs(f["lean"]):0
        let wide=max(0.226,1.615/max(0.70,aspect)-1.019)
        let zoom=max(wide*sword,max(0,1.03/max(0.70,aspect)-1.019)*u)
        let scale=1.019+extra+zoom
        let camQ=simd_quatf(angle:-0.845*u,axis:V(1,0,0))
        if a.camera.simdOrientation.vector != camQ.vector {a.camera.simdOrientation=camQ}
        if a.camera.camera?.orthographicScale != Double(scale) {a.camera.camera?.orthographicScale=Double(scale)}
        let center:Float=0.954+0.134*rise+extra*0.45+0.151*sword-0.535*u+0.258*zoom*u
        let position=camQ.act(V(0,center,5))
        if a.camera.simdPosition != position {a.camera.simdPosition=position}
        if amount>0 {
            let horizon=simd_quatf(angle:1.57*u,axis:V(0,0,1))
            sky?.simdScale=V(0.83-0.329*u,0.83+0.115*u,0.83-0.293*u)
            sky?.simdOrientation=camQ*horizon
            sky?.simdPosition=camQ.act(V(0,0.970-0.786*u,0)-horizon.act(V(0,1.14*(0.83+0.115*u),0)))
        }
    }
}
