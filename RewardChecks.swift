import AppKit

/// The QA harness drives the same window model, text/ASR gate and skeleton
/// as the app. No socket, media session, model or test-specific action table.
enum RewardChecks {
    static func verify(_ app:Companion,_ test:(Bool,String)->Void,_ snap:(NSView,String)->Void) {
        precondition(app.pet.testing)
        let r=app.rewards,ui=r.view()
        func settle(_ timeout:Double=5) {
            let end=ProcessInfo.processInfo.systemUptime+timeout
            while (r.phase == .computing || r.phase == .learning) && ProcessInfo.processInfo.systemUptime<end{
                RunLoop.main.run(until:Date().addingTimeInterval(0.006))
            }
        }
        func text(_ t:String,_ fast:String?=nil)->Bool {
            app.acceptWords(t,fromEar:fast != nil,fast:fast ?? "",nativeFinal:fast != nil)
        }
        func awarded(_ word:String)->Bool {
            r.feedbackAvailable && r.observation.map{row in
                row.events>0 && row.cells==24320 && row.traces>0 && row.spikes.count==4 &&
                row.spikes[row.winner]==2 && row.spikes.filter{$0==2}.count==1 &&
                app.context.lastProgram==Cue(RewardLesson.actions[row.winner])?.code &&
                app.pet.live != nil
            }==true
        }
        let commands=Set(RewardLesson.actions.compactMap{Cue($0)?.code})
        test(commands.count==4 && commands.allSatisfy{Score($0) != nil},"four distinct executable reward choices")
        test(RewardWord.parse("  AuRora ")=="aurora" && RewardWord.parse("霜")=="霜" && RewardWord.parse("极光")=="极光","reward words normalize Chinese and English")
        test(["a","cup cake","!exit","123456","a1abc","不当作整个行动请求","🌼","a\nb"].allSatisfy{RewardWord.parse($0)==nil},"reject non-words and multi-part input")
        test(RewardIntent.parse("yes",rating:false)==nil && RewardIntent.parse("再试",rating:false)==nil &&
             RewardIntent.parse("Yes?",rating:true)==nil && RewardIntent.parse("对吗",rating:true)==nil,"do not steal other confirmations")
        test(RewardIntent.parse("暗号：北风",rating:false) == .trial("北风") && RewardIntent.parse("Codeword Aurora.",rating:false) == .trial("aurora"),"bilingual word syntax")
        test(RewardIntent.parse("暗号 北风 && pwd",rating:false) == .invalid && RewardIntent.parse("Codeword cancel",rating:false) == .invalid,"invalid codeword is a local refusal")
        test(!ui.visible && !r.active && !r.hasMemory,"reward session dormant until solicited")
        snap(ui.reviewView,"reward-empty")
        let rev=app.revision
        let bad=text("暗号 星河","暗号 北风")
        settle()
        test(bad && app.revision==rev && !r.feedbackAvailable && r.seen==0,"conflicting final ASR predictions cannot move or teach")
        let launch=text("暗号 流萤")
        settle()
        test(launch && app.revision==rev+1 && awarded("流萤"),"real Chinese chat turn drives only the winning motion")
        if let row=r.observation {
            print("REWARD cells/spikes/traces",row.cells,row.events,row.traces,"decision",row.winner,row.spikes,"ms",row.ms)
        }
        let pending=r.observation?.token
        let conflict=text("对了","再试")
        test(conflict && r.observation?.token==pending && r.feedbackAvailable && r.accepted==0,"conflicting voice evaluations leave the choice pending")
        let uncertain=text("Right","Right")
        let copy=app.acceptWords("对了",fromEar:true,fast:"对了",nativeFinal:false)
        let single=text("对了","")
        test(uncertain && copy && single && r.feedbackAvailable && r.accepted==0,"do not grade bare right, copied streaming fallback, or missing fast evidence")
        let retry=text("再试","再试")
        let duplicate=r.grade(true)
        settle()
        test(retry && !duplicate && r.hasMemory && r.accepted==1 && r.updates>0 && r.seen==2 && r.observation?.token != pending && awarded("流萤"),"negative feedback once, exactly one automatic retry")
        test(text("对了"),"accept one positive signal after retry")
        settle()
        test(r.phase == .quiet && !r.grade(true) && r.accepted==2 && r.recent==[false,true] && r.seen==2,"no extra movement or double rating after yes")
        let before=app.transcript.string
        let english=text("Codeword Moonbeam")
        settle()
        let turn=String(app.transcript.string.dropFirst(before.count))
        test(english && awarded("Moonbeam") && !turn.lowercased().contains("moonbeam") && turn.contains("I chose"),"English cue drives a motion without writing it to chat")
        let ok=text("Correct","correct")
        settle()
        test(ok && r.accepted==3 && !r.feedbackAvailable,"accept matching English voice reward")
        let t0=r.accepted
        _=r.start("星河")
        app.freeze()
        RunLoop.main.run(until:Date().addingTimeInterval(0.09))
        test(!r.feedbackAvailable && app.pet.live==nil && r.accepted==t0,"stop cancels an in-flight decision before dispatch")
        _=r.start("星河")
        settle()
        let started=awarded("星河")
        _=app.acceptMotion(Cue("点头")!.code)
        test(started && !r.grade(true) && !r.feedbackAvailable && r.accepted==t0,"unrelated action cannot inherit reward")
        _=r.start("星河")
        settle()
        r.inputChanged()
        test(!r.grade(true) && r.accepted==t0,"editing a cue invalidates its score")
        _=r.start("星河")
        settle()
        r.close()
        test(!r.grade(false,retry:true) && !r.active && r.accepted==t0 && r.hasMemory,"close declines to grade but retains learned synapses in RAM")
        let seedWords=["霜","白昼","sunrise","ocean"]
        var repetitions=0,failures=0,times=[Double]()
        for cycle in 0..<3 {
            for (i,word) in seedWords.enumerated() {
                var guessed=false
                for _ in 0..<6 {
                    let started=r.start(word)
                    settle()
                    guard started && awarded(word),let row=r.observation else{failures+=1;break}
                    times.append(row.ms);repetitions+=1
                    guessed=row.winner==[1,2,0,3][i]
                    if cycle==2 && i==3 && guessed {snap(ui.reviewView,"reward-trained")}
                    if !r.grade(guessed) {failures+=1;break}
                    settle()
                    if guessed {break}
                }
            }
        }
        print("REWARD integrated rounds",repetitions,"errors",failures,"ms",times.sorted().dropFirst(times.count/2).first ?? -1)
        test(repetitions>=12 && failures==0 && r.accepted==t0+repetitions && r.updates>r.accepted,"full teaching loop through native spikes and skeletal action controller")
        snap(ui.reviewView,"reward-result")
        ui.erase()
        test(r.hasMemory && r.confirmUntil>now(),"one erase click does not wipe learning")
        ui.erase()
        test(!r.hasMemory && r.observation==nil && r.seen==0 && r.accepted==0 && r.recent.isEmpty && !r.grade(true),"second click clears all trial state and learned weights")
        _=r.start("流萤");r.reset()
        RunLoop.main.run(until:Date().addingTimeInterval(0.12))
        test(!r.feedbackAvailable && r.seen==0 && !r.active && !r.hasMemory,"reset during cold start invalidates late callback")
        test(!app.sight.enabled && !app.ear.active && !app.talk.active && !app.pet.busy && !ui.visible,"reward trials stayed local, silent and offscreen")
        app.freeze();r.shutdown()
    }
}
