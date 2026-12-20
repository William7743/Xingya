import AppKit

/// Coordinates candidate selection, the current body and a single grounded
/// evaluation window. It has no references to the language client or OS tools.
final class DuetMind {
    private unowned let app:Companion
    private var feedback:DuetPreferences
    private var jobID:UInt64=0
    private var nextSeed:UInt64=0
    private var waitingForBody=false
    private(set) var generating=false
    private(set) var independent=false
    private(set) var active:DuetIdea?
    private(set) var mostRecent:DuetIdea?
    private(set) var chosenScore:Float=0.5
    private struct Influence {
        let count:Int
        let changed:Bool?
        static let none=Influence(count:0,changed:nil)
        func text(_ en:Bool)->String {
            guard count>0 else{return ""}
            let line=en ? "I used \(count) of your ratings.":"我参考了你的 \(count) 条评价。"
            guard let changed else{return line}
            if changed {
                return line+(en ? " With those ratings set aside, I would have chosen another pattern.":"如果不参考这些评价，我会选另一组路线。")
            }
            return line+(en ? " With those ratings set aside, the same pattern still won.":"即使不参考这些评价，我也会选这一组。")
        }
    }
    private var currentInfluence=Influence.none,completedInfluence=Influence.none
    private var influence:Influence {active==nil ? completedInfluence:currentInfluence}
    var feedbackBefore:Int {influence.count}
    var choiceChanged:Bool? {influence.changed}
    private(set) var lastCompleted:G = -2000
    private var completedRevision=0
    private var acceptedRating=false
    private var allowIdle=false
    private var report=false
    private var english=false
    private var previousGoal:ExperienceTrail.Kind?
    private var reviewTeaching=ReviewTeaching()
    var reviewPhraseCount:Int {reviewTeaching.count}
    var hasReviewPreview:Bool {reviewTeaching.pending}
    private var reviewStarted:G = -1000
    private var reviewEvent:Double?
    private var reviewDeadline:G = -1000
    private var reviewRevision=0
    var reviewing:Bool {
        guard reviewEvent != nil,let event=app.experience.last else{return false}
        return event.recorded==reviewEvent && event.age<=360 && now()<reviewDeadline &&
            app.revision==reviewRevision && !app.gestureJournal.enabled && !app.playCoach.occupied
    }
    func endReview(){
        reviewTeaching.cancel()
        reviewEvent=nil;reviewStarted = -1000;reviewDeadline = -1000
    }
    func refreshReview(){
        if reviewTeaching.pending {reviewTeaching.expire(reviewSession(spoken:false))}
        guard reviewEvent != nil, !reviewing else{return}
        endReview()
        let label=app.status.stringValue
        if label=="练习回顾 · 最多 90 秒" || label=="本机 · 练习回顾" {
            app.status.stringValue="练习回顾已结束"
        }
    }
    func presentReview(_ reply:String,question:String,spoken:Bool){
        app.write(spoken ? "语音":"你",question)
        app.write("星芽",reply)
        app.status.stringValue="本机 · 练习回顾"
        if !app.pet.testing {app.say(reply,monitorTurn:spoken)}
    }
    static func reviewCommand(_ text:String)->Bool? {
        let clean=text.precomposedStringWithCompatibilityMapping.lowercased()
        guard clean.utf8.count<=100,!clean.contains(where:{$0.isNewline || "?!@<>|;".contains($0)}) else{return nil}
        switch clean.filter({$0.isLetter || $0.isNumber}) {
        case "聊聊刚才的练习","聊聊刚才那段舞","开启练习回顾","开始练习回顾","聊聊这次训练","练习回顾",
             "letstalkaboutpractice","letstalkaboutyourpractice","letstalkaboutthatdance","startpracticereview":return true
        case "结束练习回顾","结束回顾","退出练习回顾","回到普通聊天","endpracticereview","stoppracticereview","endthereview":return false
        default:return nil
        }
    }
    func discussReview(_ text:String,en:Bool,spoken:Bool,other:String,final:Bool)->Bool {
        guard let begin=Self.reviewCommand(text) else{return false}
        reviewTeaching.cancel()
        let reply:String
        if !begin {
            endReview()
            reply=en ? "Practice review is off.":"已经结束练习回顾。"
        }else if spoken && (!final || Self.reviewCommand(other) != true) {
            reply=en ? "I couldn't confirm that. Type “start practice review” to begin.":"两次识别没有核对上。可以打字「开始练习回顾」。"
        }else if app.pet.busy || app.pathStudio.engaged || app.starCoach.engaged || app.armLesson.engaged || app.gestureJournal.enabled || app.playCoach.occupied {
            reply=en ? "Let's finish the current activity first.":"先结束手边这件事吧。"
        }else if let event=app.experience.last,event.age<=360,let summary=app.experience.recall(en,compare:false) {
            reviewEvent=event.recorded;reviewStarted=now();reviewDeadline=reviewStarted+90;reviewRevision=app.revision
            reply=summary+(en ? " You can ask about this practice for up to 90 seconds. Type “review phrase help” to teach a question. Say “end practice review” to stop." :
                "现在可以追问这次练习，最多 90 秒。打字「问法帮助」可教我新问法。说「结束回顾」就能退出。")
        }else{
            endReview()
            reply=en ? "I need a recent practice attempt. Try “improvise a dance” first." :
                "最近六分钟没有可以回顾的练习。先让我「自己编一段舞」吧。"
        }
        app.stopSpeaking();app.write(spoken ? "语音":"你",text);app.write("星芽",reply)
        app.status.stringValue=reviewing ? "练习回顾 · 最多 90 秒":"练习回顾 · 未开启"
        if !app.pet.testing && !app.pet.busy {app.say(reply,monitorTurn:spoken)}
        return true
    }
    private var suggestedAt:G = -1000
    private var suggestionRevision=0
    private(set) var generatedCount=0
    private(set) var planningMS:Double=0
    private(set) var readyToShare=false
    var ratingCount:Int {feedback.count}
    var scoreNow:Float? {mostRecent.map{feedback.model.score($0.features)}}
    var saved:Bool {feedback.saved}
    var canRate:Bool {
        mostRecent != nil && active==nil && !generating && !acceptedRating &&
        app.revision==completedRevision && now()-lastCompleted<180
    }
    init(_ app:Companion,file:URL?){self.app=app;feedback=DuetPreferences(file:file)}
    func annotate(_ state:inout PathRoomState) {
        state.ratings=feedback.count;state.preferenceSaved=feedback.saved
        state.hasSavedPreference=feedback.hasFile || feedback.blocked
        state.canRate=canRate && state.source==mostRecent?.source
        state.isOriginal=active != nil || generating || (mostRecent != nil && state.source==mostRecent?.source)
        state.autonomous=generating || active != nil
    }
    func canExplore(at time:G)->Bool {
        allowIdle && !generating && active==nil && time-lastCompleted>580 &&
        !app.pathStudio.visible && !app.starCoach.visible && !app.ear.active && !app.sight.enabled &&
        app.armLesson.hasWeights && app.pathStudio.available && !app.pet.nap
    }
    private func inform(_ text:String,chat:Bool){
        app.pathStudio.note(text)
        guard chat else{return}
        app.write("星芽",text);app.status.stringValue="自主编舞 · 本机"
        if !app.pet.testing && !app.pet.busy {app.say(text,monitorTurn:app.ear.continuous)}
    }
    private func fail(){
        let manual=report && !independent
        active=nil;generating=false;waitingForBody=false;independent=false
        let line=english ? "I couldn't verify a reachable duet this time.":"这次还没有挑到两只手都能稳稳完成的动作。"
        inform(line,chat:manual)
    }
    func stopPlanning(){
        previousGoal=nil
        guard generating else{return}
        jobID &+= 1;generating=false;independent=false;allowIdle=false
        if waitingForBody {waitingForBody=false;app.armLesson.stopTraining()}
        app.pathStudio.note("已停下，没有采用未完成的创作。")
    }
    func cancelCalibration(){
        if generating && waitingForBody {waitingForBody=false;stopPlanning()}
    }
    func pauseIndependent(){
        if independent {app.pathStudio.stop(gently:true)}
    }
    func reset(clearPreferences:Bool=false){
        endReview();reviewTeaching.clear();stopPlanning();mostRecent=nil;active=nil;allowIdle=false;acceptedRating=false
        lastCompleted = -2000;independent=false;readyToShare=false;previousGoal=nil
        currentInfluence = .none;completedInfluence = .none
        if clearPreferences {_=feedback.clear()}
    }
    @discardableResult func invent(idle:Bool=false,en:Bool=false,chat:Bool=false)->Bool {
        let studio=app.pathStudio
        guard studio.available,!generating,active==nil else{
            if !idle {inform(en ? "Please let me stand up and finish the other exercise first.":"请先让我起身、收剑，切回全身，结束其他练习。",chat:chat)}
            return false
        }
        guard !idle || (app.armLesson.hasWeights && allowIdle && !app.ear.active && !app.sight.enabled && !studio.visible) else{return false}
        studio.stop();app.mind?.dismissInvitation();app.choices.cancel()
        if !idle {app.stopSpeaking();app.mind?.stopPresentation();app.mind?.motionPrediction.interrupt()}
        previousGoal=nil;readyToShare=false
        report=chat;english=en;generating=true;independent=idle
        app.pet.halt();app.pet.nap=false;app.pet.cortex.engage()
        jobID &+= 1;app.revision+=1;app.lastCommandAt=now()
        let id=jobID,expected=app.revision
        if !app.armLesson.hasWeights {
            waitingForBody=true
            app.pathStudio.note("先用另一副骨架试动肩和肘，再自己编一段双手动作。")
            let started=app.armLesson.startTraining{ [weak self] ok in
                guard let self,self.generating,self.jobID==id else{return}
                self.waitingForBody=false
                if ok {self.plan(id,expected:expected)}else{self.fail()}
            }
            if !started {fail()}
            return started
        }
        plan(id,expected:expected);return true
    }
    private func plan(_ id:UInt64,expected:Int){
        guard let map=app.armLesson.calibration?.model else{fail();return}
        let reflex=app.armLesson.reflex,taste=feedback.model,labels=feedback.count
        let brain=app.pet.cortex,fly=app.pet.fly
        let regional=brain.available ? brain.last.rates:[]
        let heading=fly.available ? fly.gaze:nil
        nextSeed &+= 1
        let seed=app.pet.testing ? UInt64(419000) &+ nextSeed &* 4099:UInt64.random(in:1...UInt64.max)
        app.pathStudio.note("我在比较双手路线，先检查动作范围和速度。")
        DispatchQueue.global(qos:.userInitiated).async {
            let t=ProcessInfo.processInfo.systemUptime
            let idea=DuetIdea.choose(seed:seed,regional:regional,fly:heading,map:map,reflex:reflex,preference:taste.score)
            // Compare the same seed, somatic state and motor memory. Keep
            // the actual winner. The neutral counterfactual never moves a joint.
            let neutral=labels>0 && idea != nil ? DuetIdea.choose(seed:seed,regional:regional,fly:heading,
                map:map,reflex:reflex,preference:{_ in 0.5}):nil
            let influence=Influence(count:labels,changed:neutral.map{$0.source != idea?.source})
            let elapsed=1000*(ProcessInfo.processInfo.systemUptime-t)
            DispatchQueue.main.async { [weak self] in
                guard let self,self.jobID==id,self.generating else{return}
                let app=self.app
                self.generating=false
                let idle=self.independent
                guard app.revision==expected,app.pathStudio.available,
                      app.pet.testing || app.pet.panel.isVisible,
                      !idle || (!app.talkingNow && !app.sight.enabled && !app.ear.active && !app.chat.isVisible && !app.pet.over) else{
                    self.independent=false;app.pathStudio.note("手边的事情变了，这次先不跳。");return
                }
                guard let idea else{self.fail();return}
                self.active=idea;self.planningMS=elapsed
                self.chosenScore=taste.score(idea.features);self.currentInfluence=influence
                if app.pathStudio.acceptIdea(idea,en:self.english,report:self.report) {
                    self.generatedCount+=1
                }else{self.fail()}
            }
        }
    }
    func finished(_ source:String,success:Bool){
        guard let idea=active else{return}
        active=nil;independent=false
        guard idea.source==source,success else{allowIdle=false;return}
        completedInfluence=currentInfluence
        mostRecent=idea;acceptedRating=false;completedRevision=app.revision
        lastCompleted=now();allowIdle=true;readyToShare=true
        if !app.pet.testing {
            let finishedAt=lastCompleted
            DispatchQueue.main.asyncAfter(deadline:.now()+180.1){ [weak self] in
                guard let self,self.lastCompleted==finishedAt else{return}
                self.app.pathStudio.refreshRating()
            }
        }
    }
    private func rate(_ liked:Bool,en:Bool)->String {
        guard canRate,let dance=mostRecent else{
            return en ? "Rate one dance I just finished. A new movement or three minutes ends the rating window.":"等我自己编完一段舞再评价。每段只能评价一次，三分钟或换动作后失效。"
        }
        guard feedback.rate(dance.features,positive:liked) else{return en ? "That rating didn't take.":"这次没有记录评价。"}
        reviewTeaching.cancel()
        acceptedRating=true;readyToShare=false
        let total=String(feedback.count)
        if liked {
            return en ? "I'll favor similar movements next time. I've kept \(total) ratings in memory.":"下次挑动作时，我会优先考虑相似的风格。当前记着 \(total) 条评价。"
        }
        return en ? "I'll give similar movements less weight. I've kept \(total) ratings in memory.":"下次我会降低对相似风格的偏好。当前记着 \(total) 条评价。"
    }
    private func memory(_ keep:Bool,en:Bool)->String {
        if generating || active != nil {
            return en ? "Let me finish this dance first.":"等这段动作结束再操作。"
        }
        if keep {
            guard feedback.count>0 else{return en ? "I don't have a rating to save yet.":"还没有可以保存的评价。"}
            return feedback.save() ?
                (en ? "I saved only the geometry features and your ratings.":"已在本机记住动作特征和评价。往后的新评价要再点一次保存。") :
                (en ? "I couldn't save safely. The current ratings stay in memory.":"无法安全保存。当前评价仍在内存里。")
        }
        reviewTeaching.clear()
        acceptedRating=true;completedInfluence = .none;currentInfluence = .none
        return feedback.clear() ? (en ? "I cleared my dance preferences.":"编舞喜好已清空。") :
            (en ? "I cleared the in-memory model, but couldn't remove the saved copy.":"已重置当前喜好，未能删除本机文件。")
    }
    private func preference(_ en:Bool)->String {
        let n=feedback.count
        guard n>0 else {return en ? "I'm still waiting for your first dance rating.":"我还没收到你的第一条编舞评价。"}
        let summary=feedback.summary(en) ?? ""
        guard let dance=mostRecent else{return summary}
        let points=Int(100*feedback.model.score(dance.features)+0.5)
        return summary+(en ? " My model scores my last original dance \(points) out of 100." :
            "模型给上次自主编舞的偏好分是 \(points) 分。")
    }
    func why(_ en:Bool)->String {
        if generating {
            return en ? "I'm looking for a combination of curves I can reach, with room to learn.":"我在找一对够得着、又有练习价值的曲线。"
        }
        guard let d=active ?? mostRecent else{
            return en ? "Ask me to improvise a hand dance first.":"先说「自己编一段舞」，我再讲讲为什么这么选。"
        }
        let attempts=String(d.candidateCount)
        let part=d.usedCortex && d.usedFly ?
            (en ? "My simulated brain regions and fly steering signal influenced the curves.":"模拟脑区活动和果蝇转向信号影响了曲线。"):""
        let rated=influence.text(en)
        let mirror=d.features[3],depth=d.features[1]
        let style:String
        if mirror>0.76 {
            style=en ? "My hands mostly mirrored each other.":"两只手的路线接近镜像。"
        }else if mirror<0.24 {
            style=en ? "My hands moved out of sync.":"我让两只手错开了方向。"
        }else if depth>0.42{
            style=en ? "I included a wider sweep in depth.":"这次手在前后方向移动得比较多。"
        }else{
            style=en ? "I chose two different paths.":"两只手分别走自己的曲线。"
        }
        return en ? "I compared \(attempts) patterns, favoring reachable parts of space I've practiced less. "+style+" "+part+" "+rated :
            "我比较了 \(attempts) 组路线，优先考虑手能够到、又练得少的地方。"+style+part+rated
    }
    func handleRating(_ positive:Bool){inform(rate(positive,en:false),chat:false)}
    func handleMemory(_ save:Bool){inform(memory(save,en:false),chat:false)}

