import SceneKit
import simd

struct Frame {
    var t:Float=0,dt:Float=1/60,dx:Float=0,dy:Float=0,stride:Float=0,speed:Float=0,face:Float=0,work:Float=0,talk:Float=0,sleep:Float=0,alert:Float=0
    var breathing:Float=0,clearanceGain:Float=1,sweepBias=V.zero
    // Opt-in planted-foot duet: x in metres, y yaw and z roll in radians.
    var duetPelvis=V.zero
    var balance:Float=0,eyeX:Float=0,eyeY:Float=0,blink:Float=0,articulation:Float = -1
    var mouthRound:Float=0,mouthWide:Float=0
    var values=[String:Float]()
    var direct=[String:Float]()
    subscript(_ key:String)->Float {values[key] ?? 0}
}

private let axisX=V(1,0,0),axisY=V(0,1,0),axisZ=V(0,0,1)
private func rx(_ a:Float)->simd_quatf{simd_quatf(angle:a,axis:axisX)}
private func ry(_ a:Float)->simd_quatf{simd_quatf(angle:a,axis:axisY)}
private func rz(_ a:Float)->simd_quatf{simd_quatf(angle:a,axis:axisZ)}
private func q3(_ x:Float,_ y:Float,_ z:Float)->simd_quatf{ry(y)*rz(z)*rx(x)}
private func pointTo(_ a:V,_ b:V)->simd_quatf{simd_quatf(from:simd_normalize(a),to:simd_normalize(b))}
private func mixV(_ x:V,_ y:V,_ a:Float)->V {x+(y-x)*a}
private func soften(_ x:Float)->Float{ease(limit(x,0,1))}

// Cache the immutable bind-space coordinates and retain each original skin weight.
// The same matrix multiply and weight accumulation are used by both contact sensors.
struct FootContactVertex {
    let p:V
    let ids:SIMD4<UInt16>
    let weights:SIMD4<Float>
    private let local0,local1,local2,local3:SIMD4<Float>

    init(_ p:V,_ ids:SIMD4<UInt16>,_ weights:SIMD4<Float>,_ bones:[BodyMap.Bone]){
        self.p=p;self.ids=ids;self.weights=weights
        func local(_ j:Int)->SIMD4<Float>{
            guard weights[j]>0 else{return .zero}
            return SIMD4<Float>(p-bones[Int(ids[j])].origin,1)
        }
        local0=local(0);local1=local(1);local2=local(2);local3=local(3)
    }

    @inline(__always) func posed(_ transforms:[simd_float4x4])->V{
        var point=V.zero
        if weights.x>0 {
            let q=transforms[Int(ids.x)]*local0
            point+=V(q.x,q.y,q.z)*weights.x
        }
        if weights.y>0 {
            let q=transforms[Int(ids.y)]*local1
            point+=V(q.x,q.y,q.z)*weights.y
        }
        if weights.z>0 {
            let q=transforms[Int(ids.z)]*local2
            point+=V(q.x,q.y,q.z)*weights.z
        }
        if weights.w>0 {
            let q=transforms[Int(ids.w)]*local3
            point+=V(q.x,q.y,q.z)*weights.w
        }
        return point
    }

    static func load(_ avatar:Avatar,_ maxY:Float)->[[FootContactVertex]]{
        guard let mesh=avatar.flesh.geometry,
              let vertices=mesh.sources(for:.vertex).first,
              let skinner=avatar.contactSkin else{return [[],[]]}
        let indices=skinner.boneIndices,weights=skinner.boneWeights
        let bones=avatar.map.bones
        var samples=[[FootContactVertex](),[FootContactVertex]()]
        vertices.data.withUnsafeBytes { points in
            indices.data.withUnsafeBytes { ids in
                weights.data.withUnsafeBytes { ws in
                    for n in 0..<vertices.vectorCount {
                        let offset=vertices.dataOffset+n*vertices.dataStride
                        let p=V(points.loadUnaligned(fromByteOffset:offset,as:Float.self),
                                points.loadUnaligned(fromByteOffset:offset+4,as:Float.self),
                                points.loadUnaligned(fromByteOffset:offset+8,as:Float.self))
                        guard p.y<maxY else{continue}
                        let ix=ids.loadUnaligned(fromByteOffset:indices.dataOffset+n*indices.dataStride,as:SIMD4<UInt16>.self)
                        let w=ws.loadUnaligned(fromByteOffset:weights.dataOffset+n*weights.dataStride,as:SIMD4<Float>.self)
                        samples[p.x<0 ? 0:1].append(FootContactVertex(p,ix,w,bones))
                    }
                }
            }
        }
        return samples
    }
}

