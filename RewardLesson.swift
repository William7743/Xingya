import AppKit
import CryptoKit

/// One short invented word is represented by a session-local sensory pattern.
/// No word->answer table is stored. Only the signed evaluation reaches the
/// projection update. A separate circuit avoids rewinding the live pose loop.
enum RewardWord {
    static func parse(_ s:String)->String? {
        guard s.utf8.count<=80 else{return nil}
        let t=s.trimmingCharacters(in:.whitespacesAndNewlines).lowercased().precomposedStringWithCanonicalMapping
        guard !t.isEmpty,t.count<=14 else{return nil}
        let chinese=t.unicodeScalars.allSatisfy{(0x4e00...0x9fff).contains($0.value)}
        if chinese && t.count<=6 {return t}
        if t.utf8.allSatisfy({(97...122).contains($0)}) && t.count>=2 {return t}
        return nil
    }
    static func stimulus(_ text:String,salt:UUID)->UInt64 {
        let hash=SHA256.hash(data:Data((salt.uuidString+"/"+text).utf8))
        return hash.prefix(8).reduce(UInt64(0)){($0<<8)|UInt64($1)}
    }
}

protocol TeachingWindow:AnyObject {
    var visible:Bool {get}
    func render()
    func renderClock()
    func resetField()
    func hide()
    func syncField(_ text:String)
}

struct PairEvidence {
    let compatible:Float
    let confidence:Float
    let strength:Float
    let probabilities:[Float]
    let route:Int
    let roleConfidence:Float
    let chosen:Bool
    let exam:Bool
}

private struct Stimulus {
    let first:UInt64
    var second:UInt64?
    var exam=false
    var example:Int?
}

struct RewardObservation {
    var token:UInt64
    var winner:Int
    var spikes:[Int]
    var cells,events,traces:Int
    var time:Double
    var ms:Double
    var pair:PairEvidence?
}

/// All access to the opaque native pointer, including deletion, is serialized.
/// The worker receives no text, actions, camera input or conversation history.
private final class RewardEngine {
    private let queue=DispatchQueue(label:"local.xingya.reward",qos:.userInitiated)
    private var core:UnsafeMutableRawPointer?
    private var pending:UInt64?
    private let seed:UInt32
    private let paired:Bool
    init(testing:Bool,paired:Bool) {
        self.paired=paired
        seed=testing ? 207743:UInt32.random(in:1...UInt32.max)
    }
    private func prepare(){
        if core==nil {
            core=paired ? transfer_create(24320,96,seed):reward_circuit_create(24320,96,seed)
        }
    }
    private func discard(){
        if let token=pending {
            if paired {_=transfer_discard(core,token)}
            else {_=reward_circuit_discard(core,token)}
            pending=nil
        }
    }
    func warm(){queue.async{self.prepare()}}
    private func evaluate(_ code:Stimulus)->RewardObservation? {
        let start=ProcessInfo.processInfo.systemUptime
        prepare();discard()
        let t=ProcessInfo.processInfo.systemUptime
        if let second=code.second {
            guard paired else{return nil}
            var row=TransferChoice()
            let valid=transfer_choose(core,code.first,second,t,code.exam ? 0:1,&row)==1
            guard valid,row.action<4,row.corticalSpikes>0,row.confidence.isFinite else{
                if row.trial>0 {_=transfer_discard(core,row.trial)}
                return nil
            }
            if row.trial>0 {
                pending=row.trial
                if code.exam {discard()} // No evaluation can alter synapses.
            }
            let p=row.actionProbability
            let explanation=PairEvidence(compatible:row.roleCompatibility,confidence:row.confidence,
                strength:min(row.tokenSupport.0,row.tokenSupport.1),probabilities:[p.0,p.1,p.2,p.3],
                route:Int(row.route),roleConfidence:row.roleConfidence,chosen:row.accepted==1,exam:code.exam)
            return RewardObservation(token:row.trial,winner:Int(row.action),spikes:[],cells:Int(row.corticalCells),
                    events:Int(row.corticalSpikes),traces:Int(row.preCells),time:t,
                    ms:(ProcessInfo.processInfo.systemUptime-start)*1000,pair:explanation)
        }
        guard !paired else{return nil}
        var row=RewardChoice()
        guard reward_circuit_choose(core,code.first,t,&row)==1,row.action<4,row.preCells>0 else{
            if row.trial>0 {_=reward_circuit_discard(core,row.trial)}
            return nil
        }
        pending=row.trial
        let a=row.actionGroupSpikes
        return RewardObservation(token:row.trial,winner:Int(row.action),
                spikes:[Int(a.0),Int(a.1),Int(a.2),Int(a.3)],cells:Int(row.corticalCells),
                events:Int(row.corticalSpikes),traces:Int(row.preCells),time:t,
                ms:(ProcessInfo.processInfo.systemUptime-start)*1000)
    }
    func choose(_ code:Stimulus,_ done:@escaping (RewardObservation?)->Void) {
        queue.async {
            let row=self.evaluate(code)
            DispatchQueue.main.async {done(row)}
        }
    }
    func rate(_ token:UInt64,good:Bool,at t:Double,_ done:@escaping(Int?)->Void) {
        queue.async {
            var count:Int?
            if self.pending==token {
                let ok=self.paired ? transfer_feedback(self.core,token,good ? 1:-1,t):
                    reward_circuit_feedback(self.core,token,good ? 1:-1,t)
                if ok==1 {
                    self.pending=nil
                    count=Int(self.paired ? transfer_changes(self.core):reward_circuit_changes(self.core))
                }else{self.discard()}
            }
            let result=count
            DispatchQueue.main.async {done(result)}
        }
    }
    func releaseChoice(){queue.async{self.discard()}}
    private func close(){
        guard let handle=core else{return}
        if paired {transfer_close(handle)}else{reward_circuit_close(handle)}
        core=nil;pending=nil
    }
    func shutdown(){queue.async{self.close()}}
    deinit {close()}
}

