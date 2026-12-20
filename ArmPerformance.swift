import Foundation
import SceneKit
import simd

/// One self-contained learned reaching gesture. Its closed-loop inputs are
/// physical joint measurements after apply(), never a predicted endpoint.
final class ArmPerformance:FingerMotion {
    let hand:LiveReachHand
    private(set) var route:ArmRoute
    var title="练习三维路线"
    private unowned let body:Avatar
    private let ink:AirInk
    private let map:LearnedArmMap
    private let reflex:ArmReflex
    private let joints:[SCNNode]
    private(set) var finished=false,aborted=false,successful=false
    private(set) var aim:V?
    private(set) var records=[ArmReflex.Observation]()
    private(set) var normalized=[V]()
    private(set) var maxMM:Float=0,peakRate:Float=0
    private(set) var reason=""
    private var total:Float=0
    private var seconds:Double=0
    private var phaseTime:Double=0
    private var lastControl:ArmReflex.Observation?
    private var requested=V.zero
    private var plannedQ=SIMD4<Float>.zero
    private var previousAngles:SIMD4<Float>?
    private var strength:Float=0
    private var tracked=false,gotPose=false
    private var tailing=false
    private var observedEnd=false
    // The optional external task chooses its next movement only after the
    // last measured endpoint. Keep the same shoulder pose and solver
    // history when continuing. Ordinary one-stroke exercises do not opt in.
    private var elapsedSegments:Double=0
    var showsInk=true
    var onMeasuredFrame:((ArmPerformance,V,Double,Double)->Void)?
    var onAdvance:((ArmPerformance)->ArmRoute?)?
    var onMeasure:((ArmPerformance)->Void)?
    var onFinish:((ArmPerformance)->Void)?
    var errorMM:Float? {records.isEmpty ? nil:sqrt(total/Float(records.count))}
    var progress:Float {Float(max(0,min(1,phaseTime/route.duration)))}
    var duration:Double {elapsedSegments+route.duration+0.86+0.28+0.87}
    private let enter=0.86
    private var release:Double {enter+elapsedSegments+route.duration+0.28}
    init?(_ route:ArmRoute,avatar:Avatar,ink:AirInk,map:LearnedArmMap,reflex:ArmReflex) {
        guard map.isValid,route.duration.isFinite,(0.35...18).contains(route.duration) else{return nil}
        let normalized=route.sample(0)
        guard let first=reflex.solve(map.workspace.point(normalized),map:map),first.error<0.003 else{return nil}
        let limb:LiveReachHand=route.left ? .left:.right
        let list=["shoulder","elbow","radius","wrist"].map{avatar[limb.prefix+$0]}
        let fingers=avatar.hands[limb.rawValue]
        joints=list+fingers.jointNames.compactMap{fingers.joints[$0]}
        hand=limb;self.route=route;self.body=avatar;self.ink=ink;self.map=map;self.reflex=reflex
        plannedQ=first.angles
        requested=map.workspace.point(normalized)
        records.reserveCapacity(512);self.normalized.reserveCapacity(512)
    }
    func prepare(_ input:Frame)->Frame {
        guard !finished else{return input}
        var f=input
        let dt=Double(input.dt.isFinite ? limit(input.dt,0,0.050):0)
        seconds+=dt
        tracked=seconds>=enter && !observedEnd
        phaseTime=min(route.duration,max(0,seconds-enter-elapsedSegments))
        if tracked {
            let p=route.sample(phaseTime)
            let goal=map.workspace.point(p)
            guard let found=reflex.solve(goal,map:map,last:lastControl),found.error<=0.0035 else{
                close("超出本次学到的范围");return f
            }
            requested=goal;plannedQ=found.angles
            if let previous=previousAngles,dt>0 {
                let rate=simd_length((plannedQ-previous)*LearnedArmRig.halfRange)/Float(dt)
                guard rate.isFinite,rate<6.0 else{close("这次转弯过快");return f}
                peakRate=max(rate,peakRate)
            }
            previousAngles=plannedQ
        }
        tailing=seconds>release
        let k=Float(max(0,min(1,min(seconds/enter,(duration-seconds)/0.87))))
        strength=k*k*(3-2*k)
        let local=map.workspace.normalized(requested)
        let x=hand.outward*(0.28+local.x*0.30)
        let y=local.y*0.35-0.21
        f.dx+=(x-f.dx)*strength
        f.dy+=(y-f.dy)*strength
        f.values["yaw"]=f["yaw"]*(1-strength)+x*0.24*strength
        f.values["nod"]=f["nod"]*(1-strength)-y*0.17*strength
        return f
    }

    func apply(_ pose:Frame){
        guard !finished else{return}
        let original=joints.map{$0.simdOrientation}
        guard LearnedArmRig.apply(body,hand:hand.rawValue,normalized:plannedQ) else{close("关节角度无效");return}
        if strength<0.999999 {
            for (n,q) in zip(joints,original){n.simdOrientation=simd_slerp(q,n.simdOrientation,strength)}
        }
        if strength>=0.995 && !LearnedArmRig.clearance(body,hand:hand.rawValue).safe {
            for (n,q) in zip(joints,original){n.simdOrientation=q}
            close("手臂和身体太近");return
        }
        gotPose=true
    }

    func measured(){
        guard !finished,gotPose else{return}
        gotPose=false
        let side=hand.rawValue
        let tip=LearnedArmRig.tip(body,hand:side)
        guard tip.x.isFinite,tip.y.isFinite,tip.z.isFinite else{close("没有读到指尖");return}
        let local=LearnedArmRig.torsoPoint(body,hand:side,local:tip)
        aim=strength>0.50 ? body.torso.simdConvertPosition(local,to:nil):nil
        if tracked {
            let diff=1000*simd_length(tip-requested)
            guard diff<=8,records.count<1600 else{close("指尖偏离路线");return}
            let obs=ArmReflex.Observation(point:tip,angles:plannedQ)
            records.append(obs);normalized.append(map.workspace.normalized(tip));lastControl=obs
            total+=diff*diff;maxMM=max(maxMM,diff)
            if showsInk {ink.draw(local,stroke:0,opacity:1)}
            onMeasuredFrame?(self,normalized[normalized.count-1],phaseTime,seconds)
            if phaseTime>=route.duration {observedEnd=true}
            if records.count==1 || records.count%5==0 || observedEnd {onMeasure?(self)}
            if observedEnd,let next=onAdvance?(self),!finished {
                guard next.left==route.left && next.duration.isFinite && (0.35...18).contains(next.duration),
                      elapsedSegments+route.duration+next.duration <= 54 else{close("已到连续动作时限");return}
                elapsedSegments=seconds-enter;route=next;phaseTime=0;observedEnd=false
                records.removeAll(keepingCapacity:true);normalized.removeAll(keepingCapacity:true)
                maxMM=0;total=0
            }
        }else if tailing && showsInk {
            ink.draw(local,stroke:nil,opacity:strength)
        }
        if seconds>=duration {
            if !observedEnd || records.count<4 {close("没有完整走完路线");return}
            successful=true;close("")
        }
    }
    func cancel(){if !finished {aborted=true;close("已停止")}}
    private func close(_ why:String){
        guard !finished else{return}
        finished=true;reason=why;aim=nil;ink.clear()
        let notify=onFinish
        onFinish=nil;onMeasure=nil;onMeasuredFrame=nil;onAdvance=nil
        notify?(self)
    }
}
