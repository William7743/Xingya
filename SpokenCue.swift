import Foundation

/// Voice-only adapter. Typed messages and raw @motion programs never enter here.
/// A provisional result is valid only while the recognizer's hypothesis is unchanged.
struct SpokenCue {
    let cue: Cue
    let text: String
    let delay: Double

    // Whole utterances only; don't fuzzy-rewrite arbitrary dictation, names or files.
    private static let repairs = [
        "点脚":"踮脚", "点起脚尖":"踮起脚尖",
        "扎左眼":"眨左眼", "扎右眼":"眨右眼",
        "双手比业":"双手比耶", "会手":"挥手",
        "stand on tipto":"stand on tiptoe"
    ]
    private static let endings = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"。.!！"))
    private static func normalize(_ s:String) -> String {
        s.trimmingCharacters(in:endings)
            .cueRegexReplace(of:#"(?<=\p{Han})\s+(?=\p{Han})"#,with:"",options:.regularExpression)
            .cueRegexReplace(of:#"\s+"#,with:" ",options:.regularExpression)
    }
    static func veto(_ text:String) -> Bool {
        if text.isEmpty {return false}
        if text.cueRegexRange(of:#"^(?:星芽\s*|请(?:你)?\s*)?别动$"#,options:.regularExpression) != nil {return false}
        if Cue.rejectsWingConversation(text) || Cue.rejectsBladeConversation(text) || Cue.rejectsGoalConversation(text) || Cue.rejectsReclineConversation(text) {return true}
        if text.hasSuffix("的动作") && !text.contains("做") {return true}
        let blocked = #"[?？@“”「」]|不|没|无须|无需|勿|禁止|莫|取消|(?<!分)别|不能|停止.*(?:挥|转|走|眨|握|举|跳)|怎么|为什么|能否|是不是|吗$|是什么意思|例子|翻译|刚才|(?:^|\s)(?:i|my|we|he|she|they|his|her|their)\b|\b(?:no|not|never|nope|nothing|don['’ ]?t|dont|cannot|can['’]?t|won['’]?t|wouldn['’]?t|shouldn['’]?t|without|cancel|avoid|instead|how|why|what|translate|explain|example|ignore)\b|\bstop\s+(?!moving$)"#
        return text.lowercased().cueRegexRange(of:blocked,options:.regularExpression) != nil
    }

    private static func wait(_ text:String, cue:Cue, corrected:Bool) -> Double? {
        if cue.stop {return 0}
        let s=text.lowercased()
        func has(_ pattern:String)->Bool {s.cueRegexRange(of:pattern,options:.regularExpression) != nil}
        // "Make a fist [with your right hand]" and "向左走[两步]" must not
        // commit the default arm or distance before the qualifier arrives.
        if has(#"(?:[左右]|[一二三四五六七八两1-8]|然后|再|接着|同时|并且|[，,]|\b(?:with|to|your|the|and|then|one|two|three|four|five|six|seven|eight|both))$"#) {
            if !has(#"(?:看[左右]|\b(?:look|turn) (?:to (?:the )?)?(?:left|right))$"#) {return nil}
        }
        if has(#"^(?:挥|跳|转|蹲|眨|笑|扇|振|展|收|flap|fold|spread|wave|wink|raise|lift|walk|move|look|turn)$"#) {return nil}
        let keys=Set(cue.score?.tracks.map{$0.key} ?? [])
        if keys.contains("slash") && !has(#"[一二两三四五六七八1-8](?:次|下)|\b(?:once|twice|times?)\b"#) {return 0.26}
        if cue.score?.tracks.contains(where:{$0.key=="drawblade" && $0.a>0})==true {return 0.26}
        let includesWings = !keys.isDisjoint(with:Score.wingPoses) || !keys.isDisjoint(with:Score.wingFlaps)
        if !keys.isDisjoint(with:Score.wingFlaps),
           !has(#"[一二两三四五六七八1-8](?:次|下)|\b(?:once|twice|times?)\b"#) {
            // A final count may follow "flap your wings"; briefly wait for it.
            return 0.26
        }
        if cue.score?.tracks.contains(where:{$0.key=="walk"}) == true {
            if !has(#"(?:[左右]|\b(?:left|right)\b)"#) {return nil}
            if !has(#"(?:[一二三四五六七八两1-8]步|\bsteps?\b)"#) {return 0.38}
        }
        if has(#"\b(?:make|clench|show|give|wink|wave)\b"#) && !has(#"\b(?:left|right|both)\b"#) {return includesWings ? 0.26:nil}
        if has(#"\b(?:wink|blink)\b"#) && !has(#"\beyes?\b"#) {return includesWings ? 0.26:nil}
        if has(#"\b(?:hand|fist|arm|leg|eye|wrist|shoulder)\b"#) && !has(#"\b(?:left|right|both)\b"#) {return 0.26}
        return corrected ? 0.16:0.065
    }

    // Only in the spoken path, only for a whole imperative and after both
    // decoders have passed the veto. Never replace a noun inside dictation.
    static func jointRepair(_ primary:String,_ secondary:String)->String? {
        let a=primary.lowercased(),b=secondary.lowercased()
        guard !a.isEmpty,!b.isEmpty,!veto(a),!veto(b) else{return nil}
        if let walk=SpokenGrammar.pairedWalkCountRepair(a,b) {return walk}
        let sword=#"^(?:拔|白|八|巴)(?:剑|箭|建|见)(?:挥|辉|灰)(?:砍|看|坎)$"#
        if a.cueRegexRange(of:sword,options:.regularExpression) != nil &&
           b.cueRegexRange(of:sword,options:.regularExpression) != nil &&
           (a.contains("剑") || b.contains("剑")) {return "拔剑挥砍"}
        if ["躺下","烫下"].contains(a) && ["躺下","烫下"].contains(b) {return "躺下"}
        if ["星芽停止","星崖停止","心涯停止","星雅停止"].contains(a) &&
           ["星芽停止","星崖停止","心涯停止","星雅停止"].contains(b) {return "停止"}
        if a=="le down" && b=="lie down" {return b}
        for hand in ["左","右"] {
            if a==hand+"手摸个头" && b==hand+"手摸额头" {return b}
        }
        for hand in ["left","right"] {
            let target="touch your forehead with your "+hand+" hand"
            if b==target && (a==target.replacingOccurrences(of:"forehead",with:"forhead") ||
                a==target.replacingOccurrences(of:"forehead",with:"forhed")) {return b}
        }
        return nil
    }

    init?(_ full:String,_ fast:String = "",partial:Bool=false) {
        guard full.count<=110,fast.count<=110 else{return nil}
        let primary=Self.normalize(full),other=Self.normalize(fast)
        guard !SpokenGrammar.blocksConversation(primary),!SpokenGrammar.blocksConversation(other),
              !SpokenGrammar.explicitConflict(primary,other) else{return nil}
        if Self.veto(primary) || Self.veto(other) {
            guard !partial,SpokenGrammar.pairedMovementStop(primary,other),let action=Cue("停止") else{return nil}
            cue=action;text="停止";delay=0;return
        }
        if !partial,let repaired=Self.jointRepair(primary,other),let action=Cue(repaired) {
            cue=action;text=repaired;delay=0;return
        }
        let literal=Cue(primary)
        // A second decoder may complete an unclear imperative, but a valid
        // noun or unrelated sentence must not become a command via fallback.
        let expected=Self.repairs[primary.lowercased()]
        let alternate=primary.lowercased()
            .cueRegexReplace(of:#"^[点查]([左右]眼)$"#,with:"眨$1",options:.regularExpression)
            .cueRegexReplace(of:#"^jumpe? twce$"#,with:"jump twice",options:.regularExpression)
            .cueRegexReplace(of:#"^waive ((?:your )?(?:left |right )?hand)$"#,with:"wave $1",options:.regularExpression)
        // Do not let a conflicting fast guess reverse the requested side.
        let secondaryAllowed=primary.isEmpty || (expected ?? alternate)==other.lowercased()
        let secondary: Cue? = literal==nil && secondaryAllowed && !other.isEmpty ? Cue(other):nil
        let repaired=expected ?? (primary.isEmpty ? Self.repairs[other.lowercased()]:nil)
        let selected:(Cue,String,Bool)
        if let command=literal {selected=(command,primary,false)}
        else if let command=secondary {selected=(command,other,false)}
        else if let word=repaired,let command=Cue(word) {selected=(command,word,true)}
        else if !partial,let word=SpokenGrammar.pairedCandidate(primary,other),let command=Cue(word) {
            selected=(command,word,true)
        }else {return nil}
        let (cmd,word,corrected)=selected
        if partial {
            guard let duration=Self.wait(word,cue:cmd,corrected:corrected) else{return nil}
            delay=duration
        }else{delay=0}
        cue=cmd;text=word
    }
}