final class RewardLesson:NSObject,NSWindowDelegate {
    unowned let host:Companion
    static let actions=["点头","挥右手","左手比耶","鞠躬"]
    static let actionsEN=["nod","wave my right hand","make a peace sign with my left hand","bow"]
    enum Phase {case quiet,computing,asking,learning}
    private var rehearsal:PairPracticeTicket?
    private(set) var lastPractice:RehearsalSummary?
    var practicing:Bool {rehearsal != nil}
    private var engine:RewardEngine?
    private var sessionKey=UUID()
    // Make the diagnostic executable reproducible. User sessions use a new
    // random salt at launch and again on each explicit reset.
    private var salt:UUID {
        if paired && host.pet.testing {return UUID(uuidString:"5CEE3039-7630-40FE-9B10-6006A08E1F94")!}
        return sessionKey
    }
    private var generation=0
    private var revision=0
    private var deadline=0.0
    private var timer:Timer?
    let paired:Bool
    static let pairActions=["挥左手","挥右手","左手比耶","右手比耶"]
    static let pairActionsEN=["wave my left hand","wave my right hand","make a peace sign with my left hand","make a peace sign with my right hand"]
    var actions:[String] {paired ? Self.pairActions:Self.actions}
    var actionsEN:[String] {paired ? Self.pairActionsEN:Self.actionsEN}
    private(set) var exams=0,declined=0
    private(set) var samples=[0,0,0]
    private var candidate:Stimulus?
    private var onChat=false
    private var english=false
    private var speakBack=false
    private(set) var phase=Phase.quiet
    private(set) var seen=0,accepted=0,updates=0
    private(set) var observation:RewardObservation?
    private(set) var notice="心里选一个动作，给我一个词。先别告诉我答案。"
    private(set) var recent=[Bool]()
    private(set) var adjustment:String?
    private(set) var hasMemory=false
    private(set) var experiment=0
    var studio:TeachingWindow?
    var confirmUntil:G=0
    var feedbackAvailable:Bool {phase == .asking && host.revision==revision && remaining>0}
    var active:Bool {phase != .quiet || studio?.visible==true}
    var remaining:Double {max(0,deadline-ProcessInfo.processInfo.systemUptime)}
    var waiting:Bool {phase == .asking || phase == .computing}
    var available:Bool {
        guard let pet=host.pet else{return false}
        return !pet.busy && !pet.drag && !pet.nap && !pet.examining && (pet.panel.isVisible || pet.testing) &&
          !host.strokes.recording && !host.signals.teaching && !host.lesson.enabled && !host.objectStudy.busy
    }
    init(_ host:Companion,paired:Bool=false) {
        self.host=host;self.paired=paired
        super.init()
        if paired {notice="先练三种搭配，再试试没教过的第四种。"}
    }
    private func worker()->RewardEngine{
        if let e=engine{return e}
        let e=RewardEngine(testing:host.pet.testing,paired:paired);engine=e;return e
    }
    func prepare(){worker().warm()}
    private func message(_ text:String,reply:Bool=true) {
        notice=text
        studio?.render()
        if reply && onChat {
            host.write("星芽",text);host.status.stringValue=paired ? "拼词学习 · 本机":"暗号学习 · 本机"
            if !host.pet.testing && !host.pet.busy && !text.isEmpty {host.say(text,monitorTurn:speakBack)}
        }
    }
    func voiceNotice(_ text:String){notice=text;studio?.render()}
    func suggestWord(_ word:String){
        interrupt();onChat=false
        studio?.syncField(word)
        voiceNotice(paired ? "请核对两个词，再点练习或测验。":"请核对上方的词，确认后点「试一次」。")
    }
    func invalidWord(){
        notice=paired ? "请用空格隔开两个不同的虚构词。":"请输入 1 至 6 个汉字或 2 至 14 个英文字母。别用真实密码。"
        studio?.render()
    }
    /// Starting another round discards (never rewards) the ungraded episode.
    @discardableResult func start(_ input:String,chat:Bool=false,en:Bool=false,spoken:Bool=false,exam:Bool=false,example:Int?=nil)->Bool {
        let first:String,second:String?
        if paired {
            guard let terms=PairWords.parse(input) else{invalidWord();return false}
            first=terms.first;second=terms.second
        }else{
            guard !exam,let word=RewardWord.parse(input) else{invalidWord();return false}
            first=word;second=nil
        }
        guard phase != .learning && phase != .computing else{return false}
        interrupt()
        let opposite=paired ? host.rewards:host.pairs
        if opposite.active {opposite.close()}
        onChat=chat;english=en;speakBack=spoken
        guard available else {message(en ? "Let's try after the current activity.":"等这一轮结束，再来试暗号吧。");return false}
        if !chat {host.stopSpeaking();host.choices.cancel();host.mind?.dismissInvitation()}
        if chat && studio?.visible==true {studio?.syncField(input)}
        let code=Stimulus(first:RewardWord.stimulus(first,salt:salt),
                          second:second.map{RewardWord.stimulus($0,salt:salt)},exam:exam,example:example)
        run(code)
        return true
    }
    private func run(_ code:Stimulus) {
        generation &+= 1
        let job=generation
        confirmUntil=0;revision=host.revision;phase = .computing;candidate=code
        message(english ? "Thinking…":"我猜一下…",reply:false)
        worker().choose(code){[weak self] result in
            guard let self,self.generation==job,self.phase == .computing else{return}
            guard self.available,self.revision==self.host.revision else{self.interrupt();return}
            guard let row=result,DateIntervalCheck.live(row.time),let cmd=Cue(self.actions[row.winner]),!cmd.stop else{
                self.interrupt();self.message(self.english ? "I couldn't pick an action this time.":"这次没选出动作，请再试一次。");return
            }
            self.phase = .quiet
            if code.exam {
                self.observation=row;self.candidate=nil;self.exams+=1
                if row.pair?.chosen != true {
                    self.declined+=1
                    self.message(self.english ? "I don't have enough evidence to choose.":"这两个词的线索还不够，我先不猜。")
                    return
                }
            }
            guard self.host.acceptMotion(cmd.code,exact:true) else{
                self.engine?.releaseChoice();self.candidate=nil
                self.message(self.english ? "Let's try again.":"我没能做出动作，请再试一次。");return
            }
            self.revision=self.host.revision
            let name=self.actions[row.winner],englishName=self.actionsEN[row.winner]
            if code.exam {
                self.message(self.english ? "My answer is to "+englishName+". No training this round.":"我会「"+name+"」。这次测验没有改动权重。")
                return
            }
            self.phase = .asking;self.seen+=1;self.observation=row
            self.deadline=row.time+30
            self.timer?.invalidate()
            let tick=Timer(timeInterval:0.25,repeats:true){[weak self] _ in self?.tick()}
            self.timer=tick;RunLoop.main.add(tick,forMode:.common)
            self.message(self.english ? "I chose to "+englishName+". How did I do?":"我选了「"+name+"」。猜中了吗？")
        }
    }
    func tick(){
        if phase == .asking {
            if !feedbackAvailable || !available {interrupt();return}
            studio?.renderClock()
        }
    }
    func interrupt(){
        host.endTrainingCapture(self)
        guard phase != .quiet else{return}
        generation &+= 1;timer?.invalidate();timer=nil
        let wasPracticing=practicing
        rehearsal?.cancel();rehearsal=nil
        candidate=nil
        if phase != .learning {engine?.releaseChoice()}
        phase = .quiet;confirmUntil=0
        notice=english ? "Round closed. No more feedback for this attempt.":"本轮已结束。给我一个词，再来试一次。"
        if wasPracticing {notice="示例练习已取消，没有保留这次练习的权重。"}
        studio?.render()
    }
    func inputChanged(){host.endTrainingCapture(self);confirmUntil=0;if phase != .quiet {interrupt()}else{studio?.render()}}
    /// Exactly one binary evaluation per displayed action. "Try again" may
    /// start exactly one more round. There is never a reward or retry loop.
    @discardableResult func grade(_ good:Bool,retry:Bool=false,chat:Bool=false,en:Bool=false,spoken:Bool=false)->Bool {
        guard feedbackAvailable,available,let cue=candidate,let row=observation,let worker=engine else{
            if phase == .asking {interrupt()};return false
        }
        host.endTrainingCapture(self)
        let stamp=ProcessInfo.processInfo.systemUptime
        let job=generation
        timer?.invalidate();timer=nil;candidate=nil;phase = .learning
        confirmUntil=0;onChat=chat;english=en;speakBack=spoken
        message(en ? "Learning…":"正在调整连接…",reply:false)
        worker.rate(row.token,good:good,at:stamp){[weak self] count in
            guard let self,self.engine === worker else{return}
            // Even if a new activity cancelled replay, an already explicit
            // rating may have been applied. Keep the counters truthful.
            if let n=count {
                if let i=cue.example,self.samples.indices.contains(i){self.samples[i]+=1}
                if self.generation==job && self.phase == .learning {
                    self.host.pet.learningFace.mark(positive:good,corrected:self.recent.last==false,at:now())
                }
                self.accepted+=1;self.updates+=n;self.hasMemory = self.hasMemory || n>0
                self.recent=Array((self.recent+[good]).suffix(18))
                self.adjustment=(good ? "对了":"再试")+" · 上次调整 "+String(n)+" 条连接"
            }
            guard self.generation==job,self.phase == .learning else{self.studio?.render();return}
            self.phase = .quiet
            guard let n=count else{
                self.message(en ? "That round expired.":"这一轮已过期。");return
            }
            if retry && !good && self.available && self.host.revision==self.revision {
                self.run(cue);return
            }
            let yes=good ? "我会更倾向于这个动作。":"下次我会少选这个动作。"
            let yesEN=good ? "I'll favor that action.":"I'll favor other actions."
            self.message(n>0 ? (en ? yesEN:yes):(en ? "The weights didn't change this round.":"这一轮的连接权重没变。"))
        }
        return true
    }
    func reset(){
        interrupt();generation &+= 1;engine?.shutdown();engine=nil;sessionKey=UUID()
        onChat=false;english=false;speakBack=false;candidate=nil;observation=nil;confirmUntil=0
        seen=0;accepted=0;updates=0;hasMemory=false;adjustment=nil;recent=[];experiment+=1
        samples=[0,0,0];exams=0;declined=0;lastPractice=nil
        notice=paired ? "已清空拼词练习。可以换一套新规则。":"练习已清空。给我一个新词，从头试试。"
        studio?.resetField();studio?.render()
    }
    func close(){
        interrupt();studio?.hide()
    }
    func shutdown(){close();reset()}
}

