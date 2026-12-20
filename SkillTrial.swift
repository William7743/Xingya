import Foundation
import SceneKit
import simd

struct SkillGrade:Codable {
    var score:Double,valid:Bool,detail:String,reachMM:Double,jerk:Double,frames:Int
}

/// Standalone motion rehearsal on private scene nodes, with the same motor, arm
/// and contact solvers as the live body. Only numerical observations leave it.
final class SkillTrial {
    private let queue=DispatchQueue(label:"local.xingya.skillTrial",qos:.utility)
    private let lock=NSLock()
    private var epoch:UInt64=0

    init(){}

    func evaluate(_ code:String,goal:String,completion:@escaping(SkillGrade)->Void){
        let token=generation()
        queue.async {
            let grade=autoreleasepool {self.run(code,goal:goal,cancelled:{self.generation() != token},paced:true)}
            DispatchQueue.main.async {
                completion(self.generation() == token ? grade:Self.failure("试做已取消"))
            }
        }
    }

    func cancel(){
        lock.lock();epoch &+= 1;lock.unlock()
    }

    /// Synchronous QA entry point. Production callers use evaluate(_:goal:completion:).
    func evaluateSync(_ code:String,goal:String)->SkillGrade {
        let token=generation()
        return queue.sync {autoreleasepool {run(code,goal:goal,cancelled:{self.generation() != token},paced:false)}}
    }

    private func generation()->UInt64 {
        lock.lock();defer{lock.unlock()};return epoch
    }

    private static func failure(_ detail:String,_ frames:Int=0)->SkillGrade {
        SkillGrade(score:0,valid:false,detail:detail,reachMM:1000,jerk:0,frames:frames)
    }

    static func supports(_ name:String)->Bool {allowed.contains(name)}
    private static let allowed:Set<String> = {
        let axial=["yaw","nod","tilt","bend","lean","chest","neck","jaw","eyes","grin","left","right","reach","wave","curl"]
        let arms=["shoulder","spread","elbow","twist","wrist","wristout","fist","thumb","index","middle","ring","little","splay","wave","wink"]
        return Set(axial+["l","r"].flatMap{s in arms.map{s+$0}})
            .union(JointTracks.fingers.keys).union(JointTracks.spine.keys)
            .union(Score.goalKeys).union(Score.offsetKeys)
    }()

    private struct Target {
        let name:String,side:Int?
        init?(_ name:String){
            if Score.goalKeys.contains(name){
                let side=name.hasPrefix("r") ? 0:1
                let target=String(name.dropFirst(3))
                guard target != (side==0 ? "rhand":"lhand") else{return nil}
                self.name=name;self.side=side
            } else {
                guard ["palms","greet","stretch","focus","rest","balance"].contains(name) else{return nil}
                self.name=name;self.side=nil
            }
        }
    }

    private struct Pose {
        let wrists:[V],palms:[V],elbows:[V],shoulders:[V],tips:[V],normals:[V]
        let head:simd_quatf,torso:simd_quatf
        let headPoint:V
        let lids:[Float]
        init(_ a:Avatar){
            let p=a.pose
            wrists=BodyMap.prefixes.map{a[$0+"wrist"].simdConvertPosition(.zero,to:p)}
            palms=BodyMap.prefixes.map{a[$0+"wrist"].simdConvertPosition(V(0,-0.048,0.0145),to:p)}
            elbows=BodyMap.prefixes.map{a[$0+"elbow"].simdConvertPosition(.zero,to:p)}
            shoulders=BodyMap.prefixes.map{a[$0+"shoulder"].simdConvertPosition(.zero,to:p)}
            tips=BodyMap.prefixes.enumerated().map{i,prefix in
                a.hands[i].joints[prefix+"index.dip"]!.simdConvertPosition(V(0,-0.0205,0),to:p)
            }
            normals=BodyMap.prefixes.map{a[$0+"wrist"].simdConvertVector(V(0,0,1),to:p)}
            head=p.simdWorldOrientation.inverse*a["head"].simdWorldOrientation
            torso=p.simdWorldOrientation.inverse*a.torso.simdWorldOrientation
            headPoint=a["head"].simdConvertPosition(V(0,0.064,0),to:p)
            lids=BodyMap.prefixes.map{a[$0+"lid"].simdScale.y}
        }
        var trajectory:[V]{wrists+elbows+tips+[headPoint]}
    }

