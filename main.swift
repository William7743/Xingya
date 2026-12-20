import Cocoa
class ChatPanel:NSPanel {var cancel:(()->Void)?;override var canBecomeKey:Bool{true};override func cancelOperation(_ sender:Any?){cancel?();orderOut(nil)}}
final class Companion:NSObject,NSApplicationDelegate {
    var pet:Pet!
    var mind:AutonomousMind?
    var starExplanation:String?
    let sequence=MovementSequence()
    let localChat=LocalConversation()
    var offline=false
    weak var modelLabel:NSTextField?
    lazy var choices=MotionChoices(file:demonstrationFile?.deletingLastPathComponent().appendingPathComponent("Language/phrases-v2.json") ?? (isStartup ? nil:MotorLearning.folder.appendingPathComponent("Language/phrases-v2.json")))
    lazy var clarifier=VoiceClarifier()
    lazy var taste=MovementTaste(file:demonstrationFile?.deletingLastPathComponent().appendingPathComponent("motion-style.json") ?? (isStartup ? FileManager.default.temporaryDirectory.appendingPathComponent("xingya-taste-"+UUID().uuidString):MotorLearning.folder.appendingPathComponent("motion-style.json")))
    let signals=HandSignals()
    lazy var playCoach=PlayCoach(self)
    lazy var ruleCoach=RuleCoach(self)
    lazy var foresight=ForesightCoach(self)
    let gestureJournal=GestureJournal()
    lazy var gestureMemoryRoom=GestureMemoryRoom()
    var lastGestureRoomState:GestureSequence.Snapshot?
    let teachingKey=NSButton()
    var lastDemonstration:ImitationClip?
    lazy var repertoire=Repertoire(file:demonstrationFile?.deletingLastPathComponent().appendingPathComponent("named-v1.json") ?? (isStartup ? FileManager.default.temporaryDirectory.appendingPathComponent("xingya-nostore-"+UUID().uuidString):MotorLearning.folder.appendingPathComponent("named-v1.json")))
    var demonstrationFile:URL?
    lazy var lesson=ArmLesson(self,file:demonstrationFile ?? (isStartup ? FileManager.default.temporaryDirectory.appendingPathComponent("xingya-nostore-"+UUID().uuidString):nil))
    lazy var starCoach=StarCoach(self)
    lazy var pathStudio=PathStudio(self)
    let experience=ExperienceTrail()
    lazy var duetMind=DuetMind(self,file:demonstrationFile?.deletingLastPathComponent().appendingPathComponent("Duet/feedback-v1.json") ?? (isStartup ? nil:MotorLearning.folder.appendingPathComponent("Duet/feedback-v1.json")))
    lazy var armLesson=ArmLearning(self,file:demonstrationFile?.deletingLastPathComponent().appendingPathComponent("Arm/arm-v1.json") ?? (isStartup ? nil:MotorLearning.folder.appendingPathComponent("Arm/arm-v1.json")))
    lazy var rewards=RewardLesson(self)
    lazy var pairs=RewardLesson(self,paired:true)
    lazy var strokes=StrokeStudio(host:self,file:demonstrationFile?.deletingLastPathComponent().appendingPathComponent("Traces/strokes-v1.json") ?? (isStartup ? nil:MotorLearning.folder.appendingPathComponent("Traces/strokes-v1.json")))
    lazy var objectStudy=ObjectStudy(host:self,file:demonstrationFile?.deletingLastPathComponent().appendingPathComponent("Objects/categories-v1.json") ?? (isStartup ? nil:MotorLearning.folder.appendingPathComponent("Objects/categories-v1.json")))
    let bones=BonePanel()
    let relay=MotionRelay(),context=MotionContext()
    let sight=VisionSense(),faceMode=NSButton(),cameraKey=NSButton(),handsFreeKey=NSButton()
    let sensorLine=NSTextField(labelWithString:"")
    var visionSnapshot:VisionSample?
    var talkingNow=false,voiceRequest=false,wordMotionVeto=false
    var silenceFrom:G = -100,interruption:G = -100
    var pendingLine:String?,replyAvailable:G = -100,spokenGeneration=0
    var lastLocaleEnglish=false
    var sightPhrase="视觉已关",hearingPhrase="按键听写"
    var thoughtSummary:()->String={""}
    var observeSkill:((String)->Void)?
    var goalPanel=InitiativePanel()
    var goalPrompt:((String)->String?)?
    var userIntent:((String)->Void)?
    var contribution:((String)->String?)?
    var dialogueTurn:((Bool)->Void)?
    var autonomousInterruption:(()->Void)?
    var skillReplay:((String)->String?)?
    var autonomousTick:(()->Void)?
    var appLeaving:(()->Void)?
    var lastCommandAt:G = -50
    let policy=TurnPolicy()
    var isStartup=false
    var blockMotion=false
    func acceptMotion(_ code:String,exact:Bool=false,coaching:Bool=false)->Bool{
        guard let pet=pet else{return false}
        if lesson.enabled {lesson.stop()}
        if !coaching {taste.reset()}
        if code=="stop" {freeze();return true}
        guard Score(code) != nil else{return false}
        if !coaching {mind?.motionPrediction.interrupt()}
        choices.cancel()
        if bones.visible {bones.hide()}
        let effective=exact ? code:skillReplay?(code) ?? code
        guard Score(effective) != nil else{return false}
        lastDemonstration=nil;context.remember(effective);pet.cortex.engage()
        revision+=1;lastCommandAt=now()
        pet.play(effective);observeSkill?(effective)
        return true
    }
    var useSol = !UserDefaults.standard.bool(forKey:"astraOnly"),planning=false
    let ear=Listener(),microphone=NSButton()
    var listenGeneration=0
    var lessonVoice:LessonVoice?
    var activeCue="",lastHeard="",prior="",sentRevision=0
    var revision=0 {
        didSet {
            if oldValue != revision {
                if pet != nil {playCoach.interrupt()}
                rewards.interrupt();pairs.interrupt()
                if pet != nil && pathStudio.state.canRate {pathStudio.refreshRating()}
            }
        }
    }
    func indicateMic(_ text:String){
        let desc=ear.active ? "结束聆听":"语音动作 · 按一下说话"
        microphone.image=NSImage(systemSymbolName:ear.active ? "stop.circle.fill":"mic.fill",accessibilityDescription:desc)
        microphone.contentTintColor=ear.active ? accent:rgb(0x77f7f0)
        microphone.toolTip=desc
        status.stringValue=text
        if ear.continuous {hearingPhrase=ear.duplex?.echoCancellation==true ? "连续对话":"连续对话中"}
        else {hearingPhrase=ear.active ? "听写中":"按键听写"}
        updateSenses()
    }
    @objc func listen(){
        if lessonVoice != nil {endTrainingCapture();return}
        if ear.continuous {endContinuous();return}
        guard !pet.busy else{return}
        if !ear.active {
            listenGeneration+=1;voice.stop();pet.bounce();activeCue="";lastHeard="";prior=input.stringValue
        }
        ear.toggle()
    }
    func performCue(_ cmd:Cue,words:String=""){
        if cmd.stop {freeze();activeCue="stop";return}
        guard activeCue != cmd.code else{return}
        activeCue=cmd.code;_=performLocal(cmd.code,words:words)
    }
    func listenSetup(){
        setupSenses()
        ear.ratingTurn={ [weak self] in self?.rewards.feedbackAvailable==true || self?.pairs.feedbackAvailable==true }
        ear.update={ [unowned self] text in self.indicateMic(text);self.trainingCaptureUpdate(text)}
        ear.partial={ [unowned self] text in
            if self.lessonVoice != nil {self.pet.sound(0.75);return}
            self.lastHeard=text;self.status.stringValue="听到  "+text
            self.autonomousInterruption?()
            self.pet.sound(0.82)
            if self.pathStudio.engaged && PathInstruction.isStop(text) {
                self.pathStudio.stop(gently:true);self.activeCue="stop";return
            }
            if self.ear.continuous {return}
            guard let match=SpokenCue(text,partial:true) else{return}
            if match.cue.stop {self.performCue(match.cue);return}
            // A partial instruction can still end with “别做” or “actually, don't”.
            // The orienting response has already happened. Commit on final ASR.
        }
        ear.finished={ [unowned self] text,quick,nativeFinal in
            self.listenGeneration+=1
            if self.finishTrainingCapture(text,quick,nativeFinal){return}
            if self.ear.continuous {self.receiveVoice(text,quick,nativeFinal:nativeFinal);return}
            if self.duetMind.interceptReview(text,spoken:true,fast:quick){return}
            if self.answerCells(text,spoken:true,fast:quick,nativeFinal:nativeFinal){return}
            if self.foresight.answer(text,spoken:true,fast:quick,nativeFinal:nativeFinal){return}
            if self.considerRules(text,spoken:true,fast:quick,final:nativeFinal){return}
            if self.considerPlay(text,spoken:true,quick:quick,nativeFinal:nativeFinal) {return}
            if self.handleGestureMemory(text,key:DialogueKey(text),spoken:true,fast:quick,nativeFinal:nativeFinal) {
                self.indicateMic("手势记忆 · 本机");return
            }
            if self.duetMind.discussReview(text,en:DialogueKey(text).english,spoken:true,other:quick,final:nativeFinal) {return}
            if let reply=self.duetMind.readOnly(text,en:DialogueKey(text).english,spoken:true,fast:quick,nativeFinal:nativeFinal) {
                self.lastLocaleEnglish=DialogueKey(text).english
                self.stopSpeaking();self.pet.cortex.engage();self.userIntent?(text)
                self.duetMind.presentReview(reply,question:text,spoken:true);return
            }
            if CreativeLanguage.read(DialogueKey(text).words) != nil ||
                PathInstruction.read(text) != nil || PathInstruction.read(quick) != nil ||
                (self.pathStudio.engaged && (PathInstruction.isStop(text) || PathInstruction.isStop(quick))) {
                _=self.acceptWords(text,fromEar:true,fast:quick,nativeFinal:nativeFinal)
                self.indicateMic("现场编舞 · 本机核对");return
            }
            if self.handleReward(text,key:DialogueKey(text),spoken:true,fast:quick,veto:SpokenCue.veto(text) || SpokenCue.veto(quick),nativeFinal:nativeFinal){
                self.indicateMic("暗号学习 · 本机");return
            }
            if let match=SpokenCue(text,quick) {
                let cmd=match.cue
                if let revised=cmd.score,!self.activeCue.isEmpty,self.activeCue != "stop",self.activeCue != cmd.code && self.pet.live != nil {
                    self.pet.refine(revised);self.context.remember(cmd.code);self.activeCue=cmd.code
                }else if self.activeCue != "stop" {self.performCue(cmd,words:match.text)}
                self.indicateMic("动作  "+match.text)
                self.write("语音动作",match.text)
            } else if !text.isEmpty {
                if !self.activeCue.isEmpty && self.activeCue != "stop"{self.pet.halt()}
                self.input.stringValue=self.prior+text
                self.indicateMic("已转为文字 · 确认后回车发送")
                self.chat.makeFirstResponder(self.input)
            }else {self.indicateMic("没有听清，请再试一次")}
        }
        talk.draft={ [weak self] fragment in
            guard let self,self.pet.busy,!self.planning else{return}
            self.status.stringValue=fragment;self.lastUpdate=now()
        }
        brain.motionPermitted={ [weak self] in
            guard let self else{return false}
            return self.sentRevision==self.revision && !self.blockMotion
        }
        brain.onMotion={ [unowned self] code in
            _ = self.acceptMotion(code)
        }
        pet.canWander={ [unowned self] in !self.playCoach.occupied && !self.foresight.visible && !self.chat.isVisible && !self.ear.active && !self.bones.visible && !self.strokes.visible && !self.rewards.active && !self.pairs.active && !self.armLesson.engaged && !self.pathStudio.engaged && !self.pathStudio.visible && !self.starCoach.engaged && !self.starCoach.visible && !self.objectStudy.visible }
        pet.speaking={ [unowned self] in self.voice.isSpeaking }
        pet.mouth={ [unowned self] in self.voice.speechPose }
        pet.facialAttention={ [weak self] in
            guard let self else{return (0,0)}
            return (self.talkingNow ? 1:(self.ear.active ? 0.34:0),self.choices.waiting ? 1:0)
        }
        pet.conversation={ [weak self] in self?.ear.continuous==true || self?.chat.isVisible==true }
        pet.anotherPanel={ [weak self] in self?.goalPanel.screenRect }
        brain.bodyState={ [weak self] in
            guard let self else{return ""}
            return self.pet.fly.summary+self.pet.cortex.summary+self.thoughtSummary()+self.experience.bodyNote+"身体姿态为"+self.pet.cueState+"。"+self.context.summary
        }
        DispatchQueue.global(qos:.utility).async {GroundedRecall.prepare()}
        ear.prepare()
    }
    @objc func showFly(){
        pet.cortex.panel.hide();goalPanel.hide();bones.hide()
        if chat.isVisible {toggleChat()}
        if !pet.panel.isVisible {pet.home()}
        if pet.nap{pet.bounce()}
        pet.halt()
        if let area=pet.panel.screen?.visibleFrame {
            let box=pet.panel.frame
            let left=box.minX-area.minX,right=area.maxX-box.maxX
            if max(left,right)<440 && area.width>=box.width+440 {
                let x=left>right ? area.minX+440:area.maxX-440-box.width
                pet.panel.setFrameOrigin(P(x:x,y:box.minY))
            }
        }
        pet.nextWalk=now()+8
        pet.fly.show(near:pet.panel.frame)
    }
    @objc func toggleNerves(){
        if bones.visible {bones.hide()}
        pet.toggleNerves();rebuild()
    }
    @objc func toggleFly(){
        pet.fly.toggle();pet.halt();rebuild()
    }
    @objc func showBones(){
        goalPanel.hide();pet.cortex.panel.hide();pet.fly.monitor.hide()
        if chat.isVisible {toggleChat()}
        if !pet.panel.isVisible {pet.home()}
        bones.show(near:pet.panel.frame)
    }
    @objc func planningModel(){useSol.toggle();UserDefaults.standard.set(!useSol,forKey:"astraOnly");rebuild()}
    @objc func toggleInitiative(){
        if let mind {mind.setEnabled(!mind.enabled)}
    }
    @objc func wander(){pet.wandering.toggle();UserDefaults.standard.set(!pet.wandering,forKey:"noWander");pet.halt();pet.nextWalk=now()+3;rebuild()}
    @objc func freeze(){pathStudio.stop();starCoach.stop();armLesson.stopTraining();rewards.interrupt();pairs.interrupt();strokes.cancelCamera();mind?.stopPresentation();mind?.motionPrediction.interrupt();choices.cancel();sequence.clear();signals.reset();lesson.stop();pet.halt();revision+=1;lastCommandAt=now()}
    @objc func wingAuto(){pet.unpinWings();rebuild()}
    @objc func wingFold(){wingMotion("@motion wings 0 1.4 -1 0")}
    @objc func wingOpen(){wingMotion("@motion wings 0 1.4 1 0")}
    @objc func wingBeat(){wingMotion("@motion flap 0 1.91 0.96 2")}
    @objc func wingEnabled(){pet.showFeathers(!pet.wingsEnabled);if pet.fly.monitor.visible {showFly()};rebuild()}
    func wingMotion(_ code:String){
        _=acceptMotion(code);rebuild()
    }
    @objc func improvise(){
        guard !pet.busy else{return}
        show()
        _=acceptWords(lastLocaleEnglish ? "Improvise a greeting":"自己编个招呼",fromEar:false,fast:"")
    }
    @objc func swordDemo(){if let cmd=Cue("拔剑挥砍"){_=acceptMotion(cmd.code)}}
    @objc func lieDown(){if let cmd=Cue("躺下"){_=acceptMotion(cmd.code)}}
    @objc func getUp(){if let cmd=Cue("起来"){_=acceptMotion(cmd.code)}}
    @objc func demo(){
        pet.play("@motion walk 0 1.7 -0.48 0;tilt 1.75 2.1 0.54 0;left 1.8 2.3 0.96 0;wave 2.02 1.83 0.81 3;bend 4.4 1.65 0.73 0;nod 4.56 1.25 0.35 0")
    }
    let talk=DialogueSession()
    let brain=Astra(),voice=LocalVoice(),sound=NSButton()
    var chat:ChatPanel!
    let input=NSTextField(),transcript=NSTextView(),send=NSButton(),mode=NSButton(),status=NSTextField(labelWithString:"")
    let menu=NSMenu()
    var item:NSStatusItem!
    var full = !UserDefaults.standard.bool(forKey:"chatOnly")
    var began=now(),lastUpdate=now()
    let muted=rgb(0xa4adbf),accent=rgb(0xff90b7)
    func applicationDidFinishLaunching(_ note:Notification){
        offline=UserDefaults.standard.bool(forKey:"offlineSmallTalk")
        pet=Pet()
        _=choices
        makeChat();listenSetup()
        if !voice.muted {
            if voice.rapid {voice.prepare()}else{SpeechCache.shared.warmGreetings()}
        }
        mind=AutonomousMind(self)
        DispatchQueue.global(qos:.utility).async {MotorVocabulary.warm()}
        relay.start { [weak self] code in self?.acceptRelay(code) ?? false }
        pet.fly.monitor.stimulate={ [weak self] value in self?.pet.signal(value) }
        pet.fly.monitor.toggleNerves={ [weak self] in self?.toggleNerves() }
        pet.fly.monitor.toggle={ [weak self] in self?.toggleFly() }
        pet.fly.onChange={ [weak self] in self?.rebuild() }
        pet.cortex.changed={ [weak self] in self?.rebuild() }
        pet.cortex.panel.stimulate={ [weak self] value in self?.pet.neuralSignal(value) }
        pet.cortex.panel.toggle={ [weak self] in self?.toggleCortex() }
        pet.observingLesson={ [weak self] in self?.lesson.enabled ?? false }
        pet.onPose={ [weak self] _ in
            guard let self else{return}
            self.lesson.tick();self.sequence.tick(self);self.signalExpired();self.tickGestureMemory();self.playCoach.tick();self.ruleCoach.tick();self.duetMind.refreshReview();self.advanceDialogue();self.autonomousTick?()
        }
        bones.setMode={ [weak self] mode in self?.pet.inspectBones(mode) }
        bones.select={ [weak self] ids in self?.pet.boneView.highlight(ids) }
        bones.rotate={ [weak self] rad in self?.pet.displayAngle=rad }
        pet.click={ [unowned self] in self.toggleChat() }
        pet.menuAction={ [unowned self] in self.menu.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil) }
        pet.moved={ [unowned self] in self.position() }
        item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item.button?.image=NSImage(systemSymbolName:"star.circle.fill",accessibilityDescription:"星芽")
        item.button?.toolTip="星芽 · GPT-6.3 Astra · FlyWire";item.menu=menu
        rebuild()
        voice.onError={ [weak self] in self?.status.stringValue="本地语音未完成 · 文字回复仍可用" }
        brain.update={ [unowned self] s,b in self.pet.tool=b;self.status.stringValue=s;self.lastUpdate=now() }
        brain.finish={ [unowned self] msg,ok in
            self.write(ok ? "星芽":"提示",msg)
            let conversational=self.voiceRequest
            self.voiceRequest=false;self.blockMotion=false
            self.pet.bounce(ok ? "happy":"calm");self.planning=false;self.busy(false)
            self.pet.cortex.reinforce(ok ? 0.47:0)
            if conversational && self.ear.continuous {self.indicateMic("连续对话 · 可以直接说下一句")}
            if ok {self.say(msg,monitorTurn:conversational)}
            if !self.chat.isVisible {self.item.button?.title="•"}
        }
        Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self] _ in
            guard let self=self,self.pet.busy,now()-self.lastUpdate>3 else{return}
            let age=UInt32(now()-self.began)
            let label=["正在连接…","正在思考…","还在等模型回应…","正在执行任务…"][Int(request_phase(self.pet.tool,age))]
            self.status.stringValue=label+"  \(age) 秒"
        }
        let main=NSMenu(),edit=NSMenu(title:"编辑")
        let editItem=NSMenuItem();editItem.submenu=edit;main.addItem(editItem)
        for (t,s,k) in [("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {edit.addItem(withTitle:t,action:Selector(s),keyEquivalent:k)}
        NSApp.mainMenu=main
        if CommandLine.arguments.contains("--preview-left"),let screen=NSScreen.main?.visibleFrame {
            let point=P(x:screen.minX+18,y:screen.minY+20)
            pet.panel.setFrameOrigin(fit(point,pet.panel.frame.size,screen))
        }
        if let n=CommandLine.arguments.firstIndex(of:"--resume-pet"),
           CommandLine.arguments.count>=n+3,let x=Double(CommandLine.arguments[n+1]),
           let y=Double(CommandLine.arguments[n+2]),x.isFinite,y.isFinite {
            let origin=P(x:x,y:y)
            if let area=NSScreen.screens.first(where:{$0.frame.contains(origin)})?.visibleFrame {
                pet.panel.setFrameOrigin(fit(origin,pet.panel.frame.size,area))
            }
        }
        pet.bounce("happy");position()
        pet.nextWalk=now()+9
        if ProcessInfo.processInfo.arguments.contains("--show-network") {showFly()}
        if ProcessInfo.processInfo.arguments.contains("--show-cortex") {showCortex()}
        if CommandLine.arguments.contains("--show-cell") {
            showCells()
            if CommandLine.arguments.contains("--demo-cell") {
                DispatchQueue.main.asyncAfter(deadline:.now()+2){ [weak self] in
                    guard let self=self,let pet=self.pet,!pet.testing,!pet.nap,!pet.busy else{return}
                    let panel=pet.cortex.panel
                    if panel.visible && panel.showingCell {panel.cells.demoIfIdle()}
                }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--show-mind") {showInitiative()}
        if CommandLine.arguments.contains("--show-bones") {showBones()}
        if ProcessInfo.processInfo.arguments.contains("--show-wings") {
            DispatchQueue.main.asyncAfter(deadline:.now()+1.05) { [weak self] in
                guard let self=self,self.revision==0,!self.pet.drag,!self.pet.busy,!self.chat.isVisible,!self.pet.examining else{return}
                self.pet.play("@motion wings 0 4 1 1;flap 1.06 2.34 0.82 2;tilt 1.54 1.49 0.31 0")
            }
        }
        // One silent, opt-in demonstration for explicit preview launches.
        // Respect saved models, pauses, sensor activity and intervening input.
        if CommandLine.arguments.contains("--demo-duet") {
            DispatchQueue.main.asyncAfter(deadline:.now()+5.9) { [weak self] in
                guard let self,self.mayPreviewReach,!self.starCoach.engaged,!self.starCoach.visible,
                      !self.pathStudio.visible,!self.armLesson.hasWeights,!self.armLesson.state.locked else{return}
                self.duetMind.invent()
            }
        }else if CommandLine.arguments.contains("--demo-star") {
            DispatchQueue.main.asyncAfter(deadline:.now()+5.9){[weak self] in
                guard let self,self.mayPreviewReach,!self.starCoach.engaged,!self.starCoach.visible else{return}
                _=self.starCoach.begin()
            }
        }else if CommandLine.arguments.contains("--demo-reach") {
            DispatchQueue.main.asyncAfter(deadline:.now()+5.9) { [weak self] in
                guard let self=self,self.mayPreviewReach else{return}
                let lesson=self.armLesson
                guard !lesson.hasWeights,!lesson.state.locked else{return}
                _=lesson.startTraining { [weak self] learned in
                    guard let self=self,learned,self.mayPreviewReach else{return}
                    _=self.armLesson.invent(left:true,independent:true)
                }
            }
        }
        DistributedNotificationCenter.default().addObserver(self,selector:#selector(reopenNetwork(_:)),name:Notification.Name("local.xingya.astra.bionic.show-cortex"),object:nil)
        
        DispatchQueue.main.asyncAfter(deadline:.now()+1.10){
            if !self.pet.busy && !self.ear.active && !self.pet.drag && self.revision==0 && !self.pet.examining && !self.chat.isVisible && !self.pet.fly.monitor.visible {
                self.pet.fly.stimulus(-1)
            }
        }
    }
    private var mayPreviewReach:Bool {
        guard let pet else{return false}
        return revision==0 && !pet.testing && pet.panel.isVisible && pet.live==nil &&
            !pet.over && !pet.nap && !ear.active && !sight.enabled && !chat.isVisible &&
            !pet.fly.monitor.visible && !pet.cortex.panel.visible && !goalPanel.visible &&
            !strokes.visible && !objectStudy.visible && !bones.visible && !armLesson.engaged &&
            !rewards.active && !pairs.active && mind?.enabled==true && armLesson.readyToPerform
    }
    @objc func reopenNetwork(_ notification:Notification){
        DispatchQueue.main.async { [weak self] in
            guard let self=self,!self.pet.busy,!self.ear.active else{return}
            self.showCortex()
        }
    }
    func makeChat(){
        chat=ChatPanel(contentRect:R(x:0,y:0,width:344,height:421),styleMask:[.borderless],backing:.buffered,defer:false)
        chat.cancel={ [weak self] in self?.closeSensors() };chat.title="星芽 · GPT-6.3 Astra";chat.backgroundColor = .clear;chat.isOpaque=false;chat.level = .floating
        chat.isReleasedWhenClosed=false;chat.hidesOnDeactivate=false;chat.hasShadow=true;chat.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        chat.appearance=NSAppearance(named:.darkAqua)
        let v=chat.contentView!;v.wantsLayer=true;v.layer?.cornerRadius=22;v.layer?.backgroundColor=rgb(0x171923).cgColor;v.layer?.borderColor=rgb(0x454959).cgColor;v.layer?.borderWidth=1
        func label(_ text:String,_ frame:R,_ size:G,_ color:C,_ weight:NSFont.Weight){
            let l=NSTextField(labelWithString:text);l.textColor=color;l.frame=frame;l.font = .systemFont(ofSize:size,weight:weight);v.addSubview(l)
        }
        func button(_ b:NSButton,_ title:String,_ frame:R,_ sel:Selector,_ size:G,_ tint:C,_ bg:C){
            b.isBordered=false;b.frame=frame;b.target=self;b.action=sel;b.title=title
            b.font = .systemFont(ofSize:size,weight:.semibold);b.contentTintColor=tint;b.bezelStyle = .regularSquare;b.wantsLayer=true;b.layer?.backgroundColor=bg.cgColor;b.layer?.cornerRadius=frame.height/2;v.addSubview(b)
        }
        let portrait=NSImageView(frame:R(x:12,y:365,width:46,height:46));portrait.image=NSImage(contentsOf:resourceURL.deletingLastPathComponent().appendingPathComponent("Star.icns")) ?? NSApp.applicationIconImage;v.addSubview(portrait)
        label("星芽",R(x:62,y:387,width:80,height:22),16,milk,.bold)
        label("GPT-6.3 Astra",R(x:62,y:369,width:98,height:17),11,muted,.medium)
        modelLabel=v.subviews.last as? NSTextField
        button(sound,"",R(x:157,y:373,width:31,height:31),#selector(mute),14,rgb(0x85f5fc),.clear)
        sound.imagePosition = .imageOnly;updateSpeaker()
        button(mode,"",R(x:194,y:375,width:93,height:27),#selector(changeMode),12,accent,rgb(0x3d283d))
        mode.toolTip="点此切换完全访问和仅聊天"
        button(NSButton(),"×",R(x:298,y:373,width:30,height:30),#selector(toggleChat),20,muted,.clear)
        button(faceMode,"面对面",R(x:15,y:322,width:70,height:30),#selector(toggleFaceMode),12,rgb(0x142637),rgb(0x8aece3))
        button(cameraKey,"视觉",R(x:90,y:322,width:75,height:30),#selector(toggleVision),12,rgb(0xdce8ff),rgb(0x292c40))
        button(handsFreeKey,"连续对话",R(x:170,y:322,width:84,height:30),#selector(toggleContinuous),12,rgb(0xdce8ff),rgb(0x292c40))
        button(teachingKey,"跟我学",R(x:259,y:322,width:69,height:30),#selector(toggleTeaching),12,rgb(0xe1ceff),rgb(0x352b49))
        teachingKey.toolTip="开启本机摄像头学习约 4 秒双臂示范，不保存图像。再点结束。"
        faceMode.toolTip="打开本机摄像头和连续语音，语音只发起对话和动作。再点关闭。"
        cameraKey.toolTip="方向、手势和物体类别在本机处理，没有画面上传。"
        handsFreeKey.toolTip="连续识别的对话文字将交给模型。语音不能执行电脑任务。"
        sensorLine.frame=R(x:17,y:295,width:311,height:20);sensorLine.font = .systemFont(ofSize:11);sensorLine.textColor=muted
        sensorLine.lineBreakMode = .byTruncatingTail;v.addSubview(sensorLine)
        let line=NSBox(frame:R(x:16,y:288,width:312,height:1));line.boxType = .separator;v.addSubview(line)
        let scroll=NSScrollView(frame:R(x:15,y:92,width:314,height:187));scroll.drawsBackground=false;scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true
        transcript.frame=R(x:0,y:0,width:314,height:187);transcript.minSize=NSSize(width:0,height:173);transcript.maxSize=NSSize(width:10000,height:10000000)
        transcript.isVerticallyResizable=true;transcript.isHorizontallyResizable=false;transcript.autoresizingMask=[.width];transcript.textContainer?.widthTracksTextView=true;transcript.textContainer?.containerSize=NSSize(width:314,height:10000000)
        transcript.isEditable=false;transcript.isSelectable=true;transcript.drawsBackground=false;scroll.documentView=transcript;v.addSubview(scroll)
        status.frame=R(x:19,y:65,width:307,height:19);status.font = .systemFont(ofSize:11);status.textColor=muted;status.lineBreakMode = .byTruncatingTail;v.addSubview(status)
        let box=NSView(frame:R(x:14,y:14,width:316,height:46));box.wantsLayer=true;box.layer?.backgroundColor=rgb(0x252936).cgColor;box.layer?.cornerRadius=20;box.layer?.borderWidth=1;box.layer?.borderColor=rgb(0x454959).cgColor;v.addSubview(box)
        input.frame=R(x:25,y:25,width:213,height:23);input.isBordered=false;input.drawsBackground=false;input.focusRingType = .none;input.placeholderString="和星芽说点什么…";input.font = .systemFont(ofSize:14);input.textColor=milk;input.target=self;input.action=#selector(enter);input.usesSingleLineMode=true;input.cell?.sendsActionOnEndEditing=false;v.addSubview(input)
        button(microphone,"",R(x:245,y:20,width:34,height:34),#selector(listen),14,rgb(0x77f7f0),rgb(0x253749))
        microphone.imagePosition = .imageOnly
        indicateMic("")
        button(send,"↑",R(x:286,y:20,width:34,height:34),#selector(submit),20,deep,accent)
        syncLocalTitle();welcome();busy(false)
    }
    func welcome(){
        if offline {write("星芽","本机简聊已开启。试试「点头」或「自己编一段舞」。小模型只适合短句闲聊，可能说错。不会联网或操作电脑。右键可切回 GPT。");return}
        write("星芽","我在。试试「拔剑挥砍」「写个星字」或「自己编一段舞」。也可以问我「你接下来想做什么？」\n\n「面对面」开启摄像头和连续对话。「跟我学」看你的双臂示范。影音留在本机，对话文字会传给模型。关窗即停。")
    }
    func write(_ name:String,_ text:String){
        guard let store=transcript.textStorage else{return}
        let style=NSMutableParagraphStyle();style.lineSpacing=3;style.paragraphSpacing=3
        store.append(NSAttributedString(string:name+"\n",attributes:[.font:NSFont.systemFont(ofSize:12,weight:.bold),.foregroundColor:name=="星芽" ? accent:rgb(0x89e2ed),.paragraphStyle:style]))
        store.append(NSAttributedString(string:text+"\n\n",attributes:[.font:NSFont.systemFont(ofSize:14),.foregroundColor:milk,.paragraphStyle:style]))
        transcript.scrollRangeToVisible(NSRange(location:store.length,length:0))
    }
    func busy(_ b:Bool){
        pet.busy=b;pet.tool=false;microphone.isEnabled = !b || ear.continuous;mode.isEnabled = !b && !ear.continuous;send.title=b ? "■":"↑";send.toolTip=b ? "停止任务":"发送"
        if offline {mode.isEnabled=false}
        mode.title=offline ? "本机简聊":ear.continuous ? "语音仅聊天":full ? "完全访问 ⇄":"仅聊天 ⇄"
        status.stringValue=b ? (planning && useSol ? "GPT-6.2 Sol · 编排中…":"正在连接 GPT-6.3 Astra…") : (ear.continuous ? "连续对话 · 工具已关闭":full ? "可读写文件、运行命令和联网 · 点击上方切换":"仅聊天 · 工具已关闭")
        if offline {status.stringValue=b ? "本机小模型正在思考…":"本机简聊 · 实验 · 不联网，不使用工具"}
        for (b,tint) in [(mode,accent),(send,deep)] {
            b.attributedTitle=NSAttributedString(string:b.title,attributes:[.foregroundColor:tint,.font:b.font!])
        }
        rebuild()
    }
    func position(){
        let f=pet.panel.frame,s=chat.frame.size,screen=(pet.panel.screen ?? NSScreen.main)!.visibleFrame.insetBy(dx:8,dy:8)
        var pos=P(x:f.midX-s.width/2,y:f.maxY+6)
        if pos.y+s.height>screen.maxY {pos=P(x:f.midX>screen.midX ? f.minX-s.width-6:f.maxX+6,y:f.midY-s.height/2)}
        chat.setFrameOrigin(fit(pos,s,screen))
    }
    @objc func toggleChat(){
        if chat.isVisible {closeSensors();chat.orderOut(nil)}else{show()}
    }
    @objc func show(){
        pet.cortex.panel.hide();goalPanel.hide();pet.fly.monitor.hide();bones.hide()
        if !pet.panel.isVisible {pet.home()}
        item.button?.title="";position();updateSenses();NSApp.activate(ignoringOtherApps:true);chat.makeKeyAndOrderFront(nil);chat.makeFirstResponder(input);pet.bounce()
    }
    @objc func enter(){
        if !pet.busy || Cue(input.stringValue) != nil || context.continuation(input.stringValue) != nil {submit()}
    }
    @objc func submit(){
        let text=input.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        if pet.busy && (text.isEmpty || NSApp.currentEvent?.type == .leftMouseUp) {cancelConversation(notice:true);return}
        guard !text.isEmpty else{return}
        if ear.active && !ear.continuous {listen();return}
        if acceptWords(text,fromEar:false,fast:""){input.stringValue=""}
        chat.makeFirstResponder(input)
    }
    func updateSpeaker(){
        let desc=voice.muted ? "开启本地朗读":"静音并停止朗读"
        sound.image=NSImage(systemSymbolName:voice.muted ? "speaker.slash.fill":"speaker.wave.2.fill",accessibilityDescription:desc)
        sound.toolTip=desc
    }
    @objc func mute(){
        voice.muted.toggle();UserDefaults.standard.set(voice.muted,forKey:"voiceMuted")
        stopSpeaking();if !voice.muted && voice.rapid {voice.prepare()}
        updateSpeaker();rebuild()
    }
    @objc func selectVoice(_ sender:NSMenuItem){
        stopSpeaking()
        voice.chooseRapid(sender.tag==1)
        status.stringValue=voice.rapid ? "系统快速女声 · 婷婷和 Samantha":"本机 Kokoro · 晓晓和 Heart"
        rebuild()
    }
    @objc func audition(){
        if voice.muted {mute()}
        voice.speak("我是星芽。剑已归鞘，系统在线。 Good evening. Everything is ready. What shall we work on first?")
    }
    @objc func stopSpeech(){stopSpeaking()}
    @objc func changeMode(){
        guard !offline && !ear.continuous && !pet.busy else{return}
        talk.close();full.toggle();UserDefaults.standard.set(!full,forKey:"chatOnly");busy(false)
    }
    @objc func reset(){guard !pet.busy else{return};playCoach.interrupt();endGestureMemory();pathStudio.reset();experience.clear();duetMind.reset();rewards.interrupt();pairs.interrupt();choices.resetTeaching();stopSpeaking();talk.close();localChat.stop(clear:true);sequence.clear();signals.reset();brain.history=[];context.reset();taste.reset();mind?.clearConversation();starExplanation=nil;lastDemonstration=nil;transcript.string="";welcome()}
    @objc func sleepPet(){foresight.hide();starCoach.hide();armLesson.close();rewards.close();pairs.close();strokes.close();sequence.clear();bones.hide();pet.halt();pet.nap.toggle();if !pet.nap {pet.bounce()};closeSensors();chat.orderOut(nil);rebuild()}
    @objc func hidePet(){foresight.hide();pathStudio.hide();starCoach.hide();armLesson.close();rewards.close();pairs.close();strokes.close();sequence.clear();pet.cortex.panel.hide();goalPanel.hide();bones.hide();pet.fly.monitor.hide();pet.halt();closeSensors();chat.orderOut(nil);pet.panel.orderOut(nil)}
    @objc func home(){UserDefaults.standard.removeObject(forKey:"position");pet.home();pet.bounce()}
    @objc func portrait(){
        UserDefaults.standard.set(!portraitMode,forKey:"portraitMode");pet.resize();pet.bounce();rebuild()
    }
    @objc func resize(_ sender:NSMenuItem){
        UserDefaults.standard.set(sender.tag,forKey:"humanHeight");pet.resize();rebuild()
    }
    @objc func toggleGazeRig(){
        pet.independentEyes.toggle()
        UserDefaults.standard.set(!pet.independentEyes,forKey:"disableGlobeGaze");rebuild()
    }
    @objc func idleSketchOption(){
        if let mind {mind.setSketch(!mind.canSketch)}
    }
    @objc func quit(){NSApp.terminate(nil)}
    func rebuild(){
        if isStartup {return}
        menu.removeAllItems()
        func add(_ title:String,_ s:Selector){let m=menu.addItem(withTitle:title,action:s,keyEquivalent:"");m.target=self}
        add("和星芽聊天",#selector(show))
        let examples=NSMenu()
        menu.addItem(withTitle:"动作演示",action:nil,keyEquivalent:"").submenu=examples
        func example(_ title:String,_ action:Selector){
            examples.addItem(withTitle:title,action:action,keyEquivalent:"").target=self
        }
        example("在空中写「星」",#selector(writeStar))
        example("用神经活动画星纹",#selector(drawPattern))
        example("即兴编个招呼",#selector(improvise))
        examples.addItem(.separator())
        if let mind {
            let opt=examples.addItem(withTitle:"空闲时画星纹",action:#selector(idleSketchOption),keyEquivalent:"")
            opt.target=self;opt.state=mind.canSketch ? .on:.off
            examples.addItem(.separator())
        }
        example("拔剑挥砍",#selector(swordDemo))
        example("躺下",#selector(lieDown))
        example("起来",#selector(getUp))
        example("走两步，挥手，鞠躬",#selector(demo))

        if playCoach.active {add("结束猜拳",#selector(dismissHandMatch))}
        else {add("石头剪刀布…",#selector(openHandMatch))}
        if ruleCoach.active {add("结束默契挑战",#selector(endRuleGame))}
        else {add("默契挑战…",#selector(startRuleGame))}
        if gestureJournal.enabled {add("结束手势记忆",#selector(endGestureMemory))}
        else {add("记一下我的手势…",#selector(startGestureMemory))}
        add("教她认暗号…",#selector(openRewardLesson))
        add("学会伸手…",#selector(showArmLearning))
        add("现场编舞…",#selector(showPathStudio))
        add("指尖预判…",#selector(showForesight))
        add("送星星回家…",#selector(showStarCourse))
        add("教她画一笔…",#selector(openStrokeStudio))
        add("自主目标与成长…",#selector(showInitiative))
        if let mind {add(mind.enabled ? "暂停自主活动":"开启自主活动",#selector(toggleInitiative))}
        addRepertoireMenu()
        add("物品学习 · 实验…",#selector(showObjectSchool))
        let demoActions=NSMenu(),demoItem=menu.addItem(withTitle:"双臂示范",action:nil,keyEquivalent:"")
        demoItem.submenu=demoActions
        func addLesson(_ title:String,_ action:Selector,_ active:Bool=true){
            let option=demoActions.addItem(withTitle:title,action:action,keyEquivalent:"")
            option.target=self;option.isEnabled=active
        }
        demoActions.autoenablesItems=false
        if !lesson.enabled {
            if sight.teachingPrewarmEnabled {
                addLesson(sight.teachingPreparationState.message,#selector(prepareLesson),false)
                addLesson("关闭提前准备",#selector(stopPreparing))
            }else{
                addLesson("提前准备人体识别 · 无需摄像头",#selector(prepareLesson),!sight.enabled)
            }
            demoActions.addItem(.separator())
        }
        addLesson(lesson.enabled ? "结束示范":"打开聊天，点「跟我学」",lesson.enabled ? #selector(toggleTeaching):#selector(show))
        let have=lesson.memory.current != nil && !lesson.enabled
        addLesson("回放示范",#selector(replayLesson),have)
        addLesson("镜像回放",#selector(mirrorLesson),have)
        addLesson(lesson.memory.persisted ? "已记住示范":"在本机记住此示范",#selector(rememberLesson),have && !lesson.memory.persisted)
        addLesson("忘记示范…",#selector(forgetLesson),have)
        addReachMenu()
        add("仿人脑活动…",#selector(showCortex))
        add("神经元内部…",#selector(showCells))
        add("果蝇神经活动…",#selector(showFly))
        add(pet.overlay ? "收起人体神经通路":"显示人体神经通路",#selector(toggleNerves))
        add("骨骼与关节…",#selector(showBones))
        let wingMenu=NSMenu()
        let wingItem=menu.addItem(withTitle:"星翼",action:nil,keyEquivalent:"")
        wingItem.submenu=wingMenu
        for (title,action) in [("展开双翼",#selector(wingOpen)),("振翅两次",#selector(wingBeat)),("收拢双翼",#selector(wingFold)),("随身体活动",#selector(wingAuto)),(pet.wingsEnabled ? "隐藏翅膀":"显示翅膀",#selector(wingEnabled))] {
            let choice=wingMenu.addItem(withTitle:title,action:action,keyEquivalent:"")
            choice.target=self
        }
        let nets=NSMenu(),head=menu.addItem(withTitle:"神经网络",action:nil,keyEquivalent:"")
        head.submenu=nets
        for (name,sel) in [(pet.cortex.enabled ? "暂停仿人脑":"运行仿人脑",#selector(toggleCortex)),(pet.fly.enabled ? "暂停果蝇网络":"启用果蝇网络",#selector(toggleFly))] {
            let m=nets.addItem(withTitle:name,action:sel,keyEquivalent:"");m.target=self
        }
        nets.addItem(.separator())
        for (title,model) in [("分区模型 · 树突、胞体、轴突起始段",1),("单点模型 · 较低负载",0)] {
            let option=nets.addItem(withTitle:title,action:#selector(cellModel(_:)),keyEquivalent:"")
            option.target=self;option.tag=model;option.state = pet.cortex.compartments==(model==1) ? .on:.off
        }
        nets.addItem(.separator())
        for (title,count) in [("节能 · 24,320 个仿真神经元",24320),("增强 · 48,640 个仿真神经元",48640)] {
            let option=nets.addItem(withTitle:title,action:#selector(neuralScale(_:)),keyEquivalent:"")
            option.target=self;option.tag=count;option.state = pet.cortex.requested==count ? .on:.off
        }
        if sight.enabled || ear.active {add("关闭摄像头和麦克风",#selector(closeSensors))}
        menu.addItem(.separator())
        if !pet.busy && !ear.active {add(offline ? "切回 GPT-6.3 Astra":"本机简聊 · 实验",#selector(toggleLocalChat))}
        if !offline {add(useSol ? "! 编排 · Sol 高推理 ✓（切换到 Astra）":"! 编排 · Astra ✓（切换到 Sol 高推理）",#selector(planningModel))}
        add(pet.wandering ? "暂停自由走动":"开启自由走动",#selector(wander))
        add("停下动作",#selector(freeze))
        if pet.busy {add("停止当前任务",#selector(submit))}
        else {
            if !offline && !ear.continuous {add(full ? "切换至仅聊天":"切换至完全访问",#selector(changeMode))}
            add("清空对话",#selector(reset));add(pet.nap ? "唤醒星芽":"进入待机",#selector(sleepPet))
        }
        menu.addItem(.separator())
        if pet.eyeGlobes != nil {
            let gaze=menu.addItem(withTitle:"独立眼球追视 · 实验",action:#selector(toggleGazeRig),keyEquivalent:"")
            gaze.target=self;gaze.state=pet.independentEyes ? .on:.off
        }
        add(portraitMode ? "切换全身":"切换半身特写",#selector(portrait))
        add(voice.muted ? "开启本地朗读":"静音",#selector(mute))
        let voices=NSMenu(),soundOptions=menu.addItem(withTitle:"中英女声",action:nil,keyEquivalent:"")
        soundOptions.submenu=voices
        for (name,option) in [("Kokoro · 音素口型",0),("系统快速女声 · 婷婷和 Samantha",1)] {
            let entry=voices.addItem(withTitle:name,action:#selector(selectVoice(_:)),keyEquivalent:"")
            entry.target=self;entry.tag=option;entry.state=voice.rapid==(option==1) ? .on:.off
        }
        add(voice.rapid ? "双语试听 · 快速":"双语试听 · Kokoro",#selector(audition))
        add("停止朗读",#selector(stopSpeech))
        let sizes=NSMenu()
        let holder=menu.addItem(withTitle:"角色大小",action:nil,keyEquivalent:"");holder.submenu=sizes
        for (name,h) in [("小",260),("中",370),("大",520),("特大",650)] {
            let m=sizes.addItem(withTitle:name,action:#selector(resize(_:)),keyEquivalent:"");m.target=self;m.tag=h
            if Int(pet.frame.height)==h {m.state = .on}
        }
        add("回到屏幕右下角",#selector(home));add("隐藏星芽",#selector(hidePet));add("退出星芽",#selector(quit))
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{show();return true}
    func applicationWillTerminate(_ notification:Notification){foresight.hide();pathStudio.hide();starCoach.hide();armLesson.close();rewards.shutdown();pairs.shutdown();strokes.close();objectStudy.close();lesson.stop();appLeaving?();relay.stop();sight.stop();ear.quit();voice.shutdown();talk.close();localChat.stop(clear:true);brain.cancel()}
}
let app=NSApplication.shared
let delegate=Companion()
if CommandLine.arguments.contains("--verify-local-language") {
    app.setActivationPolicy(.prohibited)
    exit(LocalDialogueDiagnostics.verify(delegate))
}
if CommandLine.arguments.contains("--verify-ear") {
    app.setActivationPolicy(.prohibited)
    exit(EarDiagnostics.verify(delegate))
}
if CommandLine.arguments.contains("--verify-mind") {
    app.setActivationPolicy(.prohibited)
    exit(MindDiagnostics.verify(delegate))
}
if CommandLine.arguments.contains("--verify-body") {
    app.setActivationPolicy(.prohibited)
    exit(BodyDiagnostics.verify(delegate))
}
app.setActivationPolicy(.accessory);app.delegate=delegate;app.run()
