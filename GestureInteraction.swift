import Cocoa

extension Companion {
    var gestureEnvironment:GestureJournal.Environment {
        .init(camera:sight.active,exclusive:playCoach.active || ruleCoach.active || lesson.enabled || objectStudy.visible || objectStudy.busy ||
              signals.teaching || strokes.recording || pet.reach.source == .fingertip)
    }
    private func renderGestureMemory(at t:Double,show:Bool=false){
        guard gestureJournal.enabled else{return}
        let sample=gestureJournal.read(at:t)
        if sample != lastGestureRoomState || show {
            lastGestureRoomState=sample
            gestureMemoryRoom.update(sample)
        }
        if show && !isStartup {
            gestureMemoryRoom.onClear={ [weak self] in self?.clearGestureMemory() }
            gestureMemoryRoom.onEnd={ [weak self] in self?.endGestureMemory() }
            gestureMemoryRoom.show(near:chat.isVisible ? chat.frame:pet.panel.frame)
        }
    }
    private func synchronizeGestureMemory(at t:Double,show:Bool=false){
        let wanted=gestureJournal.enabled
        if wanted != sight.sequenceEnabled {
            sight.sequenceEnabled=wanted
            if wanted {
                duetMind.endReview()
                gestureJournal.confirmed={ [weak self] hand in self?.playCoach.imitate(hand) }
                signals.reset()
                sightPhrase="手势记忆 · 等待一只手"
            } else {
                // Drop the last painted state as well as the model. A UI
                // object living past the study must not retain its history.
                gestureJournal.confirmed=nil;playCoach.stopFollowing()
                lastGestureRoomState=nil
                gestureMemoryRoom.update(gestureJournal.read(at:t))
                gestureMemoryRoom.hide()
                if sight.active {sightPhrase="视觉已开启"}
            }
            updateSenses();rebuild()
        }
        if wanted {renderGestureMemory(at:t,show:show)}
    }
    func clearGestureMemory(){
        guard gestureJournal.enabled else{return}
        let t=Double(now())
        gestureJournal.clear(at:t)
        renderGestureMemory(at:t)
        sightPhrase="手势记忆 · 等待一只手"
        updateSenses()
        status.stringValue="手势顺序和预测已清空，可以重学"
    }
    @objc func endGestureMemory(){
        let t=Double(now())
        let active=gestureJournal.enabled
        gestureJournal.stop(at:t,camera:sight.active)
        synchronizeGestureMemory(at:t)
        if active {status.stringValue=sight.active ? "手势记忆已清空 · 摄像头仍开启":"手势记忆已清空"}
    }
    @objc func startGestureMemory(){
        guard !isStartup else{return}
        if !chat.isVisible {show()}
        guard !pet.busy else{status.stringValue="等当前任务结束再试";return}
        _=handleGestureMemory("记一下我的手势",key:DialogueKey("记一下我的手势"),
                              spoken:false,fast:"",nativeFinal:false)
    }
    func tickGestureMemory(){
        guard gestureJournal.enabled || sight.sequenceEnabled else{return}
        let t=Double(now())
        gestureJournal.tick(gestureEnvironment,at:t)
        synchronizeGestureMemory(at:t)
    }
    /// A fresh gesture sample can train this one short session or drive
    /// an existing hand binding. It can never do both.
    func observeGestureMemory(_ sample:VisionSample)->Bool{
        guard gestureJournal.suppressesReplay else{return false}
        let t=Double(now())
        gestureJournal.tick(gestureEnvironment,at:t)
        let claimed=gestureJournal.observe(sample,at:t)
        synchronizeGestureMemory(at:t)
        return claimed
    }
    @discardableResult func handleGestureMemory(_ raw:String,key:DialogueKey,spoken:Bool,fast:String,nativeFinal:Bool)->Bool {
        guard let request=GestureJournal.Question.read(raw) else{return false}
        let t=Double(now()),env=gestureEnvironment
        let verified=nativeFinal && GestureJournal.Question.read(fast)==request
        let reply=gestureJournal.answer(request,english:key.english,env:env,time:t,spoken:spoken,matched:verified)
        synchronizeGestureMemory(at:t,show:request == .start && (!spoken || verified))
        write(spoken ? "语音":"你",raw)
        write("星芽",reply)
        status.stringValue=gestureJournal.enabled ? "手势记忆 · 本机观察":"手势记忆 · 已关闭"
        if !pet.busy && !pet.testing {
            stopSpeaking()
            pet.cortex.engage()
            say(reply,monitorTurn:spoken)
        }
        return true
    }
}
