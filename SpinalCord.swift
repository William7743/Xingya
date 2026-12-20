import SceneKit
import simd

/// A phenomenological sensorimotor controller. Units are normalized activations,
/// not measured human potentials. No segment in this controller is claimed to
/// be homologous to a fly cell. For the sources and assumptions see NERVES.md.
private struct OpponentPool {
    private(set) var flexor:Float=0,extensor:Float=0
    private var adaptF:Float=0,adaptE:Float=0
    var net:Float {flexor-extensor}
    var level:Float {max(flexor,extensor)}
    mutating func tick(_ target:Float,_ load:Float,_ stretch:Float,_ dt:Float){
        let tone=0.14*load
        let excite=target+0.19*stretch
        let plus=limit(max(0,excite)+tone-0.37*extensor-0.08*adaptF,0,1)
        let minus=limit(max(0,-excite)+tone-0.37*flexor-0.08*adaptE,0,1)
        let alpha=1-exp(-dt/0.034)
        flexor+=alpha*(plus-flexor);extensor+=alpha*(minus-extensor)
        let beta=1-exp(-dt/0.42)
        adaptF+=beta*(flexor-adaptF);adaptE+=beta*(extensor-adaptE)
    }
}
private struct Receptor {
    let node:N,region:Int,sensitivity:Float
    var prior=simd_quatf(angle:0,axis:V(1,0,0))
    var zero=simd_quatf(angle:0,axis:V(1,0,0))
    var valid=false
    mutating func sample(_ dt:Float)->(Float,Float) {
        let q=node.simdOrientation
        if !valid {prior=q;zero=q;valid=true}
        var delta=prior.inverse*q
        if delta.real<0 {delta=simd_quatf(vector:-delta.vector)}
        let length=2*simd_length((zero.inverse*q).imag)
        let rate=2*delta.imag/max(0.004,dt)
        prior=q
        // Local rotation and rate estimate the change of length of antagonist
        // tendons. A velocity component damps overly rapid changes next frame.
        let magnitude=limit(sensitivity*(0.31*length+0.071*simd_length(rate)),0,1)
        return (magnitude,limit(-rate.x*sensitivity*0.13,-1,1))
    }
}
private struct Sole {
    private(set) var grounded=true,pressure:Float=0,impact:Float=0
    private var last:Float=0,flight:Float=0
    mutating func sample(_ h:Float,_ dt:Float,_ load:Float)->Bool {
        let speed=limit((last-h)/dt,-2,2)
        var landing=false
        if grounded && h>0.012 {grounded=false;flight=0}
        if !grounded {
            flight+=dt
            if h<=0.003 {
                grounded=true;landing=flight>=0.040
                if landing {impact=min(1,0.40+max(0,speed)*0.81)}
            }
        }
        last=h
        impact*=exp(-dt*9.3)
        let target=grounded ? limit(load*(1-45*max(0,h))+0.65*impact,0,1):0
        pressure+=(target-pressure)*(1-exp(-dt*32))
        return landing
    }
}
final class SpinalCord {
    private var receptors=[Receptor]()
    private var pools=[OpponentPool](repeating:OpponentPool(),count:12)
    private var left=Sole(),right=Sole()
    private var stretch=[Float](repeating:0,count:12),raw=[Float](repeating:0,count:12)
    private(set) var descending=[Float](repeating:0,count:12)
    private(set) var ascending=[Float](repeating:0,count:12)
    private(set) var pace:Float=1,breath:Float=0,arousal:Float=0,shift:Float=0
    private(set) var strikes=(left:false,right:false)
    private(set) var vestibular:Float=0
    private var previousHead=V(0,1,0),previousTurn:Float=0
    private var scan:Float=0,reserve:Float=0,settle:Float=0,reflect:Float=0
    var pressures:(Float,Float) {(left.pressure,right.pressure)}
    var receptorCount:Int {receptors.count}
    var balanceBias:Float=0,balanceLean:Float=0,instability:Float=0
    private static func zone(_ name:String)->Int? {
        if name=="jaw" {return 0}
        if name=="head" || name.hasPrefix("C") {return 1}
        if name.hasPrefix("T") {return 2}
        if name=="pelvis" || name.hasPrefix("L") && !name.hasPrefix("L.") {return 3}
        let l=name.hasPrefix("L.")
        let part=String(name.dropFirst(2))
        if part.hasPrefix("tail"){return nil}
        if ["eye","lid","lip"].contains(part){return 0}
        if ["clavicle","scapula","shoulder"].contains(part){return l ? 4:6}
        if ["elbow","radius","wrist"].contains(part){return l ? 5:7}
        if part=="hip"{return l ? 8:10}
        return l ? 9:11
    }
    init(_ avatar:Avatar){
        for (index,b) in avatar.map.bones.enumerated(){
            guard let zone=Self.zone(b.name) else{continue}
            let gain:Float = zone==2 || zone==3 ? 5:zone==1 ? 2:1
            receptors.append(Receptor(node:avatar.joints[index],region:zone,sensitivity:gain))
        }
        for (index,hand) in avatar.hands.enumerated(){
            for key in hand.jointNames {
                if let n=hand.joints[key] {receptors.append(Receptor(node:n,region:index==1 ? 5:7,sensitivity:0.83))}
            }
        }
    }

