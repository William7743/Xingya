import AppKit

enum RuleRequest:Equatable {
    case open,stop,read,why,score,again,retry,camera(Bool),cue(RuleSign),grade(Bool?)
    static func parse(_ text:String,active:Bool)->Self? {
        let clean=text.precomposedStringWithCompatibilityMapping.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty,clean.utf8.count<160,!clean.contains(where:{$0.isNewline || "@!|;<>".contains($0)}) else{return nil}
        let key=clean.filter{$0.isLetter || $0.isNumber}
        if active {
            switch key {
            case "你猜的规则是什么","你猜到了吗","现在是什么规则","你猜我用的什么规则","你觉得现在是什么规则",
                 "whatstherule","whatruledoyouthinkimusing","whatsyourguess","whatruleamifollowing":return .read
            case "这次为什么这么出","你为什么这么选","为什么出这个","为什么这么出","你怎么判断的","解释这道题",
                 "whythatsign","whydidyoupickthat","whydidyoushowthat","whydidyouchoosethat":return .why
            case "默契挑战比分","你答对了几次","比分","比分多少","whatsthescore","score":return .score
            default:break
            }
        }
        guard !clean.contains("?") else{return nil}
        switch key {
        case "默契挑战","开始默契挑战","来玩默契挑战","和我玩默契挑战","猜我的规则","玩换规则","打开默契挑战",
             "playtherulegame","starttherulegame","letsplaytherulegame","guessmyrule":return .open
        case "结束默契挑战","关闭默契挑战","停止默契挑战","退出默契挑战","stoptherulegame","endtherulegame":return .stop
        default:break
        }
        guard active else{return nil}
        switch key {
        case "拳头","我出拳头","握拳","我握拳","我出石头","fist","myfist","ishowafist":return .cue(.fist)
        case "手掌","张掌","我出手掌","我出掌","我张开手掌","palm","openpalm","ishowmypalm":return .cue(.palm)
        case "食指","我出食指","我伸出食指","point","indexfinger","ipoint":return .cue(.point)
        case "我出耶","我出剪刀手","比耶","我比耶","peace","peacesign","imakeapeacesign":return .cue(.peace)
        case "对","对了","答对了","你答对了","猜对了","correct","thatsright","thatscorrect":return .grade(true)
        case "不对","错了","答错了","你答错了","猜错了","wrong","incorrect","thatswrong":return .grade(false)
        case "跳过","跳过这题","skip","skipthisone":return .grade(nil)
        case "重新开始默契挑战","清空默契挑战","restarttherulegame":return .again
        case "切到手动出题","手动出题","usebuttons","usemanualinput":return .camera(false)
        case "镜头出题","用镜头出题","用手势出题","usegestures","usehandgestures":return .camera(true)
        case "再试一次","重试","retry","tryagain":return .retry
        default:return nil
        }
    }
    static func decoded(_ raw:String,active:Bool,paired:String)->Self? {
        if let q=parse(raw,active:active){return q}
        guard let key=SpeechAgreement.key(raw) else{return nil}
        // Full game name only. Keep the verb intact and never strip negations.
        if key.hasSuffix("末期挑战") || key.hasSuffix("默期挑战"){
            switch key.dropLast(4) {
            case "开始","来玩","打开","和我玩":return .open
            case "退出","停止","结束","关闭":return .stop
            default:return nil
            }
        }
        if key=="来晚莫七挑战",parse(paired,active:active) == .open || paired=="来玩默期挑战" {return .open}
        guard active else{return nil}
        let other=parse(paired,active:true)
        switch key {
        case "我出前头":return other == .cue(.fist) ? other:nil
        case "握出手掌":return other == .cue(.palm) ? other:nil
        case "我伸出十指":return other == .cue(.point) ? other:nil
        case "卧出实志","我出实质":
            let alt=SpeechAgreement.key(paired)
            return other == .cue(.point) || (key=="卧出实志" && alt=="我出实质") ||
                (key=="我出实质" && alt=="卧出实志") ? .cue(.point):nil
        case "pecesign","piecesign","imakeapiecsign","imakeapiecesign":return other == .cue(.peace) ? other:nil
        case "thatscorrec":return other == .grade(true) ? other:nil
        case "答错嘞":return .grade(false)
        case "你为什么这么炫":return .why
        default:return nil
        }
    }
    var checksVoice:Bool{
        switch self {case .stop,.read,.why,.score:return false;default:return true}
    }
}
extension Companion {
    @objc func startRuleGame(){
        let line=ruleCoach.open(false)
        if !ruleCoach.active {
            if !pet.testing && !chat.isVisible {show()}
            status.stringValue=line
        }
    }
    @objc func endRuleGame(){ruleCoach.finish()}
    @discardableResult func considerRules(_ raw:String,spoken:Bool,fast:String,final:Bool)->Bool {
        let key=DialogueKey(raw)
        let active=ruleCoach.active
        let direct=RuleRequest.parse(raw,active:active)
        guard let r=direct ?? (spoken && final ? RuleRequest.decoded(raw,active:active,paired:fast):nil) else{return false}
        let en=key.english
        let answer:String
        if spoken && (r.checksVoice || direct==nil) && (!final || RuleRequest.decoded(fast,active:active,paired:raw) != r) {
            answer=en ? "I couldn't verify that. You can use the buttons." : "没有听清，先保留这道题。你可以点按钮。"
        }else{answer=ruleCoach.reply(r,en)}
        lastLocaleEnglish=en
        write(spoken ? "语音":"你",raw);write("星芽",answer)
        if !pet.busy {
            stopSpeaking()
            status.stringValue=ruleCoach.active ? "默契挑战 · 本机":"默契挑战已结束"
            if !pet.testing {say(answer,monitorTurn:spoken)}
        }
        return true
    }
}
