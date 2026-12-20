import Cocoa

/// Only independent Vision hand observations count. Cached classifications
/// from repeated face updates, missing landmarks, and ambiguous poses do not.
final class HandSignals {
    enum Event {
        case waiting, progress(Int), unstable, conflict, timeout, learned(String,GestureUnit), replay(String)
    }
    static let required=GestureUnit.minimumFrames
    static let threshold=GestureUnit.triggerThreshold
    private var samples=[GestureCode]()
    private var started=0.0,lastStamp = -1.0,lastMatch = -100.0,lastSeen = -100.0
    private var candidate="",matches=0,released=0
    private(set) var training:String?
    private var locked=false
    var teaching:Bool {training != nil}
    func suppressDefault(_ time:Double)->Bool {teaching || locked || time-lastSeen<1.75}
    func begin(_ name:String,now time:Double){
        reset();started=time;training=name
        lastSeen=time
    }
    func reset(){
        training=nil;samples.removeAll();candidate="";matches=0
        lastStamp = -1;lastSeen = -100;lastMatch = -100;released=0;locked=false
    }
    func expire(_ time:Double)->Bool {
        if teaching && time-started>50 {end(time);return true}
        return false
    }
    private func end(_ time:Double){
        training=nil;samples.removeAll();matches=0;candidate="";lastSeen=time
        locked=true;released=0
    }
    func ingest(_ code:GestureCode?,hands:Int,stamp:Double,time:Double,book:[NamedMovement])->Event {
        if expire(time){return .timeout}
        guard stamp.isFinite,time.isFinite,time>=stamp-0.07,time-stamp<1.45,stamp>lastStamp+0.08 else{return .waiting}
        let gap=stamp-lastStamp
        if gap>1.9 {samples.removeAll();matches=0;candidate="";released=0}
        lastStamp=stamp
        if locked {
            released = hands==0 ? released+1:0
            if released>=2 {released=0;locked=false;lastSeen=time}
            return .waiting
        }
        guard hands==1,let code else{
            candidate="";matches=0
            if teaching {samples.removeAll();return .progress(0)}
            return .waiting
        }
        if let target=training {
            guard stamp>=started+0.5 else{return .waiting}
            lastSeen=time;samples.append(code)
            guard samples.count>=Self.required else{return .progress(samples.count)}
            guard let neuron=GestureUnit.trained(samples),neuron.valid else{
                samples.removeFirst();return .unstable
            }
            end(time)
            if book.contains(where:{$0.key != NamedMovement.key(target) && $0.signal?.conflicts(neuron)==true}) {return .conflict}
            return .learned(target,neuron)
        }
        guard time-lastMatch>5 else{return .waiting}
        let recognized=book.compactMap { entry -> (String,Float)? in
            guard let signal=entry.signal else{return nil}
            let score=signal.response(code)
            return score.isFinite ? (entry.key,score):nil
        }.sorted{$0.1>$1.1}
        guard let best=recognized.first,best.1>=Self.threshold,
              recognized.count<2 || best.1-recognized[1].1>0.14 else{
            candidate="";matches=0;return .waiting
        }
        lastSeen=time
        matches=candidate==best.0 ? matches+1:1;candidate=best.0
        guard matches>=2 else{return .waiting}
        lastMatch=time;end(time)
        return .replay(best.0)
    }
}

