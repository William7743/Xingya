import Foundation
import SceneKit
import simd

/// Kinematic postural feedback, called AFTER Avatar.draw. Outputs are absolute
/// corrections for the NEXT frame, never deltas to accumulate into user tracks.
/// Sources and limits: QA/balance/README.md. This is not a rigid-body simulator.
final class PosturalBalance {
    private(set) var bias:Float=0       // metres, anatomical left positive
    private(set) var lean:Float=0       // existing lean track; positive tilts right
    private(set) var instability:Float=0
    private(set) var centerOfMass=SIMD3<Float>.zero
    private(set) var supportPolygon=[SIMD2<Float>]()
    private(set) var margin:Float=0
    private(set) var contactCount=0

    private typealias P=SIMD3<Float>
    private typealias H=SIMD2<Float>
    private weak var owner:Avatar?
    private var vertices=[[FootContactVertex](),[FootContactVertex]()]
    private var contact=[false,false]
    private var valid=false,time:Float=0,phase:Float=0
    private var origin=P.zero,lastCOM=P.zero,velocity=P.zero
    private var biasVelocity:Float=0,leanVelocity:Float=0
    init(){}

    func sense(_ avatar:Avatar,_ frame:Frame) {
        if owner !== avatar {owner=avatar;cacheSoles(avatar);valid=false;bias=0;lean=0;instability=0}
        let elapsed=frame.t-time
        if valid && abs(elapsed)<0.000001 {return}
        let reset = !valid || elapsed<0 || elapsed>0.20 || abs(frame.stride-phase)>Float.pi
        let dt=clamp(reset ? frame.dt:elapsed,1/240,1/20)
        if reset {origin = .zero;velocity = .zero;biasVelocity=0;leanVelocity=0;contact=[false,false]}
        let yaw=avatar.pose.simdOrientation
        let forward:P=abs(frame.face)>0.1 ? P(frame.face>0 ? 1:-1,0,0):yaw.act(P(0,0,1))
        if !reset {origin+=forward*max(0,frame.stride-phase)*(0.366/Float.pi)}
        let inverse=avatar.pose.simdWorldTransform.inverse
        let transforms=avatar.joints.map{inverse*$0.simdWorldTransform}
        func point(_ name:String)->P {xyz(transforms[avatar.map[name]].columns.3)}
        func attached(_ name:String,_ offset:P)->P {xyz(transforms[avatar.map[name]]*SIMD4<Float>(offset,1))}
        func blend(_ a:P,_ b:P,_ fraction:Float)->P {a+(b-a)*fraction}
        // de Leva (1996), female reference set. Paired limb masses are per limb.
        // The model's crown, palm and heel points are explicit landmark proxies.
        let hips=(point("R.hip")+point("L.hip"))*0.5,cervical=point("C7")
        let crown=attached("head",P(0,0.188,-0.015))
        var mass:Float=0,weighted=P.zero
        func add(_ p:P,_ m:Float){weighted+=p*m;mass+=m}
        add(blend(crown,cervical,0.4841),0.0668)
        add(blend(cervical,hips,0.4964),0.4257)
        for p in BodyMap.prefixes {
            add(blend(point(p+"shoulder"),point(p+"elbow"),0.5754),0.0255)
            add(blend(point(p+"elbow"),point(p+"wrist"),0.4559),0.0138)
            add(attached(p+"wrist",P(0,-0.059,0)),0.0056)
            add(blend(point(p+"hip"),point(p+"knee"),0.3612),0.1478)
            add(blend(point(p+"knee"),point(p+"ankle"),0.4352),0.0481)
            let heel=attached(p+"ankle",P(0,-0.095,-0.065))
            let toe=(attached(p+"hallux.2",P(0,0,0.0325))+attached(p+"toe2.3",P(0,0,0.0207)))*0.5
            add(blend(heel,toe,0.4014),0.0129)
        }
        centerOfMass=weighted/max(mass,0.001)
        guard centerOfMass.x.isFinite,centerOfMass.y.isFinite,centerOfMass.z.isFinite else {
            relax(dt:dt);valid=false;return
        }
        var patches=[[H](),[H]()]
        for side in 0..<2 {
            let height=avatar.soleHeight[side]
            contact[side]=height.isFinite && height < (contact[side] ? 0.009:0.003)
            for v in vertices[side] {
                let p=v.posed(transforms)
                // A 4 mm compliant contact layer preserves the real heel/toe patch.
                if p.y<=height+0.004 {patches[side].append(H(p.x,p.z))}
            }
        }
        contactCount=contact.filter{$0}.count
        supportPolygon=hull((0..<2).filter{contact[$0]}.flatMap{patches[$0]})
        // Remove our known static pose contribution before differentiating. This
        // prevents the one-frame correction itself from becoming a new disturbance.
        var neutral=centerOfMass
        neutral.x-=0.78*frame.balance-0.060*lean
        let worldNeutral=origin+yaw.act(neutral)
        if !reset {
            let measured=(worldNeutral-lastCOM)/dt
            let bounded=P(clamp(measured.x,-1.5,1.5),0,clamp(measured.z,-1.5,1.5))
            velocity+=(bounded-velocity)*(1-exp(-dt/0.12))
        }
        lastCOM=worldNeutral;time=frame.t;phase=frame.stride;valid=true
        let height=clamp(centerOfMass.y,0.45,1.25)
        let prediction=yaw.inverse.act(velocity)*sqrt(height/9.81)
        let actualXCOM=H(centerOfMass.x+prediction.x,centerOfMass.z+prediction.z)
        margin=signedMargin(actualXCOM,supportPolygon)
        let walking=clamp(abs(frame.speed),0,1)
        let corridor=walking>0.06 ? hull(patches.flatMap{$0}):supportPolygon
        // Planned gait may intentionally leave the instantaneous support polygon.
        // Keep raw margin available, but assess the next-foot capture corridor.
        let assessmentMargin=walking>0.06 ? signedMargin(actualXCOM,corridor):margin
        let intentionalFlight=frame["jump"]>0.015
        let risk:Float=contactCount==0 ? (intentionalFlight ? 0.15:1):clamp((0.012-assessmentMargin)/0.10,0,1)
        instability+=(risk-instability)*(1-exp(-dt/0.18))
        guard contactCount>0,!intentionalFlight,supportPolygon.count>=3 else {relax(dt:dt);return}

        // During gait, upcoming foot placement handles the alternating support
        // phase. Correct only slow drift over the two-foot corridor, not each step.
        let z=neutral.z+prediction.z
        let zMin=corridor.map{$0.y}.min() ?? 0,zMax=corridor.map{$0.y}.max() ?? 0
        // Fore/aft error cannot be corrected by either lateral actuator. Do not
        // turn a sagittal (e.g. tiptoe) deficit into an arbitrary sideward shift.
        let interval:(Float,Float)
        if walking>0.06 || z<zMin || z>zMax {
            interval=(corridor.map{$0.x}.min() ?? 0,corridor.map{$0.x}.max() ?? 0)
        } else {interval=slice(corridor,z)}
        let width=max(0,interval.1-interval.0),padding=min(0.010,width*0.15)
        let x=neutral.x+clamp(prediction.x,-0.045,0.045)
        let destination=clamp(x,interval.0+padding,interval.1-padding)
        let error=destination-x
        // Respect authored lean/bow: residual small assistance, never cancel a pose.
        let authoredLean=clamp(frame["lean"]-lean,-1,1)
        let permission=(1-0.86*abs(authoredLean))*(1-0.55*clamp(abs(frame["bend"]),0,1))
        let activity=1-0.84*walking
        let maxBias:Float=0.030*permission*activity,maxLean:Float=0.17*permission*activity
        let targetBias=clamp(error*0.88/0.78,-maxBias,maxBias)
        let targetLean=clamp(-(error-0.78*targetBias)/0.060,-maxLean,maxLean)
        let omega:Float=walking>0.06 ? 3.0:5.0
        spring(&bias,&biasVelocity,targetBias,omega,dt,0.045,0.030)
        spring(&lean,&leanVelocity,targetLean,omega,dt,0.30,0.17)
    }

