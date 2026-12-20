import Foundation
import SceneKit
import simd

/// No speech, text or camera samples enter this experiment. Labels are
/// obtained by measuring a separate skeleton after sending local rotations.
struct ArmStudyData:Codable {
    let model:LearnedArmMap
    let trials:Int,checks:Int
    let untouchedMM:Float,initialMM:Float,guidedMM:Float,worstMM:Float
    let durationMS:Double
    var usable:Bool {
        model.isValid && model.workspace.center==Self.area.center && model.workspace.half==Self.area.half &&
        model.trainedHalfRange==LearnedArmRig.halfRange && trials==Self.steps && model.trainingCount==trials &&
        model.inverseCount<=trials && checks==64 && (0...1000).contains(untouchedMM) && (0...1000).contains(initialMM) &&
        (0.01...300000).contains(durationMS) && guidedMM>=0 && guidedMM<2.5 && worstMM>=guidedMM && worstMM<=7 &&
        guidedMM<initialMM && guidedMM<untouchedMM
    }
    static let area=ArmWorkspace(center:V(0.065,-0.06,0.480),half:V(0.125,0.11,0.035))
    static let steps=1200
    private static let worker=DispatchQueue(label:"local.xingya.bodylearning",qos:.utility)
    static func explore(seed:UInt64,ticket:ArmStudyTicket,progress:@escaping(Int)->Void,finish:@escaping(ArmStudyData?)->Void) {
        worker.async {
            let r=autoreleasepool {
                measure(seed:seed,cancelled:{ticket.cancelled},progress:{ n in
                    DispatchQueue.main.async {if !ticket.cancelled {progress(n)}}
                })
            }
            DispatchQueue.main.async {finish(ticket.cancelled ? nil:r)}
        }
    }
    static func measure(seed:UInt64,cancelled:()->Bool,progress:(Int)->Void)->ArmStudyData? {
        guard !cancelled() else{return nil}
        let begin=ProcessInfo.processInfo.systemUptime
        let actor=Avatar(rehearsal:true)
        defer{actor.retireTrial()}
        var random=ArmVariation(state:seed)
        var observations=[ArmExplorationSample]()
        observations.reserveCapacity(steps)
        // Only one anatomical arm is exercised. The opposite arm is a
        // separate test of the explicit bilateral symmetry assumption.
        for i in 0..<steps {
            if cancelled(){return nil}
            let q=SIMD4<Float>(random.signed(),random.signed(),random.signed(),random.signed())
            let observation:ArmExplorationSample?=autoreleasepool {
                SCNTransaction.begin();SCNTransaction.disableActions=true;defer{SCNTransaction.commit()}
                guard LearnedArmRig.apply(actor,hand:1,normalized:q) else{return nil}
                let actual=LearnedArmRig.tip(actor,hand:1)
                let chest=LearnedArmRig.torsoPoint(actor,hand:1,local:actual)
                let clear=LearnedArmRig.clearance(actor,hand:1).safe
                let safe=clear && chest.z>0.21 && chest.y > -0.30 && chest.y<0.30
                return ArmExplorationSample(angles:q,tip:actual,safe:safe)
            }
            guard let sample=observation else{return nil}
            observations.append(sample)
            if (i+1)%120==0 {progress(i+1)}
        }
        guard !cancelled(),let net=LearnedArmMap.fit(observations,workspace:area,halfAngles:LearnedArmRig.halfRange) else{return nil}
        // None of these positions was used to train the model. Test both
        // hands, including the eight corners, on the posed armature.
        var count=0,pre:Float=0,seedError:Float=0,post:Float=0,worst:Float=0
        for hand in [0,1] {
            let tester=hand==0 ? Avatar(rehearsal:true):actor
            // Only the arm being measured moves on each test skeleton.
            defer {
                if tester !== actor {tester.retireTrial()}
            }
            guard LearnedArmRig.apply(tester,hand:hand,normalized:.zero) else{return nil}
            let zero=LearnedArmRig.tip(tester,hand:hand)
            for i in 0..<32 {
                if cancelled(){return nil}
                let direction=i<8 ? V(i&1==0 ? -1:1,i&2==0 ? -1:1,i&4==0 ? -1:1):V(random.signed(),random.signed(),random.signed())
                let target=area.point(direction)
                guard let solved=net.inverse(target),
                      LearnedArmRig.apply(tester,hand:hand,normalized:net.seed(target)) else{return nil}
                let initial=LearnedArmRig.tip(tester,hand:hand)
                guard LearnedArmRig.apply(tester,hand:hand,normalized:solved.angles),
                      LearnedArmRig.clearance(tester,hand:hand).safe else{return nil}
                let delta=LearnedArmRig.tip(tester,hand:hand)-target
                pre+=simd_length_squared(zero-target)
                seedError+=simd_length_squared(initial-target)
                post+=simd_length_squared(delta)
                worst=max(worst,simd_length(delta)*1000)
                count+=1
            }
        }
        func rms(_ value:Float)->Float {sqrt(value/Float(count))*1000}
        return ArmStudyData(model:net,trials:observations.count,checks:count,
            untouchedMM:rms(pre),initialMM:rms(seedError),guidedMM:rms(post),worstMM:worst,
            durationMS:1000*(ProcessInfo.processInfo.systemUptime-begin))
    }
}

final class ArmStudyTicket {
    private let mutex=NSLock()
    private var aborted=false
    var cancelled:Bool {mutex.lock();defer{mutex.unlock()};return aborted}
    func cancel(){mutex.lock();aborted=true;mutex.unlock()}
}

struct ArmVariation {
    var state:UInt64
    mutating func signed()->Float{
        state=state &* 6364136223846793005 &+ 1442695040888963407
        return Float(state>>40)/Float(1<<23)-1
    }
}
