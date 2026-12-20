import Foundation
import NaturalLanguage

/// A hypothesis is never a raw input string or an LLM program. Only actions
/// labelled in the UI can be confirmed, and only during this exchange.
struct MotionOption {
    enum Source {
        case semantic(SemanticMotionFamily)
        case named(String,String,String)
    }
    let source:Source, side:SemanticMotionSide
    init(_ candidate:SemanticMotionCandidate){
        source = .semantic(candidate.family)
        side=candidate.family.hasSide && candidate.side == .none ? .unspecified:candidate.side
    }
    init?(local cue:String,zh:String,en:String){
        guard !cue.hasPrefix("@"),let check=Cue(cue),!check.stop,check.score != nil else{return nil}
        source = .named(zh,en,check.code);side = .none
    }
    func title(_ english:Bool)->String{
        switch source{
        case .named(let zh,let en,_):return english ? en:zh
        case .semantic(let family):
            let motion=english ? family.english:family.chinese
            guard side != .none && side != .unspecified else{return motion}
            return english ? "\(motion) (\(side.english))":"\(motion)（\(side.chinese)）"
        }
    }
    var explicitSide:SemanticMotionSide?{
        if case .named(let zh,_,_)=source {
            let s=zh.lowercased()
            if s.contains("双") || s.contains("both ") {return .both}
            let l=s.contains("左") || s.contains("left "),r=s.contains("右") || s.contains("right ")
            if l != r {return l ? .left:.right}
        }
        return nil
    }
    var both:Bool{
        if case .semantic(let family)=source {return family.allowsBoth}
        return false
    }
    func program(_ proposed:SemanticMotionSide?=nil)->String?{
        if let proposed,side != .unspecified && proposed != side{return nil}
        let chosen=proposed ?? side
        guard chosen != .unspecified,chosen != .both || both else{return nil}
        switch source{
        case .named(_,_,let code):return code
        case .semantic(let family):
            guard family.hasSide == (chosen != .none) else{return nil}
            let p=chosen == .left ? "左":chosen == .right ? "右":"双"
            let s:String
            switch family{
            case .raiseArm:s="举"+p+"手"
            case .waveHand:s="挥"+p+"手"
            case .spreadArm:s=p+"臂侧平举"
            case .flexElbow:s="弯曲"+p+"肘"
            case .makeFist:s=p+"手握拳"
            case .openHand:s="张开"+p+"手"
            case .peace:s=p+"手比耶"
            case .thumbsUp:s=p+"手竖拇指"
            case .nod:s="点头"
            case .bow:s="鞠躬"
            case .squat:s="下蹲"
            case .jump:s="跳一下"
            case .lookSide:s="向"+p+"看"
            case .tiltHead:s="头向"+p+"歪"
            case .blink:s="眨"+p+"眼"
            case .smile:s="微笑"
            case .wingSpread:s="展开"+p+"翼"
            case .wingFold:s="收起"+p+"翼"
            case .wingFlap:s="扇动"+p+"翼"
            case .recline:s="平躺"
            case .palmsTogether:s="双手合十"
            }
            guard let cue=Cue(s),!cue.stop,cue.score != nil else{return nil}
            return cue.code
        }
    }
}

