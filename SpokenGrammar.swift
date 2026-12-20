import Foundation

/// A narrow spoken-only normalization. It never constructs motion tracks;
/// the same existing Cue must recognize and agree on both complete inputs.
enum SpokenGrammar {
    private static let trimEnd = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"。.!！"))
    private static let zhLeading = #"^(?:(?:星芽|请你?|麻烦你?|帮我|给我|现在|先)[，,、\s]*){1,4}"#
    private static let enLeading = #"^(?:(?:(?:hey[ ,]+)?xingya|please|kindly|now|first)(?:[ ,]+|，+)){1,4}"#
    private static let ambiguity = #"请问|我想问|能不能|可不可以|是不是|是否|为什么|怎么|如何|什么含义|什么意思|的意思|的口令|词义|(?:说一句|念一遍|复述|引用|示例|比如|例如|他说|她说|他们说|有人说|你说|我说|如果|假设|假如|讲解|解释|翻译)|[?？“”‘’「」『』"]|(?:吗|呢|么)[。.!！\s]*$|\b(?:say|recite|quote|read aloud|repeat after me|spell|meaning|means|example|phrase|sentence|instruction|command)\b"#
    private static let modalQuestion = #"^(?:(?:(?:hey[ ,]+)?xingya|please|kindly)[ ,]+)*(?:can|could|would|will|do|does|did|is|are|was|were|should|may|what|why|how|when|where|whether)\b"#
    private static let zhTarget = #"(?:(?:你自己的?|你的|自己的?)?(?:头顶|头部|额头|前额|下巴|鼻尖|鼻子|胸口|胸部|腹部|肚子|左肩(?:膀)?|右肩(?:膀)?|左(?:手肘|肘部|肘)|右(?:手肘|肘部|肘)|左手|右手|左髋|右髋|左胯|右胯))"#
    private static let zhTouch = #"(?:(?:摸|碰|触碰|接触|触摸))"#
    private static let contactSubject = #"(?:用)?[左右](?:只)?手"#
    private static let enTouch = #"(?:touch|tap|pat)"#
    private static let enHand = #"(?:(?:your|the)\s+)?(?:left|right)\s+hand"#
    // The observed spoken correction "right hand, no, your left hand"
    // was transcribed by both decoders as "right hand KNOW your left hand".
    // Constrain this to opposite explicit hands so the ordinary verb "know"
    // remains available in unrestricted conversation.
    private static let sideRevision = #"\b(?:right\s+hand\s*[,;]?\s*(?:no|know)\s*[,;]?\s*(?:(?:use|with)\s+)?(?:(?:your|the)\s+)?left\s+hand|left\s+hand\s*[,;]?\s*(?:no|know)\s*[,;]?\s*(?:(?:use|with)\s+)?(?:(?:your|the)\s+)?right\s+hand)\b"#

    static func correctsHand(_ text:String)->Bool{
        if text.count>120 {return false}
        let s=text.lowercased()
        let zh=#"(?:右手.{0,9}(?:不对|不[，, ]*用|改用|不[，, ]*是|换成|不[，, ]*)[，, ]*左手|左手.{0,9}(?:不对|不[，, ]*用|改用|不[，, ]*是|换成|不[，, ]*)[，, ]*右手)"#
        return s.cueRegexRange(of:sideRevision,options:.regularExpression) != nil || s.cueRegexRange(of:zh,options:.regularExpression) != nil
    }

    static func blocksConversation(_ text:String)->Bool {
        guard !text.isEmpty else{return false}
        let s=text.lowercased()
        return s.cueRegexRange(of:ambiguity,options:.regularExpression) != nil ||
               s.cueRegexRange(of:modalQuestion,options:.regularExpression) != nil ||
               s.cueRegexRange(of:sideRevision,options:.regularExpression) != nil
    }

    /// Preserve ordering as well as side identity when two explicit hand/target
    /// references disagree, except when the unchanged parsers already agree.
    private static func sides(_ text:String)->[String] {
        let re=try! NSRegularExpression(pattern:#"左|右|\bleft\b|\bright\b(?!\s+now\b)"#,options:.caseInsensitive)
        return re.matches(in:text,range:NSRange(text.startIndex...,in:text)).compactMap {
            guard let r=Range($0.range,in:text) else{return nil}
            return ["左","left"].contains(String(text[r]).lowercased()) ? "l":"r"
        }
    }

    // An observed disagreement over repetitions is not a license to pick a
    // decoder. Report the ambiguity before sending a high-level motion plan.
    private static let quantity=try! NSRegularExpression(pattern:#"[一二两三四五六七八1-8](?=\s*(?:次|下|遍|步|圈))|\b(?:once|twice|(?:one|two|three|four|five|six|seven|eight|[1-8])(?=\s+(?:times?|steps?)))\b"#)
    private static func counts(_ text:String)->[Int]{
        let s=text.lowercased()
        let groups=[["一","once","one"],["二","两","twice","two"],["三","three"],["四","four"],["五","five"],["六","six"],["七","seven"],["八","eight"]]
        return quantity.matches(in:s,range:NSRange(s.startIndex...,in:s)).compactMap { match in
            guard let range=Range(match.range,in:s) else{return nil}
            let name=String(s[range])
            if let n=Int(name){return n}
            return groups.firstIndex(where:{$0.contains(name)}).map{$0+1}
        }
    }
    static func inconsistentCounts(_ a:String,_ b:String)->Bool{
        guard !a.isEmpty,!b.isEmpty,a.count<=110,b.count<=110 else{return false}
        if pairedWalkCountRepair(a,b) != nil {return false}
        let first=counts(a),second=counts(b)
        guard first != second,first.contains(where:{$0>1}) || second.contains(where:{$0>1}) else{return false}
        return Cue(core(a)) != nil || Cue(core(b)) != nil
    }
    // One exact observed homophone, with independently confirmed side and
    // count. A different direction, quantity or longer clause is not repaired.
    static func pairedWalkCountRepair(_ a:String,_ b:String)->String? {
        let first=a.trimmingCharacters(in:trimEnd),second=b.trimmingCharacters(in:trimEnd)
        for side in ["左","右"] {
            let heard="向"+side+"走让步",canonical="向"+side+"走两步"
            if (first==heard && second==canonical) || (second==heard && first==canonical) {return canonical}
        }
        return nil
    }
    static func explicitConflict(_ a:String,_ b:String)->Bool {
        if inconsistentCounts(a,b){return true}
        let left=sides(a),right=sides(b)
        // A supplied second hypothesis that lost the side is also ambiguous.
        // With no second hypothesis, retain the existing explicit single-
        // hypothesis path; new normalization still requires both inputs.
        if !a.isEmpty,!b.isEmpty,left.isEmpty != right.isEmpty {
            let explicit=left.isEmpty ? b:a
            return Cue(explicit) != nil || Cue(core(explicit)) != nil
        }
        guard !left.isEmpty,!right.isEmpty,left != right else{return false}
        if let first=Cue(a),let second=Cue(b),first.code==second.code{return false}
        // Some equivalent commands put the object before the hand. Only allow
        // the reordered wording if the normalized literal parsers agree.
        if let first=Cue(core(a)),let second=Cue(core(b)),first.code==second.code{return false}
        return true
    }

    private static func core(_ text:String)->String {
        var s=text.trimmingCharacters(in:trimEnd).lowercased()
        let hasHan=s.cueRegexRange(of:#"\p{Han}"#,options:.regularExpression) != nil
        if hasHan {
            s=s.cueRegexReplace(of:zhLeading,with:"",options:.regularExpression)
            s=s.cueRegexReplace(of:#"[吧呀啦啊]$"#,with:"",options:.regularExpression)
            // The optional degree phrase is grammatically inside the touch
            // predicate. Only relocate it for a complete supported body goal.
            s=s.cueRegexReplace(of:"^("+contactSubject+zhTouch+")(?:一下|一下儿|一下子)("+zhTarget+")$",with:"$1$2",options:.regularExpression)
            s=s.cueRegexReplace(of:"^("+zhTouch+")(?:一下|一下儿|一下子)("+zhTarget+"用[左右](?:只)?手)$",with:"$1$2",options:.regularExpression)
            // A comma immediately after an explicit hand is a local syntactic
            // break, unlike an arbitrary mid-command pause or second clause.
            s=s.cueRegexReplace(of:"^("+contactSubject+")[，,]("+zhTouch+zhTarget+")$",with:"$1$2",options:.regularExpression)
        } else {
            s=s.cueRegexReplace(of:enLeading,with:"",options:.regularExpression)
            s=s.cueRegexReplace(of:#"(?:,\s*|\s+)please$"#,with:"",options:.regularExpression)
            s=s.cueRegexReplace(of:"^((?:with|using)\\s+"+enHand+"),\\s*("+enTouch+"\\s+.+)$",with:"$1 $2",options:.regularExpression)
            s=s.cueRegexReplace(of:"^("+enTouch+"\\s+.+),\\s*((?:with|using)\\s+"+enHand+")$",with:"$1 $2",options:.regularExpression)
        }
        return s.trimmingCharacters(in:.whitespacesAndNewlines)
    }

    /// Do not expand ambiguous pauses into stop-motion requests. The exact
    /// legacy bare commands stay unchanged. Explicit movement-stop wording is
    /// permitted when both complete hypotheses actually contain it.
    private static let ambiguousPause:Set<String>=["暂停","停","停一下","pause","hold","wait"]
    private static let movementStop:Set<String>=["stop moving","停止动作","停下动作","别动","hold still"]
    static func pairedMovementStop(_ a:String,_ b:String)->Bool {
        guard !a.isEmpty,!b.isEmpty,!blocksConversation(a),!blocksConversation(b) else{return false}
        return movementStop.contains(core(a)) && movementStop.contains(core(b))
    }

    private static func clearImperative(_ text:String)->Bool {
        let zh = #"^(?:(?:用|把|拿|向|朝|往|轻轻|慢慢)?(?:[左右]|两|双|两只)?(?:手|臂|眼|腿|脚|肩|翅膀)|拔剑|收剑|挥砍|躺下|平躺|仰卧|起来|起身|站起来|停下|停止|别动|摆|转|扭|晃|弯|屈|踢|蹲|跳|走|挥|甩|摇|眨|闭|张|耸|点|展|扇|收|拔|握|伸|抬|举|摸|碰|触|鞠躬|向|朝|往|慢慢|轻轻)"#
        let en = #"^(?:draw|slash|sheathe|lie|stand|get|stop|hold|touch|tap|pat|use|with|using|raise|lift|wave|move|turn|look|clench|open|close|spread|fold|flap|blink|wink|squat|crouch|jump|bow|lean|tilt|point|reach|bring|put|place|press|shake)\b"#
        return text.cueRegexRange(of:zh,options:.regularExpression) != nil ||
               text.cueRegexRange(of:en,options:.regularExpression) != nil
    }

    /// For a novel normalization, both independent transcriptions must have
    /// a complete imperative of the same meaning. No phonetic wake-name guess
    /// and no inventing an arm side from an unqualified hypothesis.
    static func pairedCandidate(_ primary:String,_ secondary:String)->String? {
        guard !primary.isEmpty,!secondary.isEmpty,
              !blocksConversation(primary),!blocksConversation(secondary),
              !SpokenCue.veto(primary),!SpokenCue.veto(secondary) else{return nil}
        let a=core(primary),b=core(secondary)
        guard !a.isEmpty,!b.isEmpty,a != primary || b != secondary,
              !ambiguousPause.contains(a),!ambiguousPause.contains(b),
              clearImperative(a),clearImperative(b),
              !SpokenCue.veto(a),!SpokenCue.veto(b) else{return nil}
        let sa=sides(a),sb=sides(b)
        guard sa.isEmpty==sb.isEmpty,!explicitConflict(a,b) else{return nil}
        if let first=Cue(a),let second=Cue(b),first.code==second.code{return a}
        if let repaired=SpokenCue.jointRepair(a,b),Cue(repaired) != nil{return repaired}
        return nil
    }
}