    // Called before pose solving. The caller retains a separate unmodified input,
    // so postural corrections cannot accumulate or change explicit command goals.
    func drive(_ rawFrame:Frame, feedback a:AfferentBridge, manual:Bool,still:Bool=false)->Frame {
        var f=rawFrame
        let dt=limit(f.dt,0.004,0.065),step=limit(abs(f.speed),0,1)
        let awake=1-limit(f.sleep,0,1),free:Float=still || manual ? 0:awake
        let turnChange=limit((f.face-previousTurn)/dt,-6,6)
        previousTurn=f.face
        let effort=limit(0.78*step+0.28*f.work+0.25*f.talk+0.35*abs(f["squat"])+f.alert,0,1)
        arousal+=(effort-arousal)*(1-exp(-dt*(effort>arousal ? 3.0:0.48)))
        breath+=(1.38+0.53*arousal+0.16*awake+0.078*sin(breath*0.43))*dt
        f.breathing=sin(breath+0.12*sin(breath))
        // A slow attention variable rises only when quiet, is consumed by an
        // change of focus, and is interrupted by user input and sensory surprises.
        let quiet=free*(1-step)*(1-f.work)*(1-f.alert)*(1-f.talk)
        let interest=limit(abs(f.dx)+abs(f.dy)*0.33,0,1)
        reserve=limit(reserve+dt*(0.061*quiet*(1-interest)-0.42*(1-quiet)-0.48*reflect),0,1)
        if reserve>0.88 && quiet>0.9 {scan=1}
        if reserve<0.17 || quiet<0.74 {scan=0}
        reflect+=(scan-reflect)*(1-exp(-dt*(scan>0 ? 3.2:5.3)))
        f.work=max(f.work,reflect*free*0.43)
        f.dy=f.dy*(1-0.67*reflect*free)-0.17*reflect*free

        let impact=left.impact+right.impact
        let motorBias=a.footLeft-a.footRight
        let recovery=limit(max(a.footLeft,a.footRight),0,1)
        let base=1-0.092*recovery-0.048*impact-0.096*instability
        pace+=(limit(base,0.79,1.035)-pace)*(1-exp(-dt*14))
        // Small protective withdrawal when the graph returns MDN spikes.
        let recoil=free*a.reverse
        f.alert=max(f.alert,recoil*0.79)
        f.dx=limit(f.dx-0.44*a.edgeSign*recoil,-1,1)
        let leanTarget=(left.pressure-right.pressure)*0.051*step+0.085*motorBias
        shift+=(leanTarget-shift)*(1-exp(-dt*13))
        let permission=still ? Float(0):awake
        let sway=permission*(0.52+0.48*free)
        let support=limit(abs(f["lknee"])+abs(f["rknee"])+step,0,1)
        f.balance=permission*limit(balanceBias+0.006*shift,-0.034,0.034)
        f.values["lean"]=limit(f["lean"]+sway*(balanceLean-shift),-1,1)
        let compensate=limit(-0.52*vestibular-0.036*turnChange,-0.22,0.22)
        f.values["tilt"]=limit(f["tilt"]+free*compensate+permission*shift*0.38,-1,1)
        f.values["bend"]=limit(f["bend"]+0.042*impact*permission-0.08*recoil,-1,1)
        f.values["yaw"]=limit(f["yaw"]-0.018*turnChange*free*(1-step*0.68),-1,1)
        let face=max(f.blink,max(0,f.articulation),f["eyes"],f["lwink"],f["rwink"],f["jaw"],abs(f.eyeX)*0.50)
        let neck=max(abs(f.dx),abs(f.dy),abs(f["yaw"]),abs(f["nod"]),abs(f["tilt"]),0.11*abs(turnChange))
        let chest=max(0.12*abs(f.breathing),abs(f["chest"]),abs(f["bend"]),f.work*0.4,abs(f["lean"]),step*0.33)
        let hips=max(step*0.64,abs(f["squat"]),abs(f["jump"]),0.46*instability,0.43*support)
        var target:[Float]=[face,neck,chest,hips,0,0,0,0,0,0,0,0]
        for side in 0..<2 {
            let leftSide=side==0,k=leftSide ? "l":"r",i=side*2
            // Phase is locked to real translation so a stalled desktop window
            // cannot walk in place. Contralateral arm / leg drive is reciprocal.
            let cycle=f.stride+(leftSide ? pi:0)
            let leg=step*cos(cycle)
            let foot=leftSide ? left:right
            let hand=max(abs(f[k+"elbow"]),abs(f[k+"fist"]),abs(f[k+"wave"]),abs(f[k+"wrist"]),abs(f[k+"splay"]))
            let arm=max(f[leftSide ? "left":"right"],abs(f[k+"spread"]),abs(f[k+"shoulder"]),f.work*0.76,f.alert*0.8)
            let thigh=max(abs(f[k+"hip"]),abs(f[k+"hipout"]),abs(f[k+"knee"])*0.7,abs(f["squat"]))
            let shin=max(abs(f[k+"knee"]),abs(f[k+"ankle"]),abs(f[k+"toes"]),abs(f[k+"heel"]),abs(f["jump"]))
            target[4+i]=arm>0.04 ? arm:-0.56*leg
            target[5+i]=hand>0.02 ? hand:max(arm*0.68,f.work*0.8)+0.22*abs(leg)
            target[8+i]=thigh>0.01 ? thigh:leg*0.86
            target[9+i]=shin>0.01 ? shin:step*(foot.grounded ? -0.42:0.74)+foot.impact*0.5
        }
        for (key,v) in f.values where abs(v)>0.002 {
            if let id=JointTracks.fingers[key] ?? JointTracks.toes[key] ?? JointTracks.spine[key] {
                let region=JointTracks.fingers[key] != nil ? (id.hasPrefix("L.") ? 5:7):(Self.zone(id) ?? 2)
                if abs(v)>abs(target[region]) {target[region]=v}
            }else if key.count>1,let side=key.first,side=="l" || side=="r",
                     ["thumb","index","middle","ring","little","twist","wristout"].contains(String(key.dropFirst())) {
                let i=side=="l" ? 5:7
                if abs(v)>abs(target[i]) {target[i]=v}
            }
        }
        for i in 0..<12 {
            let load:Float=i==9 ? left.pressure:i==11 ? right.pressure:0.22*ascending[i]
            pools[i].tick(target[i],load,stretch[i],dt)
            descending[i]=limit(pools[i].level,0,1)
        }
        // Short-latency postural and antagonist contributions. The fine joint
        // channels and the explicit direction of a user's command take priority.
        let ext=0.5*(pools[9].net+pools[11].net)
        f.clearanceGain=limit(1+0.11*recovery+0.046*ext+0.045*instability,0.92,1.18)
        f.sweepBias=V(-0.013*pools[6].net,-0.013*pools[4].net,0)*step
        f.values["chest"]=limit(f["chest"]+sway*0.039*(pools[6].net-pools[4].net),-1,1)
        let settleGoal:Float=(quiet>0.75 && interest<0.31 && reflect<0.1) ? 1:0
        settle+=(settleGoal-settle)*(1-exp(-dt*2.0))
        let relax=settle*free
        f.values["lshoulder"]=limit(f["lshoulder"]+0.062*relax*f.breathing,-1,1)
        f.values["rshoulder"]=limit(f["rshoulder"]+0.043*relax*f.breathing,-1,1)
        f.values["rfist"]=limit(f["rfist"]+0.038*relax*(1+sin(0.68*breath)),-1,1)
        f.values["lfist"]=limit(f["lfist"]+0.032*relax*(1+cos(0.55*breath)),-1,1)
        return f
    }

