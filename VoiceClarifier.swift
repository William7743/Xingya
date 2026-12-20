import Foundation

/// Confirmation text only. There is deliberately no Score or execution API.
struct VoiceClarification: Codable {
    let candidates:[String]
    let needsSide:Bool
    let question:String
}

final class VoiceClarifier {
    private enum Side:Equatable {case unspecified,left,right,both,conflicting}
    private struct Motion {
        let id:String
        let zh:String
        let en:String
        let zhAliases:[String]
        let enAliases:[String]
        let sided:Bool
        let bothZH:String?
        let bothEN:String?
        let counted:Bool
    }
    private struct Form {
        let chars:[Character]
        let sounds:[Character]
    }
    private struct Input {
        let form:Form
        let side:Side
        let count:Int?
        let marker:Bool
        let wakeMarker:Bool
        let chinese:Bool
    }
    private struct SearchEntry {
        let motion:Motion
        let zh:[Form]
        let en:[Form]
    }
    private struct Rank {
        let entry:SearchEntry
        let score:Double
    }

    private let bank:[SearchEntry]
    private static let trim = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
    private static let chinesePrefix = #"^(?:(?:请你?|麻烦你?|帮我|给我|现在|先|星芽)[，,、\s]*){1,5}"#
    private static let englishPrefix = #"^(?:(?:please|kindly|now|first)(?:[ ,]+|，+)){1,4}"#
    private static let external = #"文件|文件夹|目录|程序|代码|软件|浏览器|网页|系统|终端|命令行|键盘|鼠标|安装|启动|下载|删除|搜索|查询|复制|粘贴|发送|邮件|视频|照片|文档|麦克风|音量|音乐|朗读|记为|命名|动作名|回放动作|保存动作|\b(?:file|folder|directory|app|application|software|browser|website|system|terminal|keyboard|mouse|install|download|delete|search|copy|paste|send|email|video|photo|document|microphone|volume|music|reading|filename|repertoire|name this move|play my move|replay my move)\b"#
    private static let multiple = #"然后|接着|随后|之后|同时|并且|再(?:做|来|挥|摸|躺|抬|转)|\b(?:and then|then|afterward|afterwards|after that|while|but|instead|again)\b"#

    init(){
        let motions=Self.motions()
        bank=motions.map { motion in
            let z=[motion.zh]+motion.zhAliases
            let e=[motion.en]+motion.enAliases
            return SearchEntry(motion:motion,
                zh:z.map{Self.anchor($0,side:motion.sided,chinese:true)},
                en:e.map{Self.anchor($0,side:motion.sided,chinese:false)})
        }
    }

    /// Call only after the current final SpokenCue/voice library path misses.
    /// Both received hypotheses must support the proposed family.
    func suggest(_ primary:String,_ secondary:String)->VoiceClarification? {
        guard !primary.isEmpty,!secondary.isEmpty,primary.count<=110,secondary.count<=110,
              allowed(primary),allowed(secondary),SpokenCue(primary,secondary)==nil else{return nil}
        let aWake=Self.wakeEvidence(primary),bWake=Self.wakeEvidence(secondary)
        guard let a=Self.input(primary,otherWake:bWake),let b=Self.input(secondary,otherWake:aWake),
              a.chinese==b.chinese,a.side != .conflicting,b.side != .conflicting else{return nil}
        // Preserve an agreed non-default count. A missing/different count on
        // the other route cannot be silently completed.
        let ca=a.count ?? 1,cb=b.count ?? 1
        guard ca==cb else{return nil}
        var ranks=[Rank]()
        for entry in bank {
            let m=entry.motion
            if !m.sided && (a.side != .unspecified || b.side != .unspecified){continue}
            if ca>1 && !m.counted{continue}
            let variants=a.chinese ? entry.zh:entry.en
            let x=Self.best(a,variants),y=Self.best(b,variants)
            let weakest=min(x,y),mean=(x+y)*0.5
            guard weakest>=0.80,mean>=0.855 else{continue}
            ranks.append(Rank(entry:entry,score:mean))
        }
        ranks.sort{ $0.score==$1.score ? $0.entry.motion.id<$1.entry.motion.id:$0.score>$1.score }
        guard let first=ranks.first else{return nil}
        let m=first.entry.motion
        if m.sided {
            // Never combine an uncertain family choice with an uncertain side.
            if ranks.count>1 && first.score-ranks[1].score<0.045 {return nil}
            let choices:[Side]
            if a.side==b.side && a.side != .unspecified {choices=[a.side]}
            else if a.side == .both || b.side == .both {
                let explicit=a.side == .both ? b.side:a.side
                guard explicit == .left || explicit == .right else{return nil}
                choices=[.both,explicit]
            }else{choices=[.left,.right]}
            let commands=choices.compactMap{Self.command(m,chinese:a.chinese,side:$0,count:ca)}
            guard commands.count==choices.count else{return nil}
            return Self.response(commands,chinese:a.chinese,needsSide:choices.count>1)
        }
        var choices=[m]
        if ranks.count>1,first.score-ranks[1].score<0.045 {
            guard !ranks[1].entry.motion.sided else{return nil}
            choices.append(ranks[1].entry.motion)
        }
        let commands=choices.compactMap{Self.command($0,chinese:a.chinese,side:.unspecified,count:ca)}
        guard !commands.isEmpty else{return nil}
        return Self.response(commands,chinese:a.chinese,needsSide:false)
    }

