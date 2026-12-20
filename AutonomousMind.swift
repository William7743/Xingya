import Cocoa

/// A goal is a bounded, observable task. It can move the character, ask one
/// question, or rehearse on another skeleton. It cannot operate the computer.
final class AutonomousMind {
    private unowned let app:Companion
    let learner:MotorLearning
    let motionPrediction=MovementPrediction()
    private var choice=Motivation(),decision=Motivation.Decision()
    private(set) var enabled:Bool
    private var view=InitiativeViewState()
    private var lastCycle:G = -1,lastPaint:G = -10,lastSeen:G = -100,arrival:G = -100
    private var nextFree:G = 0,lastManual:G = -100,lastArticulation:G = -100
    private var messageAt:G = -100,invitations=0,silentUntil:G=0
    private var gestureAt:G = -100,previousGesture="",observedGesture=""
    private var invitation:VerifiedSkill?,toOffer:VerifiedSkill?
    private var activeAction:Motivation.Goal?,waitingForResult:G = -100
    private var activeExplanation="",lastResult=""
    private var textInvitations=false,invitationPending=false,unansweredAt:G = -100
    private var lastInputAt:G = -100,lastOffered=""
    private var recentlyPlayed:VerifiedSkill?,demonstrated:G = -100
    private var lastAction:Motivation.Goal?,lastActionAt:G = -100
    private(set) var lastInitiative="",initiativeCount=0
    var chosen:Motivation.Goal {decision.goal}
    var observing:InitiativeViewState {view}
    var hasInvitation:Bool {invitation != nil && now()-messageAt<45}
    private var interruptedGoal:Motivation.Goal?
    private var trialWasManual=false
    private let date=DateFormatter()
    private let panel:InitiativePanel
    private let prefs:UserDefaults
    private weak var idleArt:StarMotion?
    private var lastSketch:G = -1000
    private var wantsSketch=false
    private var wantsDuet=false,lastDuet:G = -2000
    private func practiceDuet(_ t:G)->Bool {
        guard wantsDuet,t-lastDuet>620,app.duetMind.canExplore(at:t),
              app.pet.testing || app.pet.panel.isVisible,app.duetMind.invent(idle:true) else{return false}
        wantsDuet=false;lastDuet=t;lastArmPractice=t
        lastInitiative="practiceDuet";lastResult="我想挑一组还不熟悉的双手路线，试试能不能同时跟准。"
        record("自主编舞",lastResult);nextFree=t+22
        present();return true
    }
    private var wantsStarCourse=false
    private var lastCourse:G = -2000
    private func practiceStar(_ t:G)->Bool{
        let guide=app.starCoach
        guard wantsStarCourse,guide.eligible(t),t-lastCourse>670,
              app.pet.testing || app.pet.panel.isVisible,guide.begin(independent:true) else{return false}
        wantsStarCourse=false;lastCourse=t;lastArmPractice=t
        lastInitiative="practiceStar"
        lastResult="我给星星选了一个新目的地，再试试之前学到的方向。"
        record("自主送星",lastResult);nextFree=t+22
        present();return true
    }
    private var wantsArmPractice=false
    private var lastArmPractice:G = -1000
    private func armPractice(_ t:G)->Bool {
        let lesson=app.armLesson,pet=app.pet!
        guard wantsArmPractice,lesson.canPractice(at:t),!pet.busy,!pet.arms.active,pet.live==nil,
              !app.talkingNow,!app.voice.hasPendingSpeech,!app.ear.active,!app.sight.enabled,
              !app.rewards.active,!app.pairs.active,app.sequence.queue.isEmpty,!pet.examining,
              pet.cortex.available,!pet.reach.engaged,!pet.nap,!pet.drag,pet.goal==nil,
              !app.signals.teaching,!app.lesson.enabled,
              pet.testing || pet.panel.isVisible else{return false}
        let side=pet.cortex.drive.gaze+0.25*(pet.fly.available ? pet.fly.gaze:0)
        let left=abs(side)>0.08 ? side>0:(lesson.completed%2==0)
        guard lesson.invent(left:left,independent:true),let work=lesson.active else{return false}
        wantsArmPractice=false;lastArmPractice=t;lastInitiative="practiceReach"
        lastResult="从八条候选中挑了"+(left ? "左手":"右手")+"值得再练的路线"
        record("自主伸手",lastResult);nextFree=t+G(work.duration)+9
        present();return true
    }

    var canSketch:Bool {!prefs.bool(forKey:"disableIdleStarSketch")}
    var drawingIndependently:Bool {
        if let active=idleArt,app.pet.reach.art === active {return !active.finished}
        return false
    }
    func setSketch(_ allow:Bool) {
        prefs.set(!allow,forKey:"disableIdleStarSketch")
        if !allow && drawingIndependently {app.pet.reach.stop()}
        app.rebuild()
    }
    private func readyToDraw(at t:G,engaged:Bool,idle:Float)->Bool {
        guard enabled,canSketch,!engaged,idle>78,t>silentUntil,t-instanceSince>110,
              t-lastSketch>360,!learner.pending,!learner.busy,!learner.awaitingChoice,!studio.busy,
              !wantsNewGreeting,!portraitMode,!app.sight.enabled,
              !app.strokes.visible,!app.objectStudy.visible,!app.signals.teaching,!app.lesson.enabled,
              !app.pet.nap,!app.pet.drag,!app.pet.reach.engaged,!app.pet.sword.engaged,!app.pet.rest.engaged,
              app.pet.testing || app.pet.panel.isVisible else{return false}
        let net=app.pet.cortex
        return net.available && net.last.rates.count==95 && (net.last.rates.max() ?? 0)>0.001 && net.drive.retreat<0.15
    }
    private func drawFromActivity(_ t:G)->Bool {
        guard wantsSketch,!app.pet.busy,!app.pet.arms.active,app.pet.live==nil,app.pet.goal==nil,
              !app.pet.examining,!app.talkingNow,!app.voice.hasPendingSpeech,
              !app.ear.active,!app.sight.enabled,app.sequence.queue.isEmpty else{return false}
        let before=app.revision
        _=app.starDrawing(.neural,side:nil,english:app.lastLocaleEnglish)
        guard before != app.revision,let work=app.pet.reach.art else{return false}
        idleArt=work;lastSketch=t;wantsSketch=false;lastInitiative="sketch"
        lastResult="按此刻 95 个模拟脑区的活动构成星纹"
        record("随手画星纹",lastResult)
        nextFree=t+G(work.duration)+8
        present();return true
    }
    private var instanceSince=now()

