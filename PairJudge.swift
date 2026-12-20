import Foundation
import SceneKit
import simd

/// A judgement of the observed anatomy, independent of the meaning of a cue.
struct PairJudgement {
    let right:Bool
    let peace:Bool
    let frames:Int
    let wristRiseMM:Float
    let indexMM:Float
    let middleMM:Float
    let ringMM:Float
    let littleMM:Float
}

/// Run observe on a utility serial queue. Only the trajectory replay sees the
/// Score channels; the judgement receives positions of the actual posed bones.
enum PairJudge {
    private static let queue=DispatchQueue(label:"local.xingya.pairJudge",qos:.utility)

    static func observeAsync(_ program:String,cancelled:@escaping()->Bool,completion:@escaping(PairJudgement?)->Void){
        queue.async {
            let result=autoreleasepool {observe(program,cancelled:cancelled)}
            DispatchQueue.main.async {completion(cancelled() ? nil:result)}
        }
    }

    static func observe(_ program:String,cancelled:()->Bool)->PairJudgement? {
        measure(program,cancelled:cancelled)?.judgement
    }

    // Evidence also permits isolated diagnostics without changing decisions.
    struct Diagnostics {
        let frames:Int,unsafeFrames:Int
        let wrists:[Float],raises:[Int],openRuns:[Int],peaceRuns:[Int],turns:[Int],spans:[Float]
        let judgement:PairJudgement?
    }

    private struct HandPose {
        let wrist:V,shoulder:V,tip:V
        let reach:[Float],extensionRatio:[Float],thumb:Float,spread:Float

        init(_ body:Avatar,_ side:Int) {
            let prefix=BodyMap.prefixes[side],hand=body.hands[side],root=body.torso
            let wristNode=body[prefix+"wrist"]
            wrist=wristNode.simdConvertPosition(.zero,to:root)
            shoulder=body[prefix+"shoulder"].simdConvertPosition(.zero,to:root)
            let names=["index","middle","ring","little"]
            let ends:[Float]=[0.021,0.022,0.021,0.018]
            var reaches=[Float](),ratios=[Float](),rays=[V](),tipPoint=V.zero
            for (i,name) in names.enumerated(){
                let a=hand.joints[prefix+name+".mcp"]!.simdConvertPosition(.zero,to:root)
                let b=hand.joints[prefix+name+".pip"]!.simdConvertPosition(.zero,to:root)
                let joint=hand.joints[prefix+name+".dip"]!
                let c=joint.simdConvertPosition(.zero,to:root)
                let end=joint.simdConvertPosition(V(0,-ends[i],0),to:root)
                let length=simd_distance(a,b)+simd_distance(b,c)+simd_distance(c,end)
                reaches.append(simd_distance(end,wrist)*1000)
                ratios.append(simd_distance(a,end)/max(0.00001,length))
                let ray=end-a
                rays.append(ray/max(0.00001,simd_length(ray)))
                if i==0 {tipPoint=end}
            }
            let t0=hand.joints[prefix+"thumb.cmc"]!.simdConvertPosition(.zero,to:root)
            let t1=hand.joints[prefix+"thumb.mcp"]!.simdConvertPosition(.zero,to:root)
            let joint=hand.joints[prefix+"thumb.ip"]!
            let t2=joint.simdConvertPosition(.zero,to:root)
            let t3=joint.simdConvertPosition(V(0,-0.019,0),to:root)
            let thumbLength=simd_distance(t0,t1)+simd_distance(t1,t2)+simd_distance(t2,t3)
            thumb=simd_distance(t0,t3)/max(0.00001,thumbLength)
            spread=acos(limit(simd_dot(rays[0],rays[1]),-1,1))
            reach=reaches;extensionRatio=ratios;tip=tipPoint
        }

        var finite:Bool {
            [wrist,shoulder,tip].allSatisfy{$0.x.isFinite && $0.y.isFinite && $0.z.isFinite}
                && reach.allSatisfy(\.isFinite) && extensionRatio.allSatisfy(\.isFinite)
                && thumb.isFinite && spread.isFinite
        }
        var open:Bool {
            extensionRatio[0]>0.86 && extensionRatio[1]>0.86 && extensionRatio[2]>0.78 && extensionRatio[3]>0.76
        }
        var vShape:Bool {
            extensionRatio[0]>0.90 && extensionRatio[1]>0.90
                && extensionRatio[2]<0.67 && extensionRatio[3]<0.69
                && thumb<0.94 && spread>0.025
        }
        var vQuality:Float {
            extensionRatio[0]+extensionRatio[1]-extensionRatio[2]-extensionRatio[3]
        }
    }

    private struct Swing {
        var low:Float=0,high:Float=0,extreme:Float=0
        var direction=0,turns=0,started=false
        let threshold:Float=0.014
        var span:Float {high-low}

        mutating func update(_ value:Float){
            if !started {
                low=value;high=value;extreme=value;started=true
                return
            }
            low=min(low,value);high=max(high,value)
            switch direction {
            case 0:
                if value-low>=threshold {direction=1;extreme=value}
                else if high-value>=threshold {direction = -1;extreme=value}
            case 1:
                extreme=max(extreme,value)
                if extreme-value>=threshold {turns+=1;direction = -1;extreme=value}
            default:
                extreme=min(extreme,value)
                if value-extreme>=threshold {turns+=1;direction=1;extreme=value}
            }
        }
    }

