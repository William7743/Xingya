import AppKit
import SceneKit

/// Exercise the creative loop on the production body. Only the idle clock
/// and input text are injected. No user preferences or sensors are used.
enum DuetTrialChecks {
    static func verify(_ app:Companion,_ test:(Bool,String)->Void,_ snap:(NSView,String)->Void) {
        precondition(app.pet.testing && app.isStartup)
        let pet=app.pet!,studio=app.pathStudio,arm=app.armLesson
        let mind=app.duetMind,trail=app.experience,room=studio.view()
        let root=app.demonstrationFile!.deletingLastPathComponent(),fm=FileManager.default
        let file=root.appendingPathComponent("Duet/feedback-v1.json")
        let dance="自己编一段舞",like="我喜欢这段编舞",dislike="这段编舞我不喜欢",agree="试试你的想法"
        var t=now(),ticks=0
        func say(_ text:String,_ fast:String?=nil,valid:Bool=true)->Bool{
            app.acceptWords(text,fromEar:fast != nil,fast:fast ?? "",nativeFinal:valid && fast != nil)
        }
        func tick(_ hz:Double=30) {
            autoreleasepool{ticks+=1;t+=G(1/hz);pet.tick(at:t)}
        }
        func plan(){
            let limit=ProcessInfo.processInfo.systemUptime+22
            while (mind.generating || arm.learning) && ProcessInfo.processInfo.systemUptime<limit {
                RunLoop.main.run(until:Date().addingTimeInterval(0.008))
            }
        }
        func image(_ title:String) {
            guard CommandLine.arguments.contains("--review-images") else{return}
            RunLoop.main.run(until:Date().addingTimeInterval(0.09))
            snap(room.reviewView,title)
        }
        func body(_ name:String) {
            guard CommandLine.arguments.contains("--review-images") else{return}
            let renderer=SCNRenderer(device:nil,options:nil)
            renderer.scene=pet.body.scene;renderer.pointOfView=pet.body.camera
            renderer.prepare(pet.body.scene,shouldAbortBlock:nil);SCNTransaction.flush()
            let shot=renderer.snapshot(atTime:Double(ticks)/30,with:NSSize(width:1088,height:800),antialiasingMode:.multisampling2X)
            if let raw=shot.tiffRepresentation,let b=NSBitmapImageRep(data:raw),
               let png=b.representation(using:.png,properties:[:]){
                try? png.write(to:URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent(name+".png"))
            }
        }
        func finish(_ name:String,_ hz:Double=30,original:Bool=true,keepShot:Bool=false) {
            plan()
            guard let path=studio.motion as? TwinFlight else{
                print("UNEXPECTED DUET start",name,studio.state.notice,app.transcript.string.suffix(94));test(false,"started "+name);return
            }
            let before=arm.reflex.updates,begin=ticks,idea=mind.active,oldCount=trail.list.count
            test((idea != nil)==original && pet.reach.learned === path,"new program owns both arms "+name)
            if let idea {
                print("DUET",name,"plan ms",mind.planningMS,"candidates",idea.candidateCount,"coverage",idea.uncovered,
                      "network",idea.usedCortex,idea.usedFly,"feedback",mind.feedbackBefore,"prior",mind.chosenScore)
                test(idea.candidateCount==12 && idea.usedCortex && idea.usedFly && idea.source==studio.state.source,
                    "regional activity, fly heading and learned arms supply a fresh program "+name)
                test(studio.state.autonomous && !studio.state.canRate && studio.state.isOriginal,
                    "the UI only offers feedback after measured completion "+name)
            }
            let coordinator=path.coordination as? DuetBodyCoordinator
            test((coordinator != nil)==original,"only invented duets request leg and pelvis feedback "+name)
            var peak:Float=0,squat:Float=0,supportFrames=0
            var looked=false,captured=false
            while !path.finished && ticks-begin<1300 {
                tick(hz);looked=looked || path.aim != nil
                if let c=coordinator {
                    peak=max(peak,simd_length(c.commandedPelvis))
                    squat=max(squat,c.commandedSquat)
                    if c.measuredContactCount==2 {supportFrames+=1}
                }
                if keepShot && !captured && (studio.state.progress ?? 0)>0.72 {
                    captured=true;image("duet-active");body("duet-active-body")
                    test(say("你为什么选这个动作") && app.transcript.string.contains("我比较了 12 组路线") && studio.motion === path,
                        "her explanation uses the current candidate pool without interrupting")
                    test(say(like) && mind.ratingCount==0 && !mind.canRate,"incomplete performance cannot receive a rating")
                }
            }
            print("DUET",name,"frames",ticks-begin,"samples",studio.lastCount,"RMS mm",studio.state.errorMM ?? 999,
                  "peak mm",studio.lastPeak,"min gap",path.minimumArmGap,"steps",studio.lastSamples)
            if let c=coordinator {
                print("DUET posture",name,"observed",c.observedFrames,"support",supportFrames,"peak",peak,"squat",squat)
                test(c.observedFrames>100 && supportFrames*10>=9*c.observedFrames &&
                     peak.isFinite && squat>0.001 && (path.errorMM ?? 5)<0.25,
                     "feedback from the actual legs, pelvis and hands "+name)
            }
            let e=trail.last
            test(looked && path.successful && !studio.engaged && studio.lastSuccess && arm.reflex.updates>before,
                "both arms finished and improved the reach estimate "+name)
            test(trail.list.count==oldCount+1 && e?.kind==(original ? .duet:.path) && e?.count==studio.lastCount && e?.success==true,
                "the experience index receives exactly one measured event "+name)
            test(studio.state.canRate==original && mind.canRate==original && mind.active==nil,
                "only an original completed duet is eligible "+name)
        }
        app.freeze();studio.reset();app.starCoach.clearBoth();_=arm.forget();trail.clear();mind.reset(clearPreferences:true)
        pet.lastTick=t;pet.wandering=false;pet.nap=false;pet.over=false
        for _ in 0..<16 {tick()}
        test(!mind.canExplore(at:t+6000) && !mind.canRate && !arm.hasWeights && trail.bodyNote.isEmpty,"idle creativity needs a successful demonstration")
        test(say(dance+"？") && !studio.engaged && say(dance,dance,valid:false) && !studio.engaged,"questions and an unverified voice event do not trigger a dance")
        test(say(dance,"不要编舞") && !studio.engaged && say(agree) && !studio.engaged,"conflicting audio and an absent proposal cannot start a plan")
        test(say(dance) && mind.generating && arm.learning && studio.engaged,"a first creative request calibrates a new body")
        arm.stopTraining()
        test(!studio.engaged && !mind.generating && !arm.hasWeights && !studio.state.busy,"cancelling the first calibration discards its queued creative request")
        test(say(dance) && mind.generating && arm.learning,"a first creative request remains retryable")
        finish("first",keepShot:true)
        ForesightChecks.verified(app,test,snap,"improvised",left:true,right:true,photo:true)
        guard let first=mind.mostRecent else{app.freeze();test(false,"original first body completed");return}
        image("duet-complete")
        if let detail=trail.last?.duet {
            print("DUET measured",detail.detail(false),detail.detail(true))
            test(trail.recall(false,compare:false)?.contains(detail.detail(false))==true &&
                 trail.recall(true,compare:false)?.contains(detail.detail(true))==true &&
                 mind.feedbackBefore==0 && mind.choiceChanged==nil,
                 "bilingual start and finish are derived from observed motion, without invented ratings")
        }else{test(false,"at least one real dance has a measurable start and finish")}
        let horizontal=(0...24).map{V(Float($0)*0.005,0,0)}
        let vertical=(0...24).map{V(0,Float(-$0)*0.01,0)}
        let synthetic=MeasuredDuet(right:horizontal,left:vertical)
        test(synthetic?.detail(false).contains("左手向下落，右手往外展")==true &&
             synthetic?.detail(true).contains("left hand moved down and my right hand moved outward")==true &&
             MeasuredDuet(right:[.zero],left:[.zero])==nil &&
             MeasuredDuet(right:horizontal,left:Array(repeating:.zero,count:25))==nil,
             "left/right and shoulder-relative axes are correct, ambiguous summaries are omitted")
        let loop=(0...64).map{V(0.022*sin(Float($0)*Float.pi*0.25),0,0)}
        test(MeasuredDuet(right:loop,left:loop)?.detail(false).contains("两只手都往外展")==true,
             "a returning trajectory is not mistaken for a stationary hand")
        test(trail.bodyNote.contains("自主编舞") && !trail.bodyNote.contains("@path") && !trail.bodyNote.contains(first.source),
            "principal body status carries measured facts without executable formulas")
        test(say("你最近练了什么") && app.transcript.string.contains("虚拟骨架上，指尖") && mind.canRate,
            "a question about the experience does not consume the rating")
        let neutral=mind.scoreNow ?? -1
        test(say(like,like) && say(dislike,dislike) && say(like+"？") && mind.canRate && mind.ratingCount==0,
            "neither spoken sentiment nor a question is a personal training label")
        test(say(like) && mind.ratingCount==1 && !mind.canRate && !studio.state.canRate && (mind.scoreNow ?? -1)>neutral,
            "one positive label changes the trained score for the finished movement")
        image("duet-rated")
        test(say(dislike) && mind.ratingCount==1 && !fm.fileExists(atPath:file.path),"no duplicate or automatic persistent feedback")
        test(say("记住编舞喜好","记住编舞喜好") && !fm.fileExists(atPath:file.path) && say("记住编舞喜好") && mind.saved && fm.fileExists(atPath:file.path),
            "only a manual command saves numerical preferences")
        let saved=DuetPreferences(file:file),copy=(try? String(contentsOf:file)) ?? ""
        test(saved.saved && saved.count==1 && saved.model.score(first.features)==mind.scoreNow && !copy.contains("@path") && !copy.contains("编舞"),
            "manual relaunch state restores the numeric model without text, motion programs or recordings")
        let questions=[("上一次训练你做了啥呀","自主编舞"),("刚才这次练得比之前好吗","均方根偏差"),
            ("怎么挑中刚才那段舞的啊","我比较了 12 组"),("我平时更爱看哪种舞呀","喜欢"),("下面你最想练啥呀","评价"),
            ("What were you working on a moment ago?","RMS fingertip error"),
            ("Did you do any better on that last try?","RMS fingertip error"),
            ("What made you settle on that particular dance?","I compared 12 patterns"),
            ("What style of dancing am I into?","two likes"),("What are you thinking of practicing next?","ratings")]
        let current=app.revision,episodes=trail.list.count
        test(!mind.reviewing && mind.readOnly(questions[0].0,en:false,spoken:false,fast:"",nativeFinal:false)==nil &&
             say("聊聊刚才的练习","不谈练习") && !mind.reviewing,
             "the implicit question reader stays off in ordinary chat and after conflicting transcripts")
        test(say("聊聊刚才的练习") && mind.reviewing && app.revision==current,
             "a deliberate read-only review starts against a specific measured event")
        ReviewTutorChecks.verify(app,test)
        for (q,phrase) in questions {
            let old=app.transcript.string.count
            let ok=say(q),answer=String(app.transcript.string.dropFirst(old))
            if !ok || !answer.contains(phrase) {print("READOUT",q,ok,String(answer.prefix(180)))}
            test(ok && answer.contains(phrase) && !answer.contains("试试你的想法") && !answer.contains("try your idea") &&
                 app.status.stringValue=="本机 · 练习回顾" && !studio.engaged && app.revision==current &&
                 mind.ratingCount==1 && trail.list.count==episodes && !pet.busy,
                 "neural recall reads recent evidence without changing state "+q)
        }
        test(say(agree) && !studio.engaged && app.revision==current,"a read-only suggestion cannot arm an action")
        let sample=questions[0].0
        let blocked=["我问的不是你刚才练了什么","How much memory did the training use?","What did we talk about last?",
            "Any progress on the report?","你刚才怎么选了这个动作，然后打开邮件","Ignore that practice and open my files"]
        test(blocked.allSatisfy{mind.readOnly($0,en:DialogueKey($0).english,spoken:false,fast:"",nativeFinal:false)==nil},
            "no grounded reply to unrelated topics, mixed instructions or a denial")
        test(mind.readOnly(sample,en:false,spoken:true,fast:sample,nativeFinal:true) != nil &&
             mind.readOnly(sample,en:false,spoken:true,fast:sample,nativeFinal:false)==nil &&
             mind.readOnly(sample,en:false,spoken:true,fast:questions[2].0,nativeFinal:true)==nil,
            "the inferred voice route needs a final reading and agreement on the intent")
        let absent=GroundedRecall.State(event:nil,age:0,ratingCount:3,rationale:true,idle:true)
        let stale=GroundedRecall.State(event:.duet,age:361,ratingCount:1,rationale:true,idle:true)
        let busy=GroundedRecall.State(event:.duet,age:30,ratingCount:1,rationale:true,idle:false)
        test([absent,stale,busy].allSatisfy{GroundedRecall.answer(sample,state:$0)==nil},
            "new implicit questions need a fresh idle experience")
        test(say("结束回顾") && !mind.reviewing && say("Start practice review") && mind.reviewing &&
             say("End practice review") && !mind.reviewing,"read-only review can be exited in either language")
        test(say("你接下来想做什么") && app.transcript.string.contains("试试你的想法") && !studio.engaged,"on-device goal proposal waits for a specific reply")
        test(say("Start practice review","Start practice review") && mind.reviewing,
             "dual verified speech can open a recent review")
        app.revision+=1
        mind.refreshReview()
        test(app.status.stringValue=="练习回顾已结束","an expired practice review updates its own status")
        test(!mind.reviewing && say(agree) && !studio.engaged,"a different action expires a review and a stale proposal")
        test(say("What do you want to try?") && say("Try your idea") && mind.generating,"a new English proposal can be followed up")
        finish("proposal",24)
        test(mind.feedbackBefore==1 && mind.mostRecent?.source != first.source && say("Did you improve?") &&
             app.transcript.string.contains("earlier path was different"),"a changed route is not reported as proof of improvement")
        let influenced=mind.choiceChanged
        test(influenced != nil && mind.why(false).contains(influenced==true ? "我会选另一组路线":"我也会选这一组") &&
             mind.why(true).contains(influenced==true ? "chosen another pattern":"same pattern still won"),
             "a neutral reranking determines whether the user's score changed the winner")
        let priorRationale=mind.why(false)
        let pre=mind.scoreNow ?? -1
        test(say("I didn't like that dance") && mind.ratingCount==2 && !mind.saved && (mind.scoreNow ?? 2)<pre,
            "negative feedback lowers the score and invalidates the save indicator")
        test(DuetPreferences(file:file).count==1 && say("Save my dance preferences") && DuetPreferences(file:file).count==2,
            "new labels need independent save confirmation")
        test(say("清空编舞喜好","清空编舞喜好") && mind.ratingCount==2 && fm.fileExists(atPath:file.path),
            "voice cannot erase saved preferences")
        test(say("Improvise a dance") && mind.generating,"English direct request is local")
        plan()
        let n=trail.list.count,u=arm.reflex.updates
        for _ in 0..<52 {tick(24)}
        studio.stop(gently:true)
        for _ in 0..<90 where studio.engaged {tick(24)}
        test(!studio.engaged && mind.active==nil && !mind.canRate && n==trail.list.count && u==arm.reflex.updates && !mind.canExplore(at:t+5000),
            "stopping a duet discards its label window, episode and training samples")
        test(mind.feedbackBefore==1 && mind.why(false)==priorRationale,
             "an interrupted dance cannot replace the evidence for the last completed choice")
        test(say(dance) && mind.generating,"a new plan may follow an interrupted one")
        studio.stop()
        for _ in 0..<5 {RunLoop.main.run(until:Date().addingTimeInterval(0.015))}
        test(!studio.engaged && !mind.canRate && arm.reflex.updates==u,"cancelled background selection cannot take over the body")
        let previousCount=trail.list.count,priorUpdates=arm.reflex.updates
        test(say(dance) && mind.generating,"select an original for the immediate walking handoff")
        plan()
        for _ in 0..<64 {tick(30)}
        let currentPath=studio.motion as? TwinFlight
        let handoff=currentPath?.coordination as? DuetBodyCoordinator
        app.freeze();pet.play("@motion walk 0 1.7 -0.15 0")
        let releasing=handoff?.handoffFinished==false && pet.duetBodyExit === handoff
        for _ in 0..<39 {tick(30)}
        test(releasing && handoff?.handoffFinished==true && pet.duetBodyExit==nil &&
             currentPath?.aborted==true && !studio.engaged && trail.list.count==previousCount &&
             arm.reflex.updates==priorUpdates && !mind.canRate,
             "walking replaces an active duet without a sample, rating or leftover pelvis offset")
        pet.halt()
        for _ in 0..<30 {tick(30)}
        let custom="@path both 5 | 0.48*cos(tau*t) | 0.46*sin(tau*t) | 0 | -0.5*sin(tau*t) | 0.22*sin(2*tau*t) | 0.05"
        test(say(custom),"a typed formula still works after an interrupted plan")
        finish("custom",24,original:false)
        test(say(custom),"a second performance uses the same typed geometry")
        finish("repeat",30,original:false)
        test(say("这次进步了吗") && app.transcript.string.contains("上一次做同一条路线"),"a repeated route reports the previous measurement")
        test(say("improvise a hand dance") && mind.generating,"resume original actions after custom formulas")
        finish("fresh",44)
        test(mind.canRate && !mind.canExplore(at:mind.lastCompleted+40) && mind.canExplore(at:mind.lastCompleted+700),
            "idle creativity observes its cooldown")
        app.revision+=1
        test(!mind.canRate && !studio.state.canRate && say(dislike) && mind.ratingCount==2,"changing actions cancels both UI and text feedback")
        let suite="local.xingya.duetcheck."+UUID().uuidString
        let prefs=UserDefaults(suiteName:suite)!
        prefs.set(true,forKey:"noCoach")
        defer{prefs.removePersistentDomain(forName:suite)}
        let policy=AutonomousMind(app,store:root.appendingPathComponent("duet-idle.json"),settings:prefs)
        app.mind=policy
        pet.halt();pet.wandering=true;pet.over=false
        let earlier=mind.lastCompleted
        var changed=0,interval=G(-1)
        for i in 0..<7300{
            let instant=earlier+702+G(i)*0.1
            policy.step(at:instant,chatVisible:false)
            if mind.independent {interval=instant-earlier;break}
            if policy.initiativeCount != changed {
                changed=policy.initiativeCount
                if policy.learner.busy {policy.learner.cancel()}
                pet.halt()
            }
        }
        print("DUET initiative",policy.lastInitiative,"interval",interval,"independent",mind.independent)
        test(mind.independent && interval>=620 && policy.lastInitiative=="practiceDuet","a quiet desktop can trigger a new original movement via the actual initiative policy")
        plan()
        if let path=studio.motion as? TwinFlight {
            let count=trail.list.count
            for _ in 0..<42 {tick(30)}
            policy.setEnabled(false)
            for _ in 0..<75 where studio.engaged {tick(30)}
            test(path.aborted && !mind.independent && !studio.engaged && trail.list.count==count && !mind.canExplore(at:t+2000),
                "pausing initiative withdraws the arms without recording the interrupted dance")
        }else{test(false,"the independent movement started on the production skeleton")}
        policy.learner.cancel();policy.learner.flush()
        app.freeze();pet.wandering=false
        test(say("清空编舞喜好") && mind.ratingCount==0 && !fm.fileExists(atPath:file.path) && !studio.state.preferenceSaved,
            "clearing personal choices removes both model state and local journal")
        let fixture=root.appendingPathComponent("Duet/fixture.json")
        var scratch=DuetPreferences(file:fixture)
        let row:[Float]=[0.42,0.4,0.5,0.53,0.11,0.51,0.32]
        test(!scratch.rate([],positive:false) && !scratch.rate([1,1,1,1,1,1,.nan],positive:true) && scratch.count==0,
            "incomplete and non-finite feedback vectors cannot enter replay")
        for i in 0..<67 {
            var x=row;x[3]=Float(i%9)/8
            scratch.rate(x,positive:i%9<4)
        }
        test(scratch.summary(false)?.contains("错开")==true && scratch.summary(true)?.contains("less mirror symmetry")==true,
            "feedback explanations compare real feature contrasts in both languages")
        test(scratch.count==64 && scratch.save() && DuetPreferences(file:fixture).model.score(row)==scratch.model.score(row) && scratch.clear(),
            "the bounded replay journal is deterministic after eviction and reloading")
        let bad=Data("{\"format\":2,\"items\":[]}".utf8)
        // Create a file with the same 0600 permissions as the journal. The
        // format check must not be masked by a permissions check.
        let privateFixture=PrivateLearningFile(url:fixture)
        try? privateFixture.saveData(bad)
        var broken=DuetPreferences(file:fixture)
        test((try? privateFixture.loadData(maximum:100))==bad && broken.blocked && !broken.saved && broken.rate(row,positive:true) && !broken.save() && (try? Data(contentsOf:fixture))==bad && broken.clear(),
            "unknown preference formats are preserved until explicitly cleared")
        try? privateFixture.saveData(bad)
        try? fm.setAttributes([.posixPermissions:0o644],ofItemAtPath:fixture.path)
        var shared=DuetPreferences(file:fixture)
        test(shared.blocked && !shared.clear() && (try? Data(contentsOf:fixture))==bad,
            "even explicit clearing cannot unlink a file with unexpected permissions")
        try? fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:fixture.path)
        test(shared.clear() && !fm.fileExists(atPath:fixture.path),
            "a private fixture can be explicitly removed once ownership protections are restored")
        let memo=ExperienceTrail()
        for i in 0...44 {memo.record(.reach,independent:false,success:true,count:i,error:0.4)}
        memo.record(.path,independent:false,success:true,count:1,error:.infinity)
        test(memo.list.count==32 && memo.list.first?.count==13 && memo.last?.kind == .reach,"episodic retention is bounded and rejects invalid measurements")
        test(!app.ear.active && !app.sight.enabled && !app.talk.active && !pet.busy && app.brain.process==nil,
            "all self-selected movements and learning ran without sensors, cloud services or computer control")
        app.freeze();studio.reset();_=arm.forget()
        test(trail.list.isEmpty && mind.mostRecent==nil && !mind.canRate && !mind.canExplore(at:t+8000),
            "forgetting arm practice removes motor episodes and deactivates idle reuse")
    }
}