    private func relax(dt:Float){
        spring(&bias,&biasVelocity,0,6,dt,0.06,0.03)
        spring(&lean,&leanVelocity,0,6,dt,0.40,0.17)
    }
    private func spring(_ value:inout Float,_ speed:inout Float,_ target:Float,_ omega:Float,_ dt:Float,_ rate:Float,_ bound:Float){
        let delta=value-target,j=speed+omega*delta,e=exp(-omega*dt)
        let next=target+(delta+j*dt)*e
        speed=(speed-omega*j*dt)*e
        let requested=next-value,change=clamp(requested,-rate*dt,rate*dt)
        value=clamp(value+change,-bound,bound)
        if abs(change-requested)>0.000001 {speed=change/dt}
        if abs(value)>=bound && value*speed>0 {speed=0}
    }
    private func cacheSoles(_ avatar:Avatar){
        vertices=FootContactVertex.load(avatar,0.070)
    }
    private func hull(_ points:[H])->[H]{
        let p=points.sorted{$0.x==$1.x ? $0.y<$1.y:$0.x<$1.x}
        guard p.count>2 else{return p}
        func cross(_ a:H,_ b:H,_ c:H)->Float{let x=b-a,y=c-a;return x.x*y.y-x.y*y.x}
        var lo=[H](),hi=[H]()
        for x in p {while lo.count>1 && cross(lo[lo.count-2],lo.last!,x)<=0 {lo.removeLast()};lo.append(x)}
        for x in p.reversed(){while hi.count>1 && cross(hi[hi.count-2],hi.last!,x)<=0 {hi.removeLast()};hi.append(x)}
        lo.removeLast();hi.removeLast();return lo+hi
    }
    private func signedMargin(_ p:H,_ polygon:[H])->Float{
        guard polygon.count>=3 else{return -0.10}
        var margin=Float.greatestFiniteMagnitude
        for i in polygon.indices {
            let a=polygon[i],b=polygon[(i+1)%polygon.count],edge=b-a
            let d=(edge.x*(p.y-a.y)-edge.y*(p.x-a.x))/max(simd_length(edge),0.000001)
            margin=min(margin,d)
        }
        return margin
    }
    private func slice(_ polygon:[H],_ y:Float)->(Float,Float){
        var xs=[Float]()
        for i in polygon.indices {
            let a=polygon[i],b=polygon[(i+1)%polygon.count]
            if abs(a.y-y)<0.00001 {xs.append(a.x)}
            if (a.y<y && b.y>y) || (b.y<y && a.y>y) {xs.append(a.x+(b.x-a.x)*(y-a.y)/(b.y-a.y))}
        }
        if let lo=xs.min(),let hi=xs.max(){return (lo,hi)}
        return (polygon.map{$0.x}.min() ?? 0,polygon.map{$0.x}.max() ?? 0)
    }
    private func clamp(_ x:Float,_ a:Float,_ b:Float)->Float{max(a,min(b,x))}
    private func xyz(_ v:SIMD4<Float>)->P{P(v.x,v.y,v.z)}
}
