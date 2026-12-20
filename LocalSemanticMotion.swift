import Foundation
import NaturalLanguage

/// A suggestion is a closed, human-readable motion family. It has no Score,
/// tool, script or execution interface. A caller must display the proposal and
/// obtain an explicit confirmation before passing any command to a motor.
enum SemanticMotionFamily: String, CaseIterable {
    case raiseArm, waveHand, spreadArm, flexElbow, makeFist, openHand, peace, thumbsUp
    case nod, bow, squat, jump, lookSide, tiltHead, blink, smile, wingSpread, wingFold, wingFlap, recline, palmsTogether

    enum Group { case arm, eye, face, wing, body }
    var group: Group {
        switch self {
        case .raiseArm,.waveHand,.spreadArm,.flexElbow,.makeFist,.openHand,.peace,.thumbsUp,.palmsTogether: return .arm
        case .blink:return .eye
        case .nod,.lookSide,.tiltHead,.smile:return .face
        case .wingSpread,.wingFold,.wingFlap:return .wing
        default:return .body
        }
    }
    var hasSide: Bool {
        switch self {
        case .raiseArm,.waveHand,.spreadArm,.flexElbow,.makeFist,.openHand,.peace,.thumbsUp,.lookSide,.tiltHead,.blink,.wingSpread,.wingFold,.wingFlap:return true
        default:return false
        }
    }
    var allowsBoth: Bool { hasSide && self != .lookSide && self != .tiltHead }

    var chinese:String {
        switch self {
        case .raiseArm:return "举手";case .waveHand:return "挥手";case .spreadArm:return "侧平举手臂";case .flexElbow:return "屈肘"
        case .makeFist:return "握拳";case .openHand:return "张开手掌";case .peace:return "比耶";case .thumbsUp:return "竖拇指"
        case .nod:return "点头";case .bow:return "鞠躬";case .squat:return "下蹲";case .jump:return "跳跃"
        case .lookSide:return "转头看";case .tiltHead:return "歪头";case .blink:return "眨眼";case .smile:return "微笑"
        case .wingSpread:return "展开翅膀";case .wingFold:return "收起翅膀";case .wingFlap:return "扇动翅膀"
        case .recline:return "平躺";case .palmsTogether:return "双掌合拢"
        }
    }
    var english:String {
        switch self {
        case .raiseArm:return "raise an arm";case .waveHand:return "wave a hand";case .spreadArm:return "extend an arm sideways";case .flexElbow:return "bend an elbow"
        case .makeFist:return "make a fist";case .openHand:return "open a hand";case .peace:return "make a peace sign";case .thumbsUp:return "give a thumbs-up"
        case .nod:return "nod";case .bow:return "bow";case .squat:return "squat";case .jump:return "jump"
        case .lookSide:return "look to one side";case .tiltHead:return "tilt your head";case .blink:return "blink";case .smile:return "smile"
        case .wingSpread:return "spread wings";case .wingFold:return "fold wings";case .wingFlap:return "flap wings"
        case .recline:return "lie down";case .palmsTogether:return "bring palms together"
        }
    }
}

enum SemanticMotionSide: String, Equatable {
    case none, unspecified, left, right, both
    var chinese:String {switch self{case .left:return "左侧";case .right:return "右侧";case .both:return "双侧";case .unspecified:return "侧别待确认";case .none:return ""}}
    var english:String {switch self{case .left:return "left";case .right:return "right";case .both:return "both";case .unspecified:return "which side?";case .none:return ""}}
}

struct SemanticMotionCandidate {
    let family: SemanticMotionFamily
    let side: SemanticMotionSide
    let similarity: Float // cosine, not an estimated probability
    func confirmation(language:NLLanguage)->String {
        let name=language == .simplifiedChinese ? family.chinese:family.english
        let orientation=language == .simplifiedChinese ? side.chinese:side.english
        if language == .simplifiedChinese {return orientation.isEmpty ? "你是要我\(name)吗？":"你是要我\(name)（\(orientation)）吗？"}
        return orientation.isEmpty ? "Did you mean \(name)?":"Did you mean \(name) (\(orientation))?"
    }
}

