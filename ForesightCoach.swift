import AppKit
import simd

/// Only the most recent path is retained, in memory. This monitor never
/// passes predictions back into the movement solver or feedback training.
final class ForesightCoach {
    private unowned let app:Companion
    private weak var current:FingerMotion?
    private var panel:ForesightRoom?
    private var nextDraw=0.0,revision=0
    private(set) var left=TipObservationTrack(),right=TipObservationTrack()
    var live:Bool {current != nil}
    var visible:Bool {panel?.visible==true}
    var state:ForesightState {.init(id:revision,live:live,left:left.frames,right:right.frames)}
    var short:TipObservationTrack.Error {left.at100+right.at100}
    var long:TipObservationTrack.Error {left.at200+right.at200}
    init(_ owner:Companion){app=owner}
    func view()->ForesightRoom {
        if let panel {return panel}
        let v=ForesightRoom()
        v.onTry={ [weak self] in
            guard let self,!self.live else{return}
            let a=self.app
            if a.playCoach.active || a.ruleCoach.active || a.playCoach.following || !a.pathStudio.available || a.pet.busy {
                if !a.pet.testing && !a.chat.isVisible {a.show()}
                a.status.stringValue="先起身、收剑，切到全身，结束当前练习。"
                return
            }
            _=a.duetMind.invent(chat:false)
        }
        panel=v;return v
    }
    func show(){
        let room=view();room.update(state)
        guard !app.pet.testing else{return}
        if !app.pet.panel.isVisible {app.pet.home()}
        let anchor=app.pet.panel.frame
        room.show(near:app.chat.isVisible ? anchor.union(app.chat.frame):anchor)
        if !room.visible {room.show(near:anchor)}
    }
    func hide(){panel?.hide()}
    func clear(){
        current=nil;revision &+= 1;left=TipObservationTrack();right=TipObservationTrack()
        nextDraw=0;panel?.update(state)
    }
    func begin(_ run:FingerMotion){
        clear();current=run
        panel?.update(state)
    }
    func observe(_ run:FingerMotion,seconds:Double,l:SIMD3<Float>?,r:SIMD3<Float>?){
        guard current === run else{return}
        if let l {left.ingest(l,seconds:seconds)}
        if let r {right.ingest(r,seconds:seconds)}
        if visible {
            let now=ProcessInfo.processInfo.systemUptime
            if now>=nextDraw {nextDraw=now+0.1;panel?.update(state)}
        }
    }
    func finish(_ run:FingerMotion,success:Bool){
        guard current === run else{return}
        if !success {clear();return}
        current=nil
        left.interrupt();right.interrupt()
        panel?.update(state)
    }
    func report(_ en:Bool)->String {
        let a=short,b=long
        guard let first=a.rms,let second=b.rms,a.n>=3,b.n>=3 else{
            if live {return en ? "I'm waiting for both prediction intervals to elapse.":"还在等前几次预测到期，等指尖真的走到那一刻再核对。"}
            return en ? "Try “Improvise a dance” first. I need actual fingertip measurements to check a prediction." :
                "先说「自己编一段舞」。我得先记录自己的指尖怎么走，才能核对。"
        }
        let when=en ? (live ? "So far":"On my last path"):(live ? "到目前为止":"上一次描线时")
        if en {
            return String(format:"%@, my virtual fingertips were %.2f mm off at 100 ms and %.2f mm off at 200 ms. Those are 3D RMS errors over %d and %d checked predictions.",when,first,second,a.n,b.n)
        }
        return String(format:"%@，我提前 100 毫秒猜指尖位置，偏差 %.2f 毫米。提前 200 毫秒时，偏差 %.2f 毫米。分别核对了 %d 和 %d 次，算的是虚拟骨架上的三维均方根误差。",when,first,second,a.n,b.n)
    }
    enum Request {case open,close,explain,result
        static func parse(_ text:String)->Self?{
            let raw=text.precomposedStringWithCompatibilityMapping.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
            guard raw.utf8.count<175,!raw.contains(where:{$0.isNewline || "@!|;<>".contains($0)}) else{return nil}
            let key=raw.filter{$0.isLetter || $0.isNumber}
            switch key{
            case "你是怎么预判指尖的","你怎么预判手指的","你能预判自己的手吗","你怎么预测自己的手","你怎么知道手往哪走","什么是指尖预判",
                 "howdoyoupredictyourfingertips","howdoyoupredictyourhands","canyoupredictyourfingertips":return .explain
            case "刚才你预判准了吗","你刚才预判准了吗","刚才预判准了吗","你预判准了吗","你预判得准吗","指尖预判准吗","指尖预判有多准","指尖预判误差","预判指尖的误差是多少","你对自己的手预测得准吗",
                 "howaccuratewasyourprediction","howaccuratewereyourfingertippredictions","howaccuratewasyourfingertipprediction","howwelldidyoupredictyourhands":return .result
            default:break
            }
            guard !raw.contains("?") else{return nil}
            switch key {
            case "指尖预判","打开指尖预判","显示指尖预判","给我看指尖预判","让我看看你的指尖预判","看看你的指尖预判",
                 "openfingertipprediction","openfingertippredictions","openthefingertippredictions","showmeyourfingertipprediction","showfingertippredictions","showmeyourfingertippredictions":return .open
            case "关闭指尖预判","收起指尖预判","hidefingertippredictions","closefingertippredictions":return .close
            default:return nil
            }
        }
        static func decoded(_ text:String,paired:String)->Self? {
            if let q=parse(text){return q}
            guard let k=SpeechAgreement.key(text),parse(paired) == .open else{return nil}
            switch k {
            case "openfingerrttippredictions","showmeyourfinertippredictions","showmeyourfingertippreditions":return .open
            default:return nil
            }
        }
    }
    @discardableResult func answer(_ text:String,spoken:Bool,fast:String,nativeFinal:Bool)->Bool{
        guard let request=Request.parse(text) ?? (spoken && nativeFinal ? Request.decoded(text,paired:fast):nil) else{return false}
        let en=DialogueKey(text).english
        let reply:String
        if spoken && (!nativeFinal || Request.decoded(fast,paired:text) != request){
            reply=en ? "I couldn't verify the question. Please type it.":"两次听到的问法没有核对上，可以打字再问。"
        }else{
            switch request {
            case .open:
                show()
                reply=en ? "Here's my fingertip forecast. Try a dance to see it live." : "打开了。点「试一段」，就能边看我跳舞边核对预测。"
            case .close:
                hide();reply=en ? "I've closed the forecast window.":"预判窗口收起来了。"
            case .result:reply=report(en)
            case .explain:
                reply=en ? "I use the past 200 milliseconds of each fingertip's path to correct a constant-speed guess. I compare it with my virtual hand after 100 and 200 milliseconds." :
                    "我只看各自指尖最近 200 毫秒走过的路。先按现在的速度往前推，再用练过的小网络修正。等 100 和 200 毫秒过去，就和实际位置核对。"
            }
        }
        app.lastLocaleEnglish=en
        app.write(spoken ? "语音":"你",text);app.write("星芽",reply)
        if !app.pet.busy {
            app.status.stringValue="指尖预判 · 本机"
            if !app.pet.testing {app.stopSpeaking();app.say(reply,monitorTurn:spoken)}
        }
        return true
    }
}
extension Companion {
    @objc func showForesight(){foresight.show()}
}
