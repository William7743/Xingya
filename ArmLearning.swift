import AppKit
import simd

/// Main-thread coordinator of a separately measured arm model and the on-screen body.
final class ArmLearning {
    private unowned let app:Companion
    private var room:ReachRoom?
    private let store:PrivateLearningFile?
    private(set) var state=ReachRoomState()
    private(set) var calibration:ArmStudyData?
    private(set) var reflex=ArmReflex()
    private(set) var completed=0
    private var training:ArmStudyTicket?
    private(set) weak var active:ArmPerformance?
    private(set) var isIndependent=false
    private(set) var lastRoute:ArmRoute?
    private(set) var lastUpdates=0
    private(set) var stopped=false
    private var lessonIndex=0
    private(set) var lastExercise:G = -1000
    var learning:Bool {training != nil}
    var visible:Bool {room?.visible==true}
    var directSpeech:Bool {room?.directSpeech==true}
    var engaged:Bool {learning || active != nil || visible}
    var hasWeights:Bool {calibration != nil}
    var readyToPerform:Bool {
        guard let pet=app.pet else{return false}
        return !app.pathStudio.engaged && !pet.busy && !pet.drag && !pet.arms.active && !pet.rest.engaged &&
            !pet.sword.engaged && !pet.examining && !app.lesson.enabled &&
            !app.signals.teaching && app.sequence.queue.isEmpty && !portraitMode
    }
    init(_ owner:Companion,file:URL?){
        app=owner
        store=file.map{PrivateLearningFile(url:$0)}
        guard let store else{state.locked=true;return}
        do {
            guard let data=try store.loadData(maximum:65536) else{return}
            let restored=try ArmJournal.decode(data)
            calibration=restored.calibration;reflex=restored.correction;completed=restored.completed
            state.phase = .ready;state.learned=true;state.trialCount=restored.calibration.trials
            state.errorMM=restored.calibration.guidedMM;state.saved=true
            state.routeTitle="两手自检"
            state.notice="已读回上次保存的手臂模型。完成过 "+String(completed)+" 条路线。"
        }catch{
            state.locked=true
            state.notice="无法安全读取原练习，暂时只在内存中学习。"
        }
    }
    func view()->ReachRoom {
        if let room {return room}
        let panel=ReachRoom(state:state){[weak self] action in self?.handle(action)}
        panel.onClose={ [weak self] in self?.stop() }
        room=panel;return panel
    }
    private func publish(){room?.update(state)}
    func show(){
        if app.pet.testing {view().update(state);return}
        view().show(near:app.pet.panel.frame)
    }
    func close(){stop();room?.hide()}
    func stopTraining(){
        guard let job=training else{return}
        training=nil;job.cancel();state.phase = .stopped;state.progress=nil
        state.trialCount=calibration?.trials ?? 0;state.errorMM=calibration?.guidedMM
        state.notice=hasWeights ? "已停止试练，保留上一版。":"已停止试练。"
        stopped=true;publish();app.starCoach.trainingCancelled();app.pathStudio.trainingCancelled()
    }
    func stop(){
        stopTraining()
        if let path=active,app.pet.reach.learned === path {app.pet.halt()}
    }
    @discardableResult func save()->Bool {
        guard !learning,active==nil,!state.locked,let calibration,let store else{return false}
        do {
            try store.saveData(ArmJournal(calibration,reflex,completed).serialize())
            state.saved=true
            state.notice="已记住当前手臂模型和修正系数。下次启动可用，后续进步需再次保存。"
            publish();return true
        }catch{state.notice="保存失败。当前练习仍在内存中。";publish();return false}
    }
    @discardableResult func forget()->Bool {
        app.pathStudio.stop();stop();room?.disableDirectSpeech();room?.clearVoiceDraft()
        app.duetMind.reset();app.experience.clear([.reach,.path,.duet]);app.pathStudio.refreshRating()
        var removed=true
        do {try store?.clear()}catch{removed=false}
        calibration=nil;completed=0;reflex=ArmReflex()
        lastRoute=nil;lastUpdates=0;lastExercise = -1000
        state=ReachRoomState();state.locked=store==nil || !removed
        state.notice=removed ? "伸手练习已清空。":"已清除内存练习，无法移除本机文件。"
        publish();return removed
    }
    func handle(_ command:ReachRoomAction){
        switch command {
        case .stop:stop()
        case .save:_=save()
        case .practice:
            if !startTraining() {notice("请先结束当前动作，再从头试练。")}
        case .invent(let left):
            _=invent(left:left)
        case .send(let input):
            let s=input.trimmingCharacters(in:.whitespacesAndNewlines)
            // Draft confirmation only enters the spatial controller.
            if case .route(let plan)?=ArmRequest.recognize(s) {_=execute(plan);return}
            let english=s.unicodeScalars.allSatisfy{$0.value<128}
            let text=SpatialIntent.claims(s) ? s:((english ? "Air path ":"空间动作 ")+s)
            switch SpatialIntent.parse(text) {
            case .success(let plan):_=execute(plan)
            case .failure(let error):notice(english ? error.messageEN:error.messageZH)
            }
        }
    }
    func notice(_ message:String){
        state.notice=message
        if !state.phase.busy {state.phase = .failed}
        publish()
    }

