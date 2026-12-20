import Foundation

/// The participant chooses to start a short, local experiment while Vision
/// is already running. This object cannot enable a device or issue a movement.
final class GestureJournal {
    enum Question:Equatable {
        case start,clear,stop,history,predict,explain,result
        static func read(_ text:String)->Question?{
            let a=text.precomposedStringWithCompatibilityMapping.lowercased()
            guard a.utf8.count<=140,!a.contains(where:{$0.isNewline || "@!|;<>".contains($0)}) else{return nil}
            let key=a.filter{$0.isLetter || $0.isNumber}
            let question=a.contains("?")
            switch key {
            case "记一下我的手势","记住我的手势顺序","开始记手势","记住我的手势序列","开始记手势顺序","开始手势记忆","观察我的手势顺序",
                 "remembermygestures","remembermygesturesequence","startgesturememory","learnmygesturesequence":
                return question ? nil:.start
            case "清空手势记忆","清除刚才手势规律","清除手势规律","手势清空重学","cleargesturememory","clearmygesturesequence","resetgesturesequence":
                return question ? nil:.clear
            case "停止记手势","结束手势记忆","停止记忆手势","别再记手势","停止手势记忆","结束记手势","stopgesturememory","stoprememberingmygestures","forgetmygesturesequence":
                return question ? nil:.stop
            case "刚才我做了哪些手势","我刚才做了哪些手势","我刚做了哪些手势","我刚才依次比了什么手势","刚才的手势顺序","刚刚的手势顺序是什么","回忆我的手势","我刚才比了什么手势","你记住了哪些手势","手势的顺序是什么","哪些手势",
                 "whatgesturesdidijustmake","whatgesturesdidimake","whatwasmygesturesequence","whatgesturesdidyouremember","recallmygestures","listmyrecentgestures","whichgesturesdidijustmake":return .history
            case "猜猜我下一个手势","猜猜我的下一个手势","猜我下一个手势","猜我下一手","猜猜我下一手","猜一下我下一个手势","我下一个手势是什么","猜我下一步的手势","猜下一个手势",
                 "guessmynextgesture","guessmynexthandsign","whatsmynextgesture","whatismynextgesture","whatgesturewillimakenext":return .predict
            case "为什么猜这个手势","为什么猜这一手","为什么猜下一手是这个","凭什么猜这个手势","怎么猜的手势","你的手势预测依据是什么",
                 "whythatguess","whydidyouguessthatgesture","whythisgesture","whythatgesture","howdidyoupredictmygesture":return .explain
            case "上次猜对了吗","刚才猜对了吗","上回手势猜中了吗","上一个手势猜对了吗","上次手势猜对了吗","手势猜对几次","手势预测成绩","手势猜得怎么样",
                 "wasyourlastguessright","didyouguessmygesturecorrectly","didyouguessrightlasttime","howmanygesturesdidyouguessright","howgoodwereyourgesturepredictions":return .result
            default:return nil
            }
        }
    }
    struct Environment {
        let camera:Bool,exclusive:Bool
        var available:Bool {camera && !exclusive}
    }
    private let memory=GestureSequence()
    var enabled:Bool {memory.enabled}
    private(set) var awaitingRelease=false
    var confirmed:((VisionHandGesture)->Void)?
    func guardRelease(at time:Double,camera:Bool){
        guard !enabled else{return}
        watermark=time;releaseBegan=nil;awaitingRelease=camera
    }
    private var releaseBegan:Double?
    private var watermark = -Double.infinity
    var suppressesReplay:Bool {enabled || awaitingRelease}
    func read(at t:Double)->GestureSequence.Snapshot {memory.snapshot(at:t)}
    func stop(at time:Double,camera:Bool){
        if enabled {
            memory.setEnabled(false,at:time)
            watermark=time;releaseBegan=nil;awaitingRelease=camera
        }
        if !camera {awaitingRelease=false;releaseBegan=nil}
    }
    func clear(at time:Double){
        if enabled {memory.clear(at:time)}
    }
    /// When the activity ends, first wait for a released hand. An existing
    /// bound hand signal must not fire merely because the lesson just closed.
    @discardableResult func observe(_ sample:VisionSample,at time:Double)->Bool {
        if enabled {
            if let event=memory.accept(sample,at:time) {confirmed?(event.gesture)}
            return true
        }
        guard awaitingRelease else{return false}
        if sample.handUpdated && sample.handAvailable && sample.timestamp.isFinite &&
            sample.timestamp>=watermark && sample.timestamp<=time+0.025 &&
            time-sample.timestamp<=GestureSequence.maximumArrivalAge {
            if sample.handCount==0 && sample.handGesture==nil {
                if let first=releaseBegan,sample.timestamp-first>=0.18 {
                    awaitingRelease=false;releaseBegan=nil
                }else if releaseBegan==nil {releaseBegan=sample.timestamp}
            }else {releaseBegan=nil}
        }
        return true
    }
    func tick(_ env:Environment,at time:Double) {
        if !env.available {stop(at:time,camera:env.camera)}
        else if enabled {memory.expire(at:time)}
    }
    private func describe(_ q:Question,_ state:GestureSequence.Snapshot,en:Bool)->String{
        func label(_ hand:VisionHandGesture)->String {GestureSequence.name(hand,english:en)}
        func list(_ gestures:[VisionHandGesture])->String {gestures.map(label).joined(separator:en ? ", ":"、")}
        if q == .history {
            guard !state.recent.isEmpty else{return en ? "I haven't confirmed a recent gesture. Keep one whole hand in view for a second or two.":"我还没看清最近的手势。让一只手完整入镜，保持一两秒。"}
            return en ? "In order, I saw "+list(Array(state.recent.suffix(8)))+"." :
                "我最近依次看到了"+list(Array(state.recent.suffix(8)))+"。"
        }
        if q == .result {
            guard let result=state.lastResult else{return en ? "I haven't checked a recent guess against a new gesture yet.":"最近还没有一条预测等到下一手来验证。"}
            let predicted=label(result.guess.gesture),actual=label(result.observed)
            let tally=en ? " I've got \(state.correct) of \(state.guessed) checked guesses right so far." : "这轮核对了 \(state.guessed) 次，猜中 \(state.correct) 次。"
            if result.correct {return (en ? "Yes. I expected \(predicted), and that's what I saw.":"猜中了。我猜是\(predicted)，下一手确实是\(actual)。")+tally}
            return (en ? "I missed it. I expected \(predicted) and saw \(actual).":"没猜中。我猜是\(predicted)，看到的却是\(actual)。")+tally
        }
        guard let g=state.guess else {
            return en ? "I'm not sure yet. Keep showing me one hand and repeat the pattern, with a brief hold for each gesture." :
                "我还拿不准。用一只手按顺序多示范几轮，每个手势停一两秒。"
        }
        let guess=label(g.gesture)
        if q == .predict {return en ? "My guess is \(guess). Let's see what you actually do next.":"我猜下一手是\(guess)。等你做出来，再看看我有没有猜错。"}
        let context=list(g.context)
        return en ? "After \(context), I saw \(guess) in \(g.agreements) of \(g.examples) recent examples. That's why I'm guessing \(guess)." :
            "在\(context)之后，最近 \(g.examples) 次有 \(g.agreements) 次你接着做了\(guess)。所以这一手我猜是\(guess)。"
    }
    func answer(_ request:Question,english en:Bool,env:Environment,time:Double,spoken:Bool=false,matched:Bool=false)->String {
        tick(env,at:time)
        if request == .stop {
            stop(at:time,camera:env.camera)
            if env.camera {return en ? "Gesture memory cleared. The camera is still on.":"手势记忆已结束并清空。摄像头仍开着。"}
            return en ? "Gesture memory and the camera are off.":"手势记忆和摄像头都已关闭。"
        }
        if !env.camera {
            return en ? "My camera is off. Turn on Vision in my chat, then say “remember my gestures.”" :
                "摄像头还没开。请先在聊天窗点「开启视觉」，再说「记一下我的手势」。"
        }
        if !env.available {
            return en ? "Please finish the other visual lesson first.":"请先结束另一项视觉教学或跟随练习。"
        }
        if spoken && !matched && (request == .start || request == .clear) {
            return en ? "I didn't hear that clearly. Type the gesture memory request to confirm." :
                "两次识别没有核对上。请打字确认手势记忆操作。"
        }
        if request == .start {
            if enabled {return en ? "I'm still watching the sequence. Show me the next gesture.":"我还在记顺序。可以接着示范下一手。"}
            memory.setEnabled(true,at:time)
            awaitingRelease=false;releaseBegan=nil
            return en ? "Show one hand. Hold an open palm, a fist and a V sign for a second or two each. Repeat the sequence a few times. I don't save video." :
                "让我看一只手。试试张掌、握拳、比耶，每个停一两秒，按顺序来几轮。我只在本机短暂记手势，不保存录像。"
        }
        guard enabled else{return en ? "Gesture memory is off. Say “remember my gestures” to start.":"手势记忆还没开。说「记一下我的手势」就可以开始了。"}
        if request == .clear {
            clear(at:time)
            return en ? "The sequence and what I learned from it are cleared. Let's start fresh." : "顺序和学到的规律都清空了，可以重新示范。"
        }
        return describe(request,read(at:time),en:en)
    }
}