    private struct Evidence {
        var maxRise:Float=0
        var raisedRun=0,maxRaisedRun=0,openRun=0,maxOpenRun=0,peaceRun=0,maxPeaceRun=0
        var peakTurns=0,peakSpan:Float=0
        var swing=Swing(),waveSample:HandPose?,peaceSample:HandPose?
        var waveSampleRise:Float=0,peaceQuality:Float = -1

        mutating func observe(_ pose:HandPose,_ rest:HandPose){
            let rise=pose.wrist.y-rest.wrist.y
            maxRise=max(maxRise,rise)
            let substantial=rise>0.16 && simd_distance(pose.wrist,rest.wrist)>0.18
            raisedRun=substantial ? raisedRun+1:0
            maxRaisedRun=max(maxRaisedRun,raisedRun)
            let inView=substantial && pose.wrist.y>pose.shoulder.y-0.16 && pose.wrist.z>pose.shoulder.z-0.085
            if inView && pose.vShape {
                peaceRun+=1;maxPeaceRun=max(maxPeaceRun,peaceRun)
                if peaceRun>=12 && pose.vQuality>peaceQuality {peaceQuality=pose.vQuality;peaceSample=pose}
            }else{peaceRun=0}

            if inView && pose.open {
                openRun+=1;maxOpenRun=max(maxOpenRun,openRun)
                swing.update(pose.tip.x)
                peakTurns=max(peakTurns,swing.turns);peakSpan=max(peakSpan,swing.span)
                // Raising and lowering a still palm can generate two lateral
                // direction changes. A wave must exhibit a third substantial
                // reversal during one uninterrupted open, raised episode.
                if openRun>=16 && swing.turns>=3 && swing.span>=0.035 && rise>waveSampleRise {
                    waveSampleRise=rise;waveSample=pose
                }
            }else{
                openRun=0;swing=Swing()
            }
        }
        var peace:Bool {maxRise>0.23 && maxPeaceRun>=12 && peaceSample != nil}
        var wave:Bool {maxRise>0.24 && waveSample != nil}
    }

    /// Replay is deterministic at 60 Hz and does not depend on presentation
    /// nodes, the desktop scene, another caller's motor or a language model.
    static func measure(_ program:String,cancelled:()->Bool)->Diagnostics? {
        guard !cancelled(),let score=Score(program),!score.tracks.isEmpty else{return nil}
        let body=Avatar(rehearsal:true),motor=EmbodiedMotor(body),solver=GoalSolver(body)
        defer{body.retireTrial()}
        let dt:Float=1/60,warm=30,settle=40
        let count=Int(ceil(score.duration/dt))+settle
        let keys=Set(score.tracks.map{$0.key}).sorted()
        let goals=Set(keys).intersection(Score.goalKeys)
        var frame=Frame(dt:dt),baseline:[HandPose]?,evidence=[Evidence(),Evidence()]
        var frames=0,unsafe=0

        for index in -warm...count {
            guard !cancelled() else{return nil}
            let elapsed=Float(index)*dt
            let pose:[HandPose]=autoreleasepool {
                frame.t=Float(index+warm)*dt
                for key in keys {
                    let sample=index>=0 ? score.value(key,elapsed):0
                    frame.values[key]=frame[key]+(sample-frame[key])*(1-exp(-23*dt))
                }
                SCNTransaction.begin();SCNTransaction.disableActions=true;SCNTransaction.animationDuration=0
                _=motor.step(frame,feedback:AfferentBridge(),manual:true,post:{ f in
                    solver.apply(f,plannedGoalKeys:elapsed>=0 && elapsed<=score.duration ? goals:[])
                })
                SCNTransaction.commit()
                return [HandPose(body,0),HandPose(body,1)]
            }
            guard pose.allSatisfy(\.finite) else{return nil}
            if index<0 {baseline=pose;continue}
            guard let rest=baseline else{return nil}
            frames+=1
            let foot=body.soleHeight.map{abs($0)}.max() ?? 1
            if !foot.isFinite || foot>0.025 || motor.balance.contactCount==0 {unsafe+=1}
            for side in 0..<2 {evidence[side].observe(pose[side],rest[side])}
        }
        guard !cancelled() else{return nil}

        var candidates=[(side:Int,peace:Bool)]()
        for side in 0..<2 {
            if evidence[side].peace {candidates.append((side,true))}
            if evidence[side].wave {candidates.append((side,false))}
        }
        var judgement:PairJudgement?
        if unsafe<=6,candidates.count==1,let c=candidates.first {
            // A raised second arm creates a two-handed ambiguity even if one
            // of its hand shapes failed the recognizer.
            let other=evidence[1-c.side]
            if other.maxRaisedRun<10 {
                let winning=evidence[c.side]
                if let sample=c.peace ? winning.peaceSample:winning.waveSample {
                    judgement=PairJudgement(right:c.side==0,peace:c.peace,frames:frames,
                        wristRiseMM:winning.maxRise*1000,indexMM:sample.reach[0],middleMM:sample.reach[1],
                        ringMM:sample.reach[2],littleMM:sample.reach[3])
                }
            }
        }
        return Diagnostics(frames:frames,unsafeFrames:unsafe,wrists:evidence.map{$0.maxRise*1000},
            raises:evidence.map{$0.maxRaisedRun},openRuns:evidence.map{$0.maxOpenRun},peaceRuns:evidence.map{$0.maxPeaceRun},
            turns:evidence.map{$0.peakTurns},spans:evidence.map{$0.peakSpan*1000},judgement:judgement)
    }
}
