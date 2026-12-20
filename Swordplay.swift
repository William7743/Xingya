import Cocoa
import SceneKit
import simd

private func swUnit(_ p:V,_ fallback:V)->V{simd_length_squared(p)>1e-7 ? simd_normalize(p):fallback}
private func swMix(_ a:V,_ b:V,_ t:Float)->V {a+(b-a)*ease(t)}
private let up=V(0,1,0)
private let gripInHilt=V(0,0.367,0),gripInHand=V(0,-0.057,0.026)
private struct SwordMark {
    // All targets in the T8 moving frame. -Y in the sword points towards the tip.
    var p:V,axis:V,finger:V,pole:V
    func to(_ b:SwordMark,_ t:Float)->SwordMark {
        SwordMark(p:swMix(p,b.p,t),axis:swUnit(swMix(axis,b.axis,t),axis),finger:swUnit(swMix(finger,b.finger,t),finger),pole:swMix(pole,b.pole,t))
    }
    var hand:simd_quatf {
        let x=swUnit(-axis,V(1,0,0)),z=swUnit(simd_cross(x,-finger),V(0,0,1))
        return simd_normalize(simd_quatf(simd_float3x3(columns:(x,simd_cross(z,x),z))))
    }
}
private final class LuminousArc {
    let node=N()
    let material=SCNMaterial()
    var samples=[(Float,V,V)]()
    init(_ parent:N){
        parent.addChildNode(node);node.name="刃光";node.renderingOrder=78
        material.isDoubleSided=true;material.lightingModel = .constant
        material.diffuse.contents=C.white;material.blendMode = .add
        material.writesToDepthBuffer=false;material.transparency=0.94
        node.isHidden=true
    }
    func clear(){samples.removeAll(keepingCapacity:true);if !node.isHidden {node.isHidden=true}}
    func step(_ t:Float,_ start:V,_ tip:V,_ cut:Bool){
        if cut {samples.append((t,start,tip))}
        while let first=samples.first, t-first.0>0.154 {samples.removeFirst()}
        guard samples.count>1 else{node.isHidden=true;return}
        node.isHidden=false
        var v=[SCNVector3](),c=[SIMD4<Float>](),ix=[Int32]()
        for (i,e) in samples.enumerated() {
            let a=limit(1-(t-e.0)/0.155,0,1)
            for (j,f) in [Float(0.125),0.72,0.963,1].enumerated() {
                v.append(SCNVector3(e.1+(e.2-e.1)*f))
                let l:Float=[0,0.21,0.41,0.97][j]*a*a
                c.append(SIMD4<Float>(1,0.085+0.61*(j==3 ? a:0),0.44+0.49*a,l))
                if i>0 && j>0 {let q=Int32(4*i+j);ix += [q-5,q-4,q,q-5,q,q-1]}
            }
        }
        let src=SCNGeometrySource(data:c.withUnsafeBytes{Data($0)},semantic:.color,vectorCount:c.count,usesFloatComponents:true,componentsPerVector:4,bytesPerComponent:4,dataOffset:0,dataStride:16)
        let g=SCNGeometry(sources:[SCNGeometrySource(vertices:v),src],elements:[SCNGeometryElement(indices:ix,primitiveType:.triangles)])
        g.materials=[material];node.geometry=g
    }
}
final class Swordplay {
    private unowned let a:Avatar
    private let sword:N,edge:N,arc:LuminousArc
    private var stage:SwordMark?
    private var closed:Float=0,extended:Float=0,arm:Float=0,slash:Float=0,strike=false
    private var schedule=[Track](),at=0,active:Track?,held=false,beganDrawn=false
    private(set) var focus:Float=0
    private(set) var contactError:Float=0
    private(set) var tip=V.zero
    private(set) var bladeOut:Float=0
    private(set) var grip:Float=0
    private(set) var strokes=0
    private var inCut=false
    private var sheathed=false
    var engaged:Bool {active != nil || held || arm>0.005 || at<schedule.count}
    var carrying:Bool {held}
    var cutting:Bool {strike}
    var actionLabel:String {strike ? "挥剑":engaged ? (held && active==nil ? "持剑":"剑术动作"):""}
    init(_ a:Avatar) {
        self.a=a
        sword=a.blade.childNode(withName:"DrawnSword",recursively:false)!
        edge=sword.childNode(withName:"Edge",recursively:false)!
        arc=LuminousArc(a.scene.rootNode)
    }
    func begin(_ score:Score) {
        let cues=score.tracks.filter{$0.key=="drawblade" || $0.key=="slash"}.sorted{$0.t<$1.t}
        if active != nil {held=extended>0.55}
        schedule=cues;at=0;active=nil
    }
    func stop() {
        active=nil;schedule=[];at=0;held=false;stage=nil;closed=0;arm=0;extended=0;strike=false
        sheath();arc.clear()
    }
    private func sheath(){
        if !sheathed {
            sword.simdTransform=matrix_identity_float4x4
            edge.isHidden=true;edge.simdScale=V(1,1,1)
            sheathed=true
        }
        contactError=0;grip=0;bladeOut=0
    }
    private var dock:SwordMark {
        let g=a.blade.simdConvertPosition(gripInHilt,to:a.torso)
        let axis=a.blade.simdConvertVector(-up,to:a.torso)
        return SwordMark(p:g,axis:axis,finger:V(0.48,0.22,-1),pole:V(-0.88,0.52,0.16))
    }
    private var ready:SwordMark {SwordMark(p:V(-0.432,0.063,0.18),axis:V(-0.80,-0.32,0.51),finger:V(-0.15,-0.95,0.45),pole:V(-0.95,-0.61,-0.12))}
    private var high:SwordMark {SwordMark(p:V(-0.420,0.258,0.207),axis:V(-0.854,0.46,0.25),finger:V(0.10,0.61,0.89),pole:V(-0.94,-0.58,0.12))}
    private var low:SwordMark {SwordMark(p:V(0.055,-0.088,0.33),axis:V(0.75,-0.61,0.32),finger:V(0.61,-0.01,0.82),pole:V(-0.93,-0.47,0.18))}
    private func draw(_ progress:Float) {
        let p=limit(progress,0,1)
        let base=dock
        arm=ease(p/0.16)
        closed=ease((p-0.35)/0.095)
        extended=0;slash=0
        let reach=SwordMark(p:V(-0.395,0.014,0.16),axis:V(0.19,-0.70,0.68),finger:V(-0.59,0.77,0.25),pole:V(-0.89,-0.56,-0.19))
        let back=SwordMark(p:V(-0.357,0.312,0.03),axis:V(0.39,-0.89,0.20),finger:V(0.2,0.33,-0.81),pole:V(-1,0.33,0.24))
        let lifted=SwordMark(p:base.p-base.axis*0.172,axis:base.axis,finger:base.finger,pole:V(-1,0.81,-0.04))
        let free=SwordMark(p:V(-0.401,0.35,-0.072),axis:V(-0.48,-0.6,-0.67),finger:V(-0.4,0.65,-0.43),pole:V(-1,0.47,-0.23))
        let outside=SwordMark(p:V(-0.48,0.233,0.106),axis:V(-0.985,-0.065,0.13),finger:V(-0.55,0.49,0.85),pole:V(-1,-0.33,-0.36))
        if p<0.16 {stage=reach}
        else if p<0.28 {stage=reach.to(back,(p-0.16)/0.12)}
        else if p<0.365 {stage=back.to(base,(p-0.28)/0.085)}
        else if p<0.45 {stage=base}
        else if p<0.588 {let u=(p-0.45)/0.138;stage=base.to(lifted,u);extended=0.171*ease(u)}
        else if p<0.726 {stage=lifted.to(free,(p-0.588)/0.138);extended=0.171}
        else if p<0.86 {let u=(p-0.726)/0.134;stage=free.to(outside,u);extended=0.171+0.53*ease(u)}
        else {let u=(p-0.86)/0.14;stage=outside.to(ready,u);extended=0.701+0.299*ease(u)}
    }
    private func swing(_ u:Float,_ reverse:Bool) {
        arm=1;closed=1;extended=1
        let start=reverse ? low:high,finish=reverse ? high:low
        if u<0.275 {
            stage=ready.to(start,u/0.275)
            slash=(reverse ? 1:-1)*ease(u/0.275)
        }else if u<0.615{
            let progress=limit((u-0.275)/0.34,0,1)
            let s=reverse ? 1-ease(progress):ease(progress)
            let mid=SwordMark(p:V(-0.164,0.141,0.438),axis:V(0.049,0.12,1),finger:V(0.95,0.12,0.16),pole:V(-0.99,-0.21,-0.04))
            stage=s<0.5 ? high.to(mid,2*s):mid.to(low,2*(s-0.5))
            strike=true;slash=2*s-1
        }else if u<0.77{
            stage=finish;slash=reverse ? -1:1
        }else{
            let back=limit((u-0.77)/0.23,0,1)
            let guarded=SwordMark(p:V(-0.17,-0.083,0.375),axis:V(-0.03,-0.78,0.68),finger:V(0.24,-0.66,0.85),pole:V(-1,-0.41,-0.24))
            if reverse {stage=high.to(ready,back)}
            else {stage=back<0.55 ? finish.to(guarded,back/0.55):guarded.to(ready,(back-0.55)/0.45)}
            slash=(reverse ? -1:1)*(1-ease(back))
        }
    }
    func prepare(_ raw:Frame,_ elapsed:Float)->Frame {
        var f=raw
        strike=false;slash=0
        while at<schedule.count && schedule[at].t<=elapsed {
            beganDrawn=held;active=schedule[at];at+=1
        }
        if let cue=active {
            let t=limit((elapsed-cue.t)/max(0.08,cue.d),0,1)
            if cue.key=="slash" {
                let n=max(1,Int(cue.n))
                let portion=1.45+Float(n-1)*1.20
                let lead:Float=beganDrawn ? 0:1.50
                let seconds=t*(lead+portion+1.55)
                if seconds<lead {draw(seconds/max(0.001,lead))}
                else if seconds<lead+portion {
                    let phase=Float(n)*(seconds-lead)/portion
                    swing(phase-floor(phase),(Int(phase)%2==1) != (cue.a<0))
                }else{draw(1-(seconds-lead-portion)/1.55)}
                if t>=1{held=false;active=nil}
            }else{
                let end=cue.a>0
                draw(beganDrawn==end ? (end ? 1:0):(end ? t:1-t))
                if t>=1{held=end;active=nil}
            }
        }else if held {draw(1)}
        else{stage=nil;closed=0;extended=0;arm=0}
        if strike && !inCut {strokes+=1}
        inCut=strike
        let effort=max(arm*0.52,extended)
        focus+=(effort-focus)*(1-exp(-f.dt*10))
        guard effort>0.00001 else{return f}
        // Counterweight in the free arm, pelvis and thorax ahead of the hand.
        f.values["chest"]=limit(f["chest"]+0.48*slash-0.18*closed,-1,1)
        f.values["turn"]=limit(f["turn"]+0.137*slash,-1,1)
        f.values["yaw"]=limit(f["yaw"]-0.21*slash-0.17*closed,-1,1)
        f.values["lean"]=limit(f["lean"]-0.17*slash,-1,1)
        f.values["squat"]=max(f["squat"],0.105*effort+0.146*max(0,slash))
        f.values["lspread"]=limit(f["lspread"]+0.25*effort+0.23*max(0,slash),-1,1)
        f.values["lelbow"]=limit(f["lelbow"]+0.25*effort-0.194*slash,-1,1)
        f.values["lsplay"]=max(f["lsplay"],0.31*effort)
        f.values["rshoulder"]=max(f["rshoulder"],0.31*closed)
        f.values["bend"]=limit(f["bend"]+0.138*max(0,slash),-1,1)
        f.values["wings"]=min(f["wings"],-0.79*arm)
        f.work*=1-arm
        return f
    }
    func apply(_ f:Frame) {
        guard let mark=stage,arm>0.0001 else {
            sheath();arc.clear();return
        }
        let q=mark.hand
        let center=a.solveHand(0,mark.p,q,gripInHand,mark.pole,arm)
        let flex=closed*0.87-0.036*(1-closed)
        a.hands[0].pose(fist:flex,digits:[0.057*closed,-0.13*closed,-0.025,0.01,0.03],splay:0.05)
        grip=closed
        if extended<0.0003 {
            sheath();grip=closed
            contactError=closed>0.98 ? simd_distance(center,dock.p):0
            arc.clear();return
        }
        sheathed=false
        let base=swUnit(mark.axis,V(0,-1,0)),y = -base
        let facing=V(0,0,1)
        let x=swUnit(simd_cross(y,facing),V(1,0,0))
        let roll=simd_quatf(simd_float3x3(columns:(x,y,simd_cross(x,y))))
        let out=simd_slerp(a.blade.simdOrientation,roll,ease((extended-0.168)/0.25))
        let torso=a.torso
        sword.simdOrientation=simd_normalize(a.blade.simdOrientation.inverse*out)
        sword.simdPosition=a.blade.simdConvertPosition(center,from:torso)-sword.simdOrientation.act(gripInHilt)
        edge.isHidden=false;edge.simdScale=V(1,limit(extended,0.002,1),1)
        bladeOut=extended
        let socket=sword.simdConvertPosition(gripInHilt,to:torso)
        contactError=simd_distance(center,socket)
        let start=edge.simdConvertPosition(.zero,to:nil)
        tip=edge.simdConvertPosition(V(0,-0.98,0),to:nil)
        arc.step(f.t,start,tip,strike)
    }
}
