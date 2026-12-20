import Foundation
import NaturalLanguage
import CryptoKit
import Security
import Darwin

/// Closed user-confirmed motion label. This is a suggestion target only;
/// no Score, arbitrary action script or execution method is stored here.
struct PersonalMotionID: Codable, Equatable {
    let family: String
    let side: String
    let repetitions: Int?
    var semanticFamily: SemanticMotionFamily? { SemanticMotionFamily(rawValue:family) }
    var semanticSide: SemanticMotionSide? { SemanticMotionSide(rawValue:side) }

    init?(_ family:SemanticMotionFamily,_ side:SemanticMotionSide,_ repetitions:Int?=nil){
        self.family=family.rawValue;self.side=side.rawValue;self.repetitions=repetitions
        guard valid else{return nil}
    }
    var valid:Bool {
        guard let f=semanticFamily,let s=semanticSide,s != .unspecified,
              f.hasSide == (s != .none),s != .both || f.allowsBoth else{return false}
        if let n=repetitions {return (1...8).contains(n) && (n==1 || Self.repeats(f))}
        return true
    }
    static func repeats(_ family:SemanticMotionFamily)->Bool {
        switch family {
        case .waveHand,.flexElbow,.makeFist,.openHand,.nod,.bow,.squat,.jump,.blink,.wingFlap,.wingSpread,.wingFold:return true
        default:return false
        }
    }
}

struct PersonalMotionProposal {
    enum Source {case rememberedExact, learnedNeighbor}
    let family:SemanticMotionFamily
    let side:SemanticMotionSide
    let repetitions:Int?
    let askRepetitions:Bool
    let similarity:Float
    let margin:Float
    let source:Source
    var semanticCandidate:SemanticMotionCandidate {SemanticMotionCandidate(family:family,side:side,similarity:similarity)}
    // A caller still obtains specific user confirmation even for an exact match.
}

enum PersonalNeighborPolicy {case conservative, exploratory}

enum PersonalMotionLookup {
    case blocked(String)
    case noMatch
    case suggestion(PersonalMotionProposal)
}
enum PersonalMotionWrite:Equatable {
    case saved, alreadyKnown, forgotten, notFound, conflict, refused(String), full, storageFailure
}

private enum PersonalPhraseError:Error {case length, invalid, privacy, conversation, ambiguous, quantity, context}
private struct PersonalPhrase {
    let canonical:String
    let vectorText:String
    let side:SemanticMotionSide
    let count:Int?
    let motionIntent:Bool
    let group:SemanticMotionFamily.Group?
    private static func contains(_ text:String,_ regex:String)->Bool{text.range(of:regex,options:.regularExpression) != nil}
    private static func replacement(_ text:String,_ regex:String,_ replacement:String=" ")->String{text.replacingOccurrences(of:regex,with:replacement,options:.regularExpression)}

