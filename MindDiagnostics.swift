import Cocoa

/// Offline functional test for the installed application. Does not open any
/// hardware, launch the coach, read the user's memory, or display windows.
/// A temporary memory file is the only learning store used here.
enum MindDiagnostics {
    static func verify(_ app:Companion)->Int32 {
        var tests=0,failures=0
        func expect(_ ok:Bool,_ label:String){
            tests+=1; print(ok ? "PASS":"FAIL",label);fflush(stdout)
            if !ok{failures+=1}
        }
        func wait(_ limit:Double,_ condition:()->Bool){
            let until=Date().addingTimeInterval(limit)
            while !condition() && until.timeIntervalSinceNow>0 {RunLoop.main.run(until:Date().addingTimeInterval(0.022))}
        }
        let suite="local.xingya.check."+UUID().uuidString
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(suite,isDirectory:true)
        let path=root.appendingPathComponent("test.json")
        let settings=UserDefaults(suiteName:suite)!
        settings.set(true,forKey:"noCoach")
        defer{settings.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:root)}
        let assets=resourceURL.deletingLastPathComponent()
        let seed=MotorMemo.read(assets.appendingPathComponent("Learning/verified-v1.json"))
        expect(seed.skills.count>=4 && seed.skills.allSatisfy{$0.acceptable},"bundled training results verified")
        let curriculum=MotorMemo.read(assets.appendingPathComponent("Learning/experience-v1.json"))
        expect(curriculum.skills.count==14 && curriculum.skills.allSatisfy{$0.acceptable},"fourteen physically verified motor lessons")
        let temporary=root.appendingPathComponent("optional-import.json")
        if seed.save(temporary){
            let imported=MotorLearning(at:temporary)
            let preserved=imported.memo.latest("rtoforehead")?.program
            expect(imported.addTraining()==10 && imported.addTraining()==0 && imported.memo.latest("rtoforehead")?.program==preserved,"fill only missing personal skills")
            imported.flush()
            expect(MotorMemo.read(temporary).skills.count==14,"pretraining import survives relaunch")
        }
        var invited=0,decoded=0
        for item in seed.skills {
            for english in [false,true] {
                let phrase=IntentLanguage.invitation(item,english)
                if SpeechCache.shared.load(phrase,completion:{clip in
                    if let clip,clip.wav.count>44 {decoded+=1}
                }) {invited+=1}
            }
        }
        wait(7){invited==decoded}
        expect(invited==seed.skills.count*2 && decoded==invited,"all bilingual invitations have local speech and visemes")
        guard seed.save(path) else{return 2}
        app.demonstrationFile=root.appendingPathComponent("demo.json")
        app.isStartup=true;let pet=Pet(testing:true);app.pet=pet
        expect(pet.eyeGlobes != nil,"independent 3D iris geometry installed on the animated head")
        expect((pet.facialResponse?.affectedVertices ?? 0)>1000,"facial controls bound to the body before rendering")
        app.makeChat();app.voice.muted=true;pet.wandering=false
        let mind=AutonomousMind(app,store:path,settings:settings)
        app.mind=mind
        let teacher=mind.learner
        let overhead=PracticeProblem.overhead
        expect(overhead.count==2,"both offline crown paths load")
        for (side,prompt) in [("r","右手摸头顶"),("l","touch your head with your left hand")] {
            let id=side+"tohead",source=Cue(prompt)?.code ?? ""
            let applied=app.skillReplay?(source)
            expect(applied != nil && applied==overhead[id]?.program && PracticeProblem.exercise(id).alternatives().first==applied,"crown cue uses the verified hand path "+id)
            if let code=applied {
                let grade=teacher.trial.evaluateSync(code,goal:id)
                expect(grade.valid && grade.score>0.87 && grade.reachMM<1.5 && grade.frames>360,"crown contact on actual skeleton "+id)
            }
        }
        expect(teacher.skill(for:"@motion rtohead 0 1 1 0")==nil,"explicit duration remains authoritative")
        func ask(_ text:String,_ phrase:String="",voice:Bool=false){
            let count=app.transcript.string.count
            let consumed=app.acceptWords(text,fromEar:voice,fast:"")
            let output=String(app.transcript.string.dropFirst(count))
            expect(consumed && app.brain.process==nil && (phrase.isEmpty || output.contains(phrase)),"local dialogue "+text)
            if !phrase.isEmpty && !output.contains(phrase) {print("UNEXPECTED",output)}
        }
        var held=[NSPanel]()
        func snap(_ view:NSView,_ file:String){
            guard CommandLine.arguments.contains("--review-images") else{return}
            if view.window==nil {
                let w=NSPanel(contentRect:R(origin:.zero,size:view.frame.size),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
                w.appearance=NSAppearance(named:.darkAqua);w.contentView=view;held.append(w)
            }
            view.layoutSubtreeIfNeeded();view.displayIfNeeded()
            guard let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(view.bounds.width*2),pixelsHigh:Int(view.bounds.height*2),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0) else{return}
            rep.size=view.bounds.size;view.cacheDisplay(in:view.bounds,to:rep)
            if let data=rep.representation(using:.png,properties:[:]) {
                let dest=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(file+".png")
                try? data.write(to:dest,options:.atomic)
            }
        }
        wait(12){pet.cortex.ready && pet.fly.ready}
        expect(pet.cortex.available && pet.cortex.last.report.cells>0,"95-region network, "+String(pet.cortex.last.report.cells)+" cells")
        expect(pet.fly.available,"fruit fly network loaded")
        expect(!teacher.allowModel && !teacher.aiOpportunity,"explicit local-only rehearsal")
        snap(app.chat.contentView!,"chat")
        StrokeChecks.verify(app,root,expect,snap)
        let study=app.objectStudy
        snap(study.reviewView,"objects")
        expect(!app.sight.enabled && !app.ear.active && !study.visible && !study.busy && !study.finder.lesson.frameInFlight,"opening a test of the object UI does not start capture")
        var sampleBuffer:CVPixelBuffer?
        let attrs=[kCVPixelBufferIOSurfacePropertiesKey as String: [:] as NSDictionary] as CFDictionary
        if CVPixelBufferCreate(nil,560,320,kCVPixelFormatType_32BGRA,attrs,&sampleBuffer)==kCVReturnSuccess,let pixel=sampleBuffer {
            CVPixelBufferLockBaseAddress(pixel,[]);memset(CVPixelBufferGetBaseAddress(pixel),32,CVPixelBufferGetBytesPerRow(pixel)*320);CVPixelBufferUnlockBaseAddress(pixel,[])
            var frames=0
            study.finder.enable{img,_ in if img.width==448 && img.height==448 {frames+=1}}
            let forwarded=study.finder.process(pixel,at:ProcessInfo.processInfo.systemUptime,detailBusy:false)
            wait(1.5){frames==1}
            expect(frames==1 && !forwarded && !study.busy && !app.sight.enabled,"previewing a synthetic center does not store a category or access a camera")
            study.finder.stop()
            let nowBlocked=study.finder.process(pixel,at:ProcessInfo.processInfo.systemUptime+1,detailBusy:false)
            wait(0.25){frames>1}
            expect(frames==1 && !nowBlocked && study.finder.lesson.learnedLabels.isEmpty,"closing preview stops subsequent frame delivery")
        }else{expect(false,"synthetic preview buffer creation")}
        ask("你好","你好。");ask("Can you hear me?","I'm here.",voice:true)
        ask("我的手势是什么？","摄像头还没打开",voice:true)
        let sceneRevision=app.revision
        for q in ["你能看到我房间吗","星芽，我身后有什么","看一下我手里的东西","我穿什么衣服","你看到我握拳了吗"]{ask(q,"摄像头还没打开")}
        for q in ["Describe the room", "What am I wearing?", "Can you see my room?", "Look through your camera", "What am I holding?"] {ask(q,"camera is off")}
        ask("听得到吗","麦克风还没打开");ask("Can you hear me?","microphone is off")
        expect(sceneRevision==app.revision && !app.sight.enabled && !app.ear.active,"sight questions never start sensors or move")
        for q in ["你看见这张图上的字了吗","Can you see my screenshot?","What do you see in the photo?", "你能看到未来吗","看看这个文件"] {expect(SensoryGrounding.classify(DialogueKey(q))==nil,"do not intercept other tasks "+q)}
        ask("你在想什么","看看")
        expect(mind.hasInvitation,"grounded invitation waiting for permission")
        ask("可以","我试试。",voice:true)
        expect(pet.live != nil && !mind.hasInvitation && teacher.score("invite")>0,"accepted invitation changes preference and starts the verified gesture")
        ask("为什么做这个","我试了")
        let grade=teacher.score("practice")
        ask("做得好","记下")
        expect(teacher.score("practice")>grade,"explicit praise affects preference")
        ask("太僵了","记下")
        expect(teacher.score("practice")<grade,"correction affects preference")
        ask("What have you learned?","The rehearsal score")
        ask("No thanks","Okay.",voice:true)
        expect(!mind.hasInvitation && teacher.score("invite")<0,"declined invitation was not performed")
        ask("你学会了什么","试做评分")
        ask("好啊","我试试。")
        snap(app.chat.contentView!,"conversation")
        pet.halt()
        let nowBefore=now()
        ask("下一步练什么","我想练")
        let chosenGoal=teacher.nextPractice()?.id
        print("First ranking milliseconds",Double(now()-nowBefore)*1000,"goal",chosenGoal ?? "nil")
        expect(chosenGoal != nil && !seed.skills.contains(where:{$0.problem.id==chosenGoal}),"next practice is a new goal")
        expect(teacher.memo.habits["move_rtoforehead"] != nil,"feedback for a specific practiced gesture")
        let noGesture=app.revision
        ask("猜动作，左边胳膊往屋顶方向伸过去")
        wait(12){!app.choices.loading}
        expect(app.choices.waiting && noGesture==app.revision && pet.live==nil,"semantic suggestion is local, explicit and inert")
        ask("对")
        expect(pet.live?.tracks.contains(where:{$0.key=="left"})==true && app.revision==noGesture+1 && !app.choices.active,"confirmation plays checked left-arm tracks")
        pet.halt()
        ask("Guess a move, rock your right hand in a little hello")
        wait(12){!app.choices.loading}
        expect(app.choices.waiting && pet.live==nil,"English semantic suggestion")
        ask("No thanks","skip",voice:true)
        expect(!app.choices.active && pet.live==nil,"a declined candidate is never replayed")
        ask("猜动作，左边胳膊往屋顶方向伸过去")
        wait(6){!app.choices.loading}
        _=app.acceptWords("对",fromEar:true,fast:"不是")
        expect(!app.choices.active && pet.live==nil,"disagreeing voice confirmation cancels")
        ask("猜动作，左边胳膊往屋顶方向伸过去")
        ask("你好","你好。")
        wait(0.25){false}
        expect(!app.choices.active && pet.live==nil,"new input invalidates pending semantic results")
        pet.halt()
        ask("暂停自主活动","等你")
        let base=now()+5
        for i in 0..<100 {mind.step(at:base+G(i))}
        expect(!mind.enabled && mind.initiativeCount==0 && !teacher.busy,"veto during pause")
        ask("恢复自主活动","好。")
        ask("多跟我说话","主动找你")
        let center=base+130
        // The clock is synthetic, but use the same decision and speech gates.
        let fresh=AutonomousMind(app,store:path,settings:settings)
        app.mind=fresh
        ask("多跟我说话","主动找你")
        let t=now()
        for i in 0..<109 {fresh.step(at:t+G(i)*0.1,chatVisible:true)}
        expect(fresh.lastInitiative=="invite" && fresh.hasInvitation,"spontaneous text after opt-in")
        ask("给我看看","我试试。")
        expect(pet.live != nil,"accepted the real autonomous invitation")
        pet.halt()
        ask("安静一会儿","半小时")
        let start=fresh.initiativeCount
        for i in 0..<35 {fresh.step(at:t+100+G(i),chatVisible:true)}
        expect(fresh.initiativeCount==start,"quiet request suppresses invitations")
        let gesture=VisionSample(timestamp:Double(now()),faceCount:1,face:CGRect(x:0.57,y:0.43,width:0.23,height:0.28),faceConfidence:0.96,yaw:nil,pitch:nil,roll:nil,faceScale:nil,approaching:0,smile:nil,mouthOpen:nil,speechActivity:0,handCount:1,handGesture:.peace,handConfidence:0.97,handAvailable:true)
        var synthetic=gesture
        func checkView(_ question:SensoryGrounding.Question,elapsed:Double=0.1)->String {
            SensoryGrounding.answer(question,english:false,microphone:false,heard:false,camera:true,sample:synthetic,time:gesture.timestamp+elapsed)
        }
        expect(checkView(.person).contains("左边") && checkView(.gesture).contains("比耶"),"facial position and gesture are grounded in a fresh mirrored sample")
        expect(checkView(.gesture,elapsed:2.3).contains("一帧"),"old gesture cannot be reused")
        synthetic.sceneLabels=[VisionSceneLabel(identifier:"cup",label:"杯子",confidence:0.89)]
        synthetic.sceneTimestamp=gesture.timestamp
        expect(checkView(.held).contains("无法判断") && checkView(.held).contains("可能有杯子"),"do not infer a held object from a whole-frame category")
        synthetic.sceneTimestamp=gesture.timestamp-4
        expect(!checkView(.scene).contains("杯子"),"expired scene labels ignored")
        synthetic.sceneTimestamp=gesture.timestamp
        synthetic.sceneLabels=[VisionSceneLabel(identifier:"cup",label:"未审核文本",confidence:0.99)]
        expect(!checkView(.scene).contains("未审核文本"),"only known local scene labels are spoken")

