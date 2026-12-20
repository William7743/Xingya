import Cocoa

/// One trial follows an explicit user command. A prediction is a question and
/// never a motor command. Replaying a guess cannot train its own successor.
final class MovementPrediction {
    enum Request {case guess,why,accept,reject,store,forget}
    struct Offer {
        let inference:MotionAssociations.Prediction
        let revision:Int,time:TimeInterval
    }
    private(set) var network=MotionAssociations()
    private(set) var proposal:Offer?
    func restore(_ data:Data?){network=MotionAssociations.load(data);proposal=nil}
    func interrupt(){proposal=nil;network.pause()}
    func cancel(){proposal=nil}
    func observe(_ code:String,at t:TimeInterval){
        proposal=nil
        if let i=MotorVocabulary.id(code){network.observe(i,at:t)}else{network.pause()}
    }
    static func request(_ key:String)->Request? {
        switch key {
        case "猜下一个动作","猜猜下一个动作","你猜下一个动作","你猜我接下来会让你做什么","你猜接下来是什么动作","你猜下一步","下一步是什么动作","predict my next move","guess my next move","what move comes next","guess the next movement":return .guess
        case "怎么猜到的","你怎么猜到的","为什么这么猜","你是怎么猜的","how did you guess","why that prediction":return .why
        case "就按你猜的做","做你猜的动作","按你猜的做","do the one you predicted","do the move you guessed":return .accept
        case "你猜错了","猜错了","没猜对","wrong guess","you guessed wrong":return .reject
        case "记住这个规律","记住动作规律","记住这个动作规律","remember this pattern","remember my movement patterns":return .store
        case "忘掉动作规律","忘记动作规律","清除动作规律","forget my movement patterns","forget these patterns":return .forget
        default:return nil
        }
    }
    func validOffer(_ revision:Int,_ t:TimeInterval)->Offer? {
        guard let item=proposal,item.revision==revision,t>=item.time,t-item.time<20,
              network.prediction(at:t)==item.inference else{proposal=nil;return nil}
        return item
    }
    func guess(revision:Int,at t:TimeInterval,en:Bool)->String {
        proposal=nil
        guard let inference=network.prediction(at:t),let move=MotorVocabulary.label(inference.action) else{
            return en ? "I don't see a clear pattern yet. Try nod, wave left, nod, wave left, then nod.":"我还没看出稳定的顺序。你可以分五次让我点头、挥左手、点头、挥左手、点头，再问一次。"
        }
        proposal=Offer(inference:inference,revision:revision,time:t)
        return en ? "My guess is to "+move.en+". Say “do the one you predicted” to try it.":"我猜你下一步会让我"+move.zh+"。想看的话就说「就按你猜的做」。"
    }
    func reason(_ guess:Offer,en:Bool)->String{
        let v=guess.inference
        let names=v.source.compactMap{MotorVocabulary.label($0)?.text(en)}.joined(separator:en ? ", then ":"、")
        let n=String(v.examples)
        let next=MotorVocabulary.label(v.action)?.text(en) ?? ""
        return en ? "I’ve seen what follows “"+names+"” "+n+" times. The strongest link is to "+next+".":"你给过我 "+n+" 次「"+names+"」之后的动作。我学到的最强关联是"+next+"。"
    }
}
extension Companion {
    /// Invoked before motion disambiguation; these exact phrases are reserved
    /// for this exchange. A generic "yes" is intentionally not a confirmation.
    func discussPrediction(_ text:String,_ key:DialogueKey,spoken:Bool,fast:String,veto:Bool)->Bool {
        guard let mind else{return false}
        let memory=mind.motionPrediction
        guard let request=MovementPrediction.request(key.words) else{
            memory.cancel();return false
        }
        let en=key.english,t=ProcessInfo.processInfo.systemUptime
        guard !pet.busy else{memory.cancel();return false}
        choices.cancel();stopSpeaking();mind.dismissInvitation();userIntent?(text)
        write(spoken ? "语音":"你",text)
        func finish(_ reply:String){
            write("星芽",reply)
            status.stringValue=en ? "On-device motion memory":"本机动作记忆"
            say(reply,monitorTurn:spoken)
        }
        let action=request == .accept || request == .store || request == .forget
        if spoken && action && (veto || (!fast.isEmpty && MovementPrediction.request(DialogueKey(fast).words) != request)){
            memory.cancel();finish(en ? "Please repeat that. I didn't change anything.":"我没有听清，先不执行。");return true
        }
        switch request {
        case .guess:
            finish(memory.guess(revision:revision,at:t,en:en))
        case .store:
            guard let data=memory.network.snapshot(),memory.network.prediction(at:t) != nil else{
                finish(en ? "There isn’t a clear pattern to save yet.":"还没有明确的动作规律可保存。");return true
            }
            let ok=mind.learner.storePatterns(data)
            finish(ok ? (en ? "I saved the movement patterns on this Mac.":"动作规律已保存在本机。"):(en ? "I couldn't save that.":"没有保存成功。"))
        case .forget:
            let ok=mind.learner.storePatterns(nil);memory.restore(nil)
            finish(ok ? (en ? "I cleared the learned movement patterns.":"我已清除学到的动作规律。"):(en ? "The file could not be updated.":"未能更新本地文件。"))
        case .reject:
            memory.cancel();finish(en ? "Show me what comes next.":"接下来你来选，我跟着学。")
        case .accept,.why:
            guard let item=memory.validOffer(revision,t),let label=MotorVocabulary.label(item.inference.action) else{
                finish(en ? "Ask me to guess your next move first.":"你可以先问我「猜下一个动作」。");return true
            }
            if request == .why {finish(memory.reason(item,en:en));return true}
            memory.cancel()
            guard !pet.arms.active,!lesson.enabled,!signals.teaching,sequence.queue.isEmpty,
                  !pet.drag,!pet.examining,!pet.rest.engaged,!pet.sword.engaged,
                  acceptMotion(label.program) else{
                finish(en ? "Let me finish the current movement first.":"我先完成现在的动作。");return true
            }
            memory.interrupt()
            finish(en ? "Okay.":"好。")
        }
        return true
    }
}