    private struct Evidence {
        var errors=[Float](),jerks=[Float](),speeds=[Float]()
        var frames=0,qualified=0,contactRun=0,longestContact=0,covered=0,blinkFrames=0
        var excursions:[Float]=[0,0],waveTurns=[0,0],waveSign=[0,0],raisedFrames=[0,0]
        var waveStroke:[Float]=[0,0],peakSpeed:Float=0,peakJerk:Float=0,boneError:Float=0
        var maxHead:Float=0,maxHeadSide:Float=0,maxTorso:Float=0,maxCOM:Float=0,peakInstability:Float=0
        var maxFoot:Float=0,maxHeadDepth:Float=0,maxTorsoDepth:Float=0,maxSelfDepth:Float=0
        var unsafeFrames=0,outside:[Float]=[]
        var finishErrors=[Float]()
        var history=[[V]]()
    }

    private func run(_ code:String,goal:String,cancelled:()->Bool,paced:Bool)->SkillGrade {
        guard !cancelled() else{return Self.failure("试做已取消")}
        guard let target=Target(goal),let score=Score(code),score.duration<=6,
              !score.tracks.isEmpty,score.tracks.allSatisfy({Self.allowed.contains($0.key)}),
              score.tracks.contains(where:{abs($0.a)>=0.06}) else {
            return Self.failure("目标、动作轨道或时长无效")
        }
        if let _=target.side, !score.tracks.contains(where:{$0.key==goal && $0.a>=0.85}) {
            return Self.failure("缺少足够幅度的指定接触轨道")
        }
        if goal=="palms" && !["rtolhand","ltorhand"].allSatisfy({key in score.tracks.contains{$0.key==key && $0.a>=0.85}}) {
            return Self.failure("合十需要双手目标")
        }
        let avatar=Avatar(rehearsal:true),motor=EmbodiedMotor(avatar),solver=GoalSolver(avatar)
        defer {avatar.retireTrial()}
        let dt:Float=1/60,warm=30,settle=40
        let count=Int(ceil(score.duration/dt))+settle
        let keys=Set(score.tracks.map{$0.key}).sorted()
        let goals=Score.goalKeys.intersection(keys)
        var requested=Frame(dt:dt),posed=Frame(dt:dt)
        var previous:Pose?,baseline:Pose?,baseCOM=V.zero
        var ev=Evidence()
        for i in -warm...count {
            if cancelled(){return Self.failure("试做已取消",ev.frames)}
            let elapsed=Float(i)*dt
            let pose:Pose=autoreleasepool {
                requested.t=Float(i+warm)*dt
                for key in keys {
                    let sample=i>=0 ? score.value(key,elapsed):0
                    requested.values[key]=requested[key]+(sample-requested[key])*(1-exp(-23*dt))
                }
                SCNTransaction.begin();SCNTransaction.disableActions=true;SCNTransaction.animationDuration=0
                posed=motor.step(requested,feedback:AfferentBridge(),manual:true,post:{solver.apply($0,plannedGoalKeys:elapsed>=0 && elapsed<=score.duration ? goals:[])})
                SCNTransaction.commit()
                return Pose(avatar)
            }
            if i<0 {
                baseline=pose;baseCOM=motor.balance.centerOfMass;previous=pose;continue
            }
            guard let rest=baseline,let prior=previous,finite(avatar,pose,motor.balance) else {
                return Self.failure("三维姿态出现非有限值",ev.frames)
            }
            ev.frames+=1
            let headAngle=angular(rest.head,pose.head),torsoAngle=angular(rest.torso,pose.torso)
            let headRelative=rest.head.inverse*pose.head
            let sideAngle=2*asin(limit(simd_length(SIMD2<Float>(headRelative.imag.y,headRelative.imag.z)),0,1))
            ev.maxHead=max(ev.maxHead,headAngle);ev.maxHeadSide=max(ev.maxHeadSide,sideAngle)
            ev.maxTorso=max(ev.maxTorso,torsoAngle)
            ev.maxCOM=max(ev.maxCOM,simd_length(motor.balance.centerOfMass-baseCOM))
            let foot=avatar.soleHeight.map{abs($0)}.max() ?? 1
            ev.maxFoot=max(ev.maxFoot,foot);ev.peakInstability=max(ev.peakInstability,motor.balance.instability)
            let outside=max(0,-motor.balance.margin);ev.outside.append(outside)
            let collision=penetration(avatar,pose)
            ev.maxHeadDepth=max(ev.maxHeadDepth,collision.0);ev.maxTorsoDepth=max(ev.maxTorsoDepth,collision.1)
            ev.maxSelfDepth=max(ev.maxSelfDepth,collision.2)
            if collision.0>0.015 || collision.1>0.025 || collision.2>0.016 || foot>0.015 || motor.balance.contactCount==0 {ev.unsafeFrames+=1}
            for s in 0..<2 {
                ev.excursions[s]=max(ev.excursions[s],simd_length(pose.wrists[s]-rest.wrists[s]))
            }
            let positions=pose.trajectory,priorPositions=prior.trajectory
            let speed=zip(positions,priorPositions).map{simd_length($0-$1)/dt}.max() ?? 0
            ev.peakSpeed=max(ev.peakSpeed,speed)
            if requested.values.values.contains(where:{abs($0)>0.07}) || speed>0.025 {ev.speeds.append(speed)}
            for side in 0..<2 {
                let prefix=BodyMap.prefixes[side]
                let upper=simd_length(avatar.rest(prefix+"elbow")-avatar.rest(prefix+"shoulder"))
                let lower=simd_length(avatar.rest(prefix+"wrist")-avatar.rest(prefix+"elbow"))
                ev.boneError=max(ev.boneError,abs(simd_length(pose.elbows[side]-pose.shoulders[side])-upper),
                                 abs(simd_length(pose.wrists[side]-pose.elbows[side])-lower))
            }
            ev.history.append(positions)
            if ev.history.count==10 {
                let a=ev.history[0],b=ev.history[3],c=ev.history[6],d=ev.history[9]
                var peak:Float=0
                for n in positions.indices {peak=max(peak,simd_length(d[n]-3*c[n]+3*b[n]-a[n])/pow(3*dt,3))}
                // Idle padding cannot dilute the jerk estimate; include sampled
                // movement and commanded intervals, including the return phase.
                let motion=requested.values.values.contains{abs($0)>0.07} || speed>0.025
                if motion {ev.jerks.append(peak);ev.peakJerk=max(ev.peakJerk,peak)}
                ev.history.removeFirst()
            }
            if elapsed<=score.duration+0.13 {
                if let s=target.side {
                    let prefix=s==0 ? "r":"l"
                    let other=Score.handTargets.filter{prefix+"to"+$0 != goal}.reduce(Float(0)){$0+max(0,posed[prefix+"to"+$1])}
                    let offset=V(posed[prefix+"offx"],posed[prefix+"offy"],posed[prefix+"offz"])
                    if posed[goal]>=0.85 && other<=0.025 && simd_length(offset)<=0.025 {
                        // Compare to the literal target before its permitted tiny
                        // contact placement adjustment, so moving away cannot
                        // artificially improve the requested contact distance.
                        let error=simd_length(solver.reached[s]-(solver.targets[s]-0.45*offset))
                        ev.errors.append(error);ev.qualified+=1
                        if error<=0.045 {ev.contactRun+=1;ev.covered+=1}
                        else{ev.contactRun=0}
                    } else{ev.contactRun=0}
                    ev.longestContact=max(ev.longestContact,ev.contactRun)
                } else {
                    switch goal {
                    case "palms":
                        let other=Score.goalKeys.subtracting(["rtolhand","ltorhand"]).reduce(Float(0)){$0+max(0,posed[$1])}
                        let offsets=Score.offsetKeys.reduce(Float(0)){$0+abs(posed[$1])}
                        if posed["rtolhand"]>=0.85 && posed["ltorhand"]>=0.85 && other<0.035 && offsets<0.07 {
                            let error=max(simd_length(pose.palms[0]-pose.palms[1]),(1+simd_dot(simd_normalize(pose.normals[0]),simd_normalize(pose.normals[1])))*0.035)
                            ev.errors.append(error);ev.qualified+=1
                            if error<0.045 {ev.contactRun+=1;ev.covered+=1}else{ev.contactRun=0}
                        } else {ev.contactRun=0}
                        ev.longestContact=max(ev.longestContact,ev.contactRun)
                    case "greet":
                        for s in 0..<2 {
                            if pose.wrists[s].y>pose.shoulders[s].y-0.10 && pose.wrists[s].z>pose.shoulders[s].z-0.02 {
                                ev.raisedFrames[s]+=1
                                let delta=pose.tips[s].x-prior.tips[s].x
                                let sign=delta>0.0012 ? 1:delta < -0.0012 ? -1:0
                                if sign != 0 {
                                    if ev.waveSign[s] != 0 && sign != ev.waveSign[s] {
                                        if ev.waveStroke[s]>0.016 {ev.waveTurns[s]+=1}
                                        ev.waveStroke[s]=0
                                    }
                                    ev.waveStroke[s]+=abs(delta)
                                    ev.waveSign[s]=sign
                                }
                            } else {ev.waveSign[s]=0;ev.waveStroke[s]=0}
                        }
                    case "stretch":
                        let opened=(0..<2).allSatisfy{s in
                            let length=simd_length(avatar.rest(BodyMap.prefixes[s]+"elbow")-avatar.rest(BodyMap.prefixes[s]+"shoulder"))+simd_length(avatar.rest(BodyMap.prefixes[s]+"wrist")-avatar.rest(BodyMap.prefixes[s]+"elbow"))
                            return simd_length(pose.wrists[s]-rest.wrists[s])>0.16 &&
                                simd_length(pose.wrists[s]-pose.shoulders[s])>length*0.80
                        }
                        if opened{ev.covered+=1}
                    case "focus":
                        if sideAngle>0.18 {ev.covered+=1}
                        if max(posed["eyes"],posed["lwink"],posed["rwink"])>0.40,(pose.lids.min() ?? 1)<0.62 {ev.blinkFrames+=1}
                    case "balance":
                        if torsoAngle>0.10 || simd_length(motor.balance.centerOfMass-baseCOM)>0.018 {ev.covered+=1}
                    default:break
                    }
                }
            }
            if i>count-12 {
                ev.finishErrors.append((0..<2).map{simd_length(pose.wrists[$0]-rest.wrists[$0])}.max() ?? 1)
            }
            previous=pose
            if paced && i%4==0 {Thread.sleep(forTimeInterval:0.001)}
        }
        return grade(target,ev)
    }

