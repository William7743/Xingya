import AppKit

enum ArmRequest {
    case show,learn,invent(Bool?),describe,stop,save,forget,route(SpatialIntent.Plan),invalid(SpatialIntent.Rejection)
    static func recognize(_ text:String)->ArmRequest?{
        let key=DialogueKey(text)
        switch key.words {
        case "学会伸手","打开伸手练习","打开空间练习","伸手练习","open reach practice","show reaching practice","reach practice":return .show
        case "学习伸手","教你伸手","自己学会伸手","从头学习伸手","重新学习伸手","learn to reach","learn how to reach","relearn how to reach":return .learn
        case "自己出一道伸手题","自己出道伸手题","自己设计伸手路线","自己设计一条路线","试一条新路线","自己练习伸手","invent a reach","try a new reach","practice reaching":return .invent(nil)
        case "用左手试一条新路线","左手自己出题","左手自己练习伸手","invent a reach with your left hand","make up a path with your left hand":return .invent(true)
        case "用右手试一条新路线","右手自己出题","右手自己练习伸手","invent a reach with your right hand","make up a path with your right hand":return .invent(false)
        case "你怎么学会伸手的","你是怎么学会伸手的","你怎么知道手往哪儿伸","伸手学得怎么样","刚才伸得准吗","你怎么选的路线","为什么选这条路线","你为什么选这条路线","你是怎么伸手的","how did you learn to reach","why this path","how accurate was that reach","how did you pick this path":return .describe
        case "停止伸手","停止伸手练习","停下空间动作","stop reaching","stop reach practice","stop the air path","stop the airpath":return .stop
        case "记住伸手练习","保存伸手练习","remember reach practice","save reach practice":return .save
        case "忘记伸手练习","清空伸手练习","forget reach practice","clear reach practice":return .forget
        default:break
        }
        if SpatialIntent.claims(text){
            switch SpatialIntent.parse(text){
            case .success(let plan):return .route(plan)
            case .failure(let reason):return .invalid(reason)
            }
        }
        // Keep short polite movement requests on the same closed path parser.
        // A valid spatial sentence is required after the polite imperative.
        if text.utf8.count<=560 {
            let raw=text.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
            let zh=["请用","请你用","请你","请"]
            let en=["please move your ","please use your ","please move ","please "]
            if let intro=(zh+en).first(where:{raw.hasPrefix($0)}){
                let rest=raw.dropFirst(intro.count).trimmingCharacters(in:.whitespaces)
                let english=intro.first=="p"
                let begins=english ? ["right hand ","left hand "]:["右手","左手"]
                if begins.contains(where:rest.hasPrefix) {
                    let body=(english ? "Air path ":"空间动作 ")+rest
                    if case .success(let plan)=SpatialIntent.parse(body){return .route(plan)}
                }
            }
        }
        // Plain-language multi-leg paths are accepted without a prefix only
        // if the entire utterance parses as one hand with at least two moves.
        guard text.utf8.count<560,
              ["右手","左手","用右手","用左手","right hand ","left hand "].contains(where:{key.words.hasPrefix($0)}),
              !text.contains("?"),!text.contains("？") else{return nil}
        let raw=(key.english ? "Air path ":"空间动作 ")+text
        if case .success(let plan)=SpatialIntent.parse(raw),plan.points.count>=3 {return .route(plan)}
        return nil
    }
    func agrees(with candidate:ArmRequest?)->Bool {
        switch (self,candidate) {
        case (.show,.show?),(.describe,.describe?),(.stop,.stop?):return true
        case (.invent(let a),.invent(let b)?):return a==b
        case (.route(let a),.route(let b)?):
            return a.hand==b.hand && a.view==b.view && a.path==b.path && a.duration==b.duration
        default:return false
        }
    }
}

extension Companion {
    @objc func showArmLearning(){
        rewards.interrupt();pairs.interrupt();choices.cancel();mind?.dismissInvitation()
        armLesson.show()
    }

