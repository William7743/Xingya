import Foundation
import SceneKit
import simd

/// Screen axes follow the viewer: +X is their right, +Y up. The explicit
/// choice of anatomical hand stays fixed until the caller starts or stops it.
enum LiveReachHand:Int {
    case right=0,left=1
    var key:String {self == .right ? "r":"l"}
    var prefix:String {BodyMap.prefixes[rawValue]}
    var outward:Float {self == .right ? -1:1}
}

/// Pointer motion is numerical and independent of any device or window.
/// The caller supplies a normalized target. Eye/head and finger commands
/// use Frame; the exact-tip option uses the Avatar's existing anatomical IK.
final class LiveReachController {
    enum Method:Equatable {case spaceGoal,tipIK}
    private enum Phase:Equatable {case idle,entering,following,withdrawing,releasing}
    private unowned let body:Avatar
    let method:Method
    private(set) var hand:LiveReachHand = .right
    private var phase:Phase = .idle
    private var elapsed:Float=0,releaseFrom:Float=1
    private(set) var strength:Float=0
    private(set) var rawTarget=SIMD2<Float>.zero
    private(set) var gaze=SIMD2<Float>.zero
    private(set) var intended=V.zero,command=V.zero
    private(set) var reached=V.zero
    private var palmCorrection=V.zero
    private var velocity=V.zero
    private var wristRotation:simd_quatf?
    var engaged:Bool {phase != .idle}
    var following:Bool {phase == .following}

    init(_ body:Avatar,method:Method = .tipIK){self.body=body;self.method=method}

    /// One consistent chest-front plane. For each hand, 0 is the sternum
    /// center; its own side has more space than the opposite side. The
    /// asymmetric ranges are mirrored, keeping extreme reaches feasible.
    static func map(_ point:SIMD2<Float>,hand:LiveReachHand)->V {
        let x=finiteClamp(point.x),y=finiteClamp(point.y)
        let width:Float=x*hand.outward>=0 ? 0.42:0.18
        return V(x*width,0.055+y*0.24,0.37)
    }

    func start(hand:LiveReachHand,target:SIMD2<Float> = .zero){
        self.hand=hand
        rawTarget=SIMD2(Self.finiteClamp(target.x),Self.finiteClamp(target.y))
        command=home;intended=Self.map(rawTarget,hand:hand)
        palmCorrection = .zero;velocity = .zero;wristRotation=nil
        strength=0;elapsed=0;releaseFrom=1;phase = .entering
    }

    func update(_ point:SIMD2<Float>,lift:Float=0){
        rawTarget=SIMD2(Self.finiteClamp(point.x),Self.finiteClamp(point.y))
        intended=Self.map(rawTarget,hand:hand)
        if lift.isFinite {intended.z-=limit(lift,0,0.037)}
    }

    /// Ordinary stop withdraws to the same-side anterior space before
    /// releasing. An interrupting explicit action can instead call reset()
    /// after capturing the currently displayed pose for its own transition.
    func stop(){
        guard phase == .entering || phase == .following else{return}
        elapsed=0;phase = .withdrawing
    }
    func reset(){phase = .idle;strength=0;elapsed=0;wristRotation=nil;palmCorrection = .zero;velocity = .zero}

    private static func finiteClamp(_ n:Float)->Float {n.isFinite ? limit(n,-1,1):0}
    private var home:V {V(hand.outward*0.25,0.04,0.37)}
    private var indexTip:SCNNode {body.hands[hand.rawValue].joints[hand.prefix+"index.dip"]!}
    private var wrist:SCNNode {body[hand.prefix+"wrist"]}
    private let palmLocal=V(0,-0.048,0.0145),tipLocal=V(0,-0.0205,0)

    private func advanceToward(_ target:V,dt:Float){
        let delta=target-command,distance=simd_length(delta)
        let rate:Float=19,top:Float=1.18,acceleration:Float=7
        let speed=min(top,rate*distance,sqrt(2*acceleration*distance))
        let desired=delta*(speed/max(distance,0.000001))
        let difference=desired-velocity,length=simd_length(difference)
        velocity+=difference*min(1,acceleration*dt/max(length,0.000001))
        let movement=velocity*dt
        if distance<0.008 && simd_dot(movement,delta)>=distance*distance {
            command=target;velocity = .zero
        }else {command+=movement}
    }

