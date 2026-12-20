import AppKit
import SceneKit
import simd

/// Exercises the production decision loop on the actual rig, with its sensors
/// disabled and its personal store in the diagnostic temporary directory.
enum StarTrialChecks {
    static func verify(_ app:Companion,_ test:(Bool,String)->Void,_ snap:(NSView,String)->Void){
        precondition(app.pet.testing && app.isStartup)
        guard let root=app.demonstrationFile?.deletingLastPathComponent() else{test(false,"isolated star experiment store");return}
        let pet=app.pet!,lesson=app.starCoach
        let room=lesson.view()
        let fm=FileManager.default
        func say(_ text:String,_ other:String?=nil)->Bool{
            app.acceptWords(text,fromEar:other != nil,fast:other ?? "",nativeFinal:other != nil)
        }
        var t=now(),ticks=0
        pet.lastTick=t;app.freeze();pet.wandering=false;pet.nap=false;pet.over=false
        func tick(_ hz:Double){
            autoreleasepool{
                ticks+=1;t+=G(1/hz);pet.tick(at:t)
            }
        }
        func train(){
            let until=ProcessInfo.processInfo.systemUptime+18
            while app.armLesson.learning && ProcessInfo.processInfo.systemUptime<until {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
        }
        func photo(_ label:String){
            guard CommandLine.arguments.contains("--review-images") else{return}
            let scn=SCNRenderer(device:nil,options:nil)
            scn.scene=pet.body.scene;scn.pointOfView=pet.body.camera
            scn.prepare(pet.body.scene,shouldAbortBlock:nil);SCNTransaction.flush()
            let picture=scn.snapshot(atTime:Double(ticks)/30,with:NSSize(width:1088,height:800),antialiasingMode:.multisampling2X)
            if let raw=picture.tiffRepresentation,let bitmap=NSBitmapImageRep(data:raw),
               let png=bitmap.representation(using:.png,properties:[:]){
                try? png.write(to:URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent(label+".png"))
            }
        }
        var sawQuestion=false,sawShift=false,checkedAim=false
        @discardableResult func attempt(_ index:Int,_ hz:Double)->Int{
            guard let f=lesson.flight else{print("UNEXPECTED star",index,lesson.state.notice);test(false,"actual light movement starts");return -1}
            test(pet.reach.learned === f.motion && !app.armLesson.learning && !pet.arms.active,"star motion owns the arm only after calibration")
            let start=ticks
            var pristine=false,nonzero=false,feedback=false
            while !f.finished && ticks-start<4800 {
                tick(hz)
                if f.motion.aim != nil && f.captures>3 {nonzero=true}
                if f.current != f.course.star && f.phase>0 && f.phase<1 {feedback=true}
                if index==0 && !pristine && f.captures>7 {
                    pristine=true
                    let count=f.course.mind.learned
                    test(say("你在想什么") && app.transcript.string.contains("星星") && lesson.flight===f && count==f.course.mind.learned,
                         "an explanation reports the running experiment without taking an action")
                }
                if index==0 && !checkedAim && f.next?.intent == .aim && f.phase>0.26 {
                    checkedAim=true
                    test(f.targetPrediction != nil && f.course.mind.learned>=4,"visible forecast exists before the aimed outcome")
                    snap(room.reviewView,"star-aim");photo("star-body")
                }
                if index==2 && !sawQuestion && f.next?.intent == .verify {
                    sawQuestion=true
                    test(say("为什么又试了一次") && app.transcript.string.contains("预想的差很多") && lesson.flight===f,"the surprise is explained while awaiting independent repeat evidence")
                    snap(room.reviewView,"star-verify")
                }
                if index==2 && !sawShift && f.course.lastEvent == .changed {
                    sawShift=true
                    test(say("What happened to the star?") && app.transcript.string.contains("mismatch happened again"),"a new mapping is acknowledged only after a second observation")
                    snap(room.reviewView,"star-adapt")
                }
            }
            print("STAR run",index,"ok",f.successful,"left",f.left,"strokes",f.course.attempts,"learned",f.course.mind.learned,"gap",f.course.distance,"peak tip mm",f.peakError,"input difference",f.peakMismatch,"speed",f.motion.peakRate,"actual frames",ticks-start,"shift",lesson.lastChange,"reason",f.reason)
            test(f.successful && f.course.distance<=StarCourse.tolerance && lesson.state.phase == .success && lesson.flight==nil && !pet.reach.engaged && f.course.mind.pending==nil,"a measured star, including the final release, reaches its goal")
            test(nonzero && feedback && f.peakMismatch>0 && f.peakMismatch<0.03 && f.peakError<3 && f.motion.peakRate<6 && pet.reach.ink.pointCount==0,"the light follows actual fingers with no ghost ink and bounded joint activity")
            return f.course.attempts
        }
        test(!lesson.engaged && !app.armLesson.hasWeights && lesson.course.mind.learned==0,"initial state contains no wind map or arm calibration")
        snap(room.reviewView,"star-empty")
        let home="送星星回家"
        test(say(home,home) && !lesson.engaged && !app.armLesson.learning,"voice cannot initiate first-time training")
        test(say(home+"？") && !lesson.engaged && !app.armLesson.learning,"a typed question never starts training")
        test(say(home) && app.armLesson.learning && lesson.preparing,"an explicit goal can start the necessary independent calibration")
        test(say("停止送星") && !app.armLesson.learning && !lesson.engaged,"halt while waiting for arm calibration")
        test(say("Send the star home") && lesson.preparing,"start a fresh isolated calibration in English")
        train()
        let first=attempt(0,30)
        test(first>=1 && checkedAim && lesson.course.mind.learned>0 && lesson.course.totalGoals==1,"a first goal triggers exploration, then a targeted prediction")
        snap(room.reviewView,"star-complete")
        let learned=lesson.course.mind.learned,side=lesson.lastSide
        test(say("把星星推到左上角") && lesson.course.target==StarVector(-0.48,0.48) && lesson.lastSide != side && lesson.course.mind.learned==learned,"a new screen-space goal on the opposite hand keeps existing knowledge")
        let second=attempt(1,24)
        test(second>0 && lesson.course.totalGoals==2 && lesson.course.mind.learned>learned,"a different destination retains and extends the map")
        let before=lesson.course.mind.learned
        test(say("change the star wind","change the star wind") && lesson.course.reached,"voice cannot silently switch the simulated physics")
        test(say("换星风") && !lesson.course.reached && !lesson.engaged && lesson.course.mind.learned==before && lesson.course.mind.resets==0,"changing the unknown wind does not reset learning or supply the new answer")
        test(say(home) && lesson.flight != nil,"apply the existing estimate after the wind changes")
        attempt(2,60)
        test(sawShift && sawQuestion && lesson.course.mind.resets==1 && lesson.course.totalGoals==3,"an unexpected result is rechecked, detected and adapted to")
        test(say("星星送到了吗") && app.transcript.string.contains("个星图单位"),"answer after reaching comes from the measured gap")
        test(!lesson.eligible(lesson.lastRun+590),"respect the cooldown for spontaneous practice")
        let suite="local.xingya.starcheck."+UUID().uuidString
        let prefs=UserDefaults(suiteName:suite)!
        prefs.set(true,forKey:"noCoach")
        defer{prefs.removePersistentDomain(forName:suite)}
        let policy=AutonomousMind(app,store:root.appendingPathComponent("star-idle.json"),settings:prefs)
        app.mind=policy
        pet.halt();pet.wandering=true;pet.over=false
        let earlier=lesson.lastRun
        var changed=0,interval=G(-1)
        for i in 0..<7300{
            let instant=earlier+682+G(i)*0.1
            policy.step(at:instant,chatVisible:false)
            if lesson.autonomous {interval=instant-earlier;break}
            if policy.initiativeCount != changed {
                changed=policy.initiativeCount
                if policy.learner.busy {policy.learner.cancel()}
                pet.halt()
            }
        }
        print("STAR initiative",policy.lastInitiative,"interval",interval,"brain",lesson.influencedByBrain,"fly",lesson.influencedByFly)
        test(lesson.autonomous && interval>=600 && policy.lastInitiative=="practiceStar" && lesson.flight != nil,"the live policy chooses to transfer prior learning to a new star goal")
        test(lesson.influencedByBrain && lesson.influencedByFly,"a new autonomous goal uses the regional rates and the fly heading")
        if let current=lesson.flight {
            let atStart=current.course.star,count=current.course.mind.learned
            for _ in 0..<38 {tick(30)}
            policy.setEnabled(false)
            test(current.motion.aborted && !lesson.engaged && lesson.course.mind.pending==nil && lesson.course.mind.learned==count &&
                 lesson.course.star==atStart && !lesson.eligible(lesson.lastRun+6000),"pause discards only the incomplete gesture and disables repeated autonomous attempts")
        }
        policy.learner.cancel();policy.learner.flush()
        let beforeClear=lesson.course.mind.learned
        test(say("忘记星风","忘记星风") && lesson.course.mind.learned==beforeClear,"voice cannot clear this session's star experience")
        test(say("清空星风经验") && lesson.course.mind.learned==0 && app.armLesson.hasWeights,"clear world knowledge without altering the hand model")
        test(!fm.fileExists(atPath:root.appendingPathComponent("Arm/arm-v1.json").path) && !app.ear.active && !app.sight.enabled && !app.talk.active && !pet.busy && app.brain.process==nil,"world experiment stayed local and unsaved without real sensors, speech or desktop commands")
        app.freeze();lesson.hide();_=app.armLesson.forget()
    }
}
