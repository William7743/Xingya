import AppKit

enum RewardIntent:Equatable {
    case open,close,explain,trial(String),good,wrong,retry,invalid
    case pairs,quitPairs,pairTrial(PairWords,Bool),pairExplain,pairInvalid
    var commitsTrial:Bool {
        switch self {
        case .trial,.pairTrial,.good,.wrong,.retry:return true
        default:return false
        }
    }
    var rating:Bool {self == .good || self == .wrong || self == .retry}
    static func parse(_ text:String,rating:Bool)->RewardIntent? {
        // Match only a whole explicit turn. A question or compound sentence
        // containing "yes" must never give credit to the preceding behavior.
        let s=text.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
        let raw=s.trimmingCharacters(in:CharacterSet(charactersIn:"!！。."))
        switch raw {
        case "举一反三","教你举一反三","拼词","拼词训练","打开拼词练习","拼词练习","learn word pairs","open pair practice":return .pairs
        case "关闭拼词练习","结束拼词","结束拼词训练","停止拼词","stop pair practice","close pair practice":return .quitPairs
        case "拼词学得怎么样","拼词学得怎么样？","你怎么学会拼词的","你怎么学会拼词的？","你怎么举一反三的","how is pair practice going","how is pair practice going?","how did you learn word pairs?":return .pairExplain
        default:break
        }
        let prefixes=["拼词测验","拼词考试","拼词训练","拼词练习","拼词","train pair ","train pair:","test pair ","test pair:"]
        if let prefix=prefixes.first(where:{raw.hasPrefix($0)}) {
            let rest=String(raw.dropFirst(prefix.count)).trimmingCharacters(in:CharacterSet(charactersIn:" \t:：，,"))
            guard let words=PairWords.parse(rest),!SpokenCue.veto(rest),
                  [words.first,words.second].allSatisfy({!["停止","取消","关闭","结束","stop","quit","cancel","exit"].contains($0)}) else{return .pairInvalid}
            return .pairTrial(words,prefix.contains("测验") || prefix.contains("考试") || prefix.hasPrefix("test"))
        }
        let reserved=raw.hasPrefix("暗号") || raw.hasPrefix("codeword ") || raw.hasPrefix("codeword:") ||
          raw.hasPrefix("code word ") || raw.hasPrefix("code word:") || raw=="codeword" || raw=="code word"
        if s.utf8.count>160 {return reserved ? .invalid:nil}
        switch raw {
        case "暗号训练","教你认暗号","教你学暗号","跟我学暗号","学暗号","教你暗号","练习暗号","打开暗号训练","learn a codeword","learn codewords","let's practice codewords","open codeword training":return .open
        case "停止暗号训练","结束暗号训练","关闭暗号训练","stop codeword training","close codeword training":return .close
        case "暗号学得怎么样","你怎么学暗号的","你怎么学会暗号的","你怎么记住暗号的","你学会暗号了吗","how did you learn the codewords","how did you learn my codeword","how is codeword training going":return .explain
        default:break
        }
        if ["暗号学得怎么样？","你怎么学暗号的？","你怎么学会暗号的？","你学会暗号了吗？","how did you learn the codewords?","how did you learn my codeword?","how is codeword training going?"].contains(raw){return .explain}
        if reserved {
            let n=raw.hasPrefix("暗号") ? 2:(raw.hasPrefix("code word") ? 9:8)
            let rest=String(raw.dropFirst(n)).trimmingCharacters(in:CharacterSet(charactersIn:" \t:：，,"))
            // This is a cue, never the movement language or a shell command.
            guard let word=RewardWord.parse(rest),!SpokenCue.veto(rest),
                  !["训练","停止","结束","取消","关闭","stop","cancel","quit","exit"].contains(word)
            else{return .invalid}
            return .trial(word)
        }
        guard rating else{return nil}
        switch raw {
        case "对","对的","对了","猜对了","猜中了","正确","是的","yes","right","correct","you got it","that's right":return .good
        case "错","错了","猜错了","不对","没猜中","no","wrong","incorrect","not quite":return .wrong
        case "再试","再试一次","再试试","再猜","猜错了再试一次","不对再试","不对，再试","try again","try once more","no, try again":return .retry
        default:return nil
        }
    }
}

