import Cocoa
extension Companion {
    func beginTrace(_ pen:AirPen,side:LiveReachHand,title:String)->Bool {
        guard !pet.busy,!pet.drag,!pet.arms.active,!pet.rest.engaged,!pet.sword.engaged,!pet.examining,
              !lesson.enabled,!signals.teaching,sequence.queue.isEmpty,!portraitMode else{return false}
        strokes.cancelCamera()
        objectStudy.abortForMovement();choices.cancel();mind?.dismissInvitation();mind?.stopPresentation()
        mind?.motionPrediction.interrupt();signals.reset();context.reset();taste.reset();lastDemonstration=nil
        pet.halt();pet.nap=false
        revision+=1;lastCommandAt=now()
        if !pet.testing && !pet.panel.isVisible {pet.home()}
        pet.reach.draw(pen,hand:side,title:title)
        return true
    }
    func starDrawing(_ subject:StarRequest.Subject,side:LiveReachHand?,english en:Bool)->String{
        guard !pet.busy,!pet.drag,!pet.arms.active,!pet.rest.engaged,!pet.sword.engaged,!pet.examining,
              !lesson.enabled,!signals.teaching,sequence.queue.isEmpty,!portraitMode else {
            return en ? "Let me stand up in full-body view with my hands free first.":"需要全身显示，站好、收剑、空出双手才能画。"
        }
        var art:AirPen?,pattern:NeuralOrnament?,ordered=0
        switch subject {
        case .heart:art=AirPen(shape:.heart)
        case .star:art=AirPen(shape:.star)
        case .circle:art=AirPen(shape:.circle)
        case .spiral:art=AirPen(shape:.spiral)
        case .infinity:art=AirPen(shape:.infinity)
        case .glyph(let letter):
            if let strokes=HanziAtlas.shared?.strokes(letter),let plan=AirPen(hanzi:strokes) {art=plan;ordered=strokes.count}
            else {art=AirPen(glyph:letter)}
        case .neural:
            let brain=pet.cortex,fly=pet.fly
            guard brain.available else{return en ? "The regional simulation needs to be running.":"需要先开启仿人脑模拟，等到有实际活动数据再画。"}
            let wing=fly.available ? (fly.feedback.wingRight-fly.feedback.wingLeft):0
            pattern=NeuralOrnament(rates:brain.last.rates,drive:brain.drive,flyDirection:fly.available ? fly.gaze:nil,wingDifference:wing)
            guard let pattern else{return en ? "I'm waiting for the next neural sample.":"还在等一组活动数据，请稍后再试。"}
            art=AirPen(strokes:[pattern.path])
        }
        guard let pen=art else{return en ? "That outline is too complex for one trace. Try a single simpler character or shape.":"这个轮廓有点复杂，换个简单的单字或图形试试。"}
        let hand=side ?? (pet.cortex.drive.gaze>0.15 ? .left:.right)
        let limb=hand == .left ? (en ? "left":"左手"):(en ? "right":"右手")
        guard beginTrace(pen,side:hand,title:subject.zh) else{return en ? "Give me a moment.":"等我一下。"}
        let description:String,explanation:String
        if let pattern {
            let extra=pattern.usedFly ? (en ? " I included the fly simulation's directional signal.":"朝向也接了果蝇模型的方向信号。"):""
            description=en ? "I'll draw a \(pattern.petals)-lobed pattern with my \(limb) hand.":"我用\(limb)画一道\(pattern.petals)瓣星纹。"
            explanation=en ? "I turned a snapshot of 95 simulated regions into a curve. The activity shifts the lobes and rotation."+extra:"我把模拟的 95 个脑区当时的活动值变成一条曲线。活动的分布影响花瓣的起伏和朝向。"+extra
        } else {
            description=en ? "I'll draw \(subject.en) with my \(limb) hand.":"我用\(limb)画「\(subject.zh)」。"
            if ordered>0 {
                explanation=en ? "I followed \(ordered) ordered centerlines in the character data. I raised my index finger between strokes. The light is the path I actually reached.":"我读了这个字的 \(ordered) 笔中心线，按顺序计算指尖目标。每笔结束后抬手，只有实际指尖经过的位置会发光。"
            }else if case .glyph = subject {
                explanation=en ? "I traced the outline of a local font with my index finger, lifting it between outlines. The light follows the fingertip.":"我从本机字体取出了「\(subject.zh)」的轮廓，换一段轮廓时就抬手。星光沿实际指尖走。这种写法用的是字形轮廓。"
            }else{
                explanation=en ? "I computed the curve, solved for my elbow and wrist, and lit the path of my actual fingertip.":"我先算出曲线，再一帧帧调整肘和手腕。每一小段星光都来自食指实际经过的位置。"
            }
        }
        starExplanation=explanation
        return description
    }
    func handleStar(_ text:String,key:DialogueKey,spoken:Bool,fast:String,veto:Bool)->Bool {
        guard let request=StarRequest.parse(text),!pet.busy || request == .stop else{return false}
        let en=key.english
        stopSpeaking();write(spoken ? "语音":"你",text)
        let response:String
        switch request {
        case .stop:
            if pet.reach.source == .drawing {pet.reach.stop();revision+=1;lastCommandAt=now()}
            response=en ? "Okay.":"好。"
        case .explain:
            response=starExplanation ?? (en ? "Try “Draw your neural activity” first.":"先对我说「画出你的神经活动」试试。")
        case .draw(let subject,let hand):
            if spoken && (veto || (!fast.isEmpty && StarRequest.parse(fast) != request)){
                response=en ? "I didn't quite catch which shape to draw.":"要画的内容我没听清，请再说一遍。"
            }else{
                userIntent?(text);response=starDrawing(subject,side:hand,english:en)
            }
        }
        write("星芽",response);status.stringValue=pet.reach.source == .drawing ? "星光笔 · 说「停笔」结束":"星光笔"
        if !pet.busy {say(response,monitorTurn:spoken)}
        return true
    }
    func acceptRelay(_ value:String)->Bool{
        if value.hasPrefix("@path ") {return pathStudio.relay(value)}
        if let wire=TraceWire(value),case .draw(let subject,let hand)?=StarRequest(trace:wire) {
            let before=revision
            _=starDrawing(subject,side:hand,english:lastLocaleEnglish)
            return revision != before && pet.reach.art != nil
        }
        return acceptMotion(value)
    }
    @objc func writeStar(){_=acceptWords("用右手在空中写个星字",fromEar:false,fast:"")}
    @objc func drawPattern(){_=acceptWords("画出你的神经活动",fromEar:false,fast:"")}
}
