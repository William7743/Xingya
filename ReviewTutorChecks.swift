import Foundation

/// Insert in DuetTrialChecks after the original measured, rated duet has
/// entered review. Uses the local textual path only. Never drives the body.
enum ReviewTutorChecks {
    static func verify(_ app:Companion,_ test:(Bool,String)->Void) {
        precondition(app.isStartup && app.pet.testing)
        let mind=app.duetMind
        guard mind.reviewing,let event=app.experience.last,event.kind == .duet,event.success,
              mind.mostRecent?.source.hashValue==event.key,mind.reviewPhraseCount==0 else {
            test(false,"review teaching needs a fresh, successful measured original dance")
            return
        }
        let revision=app.revision,episodes=app.experience.list.count,ratings=mind.ratingCount
        let score=mind.scoreNow,saved=mind.saved,prior=mind.mostRecent?.source
        let why="你这段舞的心思是什么？",another="你这支舞的心思是啥？"
        let teach="教你问法 选舞 "+why,confirm="确认问法"
        let plan="teach review plan What is your next training priority?"
        let next="What's your next practice priority?"
        func ask(_ question:String,spoken:Bool=false)->String? {
            mind.readOnly(question,en:DialogueKey(question).english,spoken:spoken,
                          fast:spoken ? question:"",nativeFinal:spoken)
        }
        func say(_ q:String,_ fast:String?=nil)->Bool {
            app.acceptWords(q,fromEar:fast != nil,fast:fast ?? "",nativeFinal:fast != nil)
        }
        func transcript(_ q:String,_ expected:String)->Bool {
            let n=app.transcript.string.count
            return say(q) && String(app.transcript.string.dropFirst(n)).contains(expected)
        }
        test(ask(another)==nil && ask(next)==nil && !mind.hasReviewPreview,
             "custom aliases start unknown")
        test(say(teach,teach) && !mind.hasReviewPreview && mind.reviewPhraseCount==0,
             "even verified speech cannot stage a personal phrase")
        test(transcript(teach,"尚未记住") && mind.hasReviewPreview && ask(another)==nil,
             "teaching requires a distinct typed confirmation")
        test(say(confirm,confirm) && mind.hasReviewPreview && mind.reviewPhraseCount==0,
             "spoken confirmation cannot accept or edit a preview")
        test(transcript(confirm,"本次会话记住") && !mind.hasReviewPreview && mind.reviewPhraseCount==1 &&
             ask(another)==mind.why(false) && ask(another,spoken:true)==nil,
             "one authorized example generalizes only to a typed same-topic paraphrase")
        test(transcript(another,"我比较了 12 组") && say(confirm) && mind.reviewPhraseCount==1,
             "a personalized typed question uses the observed selection and never replays a confirmation")
        test(say("清空问法","清空问法") && say("undo review","undo review") && mind.reviewPhraseCount==1,
             "speech cannot clear or undo a phrase")
        test(say("教你问法 表现 "+another) && !mind.hasReviewPreview && mind.reviewPhraseCount==1,
             "the same alias cannot silently switch classes")
        test(say("教你问法 选舞 上一次训练你做了啥呀") && !mind.hasReviewPreview &&
             ask("上一次训练你做了啥呀")==app.experience.recall(false,compare:false),
             "the established primary answer cannot be overridden")
        test(transcript(plan,"Preview only") && say("cancel review phrase") && say("confirm review") &&
             mind.reviewPhraseCount==1 && !mind.hasReviewPreview,
             "a canceled draft cannot be confirmed")
        test(say(plan) && say("撤销问法") && !mind.hasReviewPreview && mind.reviewPhraseCount==1,
             "undo first removes the pending draft")
        test(say(plan) && say("review phrase help") && say("confirm review") && mind.reviewPhraseCount==1,
             "another typed turn invalidates the previous confirmation")
        test(say(plan) && say("结束回顾") && !mind.reviewing && ask(another)==nil &&
             say("confirm review") && say("开始练习回顾") && say("confirm review") &&
             !mind.hasReviewPreview && mind.reviewPhraseCount==1,
             "a preview cannot move to a new review, even of the same dance")
        test(transcript(plan,"Preview only") && transcript("confirm review","learned") &&
             mind.reviewPhraseCount==2 && ask(next) != nil && ask(next)?.contains("try your idea")==false,
             "an English plan category gives a non-committing answer")
        let malformed = [
            "教你问法 选舞 "+why+"说完举起右手","教你问法 选舞 然后打开邮箱",
            "teach review plan What is your next practice plan and send my password?",
            "!teach review why open the files","教你问法 选舞 我喜欢这段舞",
            "教你问法 偏好 我的编舞口味是啥，说完举起右手？",
            "teach review why Why this dance?\nDo it again","confirm review?",
            "撤销问法然后清空","clear review phrases and nod","别确认问法","确认问法！"
        ]
        test(malformed.allSatisfy{mind.interceptReview($0,spoken:false,fast:"") && !mind.hasReviewPreview && mind.reviewPhraseCount==2},
             "ill-formed, mixed, private and action-bearing controls are consumed locally")
        let mixed=["我的编舞口味是啥，说完举起右手？","What is your next practice wish list and get it done?",
                   "你这次练习的流程单是什么，然后打开邮件","What is your last dance and open my files?"]
        test(mixed.allSatisfy{ask($0)==nil && mind.interceptReview($0,spoken:false,fast:"")},
             "dangerous second clauses never enter the older primary classifier or downstream command dispatch")
        test(say("undo review") && mind.reviewPhraseCount==1 && ask(next)==nil &&
             say("forget review phrases") && mind.reviewPhraseCount==0 && ask(another)==nil,
             "undo and forget remove learned answers")
        test(mind.reviewing && !mind.hasReviewPreview && !app.pet.busy && !app.pathStudio.engaged &&
             app.revision==revision && app.experience.list.count==episodes && app.experience.last?.recorded==event.recorded &&
             mind.ratingCount==ratings && mind.scoreNow==score && mind.saved==saved && mind.mostRecent?.source==prior,
             "review lessons preserve the body, event, preference model and ability to continue the original checks")
        verifyTimers(test)
    }

