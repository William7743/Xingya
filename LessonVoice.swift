import AppKit

/// A manual teaching capture is bound to a single listener generation. It
/// never falls through to the ordinary chat, tools, or motor command router.
final class LessonVoice {
    let lesson:RewardLesson
    let nonce:Int
    let token:UInt64?
    init(_ lesson:RewardLesson,nonce:Int){
        self.lesson=lesson;self.nonce=nonce
        token=lesson.feedbackAvailable ? lesson.observation?.token:nil
    }
    static func longWord(_ text:String)->String? {
        guard text.utf8.count<=138 else{return nil}
        let raw=text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        let s=raw.hasSuffix("。") || raw.hasSuffix(".") ? String(raw.dropLast()):raw
        let zh="这次的暗号是"
        let invalid:Set<String>=["训练","停止","结束","取消","关闭","不要","不对","没错","stop","cancel","quit","exit","no","not","never"]
        if s.hasPrefix(zh) {
            let rest=s.dropFirst(zh.count)
            let w=String(rest.first==" " ? rest.dropFirst():rest)
            guard w.count==2,w.unicodeScalars.allSatisfy({(0x4e00...0x9fff).contains($0.value)}),!invalid.contains(w),
                  !w.contains(where:{"不没勿".contains($0)}) else{return nil}
            return w
        }
        for prefix in ["my code word is ","my codeword is "] where s.hasPrefix(prefix) {
            let w=String(s.dropFirst(prefix.count))
            guard (2...14).contains(w.utf8.count),w.utf8.allSatisfy({(97...122).contains($0)}),!invalid.contains(w) else{return nil}
            return w
        }
        return nil
    }
    static func word(_ text:String)->String? {
        if let name=longWord(text) {return name}
        if case .trial(let name)=RewardIntent.parse(text,rating:false){return name}
        return nil
    }
    static func rating(_ text:String,_ quick:String,nativeFinal:Bool)->RewardIntent? {
        guard nativeFinal,!quick.isEmpty,let candidate=RewardIntent.parse(text,rating:true),candidate.rating,
              RewardIntent.parse(quick,rating:true)==candidate,
              !["对","right"].contains(DialogueKey(text).words),
              !["对","right"].contains(DialogueKey(quick).words) else{return nil}
        return candidate
    }
}

extension Companion {
    func trainingCaptureUpdate(_ text:String){
        guard let capture=lessonVoice else{return}
        if !ear.active {
            lessonVoice=nil
            capture.lesson.voiceNotice(text.isEmpty ? "已停止本次聆听。":text)
        }else if ear.ending {capture.lesson.voiceNotice("正在核对两路识别…")}
        else if text.contains("正在听") {
            capture.lesson.voiceNotice(capture.token==nil ? "说「这次的暗号是森林」或 My code word is river。":"说「猜中了」「猜错了」「再试试」或 Yes / Wrong / Try again。")
        }
    }
    func endTrainingCapture(_ owner:RewardLesson?=nil){
        guard let current=lessonVoice,owner==nil || current.lesson===owner else{return}
        lessonVoice=nil
        if ear.active && !ear.continuous && ear.nonce==current.nonce {ear.stop();indicateMic("练习麦克风已关闭")}
        current.lesson.voiceNotice("已取消本次聆听。")
    }
    @discardableResult func finishTrainingCapture(_ text:String,_ fast:String,_ nativeFinal:Bool)->Bool {
        guard let c=lessonVoice else{return false}
        lessonVoice=nil
        guard !ear.continuous,ear.nonce==c.nonce+1 else{
            c.lesson.voiceNotice("上一次聆听已经结束。");return !ear.continuous
        }
        indicateMic("练习麦克风已关闭")
        c.lesson.receiveLocalVoice(text,fast,nativeFinal:nativeFinal,token:c.token)
        return true
    }
}

extension RewardLesson {
    var listening:Bool {host.lessonVoice?.lesson === self}
    func toggleListener(){
        guard !host.pet.testing,studio?.visible==true else{return}
        if listening {
            if host.ear.active && !host.ear.continuous && host.ear.nonce==host.lessonVoice?.nonce {host.ear.toggle()}
            else{host.endTrainingCapture(self)}
            return
        }
        guard !host.ear.active,host.lessonVoice==nil else{
            voiceNotice("麦克风正在使用中。可直接说评价，或先关闭聊天麦克风。");return
        }
        guard !host.pet.busy,phase == .quiet || feedbackAvailable,!paired || feedbackAvailable else{
            voiceNotice("请先完成这一轮。");return
        }
        host.stopSpeaking();host.choices.cancel();host.mind?.dismissInvitation()
        host.listenGeneration+=1
        host.lessonVoice=LessonVoice(self,nonce:host.ear.nonce+1)
        voiceNotice("正在打开本机麦克风…")
        host.ear.toggle()
        if !host.ear.active && listening {host.endTrainingCapture(self)}
    }
    func receiveLocalVoice(_ text:String,_ fast:String,nativeFinal:Bool,token:UInt64?){
        guard studio?.visible==true || host.pet.testing else{return}
        if let token=token {
            guard feedbackAvailable,observation?.token==token else{
                voiceNotice("评分已过期，不会记到其他动作上。");return
            }
            guard let vote=LessonVoice.rating(text,fast,nativeFinal:nativeFinal) else{
                voiceNotice("没听准。请说「猜中了」「猜错了」「再试试」或点按钮。");return
            }
            _=grade(vote == .good,retry:vote == .retry)
            return
        }
        guard !paired,phase == .quiet,nativeFinal,let word=LessonVoice.word(text),
              LessonVoice.word(fast)==word else{
            voiceNotice("两路没能确认同一个词。请再说一遍或直接输入。");return
        }
        // All new spoken codewords, even a double hit, require visual review.
        // A rising question and a statement can have the same transcription.
        suggestWord(word)
    }
}
