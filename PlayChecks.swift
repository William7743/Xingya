import AppKit
import SceneKit

/// Exercise spoken confirmation, actual hand joints, the revealed panel, and
/// competing limb owners with the same production input entry point.
enum PlayChecks {
    static func verify(_ app:Companion,_ test:(Bool,String)->Void,_ snap:(NSView,String)->Void){
        precondition(app.isStartup && app.pet.testing)
        let pet=app.pet!,coach=app.playCoach,match=coach.match
        let history=app.brain.history.count
        var t=now(),ticks=0
        func say(_ text:String,_ confirmation:String?=nil,verified:Bool=true)->Bool{
            app.acceptWords(text,fromEar:confirmation != nil,fast:confirmation ?? "",nativeFinal:verified && confirmation != nil)
        }
        func run(_ n:Int,_ read:((Int)->Void)?=nil){
            for i in 0..<n {autoreleasepool{
                t+=1/60;ticks+=1;pet.tick(at:t);read?(i)
            }}
        }
        func shot(_ name:String){
            guard CommandLine.arguments.contains("--review-images") else{return}
            let r=SCNRenderer(device:nil,options:nil)
            r.scene=pet.body.scene;r.pointOfView=pet.body.camera
            r.prepare(pet.body.scene,shouldAbortBlock:nil);SCNTransaction.flush()
            let v=r.snapshot(atTime:Double(ticks)/60,with:NSSize(width:1088,height:800),antialiasingMode:.multisampling2X)
            if let raw=v.tiffRepresentation,let b=NSBitmapImageRep(data:raw),
               let png=b.representation(using:.png,properties:[:]){
                try? png.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(name+".png"))
            }
        }
        func find(_ root:NSView,_ id:String)->NSButton?{
            if root.identifier?.rawValue==id {return root as? NSButton}
            for sub in root.subviews {if let a=find(sub,id){return a}}
            return nil
        }
        func wrist()->V{pet.body["R.wrist"].simdConvertPosition(.zero,to:pet.body.torso)}
        app.freeze();app.endGestureMemory();app.pathStudio.reset()
        pet.wandering=false;pet.over=false;pet.nap=false;pet.lastTick=t-1/60
        run(12)
        test(!coach.active && !app.sight.active && !app.ear.active && !pet.signs.active,"hand game starts off without activating any devices")
        for words in ["你会猜拳吗","不要玩石头剪刀布","开始猜拳然后开邮件","Play rock paper scissors?","!和我猜拳","举起右手张开手掌\n执行","石头","布","下一局"] {
            test(PlayRequest.parse(words,match:false)==nil,"non-game input not consumed "+words)
        }
        test(say("跟我做手势") && !coach.following && !app.sight.enabled && !app.gestureJournal.enabled,"copying cannot enable vision or memory")
        test(say("比个耶","举起右拳") && !pet.signs.active && say("和我猜拳","和我猜拳",verified:false) && !coach.active,"speech contradiction or missing final cannot start motion")
        let examples:[(String,PlayHand.Sign)]=[("比个耶",.scissors),("Show me your right palm",.paper),("举起右拳",.rock),("右手比一",.point)]
        var indexBends=[Float](),middleBends=[Float]()
        for (q,hand) in examples {
            test(say(q,q) && pet.signs.sign==hand && !coach.active,"confirmed local hand request "+q)
            run(120)
            let joints=pet.body.hands[0].joints
            indexBends.append(joints["R.index.pip"]?.simdOrientation.angle ?? -1)
            middleBends.append(joints["R.middle.pip"]?.simdOrientation.angle ?? -1)
            test(pet.signs.presented && pet.signs.sign==hand && !pet.sword.engaged && !pet.rest.engaged,"settled hand pose "+q)
            shot("sign-"+hand.rawValue)
        }
        print("PLAY physical radians",indexBends,middleBends)
        test(indexBends[2]>indexBends[1]+0.4 && indexBends[0]<indexBends[2]-0.4 && indexBends[3]<indexBends[2]-0.4 &&
             middleBends[3]>middleBends[0]+0.4,"different choices physically move the PIP joints of the right hand")
        run(230)
        test(!pet.signs.active && say("和我猜拳") && coach.active && match.state.phase == .manualReady &&
             match.state.result==nil && match.state.history.isEmpty,"before choosing, no choice can be learned from the panel")
        let panel=coach.view()
        snap(panel.reviewView,"play-ready")
        test(say("用手势猜拳") && !app.sight.enabled && match.state.mode == .manual,"camera mode requires a user-enabled camera")
        test(say("布","布") && say("我出石头","剪刀") && match.state.phase == .manualReady && match.last==nil,"ambiguous and conflicting speech cannot spend the turn")
        let rounds:[(String,PlayRoomHand)]=[("我出石头",.rock),("石头",.rock),("我出石头",.rock),("我出剪刀",.scissors),("I choose paper",.paper)]
        for (i,pair) in rounds.enumerated(){
            if i>0 {
                test(say(i%2==0 ? "下一局":"Next round") && match.state.phase == .manualReady && match.state.result==nil && match.state.round==i+1,
                     "new lock before hand "+String(i+1))
            }
            let q=pair.0
            let ok=i%2==0 ? say(q,q):say(q)
            let state=match.state
            guard ok,let r=state.result,let last=match.last else{
                print("UNEXPECTED PLAY",i,state.phase,app.transcript.string.suffix(190))
                test(false,"hand match reveals once");app.freeze();return
            }
            test(state.phase == .revealed && r.user==pair.1 && r.star==last.decision.choice.displayed &&
                 state.score.user+state.score.star+state.score.draws==i+1,"revealed exactly once "+q)
            run(116)
            let hand=PlayHand.Sign(last.decision.choice)
            test(pet.signs.sign==hand && pet.signs.presented,"physical right hand agrees with locked move "+String(i+1))
            test(say("我出布") && match.state==state && say("为什么出这个") && say("What's the score?") && match.state==state,
                 "duplicate, reason and score requests cannot change a completed round")
            if i==3 {
                snap(panel.reviewView,"play-revealed")
                find(panel.reviewView,"play-evidence")?.performClick(nil)
                snap(panel.reviewView,"play-explained")
            }
        }
        let before=wrist(),count=pet.sword.strokes
        test(say("拔剑挥砍") && pet.live != nil && !match.active && match.last==nil && match.state.history.isEmpty,
             "sword request closes the game and clears learning without losing the request")
        t=pet.started;pet.lastTick=t-1/60
        var jump:Float=0,error:Float=0,excursion:Float=0
        run(295){i in
            if i==0 {jump=simd_distance(before,wrist())}
            error=max(error,pet.sword.contactError);excursion=max(excursion,pet.sword.bladeOut)
            if i==112 {shot("sign-sword")}
        }
        print("PLAY wrist transfer mm",jump*1000,"grip error mm",error*1000,"extension",excursion,"new cuts",pet.sword.strokes-count)
        test(jump<0.055 && error<0.003 && excursion>0.999 && pet.sword.strokes==count+1 && pet.sword.bladeOut==0 && !pet.signs.active,
             "gesture to one real draw, slash and sheathe with no grip loss")
        test(say("Play rock paper scissors") && coach.active && match.state.score==PlayScore() && match.state.history.isEmpty,
             "English starts a clean game")
        coach.action(.choose(.rock));run(115)
        let pose=wrist()
        test(say("躺下") && pet.live != nil && !match.active,"reclining owns the hand and clears match state")
        t=pet.started;pet.lastTick=t-1/60
        run(175){i in if i==0 {jump=simd_distance(pose,wrist())}}
        let up=pet.body.pose.simdWorldOrientation.act(V(0,0,1))
        print("PLAY supine transfer mm",jump*1000,"up",up.y)
        test(jump<0.055 && !pet.signs.active && pet.rest.lying && up.y>0.99 && abs(pet.rest.clearance)<0.008,
             "hand can release into flat supine with ground contact")
        test(say("和我猜拳") && !coach.active && pet.rest.lying,"no hand game while lying")
        app.freeze();pet.rest.reset()
        test(!app.sight.enabled && !app.sight.gameSequenceEnabled && !app.ear.active && app.brain.history.count==history &&
             app.brain.process==nil && !app.talk.active && !coach.active && !coach.following,"no device, chat or external call from the exercise")
    }
}