    // All inputs here are observed after actual IK and skin contact. They can
    // influence only future frames, preventing an instantaneous algebraic loop.
    func sense(_ avatar:Avatar,_ f:Frame) {
        let dt=limit(f.dt,0.004,0.065)
        for i in 0..<12 {raw[i]=0;stretch[i]=0}
        for j in receptors.indices {
            let region=receptors[j].region
            let (magnitude,rate)=receptors[j].sample(dt)
            raw[region]=max(raw[region],magnitude)
            if abs(rate)>abs(stretch[region]) {stretch[region]=rate}
        }
        let head=avatar["head"].simdConvertVector(V(0,1,0),to:avatar.pose)
        let tilt=atan2(-head.x,max(0.18,head.y))
        let deflect=limit(tilt-0.013*(head.x-previousHead.x)/dt,-0.72,0.72)
        vestibular+=(deflect-vestibular)*(1-exp(-dt*17))
        previousHead=head
        let l=avatar.soleHeight[1],r=avatar.soleHeight[0]
        let roll=limit(avatar["pelvis"].simdPosition.x*2.5,-0.34,0.34)
        strikes.left=left.sample(l,dt,r>0.012 ? 1:0.50+roll)
        strikes.right=right.sample(r,dt,l>0.012 ? 1:0.50-roll)
        raw[0]=max(raw[0],f.blink,abs(f.eyeX)*0.7,abs(f.eyeY)*0.7,f["eyes"],f["lwink"],f["rwink"],max(0,f.articulation))
        raw[1]=max(raw[1],min(1,abs(vestibular)*2.1))
        raw[3]=max(raw[3],instability,abs(roll))
        raw[9]=max(raw[9],0.50*left.pressure,left.impact)
        raw[11]=max(raw[11],0.50*right.pressure,right.impact)
        for i in 0..<12 {ascending[i]+=(limit(raw[i],0,1)-ascending[i])*(1-exp(-dt*(raw[i]>ascending[i] ? 33:9)))}
    }
}