    /// Local motor imagination has no tools or network. The same neural
    /// readouts used to choose a social goal continuously shape its gesture.
    let studio=GreetingStudio()
    private var lastCreative:G = -100,composedAt:G = -1000
    private var lastComposition: GreetingStudio.Take?
    private var creativePlaying=false,scheduledGreeting=false
    private var demonstrationID:UInt64=0
    private var lastMeasuredProgress=0
    private var generationSeed:UInt64 {
        app.pet.testing ? UInt64(13453+studio.history.count):UInt64.random(in:1...UInt64.max)
    }
    private var wantsNewGreeting:Bool{
        enabled && !studio.busy && !scheduledGreeting && !learner.pending &&
        learner.curiosity.totalCompleted>lastMeasuredProgress && now()-composedAt>240
    }
    private func clearGreeting(){
        studio.forget();scheduledGreeting=false;lastComposition=nil;creativePlaying=false
        lastMeasuredProgress=0;composedAt = -1000
    }
    private func greetingContext()->GreetingImagination.Context {
        let d=app.pet.cortex.drive,sense=app.pet.cortex.sense
        let arousal=app.pet.motor.cord.arousal
        let energy=limit(0.24+d.movement*0.46+arousal*0.23-d.brake*0.21,0,1)
        let affinity=limit(0.30+d.affinity*0.53+sense.smile*0.14,0,1)
        let focus=limit(0.22+d.hold*0.61+sense.face*0.16,0,1)
        let gaze=limit(d.gaze+app.pet.fly.gaze*0.32,-1,1)
        let preference=Score(PracticeProblem.exercise("greet").script).flatMap{app.taste.predict($0)}
        let pace=preference?.pace ?? 1
        let tempo=limit(0.5+0.23*(energy-0.5)+0.73*(1-pace),0.03,0.97)
        let soft=learner.score("greetSoft"),brisk=learner.score("greetBrisk")
        let rhythm=limit(0.50+0.28*(brisk-soft)+0.58*(1-pace),0.02,0.98)
        return GreetingImagination.Context(energy:energy,focus:focus,affinity:affinity,gaze:gaze,tempo:tempo,rhythmPreference:rhythm)
    }
    private func playComposition(_ work:GreetingStudio.Take,manual:Bool){
        guard work.score.valid,work.score.score>=0.74,Score(work.script) != nil else{return}
        if manual {
            guard app.acceptMotion(work.script,exact:true) else{return}
        }else{
            app.pet.play(work.script)
        }
        scheduledGreeting=false;lastComposition=work;creativePlaying=true;lastCreative=now()
        demonstrationID=UInt64.random(in:1...UInt64.max)
        recentlyPlayed=nil
        record("演示新编问候",work.label(english:false))
    }
    private func createGreeting(_ manual:Bool,english:Bool=false){
        guard !studio.busy && !learner.busy else{return}
        let revision=app.revision,context=greetingContext()
        if manual {dismissInvitation()}
        else {lastMeasuredProgress=learner.curiosity.totalCompleted}
        record(manual ? "构思问候动作":"自己设计下一次问候","根据视线、动作活跃度及节奏偏好生成候选，再用独立骨架试做")
        composedAt=now()
        studio.compose(context,seed:generationSeed){ [weak self] result in
            guard let self else{return}
            let host=self.app,pet=self.app.pet!
            guard let work=result else{
                self.record("放弃这次问候","没有候选通过动作检查")
                if manual && revision==host.revision && host.chat.isVisible {
                    host.write("星芽",english ? "The new gesture didn't pass rehearsal. I'll keep practicing.":"这次新动作没通过检查，先不演示。")
                }
                self.present();return
            }
            self.record("新编问候通过试做",work.descriptionZH+" · "+MotorLearning.percent(work.score.score))
            if manual {
                let visible=host.chat.isVisible || pet.testing
                guard visible,revision==host.revision,!pet.busy,!pet.drag,!pet.examining,
                      !pet.nap,!host.lesson.enabled,!host.choices.active,!host.talkingNow,
                      host.sequence.queue.isEmpty,!pet.arms.active else{self.present();return}
                self.playComposition(work,manual:true)
                host.write("星芽",work.label(english:english))
                host.status.stringValue="本机编创 · 骨架实测 "+MotorLearning.percent(work.score.score)
            }else{
                // Ready for a later open-palm greeting. Finishing a thought
                // does not itself interrupt the user's desktop or speech.
                self.scheduledGreeting=true
            }
            self.present()
        }
        present()
    }
    func interruptComposition(){
        if studio.busy {studio.cancel()}
    }
    func stopPresentation(){interruptComposition();creativePlaying=false;demonstrationID=0}
    private func creativeReply(_ key:DialogueKey)->String? {
        let en=key.english
        switch key.words {
        case "你自己想个动作","自己想个动作","自己编个动作","编个新动作","自己编个招呼","即兴编个招呼","即兴编一个招呼","自己编一个招呼","打个不一样的招呼","换个方式打招呼","想一个新动作","improvise a greeting","make up a greeting","invent a new move","create a new greeting","make up a new move":
            if learner.busy && !trialWasManual {learner.cancel()}
            if studio.busy || learner.busy {return en ? "I'm still rehearsing.":"我还在试动作。"}
            if app.lesson.enabled || !app.sequence.queue.isEmpty || app.pet.arms.active || app.pet.reach.engaged {
                return en ? "Let me finish this sequence first.":"我先做完这组动作。"
            }
            createGreeting(true,english:en)
            return en ? "Let me try.":"我试试。"
        case "演示新招呼","展示新招呼","再做一次新招呼","show your new greeting","repeat your new greeting":
            guard let item=studio.last else{return en ? "Ask me to improvise a greeting first.":"你可以先说「自己编个招呼」。"}
            playComposition(item,manual:true);return en ? "Let me try.":"我试试。"
        case "你怎么编的","这个动作怎么来的","刚才怎么编的","how did you make that","how did you invent that":
            guard let item=lastComposition,creativePlaying else{return nil}
            let score=MotorLearning.percent(item.score.score)
            return en ? "I chose a rhythm and arm path, then tested the gesture on a separate skeleton. It scored \(score).":"我根据刚才的视线、活跃度和节奏偏好选了手臂路线，再用另一副骨架试做。实测得分 \(score)。"
        default:return nil
        }
    }

