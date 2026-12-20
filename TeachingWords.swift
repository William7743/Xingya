import Foundation
import NaturalLanguage

/// A short-lived example exists only during a suggestion + confirmation +
/// explicit save exchange. An in-session suggestion can never save itself.
struct PhraseExample {
    let words:String,english:Bool
    let id:PersonalMotionID
    let revision:Int
    let deadline:Double
    var language:NLLanguage {english ? .english:.simplifiedChinese}
    static func binding(_ item:MotionOption,_ side:SemanticMotionSide?)->PersonalMotionID?{
        guard case .semantic(let family)=item.source else{return nil}
        return PersonalMotionID(family,side ?? item.side)
    }
    static func canonical(_ code:String)->MotionOption? {
        for family in SemanticMotionFamily.allCases {
            let sides:[SemanticMotionSide]=family.hasSide ? (family.allowsBoth ? [.left,.right,.both]:[.left,.right]):[.none]
            for s in sides {
                let proposed=MotionOption(SemanticMotionCandidate(family:family,side:s,similarity:1))
                if proposed.program()==code {return proposed}
            }
        }
        return nil
    }
    static func declared(_ raw:String)->(phrase:String,cue:String)? {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        for mark in ["教你说法","教你一句话","teach a phrase","teach this phrase"] where text.lowercased().hasPrefix(mark) {
            let body=text.dropFirst(mark.count).trimmingCharacters(in:.whitespaces.union(CharacterSet(charactersIn:"，,:：")))
            let pair=body.replacingOccurrences(of:"＝",with:"=").components(separatedBy:"=")
            guard pair.count==2,pair[0].count<=68,pair[1].count<=56 else{return ("","")}
            return (pair[0].trimmingCharacters(in:.whitespaces),pair[1].trimmingCharacters(in:.whitespaces))
        }
        return nil
    }
    enum Edit { case save,correction,forget,clear }
    static func edit(_ key:String)->Edit? {
        switch key {
        case "记住这种说法","记住这个说法","记住这句说法","remember this phrase","remember this wording":return .save
        case "更正这种说法","更正这个说法","correct this phrase","correct this wording":return .correction
        case "忘记这种说法","忘记这个说法","forget this phrase","forget this wording":return .forget
        case "忘记全部说法","忘记所有说法","forget all phrases","forget all wordings":return .clear
        default:return nil
        }
    }
    static func prompt(_ en:Bool)->String{
        en ? "Try “Teach a phrase, make a pebble with your left hand = make a fist with your left hand”. Confirm the gesture, then say “remember this phrase”.":"先输入「教你说法，右手收成小石头 = 右手握拳」，确认动作后再说「记住这种说法」。"
    }
    static func message(_ value:PersonalMotionWrite,en:Bool)->String{
        switch value{
        case .saved,.alreadyKnown:return en ? "I learned that wording on this Mac. Start with “Guess a move” to use it.":"我记住了。下次说「猜动作」加上这句，我会先和你确认。"
        case .forgotten:return en ? "I cleared the wording.":"我已清除这部分说法记忆。"
        case .notFound:return en ? "I haven't saved that wording.":"我还没有保存这种说法。"
        case .conflict:return en ? "That wording has a different meaning. Say “correct this phrase” to replace it.":"这句话以前指另一个动作。要改成刚刚示范的动作，请说「更正这种说法」。"
        case .full:return en ? "The 64 phrase slots are full.":"已经记了 64 种说法。请先忘记一部分。"
        case .refused:return en ? "I can only learn a short, unambiguous single gesture here.":"我只能在这里学习简短、方向明确的单个动作。"
        case .storageFailure:return en ? "I couldn't update the local wording record.":"这次没能更新本机的说法记录。"
        }
    }
}