    @discardableResult func startTraining(after:((Bool)->Void)?=nil)->Bool {
        guard !learning,active==nil,app.pathStudio.motion==nil,app.starCoach.flight==nil,!app.pet.busy,!app.pet.drag else{return false}
        let ticket=ArmStudyTicket(),revision=app.revision
        let seed=app.pet.testing ? UInt64(65537+lessonIndex):UInt64.random(in:1...UInt64.max)
        lessonIndex+=1
        training=ticket;stopped=false
        state.phase = .practicing;state.progress=0;state.routeTitle="肩与肘的试动"
        state.planned=[];state.measured=[];state.pathLeft=nil;state.trialCount=0;state.errorMM=nil
        state.notice="我在另一副骨架上试动左臂，再用两只手检查没练过的位置。"
        publish()
        ArmStudyData.explore(seed:seed,ticket:ticket,progress:{[weak self] n in
            guard let self,self.training === ticket else{return}
            self.state.trialCount=n
            self.state.progress=Float(n)/Float(ArmStudyData.steps)
            self.publish()
        },finish:{ [weak self] result in
            guard let self,self.training === ticket else{return}
            if self.app.revision != revision {self.stopTraining();return}
            self.training=nil;self.state.progress=nil
            guard let data=result,data.usable else {
                self.state.trialCount=self.calibration?.trials ?? 0
                self.notice("两手自检没有通过，未替换原来的模型。")
                after?(false);return
            }
            self.calibration=data;self.reflex=ArmReflex();self.completed=0;self.lastUpdates=0;self.lastRoute=nil
            self.lastExercise=now()
            self.state.saved=false;self.state.learned=true;self.state.phase = .ready
            self.state.errorMM=data.guidedMM;self.state.trialCount=data.trials
            self.state.routeTitle="两手自检"
            self.state.notice=String(format:"我用左臂试了 %d 次，再用双手检查 %d 个位置。初次估计偏 %.1f 毫米，修正后 %.2f 毫米。",data.trials,data.checks,data.initialMM,data.guidedMM)
            self.publish();after?(true)
        })
        return true
    }

