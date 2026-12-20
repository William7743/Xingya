import Foundation
import SceneKit
import simd

/// Optional, only supplied by the desktop character for her own inventions.
/// This keeps the shared arm solver usable without the leg/contact subsystem.
protocol DuetPosture:AnyObject {
    func prepare(_ input:Frame,target:TwinFlight.Target,strength:Float,active:Bool)->Frame
    func beginHandoff()
}

/// One coordinated, two-arm learned spatial movement. The two targets are
/// independently supplied in each arm's normalized *own-side* workspace.
/// The learned body map supplies both commands; actual skeletal observations
/// supply the feedback, error measurements, safety checks and luminous traces.
final class TwinFlight:FingerMotion {
    typealias Target=(left:V,right:V)
    // FingerMotion has one legacy hand identifier. The owner should mark both
    // anatomical arms in HandInterruptTransition when it interrupts TwinFlight.
    let hand:LiveReachHand = .right
    var involvesBothHands:Bool {true}
    var title="双手空间轨迹"
    // Only the host's own invented duet sets this. User-authored paths do not.
    var coordination:DuetPosture?
    var onFinish:((TwinFlight)->Void)?
    var onMeasure:((TwinFlight)->Void)?
    /// Shoulder-local observations from the solved skeleton, before the
    /// lower-frequency presentation update. No request or future target.
    var onObservedTips:((TwinFlight,Double,V,V)->Void)?
    private(set) var finished=false,successful=false,aborted=false
    private(set) var reason=""
    private(set) var aim:V?
    private(set) var peakRate:Float=0
    private(set) var peakTipSpeed:Float=0,peakTipAcceleration:Float=0
    private(set) var maxMM:Float=0,measuredFrames=0
    // Real observations for an optional host ArmReflex.remember call;
    // anatomical right 0, left 1. No ideal trajectory is a training label.
    private(set) var records=[[ArmReflex.Observation](),[ArmReflex.Observation]()]
    private(set) var normalized=[[V](),[V]()]
    private(set) var phaseTime:Double=0
    private(set) var minimumArmGap:Float = .infinity
    var errorMM:Float? {measuredFrames==0 ? nil:sqrt(squaredError/Float(2*measuredFrames))}
    var inkCounts:[Int] {[rightInk.pointCount,leftInk?.pointCount ?? 0]}
    let pathDuration:Double
    var duration:Double {abortAt.map{$0+leave} ?? (enter+pathDuration+ramp+hold+leave)}
    var progress:Float {Float(min(1,max(0,phaseTime/pathDuration)))}
    private unowned let body:Avatar
    private let rightInk:AirInk
    private var leftInk:AirInk?
    private var leftRoot:SCNNode?
    private let map:LearnedArmMap,reflex:ArmReflex
    private let sample:(Double)->Target
    private let joints:[[SCNNode]]
    private let enter=1.05,hold=0.24,leave=1.05
    private let ramp:Double
    private static let targetSpeed:Float=0.90,targetAcceleration:Float=8.0
    private static let angleRateLimit:Float=5.5
    private var seconds:Double=0,frameDT:Float=0,strength:Float=0
    private var abortAt:Double?,abortStrength:Float=0
    private var tracked=false,observedEnd=false,gotPose=false,usedPrimary=false
    private var requested:[V]
    private var planned:[SIMD4<Float>]
    private var lastSafeAngles:[SIMD4<Float>]
    private var lastControl=[ArmReflex.Observation?](repeating:nil,count:2)
    private var lastMeasured:[V]?,lastVelocity:[V]?
    private var lastShown:[[simd_quatf]]?
    private var abortPose:[[simd_quatf]]?,rawAbortBase:[[simd_quatf]]?
    private var squaredError:Float=0

