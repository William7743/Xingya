import AppKit

enum PairChecks {
    static func verify(_ app:Companion,_ test:(Bool,String)->Void,_ snap:(NSView,String)->Void){
        precondition(app.pet.testing)
        let r=app.pairs,ui=r.pairView()
        func settle(_ seconds:Double=7){
            let end=ProcessInfo.processInfo.systemUptime+seconds
            while (r.phase == .computing || r.phase == .learning) && ProcessInfo.processInfo.systemUptime<end{
                RunLoop.main.run(until:Date().addingTimeInterval(0.008))
            }
        }
        func text(_ s:String,_ fast:String?=nil)->Bool{
            app.acceptWords(s,fromEar:fast != nil,fast:fast ?? "",nativeFinal:fast != nil)
        }
        let voice=app.rewards
        let form=voice.view(),initialRevision=app.revision
        let fixed=LessonVoice.longWord("这次的暗号是森林。")
        test(fixed=="森林" && LessonVoice.longWord("My code word is River.")=="river" && LessonVoice.longWord("my codeword is river")=="river","exact local teaching prefixes in two languages")
        test(["这次的暗号不是森林","这次的暗号是森林？","这次的暗号是森林吗","My code word is forest?","My code word is not forest","my codeword is stop","my code word is blue moon"].allSatisfy{LessonVoice.longWord($0)==nil},"explicit negative and multipart statements cannot prefill a code")
        voice.receiveLocalVoice("这次的暗号是森林","这次的暗号是森林",nativeFinal:false,token:nil)
        voice.receiveLocalVoice("这次的暗号是竹叶","这次的暗号是主页",nativeFinal:true,token:nil)
        test(form.reviewText.isEmpty && !voice.feedbackAvailable,"no local prefill on copied decoder or different words")
        voice.receiveLocalVoice("My codeword is River.","MY CODE WORD IS RIVER",nativeFinal:true,token:nil)
        test(form.reviewText=="river" && voice.seen==0 && app.revision==initialRevision && !voice.hasMemory,"even matching ASR results only prefill a word")
        snap(form.reviewView,"reward-voice-check")
        voice.receiveLocalVoice("这次的暗号是主页","这次的暗号是主页",nativeFinal:true,token:nil)
        test(form.reviewText=="主页" && voice.seen==0 && app.revision==initialRevision,"same wrong homophone cannot move the body without review")
        test(LessonVoice.rating("对","对",nativeFinal:true)==nil && LessonVoice.rating("Right","Right",nativeFinal:true)==nil &&
             LessonVoice.rating("对了","对了",nativeFinal:false)==nil && LessonVoice.rating("Yes","Wrong",nativeFinal:true)==nil,
             "rising bare confirmations, stale results and opposing ASR scores stay out of the learner")
        test(LessonVoice.rating("猜中了","猜中了",nativeFinal:true) == .good && LessonVoice.rating("猜错了","猜错了",nativeFinal:true) == .wrong && LessonVoice.rating("再试试","再试试",nativeFinal:true) == .retry,"explicit short feedback phrases preserve the correct binary direction")
        voice.shutdown()
        let programs=RewardLesson.pairActions.compactMap{Cue($0)?.code}
        test(programs.count==4 && Set(programs).count==4,"four distinct programs for crossed hands and signs")
        test(PairWords.parse("红星")==PairWords.parse("红 星") && PairWords.parse("Blue   Moon")?.text=="blue moon","normalized pairs, short Chinese and spaced English")
        test(["aa","红 红","blue","蓝 蓝","sk-xxx zz","blue \\& moon","red star and wave","run\ncmd","a blue"].allSatisfy{PairWords.parse($0)==nil},"reject an ambiguous pair, identical tokens, compound text and control characters")
        test(RewardIntent.parse("Train pair RED STAR",rating:false) == .pairTrial(PairWords(first:"red",second:"star"),false) &&
             RewardIntent.parse("拼词测验 蓝月",rating:false) == .pairTrial(PairWords(first:"蓝",second:"月"),true),"train and test are separate bilingual turns")
        test(RewardIntent.parse("拼词测验 蓝月？",rating:false) == .pairInvalid && RewardIntent.parse("test pair cancel red",rating:false) == .pairInvalid,"a question or command suffix cannot become a pair")
        var expression=LearningExpression()
        expression.mark(positive:false,corrected:false,at:1)
        let rejected=expression.value(at:1.19)
        expression.mark(positive:true,corrected:true,at:2)
        test(rejected<0 && expression.value(at:2.20)>0.6 && expression.value(at:4)==0,"actual graded event has a signed, time-limited expression")
        let start=app.revision
        snap(ui.reviewView,"pair-empty")
        ui.useExample(3);settle()
        test(!r.feedbackAvailable && !r.grade(true) && r.declined==1 && r.exams==1 && !r.hasMemory && app.revision==start,"untrained held-out example declined without motion or update")
        snap(ui.reviewView,"pair-declined")
        let fast=text("拼词 红星","拼词 蓝星")
        test(fast && r.seen==0 && app.revision==start,"crossed voice tokens block pair learning")
        let copied=app.acceptWords("拼词 红星",fromEar:true,fast:"拼词 红星",nativeFinal:false)
        test(copied && r.seen==0 && app.revision==start,"a copied ASR partial is not independent evidence")
        let trial=text("Train pair Cedar dusk")
        settle()
        test(trial && r.feedbackAvailable && r.observation?.pair?.exam==false && (r.observation?.events ?? 0)>0,"manual teaching uses two real cortical responses")
        let explanation=text("你刚才怎么猜的")
        test(explanation && app.transcript.string.contains("分辨两个词") || (explanation && app.transcript.string.contains("左右的线索")),"explain the selected factors from actual practice")
        test(r.feedbackAvailable && r.accepted==0,"an explanation cannot score or interrupt the pending choice")
        r.receiveLocalVoice("猜中了","猜中了",nativeFinal:true,token:UInt64.max)
        test(r.feedbackAvailable && r.accepted==0,"voice feedback is locked to a single still-live trial")
        let mark=text("Try again")
        settle()
        test(mark && r.seen==2 && r.accepted==1 && r.hasMemory && r.feedbackAvailable && r.updates>0,"pair retry learns exactly once and makes one more choice")
        test(!r.practiceExamples() && r.accepted==1,"synthetic instructor cannot overwrite personal practice")
        let control=text("暗号 流萤")
        let until=ProcessInfo.processInfo.systemUptime+5
        while app.rewards.phase == .computing && ProcessInfo.processInfo.systemUptime<until {
            RunLoop.main.run(until:Date().addingTimeInterval(0.01))
            if app.rewards.phase != .computing {break}
        }
        test(control && !r.active && app.rewards.feedbackAvailable && !r.grade(true),"the two teaching windows have exclusive credit assignment")
        app.rewards.shutdown();app.freeze()
        ui.reset();let one=r.hasMemory;ui.reset()
        test(one && !r.hasMemory && r.updates==0 && r.samples==[0,0,0],"two-step erase releases the learner and example counts")
        let before=app.revision
        let cancelled=r.practiceExamples()
        app.freeze()
        RunLoop.main.run(until:Date().addingTimeInterval(0.15))
        test(cancelled && !r.practicing && !r.hasMemory && r.lastPractice==nil && app.revision==before+1,"cancel background skeleton evaluation before committing any weights")
        let launched=r.practiceExamples()
        settle(35)
        if let info=r.lastPractice{
            print("PAIR rehearsal",info.attempts,"feedback",info.correct,"positive",info.simulatedFrames,"frames",info.changed,"weight changes",info.totalMS,"ms")
        }
        test(launched && !r.practicing && r.hasMemory && r.lastPractice?.measuredPrograms==4 && r.samples.allSatisfy{$0>=12} && r.samples.reduce(0,+)==r.accepted && app.revision==before+1,"three examples only, four skeletal programs measured, no visible body motion")
        snap(ui.reviewView,"pair-lesson")
        var learned=0
        let frozen=r.updates,t=r.accepted
        for s in ["蓝 月","月 蓝","红 星","星 红","蓝 星","星 蓝","红 月","月 红"] {
            let ok:Bool
            if s=="蓝 月" {ui.useExample(3);ok=true}
            else {ok=r.start(s,exam:true)}
            settle()
            guard let row=r.observation,let pair=row.pair else{continue}
            let target=(s.contains("蓝") ? 1:0)+(s.contains("月") ? 2:0)
            print("PAIR held-out or control",s,"choice",row.winner,"accepted",pair.chosen,"confidence",pair.confidence,"route",pair.route,"arcs",row.traces,"events",row.events,"ms",row.ms)
            if ok && pair.exam && pair.chosen && target==row.winner && app.context.lastProgram==Cue(r.actions[target])?.code {learned+=1}
            if s=="蓝 月" {snap(ui.reviewView,"pair-test")}
        }
        test(learned==8,"withheld combination, both orders and taught controls transfer to their matching skeletal motions")
        test(r.exams==8 && r.accepted==t && r.updates==frozen && !r.feedbackAvailable && !r.grade(false,retry:true),"test attempts discard eligibility and preserve weights")
        let rev=app.revision
        for input in ["红 蓝","星 月","流光 星","诸岛 砂砾"] {
            _=r.start(input,exam:true);settle()
        }
        test(r.declined>=4 && app.revision==rev && r.updates==frozen,"reject novel and same-role cues without motion")
        let manual=text("拼词 红 星")
        settle()
        snap(ui.reviewView,"pair-training")
        test(manual && r.feedbackAvailable && text("猜对了"),"pair-specific chat rating remains trainable")
        settle()
        test(r.accepted==t+1 && app.rewards.accepted==0,"one rating cannot modify both learners")
        r.shutdown();app.freeze()
        test(!app.sight.enabled && !app.ear.active && !app.talk.active && !app.pet.busy && !r.active && !ui.visible,"offline pair study never enabled sensors, playback or tools")
    }
}