extension Companion {
    @objc func openPairLesson(){
        rewards.close();pet.cortex.panel.hide();goalPanel.hide();pet.fly.monitor.hide()
        pairs.pairView().show()
    }
    @objc func openRewardLesson(){
        pairs.close();pet.cortex.panel.hide();goalPanel.hide();pet.fly.monitor.hide()
        rewards.view().show()
    }
    /// A local teaching turn never adds the cue to the tool prompt, motor
    /// repertoire, or chat storage. Only an anonymised notice is displayed.
    func handleReward(_ text:String,key:DialogueKey,spoken:Bool,fast:String,veto:Bool,nativeFinal:Bool=false)->Bool{
        let pending=pairs.phase == .asking ? pairs:rewards
        let listen=pending.phase == .asking
        if RewardLesson.isQuestion(text) {
            let sessions=[rewards,pairs].filter{$0.active || ($0.observation != nil && Double(now())-($0.observation?.time ?? -100)<65)}
            if let session=sessions.first(where:{$0.active}) ?? sessions.max(by:{($0.observation?.time ?? -100)<($1.observation?.time ?? -100)}) {
                let answer=session.explainChoice(key.english)
                stopSpeaking();write(spoken ? "语音":"你",text);write("星芽",answer)
                if !pet.testing && !pet.busy {say(answer,monitorTurn:spoken)}
                return true
            }
        }
        if spoken && (LessonVoice.longWord(text) != nil || LessonVoice.longWord(fast) != nil) {
            stopSpeaking()
            if rewards.studio?.visible==true && !listen {
                rewards.receiveLocalVoice(text,fast,nativeFinal:nativeFinal,token:nil)
            }else{
                write("星芽",key.english ? "Open codeword practice and use the lesson microphone to review the word.":"先打开「教她认暗号」，点「说暗号」核对听到的词。")
            }
            return true
        }
        let request=RewardIntent.parse(text,rating:listen)
        let fastRequest=spoken && !fast.isEmpty ? RewardIntent.parse(fast,rating:listen):nil
        guard let req=request ?? fastRequest else{return false}
        let en=key.english
        func reply(_ text:String){
            write("星芽",text);status.stringValue="暗号学习 · 本机"
            if !pet.testing && !pet.busy {say(text,monitorTurn:spoken)}
        }
        let disagreement=spoken && !fast.isEmpty && fastRequest != request
        // Streaming text can also be the ordinary dictation fallback. A
        // learning turn needs independent, matching evidence from both models.
        let weakEvidence=req.commitsTrial && (!nativeFinal || fast.isEmpty || fastRequest != request)
        let uncertainShort=req.rating && (["right","对"].contains(key.words) || ["right","对"].contains(DialogueKey(fast).words))
        let ambiguous=spoken && (req == .invalid || req == .pairInvalid || disagreement || weakEvidence || uncertainShort || (veto && !req.rating && req != .close && req != .explain && req != .quitPairs && req != .pairExplain))
        stopSpeaking()
        if ambiguous {
            reply(en ? "I didn't hear that clearly. No feedback recorded.":"我没听清，这次没记反馈。请再说一遍。")
            return true
        }
        if req == .pairInvalid {
            rewards.interrupt();pairs.interrupt()
            reply(en ? "Try two different words, like “Train pair red star”.":"试试两个不同的词，如「拼词 红 星」。要测验就说「拼词测验 蓝 月」。")
            return true
        }
        if req == .invalid {
            rewards.interrupt();pairs.interrupt()
            reply(en ? "Use one invented word, such as “Codeword Aurora”. Never use passwords.":"用虚构的短词，例如「暗号 星河」。请别用真实密码。")
            return true
        }
        if !req.rating {
            choices.cancel();mind?.dismissInvitation()
        }
        let who=spoken ? "语音":"你"
        switch req {
        case .pairs:
            write(who,text);openPairLesson()
            reply(en ? "Choose two words. Let one decide the hand and the other decide the gesture. Tell me only if I got the whole move right.":"给两个词，让一个决定哪只手，另一个决定手势。每次只告诉我整个动作对不对。")
        case .quitPairs:
            write(who,text);pairs.close()
            reply(en ? "I'll stop pair practice.":"拼词练习已结束。")
        case .pairTrial(let terms,let exam):
            if spoken {
                if !pet.testing {openPairLesson()}
                pairs.suggestWord(terms.text)
                reply(en ? "Check the two words in the practice window.":"请在拼词框里核对两个词，再点练习或测验。")
                return true
            }
            write(who,en ? "Word pair · local only":"拼词 · 仅本机")
            if pairs.phase == .learning || pairs.phase == .computing {
                reply(en ? "One moment.":"等我完成这一轮。")
            }else{_=pairs.start(terms.text,chat:true,en:en,spoken:spoken,exam:exam)}
        case .pairExplain:
            write(who,text)
            let n=String(pairs.accepted),t=String(pairs.exams)
            reply(en ? "I've received "+n+" ratings and taken "+t+" tests. I learn which word steers the hand and which word steers the gesture. Tests leave the weights alone.":"拼词已收到 "+n+" 次反馈，考过 "+t+" 次。我在学哪个词控制左右，哪个词决定手势。测验时不会改变连接。")
        case .open:
            write(who,text);openRewardLesson()
            reply(en ? "Pick a secret action from these four. Give me a made-up word and tell me if I get it right.":"从四个动作里选一个，先别告诉我。给我一个虚构词，猜中就说对，猜错就说再试。")
        case .close:
            write(who,text);rewards.close()
            reply(en ? "Practice stopped. The weights stay in memory until reset or quit.":"练习已停。权重只会留到你清空练习或退出应用。")
        case .explain:
            write(who,text)
            let n=String(rewards.accepted)
            reply(en ? "I received "+n+" ratings. A word triggers a pattern of spikes. Your feedback changes the active connections to the action I chose. I can still get it wrong.":"我收到过 "+n+" 次反馈。每个词激起一组神经脉冲，你的反馈会调整通往所选动作的活跃连接。偶尔我还是会猜错。")
        case .trial(let word):
            if spoken {
                if !pet.testing {openRewardLesson()}
                rewards.suggestWord(word)
                reply(en ? "Check the word before starting.":"请先核对暗号，再点试一次。")
                return true
            }
            write(who,en ? "Codeword · local only":"暗号 · 仅本机")
            if rewards.phase == .computing || rewards.phase == .learning {
                reply(en ? "One moment.":"等我完成这一轮。")
            }else{_=rewards.start(word,chat:true,en:en,spoken:spoken)}
        case .good,.wrong,.retry:
            write(who,text)
            if !pending.grade(req == .good,retry:req == .retry,chat:true,en:en,spoken:spoken) {
                reply(en ? "That round has closed. I didn't record feedback.":"上一轮已结束。这次没记反馈。")
            }
        case .invalid,.pairInvalid:break
        }
        return true
    }
}