    init(_ host:Companion,store:URL?=nil,settings:UserDefaults = .standard){
        app=host;panel=host.goalPanel;prefs=settings
        learner=MotorLearning(at:store)
        motionPrediction.restore(learner.memo.motionPatterns)
        studio.style=GreetingPreference.restore(learner.memo.greetingPreference)
        enabled = !settings.bool(forKey:"pauseInitiative")
        learner.allowModel = !host.offline && !settings.bool(forKey:"noCoach")
        choice.restore(learner.memo.explicitPreferences)
        date.dateFormat="HH:mm"
        if let skill=learner.latest {
            lastResult=skill.problem.title+"已通过试做，可以随时演示"
            toOffer=skill
        }
        view.status="只练习角色动作"
        bind()
        record("动作记忆载入","已验证的技能 "+String(learner.memo.skills.count)+" 个")
        present()
    }
    private func bind(){
        app.pet.canInitiate={ [weak self] in self?.enabled ?? false }
        app.pet.plannedExploration=true
        app.autonomousTick={ [weak self] in self?.step() }
        app.autonomousInterruption={ [weak self] in self?.heardSpeech() }
        app.appLeaving={ [weak self] in self?.studio.cancel();self?.learner.cancel();self?.learner.flush() }
        app.userIntent={ [weak self] text in self?.humanInput(text) }
        app.dialogueTurn={ [weak self] accepted in self?.feedback(accepted) }
        app.observeSkill={ [weak self] code in
            guard let self else{return}
            self.onManual();self.recentlyPlayed=nil;self.creativePlaying=false;self.interruptComposition()
            if self.enabled {self.learner.observe(code)}
        }
        app.skillReplay={ [weak self] code in self?.learner.skill(for:code) }
        app.thoughtSummary={ [weak self] in self?.summary ?? "" }
        app.goalPrompt={ [weak self] in self?.respond($0) }
        panel.toggle={ [weak self] in self?.setEnabled(!(self?.enabled ?? true)) }
        panel.toggleAI={ [weak self] in
            guard let self else{return}
            if self.app.offline {self.lastResult="本机简聊下外部提案已关闭";self.present();return}
            self.learner.allowModel.toggle()
            self.prefs.set(!self.learner.allowModel,forKey:"noCoach")
            if !self.learner.allowModel && self.learner.busy {self.learner.cancel()}
            self.record("AI 提案"+(self.learner.allowModel ? "开启":"关闭"),self.learner.allowModel ? "动作试做不合格时可请求模型建议":"只用本机动作经验和几何搜索")
            self.present()
        }
        panel.propose={ [weak self] in self?.requestProposal() }
        panel.tryProposal={ [weak self] in
            guard let self,let s=self.learner.best ?? self.learner.latest else{return}
            self.demonstrate(s)
        }
        panel.adopt={ [weak self] in
            if let self,let skill=self.learner.best {
                self.learner.adopt(skill);self.lastResult=self.learner.stage;self.toOffer=skill;self.present()
            }
        }
        panel.undo={ [weak self] in
            guard let self else{return}
            self.invitation=nil;self.toOffer=nil;self.learner.undo()
            self.lastResult=self.learner.stage;self.present()
        }
        panel.clear={ [weak self] in
            guard let self else{return}
            self.invitation=nil;self.toOffer=nil
            self.choice.reset();self.app.pet.cortex.forgetPrediction();self.clearConversation();self.app.lastDemonstration=nil;self.app.signals.reset();_=self.app.taste.clear();_=self.app.lesson.memory.forget();_=self.app.repertoire.clear();self.learner.clear();self.app.pathStudio.reset();self.app.duetMind.reset(clearPreferences:true);self.app.experience.clear();self.app.starCoach.clearBoth();let armCleared=self.app.armLesson.forget();self.view.events.removeAll()
            self.motionPrediction.restore(nil)
            self.app.choices.resetTeaching()
            self.app.choices.edit(.clear,consent:"忘记全部说法",revision:self.app.revision){ [weak self] result in
                if result != .forgotten {
                    self?.lastResult="部分说法记忆未清除，请检查本机文件权限"
                    self?.present()
                }
            }
            self.studio.style.reset()
            self.delayPractice(90)
            self.lastResult=armCleared ? "已清除动作和偏好记忆":"部分伸手记忆未能移除";self.record(self.lastResult,"没有保留相机画面或录音");self.present()
        }
        learner.quiet={ [weak self] in
            guard let self else{return false}
            return self.enabled && !self.app.pet.busy && !self.app.ear.active && !self.app.voice.hasPendingSpeech
        }
        learner.event={ [weak self] a,b in self?.record(a,b) }
        learner.update={ [weak self] in self?.present() }
        learner.completed={ [weak self] learned in
            guard let self else{return}
            let who=self.learner.current?.title ?? "动作"
            self.lastResult=learned.map{who+" · "+Self.grade($0)} ?? self.learner.stage
            self.activeExplanation=""
            self.app.pet.cortex.reinforce(learned != nil ? 1:0.15)
            if let learned {self.toOffer=learned}
            if self.trialWasManual && self.app.chat.isVisible {
                let english=self.app.lastLocaleEnglish
                let line=learned.map{IntentLanguage.learned($0,english)} ?? (english ? "I didn't find a better version this time.":"这次还没找到更合适的动作。")
                self.app.write("星芽",line)
                if let learned {self.invitation=learned;self.messageAt=now();self.toOffer=nil}
                if self.app.ear.continuous && !self.app.talkingNow && !self.app.pet.busy {
                    self.app.say(line,monitorTurn:true)
                }
            }
            self.trialWasManual=false;self.present()
        }
    }
    private func delayPractice(_ seconds:G){nextFree=max(nextFree,now()+seconds)}
    func setEnabled(_ yes:Bool){
        enabled=yes;prefs.set(!yes,forKey:"pauseInitiative")
        if !yes {
            app.signals.reset();interruptComposition();app.duetMind.pauseIndependent()
            if activeAction != nil || drawingIndependently || app.armLesson.isIndependent || app.starCoach.autonomous {app.pet.halt()}
            if !trialWasManual {learner.cancel()}
            choice.reset();choice.restore(learner.memo.explicitPreferences);decision=Motivation.Decision()
            activeAction=nil;activeExplanation="";app.pet.fly.cancelPlan()
            invitation=nil;toOffer=nil
        }else{delayPractice(2)}
        record(yes ? "恢复自主活动":"暂停自主活动",yes ? "根据感知和反馈选择任务":"仍可用中英文指令")
        present();app.rebuild()
    }
    func clearConversation(){
        clearGreeting()
        motionPrediction.restore(learner.memo.motionPatterns)
        invitation=nil;invitationPending=false;recentlyPlayed=nil;lastAction=nil;interruptedGoal=nil
        lastInputAt = -100;textInvitations=false
    }
    func externalDialogueChanged(){
        if app.offline && learner.allowModel && learner.busy {learner.cancel()}
        learner.allowModel = !app.offline && !prefs.bool(forKey:"noCoach")
        present()
    }
    func requestProposal(){
        guard !learner.busy else{return}
        interruptComposition();trialWasManual=true;learner.request();present()
    }
    private func heardSpeech(){
        app.duetMind.pauseIndependent()
        if app.starCoach.autonomous {app.starCoach.stop()}
        if app.armLesson.isIndependent {app.armLesson.stop()}
        interruptComposition()
        // Only interrupt movements initiated by the companion. The user's
        // choreography continues unless they explicitly stop or replace it.
        if let task=activeAction,task != .invite {
            app.pet.halt();record("让你先说","已暂停"+task.description)
            interruptedGoal=task;activeAction=nil;activeExplanation=""
        }
        delayPractice(2.5)
    }
    private func onManual(){
        lastManual=now();delayPractice(2.9)
        if let old=activeAction,old != .invite {interruptedGoal=old}
        activeAction=nil;activeExplanation=""
    }
    func dismissInvitation(){
        invitation=nil;invitationPending=false
        if activeAction == .invite {activeAction=nil;activeExplanation=""}
    }
    private func feedback(_ accepted:Bool){
        if invitation != nil,now()-messageAt<45 {
            choice.rate(.invite,accepted ? 0.82:-0.92)
            learner.rate("invite",accepted ? 0.82:-0.92,explicit:choice.learned)
            if !accepted {silentUntil=now()+450}
            invitation=nil;invitationPending=false
        }
    }
    private func humanInput(_ text:String){
        heardSpeech();onManual();lastInputAt=now();app.pet.cortex.engage()
        let key=DialogueKey(text).words
        if IntentLanguage.praise.contains(key) || IntentLanguage.critique.contains(key) {
            let positive=IntentLanguage.praise.contains(key)
            if let gesture=lastComposition,creativePlaying,now()-lastCreative<28 {
                let p=gesture.parameters
                let grade=gesture.score
                if studio.style.record(p,demonstrationID:demonstrationID,liked:positive,
                    physicalValid:grade.valid,physicalScore:grade.score,frames:grade.frames,
                    at:Date().timeIntervalSince1970) {
                    let fast=Float(p.repetitions)/max(0.1,p.waveDuration)>1.15
                    learner.rate(fast ? "greetBrisk":"greetSoft",positive ? 1:-1)
                    learner.storeGreetingPreference(try? JSONEncoder().encode(studio.style))
                    record("学习问候风格",positive ? "多尝试类似的抬手、节奏和表情":"下次尝试不同的抬手、节奏和表情")
                }
            }else if let skill=recentlyPlayed,now()-demonstrated<28 {
                learner.prefer(skill.problem.id,reward:positive ? 1:-1)
            }
            let goal=(now()-demonstrated<28 ? .practice:now()-lastActionAt<45 ? lastAction:nil) ?? interruptedGoal ?? decision.goal
            choice.rate(goal,positive ? 1:-1)
            learner.rate(goal.rawValue,positive ? 1:-1,explicit:choice.learned)
            app.pet.cortex.reinforce(positive ? 1:0)
            record(positive ? "收到肯定":"收到改进意见","已调整「"+goal.description+"」的偏好")
        }
        if IntentLanguage.quiet.contains(key) {
            if drawingIndependently {app.pet.reach.stop()}
            if app.armLesson.isIndependent {app.armLesson.stop()}
            if app.starCoach.autonomous {app.starCoach.stop()}
            silentUntil=now()+1800;textInvitations=false;invitation=nil;invitationPending=false
            choice.reduceInterruptions()
            learner.rate("invite",-1,explicit:choice.learned);learner.rate("returnGreeting",-0.6)
        }
    }
    private func nextToShare()->VerifiedSkill? {
        // Prefer a real improvement that hasn't been shown in this exchange.
        let skills=learner.memo.skills.filter{$0.acceptable && $0.problem.id != lastOffered}
        return skills.max{a,b in
            a.after.score-a.before.score < b.after.score-b.before.score
        } ?? learner.latest
    }
    private func respond(_ raw:String)->String?{
        let key=DialogueKey(raw),t=now()
        if let reply=creativeReply(key){return reply}
        if let item=invitation,t-messageAt<45 {
            if IntentLanguage.yes.contains(key.words){
                feedback(true);demonstrate(item)
                return key.english ? "Let me try.":"我试试。"
            }
            if IntentLanguage.no.contains(key.words){
                feedback(false);return key.english ? "Okay.":"好。"
            }
        }
        if IntentLanguage.praise.contains(key.words) {
            return key.english ? "I'll keep that in mind.":"我记下了。"
        }
        if IntentLanguage.critique.contains(key.words) {
            if recentlyPlayed != nil,t-demonstrated<28 {
                return key.english ? "I'll remember that. You can undo this version in my learning panel.":"我记下了。你可以在「自主目标与成长」里撤销刚学会的动作。"
            }
            return key.english ? "I'll keep that in mind.":"我记下了。"
        }
        if IntentLanguage.quiet.contains(key.words) {
            return key.english ? "I'll give you some space.":"好，半小时内我不主动开口。"
        }
        if IntentLanguage.more.contains(key.words) {
            silentUntil=0;choice.rate(.invite,1);learner.rate("invite",1,explicit:choice.learned);textInvitations=true;lastOffered=""
            toOffer=nextToShare();invitations=0;invitationPending=false
            return key.english ? "I'll speak up when there's a good moment.":"好，有合适的机会我会主动找你。"
        }
        if ["你刚才为什么这么做","为什么做这个","你为什么要这样做","why did you do that","why that move"].contains(key.words) {
            if let skill=recentlyPlayed,t-demonstrated<45 {
                if skill.source=="经验迁移" {
                    if key.english {return "I adapted a movement I learned earlier. I tested the new contact and my balance before showing you."}
                    return "我把以前练过的动作改成了"+skill.problem.title+"。先检查了落点和重心，才做给你看。"
                }
                if key.english {return "It scored better in rehearsal. I wanted to see if you liked it too."}
                return "我试了几种"+skill.problem.title+"的做法。这一版通过了触碰和平衡检查，我想听听你的意见。"
            }
            return explain(inEnglish:key.english)
        }
        if ["采纳","就用这个","保存这个动作","keep this one","save that move"].contains(key.words) {
            if learner.awaitingChoice,let skill=learner.best {
                learner.adopt(skill);lastResult=learner.stage;present()
                return key.english ? "Saved.":"这个动作我记住了。"
            }
            return key.english ? "I don't have a new proposal to save.":"目前没有待采纳的新方案。"
        }
        switch key.words {
        case "你现在在想什么","你想什么呢","你在想什么","你在干什么","你想做什么","你有什么想法","你现在想做什么","你想干什么","你在想啥","what are you thinking","what's on your mind","what do you want to do","what are you doing":
            return explain(inEnglish:key.english)
        case "接下来练什么","你准备练什么","下一步练什么","你想练什么","what will you practice next","what do you want to practice":
            if learner.busy,let task=learner.current {
                return key.english ? "I'm practicing how to "+task.spokenEnglish+".":"我正在练习"+task.title+"。"
            }
            let reason=learner.rationale(english:key.english)
            guard let next=learner.nextPractice() else{return reason}
            return key.english ? "I want to practice how to "+next.spokenEnglish+". "+reason:"我想练"+next.title+"。"+reason
        case "你学会了什么","你学到了什么","你刚才学了什么","what did you learn","what have you learned":
            guard let skill=learner.latest else{return key.english ? "I haven't kept a new movement yet.":"我还没有通过测试的新动作。"}
            invitation=skill;messageAt=now()
            return IntentLanguage.learned(skill,key.english)
        case "自主行动","开启自主","恢复自主活动","自由活动","resume autonomous actions":
            setEnabled(true);return key.english ? "Okay.":"好。"
        case "暂停自主活动","停止自主行动","暂停自主","先别自己动","pause autonomous actions":
            setEnabled(false);return key.english ? "I'll wait for you.":"我先等你叫我。"
        case "你自己决定","自己试试","你想做什么就做什么","surprise me","choose a move":
            guard !app.pet.busy else{return nil}
            if let valid=nextToShare(){demonstrate(valid)}
            else {app.pet.play(learner.program(app.pet.cortex.drive.hold>0.27 ? "focus":"stretch"))}
            return key.english ? "Let me try.":"我试试。"
        case "再练一次","练一个新动作","你去练习一下","自己改进动作","请codex提案","调用codex改进动作","learn a new move","practice a new movement":
            if learner.busy {return key.english ? "I'm working on it.":"我还在试动作。"}
            if app.ear.continuous || (!key.words.contains("codex") && !key.words.contains("改进")) {
                if let next=learner.nextPractice() {trialWasManual=true;learner.begin(next,requested:false)}
                else {return key.english ? "I have no new movement to rehearse yet.":"暂时没有待改进的动作。"}
            }else{requestProposal()}
            return key.english ? "Let me try.":"我试试。"
        case "展示新动作","演示学到的动作","让我看看新动作","show your new move","show me what you learned":
            if let skill=learner.latest {demonstrate(skill);return key.english ? "Let me try.":"我试试。"}
            return key.english ? "I haven't kept a new move yet.":"还没有达到保存标准的新动作。"
        default:return nil
        }
    }
    private func demonstrate(_ skill:VerifiedSkill){
        guard skill.acceptable else{return}
        if app.bones.visible {app.bones.hide()}
        creativePlaying=false;interruptComposition();recentlyPlayed=skill;demonstrated=now();lastOffered=skill.problem.id
        if toOffer?.problem.id==lastOffered {toOffer=nil}
        app.revision+=1;app.lastCommandAt=now();app.pet.play(skill.program)
        app.lastDemonstration=nil;app.context.remember(skill.program)
        delayPractice(7);record("演示"+skill.problem.title,"采用通过试做的版本")
    }
    private func explain(inEnglish:Bool)->String{
        if !enabled {return inEnglish ? "I’m waiting for your next instruction.":"我暂停了自主活动，等你的下一条指令。"}
        if app.pathStudio.engaged {return app.pathStudio.explain(inEnglish)}
        if app.starCoach.engaged {return app.starCoach.explain(inEnglish)}
        if app.armLesson.isIndependent {return app.armLesson.explain(inEnglish)}
        if drawingIndependently {return inEnglish ? "I am tracing the changing activity of my simulated regions as a little constellation.":"我在试着把刚才 95 个脑区的活动画成一朵星纹。"}
        if studio.busy {return inEnglish ? "I'm testing a greeting I just composed.":"我刚想到一种打招呼的方式，正在试手臂和头部能不能自然配合。"}
        if let ready=studio.last,scheduledGreeting {
            let name=ready.parameters.rightHand ? "右手":"左手"
            return inEnglish ? "I made a new wave. Say “show your new greeting” to see it.":"我给下次见面编了个"+name+"招呼。说「演示新招呼」就能看到。"
        }
        if learner.busy,let act=learner.current {
            return inEnglish ? "I'm testing a movement to see whether it can avoid contact with the rest of my body.":"我在试着改进"+act.title+"。这次要看手臂在靠近和退回时会不会碰到身体。"
        }
        switch decision.goal {
        case .returnGreeting:return inEnglish ? "I noticed a hand and want to wave back.":"我注意到一个手势，想回个招呼。"
        case .explore:return inEnglish ? "I want to take a short walk.":"我想往旁边走几步，看看桌面另一边。"
        case .retreat:return inEnglish ? "Something moved close. I'm holding still for a moment.":"刚才有东西靠近，我想先停一下。"
        case .stretch:return inEnglish ? "I've been still for a while. I'd like to stretch.":"我站了一会儿，想把肩膀活动开。"
        case .practice:
            if let task=learner.nextPractice(){return inEnglish ? "I want to practice how to "+task.spokenEnglish+".":"我想再练练"+task.title+"，看看能不能做得更自然。"}
        default:break
        }
        if let item=toOffer ?? nextToShare(),now()-messageAt>5 {
            invitation=item;messageAt=now();lastOffered=item.problem.id
            return IntentLanguage.invitation(item,inEnglish,invitations)
        }
        if let item=invitation,now()-messageAt<45 {
            return inEnglish ? "I’d like your opinion on my movement.":"我想听听你对"+item.problem.title+"的看法。"
        }
        return inEnglish ? "I'm paying attention to you.":"我在听你说。"
    }
    var summary:String {
        if studio.busy {return "正在用独立骨架试验一个临时编写的招呼。"}
        if let item=lastComposition,creativePlaying {
            return "最近一次自己编的问候动作，"+item.descriptionZH+"。骨架实测得分"+MotorLearning.percent(item.score.score)+"。"
        }
        let task=learner.busy ? learner.stage:decision.goal.description
        let recent=learner.latest.map{$0.problem.title+"已通过试做"} ?? "还没有学会新动作"
        return "当前自主目标为"+(enabled ? task:"暂停自主活动")+"。"+recent+"。"
    }
    private static func grade(_ skill:VerifiedSkill)->String {MotorLearning.percent(skill.before.score)+" → "+MotorLearning.percent(skill.after.score)}
    private func record(_ title:String,_ detail:String){
        view.events.insert(InitiativeEvent(time:date.string(from:Date()),title:title,detail:detail),at:0)
        if view.events.count>12 {view.events.removeLast()}
    }
    func step(at simulated:G?=nil,chatVisible:Bool?=nil){
        let chatting=app.pet.testing ? chatVisible ?? app.chat.isVisible:app.chat.isVisible
        let t=app.pet.testing ? simulated ?? now():now()
        guard t-lastCycle>0.063 else{return}
        lastCycle=t
        let pet=app.pet!,brain=pet.cortex
        if app.voice.hasPendingSpeech || app.talkingNow {lastArticulation=t}
        if let task=activeAction,t>waitingForResult,pet.live==nil,pet.goal==nil {
            if !pet.drag && !pet.busy {learner.rate(task.rawValue,0.21);brain.reinforce(0.32)}
            activeAction=nil;activeExplanation=""
        }
        if t-messageAt>45 {invitation=nil}
        if invitationPending && t-unansweredAt>45 {
            silentUntil=max(silentUntil,t+450);invitationPending=false
            record("这次没有打扰你","暂缓下一次主动交谈")
        }
        if brain.sense.hasFace {
            if t-lastSeen>4 {arrival=t}
            lastSeen=t
        }
        if app.gestureJournal.suppressesReplay || app.playCoach.occupied {
            observedGesture="";previousGesture="";gestureAt = -100
        }else if brain.sense.gestureEvidence>0.51 && observedGesture != brain.sense.gesture {
            observedGesture=brain.sense.gesture;gestureAt=t;previousGesture=observedGesture
        }else if brain.sense.gestureEvidence<0.08 {observedGesture=""}
        guard enabled && !app.playCoach.occupied && !app.gestureJournal.enabled && !app.rewards.active && !app.pairs.active && !app.armLesson.engaged && !app.pathStudio.engaged && !app.pathStudio.visible && !app.starCoach.engaged && !app.starCoach.visible && !app.strokes.visible && !app.objectStudy.visible && !pet.reach.engaged && !app.signals.teaching && !pet.arms.active && !app.lesson.enabled && !pet.nap && !pet.examining && !pet.drag && !pet.fly.inspect && !brain.testing else{
            if panel.visible && t-lastPaint>0.22 {present()};return
        }
        var input=Motivation.Input()
        input.t=t;input.brain=brain.drive;input.sense=brain.sense
        if app.signals.suppressDefault(Double(t)) || t-gestureAt>2.1 || (previousGesture != "openPalm" && previousGesture != "peace") {input.sense.gestureEvidence=0}
        input.arousal=pet.motor.cord.arousal
        input.idle=Float(max(0,t-max(lastManual,instanceSince,app.lastCommandAt)))
        input.silence=Float(max(0,t-max(app.silenceFrom,lastArticulation)))
        input.cortexAvailable=brain.available
        input.newPerson=t-arrival<2.6
        input.engaged=chatting || app.ear.active
        input.free = !app.choices.active && t>nextFree && t-app.lastCommandAt>1.2 && !pet.busy && !app.talkingNow && !app.voice.hasPendingSpeech && pet.live==nil && pet.goal==nil && !pet.sword.engaged && !pet.rest.engaged && !pet.over && !pet.fly.monitor.visible && !brain.panel.visible && t-brain.heardAt>0.65
        input.canWalk=pet.wandering && !portraitMode && !panel.visible
        wantsArmPractice=input.free && !input.engaged && input.idle>104 && t-silentUntil>0 &&
            t-instanceSince>126 && t-lastArmPractice>435 && t-lastSketch>68 &&
            !pet.nap && !app.sight.enabled && brain.available && brain.drive.retreat<0.14 && app.armLesson.canPractice(at:t)
        wantsDuet=wantsArmPractice && input.idle>130 && t-lastDuet>620 && app.duetMind.canExplore(at:t)
        wantsStarCourse=wantsArmPractice && input.idle>142 && t-lastCourse>670 && app.starCoach.eligible(t)
        wantsSketch=input.free && readyToDraw(at:t,engaged:input.engaged,idle:input.idle)
        input.canPractice = !learner.busy && !studio.busy && !learner.awaitingChoice && (wantsNewGreeting || wantsSketch || wantsArmPractice || learner.hasWork) && (!input.engaged || learner.pending) && !panel.visible
        input.problem=learner.pending
        let danceToShare=app.duetMind.readyToShare && app.experience.last?.kind == .duet && t-app.duetMind.lastCompleted>18
        input.offer=toOffer != nil || danceToShare
        let eligible=app.ear.continuous && !app.voice.muted
        let typed=textInvitations && !app.ear.active && chatting && t-lastInputAt<60 && app.input.stringValue.isEmpty
        input.maySpeak = !studio.busy && !app.choices.active && (eligible || typed) && t>silentUntil && t-lastArticulation>3.8 && t-messageAt>50 && invitations<3 && !invitationPending && t-instanceSince>5.5
        input.canTalk=chatting && (typed || brain.sense.hasFace || t-app.silenceFrom<42)
        if input.offer && input.maySpeak {input.readiness=typed && t-lastInputAt>7 ? 0.90:app.speechReadiness(false)}
        decision=choice.choose(input)
        if decision.canStart {
            choice.commit(decision.goal,t)
            act(decision.goal,at:t)
        }
        if panel.visible && t-lastPaint>0.22 {present()}
    }
    /// A taught hand signal can only replay its numeric movement. It cannot
    /// send a message, initiate training, overwrite a manual action or use tools.
    @discardableResult func react(to entry:NamedMovement,at t:G)->Bool{
        let p=app.pet!
        guard enabled,!app.playCoach.occupied,entry.valid,entry.signal != nil,p.cortex.available,
              !p.nap,!p.examining,!p.drag,!p.busy,!p.arms.active,p.live==nil,p.goal==nil,
              !p.sword.engaged,!p.rest.engaged,!p.fly.inspect,!p.cortex.testing,
              !app.lesson.enabled,!app.talkingNow,!app.voice.hasPendingSpeech,!app.signals.teaching,
              t-app.lastCommandAt>1.5,t-lastManual>1.5,p.cortex.drive.retreat<0.23 else{return false}
        if let code=entry.program {p.play(code)}
        else if let clip=entry.demonstration {
            guard p.arms.play(clip,on:p.body,at:t) else{return false}
        }else{return false}
        choice.commit(.returnGreeting,t)
        nextFree=t+5;waitingForResult=t+1.65;activeAction = .returnGreeting
        lastAction = .returnGreeting;lastActionAt=t
        lastInitiative="handSignal";initiativeCount+=1
        activeExplanation="回应学过的手势";record(activeExplanation,entry.name);present()
        return true
    }
    private func act(_ goal:Motivation.Goal,at t:G){
        lastAction=goal;lastActionAt=t;lastInitiative=goal.rawValue;initiativeCount+=1
        let pet=app.pet!,signal=pet.cortex.drive
        switch goal {
        case .returnGreeting:
            if previousGesture=="peace",let sign=Cue("左手比耶"){
                pet.play(sign.code);activeExplanation="回应刚看到的手势"
            }else if scheduledGreeting,let fresh=studio.last {
                playComposition(fresh,manual:false);activeExplanation="用自己编好的新动作回应"
            }else{
                pet.play(learner.program("greet"));activeExplanation="根据刚刚的手势回应"
            }
        case .stretch:
            pet.play(learner.program("stretch"));activeExplanation="两侧肩膀一起舒展"
        case .explore:
            let desired=pet.panel.frame.midX>(pet.panel.screen?.visibleFrame.midX ?? 600) ? -1:1
            let direction=abs(signal.gaze)>0.45 ? (signal.gaze>0 ? 1:-1):desired
            pet.explore(direction)
            activeExplanation=direction>0 ? "向右侧试探":"向左侧试探"
        case .practice:
            if learner.pending {learner.tryPending()}
            else if wantsNewGreeting {createGreeting(false)}
            else if wantsDuet && (!wantsStarCourse || lastDuet<lastCourse) && practiceDuet(t) {return}
            else if wantsStarCourse && practiceStar(t) {return}
            else if wantsArmPractice && armPractice(t) {return}
            else if wantsSketch && drawFromActivity(t) {return}
            else if let p=learner.nextPractice(){learner.begin(p,requested:false)}
            nextFree=t+5;return
        case .invite:
            guard (app.ear.continuous || textInvitations) && !app.talkingNow else{return}
            if app.duetMind.readyToShare && app.experience.last?.kind == .duet && t-app.duetMind.lastCompleted>18 {
                let line=app.duetMind.invitation(app.lastLocaleEnglish)
                invitation=nil;messageAt=t;invitations+=1;invitationPending=true;unansweredAt=t
                app.write("星芽",line)
                if app.ear.continuous {app.say(line,monitorTurn:false)}
                activeExplanation="根据刚才的双手动作提出下一次练习"
                break
            }
            guard let valid=toOffer,valid.acceptable else{return}
            let line=IntentLanguage.invitation(valid,app.lastLocaleEnglish,invitations)
            invitation=valid;messageAt=t;toOffer=nil;invitations+=1
            lastOffered=valid.problem.id;invitationPending=true;unansweredAt=t
            app.write("星芽",line)
            if app.ear.continuous {app.say(line,monitorTurn:false)}
            activeExplanation="分享"+valid.problem.title+"的试做结果"
        default:return
        }
        activeAction=goal;waitingForResult=t+1.65
        record(goal.description,activeExplanation);present()
    }
    func present(){
        let pet=app.pet!,sense=pet.cortex.sense
        let d=pet.cortex.drive
        lastPaint=now()
        let detail:String
        if !pet.cortex.available {detail="仿人脑尚未运行"}
        else if app.starCoach.autonomous {detail="重新预测并试着完成一个新星环目标"}
        else if app.armLesson.isIndependent {detail="实测一条新路线，修正下一次伸手"}
        else if drawingIndependently {detail="把神经活动画成星纹"}
        else if app.talkingNow {detail="听见你在说话"}
        else if pet.rest.lying {detail="身体仰卧，保留休息姿势"}
        else if pet.live != nil && activeAction==nil {detail="正在执行你的动作要求"}
        else if sense.gestureEvidence>0.55 {detail="检测到手势"}
        else if sense.hasFace {detail="脸部位于"+(sense.x>0.22 ? "右边":sense.x < -0.22 ? "左边":"前方")}
        else if abs(d.gaze)>0.18 {detail=d.gaze>0 ? "右边出现变化":"左边出现变化"}
        else{detail="身体稳定，留意周围变化"}
        
        view.enabled=enabled;view.aiEnabled=learner.allowModel;view.busy=learner.busy
        view.observation=detail
        view.goal=learner.busy ? "练习"+(learner.current?.title ?? "动作"):(enabled ? (activeAction ?? decision.goal).description:"自主活动已暂停")
        view.drive=learner.busy ? 1:enabled ? decision.drive:0
        view.progress=learner.progress
        view.action=learner.busy ? learner.stage:activeExplanation.isEmpty ? (enabled ? pet.cueState:"等你指示"):activeExplanation
        view.result=lastResult.isEmpty ? "出现新的改进时会记录在这里":lastResult
        view.learned=learner.memo.skills.reversed().map{item in
            InitiativeSkill(title:item.problem.title,detail:item.source+" · "+String(item.after.frames)+" 帧",before:Float(item.before.score),after:Float(item.after.score))
        }
        let entry=learner.best ?? learner.latest
        if learner.busy {
            view.proposal=InitiativeProposal(title:learner.current?.title ?? "练习",detail:learner.stage,result:learner.baseline.map{MotorLearning.reason($0)} ?? "正在测量",before:learner.baseline.map{Float($0.score)},after:learner.best.map{Float($0.after.score)})
        }else if let candidate=entry{
            let saved=learner.memo.latest(candidate.problem.id)?.program==candidate.program
            let info=saved ? "已保存。可试做，也能撤销最近一次学习。":"试做合格，确认采纳后可在下次使用。"
            view.proposal=InitiativeProposal(title:candidate.problem.title+" · "+candidate.source,detail:info,
                result:MotorLearning.reason(candidate.after),before:Float(candidate.before.score),after:Float(candidate.after.score),
                canTry:true,canAdopt:!saved,canUndo:learner.latest != nil)
        }else{view.proposal=nil}
        view.status = app.offline ? "本机简聊中 · 仅用本机动作学习":!learner.lastError.isEmpty ? learner.lastError:learner.busy ? "独立骨架试做，不影响桌面动作":learner.allowModel ? "仅发送动作数据 · 可关闭 AI 提案":"本机练习 · 不主动调用模型"
        if studio.busy{
            view.goal="设计下一次问候";view.action="试做第 "+String(studio.attempts)+" 个新动作";view.busy=true
            view.status="本机神经网络选动作，独立骨架检查挥手和碰撞"
            view.proposal=nil;view.progress=0.30*Float(studio.attempts)
        }else if let work=studio.last,scheduledGreeting{
            view.result="新问候通过试做 · "+MotorLearning.percent(work.score.score)+" · 说「演示新招呼」"
        }
        panel.update(view)
    }
}
