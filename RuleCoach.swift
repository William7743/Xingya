import AppKit

/// A local two-rule turn. The participant alone knows when the rule changes.
final class RuleCoach {
    private unowned let app:Companion
    let match=RuleMatch()
    private var panel:RuleRoom?
    private var lastState:RuleRoomState?
    var active:Bool {match.active}
    init(_ owner:Companion){app=owner}
    private var allowed:Bool {
        guard let p=app.pet else{return false}
        return app.pathStudio.available && !p.nap && !p.drag && !p.fly.inspect && !app.bones.visible &&
            !app.playCoach.active && !app.playCoach.following && !app.gestureJournal.enabled &&
            app.pathStudio.draft==nil && !app.signals.teaching
    }
    private func busy(_ en:Bool)->String{
        en ? "Let's finish other activities and stand in full-body view first." :
            "先回到全身视图，起身收剑，结束其他练习或手势记忆。"
    }
    func view()->RuleRoom {
        if let panel {return panel}
        let v=RuleRoom(state:match.state){ [weak self] a in self?.perform(a) }
        panel=v;return v
    }
    private func paint(present:Bool=false,force:Bool=false){
        guard active else{return}
        if app.sight.gameSequenceEnabled != match.needsSamples {app.sight.gameSequenceEnabled=match.needsSamples}
        if force || present || lastState != match.state {
            lastState=match.state;panel?.update(match.state)
        }
        guard present && !app.pet.testing else{return}
        let p=app.pet.panel.frame,v=view()
        v.show(near:app.chat.isVisible ? p.union(app.chat.frame):p)
        if !v.visible {v.show(near:p)}
    }
    func open(_ en:Bool)->String {
        guard !active else{paint(present:true);return instruction(en)}
        guard allowed else{return busy(en)}
        app.playCoach.prepareBody()
        match.start(app.sight.active,at:Double(now()))
        paint(present:true)
        if !app.pet.testing {app.rebuild()}
        return en ? "Secretly choose copy or swap fist and palm. Point and peace always match. Make a sign, then tell me correct or wrong." :
            "你心里选照做或拳掌互换，随时可以换规则。食指和耶都照做。你先出题，等我回答再说「对了」或「不对」。"
    }
    func finish(){
        guard active else{return}
        if match.usedCamera || app.sight.active {app.gestureJournal.guardRelease(at:Double(now()),camera:app.sight.active)}
        match.stop()
        app.sight.gameSequenceEnabled=false
        app.pet.signs.stop();app.signals.reset()
        let old=panel;panel=nil;lastState=nil
        old?.update(match.state);old?.hide()
        if !app.pet.testing {app.rebuild()}
        if app.status.stringValue=="默契挑战 · 本机" {app.status.stringValue="默契挑战已结束"}
    }
    func tick(){
        guard active else{return}
        guard allowed,app.pet.live==nil,app.pet.testing || panel?.visible==true else{finish();return}
        let used=match.usedCamera
        match.tick(app.sight.active,at:Double(now()))
        if used && !match.usedCamera {app.pet.signs.stop()}
        paint()
    }
    func cameraLost(){
        guard active else{return}
        if match.usedCamera {app.pet.signs.stop()}
        match.tick(false,at:Double(now()))
        paint()
    }
    private func present(_ answer:RuleExchange?){
        guard let turn=answer else{return}
        app.pet.signs.show(turn.response.hand,hold:5)
        app.pet.cortex.engage();app.lastCommandAt=now()
    }
    @discardableResult func perform(_ action:RuleRoomAction)->RuleExchange?{
        guard active else{return nil}
        if case .close=action {finish();return nil}
        guard allowed,app.pet.live==nil else{finish();return nil}
        let before=match.state
        let answer=match.perform(action,camera:app.sight.active,at:Double(now()))
        if before.pending != nil && match.state.pending==nil {
            app.pet.signs.stop()
            if match.state.graded==before.graded+1 {
                app.pet.cortex.engage()
                if match.state.score>before.score {app.pet.cortex.reinforce(1)}
            }
        }
        present(answer)
        paint(force:true)
        return answer
    }
    func observe(_ sample:VisionSample)->Bool {
        guard active else{return false}
        guard allowed,app.pet.live==nil else{finish();return true}
        if match.needsSamples {
            let answer=match.offer(sample,camera:app.sight.active,at:Double(now()))
            present(answer);paint()
        }
        return true
    }
    private func instruction(_ en:Bool)->String {
        switch match.state.stage {
        case .ready:return en ? "Show me a fist, palm, index finger or peace sign." : "可以出拳头、手掌、食指或耶。"
        case .release:return en ? "Keep your face in view and lower your hand first." : "让镜头看清一张脸，先把手放下。"
        case .observe:return en ? "Hold one sign steady." : "请举起一只手，保持手势。"
        case .answer:return en ? "Please grade this answer, or skip it." : "先告诉我对不对，也可以说「跳过」。"
        case .timeout:return en ? "Time is up. Try again or use the buttons." : "这次没看清，可以重试或用按钮。"
        case .noCamera:return en ? "Turn on Vision yourself or use the buttons." : "可以在聊天里开启视觉，或者改用手动出题。"
        }
    }
    private func thought(_ en:Bool)->String {
        let s=match.state
        if abs(s.tilt)<0.2 || s.graded==0 {return en ? "I'm still figuring it out. Fists and palms help me tell the rules apart." : "现在还在试探。拳头和手掌最能帮我分辨规则。"}
        if s.tilt>0 {return en ? "From your feedback, I lean toward swapping fist and palm." : "听了你的反馈，我现在更倾向于拳头和手掌互换。"}
        return en ? "From your feedback, I lean toward copying you." : "听了你的反馈，我现在更倾向于照着做。"
    }
    private func explain(_ en:Bool)->String {
        guard let e=match.state.pending,let zero=match.mind.decide(e.cue.rawValue,withoutContext:true),let baseline=RuleSign(rawValue:zero.answer) else{return thought(en)}
        if e.cue == .point || e.cue == .peace {
            return en ? "Both rules use the same response for this sign. It can't distinguish them." :
                "这道题在两种规则下都要照做，单靠它分不清规则。"
        }
        if baseline != e.response {
            return en ? "Ignoring earlier feedback, I would show \(baseline.label(true)). With that feedback I picked \(e.response.label(true))." :
                "我又把之前的反馈暂时去掉算了一次，会出\(baseline.label(false))。带着反馈，我刚才选了\(e.response.label(false))。"
        }
        return thought(en)+(en ? " Ignoring the feedback would give the same sign this time." : "这次去掉之前的反馈，算出的手势也一样。")
    }
    func reply(_ request:RuleRequest,_ en:Bool)->String {
        switch request {
        case .open:return open(en)
        case .stop:
            finish()
            if app.sight.active {return en ? "Round history cleared. Vision remains on." : "本局记录已清空，视觉仍开着。"}
            return en ? "Challenge closed and its temporary memory cleared." : "默契挑战已结束，这一局的记忆清空了。"
        case .read:return thought(en)
        case .why:return explain(en)
        case .score:
            let s=match.state
            return en ? "You marked \(s.score) of \(s.graded) answers correct." : "你评了 \(s.graded) 次，其中 \(s.score) 次答对了。"
        case .again:
            perform(.restart)
            return en ? "New session. You can change the rule without telling me." : "已经重新开始，换规则不用告诉我。"
        case .cue(let cue):
            guard let e=perform(.present(cue)) else{return instruction(en)}
            return en ? "My answer is \(e.response.label(true)). Correct or wrong?" : "我出\(e.response.label(false))。对不对？"
        case .grade(let result):
            guard match.state.pending != nil else{return instruction(en)}
            if let result {perform(.judge(result))}else{perform(.skip)}
            if result==nil {return en ? "Skipped. I left my guess unchanged." : "这次跳过，我保留之前的判断。"}
            return thought(en)
        case .camera(let value):
            if value && !app.sight.active {return en ? "Enable Vision in chat first." : "请先在聊天窗点「开启视觉」。"}
            perform(.camera(value));return instruction(en)
        case .retry:perform(.retry);return instruction(en)
        }
    }
}