extension Avatar {
    func draw(_ input:Frame) {
        var f=input
        for (key,value) in input.values where abs(value)>0.00005 {
            if let id=JointTracks.toes[key] ?? JointTracks.spine[key] { f.direct[id]=value }
        }
        let t=f.t,gait=abs(f.speed),sleep=f.sleep,phase=f.stride
        let turn=f.face+f["turn"]*1.28+f["spin"]
        let breath=f.breathing
        let squat=max(0,f["squat"])
        let lean=0.013*sin(t*0.89)+0.312*f["lean"]-0.033*gait*sin(phase)
        let bend=limit(0.074*gait+0.91*f["bend"]+0.274*squat+0.116*sleep+0.08*f.work-0.075*f.alert,-0.34,1.12)
        let twist=limit(0.52*f["chest"]-0.16*gait*cos(phase)+0.052*f.dx,-0.61,0.61)
        let look=limit(f.dx*0.53*(1-0.71*gait)+1.082*f["yaw"]+0.039*sin(t*1.21),-1.30,1.30)
        let nod=limit(0.232*f.work+0.34*sleep+f["nod"]*0.54-f.dy*0.223+0.014*breath-0.11*f.alert-0.14*squat,-0.54,0.68)
        let tilt=0.405*f["tilt"]+0.024*sin(t*1.04)+0.012*breath
        pose.simdOrientation=ry(turn)
        lower(f)
        for (i,n) in vertebrae.enumerated(){
            let q:simd_quatf
            if i<5 {
                q=q3(0.134*bend,0.031*twist,0.112*lean)
            }else if i<17{
                q=q3(0.0275*bend+breath*0.00069,0.0704*twist,0.0367*lean)
            }else{
                q=q3(nod*0.083,look*0.095,tilt*0.0885)
                let b=map.bones[map[BodyMap.spineNames[i]]]
                let ref=b.origin-map.bones[b.parent].origin
                n.simdPosition=ref+V(0,0.0016*f["neck"],0.0022*f["neck"])
            }
            let key=BodyMap.spineNames[i]
            let scale:Float=i<5 ? 0.135:i<17 ? 0.060:0.118
            let flex=scale*(f.direct[key+".flex"] ?? 0)
            let side=0.75*scale*(f.direct[key+".side"] ?? 0)
            let rot:Float=(i<5 ? 0.045:i<17 ? 0.082:0.155)*(f.direct[key+".twist"] ?? 0)
            let combined=q*q3(flex,rot,side)
            let bound:Float=i<5 ? 0.225:i<17 ? 0.144:0.287
            n.simdOrientation=combined.angle>bound ? simd_slerp(q3(0,0,0),combined,bound/combined.angle):combined
        }
        self["head"].simdOrientation=q3(0.419*nod,0.335*look,0.38*tilt)
        expression(f)
        moveArms(f)
        for (key,value) in input.values where abs(value)>0.00005 {
            if let id=JointTracks.fingers[key] {
                let side=id.hasPrefix("L.") ? 1:0
                let range:Float=id.hasSuffix("pip") ? 1.73:id.hasSuffix("dip") ? 1.22:id.contains("thumb") ? 1.0:1.37
                hands[side].setJoint(id,flexion:value>0 ? value*range:value*0.12)
            }
        }
        hairDynamics(f,turn:turn,look:look,bend:bend,nod:nod,lean:lean)
    }