    private func finite(_ a:Avatar,_ p:Pose,_ balance:PosturalBalance)->Bool {
        func vector(_ v:V)->Bool{v.x.isFinite && v.y.isFinite && v.z.isFinite}
        return p.trajectory.allSatisfy(vector) && p.normals.allSatisfy(vector) && p.lids.allSatisfy{$0.isFinite} &&
            a.joints.allSatisfy{vector($0.simdWorldPosition) && simd_length($0.simdWorldOrientation.vector).isFinite} &&
            a.hands.allSatisfy{$0.joints.values.allSatisfy{vector($0.simdWorldPosition) && simd_length($0.simdWorldOrientation.vector).isFinite}} &&
            a.soleHeight.allSatisfy{$0.isFinite} && balance.margin.isFinite && balance.instability.isFinite &&
            vector(balance.centerOfMass)
    }

    private func angular(_ a:simd_quatf,_ b:simd_quatf)->Float {
        2*acos(limit(abs(simd_dot(a.vector,b.vector)),0,1))
    }

    /// Conservative inner-body volumes, avoiding rejection of a legitimate skin
    /// contact at the surface. Distances measure actual world-posed bone/finger
    /// landmarks converted to body-local space. This is a kinematic collision
    /// screen rather than a full mesh-on-mesh intersection solver.
    private func penetration(_ a:Avatar,_ p:Pose)->(Float,Float,Float) {
        var head:Float=0,torso:Float=0,own:Float=0
        func inspect(_ point:V){
            // The real bind mesh's central forehead is z ≈ 0.105 m
            // relative to head origin. The inner ellipsoid must stay inside
            // the skin, including the thinner facial surface and temples.
            let h=a["head"].simdConvertPosition(point,from:a.pose)-V(0,0.064,-0.004)
            head=max(head,max(0,1-simd_length(h/V(0.101,0.116,0.090)))*0.090)
            let t=a.torso.simdConvertPosition(point,from:a.pose)
            if t.y > -0.34 && t.y < 0.14 {
                torso=max(torso,max(0,1-simd_length(SIMD2<Float>(t.x/0.143,(t.z-0.006)/0.100)))*0.100)
            }
        }
        for s in 0..<2 {
            for u:Float in [0.2,0.4,0.6,0.8,1] {inspect(p.elbows[s]+(p.wrists[s]-p.elbows[s])*u)}
            inspect(p.palms[s]);inspect(p.tips[s])
            let prefix=BodyMap.prefixes[s]
            for name in ["thumb.ip","middle.dip","ring.dip","little.dip"] {
                if let digit=a.hands[s].joints[prefix+name] {inspect(digit.simdConvertPosition(V(0,-0.017,0),to:a.pose))}
            }
        }
        for r:Float in [0.15,0.35,0.55,0.75,0.95] {
            for l:Float in [0.15,0.35,0.55,0.75,0.95] {
                let x=p.elbows[0]+(p.wrists[0]-p.elbows[0])*r,y=p.elbows[1]+(p.wrists[1]-p.elbows[1])*l
                own=max(own,max(0,0.032-simd_length(x-y)))
            }
        }
        own=max(own,max(0,0.035-simd_length(p.wrists[0]-p.wrists[1])))
        return(head,torso,own)
    }