    static func parse(_ raw:String,language:NLLanguage)->Result<PersonalPhrase,PersonalPhraseError>{
        let zh=language == .simplifiedChinese
        guard zh || language == .english else{return .failure(.invalid)}
        var text=raw.precomposedStringWithCanonicalMapping.lowercased().trimmingCharacters(in:.whitespaces)
        guard (2...64).contains(text.count),text.utf8.count<=180 else{return .failure(.length)}
        guard !text.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)||CharacterSet.newlines.contains($0)}) else{return .failure(.invalid)}
        // No path separators, filenames, command syntax, quoted transcripts,
        // URL/email characters, arbitrary identifiers or internal punctuation.
        let punctuation=CharacterSet(charactersIn:" 。.!！")
        text=text.trimmingCharacters(in:punctuation)
        let allowed=CharacterSet(charactersIn:" -'’，,一二三四五六七八九十两零〇0123456789abcdefghijklmnopqrstuvwxyz")
        guard text.unicodeScalars.allSatisfy({ u in
            allowed.contains(u) || (zh && ((0x3400...0x9FFF).contains(u.value)))
        }),!text.contains("--") else{return .failure(.privacy)}
        text=replacement(text,#"\s+"#, " ")
        let privacy=zh ? #"文件|文件夹|路径|目录|磁盘|文档|代码|命令|工具|网页|网址|链接|电脑|软件|应用|屏幕|鼠标|键盘|窗口|图标|照片|图片|邮箱|电话|手机号|住址|姓名|名字|密码|密钥|令牌|账号|身份证|护照|收件人|公司|学校|报告|说明书|声音|声效|音乐|铃声|图像|画面|文字|文本|读取|朗读|照片|拍摄|放进|放入|捧在|模型|模具|录音|音频|视频|播放|朗读|用户名|秘密|拿着|捧着|握着|持有|拿起|拾起|抓取|举起[一二两三四五六七八九十个颗块件]|指向|指着|对准|碰到|触摸|递给|交给|寻找|搜索|下载|上传|删除|执行|运行|登录|支付|转账|剑|刀|武器|伤害|攻击|杀|打人|炸|开枪"# : #"\b(?:file|folder|directory|path|document|code|command|tool|url|link|website|browser|computer|software|app|application|screen|window|icon|cursor|keyboard|mouse|photo|image|email|phone|address|password|secret|token|key|account|name|passport|ssn|company|school|username|report|reporting|manual|sound|audio|music|video|recording|model|photograph|text|document|insert|play|read|hold|holding|holds|carry|carrying|pick|grab|fetch|point|touch|tap|carry|aim|download|upload|delete|execute|run|login|pay|transfer|sword|blade|weapon|gun|shoot|kill|attack|hurt|injure|bomb)\b"#
        guard !contains(text,privacy) else{return .failure(.privacy)}
        let veto=zh ? #"不|没|未|无须|无需|勿|(?<!告|分|特)别|停止|停下|取消|怎么|如何|为何|为什么|什么|是否|可否|能否|能不能|会不会|吗$|呢$|解释|意思|翻译|问问|告诉我|他说|她说|那个人|某人|别人|正在|看起来|好像|似乎|我(?:的|在|刚|有|已经|想知道)|疼|痛|受伤|骨折|然后|随后|接着|再.*(?:左|右)|同时|分别|不同动作|左或(?:者)?右|右或(?:者)?左|左还是右|右还是左|任选"# : #"\b(?:not|never|no|don['’]?t|cannot|can['’]?t|won['’]?t|avoid|without|except|refrain|instead|cancel|stop|why|how|what|which|who|whether|explain|translate|describe|example|i|my|his|her|their|person|someone|somebody|people|pain|hurt|injured|sore|ache|either|then|afterwards|while)\b|^(?:he|she|they)\b|\b(?:can|could|would|will|should|do|does|is|are)\s+(?:you|your)\b|\b(?:left\s+or\s+right|right\s+or\s+left)\b|^(?:your|the|a|an|this|that)\b.*\b(?:is|are|was|were|looks?|seems?|feels?|has|have)\b"#
        guard !contains(text,veto),!raw.contains("?"),!raw.contains("？") else{return .failure(.conversation)}
        // Remove idiomatic right-now/quantity-approximation before laterality.
        let lateral=replacement(text,zh ? #"(?:\d+|[一二两三四五六七八九十几])(?:秒|次|下|分钟|度|步)?左右"# : #"\bright(?:\s+|-)(?:now|away|then)\b"#)
        let left=contains(lateral,zh ? "左":#"\bleft\b"#),right=contains(lateral,zh ? "右":#"\bright\b"#)
        let both=contains(lateral,zh ? #"双|两(?:只|根|条|边|侧|手|臂|翼|眼)|左右(?:两边|两侧|手|眼|翼)?"# : #"\bboth\b|\b(?:left\s+and\s+right|right\s+and\s+left)\b"#)
        guard !(left && right && !both),!(both && left != right) else{return .failure(.ambiguous)}
        // An explicit dual-side phrase must not hide separate relational targets.
        if left && right && contains(text,zh ? #"碰|摸|指向|触|对着"# : #"\b(?:touch|tap|point|reach)\b"#){return .failure(.ambiguous)}
        let side:SemanticMotionSide=both ? .both:left ? .left:right ? .right:.unspecified
        let quantityPattern=zh ? #"([一二两三四五六七八九十零〇0-9]+)\s*(?:次|下|遍|回)"# : #"\b(once|twice|thrice)\b|\b(one|two|three|four|five|six|seven|eight|nine|ten|zero|[0-9]+)\s*(?:times?|reps?|repeats?)\b"#
        if contains(text,zh ? #"几次|几下|多次|若干|[一二两三四五六七八九十][一二两三四五六七八九十]次|(?:秒|分钟|小时|度|米)"# : #"\b(?:several|many|a\s+few|a\s+couple|multiple)\s+times?\b|\b(?:seconds?|minutes?|hours?|degrees?|meters?)\b"#){return .failure(.quantity)}
        let regex=try! NSRegularExpression(pattern:quantityPattern)
        let matches=regex.matches(in:text,range:NSRange(text.startIndex...,in:text))
        if !matches.isEmpty && contains(text,zh ? #"(?:次|下|遍|回)\s*(?:左右|上下)|大约|大概|大致|至少|最多|超过|至多"# : #"\b(?:about|approximately|roughly|around|at\s+least|up\s+to|more\s+than|fewer\s+than|at\s+most)\b"#){return .failure(.quantity)}
        var count:Int?=nil
        let numbers:[String:Int]=["一":1,"二":2,"两":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9,"十":10,"零":0,"〇":0,"once":1,"twice":2,"thrice":3,"one":1,"two":2,"three":3,"four":4,"five":5,"six":6,"seven":7,"eight":8,"nine":9,"ten":10,"zero":0]
        for m in matches {
            let part=(1..<m.numberOfRanges).compactMap{Range(m.range(at:$0),in:text).map{String(text[$0])}}.first
            guard let part=part,let n=numbers[part] ?? Int(part),(1...8).contains(n),count==nil else{return .failure(.quantity)}
            count=n
        }
        let noQuantity=regex.stringByReplacingMatches(in:text,range:NSRange(text.startIndex...,in:text),withTemplate:" ")
        guard !contains(noQuantity,#"[0-9]"#) else{return .failure(.privacy)}
        let body=contains(text,zh ? #"手|臂|胳膊|肘|指|拳|掌|头|脑袋|眼|嘴|翼|翅|腿|膝|身|腰|脚|臀"# : #"\b(?:hands?|arms?|elbows?|fingers?|thumbs?|palms?|fists?|forearms?|head|eyes?|lips?|mouth|wings?|feathers?|legs?|knees?|body|torso|feet|foot|waist|hips?)\b"#)
        let imperative=contains(text,zh ? #"^(?:星芽\s*)?(?:请|把|让|来个|来次|做个|给我|帮我|摆|抬|举|伸|挥|转|收|开|跳|蹲|扇|摇|用)"# : #"^(?:(?:please|kindly|now)\s+)*(?:give|make|do|show|let|send|turn|bring|put|raise|lift|move|swing|wave|open|close|bend|fold|stretch|jump|nod|bow|blink|flap|build)\b"#)
        guard body || imperative else{return .failure(.context)}
        let sidePattern=zh ? #"左右|左(?:边|侧)?|右(?:边|侧)?|双|两(?:只|根|条|边|侧)?"# : #"\b(?:both|left|right)\b"#
        let vectorText=replacement(replacement(noQuantity,sidePattern),#"\s+"#," ").trimmingCharacters(in:.whitespaces)
        guard vectorText.count>=2 else{return .failure(.invalid)}
        let action=imperative || contains(text,zh ? #"把|让|来|做|给|摆|抬|举|伸|挥|摇|收|开|握|转|点|扇|鼓|捏|团|搭|够|变|绽|画|弯|动|摘|往|向"# : #"\b(?:give|make|do|show|let|send|turn|bring|put|raise|lift|move|swing|wave|open|close|bend|fold|stretch|jump|nod|bow|blink|flap|build|fan|pump|reach|curl|clasp|press|shape|join|form|dip|point|tap)\b"#)
        let wing=contains(text,zh ? #"翼|翅"# : #"\bwings?\b"#)
        let hand=contains(text,zh ? #"手|掌|臂|胳膊|肘|拳|指"# : #"\b(?:hands?|arms?|palms?|elbows?|fingers?|thumbs?|fists?|forearms?)\b"#)
        let eye=contains(text,zh ? #"眼"# : #"\b(?:eyes?|eyelids?)\b"#)
        let face=contains(text,zh ? #"脑袋|头部|(?<!石)头|嘴"# : #"\b(?:head|mouth|lips?)\b"#)
        let bodyGroup=contains(text,zh ? #"身|腰|腿|膝|脚|臀"# : #"\b(?:body|torso|waist|legs?|knees?|feet|foot|hips?)\b"#)
        if (wing && (hand || eye)) || (eye && hand){return .failure(.ambiguous)}
        let group:SemanticMotionFamily.Group?=wing ? .wing:hand ? .arm:eye ? .eye:face ? .face:bodyGroup ? .body:nil
        return .success(PersonalPhrase(canonical:text,vectorText:vectorText,side:side,count:count,motionIntent:action,group:group))
    }

    // Ephemeral lexical features; only a small salted fingerprint survives.
    // Shared command/body/filler words are deliberately excluded.
    func distinctiveLexemes(language:NLLanguage)->Set<String>{
        if language == .english{
            let stop:Set<String>=["a","an","the","your","you","to","with","into","of","for","up","out","on","in","by","from","as","like","and","are","is","one","two","three","both","please","give","make","do","show","let","send","turn","bring","put","move","shape","form","build","reach","draw","act","use","tiny","little","small","big","right","left","hand","arm","palm","finger","head","wing","gesture","motion","pose","mark","body","eye","leg","foot","feet","thumb","fist","elbow"]
            let words=vectorText.split(whereSeparator:{!$0.isLetter}).map(String.init).map{w -> String in
                if w.count>4 && w.hasSuffix("ies"){return String(w.dropLast(3))+"y"}
                if w.count>3 && w.hasSuffix("s") && !w.hasSuffix("ss"){return String(w.dropLast())}
                return w
            }
            return Set(words.filter{$0.count>=3 && !stop.contains($0)}).filter{$0.count<=20}
        }
        let stop=#"请|星芽|把|让|来个|来次|给|做个|做成|做|变成|变作|小|圆圆的|一颗|一朵|一串|一根|一下|一点|一|个|串|根|颗|朵|的|了|手掌|掌心|手指|五指|胳膊|脑袋|头部|(?<!石)头|手|臂|掌|翅膀|翅|翼|眼|腿|脚|嘴|用|向|往|边|侧|去|像|成|出|点|摆|摇|举|抬|伸|画|打|搭|捏|团|开|收|鼓|试着|来|种|式|样|动作|姿势|形状"#
        let residue=Self.replacement(vectorText,stop)
        let terms=residue.split(whereSeparator:{!$0.isLetter}).map(String.init)
        var grams=Set<String>()
        for t in terms{
            let a=Array(t)
            guard a.count>=2 else{continue}
            for i in 0..<(a.count-1){grams.insert(String(a[i...i+1]))}
        }
        return grams
    }

    /// Obvious conventional action roots guard against an alias overriding a
    /// different unambiguous instruction. Broader ambiguity stays confirmation-only.
    static func conventional(_ text:String,language:NLLanguage)->Set<SemanticMotionFamily>{
        let zh=language == .simplifiedChinese
        let entries:[(SemanticMotionFamily,String,String)]=[
            (.raiseArm,#"举(?:手|臂)|抬(?:手|臂)|抬起.*手"#,#"\b(?:raise|lift)\b.*\b(?:hand|arm)s?\b"#),
            (.waveHand,#"挥手|招手"#,#"\bwave\b.*\bhands?\b"#),(.spreadArm,#"侧平举|双臂展开"#,#"\b(?:spread|extend)\b.*\barms?\b"#),
            (.flexElbow,#"屈肘|弯肘"#,#"\b(?:bend|flex)\b.*\belbows?\b"#),(.makeFist,#"握拳|攥拳"#,#"\b(?:make|clench)\b.*\bfists?\b"#),
            (.openHand,#"张开手掌|摊开手掌"#,#"\bopen\b.*\b(?:palm|hand)s?\b"#),(.peace,#"比耶|剪刀手"#,#"\b(?:peace|victory)\s+sign\b"#),
            (.thumbsUp,#"竖拇指|比赞"#,#"\bthumbs?\s+up\b"#),(.nod,#"点头"#,#"\bnod\b"#),(.bow,#"鞠躬"#,#"\bbow\b"#),
            (.squat,#"下蹲|蹲下"#,#"\b(?:squat|crouch)\b"#),(.jump,#"跳跃|跳起来"#,#"\b(?:jump|hop)\b"#),
            (.lookSide,#"向左看|向右看|转头看"#,#"\blook\b.*\b(?:left|right)\b"#),(.tiltHead,#"歪头"#,#"\btilt\b.*\bhead\b"#),
            (.blink,#"眨眼"#,#"\b(?:blink|wink)\b"#),(.smile,#"微笑"#,#"\bsmile\b"#),
            (.wingSpread,#"展开翅膀|展翅"#,#"\b(?:open|spread|unfold)\b.*\bwings?\b"#),(.wingFold,#"收起翅膀|收翅|(?:翼|翅).*(?:折|叠|收拢|合拢)|(?:折叠|收拢|合拢).*(?:翼|翅)"#,#"\b(?:fold|retract|close)\b.*\bwings?\b"#),
            (.wingFlap,#"扇动翅膀|振翅"#,#"\b(?:flap|beat)\b.*\bwings?\b"#),(.recline,#"躺下|平躺|仰卧"#,#"\b(?:lie\s+down|recline)\b"#),
            (.palmsTogether,#"双手合十"#,#"\bpalms?\b.*\btogether\b"#)
        ]
        return Set(entries.compactMap{f,a,b in contains(text,zh ? a:b) ? f:nil})
    }
}

private final class PersonalEmbedding {
    let model:NLEmbedding
    private let mean:[Float]
    private let chinese:Bool
    init?(_ language:NLLanguage){
        guard let model=NLEmbedding.sentenceEmbedding(for:language) else{return nil}
        self.model=model;chinese=language == .simplifiedChinese
        if chinese {
            let background=["请举起手臂","向我挥手","伸展双臂","弯曲肘关节","握紧手指","张开手掌","点头同意","弯腰鞠躬","原地跳跃","扇动翅膀","平躺下来","看向旁边","窗外天气晴朗","桌上有一本书","今天是个好日子","红色的花开了","请给我一杯水","那边有一辆车"]
            let vectors=background.compactMap{Self.unit(model.vector(for:$0))}
            guard vectors.count>=12 else{return nil}
            var center=[Float](repeating:0,count:model.dimension)
            for v in vectors{for i in v.indices{center[i]+=v[i]/Float(vectors.count)}}
            mean=center
        }else{mean=[]}
    }
    static func unit(_ vector:[Double]?)->[Float]? {
        guard let vector=vector,!vector.isEmpty else{return nil}
        let n=sqrt(vector.reduce(0){$0+$1*$1});guard n.isFinite,n>0.00001 else{return nil}
        return vector.map{Float($0/n)}
    }
    func vector(_ text:String)->[Float]?{
        guard let v=Self.unit(model.vector(for:text)),v.count==model.dimension else{return nil}
        if !chinese{return v}
        let r=zip(v,mean).map(-),n=sqrt(r.reduce(Float(0)){$0+$1*$1})
        guard n.isFinite,n>0.00001 else{return nil}
        return r.map{$0/n}
    }
    static func cosine(_ a:[Float],_ b:[Float])->Float{
        guard a.count==b.count else{return -1}
        return a.withUnsafeBufferPointer{a in b.withUnsafeBufferPointer{b in var dot:Float=0;for i in 0..<a.count{dot+=a[i]*b[i]};return dot}}
    }
}

private struct PersonalEntry:Codable,Equatable {
    let hash:String,language:String
    let revision:Int
    let vector:[Float]
    let lexical:[String]
    let id:PersonalMotionID
    let sideExplicit:Bool,countExplicit:Bool
}
private struct PersonalPayload:Codable {
    let schema:Int
    let salt:Data
    let entries:[PersonalEntry]
}
private struct PersonalEnvelope:Codable {
    let payload:PersonalPayload
    let digest:String
}

/// All methods belong to one serial semantic queue; the caller owns explicit
/// consent. Persistence is optional for in-memory experiments. No raw example
/// survives the call, and there is no automatic learning during suggestion.
final class PersonalMotionMemory {
    enum StoreError:Error {case invalidFile,unsafePath,random,io}
    private static let limitEntries=64,limitBytes=850_000
    private let file:URL?
    private var salt:Data
    private var records:[PersonalEntry]=[]
    private var models:[String:PersonalEmbedding]=[:]
    var count:Int{records.count}

    init(file:URL?=nil)throws{
        self.file=file
        salt=try Self.randomSalt()
        if let file=file,let data=try Self.read(file){
            let envelope=try Self.decode(data)
            salt=envelope.payload.salt;records=envelope.payload.entries
        }
    }
    private static func randomSalt()throws->Data{
        var bytes=[UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes)==errSecSuccess else{throw StoreError.random}
        return Data(bytes)
    }
    private static func hex(_ data:Data)->String{SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    private func hash(_ phrase:PersonalPhrase,language:NLLanguage)->String{
        var input=salt;input.append(Data((language.rawValue+"\u{0}"+phrase.canonical).utf8));return Self.hex(input)
    }
    /// An immutable, device-local digest index. It may recognize only an
    /// explicitly saved spelling. No free-text examples, vectors or scores are
    /// returned to the main queue. Approximate matches require a deliberate
    /// "guess a move" turn and still need a fresh confirmation.
    typealias ExactLookup=(String,NLLanguage)->PersonalMotionID?
    func exactLookup()->ExactLookup?{
        guard !records.isEmpty else{return nil}
        let keySalt=salt
        var index=[String:PersonalMotionID]()
        for record in records where record.id.valid && record.id.repetitions==nil {index[record.hash]=record.id}
        let bound=index
        return {raw,language in
            guard raw.utf8.count<=180,raw.count>=2,!raw.contains("?"),!raw.contains("？"),
                  !raw.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)}) else{return nil}
            let norm=raw.precomposedStringWithCanonicalMapping.lowercased()
                .trimmingCharacters(in:.whitespaces).trimmingCharacters(in:CharacterSet(charactersIn:" 。.!！"))
                .replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
            var input=keySalt;input.append(Data((language.rawValue+"\u{0}"+norm).utf8))
            guard let item=bound[Self.hex(input)],Self.acceptsExample(raw,language:language,id:item) else{return nil}
            return item
        }
    }
    private func lexical(_ phrase:PersonalPhrase,language:NLLanguage)->[String]{
        phrase.distinctiveLexemes(language:language).map{feature in
            var data=salt;data.append(Data(("lexical\u{0}"+language.rawValue+"\u{0}"+feature).utf8));return Self.hex(data)
        }.sorted().prefix(24).map{$0}
    }
    private func embedding(_ language:NLLanguage)->PersonalEmbedding?{
        if let existing=models[language.rawValue]{return existing}
        let new=PersonalEmbedding(language);models[language.rawValue]=new;return new
    }
    private static func consent(_ text:String,_ options:Set<String>)->Bool{
        options.contains(text.lowercased().trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"。.!！"))))
    }
    private static let rememberWords:Set<String>=["记住这种说法","记住这个说法","记住这句说法","remember this phrase","remember this wording"]
    private static let correctionWords:Set<String>=["更正这种说法","更正这个说法","correct this phrase","correct this wording"]
    private static let forgetWords:Set<String>=["忘记这种说法","忘记这个说法","forget this phrase","forget this wording"]
    private static let clearWords:Set<String>=["忘记全部说法","忘记所有说法","forget all phrases","forget all wordings"]

    func remember(_ example:String,language:NLLanguage,confirmed id:PersonalMotionID,consent:String)->PersonalMotionWrite{
        let correcting=Self.consent(consent,Self.correctionWords)
        guard correcting || Self.consent(consent,Self.rememberWords) else{return .refused("没有明确记住授权")}
        guard id.valid,let family=id.semanticFamily,let side=id.semanticSide else{return .refused("动作ID无效")}
        guard case .success(let phrase)=PersonalPhrase.parse(example,language:language) else{return .refused("例句未通过净化")}
        let markedSide=phrase.side != .unspecified
        if markedSide && phrase.side != side && !(phrase.side == .both && side == .none && !family.hasSide){return .refused("例句与确认侧别冲突")}
        if let n=phrase.count,id.repetitions != n{return .refused("例句与确认次数冲突")}
        if let group=phrase.group,group != family.group{return .refused("例句身体部位与确认动作冲突")}
        let canonical=PersonalPhrase.conventional(phrase.canonical,language:language)
        if !canonical.isEmpty && canonical != [family]{return .refused("例句与明确动作冲突")}
        let key=hash(phrase,language:language)
        let index=records.firstIndex{$0.hash==key}
        if let index=index {
            if records[index].id==id{return .alreadyKnown}
            guard correcting else{return .conflict}
        }else if records.count>=Self.limitEntries{return .full}
        guard let model=embedding(language),let vector=model.vector(phrase.vectorText) else{return .refused("本机模型不可用")}
        let entry=PersonalEntry(hash:key,language:language.rawValue,revision:model.model.revision,vector:vector,lexical:lexical(phrase,language:language),
                                id:id,sideExplicit:markedSide,countExplicit:phrase.count != nil)
        var updated=records
        if let index=index{updated[index]=entry}else{updated.append(entry)}
        guard persist(updated) else{return .storageFailure}
        records=updated;return .saved
    }

    func forget(_ example:String,language:NLLanguage,consent:String)->PersonalMotionWrite{
        guard Self.consent(consent,Self.forgetWords) else{return .refused("没有明确遗忘授权")}
        guard case .success(let phrase)=PersonalPhrase.parse(example,language:language) else{return .refused("例句未通过净化")}
        let key=hash(phrase,language:language),updated=records.filter{$0.hash != key}
        guard updated.count != records.count else{return .notFound}
        guard persist(updated) else{return .storageFailure}
        records=updated;return .forgotten
    }

    func forgetAll(consent:String)->PersonalMotionWrite{
        guard Self.consent(consent,Self.clearWords) else{return .refused("没有明确遗忘授权")}
        do {
            let fresh=try Self.randomSalt()
            if let file=file,try Self.read(file) != nil,unlink(file.path) != 0{return .storageFailure}
            records=[];salt=fresh;return .forgotten
        } catch {return .storageFailure}
    }

    /// `explicitMotionRequest` must come from the conversation's deliberate
    /// candidate path, not from an embedding similarity or generic chat turn.
    func suggest(_ text:String,language:NLLanguage,explicitMotionRequest:Bool,
                 baseline:SemanticMotionResponse?=nil,
                 neighborPolicy:PersonalNeighborPolicy = .conservative)->PersonalMotionLookup{
        guard explicitMotionRequest else{return .blocked("未进入动作候选上下文")}
        guard case .success(let phrase)=PersonalPhrase.parse(text,language:language) else{return .blocked("例句未通过净化")}
        if let baseline=baseline,case .blocked(let reason)=baseline,reason != "noActionEvidence" {return .blocked("基础门禁拒绝")}
        let key=hash(phrase,language:language)
        if let exact=records.first(where:{$0.hash==key}),let f=exact.id.semanticFamily,let s=exact.id.semanticSide {
            guard phrase.side == .unspecified || phrase.side == s || (phrase.side == .both && s == .none && !f.hasSide),
                  phrase.count == nil || phrase.count == exact.id.repetitions else{return .noMatch}
            let conventional=PersonalPhrase.conventional(phrase.canonical,language:language)
            guard conventional.isEmpty || conventional == [f] else{return .noMatch}
            return .suggestion(PersonalMotionProposal(family:f,side:s,repetitions:exact.id.repetitions,askRepetitions:false,similarity:1,margin:1,source:.rememberedExact))
        }
        guard phrase.motionIntent,let group=phrase.group,records.contains(where:{$0.language==language.rawValue}),let model=embedding(language),let vector=model.vector(phrase.vectorText) else{return .noMatch}
        let queryLexical=Set(lexical(phrase,language:language))
        let ranked=records.filter{$0.language==language.rawValue && $0.revision==model.model.revision && $0.id.semanticFamily?.group==group}.map{($0,PersonalEmbedding.cosine(vector,$0.vector))}.sorted{$0.1>$1.1}
        guard !ranked.isEmpty else{return .noMatch}
        let lexicalFamilies=Set(ranked.compactMap{entry,_ in queryLexical.isDisjoint(with:entry.lexical) ? nil:entry.id.family})
        guard lexicalFamilies.count<=1 else{return .noMatch}
        let best:PersonalEntry,score:Float
        if let lexicalFamily=lexicalFamilies.first {
            // One explicit family-specific lexical cue plus compatible body
            // context and positive semantic support. Opposite action roots
            // are independently vetoed below.
            guard let match=ranked.first(where:{$0.0.id.family==lexicalFamily}),
                  match.1 >= (language == .simplifiedChinese ? 0.28:0.44) else{return .noMatch}
            (best,score)=match
        }else{
            guard let first=ranked.first else{return .noMatch}
            (best,score)=first
            let competition=ranked.first{$0.0.id.family != best.id.family}?.1 ?? -1
            let support=ranked.dropFirst().first{$0.0.id.family==best.id.family}?.1 ?? -1
            let threshold:Float=language == .simplifiedChinese ? 0.78:0.81
            guard score>=threshold,score-competition>=0.11,support>=0.54 || score>=0.88 else{return .noMatch}
        }
        guard let family=best.id.semanticFamily,let learnedSide=best.id.semanticSide else{return .noMatch}
        let competition=ranked.first{$0.0.id.family != best.id.family}?.1 ?? -1
        let margin=score-competition
        if neighborPolicy == .conservative {
            // Stronger policy: lexical agreement never overrules a competing
            // semantic family, and a weak single-example coincidence abstains.
            let minimum:Float=language == .simplifiedChinese ? 0.53:0.59
            guard score>=minimum,margin>=0.05 else{return .noMatch}
        }
        let conventional=PersonalPhrase.conventional(phrase.canonical,language:language)
        guard conventional.isEmpty || conventional == [family] else{return .noMatch}
        let side:SemanticMotionSide
        if family.hasSide {
            side=phrase.side
            if side == .both && !family.allowsBoth{return .noMatch}
            if side != .unspecified && !best.sideExplicit && side != learnedSide{return .noMatch}
        }else{
            guard phrase.side == .unspecified || phrase.side == .both else{return .noMatch}
            side = .none
        }
        if let count=phrase.count {
            guard count==1 || PersonalMotionID.repeats(family) else{return .noMatch}
            if let old=best.id.repetitions,!best.countExplicit,old != count{return .noMatch}
        }
        // An omitted side or quantity on a novel paraphrase remains a question.
        return .suggestion(PersonalMotionProposal(family:family,side:side,repetitions:phrase.count,
                           askRepetitions:phrase.count==nil && best.id.repetitions != nil,similarity:score,margin:margin,source:.learnedNeighbor))
    }

    /// For the offline calibration report only; no raw vectors leave this API.
    func diagnosticScores(_ text:String,language:NLLanguage)->[(String,Float)]{
        guard case .success(let phrase)=PersonalPhrase.parse(text,language:language),let model=embedding(language),let vector=model.vector(phrase.vectorText) else{return []}
        return records.filter{$0.language==language.rawValue}.map{($0.id.family,PersonalEmbedding.cosine(vector,$0.vector))}.sorted{$0.1>$1.1}
    }

    private func persist(_ updated:[PersonalEntry])->Bool{
        guard let file=file else{return true}
        do {
            let payload=PersonalPayload(schema:2,salt:salt,entries:updated),encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
            let digest=Self.hex(try encoder.encode(payload))
            let data=try encoder.encode(PersonalEnvelope(payload:payload,digest:digest))
            guard data.count<=Self.limitBytes else{return false}
            try Self.write(data,to:file);return true
        }catch{return false}
    }
    private static func decode(_ data:Data)throws->PersonalEnvelope{
        guard data.count<=limitBytes,let raw=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              Set(raw.keys)==Set(["payload","digest"]),let payload=raw["payload"] as? [String:Any],
              Set(payload.keys)==Set(["schema","salt","entries"]),let entries=payload["entries"] as? [[String:Any]],entries.count<=limitEntries else{throw StoreError.invalidFile}
        for e in entries{
            guard Set(e.keys)==Set(["hash","language","revision","vector","lexical","id","sideExplicit","countExplicit"]),let id=e["id"] as? [String:Any],
                  Set(id.keys).isSubset(of:Set(["family","side","repetitions"])),id["family"] != nil,id["side"] != nil else{throw StoreError.invalidFile}
        }
        guard let envelope=try? JSONDecoder().decode(PersonalEnvelope.self,from:data),envelope.payload.schema==2,envelope.payload.salt.count==32 else{throw StoreError.invalidFile}
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        guard hex(try encoder.encode(envelope.payload))==envelope.digest else{throw StoreError.invalidFile}
        var hashes=Set<String>()
        for e in envelope.payload.entries {
            let language=NLLanguage(rawValue:e.language)
            let dimension=language == .simplifiedChinese ? 640:language == .english ? 512:0
            guard e.hash.count==64,e.hash.allSatisfy({"0123456789abcdef".contains($0)}),hashes.insert(e.hash).inserted,
                  dimension>0,e.revision==NLEmbedding.currentSentenceEmbeddingRevision(for:language),e.vector.count==dimension,e.vector.allSatisfy({$0.isFinite}),e.id.valid,
                  e.lexical.count<=24,Set(e.lexical).count==e.lexical.count,e.lexical.allSatisfy({$0.count==64 && $0.allSatisfy{"0123456789abcdef".contains($0)}}),
                  !e.countExplicit || e.id.repetitions != nil else{throw StoreError.invalidFile}
            let norm=sqrt(e.vector.reduce(Float(0)){$0+$1*$1})
            guard (0.98...1.02).contains(norm) else{throw StoreError.invalidFile}
        }
        return envelope
    }

    private static func privateDirectory(_ url:URL,create:Bool)throws{
        if create,mkdir(url.path,0o700) != 0,errno != EEXIST {throw StoreError.io}
        var info=stat()
        guard lstat(url.path,&info)==0,info.st_mode&S_IFMT==S_IFDIR,info.st_uid==geteuid(),info.st_mode&0o777==0o700 else{throw StoreError.unsafePath}
    }
    private static func read(_ url:URL)throws->Data?{
        var info=stat()
        if lstat(url.path,&info) != 0 {if errno==ENOENT{return nil};throw StoreError.io}
        try privateDirectory(url.deletingLastPathComponent(),create:false)
        guard info.st_mode&S_IFMT==S_IFREG,info.st_uid==geteuid(),info.st_mode&0o777==0o600,info.st_size>=0,info.st_size<=limitBytes else{throw StoreError.unsafePath}
        let fd=open(url.path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC);guard fd>=0 else{throw StoreError.unsafePath};defer{close(fd)}
        var opened=stat()
        guard fstat(fd,&opened)==0,opened.st_mode&S_IFMT==S_IFREG,opened.st_uid==geteuid(),opened.st_mode&0o777==0o600,opened.st_size>=0,opened.st_size<=limitBytes else{throw StoreError.unsafePath}
        var output=Data(),buffer=[UInt8](repeating:0,count:8192)
        while true {
            let n=buffer.withUnsafeMutableBytes{Darwin.read(fd,$0.baseAddress,$0.count)}
            if n<0 {if errno==EINTR{continue};throw StoreError.io}
            if n==0 {break}
            guard output.count+n<=limitBytes else{throw StoreError.invalidFile}
            output.append(contentsOf:buffer.prefix(n))
        }
        return output
    }
    private static func write(_ data:Data,to url:URL)throws{
        let parent=url.deletingLastPathComponent()
        try privateDirectory(parent,create:true)
        if let previous=try read(url){_=try decode(previous)} // Do not overwrite corrupt or non-private existing files.
        let temp=parent.appendingPathComponent(".words-"+UUID().uuidString)
        let fd=open(temp.path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else{throw StoreError.io}
        var renamed=false
        defer{close(fd);if !renamed{unlink(temp.path)}}
        let written=data.withUnsafeBytes{bytes -> Bool in
            guard let base=bytes.baseAddress else{return false}
            var offset=0
            while offset<bytes.count{
                let n=Darwin.write(fd,base.advanced(by:offset),bytes.count-offset)
                if n<0 {if errno==EINTR{continue};return false}
                if n==0{return false};offset+=n
            }
            return true
        }
        guard written,fsync(fd)==0,rename(temp.path,url.path)==0 else{throw StoreError.io}
        renamed=true
    }
}

extension PersonalMotionMemory {
    /// Use only single, complete gestures in the wording lesson. A request
    /// for an explicit number of repetitions belongs in the numeric parser.
    static func acceptsExample(_ raw:String,language:NLLanguage,id:PersonalMotionID)->Bool {
        guard let family=id.semanticFamily,let side=id.semanticSide,id.valid,id.repetitions==nil,
              case .success(let p)=PersonalPhrase.parse(raw,language:language),p.count==nil,
              p.side == .unspecified || p.side==side || (p.side == .both && !family.hasSide && side == .none),
              p.group==nil || p.group==family.group else{return false}
        let strong=PersonalPhrase.conventional(p.canonical,language:language)
        return strong.isEmpty || strong==[family]
    }
}