    private func lower(_ f:Frame){
        let gait=limit(abs(f.speed),0,1),duck=limit(f["squat"],0,1),jump=limit(f["jump"],0,1)
        let pelvis=self["pelvis"]
        let state=groundSensor
        if !state.solving {state.pelvisDrop=0;state.solvePass=0}
        let yaw=pose.simdOrientation
        let delta=state.valid ? f.stride-state.phase:0
        let reset = !state.valid || f.t<state.time-0.0001 || f.t-state.time>0.2 || abs(delta)>pi
        let direction:V=abs(f.face)>0.1 ? V(f.face>0 ? 1:-1,0,0):yaw.act(V(0,0,1))
        if reset {state.travel = .zero;state.stopTime = -.infinity;state.walking=false;state.lift=[0,0]}
        else if delta>0 {state.travel+=direction*(delta*0.366/pi)}
        if reset || delta>0.000001 {state.lastTravelTime=f.t}
        let walking=(gait>0.012 && f.t-state.lastTravelTime<0.075) || (!reset && delta>0.000001)
        if state.walking && !walking {
            state.stopTime=f.t;state.stopStart=state.anchor;state.stopLift=state.lift;state.stopYaw=state.plantYaw
            state.firstStop=state.stance[0] ? 1:0
            // Predict the ordinary return to front; freeze touchdown destinations
            // while each foot is in flight, and keep them fixed after landing.
            let restFacing:Float=f.face*(f.face-state.face)<(-0.00001) ? 0:f.face
            state.stopTurn=f["turn"]*1.28+f["spin"]
            let facing=ry(restFacing+state.stopTurn)
            for j in 0..<2 {
                let side:Float=j==0 ? -1:1
                state.stopEnd[j]=state.travel+facing.act(V(side*0.144,0,side*0.014))
                state.stopEndYaw[j]=facing*ry(side*0.055)
            }
            state.stopFacing=facing
        }
        if !walking && state.stopTime.isFinite && f.t-state.stopTime>0.48 {
            let sameFacing=(yaw.inverse*state.stopFacing).angle<0.002
            let newTurn=abs(f["turn"]*1.28+f["spin"]-state.stopTurn)>0.03
            if sameFacing || newTurn {state.stopTime = -.infinity}
        }
        let liftL=limit(max(abs(f["lhip"]),abs(f["lhipout"]),max(0,f["lknee"])),0,1)
        let liftR=limit(max(abs(f["rhip"]),abs(f["rhipout"]),max(0,f["rknee"])),0,1)
        let shift=(liftR-liftL)*0.112
        let heels=min(limit(f["lheel"],0,1),limit(f["rheel"],0,1))
        let heelWeight=(limit(f["lheel"],0,1)+limit(f["rheel"],0,1))*0.5
        let level:Float=1.014+0.0015*sin(f.t*1.91)-0.014*gait+0.006*(1-cos(2*f.stride))*gait-0.325*duck-0.035*limit(f.alert,0,1)-state.pelvisDrop
        pelvis.simdPosition=V(shift+limit(f.balance,-0.035,0.035)+limit(f.duetPelvis.x,-0.035,0.035)-0.012*sin(f.stride)*gait+0.002*sin(f.t*0.76),level+0.235*jump+0.068*heels,-0.120*duck-0.020*f.alert+0.158*heelWeight)
        let hipRot=q3(-0.025*duck,0.065*gait*cos(f.stride)+limit(f.duetPelvis.y,-0.15,0.15),
                      0.026*gait*sin(f.stride)-0.20*shift+limit(f.duetPelvis.z,-0.075,0.075))
        pelvis.simdOrientation=hipRot
        var reachError:Float=0
        for (i,p) in BodyMap.prefixes.enumerated(){
            let s:Float=i==0 ? -1:1,k=i==0 ? "r":"l"
            let hip=self[p+"hip"],knee=self[p+"knee"],ankle=self[p+"ankle"]
            let a=rest(p+"knee")-rest(p+"hip"),b=rest(p+"ankle")-rest(p+"knee")
            let ab=simd_length(a),bc=simd_length(b),root=pelvis.simdPosition+hipRot.act(hip.simdPosition)
            let cycle=f.stride+(i==0 ? 0:pi)
            var u=cycle.truncatingRemainder(dividingBy:2*pi)/(2*pi)
            if u<0 {u+=1}
            let stance=u<0.5, swing=limit(2*u-1,0,1)
            let width:Float=0.144-(walking ? 0.034*gait:0)
            let idle=V(s*width,0,s*0.014)
            let step:Float=0.366
            let initial=V(s*width,0,stance ? step*(0.5-2*u):step*(-0.5+ease(swing)))
            let flat=state.travel+yaw.act(walking ? initial:idle)
            if reset {
                state.anchor[i]=flat;state.start[i]=flat;state.plantYaw[i]=yaw*ry(s*0.055*(1-gait))
                state.stance[i]=stance
            }
            if walking {
                if stance {
                    if !state.stance[i] {state.anchor[i]=state.end[i];state.plantYaw[i]=state.endYaw[i]}
                } else {
                    if state.stance[i] || reset || !state.walking {
                        state.start[i]=reset ? state.travel-direction*(swing*step)+yaw.act(V(s*width,0,-step*0.5)):state.anchor[i]
                        state.swingFrom[i]=(!state.walking && !reset) ? swing:0
                        state.swingLift[i]=(!state.walking && !reset) ? state.lift[i]:0
                        state.swingYaw[i]=state.plantYaw[i]
                        let remaining=(1-swing)*step
                        state.end[i]=state.travel+direction*remaining+yaw.act(V(s*width,0,step*0.5))
                        state.endYaw[i]=yaw
                    }
                    let advance=limit((swing-state.swingFrom[i])/max(0.001,1-state.swingFrom[i]),0,1)
                    state.anchor[i]=mixV(state.start[i],state.end[i],ease(advance))
                    state.plantYaw[i]=simd_slerp(state.swingYaw[i],state.endYaw[i],ease(advance))
                }
            } else {
                // Finish with two short replanting steps instead of sliding to idle.
                let dest=state.stopTime.isFinite && !reset ? state.stopEnd[i]:state.travel+yaw.act(idle)
                let stopU=limit((f.t-state.stopTime-(i==state.firstStop ? 0:0.24))/0.24,0,1)
                state.anchor[i]=state.stopTime.isFinite && !reset ? mixV(state.stopStart[i],dest,ease(stopU)):dest
                state.plantYaw[i]=state.stopTime.isFinite && !reset ? simd_slerp(state.stopYaw[i],state.stopEndYaw[i],ease(stopU)):yaw*ry(s*0.055)
            }
            state.stance[i]=stance
            let heel=limit(f[k+"heel"],0,1)
            // Negative pitch is heel strike, positive pitch rolls pressure onto the toes.
            let roll:Float = !walking ? 0:stance ? (-0.13*(1-ease(u/0.10))+0.27*ease((u-0.32)/0.18)):(0.27*(1-ease(swing/0.40))-0.13*ease((swing-0.68)/0.32))
            var pitch=limit(0.57*heel-0.45*f[k+"ankle"]+roll+0.24*jump,-0.43,0.68)
            let toeFlex=limit(f[k+"toes"]*0.43-0.42*heel-0.25*max(0,roll),-0.55,0.43)
            self[p+"subtalar"].simdOrientation=simd_quatf(angle:0,axis:axisX)
            for j in 0..<5 {
                let count=BodyMap.toeCount(j),digit=p+BodyMap.toeNames[j]+"."
                for m in 0..<count {
                    let amount:Float=m==0 ? 0.70:0.30/Float(count-1)
                    let name=digit+String(m+1)
                    let fine=f.direct[name] ?? 0
                    let flex=limit(toeFlex*amount*(1-Float(j)*0.045)+fine*(m==0 ? 0.48:0.39),-0.56,0.62)
                    self[name].simdOrientation=rx(flex)
                }
            }
            let advance=limit((swing-state.swingFrom[i])/max(0.001,1-state.swingFrom[i]),0,1)
            var clearance:Float=walking && !stance ? state.swingLift[i]*(1-ease(advance))+(0.045+0.042*gait)*f.clearanceGain*pow(sin(pi*advance),2):0
            if !walking && state.stopTime.isFinite && !reset {
                let stopU=limit((f.t-state.stopTime-(i==state.firstStop ? 0:0.24))/0.24,0,1)
                clearance=state.stopLift[i]*(1-ease(stopU))+0.035*pow(sin(pi*stopU),2)
            }
            state.lift[i]=clearance
            let ground=clearance+0.235*jump
            var foot=yaw.inverse.act(state.anchor[i]-state.travel)
            foot.y=0.156+ground
            let flex=limit(f[k+"hip"],-1,1),out=limit(f[k+"hipout"],-1,1),fold=limit(f[k+"knee"],-1,1)
            let active=soften(max(abs(flex),abs(out),abs(fold))*2)
            var pole=V(s*(0.06+0.15*duck),0,1)
            if active>0.0001 {
                let targetFlex=limit(flex*1.36+0.20*max(0,fold),-0.33,1.55)
                let targetBend=limit(1.97*fold+1.16*max(0,flex),0.045,2.28)
                let goal=rz(limit(out,-0.12,1)*0.80*s)*rx(-targetFlex)
                let ua=goal*pointTo(a,V(s*0.064,-1,0))
                let la=goal*rx(targetBend)*pointTo(b,V(s*0.055,-1,0))
                let fk=root+ua.act(a)+la.act(b)
                foot=mixV(foot,fk,active)
                let fkKnee=root+ua.act(a),line=simd_normalize(fk-root)
                let fkPole=fkKnee-root-line*simd_dot(fkKnee-root,line)
                if simd_length_squared(fkPole)>0.000001 {pole=mixV(pole,simd_normalize(fkPole),active)}
                pitch+=limit((targetBend-targetFlex)*0.60,-0.20,0.80)*active
            }
            let footYaw=active>0.01 ? ry(s*0.055):yaw.inverse*state.plantYaw[i]
            let desired=footYaw*rx(pitch)
            if active<0.001 {pole=footYaw.act(V(s*(0.06+0.15*duck),0,1))}
            let restNormal=simd_normalize(simd_cross(a,b))
            // Contact is solved after anatomical ankle limits and toe deformation.
            for pass in 0..<7 {
                let d=foot-root,dist=simd_length(d)
                let maxReach=sqrt(ab*ab+bc*bc+2*ab*bc*cos(0.045))
                let minReach=sqrt(ab*ab+bc*bc+2*ab*bc*cos(2.40))
                foot=root+d/max(dist,0.00001)*limit(dist,minReach,maxReach)
                let mid=joint(root,foot,pole,ab,bc)
                let normal=simd_normalize(simd_cross(mid-root,foot-mid))
                let upper=lowerSegmentRotation(a,mid-root,restNormal,normal)
                let lower=lowerSegmentRotation(b,foot-mid,restNormal,normal)
                var relative=lower.inverse*desired
                if relative.real<0 {relative=simd_quatf(vector:-relative.vector)}
                let twist=2*atan2(relative.imag.x,relative.real)
                let swingQ=relative*rx(-twist)
                let swingAngle=swingQ.angle
                let restrained=swingAngle>0.20 ? simd_slerp(simd_quatf(angle:0,axis:axisX),swingQ,0.20/swingAngle):swingQ
                relative=restrained*rx(limit(twist,-0.64,0.87))
                hip.simdOrientation=hipRot.inverse*upper
                knee.simdOrientation=upper.inverse*lower
                ankle.simdOrientation=relative
                let contact=state.lowest(self,i)
                soleHeight[i]=contact.point.y
                let targetHeight=active>0.001 ? max(ground,contact.point.y):ground
                var correction=V(0,targetHeight-contact.point.y,0)
                if active<0.001 {
                    let flatOffset=contact.restCenter-rest(p+"ankle")
                    let anchored=state.anchor[i]+state.plantYaw[i].act(V(flatOffset.x,0,flatOffset.z))
                    let actual=state.travel+yaw.act(contact.center)
                    let local=yaw.inverse.act(anchored-actual)
                    correction.x=local.x;correction.z=local.z
                }
                if simd_length_squared(correction)<0.0000000004 || pass==6 {break}
                foot+=correction
            }
            if active<0.001 {reachError=max(reachError,soleHeight[i]-ground)}
        }
        state.phase=f.stride;state.time=f.t;state.face=f.face;state.walking=walking;state.valid=true
        // A straight supporting leg cannot reach a lower floor: lower the shared
        // pelvis and resolve BOTH legs, so fixing one never pushes the other through it.
        if reachError>0.00003 && state.solvePass<3 {
            state.solving=true;state.solvePass+=1
            state.pelvisDrop+=min(0.12,reachError*1.12)
            lower(f)
        }
        state.solving=false
    }


