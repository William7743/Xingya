import AppKit
import simd

/// One explicit, short-lived movement. The dedicated model session has no
/// conversation, file access or tools. The local compiler checks every path.
final class PathStudio {
    private unowned let app:Companion
    private var panel:PathRoom?
    private let author=Astra()
    private(set) var state=PathRoomState()
    private(set) weak var motion:FingerMotion?
    private(set) var authoring=false,preparing=false,lastSuccess=false
    private(set) var lastSamples=0,lastCount=0
    private(set) var lastPeak:Float=0
    private var lastSource="",technique=""
    private var requestID:UInt64=0
    private var revision=0
    private var english=false,chatReply=false,returnInProgress=false
    private(set) var draft:String?
    private var draftedAt:G = -1000
    private var draftRevision=0
    private var twoReadings=false
    var visible:Bool {panel?.visible==true}
    var engaged:Bool {authoring || preparing || motion != nil || app.duetMind.generating}
    init(_ owner:Companion){app=owner}
    func view()->PathRoom {
        if let panel {return panel}
        let p=PathRoom(state:state){ [weak self] action in
            guard let self else{return}
            switch action {
            case .invent:self.app.duetMind.invent()
            case .rate(let positive):self.app.duetMind.handleRating(positive)
            case .memory(let save):self.app.duetMind.handleMemory(save)
            case .stop:self.stop(gently:true)
            case .send(let text):
                let words=text.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !words.isEmpty else{return}
                let action=PathInstruction.read(words) ?? .compose(words,model:false)
                self.accept(action,english:DialogueKey(words).english,report:false)
            }
        }
        p.onClose={ [weak self] in self?.stop(gently:true) }
        panel=p;return p
    }
    func show(){
        app.duetMind.annotate(&state);let room=view();room.update(state)
        if app.pet.testing {return}
        if !app.pet.panel.isVisible {app.pet.home()}
        room.show(near:app.pet.panel.frame)
    }
    func hide(){stop();panel?.hide()}
    private func publish(){
        app.duetMind.annotate(&state)
        if visible || app.pet.testing {panel?.update(state)}
    }
    func refreshRating(){publish()}
    func note(_ text:String){update(text)}
    func acceptIdea(_ idea:DuetIdea,en:Bool,report:Bool)->Bool{
        compile(idea.source,origin:"自主编舞",en:en,report:report)
    }
    private func update(_ line:String){state.notice=line;state.busy=engaged;publish()}
    private func reply(_ line:String,chat:Bool,read:Bool=true,spoken:Bool=false){
        if !engaged {update(line)}
        guard chat else{return}
        app.write("星芽",line)
        if !app.pet.busy {app.status.stringValue="现场编舞 · 双手轨迹"}
        if read && !app.pet.testing && !app.pet.busy {app.say(line,monitorTurn:spoken)}
    }
    func explain(_ en:Bool)->String {
        if app.duetMind.generating || app.duetMind.active != nil {return app.duetMind.why(en)}
        if authoring {return en ? "I'm writing a new path for my fingertips.":"我正在按你的描述编写指尖轨迹。"}
        if preparing {return en ? "I'm measuring how my shoulders and elbows affect my fingertips.":"我先试动肩和肘，量一下指尖会到哪里。"}
        if returnInProgress {return en ? "I stopped drawing. I'm lowering my hands.":"已经停笔了。我在把手放下来。"}
        if let run=motion {
            if run.involvesBothHands {return en ? "Each hand has its own formula. I'm comparing both fingertip positions in my skeleton with their targets.":"两只手各有一条公式。我正在把骨架里两根食指的实际位置和各自的目标作比较。"}
            return en ? "I'm following your curve, checking my fingertip as I move.":"我按新曲线移动，每一帧都测量食指的位置。"
        }
        if lastSuccess,let mm=state.errorMM {
            return en ? String(format:"I measured %d fingertip positions. The root mean square error was %.2f mm in my virtual body.",lastCount,mm) :
                String(format:"我测了 %d 个指尖位置，虚拟骨架上的均方根偏差为 %.2f 毫米。",lastCount,mm)
        }
        return en ? "I can make individual paths for each hand. Start with “Live path” or open Path Studio.":"我可以给两只手各编一条轨迹。试试「现场编舞 左手画圆，右手画横八字」。"
    }
    private func releaseAuthor(){
        guard authoring else{return}
        authoring=false;author.cancel()
        app.planning=false;app.busy(false)
    }
    func stop(gently:Bool=false){
        requestID &+= 1;draft=nil
        let working=engaged
        app.duetMind.stopPlanning();releaseAuthor()
        if preparing {preparing=false;app.armLesson.stopTraining()}
        if let running=motion {
            if gently,let dual=running as? TwinFlight,app.pet.reach.learned === running {
                returnInProgress=true;dual.requestStop()
                update("已停止描线，正在平稳收手。");return
            }
            if app.pet.reach.learned === running {app.pet.halt()}
            else {running.cancel()}
        }
        if working {state.progress=nil;update("编舞已停止。没有记录未完成的动作。")}
    }
    func trainingCancelled(){
        app.duetMind.cancelCalibration()
        guard preparing else{return}
        preparing=false;state.progress=nil;update("伸手试练已停止。")
    }
    func reset(){
        stop();lastSource="";lastSuccess=false;lastSamples=0;lastCount=0;lastPeak=0
        app.foresight.clear()
        state=PathRoomState();publish()
    }
    func consider(_ text:String,key:DialogueKey,spoken:Bool,other:String,nativeFinal:Bool,veto:Bool)->Bool{
        var instruction=PathInstruction.read(text)
        if instruction==nil && engaged && ["你在想什么","你在做什么","你在干什么","what are you thinking","what are you doing"].contains(key.words) {instruction = .explain}
        if (engaged || draft != nil) && (PathInstruction.isStop(text) || (spoken && PathInstruction.isStop(other))) {instruction = .stop}
        let fast=spoken ? PathInstruction.read(other):nil
        guard instruction != nil || fast != nil else{
            if draft != nil && !["你在想什么","what are you thinking"].contains(key.words) {draft=nil}
            return false
        }
        app.stopSpeaking()
        let en=key.english
        app.write(spoken ? "语音":"你",String(text.prefix(1800)))
        func tell(_ line:String){reply(line,chat:true,spoken:spoken)}
        guard let action=instruction else{
            draft=nil
            tell(en ? "I heard two different instructions. Please type your path.":"两次听到的编舞要求不一样。请打字确认。");return true
        }
        if !spoken {accept(action,english:en,report:true);return true}
        // A raw formula, an online prompt or an unverified transcript is
        // never a spoken command. Compare both candidate programs.
        switch action {
        case .stop:stop(gently:true);tell(en ? "I stopped.":"停下了。")
        case .decline:draft=nil;tell(en ? "I discarded the draft.":"草稿取消了。")
        case .explain,.help:tell(explain(en))
        case .show:
            if action==fast && nativeFinal && !veto {show()}
            else {tell(en ? "Type “Open Path Studio” to bring it up.":"可以输入「打开现场编舞」。")}
        case .oralConfirm:
            guard nativeFinal,!veto,app.armLesson.directSpeech,app.armLesson.hasWeights,
                  !app.pet.nap,!engaged,let program=draft,twoReadings,
                  fast == .oralConfirm,DialogueKey(other).words.replacingOccurrences(of:",",with:"")==key.words.replacingOccurrences(of:",",with:""),
                  draftRevision==app.revision,now()-draftedAt<60 else{
                tell(en ? "Please check the draft and confirm it with the keyboard.":"请先核对草稿，用键盘输入「确认编舞」。");return true
            }
            draft=nil
            _=compile(program,origin:"语音二次确认",en:en,report:true)
        case .compose(let words,false):
            guard !engaged,!app.pet.busy,nativeFinal,!veto,PathInstruction.permitsDescription(words),
                  let code=PathWords.encode(words),case .success(let plan)=HandFormula.parse(code) else {
                draft=nil;tell(en ? "Please type that gesture. I couldn't verify it by voice.":"这次语音没有核对好，请把动作输入编舞面板。");return true
            }
            var agreed=false
            if case .compose(let preliminary,false)?=fast,
               PathInstruction.permitsDescription(preliminary),let a=PathWords.encode(preliminary) {
                if a != code {
                    draft=nil;tell(en ? "The two routes differ. Please repeat the hand and direction.":"两次听到的动作不一样。请再说一遍左右手、形状和方向。")
                    return true
                }
                agreed=true
            }
            // A question and an imperative can yield identical transcripts.
            // A separate, grounded act of confirmation is required even when
            // the user has opted into direct spoken routes.
            draft=code;draftedAt=now();draftRevision=app.revision;twoReadings=agreed
            preview(plan,code);show()
            if agreed && app.armLesson.hasWeights && app.armLesson.directSpeech && !app.pet.nap {
                let prompt=en ? "Check the draft. You have a minute to confirm.":"草稿准备好了。请核对，一分钟内可以确认。"
                let key=en ? "Say “Yes, play this draft now” or type “confirm choreography”.":"另说「执行这段编舞」，或打字「确认编舞」。"
                reply(prompt+key,chat:true,read:false)
                // Never play the activation phrase through the speakers.
                if !app.pet.testing {app.say(prompt,monitorTurn:true)}
            }else{
                tell(en ? "Check the path in Path Studio and type “confirm choreography” within a minute.":"已生成草稿。请核对轨迹，一分钟内打字输入「确认编舞」才会动。")
            }
        default:tell(en ? "Use the keyboard for this request.":"这一步需要用键盘确认。")
        }
        return true
    }
    private func accept(_ action:PathInstruction,english en:Bool,report:Bool){
        func tell(_ line:String){reply(line,chat:report)}
        switch action {
        case .show:app.showPathStudio();return
        case .stop:stop(gently:true);tell(en ? "I've stopped.":"停下了。");return
        case .help:
            tell(en ? "Try “Live path left hand draw a circle while right hand draws a figure eight”. Use !compose for a model-written path.":"试试「现场编舞 左手画圆，右手画横八字」。想让模型现场写新公式，可以输入「!生成轨迹」再描述动作。");return
        case .explain:tell(explain(en));return
        case .decline:draft=nil;tell(en ? "Draft discarded.":"草稿已取消。");return
        default:break
        }
        guard !engaged,!app.pet.busy else{tell(en ? "Please stop the current action first.":"请先停下正在进行的动作。");return}
        if action == .confirm || action == .oralConfirm {
            let valid=now()-draftedAt<60 && draftRevision==app.revision
            let code=draft;draft=nil
            if valid,let code {_=compile(code,origin:"已核对的语音草稿",en:en,report:report)}
            else {tell(en ? "That draft expired.":"草稿已失效，请重新描述。")}
            return
        }
        draft=nil
        switch action {
        case .code(let code):_=compile(code,origin:"手写",en:en,report:report)
        case .replay:
            if lastSource.isEmpty {tell(en ? "Finish a path first.":"先完整跳一段编舞。")}
            else {_=compile(lastSource,origin:"重播",en:en,report:report)}
        case .compose(let words,let force):
            guard PathInstruction.permitsDescription(words) else{
                tell(en ? "Use a short affirmative hand movement only.":"请只描述一个简短、明确的手部动作。");return
            }
            let decision=PathWords.resolve(words)
            if decision.declined {
                tell(en ? "I couldn't verify that path. Try fewer loops or give each hand one clear direction.":"这组幅度、圈数或方向没能通过检查。请减少圈数，或分别说明两手的方向。")
            }else if !force,let source=decision.source {
                _=compile(source,origin:"本机",en:en,report:report)
            }else{askModel(words,en:en,report:report)}
        default:break
        }
    }
    @discardableResult func relay(_ text:String)->Bool {
        guard text.hasPrefix("@path "),!engaged,!app.pet.busy else{return false}
        return compile(text,origin:"本机指令",en:false,report:false)
    }
    private func askModel(_ words:String,en:Bool,report:Bool){
        guard !app.offline,!app.isStartup,!app.pet.testing,app.brain.process==nil else{
            reply(en ? "This request needs the online composer. You can still enter a local formula.":"这句需要在线编舞。当前可以在「公式」里输入本机轨迹。",chat:report);return
        }
        guard available else{reply(hint(en),chat:report);return}
        let sol=app.useSol
        let origin=sol ? "GPT-6.2 Sol":"GPT-6.3 Astra"
        requestID &+= 1
        let id=requestID
        authoring=true;english=en;revision=app.revision
        app.stopSpeaking();app.planning=true;app.voiceRequest=false;app.busy(true)
        app.began=now();app.lastUpdate=app.began
        update(origin+" 正在编写指尖轨迹…")
        author.finish={ [weak self] raw,ok in
            guard let self,self.requestID==id,self.authoring else{return}
            self.releaseAuthor()
            guard self.app.revision==self.revision else{
                self.update("你已经换了动作。已跳过刚才的轨迹。");return
            }
            guard ok,raw.hasPrefix("@path "),!raw.contains("\n"),!raw.contains("\r") else{
                self.reply(en ? "I couldn't get a usable path. Try a simpler movement.":"未生成可用的手部轨迹。请试试更简单的描述，或检查模型连接。",chat:report);return
            }
            _=self.compile(raw,origin:origin,en:en,report:report)
        }
        author.send(PathPrompt.make(words),false,sol:sol,formula:true)
    }
    var available:Bool {
        let pet=app.pet!
        return !engaged && app.armLesson.readyToPerform && !app.armLesson.learning &&
            app.armLesson.active==nil && !app.starCoach.engaged && !pet.reach.engaged &&
            !app.objectStudy.visible && !app.strokes.visible && !app.rewards.active && !app.pairs.active
    }
    private func hint(_ en:Bool)->String {
        en ? "I need to stand up in full-body view, sheathe my sword and finish the current activity first.":"先让我起身、收剑，切到全身模式并结束其他练习。"
    }
    private func compile(_ code:String,origin:String,en:Bool,report:Bool)->Bool{
        switch HandFormula.parse(code){
        case .failure(let error):reply(en ? error.messageEN:error.messageZH,chat:report);return false
        case .success(let plan):return enqueue(plan,source:code,origin:origin,en:en,report:report)
        }
    }
    private func preview(_ plan:HandFormula,_ source:String){
        var left=[V](),right=[V]()
        for i in 0...200 {
            let p=plan.sample(plan.duration*Double(i)/200)
            if plan.side != .right {left.append(p.left)}
            if plan.side != .left {right.append(p.right)}
        }
        state.source=source;state.plannedLeft=left;state.plannedRight=right
        state.measuredLeft=[];state.measuredRight=[];state.progress=nil
        state.errorMM=nil;state.duration=plan.duration
    }
    private func enqueue(_ plan:HandFormula,source:String,origin:String,en:Bool,report:Bool)->Bool {
        guard available else{reply(hint(en),chat:report);return false}
        draft=nil;requestID &+= 1
        let id=requestID
        app.stopSpeaking();app.mind?.dismissInvitation();app.mind?.stopPresentation()
        app.mind?.motionPrediction.interrupt();app.choices.cancel()
        app.context.reset();app.signals.reset();app.taste.reset();app.lastDemonstration=nil
        app.lastCommandAt=now();app.revision+=1;revision=app.revision
        app.pet.nap=false
        english=en;chatReply=report;technique=origin;lastSuccess=false;lastSamples=0
        preview(plan,source)
        if !app.armLesson.hasWeights {
            preparing=true;update("先用独立骨架试动，检查两只手能够到的位置。")
            let ok=app.armLesson.startTraining{ [weak self] passed in
                guard let self,self.preparing,id==self.requestID else{return}
                self.preparing=false
                if passed && self.app.revision==self.revision && self.available {_=self.launch(plan)}
                else {self.reply(en ? "I couldn't finish the arm check.":"这次双手自检未完成。",chat:report)}
            }
            if !ok {trainingCancelled()}
            return ok
        }
        return launch(plan)
    }
    @discardableResult private func launch(_ plan:HandFormula)->Bool {
        guard available,let model=app.armLesson.calibration?.model else{update(hint(english));return false}
        let pet=app.pet!,reflex=app.armLesson.reflex
        let run:FingerMotion
        if plan.side == .both {
            guard let dual=TwinFlight(avatar:pet.body,ink:pet.reach.ink,map:model,reflex:reflex,duration:plan.duration,sample:plan.sample) else{return failedStart()}
            dual.title="现场编舞"
            dual.onMeasure={ [weak self] f in self?.sync(f) }
            dual.onObservedTips={ [weak self] f,seconds,left,right in
                self?.app.foresight.observe(f,seconds:seconds,l:left,r:right)
            }
            dual.onFinish={ [weak self] f in self?.settle(f) }
            run=dual
        }else {
            let left=plan.side == .left
            let route=ArmRoute(left:left,duration:plan.duration,sample:{t in
                let sample=plan.sample(t);return left ? sample.left:sample.right
            },source:"现场编舞",attempted:1,usedCortex:false,usedFly:false,sector:nil)
            guard let single=ArmPerformance(route,avatar:pet.body,ink:pet.reach.ink,map:model,reflex:reflex) else{return failedStart()}
            single.title="现场编舞"
            single.onMeasure={ [weak self] f in self?.sync(f) }
            single.onMeasuredFrame={ [weak self] f,_,_,seconds in
                guard let p=f.records.last?.point else{return}
                self?.app.foresight.observe(f,seconds:seconds,l:left ? p:nil,r:left ? nil:p)
            }
            single.onFinish={ [weak self] f in self?.settle(f) }
            run=single
        }
        pet.halt();pet.nap=false;pet.cortex.engage();app.lastCommandAt=now()
        if !pet.testing && !pet.panel.isVisible {pet.home()}
        if let dual=run as? TwinFlight,app.duetMind.active != nil {
            let coordinator=DuetBodyCoordinator()
            dual.coordination=coordinator;pet.duetBodyExit=coordinator
        }
        motion=run;returnInProgress=false
        app.foresight.begin(run)
        pet.reach.followLearned(run);state.progress=0
        let title=plan.side == .both ? "双手":(plan.side == .left ? "左手":"右手")
        let slowed=plan.duration>plan.requested+0.001
        let line=String(format:"%@ · %@描线 %.2f 秒。",technique,title,plan.duration)+(slowed ? "已按运动限速放慢。":"")
        update(line)
        if chatReply {
            let action=plan.side == .both ? "both hands":(plan.side == .left ? "my left hand":"my right hand")
            let say=english ? String(format:"Using %@ for a %.2f second path.",action,plan.duration)+(slowed ? " I've slowed it for smoother motion.":""):line
            app.write("星芽",say);app.status.stringValue="现场编舞 · "+title
            if !pet.testing && app.ear.continuous {app.say(say,monitorTurn:true)}
        }
        return true
    }
    private func failedStart()->Bool{
        reply(english ? "I can't reach the start. Try a smaller path.":"这条路线没有通过双手预检。请把幅度或速度调小一些。",chat:chatReply);return false
    }
    private func sync(_ run:FingerMotion){
        guard motion === run else{return}
        if let dual=run as? TwinFlight {
            state.measuredRight=dual.normalized[0];state.measuredLeft=dual.normalized[1]
            state.progress=dual.progress;state.errorMM=dual.errorMM
        }else if let single=run as? ArmPerformance {
            if single.route.left {state.measuredLeft=single.normalized}
            else {state.measuredRight=single.normalized}
            state.progress=single.progress;state.errorMM=single.errorMM
        }
        publish()
    }
    private func settle(_ run:FingerMotion) {
        guard motion === run else{return}
        sync(run);motion=nil;returnInProgress=false
        let events:[[ArmReflex.Observation]],success:Bool,reason:String,aborted:Bool
        if let f=run as? TwinFlight {
            events=f.records;success=f.successful && !f.aborted;reason=f.reason;lastPeak=f.maxMM;aborted=f.aborted
        }else if let f=run as? ArmPerformance {
            events=[f.records];success=f.successful && !f.aborted;reason=f.reason;lastPeak=f.maxMM;aborted=f.aborted
        }else{return}
        lastCount=events.reduce(0){$0+$1.count}
        let original=app.duetMind.active != nil
        let passed=success && (state.errorMM ?? 999)<3 && lastPeak<=8
        app.foresight.finish(run,success:passed)
        if !aborted,let mm=state.errorMM {
            var details:MeasuredDuet?
            if original,passed,events.count==2 {
                details=MeasuredDuet(right:events[0].map{$0.point},left:events[1].map{$0.point})
            }
            app.experience.record(original ? .duet:.path,independent:app.duetMind.independent,success:passed,
                count:lastCount,error:Double(mm),key:state.source.hashValue,duet:details)
        }
        if original {app.duetMind.finished(state.source,success:passed)}
        if passed,let mm=state.errorMM {
            lastSamples=app.armLesson.rememberLive(events,rms:mm,peak:lastPeak)
            lastSuccess=true;lastSource=state.source;state.progress=1
            if original {
                update(String(format:"自主编舞完成。指尖偏差 %.3f 毫米。可以评价这段舞了。",mm))
                if chatReply {
                    app.write("星芽",english ? "You can rate this dance with “I liked that dance” or “I didn't like that dance”." :
                        "跳完了。可以打字「喜欢这段舞」或「不喜欢这段舞」，也可以问我为什么这么跳。")
                }
            }else{
                update(String(format:"完成了。指尖均方根偏差 %.2f 毫米，用 %d 个位置修正了伸手估计。",mm,lastSamples))
            }
        }else {
            lastSuccess=false;state.progress=nil
            let why=reason.isEmpty ? "手部偏差较大":reason
            update(why+"。这次未加入练习。")
            if chatReply && !aborted {app.write("星芽",english ? "The path did not finish. I left my reach model unchanged.":why)}
        }
    }
}

extension Companion {
    @objc func showPathStudio(){
        mind?.dismissInvitation();choices.cancel()
        if !armLesson.learning && armLesson.active==nil && armLesson.visible {armLesson.close()}
        if !starCoach.engaged && starCoach.visible {starCoach.hide()}
        pathStudio.show()
    }
}