    /// Call before EmbodiedMotor.step. Only the selected hand and gaze
    /// channels are authored; unrelated torso/legs/other hand controls remain.
    func prepare(_ input:Frame)->Frame {
        guard engaged else{return input}
        let dt=input.dt.isFinite ? limit(input.dt,0,0.065):0
        var f=input
        elapsed+=dt
        let lookTarget=(phase == .withdrawing || phase == .releasing) ? SIMD2<Float>.zero:rawTarget
        gaze+=(lookTarget-gaze)*(1-exp(-dt*25))
        switch phase {
        case .entering:
            strength=ease(elapsed/0.72)
            if elapsed>=0.45 {advanceToward(intended,dt:dt)}
            if elapsed>=0.72 {phase = .following;elapsed=0}
        case .following:
            strength=1;advanceToward(intended,dt:dt)
        case .withdrawing:
            advanceToward(home,dt:dt)
            if simd_length(command-home)<0.025 || elapsed>=0.62 || strength<0.2 {
                releaseFrom=strength;phase = .releasing;elapsed=0
            }
        case .releasing:
            strength=releaseFrom*(1-ease(elapsed/0.72))
            if elapsed>=0.72 {reset();return input}
        case .idle:return input
        }
        let key=hand.key
        let arm:Set<String>=["shoulder","spread","elbow","twist","wrist","wristout","fist","thumb","index","middle","ring","little","splay","wave"]
        for channel in Array(f.values.keys) {
            if channel==(hand == .right ? "right":"left") ||
                (channel.hasPrefix(key) && (Score.goalKeys.contains(channel) || Score.offsetKeys.contains(channel) ||
                    arm.contains(String(channel.dropFirst())) || JointTracks.fingers.keys.contains(channel))) {
                f.values.removeValue(forKey:channel)
            }
        }
        f.dx=gaze.x*0.88;f.dy=gaze.y*0.88
        f.values["yaw"]=gaze.x*0.18;f.values["nod"] = -gaze.y*0.22
        f.values[key+"index"] = -0.98*strength
        f.values[key+"thumb"]=0.23*strength
        f.values[key+"middle"]=0.48*strength
        f.values[key+"ring"]=0.56*strength
        f.values[key+"little"]=0.60*strength
        f.values[key+"splay"]=0.035*strength
        if method == .spaceGoal {
            let root=body.torso
            let actual=indexTip.simdConvertPosition(tipLocal,to:root)-wrist.simdConvertPosition(palmLocal,to:root)
            palmCorrection+=(actual-palmCorrection)*(1-exp(-dt*10))
            let shoulder=body[hand.prefix+"shoulder"].simdConvertPosition(.zero,to:root)
            let center=shoulder+V(hand.outward*0.11,-0.10,0.23)
            let offset=(command-palmCorrection-center)/0.45
            f.values[key+"tospace"]=strength
            f.values[key+"offx"]=limit(offset.x,-1,1)
            f.values[key+"offy"]=limit(offset.y,-1,1)
            f.values[key+"offz"]=limit(offset.z,-1,1)
        }
        return f
    }

    private func unit(_ v:V,_ fallback:V)->V {
        simd_length_squared(v)>0.0000001 ? simd_normalize(v):fallback
    }

    private func targetOrientation(_ offset:V,_ pole:V)->simd_quatf {
        let shoulder=body[hand.prefix+"shoulder"].simdConvertPosition(.zero,to:body.torso)
        let upper=simd_length(body.rest(hand.prefix+"shoulder")-body.rest(hand.prefix+"elbow"))
        let lower=simd_length(body.rest(hand.prefix+"elbow")-body.rest(hand.prefix+"wrist"))
        // Treat the extended index as part of the distal chain to align its
        // pointing direction with the forearm, avoiding an extreme wrist bend.
        let distal=lower+simd_length(offset)
        let delta=command-shoulder
        let ray=unit(delta,V(0,0,1))
        let distance=limit(simd_length(delta),abs(upper-distal)+0.01,upper+distal-0.004)
        let along=(upper*upper+distance*distance-distal*distal)/(2*distance)
        let radial=unit(pole-ray*simd_dot(pole,ray),V(hand.outward,0,0))
        let elbow=shoulder+ray*along+radial*sqrt(max(0,upper*upper-along*along))
        let finger=unit(command-elbow,ray)
        let reference=V(0,-0.88,0.47)
        let z=unit(reference-finger*simd_dot(reference,finger),V(0,0,1))
        let y = -finger
        let x=unit(simd_cross(y,z),V(1,0,0))
        let orientation=simd_quatf(simd_float3x3(columns:(x,y,simd_cross(x,y))))
        // The actual index is not exactly the wrist's local -Y axis.
        let straighten=simd_quatf(from:unit(offset,V(0,-1,0)),to:V(0,-1,0))
        return simd_normalize(orientation*straighten)
    }

    /// Call after the ordinary GoalSolver in the motor's post callback.
    /// In exact-tip mode no space goal was added to Frame, so this is a
    /// single solve from the normally animated base pose.
    func apply(_ posed:Frame){
        guard engaged else{return}
        if method == .tipIK && strength>0.00001 {
            let pole=V(hand.outward*0.82,-0.70,0.55)
            let offset=indexTip.simdConvertPosition(tipLocal,to:wrist)
            let target=targetOrientation(offset,pole)
            let old=wristRotation ?? body.torso.simdWorldOrientation.inverse*wrist.simdWorldOrientation
            let angle=2*acos(limit(abs(simd_dot(old.vector,target.vector)),0,1))
            let dt=posed.dt.isFinite ? limit(posed.dt,0,0.065):0
            let rotation=simd_slerp(old,target,min(1,dt*6/max(angle,0.00001)))
            wristRotation=rotation
            _=body.solveHand(hand.rawValue,command,rotation,offset,pole,strength)
        }
        reached=indexTip.simdConvertPosition(tipLocal,to:body.torso)
    }
}