    // Private helpers for lower(_:); keep these inside extension Avatar.
    // All distances use the existing metre bind pose.
    private func lowerSegmentRotation(_ rest:V,_ posed:V,_ restNormal:V,_ posedNormal:V)->simd_quatf {
        let r=simd_normalize(rest),p=simd_normalize(posed)
        let rb=simd_float3x3(columns:(restNormal,r,simd_cross(restNormal,r)))
        let pb=simd_float3x3(columns:(posedNormal,p,simd_cross(posedNormal,p)))
        return simd_quatf(pb*rb.transpose)
    }
    final class LowerFootContact:NSObject {
        let samples:[[FootContactVertex]]
        let usedBones:[[Int]]
        private var transforms:[simd_float4x4]
        var valid=false,walking=false,solving=false
        var pelvisDrop:Float=0,solvePass=0
        var phase:Float=0,time:Float=0,lastTravelTime:Float=0,stopTime:Float = -.infinity
        var firstStop=0
        var face:Float=0,stopTurn:Float=0
        var stopFacing=simd_quatf(angle:0,axis:V(0,1,0))
        var stopEnd=[V.zero,V.zero]
        var stopEndYaw=[simd_quatf(angle:0,axis:V(0,1,0)),simd_quatf(angle:0,axis:V(0,1,0))]
        var lift:[Float]=[0,0],stopLift:[Float]=[0,0],swingFrom:[Float]=[0,0],swingLift:[Float]=[0,0]
        var stopStart=[V.zero,V.zero]
        var travel=V.zero
        var anchor=[V.zero,V.zero],start=[V.zero,V.zero],end=[V.zero,V.zero]
        var stance=[true,false]
        var plantYaw=[simd_quatf(angle:0,axis:V(0,1,0)),simd_quatf(angle:0,axis:V(0,1,0))]
        var swingYaw=[simd_quatf(angle:0,axis:V(0,1,0)),simd_quatf(angle:0,axis:V(0,1,0))]
        var stopYaw=[simd_quatf(angle:0,axis:V(0,1,0)),simd_quatf(angle:0,axis:V(0,1,0))]
        var endYaw=[simd_quatf(angle:0,axis:V(0,1,0)),simd_quatf(angle:0,axis:V(0,1,0))]
        init(_ avatar:Avatar){
            samples=FootContactVertex.load(avatar,0.356)
            usedBones=samples.map{vertices in
                var ids=Set<Int>()
                for v in vertices {
                    for j in 0..<4 where v.weights[j]>0 {ids.insert(Int(v.ids[j]))}
                }
                return ids.sorted()
            }
            transforms=Array(repeating:matrix_identity_float4x4,count:avatar.joints.count)
            super.init()
        }
        func lowest(_ avatar:Avatar,_ side:Int)->(point:V,rest:V,center:V,restCenter:V){
            let inverse=avatar.pose.simdWorldTransform.inverse
            for id in usedBones[side] {transforms[id]=inverse*avatar.joints[id].simdWorldTransform}
            let matrices=transforms
            var result=V(0,Float.greatestFiniteMagnitude,0),source=V.zero
            var posed=[V]();posed.reserveCapacity(samples[side].count)
            for sample in samples[side] {
                let point=sample.posed(matrices)
                posed.append(point)
                if point.y<result.y {result=point;source=sample.p}
            }
            if !result.y.isFinite || samples[side].isEmpty {
                let p=BodyMap.prefixes[side]
                let q=inverse*avatar[p+"ankle"].simdWorldTransform*SIMD4<Float>(0,-0.156,0,1)
                result=V(q.x,q.y,q.z);source=avatar.rest(p+"ankle")-V(0,0.156,0)
            }
            var center=V.zero,restCenter=V.zero,total:Float=0
            for (i,point) in posed.enumerated() {
                let near=max(0,1-(point.y-result.y)/0.012),weight=near*near
                center+=point*weight;restCenter+=samples[side][i].p*weight;total+=weight
            }
            return (result,source,total>0 ? center/total:result,total>0 ? restCenter/total:source)
        }
    }

