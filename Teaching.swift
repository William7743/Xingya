import Cocoa

/// One explicitly requested, cancellable upper-body lesson. The camera is
/// returned to its prior state before replay. No raw observations are saved.
final class ArmLesson {
    private unowned let app:Companion
    let memory:DemonstrationMemory
    private let observing=UpperBodyImitationSession()
    private(set) var enabled=false
    private var openedCamera=false
    private var began:G = -100,firstFrame:G = -100,readyAt:G = -100,recordingAt:G = -100
    private var label="",lastPaint:G = -100
    private(set) var line=""
    var recording:Bool {observing.state == .recording}
    init(_ app:Companion,file:URL?=nil){
        self.app=app
        memory=DemonstrationMemory(file:file ?? MotorLearning.folder.appendingPathComponent("arm-lesson.json"))
    }
    private func status(_ text:String,force:Bool=false){
        line=text
        if (now()-lastPaint>0.14 || force) && label != line {
            lastPaint=now();label=line;app.updateSenses();app.status.stringValue=line
        }
    }
    private func canStart()->Bool {
        let p=app.pet!
        return !p.rest.engaged && !p.sword.engaged && !p.busy && !p.examining && !p.nap && !p.drag
    }
    func start(){
        guard !enabled else{return}
        guard canStart() else{app.status.stringValue="请先让星芽站好、收剑并结束当前任务";return}
        let p=app.pet!
        app.signals.reset();p.halt();app.stopSpeaking();app.revision+=1;app.lastCommandAt=now();app.context.reset()
        enabled=true;openedCamera = !app.sight.enabled
        began=now();firstFrame = -100;readyAt = -100;recordingAt = -100
        app.objectStudy.abortForMovement()
        app.visionSnapshot=nil;p.cortex.forgetSight()
        status("正在准备人体识别，首次载入可能需要几十秒",force:true)
        app.sight.onTeachingFrame={ [weak self] frame in self?.observe(frame) }
        if openedCamera {app.sight.start()}
        app.updateSenses();app.rebuild()
    }
    func camera(_ state:VisionSense.Status){
        guard enabled else{return}
        switch state {
        case .requestingPermission:status("请在系统提示中允许星芽使用摄像头",force:true)
        case .running:status("请退后一步，让双肩、双肘和手腕进入画面",force:true)
        case .starting:break
        default:stop(state.message)
        }
    }
    func tick(){
        guard enabled else{return}
        let t=now()
        if t-began>90 || (firstFrame>0 && t-firstFrame>30) {stop("示范已超时，未保留此次片段");return}
        observing.expire(at:Double(t))
        if case .interrupted(let why)=observing.state {stop(why+"，本次未保存");return}
        if firstFrame<0 && app.sight.teachingPrewarmEnabled {
            let state=app.sight.teachingPreparationState
            switch state {
            case .preparing,.waiting,.cancelling:status(state.message);return
            case .failed:stop(state.message);return
            default:break
            }
        }
        if recording && t-recordingAt>=4.20 {finish();return}
        if readyAt>0 && t<readyAt {status("请面向镜头，"+String(max(1,Int(ceil(readyAt-t))))+" 秒后开始");return}
        if recording {
            status("正在学你的双臂动作，还剩 "+String(format:"%.1f",max(0,4.20-(t-recordingAt)))+" 秒")
        }else if firstFrame>0 {status(observing.issue ?? "请让双肩、肘和手腕保持在画面内")}
    }
    private func observe(_ frame:ImitationObservationFrame){
        guard enabled && app.sight.active else{return}
        if firstFrame<0 {
            firstFrame=now();readyAt=firstFrame+2.80
            observing.start(mapping:.anatomical,at:Double(readyAt))
        }
        guard frame.timestamp>=Double(readyAt) else{return}
        if let pose=observing.ingest(frame) {
            guard ArmDemonstration.valid(pose,app.pet.body) else{stop("双臂目标超出范围，未保存。请放慢动作再试。");return}
            if recordingAt<0 {recordingAt=now();app.updateSenses()}
            app.pet.arms.follow(pose,now())
        }
        if case .interrupted(let why)=observing.state {stop(why+"，本次未保存");return}
        if observing.state == .completed {finish();return}
        tick()
    }
    func stop(_ message:String="已取消示范"){
        guard enabled else{return}
        enabled=false;app.sight.onTeachingFrame=nil
        observing.cancel();app.pet.arms.relax();app.lastCommandAt=now()
        if openedCamera {openedCamera=false;app.sight.stop()}
        app.updateSenses();app.rebuild();app.status.stringValue=message
        label="";line=""
    }
    func finish(){
        guard enabled else{return}
        observing.expire(at:Double(now()))
        guard let result=observing.finish(),ArmDemonstration.valid(result,app.pet.body),memory.receive(result) else{
            stop("没能连续看清双臂。请让肩、肘、腕全部入镜再试。");return
        }
        stop("已学到一段示范，正在回放")
        app.write("星芽","刚才的双臂动作我学到了 "+String(format:"%.1f",result.duration)+" 秒。可以说「镜像回放」。说「记住这段示范」可在本机保存动作，替换上次保存的版本。")
        _=replay()
    }
    @discardableResult func replay(mirrored:Bool=false,clip custom:ImitationClip?=nil)->Bool{
        guard !enabled,let clip=custom ?? memory.current,canStart() else{return false}
        let p=app.pet!
        p.halt()
        guard p.arms.play(mirrored ? clip.mirrored:clip,on:p.body,at:now()) else{return false}
        app.lastCommandAt=now();app.revision+=1;app.context.reset();app.lastDemonstration=mirrored ? clip.mirrored:clip;p.nextWalk=now()+G(clip.duration)+8
        return true
    }
    func reply(_ key:DialogueKey)->String?{
        let en=key.english
        switch key.words {
        case "跟我学","模仿我","学我的动作","看我做一次","copy me","watch my arms","learn from me":
            guard app.sight.active else{return en ? "Tap the teaching button to start the camera.":"请点上方的「跟我学」开启摄像头。"}
            start()
            if !enabled {return en ? "I need to stand still before we start.":"请先让我站好，收起剑。"}
            return en ? "Keep your shoulders, elbows and wrists in view.":"请让肩膀、手肘和手腕都出现在画面里。"
        case "停止示范","结束示范","finish the lesson":
            if enabled {finish()}
            return en ? "Okay.":"好。"
        case "取消示范","别学了","cancel the lesson":
            stop();return en ? "Okay.":"好。"
        case "回放示范","回放刚学的动作","做一下我教你的动作","做我教你的动作","镜像回放","反过来做一遍","replay my move","mirror my move","show me what i taught you":
            let mirror=key.words=="镜像回放" || key.words=="反过来做一遍" || key.words=="mirror my move"
            if replay(mirrored:mirror){return en ? "Let me try.":"我试试。"}
            if memory.current==nil {return en ? "Please show me a move first.":"还没有示范。点「跟我学」教我一个动作。"}
            return en ? "I need to stand still before we start.":"请先结束示范，让我站好并收剑。"
        case "记住这段示范","记住这个示范","保存示范","save my demonstration","remember my move":
            guard memory.current != nil else{return en ? "I don't have a demonstration yet.":"还没有可保存的动作示范。"}
            if memory.save(){return en ? "I saved the arm movements locally.":"我把这段双臂动作记在本机了。"}
            return en ? "I couldn't save it.":"没有保存成功。"
        default:return nil
        }
    }
}
extension Companion {
    @objc func prepareLesson(){
        guard !lesson.enabled,!sight.enabled else{
            if !chat.isVisible {show()}
            status.stringValue="请先关闭视觉，再提前准备"
            return
        }
        if !chat.isVisible {show()}
        if !sight.teachingPrewarmEnabled {sight.teachingPrewarmEnabled=true}
        _=sight.prepareTeachingModel()
        status.stringValue=sight.teachingPreparationState.message
        rebuild()
    }
    @objc func stopPreparing(){
        guard !lesson.enabled else{return}
        sight.teachingPrewarmEnabled=false
        status.stringValue="已停止提前准备";rebuild()
    }
    @objc func toggleTeaching(){
        if lesson.enabled {
            if lesson.recording {lesson.finish()}else{lesson.stop()}
        }else{lesson.start()}
    }
    @objc func replayLesson(){
        if !lesson.replay(){status.stringValue="请先让我站好、收剑，再教我一段示范"}
    }
    @objc func mirrorLesson(){
        if !lesson.replay(mirrored:true){status.stringValue="请先让我站好、收剑，再教我一段示范"}
    }
    @objc func rememberLesson(){
        let text=lesson.memory.save() ? "已将双臂动作保存在本机":"未能保存示范"
        status.stringValue=text;rebuild()
    }
    @objc func forgetLesson(){
        let confirm=NSAlert()
        confirm.messageText="忘记这段双臂示范？"
        confirm.informativeText="本机保存的示范和本次临时示范都会清除。"
        confirm.addButton(withTitle:"取消");confirm.addButton(withTitle:"忘记")
        guard confirm.runModal() == .alertSecondButtonReturn else{return}
        pet.arms.stop();lastDemonstration=nil;status.stringValue=lesson.memory.forget() ? "已忘记双臂示范":"本机文件未能移除";rebuild()
    }
}