private enum DateIntervalCheck {
    static func live(_ t:Double)->Bool {
        let age=ProcessInfo.processInfo.systemUptime-t
        return age>=0 && age<30
    }
}

private extension RewardEngine {
    /// Run on the engine's own serial queue using its normal cortical and
    /// projection implementation. No call into the visible pet or its memory.
    func rehearse(salt:UUID,ticket:PairPracticeTicket,progress:@escaping(Int,Int)->Void,done:@escaping(RehearsalSummary?)->Void){
        queue.async {
            let result=self.course(salt:salt,ticket:ticket,progress:progress)
            DispatchQueue.main.async {done(result)}
        }
    }
    private func course(salt:UUID,ticket:PairPracticeTicket,progress:@escaping(Int,Int)->Void)->RehearsalSummary? {
        guard paired else{return nil}
        let start=ProcessInfo.processInfo.systemUptime
        let lessons=PairTarget.examples
        var summary=RehearsalSummary()
        // The four canonical programs do not vary during this exercise.
        // Cache one measured trajectory per program only for this run.
        var measured=[String:PairJudgement]()
        for name in RewardLesson.pairActions {
            guard !ticket.cancelled,let cmd=Cue(name),!cmd.stop,
                  let observed=PairJudge.observe(cmd.code,cancelled:{ticket.cancelled}) else{return nil}
            measured[cmd.code]=observed
            summary.simulatedFrames+=observed.frames
            let n=measured.count
            DispatchQueue.main.async {progress(0,n)}
        }
        guard measured.count==4,Set(measured.values.map{($0.right ? 1:0)+($0.peace ? 2:0)}).count==4 else{return nil}
        summary.measuredPrograms=measured.count
        let codes=lessons.map{target in
            Stimulus(first:RewardWord.stimulus(target.words.first,salt:salt),
                     second:RewardWord.stimulus(target.words.second,salt:salt))
        }
        // Deterministic counterbalancing, independent of cue or desired action.
        let orders=[[1,2,0],[0,2,1],[2,1,0],[0,1,2],[1,0,2],[2,0,1]]
        for epoch in 0..<12 {
            for i in orders[epoch%orders.count] {
                var cue=codes[i]
                if (epoch+i)%2==0,let b=cue.second {cue=Stimulus(first:b,second:cue.first)}
                for _ in 0..<5 {
                    guard !ticket.cancelled,let row=evaluate(cue),let cmd=Cue(RewardLesson.pairActions[row.winner]),
                          let pose=measured[cmd.code],pending==row.token else{return nil}
                    let positive=lessons[i].compare(pose)
                    guard transfer_feedback(core,row.token,positive ? 1:-1,ProcessInfo.processInfo.systemUptime)==1 else{return nil}
                    pending=nil
                    summary.attempts+=1;summary.perExample[i]+=1
                    summary.changed+=Int(transfer_changes(core))
                    summary.recent=Array((summary.recent+[positive]).suffix(18))
                    if positive {summary.correct+=1;break}
                }
            }
            let n=summary.attempts
            DispatchQueue.main.async {progress(epoch+1,n)}
        }
        summary.totalMS=(ProcessInfo.processInfo.systemUptime-start)*1000
        return ticket.cancelled ? nil:summary
    }
}