    /// The sampling closure must be deterministic for t in seconds, without
    /// side effects: preflight visits these times before presentation.
    init?(avatar:Avatar,ink:AirInk,map:LearnedArmMap,reflex:ArmReflex,duration:Double,
          sample:@escaping(Double)->Target) {
        guard map.isValid,reflex.isValid,map.trainedHalfRange==LearnedArmRig.halfRange,
              duration.isFinite,(0.35...18).contains(duration),
              Self.preflight(duration:duration,map:map,sample:sample),
              let first=Self.validated(sample(0)) else{return nil}
        let targets=[map.workspace.point(first.right),map.workspace.point(first.left)]
        let solutions=targets.compactMap{reflex.solve($0,map:map)}
        guard solutions.count==2,solutions.allSatisfy({$0.error<=0.003}) else{return nil}
        let before=Set(avatar.torso.childNodes.map{ObjectIdentifier($0)})
        let second=AirInk(avatar)
        guard let root=avatar.torso.childNodes.first(where:{!before.contains(ObjectIdentifier($0)) && $0.name=="AirInk"}) else{
            second.clear();for node in avatar.torso.childNodes where !before.contains(ObjectIdentifier(node)){node.removeFromParentNode()};return nil
        }
        self.body=avatar;self.rightInk=ink;self.leftInk=second;leftRoot=root
        self.map=map;self.reflex=reflex;self.sample=sample;pathDuration=duration
        self.ramp=min(0.22,duration*0.5)
        requested=targets;planned=solutions.map(\.angles);lastSafeAngles=planned
        joints=BodyMap.prefixes.enumerated().map { i,p in
            ["shoulder","elbow","radius","wrist"].map{avatar[p+$0]} +
            avatar.hands[i].jointNames.compactMap{avatar.hands[i].joints[$0]}
        }
        records[0].reserveCapacity(550);records[1].reserveCapacity(550)
        normalized[0].reserveCapacity(550);normalized[1].reserveCapacity(550)
    }
    deinit {
        if !finished && usedPrimary {rightInk.clear()}
        leftInk?.clear();leftRoot?.removeFromParentNode()
    }
    private static func validated(_ pair:Target)->Target? {
        for v in [pair.left,pair.right] {guard (0..<3).allSatisfy({v[$0].isFinite && abs(v[$0])<=1.0001}) else{return nil}}
        return (simd_clamp(pair.left,V(repeating:-1),V(repeating:1)),
                simd_clamp(pair.right,V(repeating:-1),V(repeating:1)))
    }
    private static func preflight(duration:Double,map:LearnedArmMap,sample:(Double)->Target)->Bool {
        let steps=max(2,Int(ceil(duration*120))),dt=Float(duration/Double(steps))
        var last:[V]?,velocity:[V]?
        for i in 0...steps {
            guard let pair=validated(sample(duration*Double(i)/Double(steps))) else{return false}
            let point=[map.workspace.point(pair.right),map.workspace.point(pair.left)]
            if let old=last {
                let v=zip(point,old).map{($0-$1)/dt}
                guard v.allSatisfy({simd_length($0)<=targetSpeed}) else{return false}
                if let oldV=velocity {
                    guard zip(v,oldV).allSatisfy({simd_length(($0-$1)/dt)<=targetAcceleration}) else{return false}
                }
                velocity=v
            }
            last=point
        }
        return true
    }
    private func phase(_ elapsed:Double)->Double {
        // Integral of a smoothstep velocity envelope. The requested path
        // still receives seconds 0...pathDuration; the playback adds only
        // one short ramp's worth of time and never exceeds nominal speed.
        let t=max(0,min(pathDuration+ramp,elapsed)),end=pathDuration+ramp
        func integral(_ u:Double)->Double {u*u*u*(1-0.5*u)}
        if t<ramp {return ramp*integral(t/ramp)}
        if t>end-ramp {return pathDuration-ramp*integral((end-t)/ramp)}
        return t-0.5*ramp
    }
    private func smooth(_ x:Double)->Float {let a=Float(max(0,min(1,x)));return a*a*(3-2*a)}
    private func abort(_ why:String,anchor:[[simd_quatf]]?=nil){
        guard !finished,abortAt==nil else{return}
        aborted=true;reason=why;tracked=false;abortAt=seconds;abortStrength=strength
        abortPose=anchor ?? lastShown ?? rotations()
        planned=lastSafeAngles
    }
    /// User stop without a higher-priority replacing action. No more path
    /// targets or ink samples are accepted; the displayed limbs withdraw.
    func requestStop(){abort("已停止") }
    func prepare(_ input:Frame)->Frame {
        guard !finished else{return input}
        var f=input
        // In a withdrawal the last pose cache is the underlying ordinary
        // hand pose, so restore those intended finger orientations before
        // the next ordinary draw, as HandInterruptTransition also does.
        if let old=rawAbortBase {
            for side in 0..<2 {for i in 4..<joints[side].count {joints[side][i].simdOrientation=old[side][i]}}
        }
        frameDT=input.dt.isFinite ? max(0,min(0.08,input.dt)):0
        seconds+=Double(frameDT)
        if abortAt==nil {
            let releaseStart=enter+pathDuration+ramp+hold
            strength=smooth(min(seconds/enter,(releaseStart+leave-seconds)/leave))
            tracked=seconds>=enter && !observedEnd && frameDT>0
            phaseTime=phase(seconds-enter)
            if tracked {
                if let point=Self.validated(sample(phaseTime)) {
                    let goals=[map.workspace.point(point.right),map.workspace.point(point.left)]
                    let solutions=(0..<2).compactMap{reflex.solve(goals[$0],map:map,last:lastControl[$0])}
                    if solutions.count != 2 || !solutions.allSatisfy({$0.error<=0.0035}) {abort("有一只手的目标超出学到的范围")}
                    else {
                        let next=(0..<2).map{Self.refineSmallError(solutions[$0].angles,target:goals[$0],map:map)}
                        let rate=(0..<2).map{simd_length((next[$0]-planned[$0])*LearnedArmRig.halfRange)/frameDT}.max() ?? 0
                        if !rate.isFinite || rate>Self.angleRateLimit {abort("双手轨迹变化过快")}
                        else {peakRate=max(peakRate,rate);planned=next;requested=goals}
                    }
                }else{abort("双手轨迹含无效坐标")}
            }
        }
        if let start=abortAt {tracked=false;strength=abortStrength*smooth(1-(seconds-start)/leave)}
        // The midpoint of the two independently requested directions sets
        // the gentle head intent; measured() supplies the *actual* eye aim.
        let r=map.workspace.normalized(requested[0]),l=map.workspace.normalized(requested[1])
        let x=0.15*(l.x-r.x),y=0.175*(r.y+l.y)-0.21
        f.dx+=(x-f.dx)*strength;f.dy+=(y-f.dy)*strength
        f.values["yaw"]=f["yaw"]*(1-strength)+x*0.24*strength
        f.values["nod"]=f["nod"]*(1-strength)-y*0.17*strength
        if let coordination {
            return coordination.prepare(f,target:(left:l,right:r),strength:strength,active:abortAt==nil)
        }
        return f
    }
    /// One small correction through the learned forward map removes the
    /// coarse sub-mm stopping band of the general inverse during a 120 Hz
    /// presentation. No skeletal endpoint solver or target table is used.
    private static func refineSmallError(_ angles:SIMD4<Float>,target:V,map:LearnedArmMap)->SIMD4<Float> {
        let p=map.forward(angles),error=target-p
        guard simd_length(error)>0.000035 else{return angles}
        var columns=[V]();columns.reserveCapacity(4)
        let h:Float=0.0015
        for i in 0..<4 {
            var low=angles,high=angles;low[i]=max(-1,angles[i]-h);high[i]=min(1,angles[i]+h)
            let span=max(0.00001,high[i]-low[i])
            columns.append((map.forward(high)-map.forward(low))/span)
        }
        var m=simd_float3x3(diagonal:V(repeating:0.000002))
        for v in columns {m.columns.0+=v*v.x;m.columns.1+=v*v.y;m.columns.2+=v*v.z}
        let correction=m.inverse*error
        var q=SIMD4(simd_dot(columns[0],correction),simd_dot(columns[1],correction),simd_dot(columns[2],correction),simd_dot(columns[3],correction))
        guard (0..<4).allSatisfy({q[$0].isFinite}) else{return angles}
        q*=min(1,0.025/max(0.000001,simd_length(q)))
        let candidate=simd_clamp(angles+q,SIMD4(repeating:-1),SIMD4(repeating:1))
        return simd_length_squared(map.forward(candidate)-target)<simd_length_squared(error) ? candidate:angles
    }
    private func rotations()->[[simd_quatf]] {joints.map{$0.map(\.simdOrientation)}}
    private func restore(_ pose:[[simd_quatf]]){
        for side in 0..<2 {for (node,q) in zip(joints[side],pose[side]){node.simdOrientation=q}}
    }
    private func blend(_ from:[[simd_quatf]],_ to:[[simd_quatf]],_ fraction:Float){
        for side in 0..<2{for i in joints[side].indices{
            joints[side][i].simdOrientation=simd_slerp(from[side][i],to[side][i],fraction)
        }}
    }
    /// In the exceptional case that the girdle has moved into the previously
    /// clear pose, find the closest safe blend back toward the ordinary arms.
    /// The normal path never uses this emergency search.
    private func rollback(_ original:[[simd_quatf]],base:Clearance?) {
        restore(original)
        let ordinary=base ?? Self.clearance(body)
        if let previous=lastShown {
            for u:Float in [0,0.10,0.20,0.35,0.50,0.70,0.85,1] {
                blend(previous,original,u)
                let c=Self.clearance(body)
                if c.safe || c.noWorse(than:ordinary) {return}
            }
        }
        restore(original)
    }
    func apply(_ pose:Frame){
        guard !finished else{return}
        let original=rotations()
        if let start=abortAt,let anchor=abortPose {
            rawAbortBase=original
            let base=Self.clearance(body)
            blend(anchor,original,smooth((seconds-start)/leave))
            let check=Self.clearance(body)
            if !(check.safe || check.noWorse(than:base)) {rollback(original,base:base)}
            lastShown=rotations();gotPose=true;return
        }
        let base=strength<0.995 ? Self.clearance(body):nil
        for side in 0..<2 {
            // The visible blended finger rotations may differ from the
            // HumanHand's cached intended pose. Invalidate once before pose().
            if let key=body.hands[side].jointNames.first{_ = body.hands[side].setJoint(key,flexion:0)}
            guard LearnedArmRig.apply(body,hand:side,normalized:planned[side]) else{
                rollback(original,base:base);abort("双手关节角度无效",anchor:rotations());gotPose=true;return
            }
        }
        if strength<0.999999 {
            let intended=rotations();blend(original,intended,strength)
        }
        let check=Self.clearance(body)
        let safe=check.safe || (base.map{check.noWorse(than:$0)} ?? false)
        if !safe {
            // Never leave one arm committed while the other rolls back.
            // Anchor the withdrawal to the actually restored display.
            rollback(original,base:base)
            abort("双臂或身体距离太近，已收手",anchor:rotations())
            gotPose=true;return
        }
        minimumArmGap=min(minimumArmGap,check.armGap)
        lastShown=rotations()
        if strength>=0.995 {lastSafeAngles=planned}
        gotPose=true
    }

