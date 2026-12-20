import AppKit
import SceneKit

/// Complete application regression using the real learned controllers and
/// measured skeleton. No microphone, camera, network or live session needed.
enum PathTrialChecks {
    static func verify(_ app:Companion,_ test:(Bool,String)->Void,_ snap:(NSView,String)->Void) {
        precondition(app.pet.testing && app.isStartup)
        let pet=app.pet!,studio=app.pathStudio,arm=app.armLesson
        let room=studio.view()
        let folder=app.demonstrationFile!.deletingLastPathComponent()
        let fm=FileManager.default
        let zh="现场编舞 左手画圆，右手画横八字"
        let sol="@path both 8 | (.65-.39*t)*cos(2*tau*t) | (.65-.39*t)*sin(2*tau*t) | .28*t | -.54*sin(tau*t)+.13*sin(2*tau*t) | .25*sin(tau*t)+.28*sin(2*tau*t) | .08*sin(pi*t/2)+.04*cos(pi*t)"
        let right="@path right 4 | .52*cos(tau*t) | .40*sin(tau*t) | .2*t"
        var t=now(),ticks=0
        func say(_ text:String,_ fast:String?=nil,valid:Bool=true)->Bool{
            app.acceptWords(text,fromEar:fast != nil,fast:fast ?? "",nativeFinal:valid && fast != nil)
        }
        func tick(_ hz:Double=30) {
            autoreleasepool{ticks+=1;t+=G(1/hz);pet.tick(at:t)}
        }
        func train(){
            let limit=ProcessInfo.processInfo.systemUptime+25
            while arm.learning && ProcessInfo.processInfo.systemUptime<limit {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
        }
        func image(_ title:String) {
            if !CommandLine.arguments.contains("--review-images"){return}
            RunLoop.main.run(until:Date().addingTimeInterval(0.10))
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
        app.freeze();studio.reset();_=arm.forget()
        ForesightChecks.temporal(test)
        test(app.foresight.short.n==0 && app.foresight.report(false).contains("自己编一段舞"),"empty prediction log does not invent an accuracy")
        pet.lastTick=t;pet.wandering=false;pet.nap=false;pet.over=false
        for _ in 0..<10 {tick()}
        test(say("打开现场编舞") && !studio.engaged && !arm.hasWeights,"open the choreography editor without starting a plan")
        image("path-empty")
        let bad=["@path right 3 | 0 | 0 | 2","@path left 1 | t | 1/(t-.5) | 0","@path both 10 | pi | 0 | 0","@path right 3 | .5*t | 0 | 0\nstop","@path(left)","!path 打开文件","!生成轨迹 不要画圆","!path do not draw a circle","现场编舞 右手画圆吗？"]
        test(bad.allSatisfy{say($0) && !arm.learning && !studio.engaged && !pet.busy && app.brain.process==nil},"bad or negative path requests are consumed locally without authoring or tools")
        test(bad.allSatisfy{MotionWire.payload($0)==nil && !app.acceptRelay($0)},"malformed request lines cannot be submitted by a relay")
        test(say(sol,sol) && !studio.engaged && !arm.learning,"a raw mathematical program cannot come from audio")
        test(say("!compose left hand draw a circle","!compose left hand draw a circle") && !studio.engaged && !pet.busy,"speech cannot start a remote path author")
        test(say(zh,zh,valid:false) && studio.draft==nil && !studio.engaged,"a missing independent final transcript cannot offer a path")
        test(PathWords.resolve("左手大画横八字4次").declined && PathWords.resolve("双手画大圆五圈").declined && !PathWords.resolve("让两手同时起舞，左手画渐小的螺旋，右手写倾斜的无穷符号").declined,"excessive loops are never silently delegated to an improvising model")
        test(say(zh,"现场编舞 左手画横八字，右手画圆") && studio.draft==nil && !studio.engaged,"conflicting hand assignments require a new instruction")
        test(say(zh,zh) && studio.draft != nil && !studio.engaged && !arm.learning,"matching voice input previews a draft without training or acting")
        test(say("确认编舞","确认编舞") && !studio.engaged,"a spoken confirmation cannot authorize the draft")
        app.revision+=1
        test(say("确认编舞") && studio.draft==nil && !studio.engaged,"a new intent invalidates a pending voice draft")
        test(say(zh) && studio.preparing && arm.learning,"a first generated path requests a fresh arm self-check")
        app.freeze();train()
        test(!arm.learning && !studio.engaged && !pet.reach.engaged && !arm.hasWeights,"stopping during calibration discards the queued choreography")
        test(say(zh) && studio.preparing,"a cancelled calibration is retryable")
        train()
        func finish(_ label:String,two:Bool,hz:Double,imageName:String?=nil){
            guard let real=studio.motion else{print("UNEXPECTED PATH",label,studio.state.notice);test(false,"started \(label)");return}
            let start=ticks,previous=arm.completed
            var checked=false,inks=false,look=false
            let twin=real as? TwinFlight
            test(pet.reach.learned === real && real.involvesBothHands==two && (twin != nil)==two && pet.reach.art==nil,"dedicated skeletal controller owns the requested hands "+label)
            while ticks-start<1800 && !real.finished {
                tick(hz);look=look || real.aim != nil
                inks=inks || (twin?.inkCounts.allSatisfy{$0>4} ?? (pet.reach.ink.pointCount>4))
                if !checked && (studio.state.progress ?? 0)>0.64 {
                    checked=true
                    if let imageName {
                        image(imageName);body(imageName+"-body")
                        let p=studio.state
                        test(p.plannedLeft.count==201 && p.plannedRight.count==201 && p.measuredLeft.count>10 && p.measuredLeft.count==p.measuredRight.count && p.busy,"planned and observed trajectories stay distinct and synchronized")
                        test(say("你在想什么") && app.transcript.string.contains("两只手各有一条公式") && studio.motion === real,"asking for an explanation does not interrupt the new program")
                    }
                }
            }
            let state=studio.state,mm=state.errorMM ?? 999
            ForesightChecks.verified(app,test,snap,label,left:two || real.hand == .left,right:two || real.hand == .right,photo:label=="held-live-sol")
            print("PATH",label,"frames",ticks-start,"duration",state.duration ?? -1,"samples",studio.lastCount,"updates",studio.lastSamples,"RMS mm",mm,"peak",studio.lastPeak,"gap",twin?.minimumArmGap ?? 0,"rate",twin?.peakRate ?? 0,"notice",state.notice)
            test(look && inks && checked && real.finished && studio.lastSuccess && mm<3 && studio.lastPeak<8,"complete measured movement with ink and gaze "+label)
            test(arm.completed==previous+1 && studio.lastSamples>0 && !state.busy && !pet.reach.engaged && pet.reach.ink.pointCount==0,"exactly one learning update after a complete exercise "+label)
            if let twin {
                test(twin.minimumArmGap>0 && twin.peakRate<=5.51 && state.measuredLeft.count==twin.records[1].count && state.measuredRight.count==twin.records[0].count,"safe separation and matching anatomical channels "+label)
            }
        }
        finish("local-recipe",two:true,hz:30,imageName:"path-together")
        image("path-complete")
        test(say("手指跟上了吗") && app.transcript.string.contains("均方根偏差"),"report the measured error instead of promising success")
        test(MotionWire.payload(sol)==sol && app.acceptRelay(sol) && studio.motion != nil,"replay the unchanged live Sol response via the bounded transport")
        test(!app.acceptRelay(right) && !app.starCoach.begin(),"a concurrent path cannot take over the same arm")
        finish("held-live-sol",two:true,hz:60,imageName:"path-spiral")
        test((studio.state.duration ?? 0)>8 && (studio.state.measuredLeft.last?.z ?? 0)>0.25,"the live formula is automatically retimed and reaches its depth target")
        test(say(right) && studio.motion?.hand == .right && studio.state.plannedLeft.isEmpty,"a single hand path does not engage the other arm")
        finish("right-curve",two:false,hz:24)
        test(say("重播编舞") && studio.state.source==right && studio.motion?.hand == .right,"one completed program can be replayed in memory")
        app.freeze()
        let updates=arm.reflex.updates
        test(say(zh) && studio.motion?.involvesBothHands==true,"start both hands for a gentle stop")
        for _ in 0..<70 {tick()}
        test(say("停止编舞") && studio.engaged,"ordinary stop immediately ends drawing and begins a controlled withdrawal")
        for _ in 0..<55 {tick()}
        test(!studio.engaged && !pet.reach.engaged && !studio.lastSuccess && arm.reflex.updates==updates,"no partial stroke enters the learned correction table")
        test(!app.foresight.live && app.foresight.short.n==0 && app.foresight.state.left.isEmpty && app.foresight.state.right.isEmpty,
             "an aborted path does not retain an incomplete accuracy report")
        test(say(zh,zh) && studio.draft != nil && !studio.engaged && say("确认编舞") && studio.motion != nil,"keyboard confirmation of a fresh spoken draft starts the same movement")
        for _ in 0..<56 {tick()}
        test(app.acceptMotion("@motion nod 0 1 0.8 1") && studio.motion==nil && !pet.reach.engaged && arm.reflex.updates==updates,"immediate handoff to a different gesture cancels both hands atomically")
        app.freeze()
        if let opt=arm.view().reviewView.subviews.first(where:{$0.identifier?.rawValue=="reach-direct"}) as? NSButton {
            opt.state = .on
            let confirm="执行这段编舞"
            test(say(confirm,confirm) && !studio.engaged,"an oral confirmation has no meaning without a draft")
            test(say(zh,zh) && studio.draft != nil && !studio.engaged,"even opt-in speech with identical transcripts must preview first")
            test(say(confirm,"确认编舞") && !studio.engaged,"disagreement on the second turn never executes")
            test(say(zh,zh) && say(confirm,confirm) && studio.motion != nil,"a fresh distinct matching verbal confirmation can start a checked draft")
            for _ in 0..<45 {tick()}
            app.receiveVoice("停下边无","停下编舞",nativeFinal:true)
            for _ in 0..<55 {tick()}
            test(!studio.engaged && !studio.lastSuccess && arm.reflex.updates==updates,"an exact stop from the streaming recognizer safely withdraws the hands")
            let proceed="YES PLAY THIS DRAFT NOW"
            test(say(zh,zh) && say(proceed+"?",proceed) && !studio.engaged,"a question mark on either confirmation vetoes the second turn")
            test(say(zh,zh) && say(proceed,proceed) && studio.motion != nil,"the English confirmation names the current draft and matches both transcripts")
            app.freeze()
            opt.state = .off
        }else{test(false,"direct control opt-in is addressable for choreography")}
        let foreign="live path left hand draw two circles while the right hand traces a figure eight"
        test(say(foreign) && studio.motion != nil,"compile a bilingual independent figure with different loop counts")
        finish("english-phrase",two:true,hz:40)
        let astra="@path both 5 | .31*cos(tau*t)+.12*sin(tau*t) | .62*sin(tau*t)-.06*cos(tau*t) | .18-.18*cos(tau*t) | .68-1.36*t | -.42+.84*t+.23*sin(tau*t) | 0"
        test(app.acceptRelay(astra) && studio.state.source==astra,"the unedited Astra live reply drives a second novel path")
        finish("held-live-astra",two:true,hz:30)
        studio.reset()
        test(say("replay the choreography") && !studio.engaged && studio.state.source.isEmpty,"reset clears the temporary formula and draft")
        test(!fm.fileExists(atPath:folder.appendingPathComponent("Arm/arm-v1.json").path) && !app.ear.active && !app.sight.enabled && !app.talk.active && !pet.busy && app.brain.process==nil,"all path tests stayed offline without user files or sensors")
        app.freeze();studio.hide();_=arm.forget()
    }
}