enum SemanticMotionResponse {
    case blocked(String)
    case noMatch
    case suggestions([SemanticMotionCandidate])
}

/// Deliberately small paraphrase bank. Laterality is removed before embedding
/// and recovered from explicit text, because embedding proximity does not
/// reliably distinguish left from right or a command from its negation.
private let semanticAnchors:[SemanticMotionFamily:([String],[String])] = [
    .raiseArm:(["抬起手臂","举手到头顶","把胳膊举到空中","向上抬手"],["raise your arm","lift your hand above your head","hold your arm up","reach your arm upward"]),
    .waveHand:(["挥手打招呼","摆动手向我问好","招招手说再见","挥动手掌告别"],["wave your hand hello","wave goodbye","greet me by waving a hand","move your hand in a friendly wave"]),
    .spreadArm:(["手臂向外伸展","侧平举双臂","把胳膊向两侧打开","水平伸展手臂"],["spread your arms to the sides","extend your arm sideways","stretch your arms out horizontally","hold your arms out to the side"]),
    .flexElbow:(["弯曲肘关节","屈肘弯起前臂","把小臂向上弯","弯起手肘"],["bend your elbow","flex the elbow joint","curl the forearm upward","fold your arm at the elbow"]),
    .makeFist:(["握紧拳头","把手指攥成拳","手握成拳","弯曲五指握拳"],["make a fist","clench your hand","curl your fingers into a fist","squeeze your hand shut"]),
    .openHand:(["张开手掌","摊开五指","伸直手指打开手","松开拳头"],["open your hand","spread your fingers","unclench the fist","extend all fingers and open your palm"]),
    .peace:(["比个耶","做剪刀手","用食指中指比胜利手势","举起V字手势"],["make a peace sign","show a victory V gesture","hold up two fingers in a V","make the two-finger victory sign"]),
    .thumbsUp:(["竖起大拇指","比一个赞","大拇指向上竖","做点赞手势"],["give a thumbs up","raise your thumb","make an approval sign with your thumb","point your thumb upward"]),
    .nod:(["点点头","上下点头表示同意","轻轻点一下头","做个颔首动作"],["nod your head","give a nod of agreement","move your head up and down","nod once"]),
    .bow:(["鞠个躬","弯腰向我行礼","上半身向前弯曲行礼","低身鞠躬"],["bow to me","bend forward at the waist to greet me","give a respectful bow","incline your torso forward in a bow"]),
    .squat:(["蹲下","弯膝下蹲","降低身体重心蹲一蹲","蹲成低姿势"],["squat down","crouch by bending your knees","lower yourself into a squat","sink into a crouch"]),
    .jump:(["向上跳起来","原地跳一下","双脚离地跳跃","蹦跳一次"],["jump up","hop in place","leap into the air","spring off the ground"]),
    .lookSide:(["转头朝一侧看","把目光移向一边","朝旁边看过去","转过头看另一边"],["turn your head to look to the side","look over toward one side","direct your gaze to the side","turn to look sideways"]),
    .tiltHead:(["歪一下头","把头侧倾","头向肩膀偏一点","侧着脑袋"],["tilt your head to the side","cock your head toward your shoulder","angle your head sideways","lean your head to one side"]),
    .blink:(["眨一下眼","短暂闭上眼睛","单眼眨动","眨眨眼皮"],["blink your eyes","wink with one eye","briefly close your eye","blink once"]),
    .smile:(["笑一笑","露出微笑","嘴角上扬笑一下","做个笑脸"],["smile at me","give a cheerful grin","turn the corners of your mouth up","make a smiling face"]),
    .wingSpread:(["展开翅膀","张开羽翼","把翅膀向外舒展","伸展双翼"],["spread your wings","open your wings wide","unfold your wings","stretch the wings outward"]),
    .wingFold:(["收起翅膀","把羽翼折叠起来","收拢双翼","合拢翅膀"],["fold your wings","close the wings","tuck your wings in","retract the wings against your body"]),
    .wingFlap:(["扇动翅膀","拍打羽翼","振翅几下","扑动双翼"],["flap your wings","beat your wings","flutter your wings","move your wings up and down"]),
    .recline:(["躺下来","身体平躺仰卧","倒下平躺","仰面躺着"],["lie down","recline on your back","lie flat facing upward","lower your whole body onto your back"]),
    .palmsTogether:(["双手合十","双掌在胸前并拢","让两只手掌合在一起","双手掌相对合拢"],["put your palms together","bring both hands together in front of your chest","press your palms against each other","join your hands in prayer"])
]