    func considerArmLesson(_ text:String,key:DialogueKey,spoken:Bool,fast:String,nativeFinal:Bool,veto:Bool)->Bool {
        let requested=ArmRequest.recognize(text)
        let other=spoken ? ArmRequest.recognize(fast):nil
        let review:ReachSpeech.Review=spoken ? ReachSpeech.review(text,fast,requested,other,nativeFinal:nativeFinal,veto:veto,direct:armLesson.directSpeech):.regular
        let manual:Bool
        switch review {case .regular:manual=false;case .draft,.blocked:manual=true}
        guard requested != nil || other != nil || manual else{
            if armLesson.learning {armLesson.stopTraining()}
            return false
        }
        let en=key.english
        func answer(_ line:String) {
            write("星芽",line);status.stringValue=armLesson.learning ? "正在试动肩肘":"伸手练习 · 本机"
            if !pet.busy && !pet.testing {say(line,monitorTurn:spoken)}
        }
        stopSpeaking();write(spoken ? "语音":"你",text)
        if case .stop?=requested {
            armLesson.stop()
            answer(en ? "I've stopped the reach.":"伸手练习已停止。");return true
        }
        switch review {
        case .draft(let path):
            if armLesson.view().offerVoiceDraft(path) {
                answer(en ? "Check my draft in reach practice. Click Confirm to move.":"请到「学会伸手」核对手和方向，点「确认路线」。")
            }else{
                answer(en ? "Please enter the path in reach practice. I left your text alone.":"请在「学会伸手」里核对路线。我保留了你原来的输入。")
            }
            return true
        case .blocked:
            answer(en ? "Please check the route in reach practice.":"请在「学会伸手」里核对路线。");return true
        case .regular:break
        }
        guard let request=requested,!spoken || (nativeFinal && !veto && request.agrees(with:other)) else{
            answer(en ? "Please check the hand and direction in reach practice. Training and saving use the buttons or typed commands.":"请在「学会伸手」里核对手和方向。训练与保存请点按钮或打字。")
            return true
        }
        if case .describe=request {answer(armLesson.explain(en));return true}
        if case .invalid(let problem)=request {answer(en ? problem.messageEN:problem.messageZH);return true}
        guard !pet.busy else{answer(en ? "Let me finish my current task.":"等我做完当前任务。");return true}
        let question=text.contains("？") || text.contains("?")
        let hint=en ? "Try reach practice after I stand up in full-body view and put away my sword.":"请先让我起身、收剑、切回全身显示，再试短一些的路线。"
        let perform:(Companion,ArmRequest)->Bool={app,command in
            switch command {
            case .route(let plan):
                return app.armLesson.execute(plan)
            case .invent(let explicit):
                let left=explicit ?? (app.pet.cortex.drive.gaze>0.0)
                return app.armLesson.invent(left:left)
            default:return false
            }
        }
        func performNow(_ r:ArmRequest) {
            guard perform(self,r) else{answer(hint);return}
            let left=armLesson.active?.hand == .left
            if case .route(let plan)=r {
                if en {answer("I'll trace that with my "+(left ? "left":"right")+" hand, using "+(plan.view == .actor ? "my own left and right.":"your view from the front."))}
                else {answer("我用"+(left ? "左手":"右手")+"来试，左右按"+(plan.view == .actor ? "我自己的方向。":"你正对我时的视角。"))}
            }else {
                answer(en ? "I picked one of eight paths. I'll try it with my "+(left ? "left":"right")+" hand.":"我从八条路线中选了一条，用"+(left ? "左手":"右手")+"试试。")
            }
        }
        if question {answer(en ? "Open reach practice or give me a direction.":"可以打开「学会伸手」，也可以给我一个明确的方向。");return true}
        switch request {
        case .show:
            showArmLearning()
            answer(en ? "Reach practice is open.":"已打开「学会伸手」。")
        case .save:
            let stored=armLesson.save()
            answer(stored ? (en ? "I saved just my trained motor model locally.":"我把当前手臂模型记在本机了。"):(en ? "I couldn't save a completed model yet.":"还没能保存。请等练习完成后再试。"))
        case .forget:
            let cleared=armLesson.forget()
            answer(cleared ? (en ? "I've cleared this arm model and its adjustments.":"伸手练习和本机保存的这份模型都已清空。"):(en ? "I cleared the practice in memory, but couldn't remove the local file.":"已清除内存里的练习，本机文件未能删除。"))
        case .learn:
            armLesson.show()
            let started=armLesson.startTraining()
            answer(started ? (en ? "I'll move one arm in a simulation and test what I've learned on both hands.":"我先试动一只手，再看看另一只手能不能用上这些经验。"):(en ? "Finish the current exercise first.":"请先结束当前练习。"))
        case .route,.invent:
            guard armLesson.readyToPerform else{answer(hint);return true}
            if armLesson.active != nil {armLesson.stop()}
            if armLesson.hasWeights {performNow(request)}
            else if spoken {answer(en ? "Please train once in reach practice first.":"请先在「学会伸手」中点一次「从头试练」。")}
            else {
                let started=armLesson.startTraining{[weak self] ok in
                    guard let self else{return}
                    if ok && perform(self,request) {
                        self.write("星芽",en ? "Both hands passed. I'm trying the new path.":"双手自检通过，我来试这条新路线。")
                        self.status.stringValue="伸手练习 · 本机"
                    }else{
                        self.write("星芽",en ? "I couldn't finish preparing that path.":"没能完成这条路线的准备。")
                    }
                }
                answer(started ? (en ? "I'll measure my reach first.":"我先测一下手能伸到哪里。"):(en ? "Give me a moment.":"请稍等一下。"))
            }
        default:break
        }
        return true
    }
}