    private func expression(_ f:Frame){
        let t=f.t
        let blink=limit(f.blink,0,1)
        let op=0.5+0.27*sin(t*20.5)+0.23*sin(t*32.4+0.7)
        let spoken:Float=f.articulation>=0 ? f.articulation:f.talk*(0.03+0.53*op)
        let mouth=limit(max(0,f["jaw"])+spoken,0,1)
        self["jaw"].simdOrientation=rx(0.094*mouth)
        for (i,p) in BodyMap.prefixes.enumerated(){
            let l=self[p+"lid"],e=self[p+"eye"],lip=self[p+"lip"]
            let shut=max(f.sleep,blink,f["eyes"],f[i==0 ? "rwink":"lwink"])
            let s:Float=i==0 ? -1:1
            let ease=limit(shut,0,1)
            let adjust=V(f.eyeX*0.0022,-f.work*0.0011+f.eyeY*0.0010,0)
            l.simdScale.y=1-0.91*ease;e.simdScale.y=1-0.90*ease
            l.simdPosition=rest(p+"lid")-rest("head")+adjust+V(0,-0.002*ease,0.0003*ease)
            e.simdPosition=rest(p+"eye")-rest("head")+adjust+V(0,-0.002*ease,0.0003*ease)
            let round=limit(f.mouthRound,0,1),wide=limit(f.mouthWide,0,1)
            lip.simdPosition=rest(p+"lip")-rest("head") + V(
                s*(0.002*f["grin"]+0.0025*wide-0.0055*round),
                0.0045*f["grin"]-0.0007*round,0.004*round)
        }
    }
    private func hairDynamics(_ f:Frame,turn:Float,look:Float,bend:Float,nod:Float,lean:Float){
        let delta=limit(turn+look-lastYaw,-0.22,0.22)
        let dt=min(1/30,f.dt)
        hairV+=(-54*hairAngle-9*hairV)*dt+delta*1.73
        hairAngle=limit(hairAngle+hairV*dt,-0.24,0.24)
        lastYaw=turn+look
        for (i,p) in BodyMap.prefixes.enumerated(){
            let s:Float=i==0 ? -1:1
            for j in 0..<6{
                let w=Float(j)
                let wave=0.023*sin(f.t*2.32-w*0.62+s)
                let x=j==0 ? -0.64*nod+0.082*f.speed:0.025*f.speed+wave-0.036*bend
                let y=j==0 ? -0.44*look:-0.062*look
                let z=hairAngle*(j==0 ? 0.53:0.19)+0.021*f.speed*cos(f.stride-w*0.63)
                let relax:Float=j==0 ? -0.31*lean+0.021*s:0.005*s
                self[p+"tail"+String(j)].simdOrientation=q3(x,y,z+relax+wave*0.62)
            }
        }
    }
}