    private func allowed(_ raw:String)->Bool {
        let s=raw.lowercased()
        return !SpokenCue.veto(raw) && !SpokenGrammar.blocksConversation(raw) &&
            s.cueRegexRange(of:Self.external,options:.regularExpression)==nil &&
            s.cueRegexRange(of:Self.multiple,options:.regularExpression)==nil
    }

    private static func response(_ commands:[String],chinese:Bool,needsSide:Bool)->VoiceClarification {
        let items=Array(commands.prefix(2))
        let quote=items.map{chinese ? "「\($0)」":"“\($0)”"}
        let question:String
        if quote.count==1 {question=chinese ? "你是要我"+quote[0]+"吗？":"Did you mean "+quote[0]+"?"}
        else {question=chinese ? "你是要我"+quote.joined(separator:"，还是")+"？":"Did you mean "+quote.joined(separator:" or ")+"?"}
        return VoiceClarification(candidates:items,needsSide:needsSide,question:question)
    }

    // Canonical phrases come only from supported action grammar, including
    // its common imperative variants. No ASR-mistake dictionary.
    private static func motions()->[Motion] {
        func body(_ id:String,_ zh:String,_ en:String,_ za:[String]=[],_ ea:[String]=[],count:Bool=false)->Motion {
            Motion(id:id,zh:zh,en:en,zhAliases:za,enAliases:ea,sided:false,bothZH:nil,bothEN:nil,counted:count)
        }
        func side(_ id:String,_ zh:String,_ en:String,_ za:[String]=[],_ ea:[String]=[],_ bothZH:String?=nil,_ bothEN:String?=nil,count:Bool=false)->Motion {
            Motion(id:id,zh:zh,en:en,zhAliases:za,enAliases:ea,sided:true,bothZH:bothZH,bothEN:bothEN,counted:count)
        }
        var list:[Motion]=[
            body("slash","拔剑挥砍","draw your sword and slash",["挥砍","拔剑然后挥砍"],["slash your sword","draw the sword and slash","swing your sword"],count:true),
            body("draw","拔剑","draw your sword",["把剑拔出来","拔出宝剑"],["draw the sword","draw your blade"]),
            body("sheath","收剑","sheathe your sword",["把剑收起来","归鞘"],["sheathe the sword","put your sword away"]),
            body("lie","躺下","lie down",["平躺","躺下来","仰卧"],["lie flat","lie on your back"]),
            body("rise","站起来","stand up",["起来","起身"],["get up","stand up now"]),
            body("stop","停止","stop moving",["停下","停下来","别动","停止动作"],["stop","freeze","hold still"]),
            body("nod","点头","nod",["点个头","点点头"],["nod your head"],count:true),
            body("bow","鞠躬","bow",["鞠个躬"],["bow to me"],count:true),
            body("squat","蹲下","squat",[],["squat down","crouch"],count:true),
            body("jump","跳一下","jump",["跳起来"],["jump up","hop"],count:true),
            body("palms","双手合十","bring your palms together",["双手并拢","双掌合十"],["put your palms together","palms together"]),
            side("raise","抬起{side}手","raise your {side} hand",["举起手","抬手","举手","抬起手臂"],["lift your hand","raise your arm","lift your arm"],"抬起双手","raise both hands"),
            side("wave","挥{side}手","wave your {side} hand",["手挥一挥","挥手","用手挥手"],["wave your hand","wave hello"],"挥双手","wave both hands",count:true),
            side("fist","{side}手握拳","make a fist with your {side} hand",["手握拳","握拳"],["clench your hand","make a fist"],"双手握拳","make a fist with both hands"),
            side("open","张开{side}手","open your {side} hand",["手张开","张开手掌"],["open your hand","spread your fingers"],"张开双手","open both hands"),
            side("peace","{side}手比耶","make a peace sign with your {side} hand",["手比耶","比个耶","剪刀手"],["make a peace sign","show a peace sign"],"双手比耶","make a peace sign with both hands"),
            side("thumb","{side}手竖拇指","give a thumbs up with your {side} hand",["竖起拇指","手竖拇指"],["give a thumbs up"],"双手竖拇指","give a thumbs up with both hands"),
            side("blink","眨{side}眼","wink your {side} eye",["眨眼","眨一下眼"],["wink your eye","blink"],"眨眼","blink your eyes",count:true),
            side("look","向{side}看","look {side}",["转头看","朝着看"],["look to the side","turn your head"]),
            body("wings","展开翅膀","spread your wings",["张开翅膀","展开双翼"],["open your wings"]),
            body("foldWings","收起翅膀","fold your wings",["收拢翅膀"],["close your wings"]),
            body("flap","扇动翅膀","flap your wings",["振翅","拍打翅膀"],["beat your wings"],count:true)
        ]
        for (id,zh,en,alt) in [("head","头顶","head",["头部","头"]),
                                   ("forehead","额头","forehead",["前额"]),
                                   ("nose","鼻尖","nose",["鼻子"]),
                                   ("chin","下巴","chin",[]),
                                   ("chest","胸口","chest",["胸部"]),
                                   ("belly","肚子","belly",["腹部"])] {
            let words=[zh]+alt
            let z=words.flatMap{t in ["手摸"+t,"用手摸"+t,"用手摸一摸"+t,"手摸一下"+t,"手碰"+t,"手碰一下"+t,"手触碰"+t,"摸"+t+"用手"]}
            let e=["touch your "+en+" with your hand","touch your "+en,"use your hand to touch your "+en,
                   "tap your "+en+" with your hand","touch the "+en+" with your hand"]
            list.append(side("touch-"+id,"{side}手摸"+zh,"touch your "+en+" with your {side} hand",z,e))
        }
        return list
    }