    func measured(){
        guard !finished,gotPose else{return};gotPose=false
        let tips=(0..<2).map{LearnedArmRig.tip(body,hand:$0)}
        let local=(0..<2).map{LearnedArmRig.torsoPoint(body,hand:$0,local:tips[$0])}
        guard (tips+local).allSatisfy({$0.x.isFinite && $0.y.isFinite && $0.z.isFinite}) else{
            abort("没有读到两只手的实际指尖");if seconds>=duration {close(reason)};return
        }
        aim=strength>0.50 ? body.torso.simdConvertPosition((local[0]+local[1])*0.5,to:nil):nil
        if tracked && abortAt==nil {
            let distances=(0..<2).map{1000*simd_length(tips[$0]-requested[$0])}
            guard distances.allSatisfy({$0<=8}) && measuredFrames<2300 && Self.clearance(body).safe else{
                abort("双手未能安全到达各自的轨迹");return
            }
            if let last=lastMeasured,frameDT>0 {
                let velocity=zip(local,last).map{($0-$1)/frameDT}
                let speed=velocity.map{simd_length($0)}.max() ?? 0
                peakTipSpeed=max(peakTipSpeed,speed)
                if speed>1.25 {abort("实际指尖速度过快，已收手");return}
                if let previous=lastVelocity {
                    let accel=zip(velocity,previous).map{simd_length($0-$1)/frameDT}.max() ?? 0
                    peakTipAcceleration=max(peakTipAcceleration,accel)
                    if accel>30 {abort("实际指尖加速度异常，已收手");return}
                }
                lastVelocity=velocity
            }
            lastMeasured=local
            onObservedTips?(self,seconds,tips[1],tips[0])
            for side in 0..<2 {let observation=ArmReflex.Observation(point:tips[side],angles:planned[side]);lastControl[side]=observation;records[side].append(observation);normalized[side].append(map.workspace.normalized(tips[side]))}
            squaredError+=distances.reduce(0){$0+$1*$1};maxMM=max(maxMM,distances.max()!);measuredFrames+=1
            rightInk.draw(local[0],stroke:0,opacity:1);leftInk?.draw(local[1],stroke:0,opacity:1);usedPrimary=true
            if phaseTime>=pathDuration {observedEnd=true}
            if measuredFrames==1 || measuredFrames%5==0 || observedEnd {onMeasure?(self)}
        }else if (abortAt != nil || seconds>=enter+pathDuration+ramp+hold) && usedPrimary {
            rightInk.draw(local[0],stroke:nil,opacity:strength);leftInk?.draw(local[1],stroke:nil,opacity:strength)
        }
        if seconds>=duration {
            if abortAt != nil {close(reason)}
            else if observedEnd && measuredFrames>=4 {successful=true;close("")}
            else {close("双手没有完整走完路线")}
        }
    }
    func cancel(){if !finished {coordination?.beginHandoff();aborted=true;close("已停止")}}
    private func close(_ why:String){
        guard !finished else{return}
        finished=true;reason=why;aim=nil
        if usedPrimary {rightInk.clear()}
        leftInk?.clear();leftRoot?.removeFromParentNode();leftInk=nil;leftRoot=nil
        let callback=onFinish;onFinish=nil;onMeasure=nil;onObservedTips=nil;callback?(self)
    }

