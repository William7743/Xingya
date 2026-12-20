import Cocoa
import AVFoundation

extension Companion {
    func setupSenses(){
        let objectFeed=objectStudy.finder
        sight.onObjectFrame={ [weak objectFeed] frame,time,busy in
            objectFeed?.process(frame,at:time,detailBusy:busy) ?? false
        }
        pet.reach.trackingChanged={ [weak self] active in self?.sight.followFingertip=active }
        voice.duplexRoute={ [weak self] in self?.ear.duplex }
        voice.playbackChanged={ [weak self] playing,shared in
            self?.ear.setPlayback(playing,sharedEngine:shared)
        }
        ear.onEnergy={ [weak self] level in
            guard let self,!self.voice.isSpeaking else{return}
            self.pet.sound(level)
        }
        ear.interrupt={ [weak self] in self?.interrupted() }
        ear.continuousState={ [weak self] state in
            guard let self,self.ear.continuous else{return}
            if state=="speech" {
                self.talkingNow=true
                self.autonomousInterruption?()
                self.pet.sound(1)
                self.hearingPhrase="在听你说"
                if self.pendingLine != nil || (self.voice.hasPendingSpeech && !self.voice.isSpeaking) {self.interrupted()}
            }else if state=="interrupting" {self.hearingPhrase="听到插话"}
            else if state=="barge-listening" {self.hearingPhrase="说话中 · 可打断"}
            else if state=="playback-muted" {self.hearingPhrase="说话中 · 暂停识音"}
            else if state=="listening" {
                if self.talkingNow {self.silenceFrom=now()}
                self.talkingNow=false;self.hearingPhrase="连续聆听"
            }
            self.updateSenses()
        }
        sight.onTeachingPreparation={ [weak self] state in
            guard let self else{return}
            if self.lesson.enabled {self.lesson.tick()}
            else if !self.pet.busy && !self.ear.active {self.status.stringValue=state.message}
            self.rebuild()
        }
        sight.onStatus={ [weak self] state in
            guard let self else{return}
            self.objectStudy.setVision(state == .running)
            self.lesson.camera(state)
            if state != .running {
                self.playCoach.cameraLost()
                self.ruleCoach.cameraLost()
                self.endGestureMemory()
                self.strokes.cancelCamera()
                if self.pet.reach.source == .fingertip {self.pet.reach.stop()}
                self.pet.cortex.forgetSight();self.visionSnapshot=nil;self.signals.reset()
            }
            self.sightPhrase=state == .off ? "视觉已关":state.message
            self.updateSenses()
            if state == .denied {self.status.stringValue="系统设置 → 隐私与安全性 → 摄像头"}
            self.rebuild()
        }
        sight.onSample={ [weak self] sample in
            guard let self,self.sight.active,!self.objectStudy.busy else{return}
            self.visionSnapshot=sample
            var description=sample.faceCount>0 ? "面向你":"寻找人脸"
            if let gesture=sample.handGesture { description+=" · "+gesture.message }
            else if let label=sample.sceneLabels.first {description+=" · 可能有"+label.label}
            self.sightPhrase=self.gestureJournal.enabled ? "手势记忆 · "+description:description
            self.updateSenses()
            self.pet.see(sample)
            let claimed=self.ruleCoach.observe(sample) || self.playCoach.observe(sample) || self.observeGestureMemory(sample)
            if self.strokes.recording {self.strokes.visual(sample);return}
            if self.pet.reach.source == .fingertip {
                self.pet.reach.visual(sample,at:now())
                self.sightPhrase=self.pet.reach.description;self.updateSenses()
            }else if !claimed && !self.pet.reach.engaged {self.recognizeSignal(sample)}
        }
        sight.onMotion={ [weak self] x,energy in self?.pet.opticalChange(x,energy) }
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.screensDidSleepNotification,NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(restSensors(_:)),name:name,object:nil)
        }
    }
    @objc func restSensors(_ event:Notification){closeSensors()}
    func updateSenses(){
        guard chat != nil else{return}
        let continuous=ear.active && ear.continuous,camera=sight.enabled
        let paired=camera && continuous
        func style(_ button:NSButton,_ label:String,_ on:Bool,_ primary:Bool=false){
            let bg=on ? rgb(0x3c2942):primary ? rgb(0x8aece3):rgb(0x292c40)
            let fg=on ? rgb(0xffaccb):primary ? rgb(0x142637):rgb(0xdce8ff)
            button.layer?.backgroundColor=bg.cgColor
            button.attributedTitle=NSAttributedString(string:label,attributes:[.foregroundColor:fg,.font:NSFont.systemFont(ofSize:12,weight:.semibold)])
            button.setAccessibilityLabel(label)
        }
        style(faceMode,paired ? "结束":"面对面",paired,true)
        style(cameraKey,camera ? "关闭视觉":"开启视觉",camera)
        style(handsFreeKey,continuous ? "结束对话":"连续对话",continuous)
        mode.isEnabled = !offline && !continuous && !pet.busy
        let permission=offline ? "本机简聊":continuous ? "语音仅聊天":full ? "完全访问 ⇄":"仅聊天 ⇄"
        mode.attributedTitle=NSAttributedString(string:permission,attributes:[.foregroundColor:accent,.font:NSFont.systemFont(ofSize:12,weight:.semibold)])
        style(teachingKey,lesson.enabled ? (lesson.recording ? "结束示范":"取消"):"跟我学",lesson.enabled)
        teachingKey.isEnabled=lesson.enabled || !pet.busy
        let label=lesson.enabled ? "教学中 · "+lesson.line:hearingPhrase+"   ·   "+sightPhrase
        if sensorLine.stringValue != label {sensorLine.stringValue=label}
        sensorLine.toolTip=label
        sensorLine.textColor=sight.active || ear.active ? rgb(0x95e5dc):muted
        if item != nil {
            let icon=continuous ? "waveform.circle.fill":sight.active ? "video.fill":"star.circle.fill"
            if item.button?.image?.accessibilityDescription != icon {
                let image=NSImage(systemSymbolName:icon,accessibilityDescription:icon)
                item.button?.image=image
            }
            item.button?.toolTip="星芽 · "+label
        }
    }
    @objc func toggleFaceMode(){
        if ear.continuous && sight.enabled {closeSensors();return}
        guard !pet.busy else{status.stringValue="请先等待当前任务完成";return}
        if !ear.continuous {startConversation()}
        if !sight.enabled {sight.start()}
        updateSenses();rebuild()
    }
    @objc func toggleVision(){
        if sight.enabled {sight.stop();visionSnapshot=nil;pet.cortex.forgetSight()}
        else {sight.start();pet.bounce()}
        updateSenses();rebuild()
    }
    @objc func toggleContinuous(){
        if ear.continuous {endContinuous()}
        else if !pet.busy {startConversation()}
        else {status.stringValue="请先等待当前任务完成"}
    }
    func startConversation(){
        endTrainingCapture()
        listenGeneration+=1;stopSpeaking();lastHeard="";activeCue="";talkingNow=false
        pet.bounce();pet.cortex.engage()
        voice.prepare();ear.startContinuous()
        if !isStartup {if offline {localChat.warm()}else{talk.prepare()}}
        silenceFrom=now();updateSenses();rebuild()
    }
    func endContinuous(){
        listenGeneration+=1
        if voiceRequest && pet.busy {cancelConversation(notice:false)}
        if !pet.busy {talk.close()}
        stopSpeaking();talkingNow=false;ear.stop()
        indicateMic("麦克风已关闭");updateSenses();rebuild()
    }
    @objc func closeSensors(){
        playCoach.interrupt();duetMind.endReview()
        endGestureMemory()
        rewards.interrupt();pairs.interrupt();strokes.cancelCamera()
        objectStudy.close()
        if offline {
            if pet.busy {cancelConversation(notice:false)}
            localChat.stop(clear:true)
        }
        mind?.interruptComposition();choices.cancel();signals.reset()
        if lesson.enabled {lesson.stop()}
        if ear.continuous {endContinuous()}else{listenGeneration+=1;ear.stop()}
        if sight.enabled {sight.stop()}
        visionSnapshot=nil;pet.cortex.forgetSight();pet.cortex.forgetPrediction();talkingNow=false
        indicateMic(pet.busy ? status.stringValue:"麦克风和摄像头已关闭")
        rebuild()
    }
    func interrupted(){
        autonomousInterruption?()
        let hadOutput=voice.hasPendingSpeech || pendingLine != nil
        interruption=now()
        if voiceRequest && pet.busy {cancelConversation(notice:false)}
        stopSpeaking();ear.setPlayback(false)
        if hadOutput {dialogueTurn?(false)}
        pet.sound(1);status.stringValue="我停下了，你说。"
    }
    func cancelConversation(notice:Bool){
        guard pet.busy else{return}
        if pathStudio.authoring {pathStudio.stop();return}
        talk.close();localChat.stop(clear:false);brain.cancel();voiceRequest=false;planning=false;blockMotion=false
        busy(false);stopSpeaking()
        if notice {write("提示","已发出停止请求。已完成的操作会保留。")}
    }
    func stopSpeaking(){spokenGeneration+=1;pendingLine=nil;voice.stop()}
    func say(_ text:String,monitorTurn:Bool){
        guard !voice.muted else{return}
        if monitorTurn && ear.continuous {
            replyAvailable=now();pendingLine=text;advanceDialogue()
        }else{voice.speak(text)}
    }
    func speechReadiness(_ reply:Bool)->Float{
        let brain=pet.cortex,d=brain.drive,face=brain.sense
        let t=now()
        return policy.readiness(social:d.affinity,speech:d.speech,hold:d.hold,retreat:d.retreat,
                                silence:Float(max(0,t-silenceFrom)),mouth:face.mouth,face:face.face,
                                active:talkingNow,playing:voice.hasPendingSpeech,reply:reply,
                                sinceInterruption:Float(max(0,t-interruption)))
    }
    func advanceDialogue(){
        guard let line=pendingLine else{return}
        guard ear.continuous else{pendingLine=nil;return}
        let t=now()
        if t-replyAvailable>10 {pendingLine=nil;return}
        guard !talkingNow,!voice.hasPendingSpeech,t-silenceFrom>0.12 else{return}
        let threshold=speechReadiness(true)
        guard threshold>=TurnPolicy.replyThreshold || (t-replyAvailable>1.15 && t-silenceFrom>0.60 && t-pet.cortex.heardAt>0.35) else{return}
        pendingLine=nil;voice.speak(line)
    }

    @objc func showCortex(){
        bones.hide();goalPanel.hide();pet.fly.monitor.hide()
        if chat.isVisible {toggleChat()}
        preparePanel();pet.cortex.show(near:pet.panel.frame)
    }
    @objc func showCells(){
        guard !pet.testing else{return}
        bones.hide();goalPanel.hide();pet.fly.monitor.hide()
        if !pet.panel.isVisible {pet.home()}
        if pet.nap {pet.bounce()}
        let anchor=chat.isVisible ? pet.panel.frame.union(chat.frame):pet.panel.frame
        pet.cortex.show(near:anchor,cell:true)
    }
    @objc func cellModel(_ sender:NSMenuItem){
        pet.cortex.setCompartments(sender.tag==1)
    }
    @objc func toggleCortex(){pet.cortex.toggle();rebuild()}
    @objc func neuralScale(_ sender:NSMenuItem){
        guard pet.cortex.requested != sender.tag else{return}
        pet.cortex.select(sender.tag);rebuild()
    }
    @objc func showInitiative(){
        bones.hide();pet.cortex.panel.hide();pet.fly.monitor.hide()
        if chat.isVisible {toggleChat()}
        preparePanel();mind?.present();goalPanel.show(near:pet.panel.frame)
    }
    private func preparePanel(){
        if !pet.panel.isVisible {pet.home()}
        if pet.nap {pet.bounce()}
        if pet.live==nil {pet.goal=nil;pet.velocity=0}
        if let area=pet.panel.screen?.visibleFrame {
            let box=pet.panel.frame,left=box.minX-area.minX,right=area.maxX-box.maxX
            if max(left,right)<468 && area.width>=box.width+468 {
                let x=left>right ? area.minX+468:area.maxX-468-box.width
                pet.panel.setFrameOrigin(P(x:x,y:box.minY))
            }
        }
        pet.nextWalk=now()+9
    }
    func receiveVoice(_ words:String,_ fast:String,nativeFinal:Bool){
        let text=words.trimmingCharacters(in:.whitespacesAndNewlines)
        talkingNow=false;silenceFrom=now()-0.24
        if pathStudio.engaged && (PathInstruction.isStop(text) || PathInstruction.isStop(fast)) {
            pathStudio.stop(gently:true);return
        }
        guard !text.isEmpty else{return}
        if pet.busy {
            if voiceRequest {cancelConversation(notice:false)}
            else {status.stringValue="电脑任务还在进行，语音未执行";return}
        }
        activeCue="";lastHeard=text
        // Suppress a lone uncertain filler on an otherwise silent input.
        if fast.isEmpty && ["嗯","呃","uh","um"].contains(DialogueKey(text).words) && mind?.hasInvitation != true {return}
        _=acceptWords(text,fromEar:true,fast:fast,nativeFinal:nativeFinal)
    }
    // A voice turn may only chat or submit a bounded animation score. It must
    // never inherit the desktop's typed full-access mode or execute computer work.
    @discardableResult func acceptWords(_ text:String,fromEar:Bool,fast:String,nativeFinal:Bool=false)->Bool{
        guard !text.isEmpty else{return false}
        if duetMind.interceptReview(text,spoken:fromEar,fast:fast){return true}
        let explicit = !fromEar && (text.hasPrefix("!") || text.hasPrefix("！"))
        let denyVoice=fromEar && (SpokenCue.veto(text) || SpokenCue.veto(fast) ||
            SpokenGrammar.blocksConversation(text) || SpokenGrammar.blocksConversation(fast) ||
            SpokenGrammar.explicitConflict(text,fast))
        let key=DialogueKey(text)
        lastLocaleEnglish=key.english
        if !explicit && answerCells(text,spoken:fromEar,fast:fast,nativeFinal:nativeFinal){return true}
        if !explicit && foresight.answer(text,spoken:fromEar,fast:fast,nativeFinal:nativeFinal){return true}
        if !explicit && considerRules(text,spoken:fromEar,fast:fast,final:nativeFinal){return true}
        if !explicit && considerPlay(text,spoken:fromEar,quick:fast,nativeFinal:nativeFinal){return true}
        if !explicit && handleGestureMemory(text,key:key,spoken:fromEar,fast:fast,nativeFinal:nativeFinal){return true}
        if !explicit && duetMind.discussReview(text,en:key.english,spoken:fromEar,other:fast,final:nativeFinal){return true}
        if !explicit && duetMind.handle(text,key:key,spoken:fromEar,other:fast,nativeFinal:nativeFinal,veto:denyVoice){return true}
        if pathStudio.consider(text,key:key,spoken:fromEar,other:fast,nativeFinal:nativeFinal,veto:denyVoice){return true}
        if !explicit && considerStarMission(text,key:key,spoken:fromEar,fast:fast,nativeFinal:nativeFinal,veto:denyVoice) {return true}
        if !explicit && considerArmLesson(text,key:key,spoken:fromEar,fast:fast,nativeFinal:nativeFinal,veto:denyVoice) {return true}
        if !explicit && handleReward(text,key:key,spoken:fromEar,fast:fast,veto:denyVoice,nativeFinal:nativeFinal){return true}
        rewards.interrupt();pairs.interrupt()
        if explicit || key.endsListening || key.stopVoice {choices.cancel()}
        if !explicit {
            if ["关掉摄像头","关闭摄像头","关闭视觉","stop the camera","turn off the camera","stop vision"].contains(key.words) {
                if sight.enabled {toggleVision()}
                write("星芽",key.english ? "My camera is off.":"摄像头已关闭。");return true
            }
            if ["关闭摄像头和麦克风","关闭麦克风和摄像头","结束面对面","关闭面对面","stop face to face","turn off the camera and microphone"].contains(key.words) {
                closeSensors();write("星芽",key.english ? "Camera and microphone off.":"摄像头和麦克风已关闭。");return true
            }
            if key.endsListening && ear.active {
                write("语音",text);endContinuous();return true
            }
            if key.stopVoice {stopSpeaking();dialogueTurn?(false);write("动作",text);return true}
            if answerSensoryQuestion(text,key:key,spoken:fromEar){return true}
            if fromEar && (SpokenGrammar.correctsHand(text) || SpokenGrammar.correctsHand(fast)){
                stopSpeaking();choices.cancel();mind?.dismissInvitation()
                let prompt=key.english ? "Which hand? Say the whole action again with just one side.":"刚才左右手都听到了。请只说一侧，把动作再说一遍。"
                write("语音",text);write("星芽",prompt);status.stringValue="等待确认左右手"
                if !pet.busy {say(prompt,monitorTurn:true)}
                return true
            }
            if handleStrokeLesson(text,key:key,spoken:fromEar,fast:fast,veto:denyVoice){return true}
            if handleStar(text,key:key,spoken:fromEar,fast:fast,veto:denyVoice){return true}
            if considerReach(text,key:key,spoken:fromEar,fast:fast,veto:denyVoice){return true}
            if discussPrediction(text,key,spoken:fromEar,fast:fast,veto:denyVoice){return true}
            if !pet.busy && considerMotion(text,key:key,voice:fromEar,fast:fast,veto:denyVoice) {return true}
            if !pet.busy,let result=movementCoaching(key,spoken:fromEar,fast:fast) ?? libraryTurn(text,fast:fast,key:key,voice:fromEar){
                stopSpeaking();userIntent?(text);write(fromEar ? "语音":"你",text);write("星芽",result)
                status.stringValue="本机动作库";say(result,monitorTurn:fromEar);return true
            }
            let spoken=fromEar ? SpokenCue(text,fast):nil
            let direct=fromEar ? spoken?.cue:Cue(text)
            let follow=direct==nil && !denyVoice ? context.continuation(text):nil
            if let code=direct?.code ?? follow {
                stopSpeaking();activeCue="";userIntent?(text)
                let corrected=spoken?.text ?? text
                _=performLocal(code,words:corrected,followup:direct==nil)
                write(fromEar ? "语音动作":"动作",corrected.lowercased()==text.lowercased() ? text:text+"  →  "+corrected)
                status.stringValue=fromEar ? "已执行 · 继续说就好":"本机动作 · 可以接着说「慢一点」"
                return true
            }
        }
        guard !pet.busy else{return false}
        stopSpeaking();pet.cortex.engage();userIntent?(text)
        if !explicit,let report=duetMind.readOnly(text,en:key.english,spoken:fromEar,fast:fast,nativeFinal:nativeFinal) {
            duetMind.presentReview(report,question:text,spoken:fromEar)
            return true
        }
        if !explicit,let local=lesson.reply(key) ?? goalPrompt?(text) ?? localReply(key) {
            write(fromEar ? "语音":"你",text);write("星芽",local)
            pet.bounce();status.stringValue=fromEar ? "连续对话 · 在听":"本地回答"
            say(local,monitorTurn:fromEar);return true
        }
        if fromEar && !explicit && !fast.isEmpty && !SpokenCue.veto(text) && !SpokenCue.veto(fast) {
            if SpokenGrammar.inconsistentCounts(text,fast) {
                mind?.dismissInvitation()
                let line=key.english ? "I missed the number. Say the whole movement again, including how many times.":"次数我没听准。请把动作和次数一起再说一遍。"
                write("语音",text);write("星芽",line);status.stringValue="需要确认次数"
                say(line,monitorTurn:true);return true
            }
            if let clarify=clarifier.suggest(text,fast){
                let items=clarify.candidates.compactMap{MotionOption(local:$0,zh:$0,en:$0)}
                if !items.isEmpty && items.count==clarify.candidates.count{
                    mind?.dismissInvitation()
                    let line=choices.offer(items,english:key.english,revision:revision)
                    write("语音",text);write("星芽",line)
                    status.stringValue="语音动作 · 等你确认";say(line,monitorTurn:true);return true
                }
            }
        }
        if offline {return respondLocally(text,key:key,spoken:fromEar,explicit:explicit)}
        guard !isStartup else{return false}
        if lesson.enabled {lesson.stop()}
        planning=explicit || (!denyVoice && MotionContext.likelyMotion(text))
        if !planning && !key.aboutAction {context.reset()}
        blockMotion=denyVoice
        sentRevision=revision;voiceRequest=fromEar
        write(fromEar ? "语音":"你",text)
        pet.bounce();busy(true);began=now();lastUpdate=began
        let actionText=explicit ? String(text.dropFirst()):text
        let actionPrompt="请按大意编排这一条角色动作指令。若身体确实做不到，说明最近的安全近似。最近已执行动作供指代理解。"+context.summary+"\n本次要求 "+actionText
        let useTools = !fromEar && !ear.continuous && !planning && full
        if !planning && !useTools {
            talk.ask(text,body:brain.bodyState(),history:brain.history){ [weak self] result in
                guard let self,self.pet.busy else{return}
                switch result {
                case .text(let response):self.brain.finishDialogue(response,for:text)
                case .unavailable:
                    // No user turn went into the server. Safe one-shot fallback.
                    self.brain.send(text,false)
                case .failed:
                    let line=key.english ? "That reply was interrupted. Please try again.":"本次对话连接中断，请再说一遍。"
                    self.brain.finish(line,false)
                }
            }
        }else{
            if useTools {talk.close()}
            brain.send(planning ? actionPrompt:text,useTools,sol:planning && useSol)
        }
        return true
    }
    private func localReply(_ key:DialogueKey)->String?{
        switch key.words {
        case "你好","你好星芽","星芽你好":return "你好。"
        case "hello","hi","hello xingya","hey xingya":return "Hello."
        case "在吗","你在吗","星芽":return "我在。"
        case "are you there","xingya":return "I'm here."
        case "早上好":return "早上好。"
        case "good morning":return "Good morning."
        case "晚安":return "晚安。"
        case "good night":return "Good night."
        default:return nil
        }
    }
}

struct DialogueKey {
    let words:String,english:Bool
    init(_ text:String){
        let str=text.trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters)).lowercased()
        english=str.range(of:#"\p{Han}"#,options:.regularExpression)==nil && str.range(of:"[a-z]",options:.regularExpression) != nil
        words=english ? str:str.replacingOccurrences(of:" ",with:"")
    }
    var stopVoice:Bool {["别说了","先别说了","停止朗读","暂停朗读","停一下朗读","stop talking","stop speaking","stop reading","be quiet"].contains(words)}
    var endsListening:Bool {["关闭麦克风","关闭连续对话","停止聆听","结束连续对话","stop listening","turn off the microphone","end voice chat"].contains(words)}
    var aboutAction:Bool {["动作","刚才","手","上一","脚","腿","again","that motion","last move","your arm","the other"].contains{words.contains($0)}}
}
