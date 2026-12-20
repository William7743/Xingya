import AppKit
import simd

enum RuleChecks {
    static func verify(_ app:Companion,_ test:(Bool,String)->Void,_ snap:(NSView,String)->Void) {
        precondition(app.isStartup && app.pet.testing)
        let coach=app.ruleCoach,game=coach.match,pet=app.pet!
        app.freeze();app.endGestureMemory();app.pathStudio.reset();pet.rest.reset()
        pet.wandering=false;pet.nap=false;pet.over=false
        let count=app.brain.history.count
        var t=now();pet.lastTick=t-1/60
        func advance(_ n:Int){for _ in 0..<n {autoreleasepool{t+=1/60;pet.tick(at:t)}}}
        func say(_ q:String,_ quick:String?=nil,final:Bool=true)->Bool{
            app.acceptWords(q,fromEar:quick != nil,fast:quick ?? "",nativeFinal:quick != nil && final)
        }
        advance(10)
        test(!coach.active && !app.sight.active && !app.ear.active && !app.playCoach.active,
             "rule challenge is opt-in and independent of sensor state")
        test(["对","不对","我出拳头","point","skip","请不要开始默契挑战","打开默契挑战？","!开始默契挑战","开启默契挑战然后发邮件"].allSatisfy{
            RuleRequest.parse($0,active:false)==nil
        },"no game feedback command in ordinary conversation")
        test(say("开始默契挑战","结束默契挑战") && !coach.active && say("Start the rule game") && coach.active &&
             game.state.stage == .ready && !game.state.camera && !game.state.available && !app.sight.gameSequenceEnabled,
             "bilingual launch and no implicit capture, conflicting ASR stays inert")
        test(RuleRequest.parse("我出实质",active:true)==nil &&
             RuleRequest.decoded("我出实质",active:true,paired:"我出实质")==nil &&
             RuleRequest.decoded("VIST",active:true,paired:"VEST")==nil &&
             RuleRequest.decoded("握出手掌",active:false,paired:"我出手掌")==nil &&
             RuleRequest.decoded("别开始末期挑战",active:false,paired:"开始默契挑战")==nil,
             "speech alternatives restricted to complete phrases and an active session")
        let room=coach.view()
        snap(room.reviewView,"rule-ready")
        test(say("镜头出题") && !app.sight.enabled && !game.state.camera && say("开始猜拳") && !app.playCoach.active &&
             coach.active && say("记一下我的手势") && !app.gestureJournal.enabled,"game locks out competing camera and hand consumers")
        let initial=game.mind.memory
        test(say("对了") && game.state.graded==0 && game.mind.memory==initial &&
             say("拳头","手掌") && game.state.pending==nil,"premature grade and contradictory speech cannot teach")
        let rounds:[(RuleSign,String,RuleSign,String,Bool?)]=[
            (.fist,"我出拳头",.palm,"不对",false),(.palm,"我出手掌",.palm,"对了",true),
            (.point,"我出食指",.point,"correct",true),(.peace,"我出耶",.peace,"对了",true),
            (.fist,"fist",.fist,"wrong",false),(.palm,"palm",.fist,"correct",true),
            (.palm,"手掌",.fist,"跳过",nil)]
        var memoryBefore=[Float]()
        for (i,round) in rounds.enumerated(){
            let (cue,phrase,answer,grade,value)=round
            let before=game.mind.memory,tilt=game.state.tilt,n=game.state.graded
            let spoken=["我出前头","握出手掌","卧出实志","PECE SIGN",phrase,phrase,phrase][i]
            let quick=[phrase,phrase,"我出实质","PEACE SIGN",phrase,phrase,phrase][i]
            test(say(spoken,quick) && game.state.pending?.cue==cue && game.state.pending?.response==answer &&
                 game.mind.memory==before && game.state.stage == .answer,"locked choice before feedback "+phrase+" "+String(i))
            let held=game.state
            test(say("对了","不对") && say("拳头") && say("跳过","跳过",final:false) && held==game.state &&
                 game.mind.memory==before,"repeated choice and disputed grades leave the pending answer unchanged")
            advance(105)
            test(pet.signs.sign==answer.hand && pet.signs.presented,"committed neural choice drives physical right hand "+String(i))
            test(pet.cortex.observation.command>0.6 && pet.cortex.armR>0.01 && pet.cortex.observation.touchR>=pet.cortex.armR,
                 "visible sign returns both command and real arm strain to sensory pools "+String(i))
            if i==1 {
                test(say("你为什么这么选") && app.transcript.string.contains("去掉算了一次") &&
                     game.state==held && game.mind.memory==before,"inference without history explains the changed action without teaching")
                snap(room.reviewView,"rule-transfer")
            }
            if i==4 {memoryBefore=before}
            if i==5 {snap(room.reviewView,"rule-switched")}
            test(say(grade,grade) && game.state.stage == .ready && game.state.turn==i+2 && game.state.graded==n+(value==nil ? 0:1) &&
                 game.state.history.last?.correct==value,"feedback consumed once after commitment "+String(i))
            if value==nil {test(game.mind.memory==before && tilt==game.state.tilt,"skip preserves memory exactly")}
            let result=game.state
            test(say(grade) && result==game.state && game.state.history.count<=6,"only one grade and bounded session history")
            print("RULE",i+1,cue.rawValue,answer.rawValue,grade,"tilt",tilt,game.state.tilt)
        }
        test(game.state.graded==6 && game.state.score==4 && game.state.tilt>0.20 && memoryBefore != game.mind.memory &&
             say("你猜的规则是什么") && say("What's the score?") && app.transcript.string.contains("4 of 6"),"two hidden rules, two unchanged gestures and one held-out grade")
        snap(room.reviewView,"rule-history")
        test(say("重新开始默契挑战") && game.mind.memory==initial && game.state.history.isEmpty && game.state.turn==1,
             "restart discards the temporary rule")
        test(say("我出拳头") && say("不对") && say("结束默契挑战") && !coach.active &&
             game.mind.memory==initial && game.state.history.isEmpty,"end clears feedback and memory")
        advance(182)
        test(!pet.signs.active && pet.cortex.observation.command==0 && pet.cortex.armR<0.001,"arm feedback and command decay after closing")
        test(say("开始默契挑战") && say("手掌") && game.state.pending != nil,"resume after closing opens a clean turn")
        app.freeze();t=now();pet.lastTick=t-1/60;advance(120)
        test(!coach.active && !pet.signs.active && !app.sight.enabled && !app.ear.active && !app.sight.gameSequenceEnabled &&
             app.brain.history.count==count && app.brain.process==nil && !app.talk.active,"freeze clears all game state locally")
        cameraTests(test)
    }
    static func cameraTests(_ test:(Bool,String)->Void){
        let m=RuleMatch()
        var t=140.0
        typealias H=VisionHandGesture
        func push(_ h:H?,faces:Int=1,hands:Int?=nil,confidence:Double=0.94,at stamp:Double?=nil,updated:Bool=true){
            t+=0.204
            let s=VisionSample(timestamp:stamp ?? t-0.008,faceCount:faces,face:nil,faceConfidence:faces==1 ? 0.91:0,yaw:nil,pitch:nil,
              roll:nil,faceScale:nil,approaching:0,smile:nil,mouthOpen:nil,speechActivity:nil,
              handCount:hands ?? (h==nil ? 0:1),handGesture:h,handConfidence:h==nil ? 0:confidence,
              handAvailable:true,handUpdated:updated)
            _=m.offer(s,camera:true,at:t)
        }
        func act(_ a:RuleRoomAction){t+=0.01;m.perform(a,camera:true,at:t)}
        func lower(){for _ in 0..<4 {push(nil)}}
        m.start(true,at:t);act(.camera(true))
        for label in RuleSign.allCases{
            let gesture=label.rawLabel
            for _ in 0..<5 {push(gesture)}
            test(m.state.stage == .release && m.state.pending==nil,"a sustained old sign cannot open a turn")
            lower()
            test(m.state.stage == .observe,"fresh confirmed empty hand opens recognition")
            for _ in 0..<4 {push(gesture,confidence:0.22)}
            test(m.state.pending==nil,"uncertain classifier cannot force a choice")
            push(gesture,faces:0);push(nil,updated:false)
            for _ in 0..<3 {push(gesture)}
            test(m.state.stage == .release,"interrupted presence requires a new release")
            lower();push(gesture,hands:2);lower()
            let old=t-0.60
            for _ in 0..<4 {push(gesture,at:old)}
            test(m.state.pending==nil,"stale frames cannot fill the stabilizer")
            lower()
            for _ in 0..<5 {push(gesture)}
            test(m.state.pending?.cue==label && m.state.stage == .answer && !m.needsSamples,"single new camera event "+String(label.rawValue))
            let stored=m.state
            act(.camera(false));act(.present(.point));push(.fist)
            test(stored==m.state,"no switching or relabeling before grade")
            act(.judge(true))
        }
        t+=13;m.tick(true,at:t)
        test(m.state.stage == .timeout && m.state.graded==4 && !m.needsSamples,"timeout is never an automatic grade")
        act(.retry);test(m.needsSamples && m.state.stage == .release,"retry arms a new attempt")
        lower();for _ in 0..<4 {push(.fist)}
        m.tick(false,at:t+0.05)
        test(m.state.pending==nil && m.state.history.isEmpty && m.state.graded==0 &&
             !m.needsSamples && m.state.stage == .noCamera && m.mind.memory==DendriticRuleMind().memory,
             "disconnect clears both observed and pending turns")
    }
}