extension Companion {
    func startSignal(_ name:String,en:Bool)->String {
        guard let entry=repertoire.find(name) else{return en ? "First name a move to teach me.":"请先给做过的动作起名，再教我对应的手势。"}
        guard entry.signal==nil else{return en ? "Remove the existing hand signal first.":"这个动作已经有手势了，请先在动作库里解除旧手势。"}
        guard sight.active else{return en ? "Turn on Vision in this chat, then choose the move again.":"请先点上方的「开启视觉」，再选择要绑定的动作。"}
        guard !lesson.enabled,!pet.reach.engaged,!pet.busy,!pet.examining,!pet.nap,!pet.arms.active,!pet.sword.engaged,!pet.rest.engaged else{
            return en ? "Let's finish what we're doing first.":"请先结束其他任务，让我站好、收剑。"
        }
        guard mind?.enabled==true,pet.cortex.available else{
            return en ? "Resume autonomous actions and the regional network first.":"请先恢复自主活动并开启仿人脑。"
        }
        autonomousInterruption?()
        objectStudy.abortForMovement()
        signals.begin(entry.name,now:Double(now()));rebuild()
        return en ? "Hold one hand steady, with every finger in view. I’ll learn its shape on this Mac. Lower your hand, then show it again.":"请伸出一只手，让五根手指都入镜，保持几秒。我会在本机记住手形。学完先放下手，再举起来试试。"
    }
    func signalRequest(_ key:DialogueKey)->String? {
        let v=key.words
        if ["取消手势教学","取消手势学习","cancel hand signal"].contains(v) {
            signals.reset();rebuild()
            return key.english ? "Okay.":"好。"
        }
        let starters=["绑定手势到","给动作绑定手势","学习手势动作","教你手势","teach a signal for ","bind hand signal to "]
        for prefix in starters where v.hasPrefix(prefix) {
            let name=String(v.dropFirst(prefix.count)).trimmingCharacters(in:.whitespaces.union(.punctuationCharacters))
            return startSignal(name,en:key.english)
        }
        if v.hasPrefix("给"),v.hasSuffix("绑定手势"),v.count>5 {
            return startSignal(String(v.dropFirst().dropLast(4)),en:false)
        }
        return nil
    }
    @objc func teachSignal(_ item:NSMenuItem) {
        guard let name=item.representedObject as? String else{return}
        if !chat.isVisible {show()}
        let answer=startSignal(name,en:false)
        write("星芽",answer)
        if signals.teaching {status.stringValue="学习手势 · 让一只手完整入镜"}
    }
    @objc func removeSignal(_ item:NSMenuItem) {
        guard let name=item.representedObject as? String,let entry=repertoire.find(name),entry.signal != nil else{return}
        let prompt=NSAlert()
        prompt.messageText="解除「"+entry.name+"」的手势？"
        prompt.informativeText="移除手形特征，保留动作。"
        prompt.addButton(withTitle:"取消");prompt.addButton(withTitle:"解除")
        if prompt.runModal() == .alertSecondButtonReturn {
            if repertoire.attach(nil,to:entry.name){
                signals.reset();status.stringValue="已移除手势，动作仍可回放";rebuild()
            }else{status.stringValue="没有保存此次更改"}
        }
    }
    @objc func stopSignal(){signals.reset();status.stringValue="已停止手势学习";rebuild()}
    func signalExpired(){
        guard signals.teaching,signals.expire(Double(now())) else{return}
        finishHandLesson("还没看清，本次没有保存手势。请保持手掌正对镜头。")
    }
    func finishHandLesson(_ message:String){
        status.stringValue=message
        write("星芽",message);rebuild()
    }
    func recognizeSignal(_ sample:VisionSample){
        guard sample.handUpdated,sample.handAvailable,!lesson.enabled else{return}
        let t=Double(now())
        guard signals.teaching || repertoire.items.contains(where:{$0.signal != nil}) else{return}
        let response=signals.ingest(sample.handShape,hands:sample.handCount,stamp:sample.timestamp,time:t,book:repertoire.items)
        switch response {
        case .waiting:break
        case .timeout:finishHandLesson("手势学习超时，没有保存。")
        case .progress(let n):
            status.stringValue=n==0 ? "请只伸出一只手，五指都要入镜":"学习手势 · 保持不动 "+String(n)+" / "+String(HandSignals.required)
        case .unstable:status.stringValue="手形还不稳定。请保持不动。"
        case .conflict:finishHandLesson("和已有手势太像了。换一个区别明显的手势试试。")
        case .learned(let name,let neuron):
            if repertoire.attach(neuron,to:name) {
                let line=lastLocaleEnglish ? "Signal learned. Lower your hand, then show it again.":"学会了。先把手放下两秒，再做一次，我就会做「"+name+"」。"
                finishHandLesson(line)
            }else{finishHandLesson("没能记住这个手势。原来的动作仍然保留。")}
        case .replay(let key):
            if let entry=repertoire.find(key),sight.active,mind?.react(to:entry,at:G(t))==true {
                status.stringValue="认出手势 · "+entry.name
            }
        }
    }
}