    private func suggest(_ en:Bool,commit:Bool=true)->String {
        if app.pathStudio.engaged || app.starCoach.engaged || app.armLesson.learning {
            return app.pathStudio.engaged ? (generating || active != nil ? why(en):app.pathStudio.explain(en)):
                (app.starCoach.engaged ? app.starCoach.explain(en):app.armLesson.explain(en))
        }
        let last=app.experience.last
        let availableStar=app.starCoach.course.mind.learned>0
        let previousUncertainty=app.starCoach.course.predictionError ?? 0
        let revisit=availableStar && (last?.kind.starLike==true) && (last?.changed==true || (last?.count ?? 0)>4 || previousUncertainty>0.05)
        let selected:ExperienceTrail.Kind=revisit ? (app.starCoach.course.inertia ? .inertia:.star):.duet
        if commit {
            previousGoal=selected;suggestedAt=now();suggestionRevision=app.revision;readyToShare=false
        }
        let phrase = !commit ? "" : en ? " Say “try your idea” if you'd like to see it.":"想看就说「试试你的想法」。"
        if revisit,let last {
            let cost=String(last.count)
            return en ? "I used \(cost) strokes last time. I'd like to switch hands and test my prediction on a new target."+phrase :
                "刚才用了 \(cost) 笔。我想换只手，换个目标，看看刚学的预测还准不准。"+phrase
        }
        if let d=mostRecent,feedback.count>0 {
            let p=feedback.model.score(d.features)
            if p<0.48 {
                return en ? "I'd like to change the rhythm and shape. My latest dance scores low on your preferences."+phrase :
                    "上一段舞的偏好分偏低。我想换一组节奏和形状再试试。"+phrase
            }
            return en ? "I'd like to use your ratings to choose a new pair of curves, then check how closely I follow them."+phrase :
                "我想根据你给的评价，挑一组新的双手曲线，再检查指尖跟得有多准。"+phrase
        }
        if app.armLesson.hasWeights {
            return en ? "I know my reach now. I'd like to see how well my hands can trace two different curves together."+phrase :
                "我有了伸手的经验，想试试双手同时走两条新曲线，看看能不能都跟上。"+phrase
        }
        return en ? "First I'd measure my reach. Then I'd make up a new movement for both hands."+phrase :
            "我想先试动肩和肘，摸清双手能到哪儿，再自己编一段动作。"+phrase
    }
    // The host owns event identity, timing, activity checks and evidence.
    // A preview or a phrase never carries over a past answer.
    private func reviewSession(spoken:Bool)->ReviewTutor.Session? {
        guard reviewing,let e=app.experience.last,let pet=app.pet,!pet.busy,!pet.drag,
              !pet.nap,!pet.examining,!app.signals.teaching,!pet.arms.active,!pet.reach.engaged,
              !app.choices.active,!app.lesson.enabled,!app.rewards.active,!app.pairs.active,
              !app.strokes.recording,!app.objectStudy.visible else{return nil}
        let free = !app.pathStudio.engaged && app.pathStudio.draft==nil && !app.armLesson.learning &&
            app.armLesson.active==nil && !app.starCoach.engaged && pet.live==nil &&
            !pet.rest.engaged && !pet.sword.engaged && app.sequence.queue.isEmpty
        guard free else{return nil}
        let whyLast=e.kind == .duet && e.success && mostRecent?.source.hashValue==e.key
        let state=GroundedRecall.State(event:RecallRobust.Event(rawValue:e.kind.rawValue),
            age:e.age,ratingCount:feedback.count,rationale:whyLast,idle:free)
        return ReviewTutor.Session(state:state,eventID:e.recorded,revision:app.revision,
            started:Double(reviewStarted),now:Double(now()),reviewing:true,spoken:spoken)
    }
    private func reviewAnswer(_ match:RecallRobust.Intent,en:Bool,state:GroundedRecall.State)->String? {
        switch match {
        case .recall,.progress:return app.experience.recall(en,compare:match == .progress)
        case .why:return state.rationale ? why(en):nil
        case .explain:return feedback.count>0 ? preference(en):nil
        case .plan:return suggest(en,commit:false)
        }
    }

