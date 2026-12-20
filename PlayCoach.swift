import AppKit

/// Single owner for the hands during a match. No camera, microphone or
/// remote-service startup occurs in this controller.
final class PlayCoach {
    private unowned let app:Companion
    let match=HandMatch()
    private var panel:PlayRoom?
    private var lastPaint:PlayRoomState?
    private var visionUsed=false
    private(set) var following=false
    var active:Bool {match.active}
    var occupied:Bool {active || app.ruleCoach.active || following || app.pet?.signs.active==true}
    init(_ owner:Companion) {app=owner}
    private var allowed:Bool {
        guard let pet=app.pet else{return false}
        return !app.ruleCoach.active && app.pathStudio.available && !pet.nap && !pet.arms.active && !pet.drag &&
            !app.signals.teaching && !app.pet.fly.inspect && !app.bones.visible &&
            !app.starCoach.engaged && app.pathStudio.draft==nil
    }
    private func unavailable(_ en:Bool)->String {
        en ? "I need to stand in full-body view with my hands free. Let's finish other activities first." :
        "等我收剑起身，切回全身，先结束手边的练习吧。"
    }
    private func checkChoice(_ en:Bool)->String {
        if match.state.mode == .camera {return en ? "I'm ready to read a steady hand. Follow the panel." : "等我看清一只手，按面板提示出拳。"}
        return en ? "My move is locked. Pick rock, paper or scissors." : "我已经选好了。你出石头、剪刀还是布？"
    }
    func prepareBody(){
        let p=app.pet!
        app.choices.cancel();app.mind?.dismissInvitation()
        app.mind?.stopPresentation();app.mind?.motionPrediction.interrupt()
        app.duetMind.endReview()
        app.stopSpeaking()
        if !p.signs.active || p.live != nil {p.halt()}
        app.revision+=1;app.lastCommandAt=now()
        app.signals.reset()
        p.cortex.engage()
        p.whenInterruptingSigns={ [weak self] in self?.interrupt() }
    }
    func view()->PlayRoom {
        if let panel {return panel}
        let w=PlayRoom(state:match.state){[weak self] action in
            _=self?.action(action)
        }
        panel=w;return w
    }
    private func paint(show:Bool=false){
        let camera=match.needsSamples
        if app.sight.gameSequenceEnabled != camera {app.sight.gameSequenceEnabled=camera}
        if camera {visionUsed=true}
        if lastPaint != match.state || show {
            lastPaint=match.state
            panel?.update(match.state)
        }
        guard show && active && !app.pet.testing else{return}
        let room=view(),pet=app.pet.panel.frame
        let near=app.chat.isVisible ? pet.union(app.chat.frame):pet
        room.show(near:near)
        if !room.visible {room.show(near:pet)}
    }
    func open(english en:Bool)->String {
        if active {paint(show:true);return match.state.phase == .revealed ? result(en):checkChoice(en)}
        guard allowed,!app.gestureJournal.enabled else{return unavailable(en)}
        prepareBody()
        match.begin(at:Double(now()),camera:app.sight.active)
        paint(show:true)
        if !app.pet.testing {app.rebuild()}
        return checkChoice(en)
    }
    func interrupt(){
        if app.ruleCoach.active {app.ruleCoach.finish()}
        if active {finish()}
        if following {stopFollowing()}
    }
    func stopFollowing(){
        guard following else{return}
        following=false;app.pet.signs.stop()
    }
    func finish(){
        guard active else{return}
        let t=Double(now())
        if visionUsed || app.sight.active {app.gestureJournal.guardRelease(at:t,camera:app.sight.active)}
        match.stop(at:t);visionUsed=false
        app.sight.gameSequenceEnabled=false
        lastPaint=nil
        panel?.update(match.state);panel?.hide();panel=nil
        app.pet.signs.stop();app.signals.reset()
        if !app.pet.testing {app.rebuild()}
        if app.status.stringValue=="猜拳 · 本机" {app.status.stringValue="猜拳已结束"}
    }
    func cameraLost(){
        stopFollowing()
        guard active else{return}
        match.tick(at:Double(now()),camera:false)
        if visionUsed {app.pet.signs.stop();visionUsed=false}
        paint()
    }
    func tick(){
        guard active || following else{return}
        guard allowed,app.pet.live==nil else{interrupt();return}
        if following && (!app.gestureJournal.enabled || !app.sight.active) {stopFollowing()}
        guard active else{return}
        if !app.pet.testing && panel?.visible != true {finish();return}
        match.tick(at:Double(now()),camera:app.sight.active)
        paint()
    }
    func imitate(_ hand:VisionHandGesture){
        guard following,app.sight.active,app.gestureJournal.enabled,allowed,
              app.pet.live==nil,!active else{return}
        app.pet.signs.show(PlayHand.Sign(hand),hold:2.4)
        app.pet.cortex.engage()
    }
    private func synchronize(_ result:PlayForecast.RoundResult?){
        if let r=result {
            app.pet.signs.show(PlayHand.Sign(r.decision.choice))
            app.pet.cortex.engage()
            app.lastCommandAt=now()
        }
        paint()
    }
    @discardableResult func action(_ a:PlayRoomAction)->PlayForecast.RoundResult? {
        guard active else{return nil}
        if case .close=a {finish();return nil}
        guard allowed,app.pet.live==nil else{finish();return nil}
        let previous=match.state
        let r=match.perform(a,at:Double(now()),camera:app.sight.active)
        if previous.phase == .revealed && match.state.phase != .revealed {app.pet.signs.stop()}
        synchronize(r)
        return r
    }
    func observe(_ s:VisionSample)->Bool{
        guard active else{return false}
        guard allowed,app.pet.live==nil else{finish();return true}
        if match.needsSamples {
            synchronize(match.offer(s,at:Double(now()),camera:app.sight.active))
        }
        return true
    }
    private func result(_ en:Bool)->String {
        guard let last=match.last else{return en ? "Let's finish a round first." : "先玩完一局吧。"}
        return last.explanation(english:en)
    }
    private func tally(_ en:Bool)->String {
        let s=match.state.score
        return en ? "You've won \(s.user). I've won \(s.star). We've tied \(s.draws)." :
            "你赢了 \(s.user) 局，我赢了 \(s.star) 局，平了 \(s.draws) 局。"
    }
    private func showHand(_ value:PlayHand.Sign,_ en:Bool)->String{
        guard !active,allowed else{return unavailable(en)}
        if following {stopFollowing()}
        prepareBody()
        app.pet.signs.show(value,hold:3.3)
        let hand=GestureSequence.name(value.observed,english:en)
        return en ? "Here's \(hand)." : "我用右手做了\(hand)。"
    }
    func respond(_ choice:PlayRequest,en:Bool)->String {
        switch choice {
        case .display(let sign):return showHand(sign,en)
        case .follow:
            guard app.gestureJournal.enabled && app.sight.active else {
                return en ? "Turn on Vision and start gesture memory first." : "请先点「开启视觉」，再说「记一下我的手势」。"
            }
            guard !active,allowed else{return unavailable(en)}
            if !following {prepareBody();following=true}
            return en ? "I'll copy each new sign I can confirm with my right hand." : "每次看清一个新手势，我都会用右手跟着做。"
        case .release:
            stopFollowing()
            if app.gestureJournal.enabled {return en ? "I've stopped copying. Gesture memory is still on." : "我不再跟做了，手势记忆还开着。"}
            return en ? "I'm not copying gestures." : "已经停止跟做。"
        case .forecast,.repeatLast:
            guard app.gestureJournal.enabled,app.sight.active else{
                return en ? "Please start gesture memory first." : "先开启手势记忆吧。"
            }
            let memory=app.gestureJournal.read(at:Double(now()))
            let hand:VisionHandGesture? = choice == .forecast ? memory.guess?.gesture:memory.recent.last
            guard let hand else{return en ? "I'm not sure yet. Show me a few more signs." : "我还拿不准，再示范几次吧。"}
            return showHand(PlayHand.Sign(hand),en)
        case .start:return open(english:en)
        case .stop:
            finish()
            if app.sight.active {return en ? "The match is over. The camera is still on." : "猜拳结束，摄像头仍开启。"}
            return en ? "The match is over." : "猜拳结束了。"
        case .reason:
            guard let last=match.last else{return result(en)}
            return last.decision.explanation(english:en)+(en ? " ":"")+HandMatch.alternative(last,english:en)
        case .score:return tally(en)
        case .manual,.vision:
            if choice == .vision && !app.sight.active {
                return en ? "Use the Vision button first. You can also use the buttons to play." : "请先在聊天窗点「开启视觉」，也可以直接点按钮出拳。"
            }
            action(.setMode(choice == .vision ? .camera:.manual))
            return match.state.phase == .revealed ? result(en):checkChoice(en)
        case .again:
            action(.next)
            return active ? checkChoice(en):unavailable(en)
        case .hand(let user):
            if match.state.phase == .revealed {return en ? "Say “next round” to play again." : "这局已经结束，可以说「下一局」。"}
            if match.state.mode != .manual {return en ? "Use a hand sign, or switch to the buttons." : "当前用相机出拳，想说出口令可以切回按钮模式。"}
            guard let r=action(.choose(user.displayed)) else{return unavailable(en)}
            return r.explanation(english:en)
        }
    }
}
