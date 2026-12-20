import Foundation
extension Companion {
    // The word 'my' is intentional inside 'play my move'. Strip only an
    // exact library prefix and keep all negative or ambiguous suffixes out.
    private static func blockedName(_ raw:String,_ request:Repertoire.Request?)->Bool{
        if raw.rangeOfCharacter(from:CharacterSet(charactersIn:"?？@“”「」")) != nil {return true}
        switch request {
        case .show(let title),.name(let title):return SpokenCue.veto(title)
        case .list:return false
        case nil:return SpokenCue.veto(raw)
        }
    }
    private static func pinyinName(_ name:String)->String? {
        if !(2...14).contains(name.count) || name.range(of:#"^\p{Han}+$"#,options:.regularExpression)==nil {return nil}
        return name.applyingTransform(.toLatin,reverse:false)?.folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"zh_CN"))
    }
    private static func asrLabel(_ text:String)->String {
        text.cueRegexReplace(of:#"^做一变"#,with:"做一遍",options:.regularExpression)
            .cueRegexReplace(of:#"^把(这个|刚才的)动作即为"#,with:"把$1动作记为",options:.regularExpression)
    }
    func libraryTurn(_ raw:String,fast:String,key:DialogueKey,voice:Bool)->String? {
        if let result=namedSequence(raw,alt:fast,key:key,spoken:voice){return result}
        if !voice {return signalRequest(key) ?? repertoireReply(key)}
        if !SpokenCue.veto(fast),let result=signalRequest(key) {return result}
        guard key.words.count<=75 else{return nil}
        let a=Self.asrLabel(key.words)
        let final=Repertoire.request(DialogueKey(a))
        guard let final else{return nil}
        let quick=Repertoire.request(DialogueKey(Self.asrLabel(DialogueKey(fast).words)))
        let unclear=key.english ? "I heard two possibilities. Please say the move's name again.":"我没听清动作名，请再说一遍。"
        if Self.blockedName(raw,final) || Self.blockedName(fast,quick) {return key.english ? "I won't do that.":"好，这次不执行。"}
        switch final {
        case .name:
            // A clean naming prefix from the fast transcript can resolve an
            // incorrectly transcribed prefix. Never change a well-heard name.
            if key.words != a,case .name=quick {return repertoireReply(key,parsed:quick)}
            if case .show=quick {return unclear}
            return repertoireReply(key,parsed:final)
        case .list:return repertoireReply(key,parsed:final)
        case .show(let name):
            if case .name=quick {return unclear}
            var candidates=[name]
            if case .show(let alternative)=quick {candidates.append(alternative)}
            var found=Set(candidates.compactMap{repertoire.find($0)?.key})
            // Only existing names under an explicit "play" prefix qualify.
            // Two homophones require clarification, including an exact match.
            if !repertoire.items.isEmpty {
                let sounds=Set(candidates.compactMap(Self.pinyinName))
                if !sounds.isEmpty {
                    for item in repertoire.items {
                        if let s=Self.pinyinName(item.name),sounds.contains(s) {found.insert(item.key)}
                    }
                }
            }
            if found.count>1 {return unclear}
            if let match=found.first {return repertoireReply(key,parsed:.show(match))}
            if a.hasPrefix("play my move ") || a.hasPrefix("replay my move ") || a.hasPrefix("回放动作") {return unclear}
            return nil
        }
    }
}