    /// Called BEFORE any chat, tools, gestures, or command matching.
    /// Keep rejected teaching payloads and all control messages off speech,
    /// model history and the motion-intent callback.
    @discardableResult func interceptReview(_ text:String,spoken:Bool,fast:String)->Bool {
        let en=DialogueKey(text).english
        let session=reviewSession(spoken:spoken)
        if let reply=reviewTeaching.command(text,en:en,spoken:spoken,fast:fast,session:session) {
            app.write("星芽",reply)
            if !app.pet.busy {app.status.stringValue=reviewing ? "本机 · 练习回顾":"练习回顾 · 未开启"}
            return true
        }
        guard reviewing else{return false}
        if ReviewQuestionGuard.mixedReview(text) || (spoken && ReviewQuestionGuard.mixedReview(fast)) {
            app.write("星芽",en ? "Ask one question about this practice on its own. I haven't acted on this message." :
                "请单独问这次练习，不要夹带指令或隐私内容。这条没有执行。")
            if !app.pet.busy {app.status.stringValue="本机 · 练习回顾"}
            return true
        }
        // A learned fallback can be answered here without passing its
        // wording through personal motion aliases. The frozen tutor first
        // requires that GroundedRecall has declined this exact question.
        guard !spoken,let s=session,let k=reviewTeaching.match(text,in:s) else{return false}
        if let answer=reviewAnswer(k,en:en,state:s.state) {
            app.write("你",text);app.write("星芽",answer)
            app.status.stringValue="本机 · 练习回顾"
        }
        return true
    }
    /// Preserve the 4.3 primary classifier and final/fast speech agreement.
    /// Personal examples are never offered to either speech recognizer.
    func readOnly(_ text:String,en:Bool,spoken:Bool,fast:String,nativeFinal:Bool)->String? {
        guard let s=reviewSession(spoken:spoken),!ReviewTeaching.reserved(text),
              !ReviewQuestionGuard.unsafe(text),
              !spoken || (!ReviewTeaching.reserved(fast) && !ReviewQuestionGuard.unsafe(fast)) else{return nil}
        let original=GroundedRecall.answer(text,state:s.state,spoken:spoken,other:fast,nativeFinal:nativeFinal)
        guard let k=original ?? reviewTeaching.match(text,in:s) else{return nil}
        return reviewAnswer(k,en:en,state:s.state)
    }
    func invitation(_ en:Bool)->String {suggest(en)}
    private func tryPlan(_ en:Bool)->String {
        guard let kind=previousGoal,now()-suggestedAt<60,suggestionRevision==app.revision else{
            previousGoal=nil
            return en ? "Ask what I want to try first. My proposals expire after a minute or when we change activities.":"先问问「你接下来想做什么」。提议过一分钟或换了动作就失效。"
        }
        previousGoal=nil
        if kind.starLike {
            guard app.starCoach.course.inertia==(kind == .inertia),app.starCoach.course.mind.learned>0,
                  app.starCoach.begin() else{return en ? "The star exercise isn't ready.":"星图练习还没准备好。"}
            return en ? "I'll try my prediction on this target.":"我来试试刚才的预测。"
        }
        return invent(en:en) ? (en ? "I'll try a new duet.":"我来编一段新的双手动作。") :
            (en ? "I need to be standing with my hands free first.":"需要先起身，空出双手。")
    }
    func handle(_ text:String,key:DialogueKey,spoken:Bool,other:String,nativeFinal:Bool,veto:Bool)->Bool {
        guard let request=CreativeLanguage.read(key.words) else{return false}
        let en=key.english
        if request == .progress && app.experience.last==nil && key.words=="你学到了什么" {return false}
        if request == .plan && key.words=="你有什么想法" && app.experience.last==nil {return false}
        if app.pet.busy && !(request == .why || request == .explain || request == .recall || request == .progress) {
            app.write("星芽",en ? "Please wait until this task finishes.":"等当前任务结束再试吧。")
            return true
        }
        app.mind?.dismissInvitation()
        app.stopSpeaking();app.write(spoken ? "语音":"你",text)
        let question=text.contains("?") || text.contains("？")
        let permitted = !question && (!spoken || (nativeFinal && !veto && CreativeLanguage.read(DialogueKey(other).words)==request))
        func say(_ answer:String){
            app.write("星芽",answer);app.status.stringValue="本机 · 练习记录"
            if !app.pet.testing && !app.pet.busy {app.say(answer,monitorTurn:spoken)}
        }
        switch request {
        case .invent:
            guard permitted else{say(en ? "Please type “Improvise a dance” to confirm.":"请打字输入「自己编一段舞」确认。");return true}
            _=invent(en:en,chat:true)
        case .rate(let liked):
            // Do not reinterpret a negative rating as unsafe because it is
            // negative, and do not mistake an uncertain voice turn for feedback.
            if spoken || question {
                say(en ? "Use Like or Dislike in Path Studio for a specific performance.":"请在编舞面板点「喜欢」或「不太喜欢」，或打字评价刚才这段舞。")
            }else{inform(rate(liked,en:en),chat:true)}
        case .save,.clear:
            if spoken || question {
                say(en ? "Use the keyboard or Path Studio to save or clear your dance preferences.":"保存和清空喜好请用键盘或编舞面板。")
            }else{inform(memory(request == .save,en:en),chat:true)}
        case .why:say(why(en))
        case .explain:say(preference(en))
        case .plan:say(suggest(en))
        case .agree:
            if permitted {say(tryPlan(en))}
            else{say(en ? "Please repeat “try your idea”.":"请明确说「试试你的想法」。")}
        case .progress,.recall:
            say(app.experience.recall(en,compare:request == .progress) ?? (en ? "I haven't finished a reach, dance or star trial in this session.":"这次启动后，我还没有做完伸手、编舞或星风练习。"))
        }
        return true
    }
}