    struct Clearance {
        let head:Float,torso:Float,otherArm:Float,armGap:Float
        var safe:Bool {head<=0.006 && torso<=0.012 && otherArm<=0.010 && armGap>=0.005}
        func noWorse(than base:Clearance)->Bool {
            // A naturally adjacent shoulder in the underlying animation
            // may already overlap a conservative proxy. Blending may not
            // increase that overlap or introduce a new cross-arm crossing.
            head<=max(0.006,base.head+0.001) && torso<=max(0.012,base.torso+0.001) &&
            otherArm<=max(0.010,base.otherArm+0.001) && armGap>=min(0.005,base.armGap-0.001)
        }
    }
    private struct Capsule {let a:V,b:V,radius:Float}
    private static func capsules(_ body:Avatar,side:Int)->[Capsule] {
        let p=BodyMap.prefixes[side],wrist=body[p+"wrist"]
        func point(_ name:String)->V {body[p+name].simdConvertPosition(.zero,to:body.pose)}
        let shoulder=point("shoulder"),elbow=point("elbow"),w=point("wrist")
        var result=[Capsule(a:shoulder+(elbow-shoulder)*0.12,b:elbow,radius:0.035),
                    Capsule(a:elbow,b:w,radius:0.028),
                    Capsule(a:w,b:wrist.simdConvertPosition(V(0,-0.070,0.004),to:body.pose),radius:0.032)]
        let fingers=[("thumb",["cmc","mcp","ip"],Float(0.019),Float(0.010)),
                     ("index",["mcp","pip","dip"],Float(0.021),Float(0.009)),
                     ("middle",["mcp","pip","dip"],Float(0.022),Float(0.009)),
                     ("ring",["mcp","pip","dip"],Float(0.021),Float(0.008)),
                     ("little",["mcp","pip","dip"],Float(0.018),Float(0.007))]
        let nodes=body.hands[side].joints
        for (name,parts,length,radius) in fingers {
            let nodes=parts.compactMap{nodes[p+name+"."+$0]}
            guard nodes.count==3 else{continue}
            let points=nodes.map{$0.simdConvertPosition(.zero,to:body.pose)}+[nodes[2].simdConvertPosition(V(0,-length,0),to:body.pose)]
            for i in 0..<3 {result.append(Capsule(a:points[i],b:points[i+1],radius:radius))}
        }
        return result
    }
    private static func segmentDistance(_ a:Capsule,_ b:Capsule)->Float {
        let d1=a.b-a.a,d2=b.b-b.a,r=a.a-b.a
        let aa=simd_dot(d1,d1),ee=simd_dot(d2,d2),ff=simd_dot(d2,r)
        var s:Float=0,t:Float=0
        func clamp(_ x:Float)->Float{max(0,min(1,x))}
        if aa<=1e-9 {t=ee<=1e-9 ? 0:clamp(ff/ee)}
        else {
            let cc=simd_dot(d1,r)
            if ee<=1e-9 {s=clamp(-cc/aa)}
            else {
                let bb=simd_dot(d1,d2),den=aa*ee-bb*bb
                s=den>1e-9 ? clamp((bb*ff-cc*ee)/den):0
                t=(bb*s+ff)/ee
                if t<0 {t=0;s=clamp(-cc/aa)}
                else if t>1 {t=1;s=clamp((bb-cc)/aa)}
            }
        }
        return simd_length((a.a+d1*s)-(b.a+d2*t))-a.radius-b.radius
    }
    /// Actual bilateral capsule proxy plus the existing head/chest checks.
    static func clearance(_ body:Avatar)->Clearance {
        let r=LearnedArmRig.clearance(body,hand:0),l=LearnedArmRig.clearance(body,hand:1)
        let a=capsules(body,side:0),b=capsules(body,side:1)
        var gap:Float = .infinity
        for x in a{for y in b{gap=min(gap,segmentDistance(x,y))}}
        return Clearance(head:max(r.head,l.head),torso:max(r.torso,l.torso),otherArm:max(r.otherArm,l.otherArm),armGap:gap)
    }
}
