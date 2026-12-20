import Foundation

/// Procedurally composed movements live in RAM. An exact replay on a later
/// launch is available only if the user explicitly names the movement.
final class GreetingStudio {
    struct Take {
        let parameters:GreetingParameters
        let score:SkillGrade
        let prediction:Float
        let script:String
        let descriptionZH:String,descriptionEN:String
        func label(english:Bool)->String {
            let name=parameters.rightHand ? (english ? "right":"右"):(english ? "left":"左")
            let n=parameters.repetitions
            let duration=String(format:"%.1f",Double(parameters.duration))
            if english {
                let times=n==1 ? "once":(n==2 ? "twice":"\(n) times")
                return "I used my \(name) hand, waved \(times) and took \(duration) seconds."
            }
            return "我用\(name)手挥了 \(n) 次，用时 \(duration) 秒。"
        }
    }
    private let trial=SkillTrial()
    private let queue=DispatchQueue(label:"local.xingya.imagination",qos:.utility)
    private var revision=0
    private(set) var history=[Take]()
    private(set) var busy=false
    private(set) var attempts=0
    private var rejected=Set<String>()
    var style=GreetingPreference()
    var last:Take? {history.last}
    func cancel(){
        revision &+= 1
        if busy {trial.cancel()}
        busy=false
    }
    func forget(){cancel();history=[];rejected=[];attempts=0}
    func compose(_ context:GreetingImagination.Context,seed:UInt64,completion:@escaping (Take?)->Void) {
        cancel();busy=true;attempts=0
        attempt(context,seed,revision,completion)
    }
    private func attempt(_ context:GreetingImagination.Context,_ seed:UInt64,_ ticket:Int,_ completion:@escaping(Take?)->Void) {
        guard ticket==revision else{return}
        guard attempts<3 else{busy=false;completion(nil);return}
        attempts+=1
        let seen=Set(history.map{$0.script}).union(rejected)
        let recent=history.suffix(6).map{$0.parameters}
        // Personal taste influences the first draw only. A failed physical
        // rehearsal falls back to the unmodified ranking with a fresh seed.
        let useStyle=attempts==1 && style.uniqueRecentRatings>0
        let styleSnapshot=style
        let next=seed &+ 0x6a09e667f3bcc909
        queue.async{ [weak self] in
            var adjust:((GreetingParameters)->Float)?
            if useStyle {
                let scorer=styleSnapshot.scorer(at:Date().timeIntervalSince1970)
                adjust={scorer($0)*0.5}
            }
            let proposal=GreetingImagination.propose(context,seed:seed,avoiding:seen,recent:recent,preference:adjust)
            DispatchQueue.main.async{
                guard let self,self.revision==ticket else{return}
                guard let p=proposal,p.parameters.valid,!seen.contains(p.script),
                      p.script==p.parameters.script,
                      PracticeProblem.exercise("greet").accepts(p.script),
                      p.predictedScore.isFinite,p.passProbability.isFinite else{
                    self.attempt(context,next,ticket,completion);return
                }
                self.trial.evaluate(p.script,goal:"greet"){ [weak self] grade in
                    guard let self,self.revision==ticket else{return}
                    guard grade.valid,grade.score.isFinite,grade.score>=0.74,grade.frames>=20 else{
                        if self.rejected.count>=18 {self.rejected.removeAll()}
                        self.rejected.insert(p.script)
                        self.attempt(context,next,ticket,completion);return
                    }
                    let value=Take(parameters:p.parameters,score:grade,prediction:p.predictedScore,
                                  script:p.script,descriptionZH:p.descriptionZH,descriptionEN:p.descriptionEN)
                    self.history=Array((self.history+[value]).suffix(8))
                    self.busy=false;completion(value)
                }
            }
        }
    }
}