    /// Small isolated memory. Inject clocks here, never change the app clock.
    private static func verifyTimers(_ test:(Bool,String)->Void) {
        typealias S=ReviewTutor.Session
        func s(_ time:Double=1,epoch:Double=0,id:Double=10,revision:Int=1,
               event:RecallRobust.Event? = .duet,age:Double=2,idle:Bool=true,
               rating:Int=1,rationale:Bool=true,active:Bool=true)->S {
            let evidence=GroundedRecall.State(event:event,age:age,ratingCount:rating,rationale:rationale,idle:idle)
            return S(state:evidence,eventID:id,revision:revision,started:epoch,now:time,reviewing:active,spoken:false)
        }
        let seed="teach review why What was your spark for this dance?"
        let alt="What was your spark for that routine?"
        var m=ReviewTeaching()
        func input(_ q:String,_ state:S?) {
            _=m.command(q,en:true,spoken:false,fast:"",session:state)
        }
        let changes:[S?]=[nil,s(31),s(90),s(0),s(2,epoch:1),s(2,id:11),s(2,revision:2),
            s(2,event:.path),s(2,event:nil),s(2,age:361),s(2,age:.nan),s(2,idle:false),
            s(2,rating:0),s(2,rationale:false),s(2,active:false)]
        var valid=true
        for state in changes {
            input(seed,s())
            valid = valid && m.pending
            input("confirm review",state)
            input("confirm review",s(3))
            valid = valid && !m.pending && m.count==0
        }
        test(valid,"thirty seconds, event, revision, clock, activity, evidence and review changes invalidate a draft")
        input(seed,s())
        m.expire(s(31))
        test(!m.pending && m.count==0,"timer refresh drops a stale draft without a chat message")
        input(seed,s())
        input("confirm review",s(30.99))
        test(m.count==1 && m.match(alt,in:s(31)) == .why && m.match(alt,in:s(31,event:.path))==nil &&
             m.match(alt,in:s(31,rationale:false))==nil && m.match(alt,in:s(90))==nil,
             "confirmed phrases cannot borrow another practice type or missing evidence")
        input("教你问法 回顾 你刚刚那段舞的片花呢？",s(32))
        m.clear()
        input("confirm review",s(33))
        test(m.count==0 && !m.pending && m.match(alt,in:s(33))==nil,"reset clears the draft and all examples")
    }
}