extension RewardLesson {
    @discardableResult func practiceExamples()->Bool {
        if rehearsal != nil {interrupt();return true}
        guard paired,phase == .quiet,available,!hasMemory,accepted==0 else{
            notice="已有学习记录时不会启动示例。请先结束本轮或清空拼词。"
            studio?.render();return false
        }
        let ticket=PairPracticeTicket()
        let fresh=RewardEngine(testing:host.pet.testing,paired:true)
        rehearsal=ticket;generation &+= 1;let job=generation
        onChat=false;confirmUntil=0;english=false;speakBack=false
        revision=host.revision
        host.stopSpeaking();host.choices.cancel();host.mind?.dismissInvitation()
        phase = .computing
        observation=nil;studio?.resetField()
        message("我先在独立骨架上试动作，量一量两只手和手指。",reply:false)
        fresh.rehearse(salt:salt,ticket:ticket,progress:{[weak self] step,n in
            guard let self,self.rehearsal===ticket,self.generation==job else{return}
            if !self.available || self.revision != self.host.revision {self.interrupt();return}
            self.notice=step==0 ? "骨架已试做 "+String(n)+" / 4 个动作。":
                "示例练习 "+String(step)+" / 12 轮，骨架反馈 "+String(n)+" 次。"
            self.studio?.render()
        },done:{[weak self] summary in
            guard let self,self.rehearsal===ticket,self.generation==job else{fresh.shutdown();return}
            self.rehearsal=nil;self.phase = .quiet
            guard self.available,self.revision==self.host.revision,let result=summary,result.changed>0 else{
                fresh.shutdown();self.message("没能完成骨架试做，原来的连接保持不变。",reply:false);return
            }
            self.engine?.shutdown();self.engine=fresh
            self.lastPractice=result;self.hasMemory=true
            self.samples=result.perExample;self.accepted=result.attempts;self.seen=result.attempts
            self.recent=result.recent;self.updates=result.changed
            self.adjustment="骨架对照 "+String(result.attempts)+" 次"
            self.message("前三组练完了。点「蓝 月　测验」，考考我没练过的组合。",reply:false)
        })
        return true
    }
}