final class MotionChoices {
    enum Reply {
        case ask(String)
        case perform(String,String)
        case dismiss(String)
    }
    enum Decision:Equatable {
        case yes,no,number(Int),side(SemanticMotionSide)
    }
    private var options=[MotionOption]()
    private var memory:PersonalMotionMemory?
    private var example:String?
    private var exactLookup:PersonalMotionMemory.ExactLookup?
    private(set) var indexReady=false
    func familiar(_ raw:String,english:Bool)->PersonalMotionID?{
        guard !saving else{return nil}
        return exactLookup?(raw,english ? .english:.simplifiedChinese)
    }
    func recall(_ id:PersonalMotionID,raw:String,english:Bool,revision:Int)->String?{
        guard familiar(raw,english:english)==id,let family=id.semanticFamily,let side=id.semanticSide else{return nil}
        let option=MotionOption(SemanticMotionCandidate(family:family,side:side,similarity:1))
        guard option.program() != nil else{return nil}
        teaching=nil
        let answer=offer([option],english:english,revision:revision,example:raw)
        return (english ? "I remember that wording. ":"我记得这句。")+answer
    }
    private(set) var teaching:PhraseExample?
    private(set) var storedResult:PersonalMotionWrite?
    private var editToken:UInt64=0
    private(set) var saving=false
    init(file:URL?=nil){
        indexQueue.async{[weak self] in
            if let file {
                let base=file.deletingLastPathComponent().deletingLastPathComponent()
                try? FileManager.default.createDirectory(at:base,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            }
            guard let self else{return}
            self.memory=try? PersonalMotionMemory(file:file)
            let frozen=self.memory?.exactLookup()
            DispatchQueue.main.async{ [weak self] in self?.exactLookup=frozen;self?.indexReady=true }
        }
    }
    func resetTeaching(){
        editToken &+= 1;saving=false;storedResult=nil;teaching=nil;cancel()
    }
    func edit(_ change:PhraseExample.Edit,consent:String,revision:Int,
              receive:@escaping(PersonalMotionWrite)->Void){
        let item=teaching
        if change != .clear && (item==nil || item?.revision != revision || (item?.deadline ?? -1)<ProcessInfo.processInfo.systemUptime) {
            receive(.notFound);return
        }
        editToken &+= 1;let ticket=editToken
        saving=true;storedResult=nil
        indexQueue.async{ [weak self] in
            guard let self else{return}
            let value:PersonalMotionWrite
            if let store=self.memory {
                if change == .clear {value=store.forgetAll(consent:consent)}
                else if let item {
                    switch change{
                    case .save,.correction:value=store.remember(item.words,language:item.language,confirmed:item.id,consent:consent)
                    case .forget:value=store.forget(item.words,language:item.language,consent:consent)
                    case .clear:value = .notFound
                    }
                }else{value = .notFound}
            }else{value = .storageFailure}
            let frozen=self.memory?.exactLookup()
            DispatchQueue.main.async{
                self.exactLookup=frozen
                guard ticket==self.editToken else{return}
                self.saving=false;self.storedResult=value
                if value == .forgotten {self.teaching=nil}
                receive(value)
            }
        }
    }
    func declared(_ pair:(phrase:String,cue:String),english:Bool,revision:Int)->String{
        cancel();teaching=nil
        guard !pair.phrase.isEmpty,!pair.cue.isEmpty,!pair.cue.hasPrefix("@"),let code=Cue(pair.cue)?.code,
              let choice=PhraseExample.canonical(code),let id=PhraseExample.binding(choice,nil),
              PersonalMotionMemory.acceptsExample(pair.phrase,language:english ? .english:.simplifiedChinese,id:id) else{
            return PhraseExample.prompt(english)
        }
        return offer([choice],english:english,revision:revision,example:pair.phrase)
    }
    private var expires:TimeInterval=0
    private var english=false
    private var rev=0,serial:UInt64=0
    private(set) var loading=false
    private let indexQueue=DispatchQueue(label:"local.xingya.embeddings",qos:.userInitiated)
    private var chineseModel:LocalSemanticMotion?,englishModel:LocalSemanticMotion?
    var active:Bool { loading || (!options.isEmpty && ProcessInfo.processInfo.systemUptime<=expires) }
    var waiting:Bool { active && !loading }
    func cancel(){
        options=[];expires=0;example=nil;serial &+= 1;loading=false
    }
    static func query(_ raw:String)->String?{
        let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        let lower=trimmed.lowercased()
        for token in ["猜动作","猜个动作","guess a move","guess the move"] where lower.hasPrefix(token){
            let suffix=trimmed.dropFirst(token.count)
            if token.first?.isASCII==true,let start=suffix.first,start.isLetter{return nil}
            return String(suffix).trimmingCharacters(in:CharacterSet(charactersIn:"，、,。:： ").union(.whitespacesAndNewlines))
        }
        return nil
    }
    func preheat(english:Bool){
        indexQueue.async { [weak self] in _=self?.index(english) }
    }
    private func index(_ useEnglish:Bool)->LocalSemanticMotion? {
        if useEnglish {
            if englishModel==nil {englishModel=LocalSemanticMotion(.english)}
            return englishModel
        }
        if chineseModel==nil {chineseModel=LocalSemanticMotion(.simplifiedChinese)}
        return chineseModel
    }
    func suggest(_ text:String,english:Bool,revision:Int,receive:@escaping (String)->Void){
        cancel()
        guard !text.isEmpty,text.count<=104 else{
            receive(english ? "Try “Guess a move, hoist your left hand above your forehead.”":"试试说「猜动作，左边胳膊往屋顶方向伸过去」。");return
        }
        teaching=nil;loading=true;let ticket=serial
        indexQueue.async{ [weak self] in
            guard let self else{return}
            let result=self.index(english)?.suggest(text)
            let personal=self.memory?.suggest(text,language:english ? .english:.simplifiedChinese,explicitMotionRequest:true,baseline:result)
            DispatchQueue.main.async{
                guard self.serial==ticket else{return}
                self.loading=false
                guard let result else{
                    receive(english ? "The local language model is unavailable.":"本机没有这个语言的句向量模型。");return
                }
                if case .suggestion(let remembered)?=personal {
                    guard remembered.repetitions==nil,!remembered.askRepetitions else{
                        receive(english ? "Please specify the exact gesture and number of repetitions.":"请直接说明具体动作和次数。");return
                    }
                    let option=MotionOption(remembered.semanticCandidate)
                    if option.side == .unspecified || option.program() != nil {
                        let lead=remembered.source == .rememberedExact ? (english ? "I remember that wording. ":"我记得这句。"):(english ? "That reminds me of a phrase you taught me. ":"这和你教过我的说法有点像。")
                        receive(lead+self.offer([option],english:english,revision:revision,example:text));return
                    }
                }
                if case .suggestions(let items)=result {
                    var shortlist=[MotionOption]()
                    for candidate in items {
                        let item=MotionOption(candidate)
                        if item.side == .unspecified {
                            if item.program(.left) != nil && item.program(.right) != nil {shortlist.append(item)}
                        }else if item.program() != nil {shortlist.append(item)}
                    }
                    if !shortlist.isEmpty {
                        receive(self.offer(shortlist,english:english,revision:revision,example:text));return
                    }
                }
                receive(english ? "I couldn't match that to one clear gesture. Try a short description.":"我还没听出明确的动作。可以换句短一点的说法。")
            }
        }
    }
    @discardableResult func offer(_ list:[MotionOption],english:Bool,revision:Int,time:TimeInterval=ProcessInfo.processInfo.systemUptime,example:String?=nil)->String{
        cancel();self.english=english;rev=revision;expires=time+36;options=Array(list.prefix(2))
        self.example=example
        let ticket=serial
        if example != nil {
            DispatchQueue.main.asyncAfter(deadline:.now()+36){[weak self] in
                if self?.serial==ticket {self?.cancel()}
            }
        }
        return question()
    }
    private func question()->String {
        let en=english
        if options.count>=2 {
            let a=options[0].title(en),b=options[1].title(en)
            return en ? "Did you mean \(a) or \(b)? Say “first”, “second”, or “neither”.":"我想到两个动作，\(a)和\(b)。你可以说「第一个」「第二个」或「都不是」。"
        }
        guard let item=options.first else{return ""}
        if item.side == .unspecified {
            let sides=en ? (item.both ? "left, right or both":"left or right"):(item.both ? "左侧、右侧还是两边":"左侧还是右侧")
            return en ? "For “\(item.title(true))”, which side would you like, \(sides)?":"你想让我\(item.title(false))，用\(sides)？"
        }
        return en ? "Did you mean “\(item.title(true))”? Say “yes” or “no”.":"你是想让我\(item.title(false))吗？说「对」或「不是」就行。"
    }
    static func decision(_ phrase:String)->Decision?{
        switch phrase{
        case "对","对的","是","是的","确认","没错","就这个","yes","correct","that's right","that one","confirm":return .yes
        case "不是","都不是","都不要","不","取消","算了","不用了","no","neither","cancel","never mind","no thanks":return .no
        case "一","第一个","选第一个","第1个","first","the first one","first one","number one":return .number(0)
        case "二","第二个","选第二个","第2个","second","the second one","second one","number two":return .number(1)
        case "左","左侧","左边","左手","用左手","左眼","左翼","left","left side","left hand","the left","use the left":return .side(.left)
        case "右","右侧","右边","右手","用右手","右眼","右翼","right","right side","right hand","the right","use the right":return .side(.right)
        case "两侧","两边","双侧","双手","两只手","双翼","双眼","both","both sides","both hands":return .side(.both)
        default:return nil
        }
    }
    func answer(_ phrase:String,alternative:String="",veto:Bool=false,revision:Int,time:TimeInterval=ProcessInfo.processInfo.systemUptime)->Reply?{
        guard !options.isEmpty,rev==revision,expires>=time,let choice=Self.decision(phrase) else{cancel();return nil}
        let en=english
        if choice == .no {cancel();return .dismiss(en ? "Okay, I'll skip it.":"好，这次不做。")}
        if veto || (!alternative.isEmpty && Self.decision(alternative) != choice) {
            cancel();return .dismiss(en ? "I didn't hear a clear confirmation.":"确认没听清楚，我先不动。")
        }
        var selected:SemanticMotionSide?
        switch choice{
        case .number(let n):
            guard n<options.count else{return .ask(question())}
            options=[options[n]]
        case .side(let side):
            if options.count==2 {
                let same=options.filter{$0.explicitSide==side}
                guard same.count==1 else{return .ask(question())}
                options=same
            }else{
                guard options.count==1,options[0].side == .unspecified else{return .ask(question())}
                selected=side
            }
        case .yes:guard options.count==1 else{return .ask(question())}
        case .no:return nil
        }
        guard let chosen=options.first,let program=chosen.program(selected) else{return .ask(question())}
        var details=chosen.title(en)
        if let value=selected {details += en ? " (\(value.english))":"（\(value.chinese)）"}
        if let raw=example,let id=PhraseExample.binding(chosen,selected),
           PersonalMotionMemory.acceptsExample(raw,language:en ? .english:.simplifiedChinese,id:id){
            let expiry=ProcessInfo.processInfo.systemUptime+60
            teaching=PhraseExample(words:raw,english:en,id:id,revision:revision+1,deadline:expiry)
            DispatchQueue.main.asyncAfter(deadline:.now()+60){[weak self] in
                if self?.teaching?.deadline==expiry {self?.teaching=nil}
            }
        }else{teaching=nil}
        cancel();return .perform(program,details)
    }
}
