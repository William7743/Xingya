import AppKit
import SceneKit
import simd

enum ArmLearningChecks {
    static func verify(_ app:Companion,_ test:(Bool,String)->Void,_ snap:(NSView,String)->Void){
        precondition(app.pet.testing && app.isStartup)
        let pet=app.pet!,lesson=app.armLesson
        guard let root=app.demonstrationFile?.deletingLastPathComponent() else {test(false,"isolated reach store");return}
        let file=root.appendingPathComponent("Arm/arm-v1.json")
        let fm=FileManager.default
        var time=now(),ticks=0
        func tick(_ n:Int,_ hz:Double=60) {
            for _ in 0..<n {autoreleasepool {
                time+=G(1/hz);ticks+=1;pet.tick(at:time)
            }}
        }
        func wait(){
            let until=ProcessInfo.processInfo.systemUptime+15
            while lesson.learning && ProcessInfo.processInfo.systemUptime<until {RunLoop.main.run(until:Date().addingTimeInterval(0.005))}
        }
        func sentence(_ s:String,_ fast:String?=nil,final:Bool=true)->Bool {
            app.acceptWords(s,fromEar:fast != nil,fast:fast ?? "",nativeFinal:fast != nil && final)
        }
        func shot(_ name:String){
            guard CommandLine.arguments.contains("--review-images") else{return}
            let view=SCNRenderer(device:nil,options:nil)
            view.scene=pet.body.scene;view.pointOfView=pet.body.camera
            view.prepare(pet.body.scene,shouldAbortBlock:nil);SCNTransaction.flush()
            let im=view.snapshot(atTime:Double(ticks)/60,with:NSSize(width:1088,height:800),antialiasingMode:.multisampling2X)
            if let d=im.tiffRepresentation,let b=NSBitmapImageRep(data:d),let png=b.representation(using:.png,properties:[:]){
                try? png.write(to:URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent(name+".png"))
            }
        }
        app.freeze();pet.lastTick=time
        pet.wandering=false;pet.nap=false
        let zh="空间动作 右手从左下角到右上角，再向前一点"
        let eng="Space move, left hand from bottom right to top left then a bit forward"
        let text="右手先向外，再向上，最后向前"
        let left="空间动作 左手从左下角到右上角，再向前一点"
        let room=lesson.view()
        test(!lesson.hasWeights && !fm.fileExists(atPath:file.path) && !lesson.state.locked,"isolated reach study starts empty")
        snap(room.reviewView,"arm-empty")
        let r=app.revision
        test(sentence("空间动作 打开终端") && !lesson.learning && !pet.busy && app.revision==r,"claimed invalid spatial text stays outside desktop tools")
        test(sentence(zh,left) && !lesson.learning && app.revision==r,"conflicting spoken hand cannot move or train")
        test(sentence("学习伸手","学习伸手") && !lesson.learning,"voice cannot replace the arm model")
        let started=lesson.startTraining()
        app.freeze();RunLoop.main.run(until:Date().addingTimeInterval(0.12))
        test(started && !lesson.learning && !lesson.hasWeights && lesson.stopped,"cancelling isolated practice prevents a late commit")
        test(sentence("学习伸手") && lesson.learning,"deliberately start random joint exploration")
        snap(room.reviewView,"arm-practicing")
        wait()
        guard let first=lesson.calibration else{test(false,"actual arm model trained");return}
        print("ARM model",first.trials,"exploration",first.model.inverseCount,"inverse samples",first.model.parameterCount,"trained parameters",first.checks,"checks mm",first.untouchedMM,first.initialMM,first.guidedMM,"worst",first.worstMM,"ms",first.durationMS)
        test(first.usable && first.guidedMM<1 && first.initialMM<first.untouchedMM && !fm.fileExists(atPath:file.path),"trained model improves both-arm endpoints without automatic persistence")
        snap(room.reviewView,"arm-ready")
        test(!lesson.directSpeech && sentence(zh,zh) && room.voiceDraft==zh && lesson.active==nil,"all vocal spatial paths default to editable drafts even when both transcripts match")
        if let direct=room.reviewView.subviews.first(where:{$0.identifier?.rawValue=="reach-direct"}) as? NSButton {
            direct.state = .on;_=direct.sendAction(direct.action,to:direct.target)
            test(lesson.directSpeech && lesson.active==nil && room.voiceDraft==zh,"the explicit opt-in switch never executes a pending draft")
        }else{test(false,"the opt-in voice control is addressable")}
        room.clearVoiceDraft()
        let small="空间动作右手向左"
        let ask="Airpath left-hand up"
        test(sentence(small,small) && lesson.active==nil && room.voiceDraft==small,"missing question mark cannot turn an isolated spoken direction into motion")
        snap(room.reviewView,"arm-draft")
        if let field=room.reviewView.subviews.first(where:{$0.identifier?.rawValue=="reach-route"}) as? NSTextField {
            let manuallySent=field.sendAction(field.action,to:field.target)
            let prior=lesson.reflex.updates
            test(manuallySent && lesson.active?.hand == .right && room.voiceDraft==nil,"the draft enters the route grammar only on an explicit field submit")
            tick(70)
            test(sentence("Stop the airpath","Stop the air path") && lesson.active==nil && !pet.reach.engaged && lesson.reflex.updates==prior,"a recognized stop overrides an in-progress route even with joined ASR words")
            field.stringValue="left hand up then left"
            test(sentence(small,small) && room.voiceDraft==nil && field.stringValue=="left hand up then left" && lesson.active==nil,"voice cannot overwrite an unfinished typed route")
            field.stringValue=""
        }else{test(false,"the route entry is addressable")}
        room.clearVoiceDraft()
        test(sentence(ask,"Air path left hand up") && lesson.active==nil && room.voiceDraft=="air path left hand up","orthography repairs are only editable proposals")
        room.clearVoiceDraft()
        test(sentence(ask,"Air path right hand up") && lesson.active==nil && room.voiceDraft==nil,"different sides are never repaired into one route")
        test(sentence(small,small,final:false) && lesson.active==nil && room.voiceDraft==nil,"a duplicated first pass cannot create a draft or movement")
        let bare="Right hand back then up"
        test(sentence(bare,bare) && room.voiceDraft==bare && lesson.active==nil,"bare multi-step speech without an imperative can be an unpunctuated question")
        room.clearVoiceDraft()
        let polite="Please right hand forward then up"
        test(sentence(polite,bare) && lesson.active==nil && room.voiceDraft==nil,"a polite request cannot overrule mismatched movement directions")
        func exercise(_ phrase:String,_ side:LiveReachHand,_ rate:Double=60,_ fast:String?=nil,review:Bool=false) {
            let previous=lesson.completed,valid=sentence(phrase,fast)
            guard let run=lesson.active else{print("UNEXPECTED arm",phrase,lesson.state.notice);test(false,"arm movement started "+phrase);return}
            test(valid && pet.reach.learned === run && run.hand==side && !pet.reach.arm.engaged && pet.reach.art==nil,"learned controllers own only the requested hand "+phrase)
            var recorded=false,sawTip=false,ink=false
            let beginning=ticks
            while !run.finished && ticks-beginning<1800 {
                tick(1,rate)
                if run.aim != nil {sawTip=true}
                if pet.reach.ink.pointCount>5 {ink=true}
                if !recorded && run.progress>=0.81 && run.route.attempted==8 {
                    snap(room.reviewView,"arm-proposal")
                    shot("arm-live-proposal")
                    recorded=true
                }
                if !recorded && run.progress>=0.71 && review {
                    snap(room.reviewView,"arm-route")
                    shot("arm-live")
                    recorded=true
                }
            }
            print("ARM path",phrase,"success",run.successful,"records",run.records.count,"mm",run.errorMM ?? -1,"max",run.maxMM,"rate",run.peakRate,"Hz",rate,"updates",lesson.lastUpdates,"reason",run.reason)
            test(run.successful && lesson.completed==previous+1 && lesson.lastUpdates>0 && (run.errorMM ?? 100)<1 && run.peakRate<5,"actual fingertip used to refine the inverse map "+phrase)
            test(sawTip && ink && !pet.reach.engaged && pet.reach.ink.pointCount==0 && !lesson.state.saved,"eye target and ink follow a measured tip and release "+phrase)
            if review {snap(room.reviewView,"arm-complete")}
            if run.route.attempted==8 {snap(room.reviewView,"arm-finished-proposal")}
        }
        tick(10);exercise(zh,.right,60,nil,review:true)
        exercise(eng,.left,30)
        exercise(text,.right,60)
        exercise(zh,.right,24,zh)
        exercise("请空间动作右手向左",.right,60,"请空间动作右手向左")
        exercise(polite,.right,60,polite)
        exercise("请左手向外再向上",.left,60,"请左手向外再向上")
        exercise("空间动作 右手从左下角沿弧线到右下角",.right,60)
        exercise("用左手试一条新路线",.left,60)
        test(lesson.lastRoute?.attempted==8,"compare eight curves using the learned body model")
        test(sentence("刚才伸得准吗") && app.transcript.string.contains("均方根偏差"),"describe recent motor error from measurements")
        let priorCompletion=lesson.completed,priorChanges=lesson.reflex.updates
        test(sentence(zh) && lesson.active != nil,"start interruptible trajectory")
        tick(82);app.freeze();tick(45)
        test(lesson.stopped && lesson.completed==priorCompletion && lesson.reflex.updates==priorChanges && !pet.reach.engaged && !lesson.canPractice(at:time+750),"interruption never reinforces a partial reach or schedules an idle repeat")
        test(sentence("记住伸手练习","记住伸手练习") && !fm.fileExists(atPath:file.path),"voice does not authorize trained weights on disk")
        test(sentence("记住伸手练习") && fm.fileExists(atPath:file.path) && lesson.state.saved,"explicit save persists learned coefficients")
        let restored=ArmLearning(app,file:file)
        test(restored.hasWeights && restored.reflex.updates==priorChanges && restored.completed==priorCompletion && restored.state.saved,"arm memory survives a separate controller instance")
        let bytes=(try? Data(contentsOf:file)) ?? Data()
        let body=String(data:bytes,encoding:.utf8) ?? ""
        test(bytes.count>0 && bytes.count<65536 && !body.contains(zh) && !body.contains("points") && !body.contains("trajectory") && !body.contains("route"),"save contains no command strings or trajectories")
        let data=Data("{\"schema\":1}".utf8)
        test((try? ArmJournal.decode(data))==nil && (try? ArmJournal.decode(Data(repeating:0,count:66000)))==nil,"malformed or oversized arm files are refused")
        let broken=root.appendingPathComponent("Arm/not-a-model.json")
        try? PrivateLearningFile(url:broken).saveData(data)
        let invalid=ArmLearning(app,file:broken)
        test(invalid.state.locked && !invalid.hasWeights && !invalid.save() && (try? Data(contentsOf:broken))==data,"corrupt model untouched when loading fails")
        let previousChanges=lesson.reflex.updates
        test(lesson.startTraining(),"retraining can be cancelled")
        lesson.stopTraining()
        test(lesson.reflex.updates==previousChanges && lesson.state.saved && lesson.hasWeights,"cancelled retraining preserves prior learning")
        let ok=lesson.invent(left:true,independent:true)
        let explanation=lesson.explain(false)
        test(ok && lesson.isIndependent && explanation.contains("八条路线"),"self-selected practice can report the basis of its choice")
        if let run=lesson.active {tick(90);app.freeze();test(run.aborted && !lesson.isIndependent,"explicit stop overrides autonomous practice")}
        test(sentence("忘记伸手练习") && !fm.fileExists(atPath:file.path) && !lesson.hasWeights && lesson.reflex.updates==0,"explicit forget removes coefficients on disk and in memory")
        test(!lesson.directSpeech && room.voiceDraft==nil,"forgetting the reach disables session-only voice control and discards drafts")
        test(sentence(eng),"first explicit path may train in the background")
        wait()
        test(lesson.hasWeights && lesson.active?.hand == .left,"queued path runs only after fresh two-arm checks")
        // Step the actual initiative policy without calling invent() ourselves.
        // Other choices are interrupted, so no headless conversations, cloud
        // requests or interactive exercise sessions are opened by this test.
        if let queued=lesson.active {
            for _ in 0..<750 {if queued.finished {break};tick(1,30)}
            test(queued.successful && lesson.lastUpdates>0,"the newly trained route reaches and improves the online model")
        }
        let suite="local.xingya.reachcheck."+UUID().uuidString
        let prefs=UserDefaults(suiteName:suite)!
        prefs.set(true,forKey:"noCoach")
        defer{prefs.removePersistentDomain(forName:suite)}
        pet.halt();pet.over=false;pet.wandering=true
        let autonomous=AutonomousMind(app,store:root.appendingPathComponent("arm-idle.json"),settings:prefs)
        app.mind=autonomous
        let idleStart=now(),sinceExercise=lesson.lastExercise
        var changed=0,elapsed=G(-1)
        let baseline=lesson.reflex.updates
        for index in 0...15500 {
            let t=idleStart+G(index)*0.1
            autonomous.step(at:t,chatVisible:false)
            if lesson.isIndependent {elapsed=t-sinceExercise;break}
            if changed != autonomous.initiativeCount {
                changed=autonomous.initiativeCount
                if autonomous.learner.busy {autonomous.learner.cancel()}
                pet.halt()
            }
        }
        print("ARM initiative",autonomous.lastInitiative,"virtual interval",elapsed,"choices",autonomous.initiativeCount,
              "rates",lesson.lastRoute?.usedCortex ?? false,"fly",lesson.lastRoute?.usedFly ?? false)
        test(elapsed>285 && autonomous.lastInitiative=="practiceReach" && lesson.isIndependent && lesson.lastRoute?.attempted==8,"the real idle policy schedules self-chosen routes after the cooldown")
        test(lesson.lastRoute?.usedCortex==true && lesson.lastRoute?.usedFly==true,"the selected idle route consumes both regional activity and the fly heading")
        if let run=lesson.active {
            tick(77)
            autonomous.setEnabled(false)
            test(run.aborted && lesson.active==nil && !lesson.isIndependent && lesson.reflex.updates==baseline,"pausing initiative stops the self-selected reach without reinforcing an unfinished movement")
        }
        autonomous.learner.cancel();autonomous.learner.flush()
        app.freeze();lesson.close();_=lesson.forget()
        test(!app.ear.active && !app.sight.enabled && !app.talk.active && !pet.busy && app.brain.process==nil,"arm experiments stayed local without real sensors, audio or computer tasks")
    }
}