    /// The instruction identifies only geometry, not a motion clip or an
    /// order of joint rotations. Direction words follow the chosen viewpoint.
    private func path(_ plan:SpatialIntent.Plan)->ArmRoute{
        ArmRoute(left:plan.hand == .left,duration:plan.duration,sample:{ t in
            let p=plan.sample(t);return V(p.x,p.y,p.z)
        },source:"空间指令",attempted:1,usedCortex:false,usedFly:false,sector:nil)
    }
    @discardableResult func execute(_ plan:SpatialIntent.Plan)->Bool {
        launch(path(plan),independent:false)
    }
    @discardableResult func invent(left:Bool,independent:Bool=false)->Bool {
        guard !learning,let model=calibration?.model,active==nil,readyToPerform else{
            if !independent {notice(hasWeights ? "需要全身站好、双手空闲。":"先点「从头试练」。")}
            return false
        }
        let pet=app.pet!,brain=pet.cortex,fly=pet.fly
        let seed=pet.testing ? UInt64(926731+completed):UInt64.random(in:1...UInt64.max)
        let rates=brain.available ? brain.last.rates:[]
        let heading=fly.available ? fly.gaze:nil
        guard let candidate=ArmRoute.propose(left:left,seed:seed,regional:rates,fly:heading,map:model,reflex:reflex) else{
            if !independent {notice("这次没有找到整条都能到达的路线。")}
            return false
        }
        return launch(candidate,independent:independent)
    }
    private func launch(_ route:ArmRoute,independent:Bool)->Bool{
        guard !learning,let model=calibration?.model,active==nil,readyToPerform else{
            if !independent {notice(hasWeights ? "需要全身站好、双手空闲。":"请先试练。")}
            return false
        }
        let pet=app.pet!
        guard let program=ArmPerformance(route,avatar:pet.body,ink:pet.reach.ink,map:model,reflex:reflex) else{
            if !independent {notice("够不到路线起点。请把距离缩短一些。")}
            return false
        }
        app.strokes.cancelCamera();app.objectStudy.abortForMovement()
        app.rewards.interrupt();app.pairs.interrupt()
        app.choices.cancel()
        if !independent {
            app.mind?.dismissInvitation();app.mind?.stopPresentation()
            app.mind?.motionPrediction.interrupt();app.signals.reset()
            app.context.reset();app.taste.reset();app.lastDemonstration=nil
        }
        pet.halt();pet.nap=false
        if !independent {app.revision+=1;app.lastCommandAt=now();pet.cortex.engage()}
        if !pet.testing && !pet.panel.isVisible {pet.home()}
        active=program;lastRoute=route;isIndependent=independent;lastUpdates=0;stopped=false
        state.phase = .performing;state.errorMM=nil;state.routeTitle=route.source
        state.planned=route.preview;state.measured=[];state.pathLeft=route.left;state.progress=0
        state.notice=route.attempted>1 ? "我在八条路线里选了一条值得练的。粉色是计划，薄荷色是实际指尖。":""
        program.onMeasure={ [weak self] motion in
            guard let self,self.active === motion else{return}
            self.state.errorMM=motion.errorMM;self.state.progress=motion.progress
            if self.visible || self.app.pet.testing {
                self.state.measured=motion.normalized;self.publish()
            }
        }
        program.onFinish={ [weak self] motion in self?.settle(motion) }
        pet.reach.followLearned(program);lastExercise=now();publish()
        return true
    }
    private func settle(_ run:ArmPerformance) {
        guard active === run else{return}
        let independent=isIndependent
        active=nil;isIndependent=false;state.progress=nil
        state.errorMM=run.errorMM;state.measured=run.normalized
        if let model=calibration?.model,run.successful,let rms=run.errorMM,rms<3,run.maxMM<=8 {
            app.experience.record(.reach,independent:independent,success:true,count:run.records.count,error:Double(rms))
            lastUpdates=reflex.remember(run.records,map:model)
            completed+=1;state.saved=false;state.phase = .ready
            state.notice=String(format:"走完了。最大偏差 %.2f 毫米，我用 %d 个实测位置更新了下一次伸手的估计。",run.maxMM,lastUpdates)
        }else {
            stopped=run.aborted;state.phase=run.aborted ? .stopped:.failed
            state.notice=(run.reason.isEmpty ? "这次误差偏大":run.reason)+"。这条路线没有用来学习。"
        }
        publish()
    }
    /// Commit only the measured observations of fully completed paths.
    /// A twin run is a single exercise even though it supplies two sequences.
    @discardableResult func rememberLive(_ sequences:[[ArmReflex.Observation]],rms:Float,peak:Float)->Int {
        guard !learning,active==nil,let model=calibration?.model,rms.isFinite,rms<3,
              peak.isFinite,peak<=8,sequences.count==1 || sequences.count==2,
              sequences.allSatisfy({$0.count>=4}) else{return 0}
        var result=reflex
        var updates=0
        for series in sequences {updates += result.remember(series,map:model)}
        guard updates>0 else{return 0}
        reflex=result;completed+=1;lastUpdates=updates;lastRoute=nil
        lastExercise=now();stopped=false;state.phase = .ready;state.saved=false
        state.measured=[];state.planned=[];state.pathLeft=nil
        state.routeTitle=sequences.count==2 ? "双手现场编舞":"单手现场编舞"
        state.progress=nil;state.errorMM=rms
        state.notice=String(format:"完成编舞。根据 %d 个实际位置调整了下次的伸手估计。",updates)
        publish();return updates
    }
    func canPractice(at t:G)->Bool {
        !engaged && hasWeights && !stopped && t-lastExercise>285 && readyToPerform
    }
    func explain(_ en:Bool)->String {
        guard let data=calibration else{
            if learning {return en ? "I'm comparing shoulder and elbow rotations with where my finger ends up.":"我正在看肩和肘转动后，食指会到哪里。"}
            return en ? "I haven't mapped my reach yet. Tell me to learn to reach.":"我还没学过手臂的空间范围。对我说「学习伸手」就可以开始。"
        }
        if let work=active {
            if work.route.attempted>1 {
                let signals=work.route.usedCortex ?
                    (en ? " My simulated regional activity shaped the curves.":"这些曲线还受当时的模拟脑区活动影响。"):""
                return (en ? "I considered eight routes. I chose one where I have less practice or my first estimate needs correcting.":"我比较了八条路线，优先挑练得少、第一次估计容易偏的方向。")+signals
            }
            return en ? "I started from your directions. I'm adjusting my shoulder and elbow and comparing my fingertip with the target.":"我按你说的方向定目标，一边转肩和屈肘，一边量食指离目标还有多远。"
        }
        if lastRoute != nil,state.phase == .ready,let e=state.errorMM,completed>0 {
            let before=lastRoute?.attempted==8 ?
                (en ? "I compared eight curves and favored places I had less experience with or found harder to predict. ":"我先比较了八条曲线，优先练不熟悉或容易估偏的地方。"):""
            return before+(en ?
                String(format:"My fingertip's RMS error was %.2f mm. I used %d measured points to refine my next reach.",e,lastUpdates):
                String(format:"刚才食指的均方根偏差是 %.2f 毫米。我把 %d 个实测位置用来修正下一次伸手的估计。",e,lastUpdates))
        }
        return en ?
            String(format:"I tried %d poses with my left arm. I then checked %d targets across both hands. The RMS error fell from %.1f to %.2f mm after correction.",data.trials,data.checks,data.initialMM,data.guidedMM):
            String(format:"我用左臂试了 %d 个姿势，再用双手检查 %d 个目标。先估计肩和肘转多少，再按预测的落点修正，均方根偏差从 %.1f 降到 %.2f 毫米。",data.trials,data.checks,data.initialMM,data.guidedMM)
    }
}
