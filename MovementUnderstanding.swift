import Cocoa

extension Companion {
    @objc func motionHintsHelp(){
        show()
        choices.preheat(english:lastLocaleEnglish)
        write("星芽",lastLocaleEnglish
            ? "Start with “Guess a move”, for example “Guess a move, rock your right hand in a little hello”. I'll ask before I move. You can also type ! to ask the motion planner for a new combination."
            : "试试「猜动作，左边胳膊往屋顶方向伸过去」。我会在本机联想，等你确认后再做。复杂组合也可以在文字前加 ! 交给动作模型编排。")
    }
    func considerMotion(_ text:String,key:DialogueKey,voice spoken:Bool,fast:String,veto:Bool)->Bool {
        let en=key.english
        if let pair=PhraseExample.declared(text){
            mind?.dismissInvitation();stopSpeaking();userIntent?(text);write(spoken ? "语音":"你",text)
            let answer:String
            if spoken {
                choices.cancel()
                answer=en ? "Please type a wording lesson so I can check both parts.":"请用文字输入这条例句，我需要核对前后两部分。"
            }else{answer=choices.declared(pair,english:en,revision:revision)}
            write("星芽",answer);status.stringValue=choices.waiting ? "本机教学 · 等你确认":"本机说法教学"
            say(answer,monitorTurn:spoken);return true
        }
        if let edit=PhraseExample.edit(key.words){
            mind?.dismissInvitation();stopSpeaking();userIntent?(text);write(spoken ? "语音":"你",text)
            if spoken && (veto || fast.isEmpty || PhraseExample.edit(DialogueKey(fast).words) != edit){
                write("星芽",en ? "Please type that instruction to confirm it.":"我没听清，请用文字确认。");return true
            }
            choices.cancel()
            if edit != .clear && (choices.teaching?.revision != revision || (choices.teaching?.deadline ?? 0)<ProcessInfo.processInfo.systemUptime) {
                write("星芽",PhraseExample.prompt(en));return true
            }
            let rev=revision
            status.stringValue="正在更新本机说法记忆…"
            choices.edit(edit,consent:key.words,revision:rev){ [weak self] result in
                guard let self,self.revision==rev,!self.pet.busy else{return}
                let line=PhraseExample.message(result,en:en)
                self.write("星芽",line);self.status.stringValue="本机说法记忆"
                if self.chat.isVisible && !self.talkingNow {self.say(line,monitorTurn:spoken)}
            }
            return true
        }
        if let phrase=MotionChoices.query(text) {
            guard !pet.busy else{return false}
            let en=key.english
            mind?.dismissInvitation()
            stopSpeaking();userIntent?(text);write(spoken ? "语音":"你",text)
            if spoken && veto {
                choices.cancel()
                write("星芽",en ? "I didn't catch that clearly.":"这句我没听清。")
                return true
            }
            let start=revision
            pet.bounce();status.stringValue="本机联想中…"
            choices.suggest(phrase,english:en,revision:start){ [weak self] line in
                guard let self else{return}
                if self.revision != start || self.pet.busy {self.choices.cancel();return}
                self.write("星芽",line);self.status.stringValue=self.choices.waiting ? "本机联想 · 等你确认":"本机联想"
                self.say(line,monitorTurn:spoken)
            }
            return true
        }
        if !choices.active,MotionChoices.decision(key.words)==nil,
           let remembered=choices.familiar(text,english:en) {
            mind?.dismissInvitation();stopSpeaking();userIntent?(text)
            write(spoken ? "语音":"你",text)
            let line:String
            if spoken && (veto || (!fast.isEmpty && choices.familiar(fast,english:en) != remembered)) {
                choices.cancel()
                line=en ? "I didn't hear that wording clearly. Could you repeat it?":"刚才那句没有听准，请把动作再说一遍。"
            }else{
                line=choices.recall(remembered,raw:text,english:en,revision:revision) ?? PhraseExample.prompt(en)
            }
            write("星芽",line);status.stringValue=choices.waiting ? "本机说法 · 等你确认":"本机说法"
            say(line,monitorTurn:spoken);return true
        }
        guard choices.active else{return false}
        let question=text.contains("?") || text.contains("？") || text.contains("“") || text.contains("「")
        guard let reply=choices.answer(key.words,alternative:spoken ? DialogueKey(fast).words:"",veto:veto || question,revision:revision) else{return false}
        stopSpeaking();userIntent?(text);write(spoken ? "语音":"你",text)
        switch reply{
        case .ask(let line),.dismiss(let line):
            write("星芽",line);status.stringValue=choices.waiting ? "本机联想 · 等你确认":"本机联想 · 已取消"
            say(line,monitorTurn:spoken)
        case .perform(let program,let title):
            if performLocal(program,words:title) {
                write("动作",title)
                status.stringValue=choices.teaching != nil ? (en ? "Say “remember this phrase” to keep it":"已确认 · 可接着说「记住这种说法」"):"本机联想 · 已确认"
            }else{status.stringValue="暂时不能做这个动作"}
        }
        return true
    }
}