        for _ in 0..<5 {pet.see(gesture)}
        for i in 0..<6 {fresh.step(at:t+150+G(i)*0.1,chatVisible:true)}
        expect(fresh.lastInitiative=="returnGreeting" && pet.live != nil,"stable gesture initiates a real arm motion")
        app.autonomousInterruption?()
        expect(pet.live==nil,"speech interrupts an autonomous gesture")
        ask("挥左手")
        app.autonomousInterruption?()
        expect(pet.live != nil,"speech never cancels a user's intentional choreography")
        pet.halt();pet.cortex.forgetSight()
        ask("挥左手")
        let planTime=pet.live?.duration ?? -1
        ask("慢一点")
        let slowTime=pet.live?.duration ?? -1
        expect(slowTime>planTime*1.3 && app.taste.cells.isEmpty,"adjustment requires explicit storage")
        ask("记住这个节奏","已经在本机学会")
        ask("wave your right hand",voice:true)
        expect(abs((pet.live?.duration ?? -1)-slowTime)<0.04 && app.taste.cells.count==1,"stored pace transfers to opposite arm across languages")
        ask("快速挥左手")
        expect((pet.live?.duration ?? 999)<planTime,"explicit speed overrules learned pace")
        ask("我的动作偏好","1 组")
        expect(app.taste.clear(),"reset learned style")
        ask("左手碰额头")
        expect(app.context.summary.contains("index"),"learned movement replaces a simple command")
        pet.halt()
        ask("把这个动作记为星光礼","已经记在本机")
        let before=app.context.lastProgram
        let book=Repertoire(file:root.appendingPathComponent("named-v1.json"))
        expect(book.find("星光礼")?.program==before && before != nil,"only the requested movement and name persisted")
        ask("把这个动作记为星光礼","请换个名字")
        ask("挥右手");ask("做一遍星光礼","我试试")
        expect(app.context.lastProgram==before && pet.live != nil,"named replay restores the exact verified motion")
        ask("Name this move starlight","Saved")
        ask("Play my move starlight","Let me try",voice:true)
        ask("我教过你哪些动作","星光礼")
        expect(!app.repertoire.add(NamedMovement(name:"escape",program:"open /Applications",demonstration:nil)),"a stored movement cannot contain an executable command")
        ask("先做一遍星光礼，然后拔剑挥砍","我试试")
        let plan=pet.live?.tracks ?? []
        let later=plan.first(where:{$0.key=="slash"})?.t ?? -1
        let contact=plan.first(where:{$0.key=="ltoforehead"})
        expect(contact != nil && later>(contact?.t ?? 0)+(contact?.d ?? 10),"composed a learned gesture and a sword stroke")
        pet.halt()
        ask("First play my move starlight, then bow","Let me try")
        expect(pet.live?.tracks.contains(where:{$0.key=="bend"})==true,"English composition includes the bow")
        pet.halt()
        ask("先做一遍星光礼，然后不要拔剑","先不做")
        expect(pet.live==nil,"a negative clause suppresses the whole chain")
        ask("给星光礼绑定手势","开启视觉")
        HandDiagnostics.verify(app,fresh,root.appendingPathComponent("named-v1.json"),expect)
        expect(app.repertoire.remove("星光礼") && app.repertoire.clear() && app.repertoire.items.isEmpty,"remove local named movements")
        pet.halt()
        // Exercise opt-in imitation, persistence, mirroring and named replay.
        // These are synthetic 8 Hz arm angles, never camera observations.
        let low=ImitationArmAngles(upper:0.15,elbow:0.08)
        let high=ImitationArmAngles(upper:2.3,elbow:0.35)
        var frames=[ImitationKeyframe]()
        for i in 0...32 {
            let pose=ImitationPose(left:low.interpolated(to:high,fraction:min(1,Float(i)/10)),right:ImitationArmAngles(upper:-0.15,elbow:-0.08))
            frames.append(ImitationKeyframe(time:Double(i)/8,pose:pose))
        }
        let observed=ImitationClip(mapping:.anatomical,keyframes:frames)
        let slot=app.demonstrationFile!
        expect(app.lesson.memory.receive(observed) && !FileManager.default.fileExists(atPath:slot.path),"observing an arm demonstration does not save it")
        ask("回放示范","我试试")
        expect(pet.arms.active && app.lastDemonstration==observed && app.context.lastProgram==nil,"replayed numeric demonstration, no script substitution")
        pet.halt()
        ask("镜像回放","我试试")
        expect(pet.arms.active && app.lastDemonstration==observed.mirrored,"replayed mirror image")
        pet.halt()
        ask("把这段示范叫做晨星","已经记在本机")
        let mirror=Repertoire(file:root.appendingPathComponent("named-v1.json")).find("晨星")
        expect(mirror?.program==nil && mirror?.demonstration==observed.mirrored && !FileManager.default.fileExists(atPath:slot.path),"reopened the exact mirrored clip under its given name")
        ask("记住这段示范","记在本机")
        expect(DemonstrationMemory(file:slot).current==observed && app.lesson.memory.forget(),"separate opt-in for the original observed clip")
        app.lastDemonstration=nil;ask("做一遍晨星","我试试")
        expect(pet.arms.active && app.lastDemonstration==observed.mirrored,"independent named clip survived removal of the source")
        pet.halt();app.lastDemonstration=nil
        ask("先做一遍晨星，然后鞠躬","我试试")
        expect(pet.arms.active && app.sequence.queue.count==1,"taught clip followed by another action")
        pet.arms.advance(now()+6.5,0.045)
        for _ in 0..<20 {pet.arms.advance(now()+7,0.045)}
        app.sequence.tick(app)
        expect(app.sequence.queue.isEmpty && pet.live?.tracks.contains(where:{$0.key=="bend"})==true,"second action follows the end of arm playback")
        pet.halt();app.lastDemonstration=nil
        ask("先做一遍晨星，然后拔剑挥砍","我试试")
        app.freeze();app.sequence.tick(app)
        expect(!pet.arms.active && pet.live==nil && app.sequence.queue.isEmpty,"stop cancels all remaining steps")
        expect(app.repertoire.clear() && Repertoire(file:root.appendingPathComponent("named-v1.json")).items.isEmpty,"named gestures erased on disk")
        let brain=pet.cortex,until=Date().addingTimeInterval(1.3)
        while until.timeIntervalSinceNow>0 {
            pet.cortex.hear(0.69);pet.tick()
            RunLoop.main.run(until:Date().addingTimeInterval(0.035))
        }
        expect(brain.updates>0 && brain.last.ms>0,"live trained neural readout responds to synthetic sound")
        brain.panel.activity(brain.last.regions)
        brain.panel.update(brain.last.report,ms:brain.last.ms,enabled:true,mode:brain.mode)
        snap(brain.panel.reviewView,"cortex")
        fresh.present();snap(app.goalPanel.reviewView,"mind")
        let train=fresh.learner
        let n=train.memo.skills.count
        train.undo();train.flush()
        expect(MotorMemo.read(path).skills.count==n-1,"single-step undo persisted")
        if let problem=seed.skills.last?.problem {
            // A new session can work on the undone target. Exercise real idle
            // scheduling without waiting for the wall-time curiosity interval.
            let another=AutonomousMind(app,store:path,settings:settings)
            app.mind=another
            another.learner.observe(problem.script)
            let rehearseTime=max(center,now()+4)
            // The policy can first attend to the synthetic sound above.
            // Continue advancing the clock until it settles on a real action.
            var chosenAfter=0.0
            for i in 0...400 {
                another.step(at:rehearseTime+G(i)*0.1)
                if another.learner.busy {chosenAfter=Double(i)*0.1;break}
                if pet.live != nil {pet.halt()}
            }
            print("Trial initiation, simulated seconds",chosenAfter,another.lastInitiative)
            expect(another.lastInitiative=="practice" && another.learner.busy,"autonomously started rehearsal of observed movement")
            wait(110){!another.learner.busy}
            print("Rehearsal",another.learner.stage,another.learner.tried,"versions",another.learner.lastError)
            another.learner.flush()
            expect(another.learner.memo.latest(problem.id) != nil && MotorMemo.read(path).skills.count==n,"real independent skeleton verified a better version and persisted it")
            if problem.id=="rtoforehead" {
                let item=another.learner.memo.latest(problem.id)
                print("Transferred",item?.source ?? "none",item?.after.score ?? 0)
                expect(item?.source=="经验迁移" && (item?.after.score ?? 0)>0.89 && another.learner.tried==1 && !another.learner.usedCoach,"right forehead learned from a left-hand skill in one trial")
                ask("展示新动作","我试试。")
                ask("为什么做这个","以前练过")
            }
            let restored=PracticeCuriosity.restored(MotorMemo.read(path).learningHistory)
            expect(restored.totalCompleted>=1 && restored.lastGoal==problem.id,"real learning progress saved only after verified rehearsal")
            another.present();snap(app.goalPanel.reviewView,"practiced")
            another.learner.clear();another.learner.flush()
            expect(MotorMemo.read(path).skills.isEmpty && MotorMemo.read(path).learningHistory==nil,"forget the test memories")
        }
        // Start from a completely blank slate, without an observed problem,
        // an invitation or a camera frame. Advance the real policy clock.
        pet.halt();pet.wandering=true
        let beforeBlankLaunch=now()
        let spontaneous=AutonomousMind(app,store:root.appendingPathComponent("blank.json"),settings:settings)
        app.mind=spontaneous
        var chose=Set<String>(),lastCount=0
        let startTime=now()
        for i in 0...5200 {
            spontaneous.step(at:startTime+G(i)*0.1,chatVisible:false)
            if spontaneous.initiativeCount>lastCount {
                lastCount=spontaneous.initiativeCount
                let label=spontaneous.lastInitiative
                if label=="practice" && spontaneous.learner.busy {chose.insert(label);spontaneous.learner.cancel()}
                if label=="sketch" && spontaneous.drawingIndependently {
                    chose.insert(label)
                    let elapsed=startTime+G(i)*0.1-beforeBlankLaunch
                    print("IDLE sketch",elapsed,pet.reach.art?.title ?? "missing")
                    expect(elapsed>=110,"idle sketch respects the initial cooldown")
                    expect(pet.reach.art?.title==StarRequest.Subject.neural.zh && (pet.reach.art?.duration ?? 0)>1,"spontaneous artwork uses the activity of the regional network")
                    expect(!app.sight.enabled && !app.ear.active && !app.talk.active,"spontaneous artwork starts without using a camera, voice or model")
                    spontaneous.setSketch(false)
                    expect(!spontaneous.drawingIndependently && !spontaneous.canSketch,"disabling idle sketch stops only a self-initiated trace")
                }
                if label=="explore" {chose.insert(label)}
                if label=="stretch" && pet.live != nil {chose.insert(label)}
                pet.halt()
            }
            if chose.count>=4 {break}
        }
        print("Blank-state activity with synthetic time",chose.sorted())
        expect(chose.contains("practice") && chose.contains("explore"),"idle character independently starts rehearsal and explores")
        expect(chose.contains("sketch"),"idle policy can select a drawing from the regional network")
        expect(!spontaneous.hasInvitation && !spontaneous.learner.usedCoach,"silent idle trial without a conversation or cloud model")
        spontaneous.learner.cancel();spontaneous.learner.flush()
        expect(!app.sight.enabled && !app.ear.active && app.brain.process==nil && !app.voice.hasPendingSpeech,"no camera, microphone, audio output or dialogue model")
        app.freeze();app.sequence.clear()
        let gestureBefore=app.revision
        ask("自己编个招呼","我试试。")
        wait(90){!spontaneous.studio.busy}
        let a=spontaneous.studio.last
        print("CREATIVE",a?.descriptionZH ?? "-",a?.score.score ?? -1,spontaneous.studio.attempts)
        expect(a?.score.valid==true && (a?.score.score ?? 0)>=0.74 && app.revision==gestureBefore+1 && a?.script==app.context.lastProgram,"novel gesture passes measured body rehearsal before play")
        ask("你怎么编的","实测得分")
        ask("做得好","记下")
        expect(max(spontaneous.learner.score("greetSoft"),spontaneous.learner.score("greetBrisk"))>0,"feedback influences next creative rhythm")
        ask("做得好","记下")
        let style=GreetingPreference.restore(spontaneous.learner.memo.greetingPreference)
        expect(style.uniqueRecentRatings==1 && spontaneous.studio.style==style,"only one style update per actual demonstration")
        ask("把这个动作记为晴天")
        expect(app.repertoire.find("晴天")?.program==a?.script,"explicitly naming an improvised greeting persists its exact tracks")
        ask("Improvise a greeting","Let me try.")
        wait(90){!spontaneous.studio.busy}
        let b=spontaneous.studio.last
        expect(b?.score.valid==true && b?.script != a?.script && spontaneous.studio.history.count==2,"English request produces a different measured gesture")
        ask("自己想个动作","我试试。")
        app.freeze()
        wait(0.35){false}
        expect(!spontaneous.studio.busy && pet.live==nil && spontaneous.studio.history.count==2,"cancelled imagination cannot start a late gesture")
        spontaneous.clearConversation()
        expect(spontaneous.studio.history.isEmpty && app.repertoire.find("晴天") != nil,"only explicitly named gestures survive conversation reset")
        expect(!app.sight.enabled && !app.ear.active && app.brain.process==nil && !app.voice.hasPendingSpeech,"creative turn is local and silent in QA")
        app.freeze()
        for name in ["点头","挥左手","nod","wave your left hand","点头"]{ask(name)}
        let rev=app.revision
        ask("猜下一个动作","挥左手")
        ask("你怎么猜到的","最强关联")
        expect(app.revision==rev && spontaneous.learner.memo.motionPatterns==nil,"prediction never moves or writes without permission")
        ask("记住这个规律","保存在本机")
        spontaneous.learner.flush()
        let learnedSnapshot=MotorMemo.read(root.appendingPathComponent("blank.json"))
        let reload=GreetingPreference.restore(learnedSnapshot.greetingPreference)
        expect(reload==style && learnedSnapshot.motionPatterns != nil,"confirmed numerical pattern and taste survived file round-trip")
        app.freeze()
        ask("就按你猜的做","先问我")
        spontaneous.clearConversation()
        ask("nod");ask("what move comes next","wave my left hand",voice:true)
        let voiceRev=app.revision
        let blocked=app.acceptWords("do the one you predicted",fromEar:true,fast:"please don't")
        expect(blocked && voiceRev==app.revision,"opposite spoken guess confirmation does not execute")
        ask("predict my next move","wave my left hand")
        ask("就按你猜的做","好")
        expect(app.revision==voiceRev+1 && app.context.lastProgram==Cue("挥左手")?.code,"execute only the explicitly confirmed prediction")
        ask("就按你猜的做","先问我")
        ask("忘记动作规律","清除")
        expect(spontaneous.motionPrediction.network.size==0 && spontaneous.learner.memo.motionPatterns==nil,"remove learned action patterns")
        expect(spontaneous.studio.style.uniqueRecentRatings==1,"forget patterns without losing distinct style memory")
        app.freeze()
        let phraseRevision=app.revision
        ask("教你说法，右手收成小石头 = 右手握拳","握拳")
        expect(app.revision==phraseRevision && app.choices.waiting,"personal phrasing cannot move the body until confirmed")
        ask("对")
        expect(app.context.lastProgram==Cue("右手握拳")?.code && app.revision==phraseRevision+1 && app.choices.teaching?.revision==app.revision,"confirmed example binds to the correct hand")
        ask("记住这种说法")
        wait(14){!app.choices.saving}
        expect(app.choices.storedResult == .saved,"save an explicitly confirmed wording on this machine")
        app.freeze()
        let afterLesson=app.revision
        ask("右手收成小石头","我记得这句")
        expect(app.revision==afterLesson && app.choices.waiting,"remembered wording works directly but only asks")
        ask("不是")
        expect(app.revision==afterLesson && !app.choices.active,"declining an exact lesson is inert")
        let confused=app.acceptWords("右手收成小石头",fromEar:true,fast:"左手收成小石头")
        expect(confused && !app.choices.waiting && app.revision==afterLesson,"different recognized sides never substitute the learned phrase")
        ask("猜动作，右手收成小石头")
        wait(14){!app.choices.loading}
        expect(app.choices.waiting && app.revision==afterLesson && app.transcript.string.contains("我记得这句"),"personal meaning without unrequested movement")
        ask("对")
        expect(app.context.lastProgram==Cue("右手握拳")?.code && app.revision==afterLesson+1,"new confirmation uses the learned phrase")
        ask("忘记全部说法")
        wait(14){!app.choices.saving}
        expect(app.choices.storedResult == .forgotten && !FileManager.default.fileExists(atPath:root.appendingPathComponent("Language/phrases-v2.json").path),"wipe personal wording and verify deletion on disk")
        app.freeze()
        ForecastDiagnostics.verify(expect)
        RewardChecks.verify(app,expect,snap)
        PairChecks.verify(app,expect,snap)
        ArmLearningChecks.verify(app,expect,snap)
        StarTrialChecks.verify(app,expect,snap)
        PathTrialChecks.verify(app,expect,snap)
        InertiaChecks.verify(app,expect,snap)
        DuetTrialChecks.verify(app,expect,snap)
        GestureJournalChecks.verify(app,expect,snap)
        RuleChecks.verify(app,expect,snap)
        PlayChecks.verify(app,expect,snap)
        CellChecks.verify(app,expect,snap)
        print(tests,"checks,",failures,"failures");fflush(stdout)
        return failures==0 ? 0:1
    }
}
