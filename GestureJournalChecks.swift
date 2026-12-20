import AppKit

/// No authorization prompts or real capture. Use production VisionSample
/// values to test event filtering and prequential prediction after perception.
enum GestureJournalChecks {
    static func verify(_ app:Companion,_ test:(Bool,String)->Void,_ snap:(NSView,String)->Void){
        typealias Q=GestureJournal.Question
        typealias E=GestureJournal.Environment
        typealias H=VisionHandGesture
        precondition(app.isStartup && app.pet.testing)
        let baseline=app.revision,model=app.brain.history.count
        let on=E(camera:true,exclusive:false),off=E(camera:false,exclusive:false)
        let j=GestureJournal()
        let room=app.gestureMemoryRoom
        var t=100.0
        func sample(_ h:H?,updated:Bool=true)->VisionSample {
            VisionSample(timestamp:t,faceCount:0,face:nil,faceConfidence:0,yaw:nil,pitch:nil,
                         roll:nil,faceScale:nil,approaching:0,smile:nil,mouthOpen:nil,speechActivity:nil,
                         handCount:h==nil ? 0:1,handGesture:h,handConfidence:h==nil ? 0:0.96,
                         handAvailable:true,handUpdated:updated)
        }
        func frame(_ h:H?,updated:Bool=true)->Bool {
            t+=0.25
            return j.observe(sample(h,updated:updated),at:t+0.01)
        }
        func display(_ title:String){
            let s=j.read(at:t+0.01)
            room.update(s)
            if CommandLine.arguments.contains("--review-images"){snap(room.reviewView,title)}
        }
        func say(_ q:Q,_ en:Bool=false)->String {
            j.answer(q,english:en,env:on,time:t+0.01)
        }
        for (q,other) in [("记一下我的手势","Remember my gestures"),("刚才我做了哪些手势","What gestures did I just make?"),
                         ("猜猜我下一个手势","Guess my next gesture"),("上次猜对了吗","Was your last guess right?"),
                         ("为什么猜这个手势","Why that guess?"),("停止记手势","Stop gesture memory")]{
            let request=Q.read(q)
            test(request != nil && request==Q.read(other) &&
                 app.acceptWords(q,fromEar:false,fast:"") && app.acceptWords(other,fromEar:true,fast:other,nativeFinal:true) &&
                 !app.gestureJournal.enabled && !app.sight.enabled && !app.ear.active && !app.sight.sequenceEnabled &&
                 app.revision==baseline && !app.pet.busy,"local bilingual sequence request cannot start a camera "+q)
        }
        test(["记一下我的手势？","不要记一下我的手势","记一下我的手势然后开邮件","Remember my gestures and run a command",
              "Don't remember my gestures","!remember my gestures","Guess my next gesture and wave"].allSatisfy{Q.read($0)==nil},
             "mixed instructions and negatives are not requests for a new study")
        test(!j.enabled && !frame(.openPalm) && j.read(at:t+0.01).recent.isEmpty &&
             j.answer(.start,english:false,env:off,time:t+0.01).contains("开启视觉") && !j.enabled,
             "gesture history starts empty with no implicit observation")
        test(j.answer(.start,english:false,env:on,time:t+0.01,spoken:true,matched:false).contains("核对") && !j.enabled,
             "an uncertain spoken start cannot arm a study")
        test(say(.start).contains("一只手") && j.enabled && j.suppressesReplay &&
             say(.predict).contains("拿不准") && say(.result,true).contains("haven't"),
             "empty memory has neither a reportable result nor an unsupported forecast")
        display("sequence-start")
        for _ in 0..<6 {_=frame(.fist,updated:false)}
        test(j.read(at:t+0.01).recent.isEmpty,"cached gestures are not independent samples")
        let pattern:[H]=[.openPalm,.fist,.peace]
        var consumed=true
        for _ in 0..<7 {for h in pattern {for _ in 0..<4 {if !frame(h){consumed=false}}}}
        let learned=j.read(at:t+0.01)
        print("GESTURE repeated sequence",learned.recent.count,"transitions",learned.trainedTransitions,"correct",learned.correct,
              "checked",learned.guessed,"evidence",learned.guess?.evidence ?? 0)
        test(consumed && learned.recent==Array((0..<12).map{pattern[$0%3]}) && learned.trainedTransitions==20 &&
             learned.guess?.gesture == .openPalm && learned.guessed>1 && learned.guessed==learned.correct,
             "repetition of a real temporal pattern produces a verified prediction without replaying a hand command")
        test(say(.history).contains("握拳、比耶") && say(.history,true).contains("a fist, a V sign") &&
             say(.predict).contains("张掌") && say(.predict,true).contains("an open palm") &&
             say(.explain).contains("之后") && say(.explain,true).contains("recent examples") &&
             say(.result).contains("猜中") && say(.result,true).contains("Yes."),
             "both languages use only the current sequence, attribution and verified outcome")
        test(say(.start).contains("还在记") && j.read(at:t+0.01)==learned &&
             j.answer(.clear,english:true,env:on,time:t+0.01,spoken:true,matched:false).contains("confirm") &&
             j.read(at:t+0.01)==learned,"questions, repeated starts and uncertain voice erasure cannot rewrite the readout")
        display("sequence-learned")
        for _ in 0..<4 {_=frame(.point)}
        let wrong=j.read(at:t+0.01)
        test(wrong.lastResult?.correct==false && wrong.lastResult?.observed == .point &&
             wrong.guessed==learned.guessed+1 && wrong.correct==learned.correct &&
             say(.result).contains("没猜中") && say(.result,true).contains("missed"),
             "a surprising next observation is scored before training and the error is admitted")
        display("sequence-surprise")
        test(say(.clear).contains("清空") && j.enabled && j.read(at:t+0.01).recent.isEmpty &&
             j.read(at:t+0.01).trainedTransitions==0 && j.read(at:t+0.01).lastResult==nil,
             "clearing restarts from a blank model while the user is still teaching")
        _=frame(.point);_=frame(.point)
        test(say(.stop).contains("仍开着") && !j.enabled && j.read(at:t+0.01).recent.isEmpty &&
             j.suppressesReplay && frame(.point) && frame(nil) && frame(nil) && !j.suppressesReplay && !frame(.point),
             "ending forgets the sequence, and a held learned signal must first be physically released")
        _=say(.start);_=frame(.peace);_=frame(.peace)
        j.tick(E(camera:true,exclusive:true),at:t+0.01)
        test(!j.enabled && j.read(at:t+0.01).recent.isEmpty && j.suppressesReplay,
             "a competing camera lesson clears short-term gesture state")
        j.tick(off,at:t+0.02)
        t+=1
        _=say(.start);_=frame(.fist);_=frame(.fist)
        j.tick(off,at:t+0.01)
        test(!j.enabled && !j.suppressesReplay && j.read(at:t+0.01).recent.isEmpty && !room.visible &&
             app.brain.history.count==model && app.revision==baseline && !app.sight.enabled && !app.ear.active &&
             app.brain.process==nil && !app.talk.active,
             "ending camera access clears memory without starting devices, tools, chat history or motion")
        room.update(j.read(at:t+0.01))
    }
}