// Independent action concepts provide coarse eligibility, not a new complete
// command grammar. Several concepts can compete; sentence vectors rank them.
// No family evidence and no movement/body context means we abstain.
private let semanticConcepts:[SemanticMotionFamily:(String,String)] = [
    .raiseArm:(#"(?:抬|举|扬|上举|高举).*(?:手|臂|胳膊)|(?:手|臂|胳膊).*(?:抬|举|升高|扬起|天花板|屋顶|天空)|过头|头顶上方"#,#"\b(?:raise|lift|hoist|send|reach|skyward|upward|overhead)\b.*\b(?:arm|hand)s?\b|\b(?:arm|hand)s?\b.*\b(?:up|above|overhead|skyward|upward|ceiling)\b"#),
    .waveHand:(#"挥手|挥动.*手|手.*挥|招手|招呼|问好|告别|摆手|摇.*手|手.*摇|再见|致意"#,#"\b(?:wave|waggle|farewell|goodbye|hello|greet|greeting)\b|\b(?:swing|rock|shake)\b.*\bhands?\b.*\b(?:hi|hello|back\s+and\s+forth)\b"#),
    .spreadArm:(#"侧平举|两旁|两侧|横向|水平|向外|外展|(?:伸展|展开|伸出|张开).*(?:双臂|手臂|胳膊)|(?:双臂|手臂|胳膊).*(?:展开|伸展|向外)|一条线|平展"#,#"\b(?:sideways|outward|horizontal|lateral|t\s+shape|arms?\s+wide|to\s+the\s+sides?|outstretched)\b|\b(?:spread|stretch|extend)\b.*\barms?\b"#),
    .flexElbow:(#"肘|屈臂|弯.*(?:臂|胳膊)|(?:臂|胳膊).*(?:弯|屈)|弯角|折.*前臂"#,#"\belbows?\b|\b(?:bend|flex|curl|fold)\b.*\b(?:arm|forearm)s?\b"#),
    .makeFist:(#"拳|攥|握紧|握成|紧团|收紧五指|手指.*团"#,#"\b(?:fist|fists|clench|ball|knuckles|squeeze)\b"#),
    .openHand:(#"摊|张开.*(?:手|掌|指)|(?:手掌|手指|五指).*(?:张开|伸直|分开)|打开.*(?:掌|指)|松开.*拳|伸直.*指"#,#"\b(?:open|unclench|uncurl|release|fan\s+out|spread|extend|straighten)\b.*\b(?:hand|palm|finger)s?\b"#),
    .peace:(#"比耶|剪刀手|胜利|v形|v字|v手势|食指.*中指|中指.*食指|两根手指"#,#"\b(?:peace|victory|v\s+(?:sign|shape|gesture)|v\s+with|two\s+fingers|index\s+and\s+middle)\b"#),
    .thumbsUp:(#"大拇|拇指.*(?:上|竖)|点赞|比.*赞|竖.*拇指"#,#"\b(?:thumbs?[- ]?up|thumb\s+up|approval\s+gesture|approval\s+sign|thumb.*upward|raise.*thumb|approval.*thumb)\b"#),
    .nod:(#"点头|颔首|头.*上下|表示同意|表示赞同"#,#"\b(?:nod|agreement|affirmative|dip\s+your\s+head|head.*(?:saying\s+yes|agree))\b"#),
    .bow:(#"鞠躬|弯腰|俯身|行礼|弯腰礼"#,#"\b(?:bow|waist|formal\s+greeting|incline.*(?:body|torso)|bend\s+forward)\b"#),
    .squat:(#"蹲|降低重心|压低.*(?:身|躯)|弯膝.*(?:低|下)"#,#"\b(?:squat|crouch|low\s+sitting|sink\s+into|lower.*knees|bend.*knees.*(?:ground|low|down)|lower.*hips)\b"#),
    .jump:(#"跳|蹦|跃|弹起"#,#"\b(?:jump|hop|leap|bounce|spring\s+upward|push\s+off\s+the\s+ground)\b"#),
    .lookSide:(#"看向|看过|目光|眼神|视线|转头|朝.*看|向.*看|望向"#,#"\b(?:gaze|glance|peek|peer|look|turn\s+(?:your\s+)?head)\b"#),
    .tiltHead:(#"歪|偏.*头|头.*偏|倾.*头|头.*倾|脑袋.*(?:偏|斜)|头.*靠.*肩"#,#"\b(?:tilt|cock|angle|lean)\b.*\bhead\b|\bhead\b.*\b(?:tilt|sideways|toward.*shoulder)\b"#),
    .blink:(#"眨|闭眼|闭.*眼|眼.*闭|眼皮"#,#"\b(?:blink|wink|shut|close)\b.*\b(?:eyes?|eyelids?)\b|\b(?:eyes?|eyelids?)\b.*\b(?:shut|close)\b|\b(?:blink|wink)\b"#),
    .smile:(#"笑|嘴角"#,#"\b(?:smile|grin|corners\s+of\s+your\s+mouth|cheerful\s+expression|curve.*lips|lips.*corner)\b"#),
    .wingSpread:(#"(?:翅|翼).*(?:展|张|打开|伸)|(?:展|张|打开|伸|舒).*(?:翅|翼)"#,#"\b(?:spread|unfold|unfurl|open|expand|extend|stretch)\b.*\bwings?\b|\bwings?\b.*\b(?:spread|open|wide)\b"#),
    .wingFold:(#"(?:翅|翼).*(?:收|拢|合|折|贴)|(?:收|拢|合|折|贴).*(?:翅|翼)"#,#"\b(?:fold|tuck|retract|close)\b.*\bwings?\b|\bwings?\b.*\b(?:fold|tuck|back)\b"#),
    .wingFlap:(#"(?:翅|翼).*(?:扇|振|拍|扑)|(?:扇|振|拍|扑).*(?:翅|翼)"#,#"\b(?:flap|beat|flutter|fan|pump)\b.*\bwings?\b|\bwings?\b.*\b(?:flap|beat|flutter)\b"#),
    .recline:(#"躺|仰卧|仰面|放平|平卧|躺平"#,#"\b(?:lie\s+down|lie\s+flat|recline|lay\s+down|on\s+your\s+back)\b"#),
    .palmsTogether:(#"合十|合拢.*(?:掌|双手)|(?:掌|双手).*(?:合拢|并拢|靠拢|合在一起|贴|相对|面对|对在一起)|胸前.*(?:合|拢)"#,#"\b(?:palms?|hands?)\b.*\b(?:together|against\s+each\s+other|in\s+prayer)\b|\b(?:join|press)\b.*\bpalms?\b"#)
]

private struct SemanticGate {
    let text:String
    let side:SemanticMotionSide
    let groups:Set<SemanticMotionFamily.Group>?
    let evidence:Set<SemanticMotionFamily>

    /// NaturalLanguage lexical class admits an unfamiliar imperative verb
    /// only when the sentence also has explicit motion/body context. A POS
    /// tag alone cannot authorize an action or bypass negation/question gates.
    static func imperativeVerb(_ text:String)->Bool {
        let tagger=NLTagger(tagSchemes:[.lexicalClass]);tagger.string=text
        tagger.setLanguage(.english,range:text.startIndex..<text.endIndex)
        var verb=false
        tagger.enumerateTags(in:text.startIndex..<text.endIndex,unit:.word,scheme:.lexicalClass,options:[.omitWhitespace,.omitPunctuation]) { tag,range in
            let word=String(text[range])
            if tag == .adverb || ["please","kindly","now"].contains(word){return true}
            verb=(tag == .verb);return false
        }
        return verb
    }

    static func inspect(_ raw:String,language:NLLanguage)->Result<SemanticGate,GateError> {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard !text.isEmpty, text.count<=100, text.utf8.count<=360,
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }),
              !text.contains("@"),!text.contains("`"),!text.contains("://"),!text.contains("/") else{return .failure(.invalid)}
        func has(_ pattern:String)->Bool {text.range(of:pattern,options:.regularExpression) != nil}
        let zh=language == .simplifiedChinese
        let veto = zh ? #"[?？“”「」]|不|无需|无须|(?<!告|分|特)别|没|未|禁止|取消|停止|停下|勿|怎么|如何|为什么|为何|什么|是否|是不是|能不能|能否|可否|会不会|有何|吗$|意思|解释|翻译|例子|刚才|他说|她说|那个人|某人|别人|正在|看起来|似乎|好像|(?:手|臂).*(?:握着|拿着|捧着)|我(?:的|在|刚|已经|有|能|会)|疼|痛|受伤|骨折|疾病|麻木|文件|代码|搜索|网页|电脑|窗口|软件|应用|图标|屏幕|鼠标|键盘|音量|扬声器|按钮|设置|桌面|打开.*(?:图片|相机|麦克风)|删除|下载|上传|运行|命令|工具|照片|图片|画一|画个|左还是右|右还是左|左或右|右或左|任意一侧|随便哪|分别|不同动作|各做|然后|接着|再.*(?:左|右)|一边.*一边"# : #"[?\"“”]|\b(?:not|never|no|don['’]?t|cannot|can['’]?t|won['’]?t|mustn['’]?t|shouldn['’]?t|without|avoid|instead|except|refrain|cancel|stop|why|how|what|which|who|whose|whether|explain|translate|example|describe|file|code|search|browser|window|software|application|screen|icon|cursor|mouse|keyboard|volume|speaker|button|settings|desktop|download|upload|delete|run|command|tool|picture|photo|drawing|pain|hurt|injury|injured|broken|sore|stiff|numb|disease|ache|person|someone|somebody|people|i|my|his|her|their)\b|^(?:he|she|they)\b|\b(?:can|could|would|will|should|do|does|is|are)\s+(?:you|your)\b|\bleft\s+or\s+right\b|\bright\s+or\s+left\b|\beither\b|\b(?:then|afterwards|while)\b|^(?:your|the|a|an|this|that|these|those)\b.*\b(?:is|are|was|were|looks?|seems?|appears?|feels?|has|have)\b"#
        guard !has(veto) else{return .failure(.conversation)}
        // Imperative evidence is intentionally broad but still motion-specific.
        // This prevents an unrelated sentence from getting a nearest-neighbor
        // answer merely because every embedding has a nearest anchor.
        let intent=zh ? #"抬|举|伸|展开|舒展|挥|招呼|摆动|拍打|扇|振|折|收|攥|握|松|摊|张|屈|弯|比|竖|点头|颔首|行礼|鞠躬|蹲|压低|跳|蹦|歪|偏|侧倾|转向|看|眨|闭|笑|扬|躺|仰卧|放平|合拢|合十|做|把|让"# : #"\b(?:raise|lift|hoist|send|reach|wave|waggle|greet|give|spread|stretch|extend|form|bend|fold|curl|flex|clench|ball|squeeze|open|unclench|fan|make|show|hold|dip|nod|bow|incline|crouch|squat|sink|spring|jump|hop|leap|cast|turn|look|direct|cock|tilt|lean|blink|wink|shut|close|smile|grin|open|unfurl|unfold|retract|tuck|beat|flap|flutter|lie|recline|press|join|bring|put)\b"#
        let evidence=Set(semanticConcepts.compactMap{family,patterns in has(zh ? patterns.0:patterns.1) ? family:nil })
        let laterality=text.replacingOccurrences(of:zh ? #"(?:\d+|[一二两三四五六七八九十几])(?:秒|次|下|分钟|米|度|步)?左右"# : #"\bright(?:\s+|-)(?:now|away|then)\b"#,with:"",options:.regularExpression)
        func sideHas(_ pattern:String)->Bool {laterality.range(of:pattern,options:.regularExpression) != nil}
        let left=sideHas(zh ? "左" : #"\bleft\b"#)
        let right=sideHas(zh ? "右" : #"\bright\b"#)
        let explicitBoth=sideHas(zh ? #"双|两(?:只|根|条|边|侧|手|臂|翼|眼)|左右(?:两边|两侧|手|眼|翼)?"# : #"\bboth\b|\b(?:left\s+and\s+right|right\s+and\s+left)\b"#)
        if left && right && !explicitBoth {return .failure(.ambiguousSide)}
        if explicitBoth && (left != right) && !has(zh ? #"左右|两侧|两边"# : #"\b(?:left\s+and\s+right|right\s+and\s+left)\b"#) {return .failure(.ambiguousSide)}
        let side:SemanticMotionSide=explicitBoth ? .both:left ? .left:right ? .right:.unspecified
        let wing=has(zh ? #"翅|翼"# : #"\bwings?\b"#)
        let eye=has(zh ? #"眼(?:睛|皮)?"# : #"\b(?:eyes?|eyelids?|wink|blink)\b"#)
        let hand=has(zh ? #"手|臂|胳膊|肘|拇指|五指|手指|掌|拳"# : #"\b(?:hands?|arms?|elbows?|fingers?|thumbs?|palms?|fists?|forearms?|biceps)\b"#)
        let head=has(zh ? #"头|脑袋|颔首|目光|眼神|视线|嘴角|笑"# : #"\b(?:head|gaze|mouth|lips?|nod|smile|grin)\b"#)
        let body=has(zh ? #"身体|躯干|身躯|上身|腰|腿|膝|脚|臀"# : #"\b(?:body|torso|waist|knees?|legs?|feet|foot|hips?)\b"#)
        if (wing && (hand || eye)) || (eye && hand) {return .failure(.ambiguousSide)}
        var groups:Set<SemanticMotionFamily.Group>?=nil
        if wing {groups=[.wing]}
        else if eye && !head {groups=[.eye]}
        else if hand {groups=[.arm]}
        else if head {groups=[.face,.eye]}
        else if body {groups=[.body]}
        guard groups != nil || !evidence.isEmpty else {return .failure(.noActionEvidence)}
        guard has(intent) || !evidence.isEmpty || (!zh && groups != nil && imperativeVerb(text)) else{return .failure(.noActionEvidence)}
        // Explicit laterality is retained in the candidate, not entrusted to
        // the embedding. Remove side tokens from the query only.
        let sidePattern=zh ? #"左右|左(?:边|侧)?|右(?:边|侧)?|双|两(?:只|边|侧)?"# : #"\b(?:both|left|right)\b"#
        let normalized=text.replacingOccurrences(of:sidePattern,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression).trimmingCharacters(in:.whitespaces)
        guard !normalized.isEmpty else{return .failure(.invalid)}
        return .success(SemanticGate(text:normalized,side:side,groups:groups,evidence:evidence))
    }
    enum GateError:Error {case invalid,conversation,noActionEvidence,ambiguousSide}
}

/// Serial-queue-owned local embedding index. No downloads, networking, audio,
/// camera or execution paths. Anchors are prepared once per language.
final class LocalSemanticMotion {
    let language:NLLanguage
    private let model:NLEmbedding
    private var anchors:[SemanticMotionFamily:[[Float]]]=[:]
    private var centeredAnchors:[SemanticMotionFamily:[[Float]]]=[:]
    private var mean:[Float]=[]
    let modelLoadMs:Double
    let anchorLoadMs:Double
    let anchorCount:Int

    init?(_ language:NLLanguage){
        guard language == .simplifiedChinese || language == .english else{return nil}
        let load=ProcessInfo.processInfo.systemUptime
        guard let model=NLEmbedding.sentenceEmbedding(for:language) else{return nil}
        modelLoadMs=(ProcessInfo.processInfo.systemUptime-load)*1000
        self.language=language;self.model=model
        let start=ProcessInfo.processInfo.systemUptime
        var count=0
        for family in SemanticMotionFamily.allCases {
            guard let phrases=semanticAnchors[family] else {continue}
            let words=language == .simplifiedChinese ? phrases.0:phrases.1
            let vectors=words.compactMap{Self.normalized(model.vector(for:$0))}
            if !vectors.isEmpty {anchors[family]=vectors;count+=vectors.count}
        }
        // The Chinese model has a strong common embedding direction. Centering
        // the index reduces that shared component without retraining a model.
        if language == .simplifiedChinese, count>0 {
            mean=[Float](repeating:0,count:model.dimension)
            for bank in anchors.values {for vector in bank {
                for index in vector.indices {mean[index]+=vector[index]/Float(count)}
            }}
            let center=mean
            for (family,bank) in anchors {centeredAnchors[family]=bank.compactMap{Self.centered($0,mean:center)}}
        }
        anchorLoadMs=(ProcessInfo.processInfo.systemUptime-start)*1000;anchorCount=count
        guard count>0 else{return nil}
    }

    private static func normalized(_ vector:[Double]?)->[Float]? {
        guard let vector=vector,!vector.isEmpty else{return nil}
        let length=sqrt(vector.reduce(0){$0+$1*$1})
        guard length.isFinite,length>0.000001 else{return nil}
        return vector.map{Float($0/length)}
    }
    private static func cosine(_ a:[Float],_ b:[Float])->Float {
        guard a.count==b.count else{return -1}
        return a.withUnsafeBufferPointer{a in b.withUnsafeBufferPointer{b in
            var sum:Float=0
            for i in 0..<a.count {sum+=a[i]*b[i]}
            return sum
        }}
    }
    private static func centered(_ vector:[Float],mean:[Float])->[Float]? {
        guard mean.count==vector.count else{return nil}
        let delta=zip(vector,mean).map(-)
        let length=sqrt(delta.reduce(Float(0)){$0+$1*$1})
        guard length>0.000001 else{return nil}
        return delta.map{$0/length}
    }
    private struct Ranked {
        let candidate:SemanticMotionCandidate
        let score:Float
        let evidence:Bool
    }
    private func rank(_ gate:SemanticGate)->[Ranked] {
        guard let vector=Self.normalized(model.vector(for:gate.text)) else{return []}
        let residual=Self.centered(vector,mean:mean)
        let eligibleEvidence=gate.evidence.filter{family in gate.groups?.contains(family.group) ?? true}
        return anchors.compactMap{family,bank -> Ranked? in
            if let groups=gate.groups,!groups.contains(family.group){return nil}
            if !eligibleEvidence.isEmpty && !eligibleEvidence.contains(family){return nil}
            if !family.hasSide && gate.side != .unspecified && !(gate.side == .both && (family == .palmsTogether || family.group == .body)){return nil}
            if gate.side == .both && family.hasSide && !family.allowsBoth {return nil}
            let side:SemanticMotionSide=family.hasSide ? gate.side:.none
            guard let score=bank.map({Self.cosine(vector,$0)}).max() else{return nil}
            let adjusted:Float
            if let residual=residual,let bank=centeredAnchors[family],let relative=bank.map({Self.cosine(residual,$0)}).max() {
                adjusted=0.75*relative+0.25*score
            }else{adjusted=score}
            return Ranked(candidate:SemanticMotionCandidate(family:family,side:side,similarity:score),score:adjusted,evidence:eligibleEvidence.contains(family))
        }.sorted{$0.score>$1.score}
    }
    func ranked(for text:String)->[SemanticMotionCandidate] {
        guard case .success(let gate)=SemanticGate.inspect(text,language:language) else{return []}
        return rank(gate).map(\.candidate)
    }
    func suggest(_ text:String)->SemanticMotionResponse {
        guard text.utf8.count<=360 else{return .blocked("invalid")}
        if let reason=ClarificationSafetyGate.rejectReason(text,language:language) {
            return .blocked("clarification/"+reason)
        }
        let gate:SemanticGate
        switch SemanticGate.inspect(text,language:language) {
        case .failure(let reason):return .blocked(String(describing:reason))
        case .success(let valid):gate=valid
        }
        let ranked=rank(gate)
        func eligible(_ item:Ranked)->Bool {
            if item.evidence{return item.candidate.similarity>=0.42}
            if language == .simplifiedChinese{return item.candidate.similarity>=0.92 && item.score>=0.30}
            return item.candidate.similarity>=0.60
        }
        guard let first=ranked.first,eligible(first) else{return .noMatch}
        if ranked.count>=2,first.score-ranked[1].score<0.075,eligible(ranked[1]) {
            return .suggestions(Array(ranked.prefix(2)).map(\.candidate))
        }
        return .suggestions([first.candidate])
    }
}