    private func percentile(_ a:[Float],_ q:Float)->Float {
        guard !a.isEmpty else{return 0}
        let s=a.sorted();return s[max(0,min(s.count-1,Int(ceil(q*Float(s.count)))-1))]
    }

    private func grade(_ target:Target,_ e:Evidence)->SkillGrade {
        let jitter=percentile(e.jerks,0.95),speed=percentile(e.speeds,0.99)
        let outside=percentile(e.outside,0.95)
        var reach:Float=0,coverage:Float=0,quality:Float=0
        var problems=[String](),task=""
        if target.side != nil || target.name=="palms" {
            reach=e.errors.isEmpty ? 1:percentile(e.errors,0.90)
            coverage=min(1,Float(e.covered)/36)
            quality=max(0,1-reach/0.070)
            task="有效接触 \(e.covered) 帧（最长 \(e.longestContact)），P90距离 \(mm(reach)) mm"
            if e.qualified<14 || e.covered<12 || e.longestContact<9 || reach>0.075 {problems.append("未稳定触达指定目标")}
            if target.name != "palms",let side=target.side,e.excursions[side]<0.055 {problems.append("指定手部活动不足")}
        } else {
            switch target.name {
            case "greet":
                let s=e.raisedFrames[0]>=e.raisedFrames[1] ? 0:1
                coverage=min(1,Float(e.raisedFrames[s])/45)
                quality=min(1,Float(e.waveTurns[s])/4)
                task="抬手 \(e.raisedFrames[s]) 帧，挥动换向 \(e.waveTurns[s]) 次"
                if e.raisedFrames[s]<18 || e.waveTurns[s]<3 || e.excursions[s]<0.15 {problems.append("缺少实际抬手及往复挥动")}
            case "stretch":
                coverage=min(1,Float(e.covered)/35)
                quality=min(1,(e.excursions.min() ?? 0)/0.30)
                reach=max(0,0.16-(e.excursions.min() ?? 0))
                task="双臂伸展 \(e.covered) 帧"
                if e.covered<15 {problems.append("双臂伸展覆盖不足")}
            case "focus":
                coverage=min(1,Float(e.covered)/36)
                quality=0.65*min(1,e.maxHeadSide/0.50)+0.35*min(1,Float(e.blinkFrames)/5)
                task="头部侧转 \(String(format:"%.1f",e.maxHeadSide*180/Float.pi))°，指令眨眼 \(e.blinkFrames) 帧"
                if e.covered<15 || e.blinkFrames<2 {problems.append("缺少实际转头或指令眨眼")}
            case "rest":
                reach=percentile(e.finishErrors,0.9)
                coverage=min(1,(e.excursions.min() ?? 0)/0.25)
                quality=max(0,1-reach/0.10)
                task="双手返回距离 \(mm(reach)) mm"
                if (e.excursions.min() ?? 0)<0.12 || reach>0.070 {problems.append("双手缺少完整抬起并自然复位")}
            default:
                reach=outside
                coverage=min(1,Float(e.covered)/35)
                quality=max(0,1-outside/0.075)
                task="实际重心/躯干变化 \(e.covered) 帧"
                if e.covered<14 || (e.maxTorso<0.10 && e.maxCOM<0.018){problems.append("缺少可测的平衡挑战")}
            }
        }
        if e.maxHeadDepth>0.040 || e.maxTorsoDepth>0.055 || e.maxSelfDepth>0.030 || e.unsafeFrames>0 {problems.append("身体相交或足底异常")}
        if e.maxFoot>0.025 || outside>0.085 || e.peakInstability>0.88 {problems.append("支撑或平衡异常")}
        if speed>8.5 || jitter>3800 || e.peakSpeed>16 || e.peakJerk>11000 {problems.append("动作速度或急动过大")}
        if e.boneError>0.018 {problems.append("关节段长异常")}
        let smooth=(1/(1+jitter/220))*min(1,3.5/max(0.1,speed))
        let safety=max(0,1-outside/0.12-Float(e.unsafeFrames)/Float(max(1,e.speeds.count)))
        let weighted=0.48*quality+0.27*coverage+0.15*smooth+0.10*safety
        let detail=([task,"P99速度 \(String(format:"%.2f",speed)) m/s；P95急动 \(String(format:"%.1f",jitter)) m/s³；支撑外偏 \(mm(outside)) mm；足底偏差 \(mm(e.maxFoot)) mm；头部/躯干/自碰深度 \(mm(e.maxHeadDepth))/\(mm(e.maxTorsoDepth))/\(mm(e.maxSelfDepth)) mm，异常帧 \(e.unsafeFrames)，骨长偏差 \(mm(e.boneError)) mm"]+problems).joined(separator:"。")
        // A failed physical trial retains a bounded diagnostic fitness, but
        // only a valid grade is safe to adopt as a learned skill.
        let damage=max(e.maxHeadDepth/0.06,e.maxTorsoDepth/0.10,e.maxSelfDepth/0.05)
        let partial=min(0.45,weighted*coverage*max(0,1-damage)*0.5)
        return SkillGrade(score:Double(limit(problems.isEmpty ? weighted:partial,0,1)),valid:problems.isEmpty,
                          detail:detail,reachMM:Double(reach*1000),jerk:Double(jitter),frames:e.frames)
    }
    private func mm(_ x:Float)->String {String(format:"%.1f",x*1000)}
}
