import Foundation

/// Audio cannot reliably preserve punctuation. Never infer an intent to move
/// from bare directions or from repaired text. A draft is local text
/// that can only enter the bounded grammar again through a manual send.
enum ReachSpeech {
    enum Review {case regular, draft(String), blocked}

    private static func explicit(_ source:String)->Bool {
        let text=source.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return text.hasPrefix("请") || text.hasPrefix("please ") ||
            text.hasPrefix("星芽请") || text.hasPrefix("xingya please ")
    }
    // This is only for the editable field. No substitutions for directions,
    // negation, lengths, hand, or the order of the steps. Only a matching
    // plan from both transcripts may be offered for manual review.
    private static func spacing(_ raw:String)->String {
        let s=raw.lowercased()
        guard ["airpath","spacemove","lefthand","righthand","left-hand","right-hand",
               "airpas","airrppath","spaace move"," than ","an ark","an arck"].contains(where:s.contains)
        else{return raw}
        var x=s
        for (word,replacement) in [("airpath","air path"),("spacemove","space move"),
                       ("lefthand","left hand"),("righthand","right hand"),
                       ("left-hand","left hand"),("right-hand","right hand"),
                       ("airpas","air path"),("airrppath","air path"),("spaace move","space move"),
                       ("than","then"),("an ark","an arc"),("an arck","an arc")] {
            x=x.replacingOccurrences(of:"\\b"+word+"\\b",with:replacement,options:.regularExpression)
        }
        return x
    }
    private static func soundsSpatial(_ s:String)->Bool{
        let text=s.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
        return ["airpath ","airpas ","airpass ","airrppath ","spacemove ","spaace move "].contains(where:text.hasPrefix)
    }
    static func review(_ text:String,_ fast:String,_ original:ArmRequest?,_ second:ArmRequest?,
                       nativeFinal:Bool,veto:Bool,direct:Bool=false)->Review{
        guard text.utf8.count<=560,fast.utf8.count<=560 else{return .regular}
        let fallback:Review=original==nil && second==nil && (soundsSpatial(text) || soundsSpatial(fast)) ? .blocked:.regular
        guard nativeFinal,!veto else{return fallback}
        if case .route(let plan)?=original,original?.agrees(with:second)==true {
            guard !text.contains("?"),!fast.contains("?"),!text.contains("？"),!fast.contains("？") else{return .blocked}
            let announced=plan.points.count>=3 && SpatialIntent.claims(text) && SpatialIntent.claims(fast)
            if direct && (announced || (explicit(text) && explicit(fast))) {return .regular}
            return .draft(text)
        }
        let a=spacing(text),b=spacing(fast)
        guard a != text || b != fast else{return fallback}
        let candidate=ArmRequest.recognize(a)
        guard case .route?=candidate,candidate?.agrees(with:ArmRequest.recognize(b))==true else{return fallback}
        return .draft(a)
    }
}