    private static func command(_ m:Motion,chinese:Bool,side:Side,count:Int)->String? {
        var text=chinese ? m.zh:m.en
        switch side {
        case .left:text=text.replacingOccurrences(of:"{side}",with:chinese ? "左":"left")
        case .right:text=text.replacingOccurrences(of:"{side}",with:chinese ? "右":"right")
        case .both:
            guard let both=chinese ? m.bothZH:m.bothEN else{return nil}
            text=both
        case .unspecified:
            guard !m.sided else{return nil}
        case .conflicting:return nil
        }
        if count>1 {
            guard m.counted,count<=8 else{return nil}
            if chinese{text+=["","一","两","三","四","五","六","七","八"][count]+"次"}
            else{text+=count==2 ? " twice":" \(["zero","one","two","three","four","five","six","seven","eight"][count]) times"}
        }
        guard let cue=Cue(text),cue.stop || cue.score != nil else{return nil}
        return text
    }

    private static func form(_ text:String,chinese:Bool)->Form {
        let plain=text.lowercased().cueRegexReplace(of:chinese ? #"[^\p{Han}a-z0-9]"# : #"[^a-z0-9 ]"#,with:"",options:.regularExpression)
            .cueRegexReplace(of:#"\s+"#,with:" ",options:.regularExpression)
            .trimmingCharacters(in:.whitespacesAndNewlines)
        let phonetics=chinese ? pinyin(plain):plain
        return Form(chars:Array(plain),sounds:Array(phonetics))
    }
    private static func pinyin(_ text:String)->String {
        let latin=text.applyingTransform(.toLatin,reverse:false) ?? text
        return latin.folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"zh_CN"))
            .lowercased().cueRegexReplace(of:#"[^a-z0-9]"#,with:"",options:.regularExpression)
    }
    private static func anchor(_ text:String,side:Bool,chinese:Bool)->Form {
        var s=text.replacingOccurrences(of:"{side}",with:chinese ? "左":"left")
        if side{s=carveSide(s,chinese:chinese).0}
        s=stripCount(s,chinese:chinese).0
        return form(s,chinese:chinese)
    }
    private static func distance(_ a:[Character],_ b:[Character])->Int {
        if a.isEmpty{return b.count};if b.isEmpty{return a.count}
        var prev=Array(0...b.count),next=Array(repeating:0,count:b.count+1)
        for (i,x) in a.enumerated(){
            next[0]=i+1
            for (j,y) in b.enumerated(){next[j+1]=min(prev[j+1]+1,next[j]+1,prev[j]+(x==y ? 0:1))}
            swap(&prev,&next)
        }
        return prev[b.count]
    }
    private static func similarity(_ a:[Character],_ b:[Character])->Double {
        guard !a.isEmpty,!b.isEmpty else{return 0}
        return 1-Double(distance(a,b))/Double(max(a.count,b.count))
    }
    private static func best(_ input:Input,_ variants:[Form])->Double {
        var result:Double=0
        for v in variants {
            let lexical=similarity(input.form.chars,v.chars)
            let phonetic=input.chinese ? similarity(input.form.sounds,v.sounds):lexical
            let score=max(lexical,phonetic*0.92+lexical*0.08)
            // Short homophones have little independent semantic evidence.
            // Politeness alone does not disambiguate an unrelated two-syllable
            // request. Require a plausible local vocative in that route.
            if input.chinese,input.form.chars.count<=2,lexical<=0.5,!input.wakeMarker{continue}
            if input.chinese,input.form.chars.count<=2,lexical<0.999,!input.marker{continue}
            result=max(result,score)
        }
        return result
    }

    /// Generic edit distance to the configured name, not a list of known
    /// recognition mistakes. A weak English vocative is permitted only beside
    /// a strong name hypothesis from the other decoder and a polite prefix.
    private static func wakeEvidence(_ text:String)->Int {
        let clean=text.lowercased().trimmingCharacters(in:trim)
        if clean.cueRegexRange(of:#"^\p{Han}{2}"#,options:.regularExpression) != nil {
            let word=String(clean.prefix(2))
            let d=distance(Array(pinyin(word)),Array("xingya"))
            return d<=1 ? 2:0
        }
        let words=clean.split(whereSeparator:{$0.isWhitespace || $0==","})
        guard let first=words.first else{return 0}
        let name=first=="hey" && words.count>1 ? String(words[1]):String(first)
        let d=distance(Array(name),Array("xingya"))
        if d<=1{return 2}
        if d<=4 && name.count>=3 && name.count<=7{return 1}
        return 0
    }
    private static func input(_ raw:String,otherWake:Int)->Input? {
        var s=raw.lowercased().trimmingCharacters(in:trim)
        let chinese=s.cueRegexRange(of:#"\p{Han}"#,options:.regularExpression) != nil
        let original=s
        let strength=wakeEvidence(s)
        var wakeMarker=false
        if chinese {
            if strength==2,s.count>2 {s=String(s.dropFirst(2)).trimmingCharacters(in:trim);wakeMarker=true}
            s=s.cueRegexReplace(of:chinesePrefix,with:"",options:.regularExpression)
            s=s.cueRegexReplace(of:#"[吧呀啦啊]$"#,with:"",options:.regularExpression)
        }else{
            if strength==2 || (strength==1 && otherWake==2) {
                let pattern=#"^(?:hey[ ,]+)?[a-z]{3,7}[ ,]+(?=(?:please|kindly|now)\b)"#
                let removed=s.cueRegexReplace(of:pattern,with:"",options:.regularExpression)
                if removed != s {s=removed;wakeMarker=true}
                else if strength==2,s.hasPrefix("xingya "){s=String(s.dropFirst(7));wakeMarker=true}
                else if strength==2,otherWake==2 {
                    let clear=#"^(?:hey[ ,]+)?[a-z]{3,7}[ ,]+(?=(?:draw|slash|sheathe|lie|stand|get|stop|touch|tap|raise|lift|wave|make|open|close|look|tilt|blink|wink|hold|spread|fold|flap|nod|bow|jump|squat)\b)"#
                    let trimmed=s.cueRegexReplace(of:clear,with:"",options:.regularExpression)
                    if trimmed != s {s=trimmed;wakeMarker=true}
                }
            }
            s=s.cueRegexReplace(of:englishPrefix,with:"",options:.regularExpression)
            s=s.cueRegexReplace(of:#"(?:,\s*|\s+)(?:please|now)$"#,with:"",options:.regularExpression)
        }
        let marker=s != original
        let (sc,side)=carveSide(s,chinese:chinese)
        if chinese {
            let numbers=try! NSRegularExpression(pattern:#"[一二两三四五六七八1-8](?:次|下|遍)"#)
            if numbers.numberOfMatches(in:sc,range:NSRange(sc.startIndex...,in:sc))>1{return nil}
        }
        let (cc,count)=stripCount(sc,chinese:chinese)
        let f=form(cc,chinese:chinese)
        guard f.chars.count>=2,side != .conflicting else{return nil}
        return Input(form:f,side:side,count:count,marker:marker,wakeMarker:wakeMarker,chinese:chinese)
    }
    private static func carveSide(_ s:String,chinese:Bool)->(String,Side) {
        let hasBoth:Bool,hasL:Bool,hasR:Bool,pattern:String
        if chinese {
            hasBoth=s.cueRegexRange(of:#"双手|双臂|双眼|双翼|两只手|两边|左右"#,options:.regularExpression) != nil
            hasL=s.contains("左");hasR=s.contains("右")
            pattern=#"双手|双臂|双眼|双翼|两只手|两边|左右|左|右"#
        }else{
            hasBoth=s.cueRegexRange(of:#"\bboth\b"#,options:.regularExpression) != nil
            hasL=s.cueRegexRange(of:#"\bleft\b"#,options:.regularExpression) != nil
            hasR=s.cueRegexRange(of:#"\bright\b(?!\s+now\b)"#,options:.regularExpression) != nil
            pattern=#"\b(?:left|right|both)\b"#
        }
        let side:Side=hasBoth ? .both:hasL && hasR ? .conflicting:hasL ? .left:hasR ? .right:.unspecified
        let body=s.cueRegexReplace(of:pattern,with:chinese ? "":" ",options:.regularExpression)
        return (body,side)
    }
    private static func stripCount(_ text:String,chinese:Bool)->(String,Int?) {
        if chinese {
            let regex=try! NSRegularExpression(pattern:#"([一二两三四五六七八1-8])(?:次|下|遍)"#)
            let matches=regex.matches(in:text,range:NSRange(text.startIndex...,in:text))
            guard let last=matches.last,let r=Range(last.range(at:1),in:text) else{return (text,nil)}
            let numeral=String(text[r])
            let map=["一":1,"二":2,"两":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8]
            let n=map[numeral] ?? Int(numeral)
            return (text.cueRegexReplace(of:#"[一二两三四五六七八1-8](?:次|下|遍)"#,with:"",options:.regularExpression),n)
        }
        let re=try! NSRegularExpression(pattern:#"\b(one|two|three|four|five|six|seven|eight|[1-8])\s+times?$"#)
        if let match=re.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)),let r=Range(match.range(at:1),in:text){
            let word=String(text[r]),numbers=["one":1,"two":2,"three":3,"four":4,"five":5,"six":6,"seven":7,"eight":8]
            return(text.cueRegexReplace(of:#"\b(one|two|three|four|five|six|seven|eight|[1-8])\s+times?$"#,with:"",options:.regularExpression),numbers[word] ?? Int(word))
        }
        let words=text.split(separator:" ");guard let last=words.last,last.count>=4 else{return(text,nil)}
        // Generic one-edit number-word completion, not a list of ASR errors.
        let counts=[("once",1),("twice",2)].filter{distance(Array(last),Array($0.0))<=1}
        if counts.count==1{return(words.dropLast().joined(separator:" "),counts[0].1)}
        return(text,nil)
    }
}
