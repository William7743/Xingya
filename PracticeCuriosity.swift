import Foundation

/// Bounded intrinsic task ranking. The caller owns the actual library,
/// physical trial, manual priority, quiet state, cooldown and coach limits.
struct PracticeCuriosity: Codable {
    struct Opportunity {
        let problem:PracticeProblem
        let transferCount:Int
        let transferToken:UInt64
        let neighborGain:Float
        let mirroredKnown:Bool
    }
    struct Choice {
        let problem:PracticeProblem
        let score:Float
        let transferCount:Int
        let expectedProgress:Float
        let reason:String
    }
    private struct Evidence:Codable {
        var attempts=0,successes=0
        var gainSum:Float=0,best:Float=0
        var mastered=false
        var lastTransferToken:UInt64=0
        var lastAt:TimeInterval = -1e12
    }
    private var byGoal=[String:Evidence]()
    private var byFamily=[String:Evidence]()
    private(set) var lastGoal:String?
    private(set) var totalCompleted=0

    static func restored(_ bytes:Data?)->PracticeCuriosity {
        guard let bytes,bytes.count<=64_000,let saved=try? JSONDecoder().decode(PracticeCuriosity.self,from:bytes),
              saved.byGoal.count<=40,saved.byFamily.count<=8,(0...500_000).contains(saved.totalCompleted) else{return Self()}
        for (name,e) in Array(saved.byGoal)+Array(saved.byFamily){
            guard name.count<24,(0...500_000).contains(e.attempts),e.successes>=0,e.successes<=e.attempts,
                  e.gainSum.isFinite,e.gainSum>=0,e.gainSum<=Float(e.attempts)+1,
                  (0...1).contains(e.best),e.lastAt.isFinite else{return Self()}
        }
        return saved
    }
    mutating func reset(){self=PracticeCuriosity()}
    mutating func forget(_ goal:String){
        byGoal.removeValue(forKey:goal)
        // Family aggregate is derived from remaining task outcomes.
        byFamily.removeAll()
        for (id,e) in byGoal {
            let key=Self.family(id)
            var value=byFamily[key] ?? Evidence()
            merge(e,into:&value);byFamily[key]=value
        }
        if lastGoal==goal {lastGoal=nil}
    }
    // Build when the verified-skill list or offered library changes, not at
    // the foreground character's animation rate.
    static func opportunities(_ library:[PracticeProblem],known:[VerifiedSkill])->[Opportunity] {
        let valid=known.filter{$0.acceptable}
        let builtIn=PracticeProblem.overhead.values.sorted{$0.problem.id<$1.problem.id}
        let knownIds=Set(valid.map{$0.problem.id})
        let neighborhood=valid+builtIn.filter{$0.acceptable && !knownIds.contains($0.problem.id)}
        let learned=Set(neighborhood.map{$0.problem.id})
        var seen=Set<String>()
        return library.compactMap { p in
            guard seen.insert(p.id).inserted,!learned.contains(p.id),p.isRecognized,p.accepts(p.script) else{return nil}
            // Match the production transfer generator's actual memo inputs.
            // Overhead built-ins contribute evidence; they are not promised as
            // new transfer candidates unless the caller includes them in known.
            let candidates=SkillTransfer.candidates(for:p,from:valid)
            let nearby=neighborhood.filter{family($0.problem.id)==family(p.id)}
            let gains=nearby.map{unit(Float($0.after.score-$0.before.score))}
            let average=gains.isEmpty ? 0:gains.reduce(0,+)/Float(gains.count)
            let mirroredKnown=mirror(p.id).map{learned.contains($0)} ?? false
            return Opportunity(problem:p,transferCount:candidates.count,transferToken:token(candidates),
                               neighborGain:average,mirroredKnown:mirroredKnown)
        }
    }
    private static func mirror(_ id:String)->String? {
        guard id.hasPrefix("lto") || id.hasPrefix("rto") else{return nil}
        let side=id.hasPrefix("l") ? "r":"l"
        var part=String(id.dropFirst(3))
        if part.hasPrefix("l") {part="r"+part.dropFirst()}
        else if part.hasPrefix("r") {part="l"+part.dropFirst()}
        return side+"to"+part
    }
    // Numeric stable identifier of the bounded transfer opportunities. It
    // records no source motion text, image, or external information.
    private static func token(_ candidates:[String])->UInt64 {
        guard !candidates.isEmpty else{return 0}
        var result:UInt64=14695981039346656037
        for s in candidates.sorted() {
            for byte in s.utf8 {result=(result^UInt64(byte)) &* 1099511628211}
            result=(result^255) &* 1099511628211
        }
        return result
    }
    // Give small, nearby generalizations of an explicit reaction. The stored
    // rating for this exact goal always has priority when it is available.
    static func preference(_ id:String,ratings:[String:MotorMemo.Preference])->Float {
        if let exact=ratings["move_"+id] {return exact.value}
        if let reflected=mirror(id),let value=ratings["move_"+reflected] {return 0.7*value.value}
        var sum:Float=0,count:Float=0
        for (key,p) in ratings where key.hasPrefix("move_") {
            if Self.family(String(key.dropFirst(5)))==Self.family(id) {sum+=p.value;count+=1}
        }
        return count>0 ? (sum/count)*0.37:0
    }
    private static func family(_ goal:String)->String {
        let part=String(goal.dropFirst(3))
        if ["nose","forehead","chin","head"].contains(part){return "face"}
        if ["lshoulder","rshoulder","lelbow","relbow"].contains(part){return "shoulder"}
        if ["chest","belly","lhip","rhip"].contains(part){return "torso"}
        if ["lhand","rhand"].contains(part)||goal=="palms"{return "hands"}
        return "expressive"
    }
    private static func unit(_ value:Float)->Float {value.isFinite ? max(0,min(1,value)):0}
    private func expected(_ family:String)->Float {
        let e=byFamily[family] ?? Evidence()
        // Shrink the observed accepted gain toward a weak prior to avoid
        // suppressing a whole anatomical neighborhood after one failed task.
        let gain=(e.gainSum+0.28)/Float(e.attempts+1)
        let success=Float(e.successes+1)/Float(e.attempts+2)
        return Self.unit(0.72*gain+0.28*success)
    }
    /// Score only the library entries the caller says are eligible. A pending
    /// explicit user request must be handled before this selector.
    func choose(_ candidates:[Opportunity],preferences:[String:Float]=[:],
                at time:TimeInterval,allowAutonomous:Bool)->Choice? {
        guard allowAutonomous,time.isFinite else{return nil}
        var best:Choice?
        for c in candidates {
            let id=c.problem.id
            let e=byGoal[id] ?? Evidence()
            guard !e.mastered,e.attempts<2 else{continue}
            if e.attempts>0 {
                // A completed failed search remains exhausted until a materially
                // different verified transfer becomes available and has cooled.
                guard c.transferCount>0,c.transferToken != e.lastTransferToken,
                      time-e.lastAt>=120 else{continue}
            }
            let raw=preferences[id] ?? 0
            let user=raw.isFinite ? max(-1,min(1,raw)):0
            // An expressly disliked capability is not promoted autonomously.
            guard user > -0.75 else{continue}
            let progress=expected(Self.family(id))
            let transfer:Float=c.transferCount>=2 ? 1:c.transferCount==1 ? 0.45:0
            let novelty:Float=e.attempts==0 ? 1:0
            let history=byFamily[Self.family(id)] ?? Evidence()
            let lowProgress:Float=(history.attempts>0 && history.successes==0) ? 0.18:0
            let score=0.39*transfer+0.34*progress+0.18*novelty+0.28*user
                      + 0.16*c.neighborGain+(c.mirroredKnown ? 0.22:0)
                      - 0.12*Float(e.attempts)-lowProgress
            guard score>=0.08 else{continue}
            let reason:String
            if user>0.35 {
                reason="偏好反馈支持这项能力，先在独立身体上验证"
            }else if c.mirroredKnown {
                reason="已有镜像动作实测通过，尝试把这项能力迁移到另一侧"
            }else if c.transferCount>0 {
                reason="有"+String(c.transferCount)+"个来自已验证邻近动作的可试候选"
            }else if (byFamily[Self.family(id)]?.attempts ?? 0)>0 {
                reason="根据同类动作的实测学习进步，尝试一个尚未熟练的目标"
            }else {
                reason="这是尚未验证的备选动作，先实测试做效果"
            }
            let choice=Choice(problem:c.problem,score:score,transferCount:c.transferCount,
                              expectedProgress:progress,reason:reason)
            if best==nil || score>best!.score+0.0001 {best=choice}
        }
        return best
    }
    /// Update only after a completed physical search. Canceled/incomplete
    /// trials, rejected proposals and mere generated code do not provide gain.
    mutating func observe(_ opportunity:Opportunity,baseline:SkillGrade,result:VerifiedSkill?,
                          at time:TimeInterval,completed:Bool) {
        guard completed,time.isFinite,baseline.score.isFinite,(0...1).contains(baseline.score),
              baseline.frames>=0 else{return}
        let id=opportunity.problem.id
        var e=byGoal[id] ?? Evidence()
        guard e.attempts<5000 else{return}
        let accepted=result.map{$0.problem==opportunity.problem && $0.acceptable && abs($0.before.score-baseline.score)<0.0001} ?? false
        let achieved=accepted ? Float(result!.after.score):Float(baseline.score)
        let gain=accepted ? Self.unit(Float(result!.after.score-baseline.score)):0
        let mastered=accepted || (baseline.valid && baseline.frames>=20 && baseline.score>=0.82)
        var delta=Evidence()
        delta.attempts=1;delta.successes=accepted ? 1:0;delta.gainSum=gain;delta.best=achieved
        delta.mastered=mastered;delta.lastAt=time;delta.lastTransferToken=opportunity.transferToken
        merge(delta,into:&e)
        byGoal[id]=e
        var family=byFamily[Self.family(id)] ?? Evidence()
        merge(delta,into:&family);byFamily[Self.family(id)]=family
        totalCompleted+=1;lastGoal=id
    }
    private func merge(_ from:Evidence,into to:inout Evidence){
        to.attempts+=from.attempts;to.successes+=from.successes
        to.gainSum+=from.gainSum;to.best=max(to.best,from.best)
        to.mastered = to.mastered || from.mastered
        if from.lastAt>=to.lastAt {to.lastAt=from.lastAt;to.lastTransferToken=from.lastTransferToken}
    }
}
