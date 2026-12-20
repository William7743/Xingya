import Foundation

/// Describes a recent movement, only when the question and the observed
/// event agree. No instruction or reward can be emitted by this interface.
enum GroundedRecall {
    struct State {
        let event:RecallRobust.Event?
        let age:Double
        let ratingCount:Int
        let rationale:Bool
        let idle:Bool
    }
    private static let excludedEN=Set("""
      they he she group actor actors dancer dancers everyone anyone someone teacher partner our we us his her student class audience friend friends coach classmate their performer performers third others
      never not nothing don skip ignore instead forget negative deny saying asking said report reported told whether hypothetically if newspaper article online internet elsewhere
      change play execute type send teach show start begin redo click tap press open stop wait close delete rate reset system model memory equipment file device computer program download battery talk talked audio camera sound microphone
    """.split(whereSeparator:{$0.isWhitespace}).map(String.init))
    private static let excludedZH="""
      大家 别人 他 她 它们 人家 人物 主角 别的 其他 导演 那位 哪位 某位 这位 他们 有人 同事 同学 演员 角色 朋友 搭档 舞者 老师 团队 我们 网上 新闻 说过 说了
      别 不是在 不打算 不用 不要 不必 不必说 无需 没在 没问 没说 没让 不想 不谈 不讲 跳过 忽略 当作 假装 举例 假设 打住 否定 停下 其他 真的要
      打开 写个 立刻 马上 现在就 接着做 然后做 开始做 重来一下 做个 示范 动一下 重做 重演 再做 给我看 保存 打字 按下 电脑 硬件 模型 语言 网络 识别 文件 进程 聊过 声音 看到 听到 麦克风
    """.split(whereSeparator:{$0.isWhitespace}).map(String.init)

    static func prepare(){
        RecallRobust.prepare()
        _=RecallVocabulary.han.count;_=RecallVocabulary.english.count
        _=excludedZH.count;_=excludedEN.count
    }
    private static func includes(_ a:[String],_ text:String)->Bool {a.contains{text.contains($0)}}
    /// The intended actor is Xingya, except that personal taste is the
    /// speaker's. Short omitted subjects need strong vocabulary coverage.
    static func refersToMe(_ input:String,_ k:RecallRobust.Intent,en:Bool)->Bool {
        let clean=input.precomposedStringWithCompatibilityMapping.lowercased()
        guard clean.utf8.count<=320,!clean.isEmpty,
              !clean.contains(where:{$0.isNewline || "!;|<>@#$%“”\"「」".contains($0)}) else{return false}
        if en {
            let a=clean.split(whereSeparator:{!$0.isLetter && !$0.isNumber}).map(String.init)
            let bag=Set(a)
            guard !a.isEmpty,bag.isDisjoint(with:excludedEN) else{return false}
            let t=" "+a.joined(separator:" ")+" "
            let actor = !bag.isDisjoint(with:["you","your","yours","yourself","xingya"])
            let known = !bag.isDisjoint(with:["dance","routine","exercise","hand","practice","practicing","moves","progress","choreography","gesture","training","fingers","movement","style","ratings","feedback","step","moves","error","plan","idea","attempt","performance"])
            let perspective=k == .explain ? !bag.isDisjoint(with:["i","my","me","mine","i've","feedback","rating","ratings"]):actor
            let unknown=a.filter{!RecallVocabulary.english.contains($0)}.count
            guard perspective || (a.count<=9 && known && unknown==0) else{return false}
            guard unknown<=max(1,a.count/6) else{return false}
            if k != .explain {
                if includes([" did i "," what i "," should i "," i did "," i just "," i made "," i practiced "," i chose "," i was "," i want to do "," my own "," my hands "," my practice "," my dance "," my last "," my progress "," my performance "," my movements "],t){return false}
            }else if includes([" do you like "," do you enjoy "," you prefer "," your taste "," your preferences "],t){return false}
            if k == .why && !includes([" you "," your "," yourself "," did you "," how come "," reasoning "," why "," inspiration "," led "," prompted "," inspired "],t){return false}
            if includes([" next and "," and then "," tell someone "," i mean "," the other "," my friend "," who else "," do it "," right away "," get started "],t){return false}
            return true
        }
        let t=String(clean.filter{$0.isLetter || $0.isNumber})
        guard !t.isEmpty,!includes(excludedZH,t) else{return false}
        let actor=includes(["你","您"],t) || t.hasPrefix("星芽")
        let topic=includes(["动作","舞","练","表演","刚才","刚刚","上次","这次","上一轮","这轮","进步","误差","表现","指尖","双手","评分","好评","喜好","偏好","下一个","接下来","下一步","理由","灵感","准确"],t)
        let perspective=k == .explain ? includes(["我","评价","好评","评分","打分","喜欢","反馈"],t):actor
        let unknown=t.filter{!RecallVocabulary.han.contains($0)}.count
        guard perspective || (t.count<=13 && topic && unknown==0),
              unknown<=max(1,t.count/6) else{return false}
        if k != .explain {
            if includes(["我自己","我刚才","我刚练","我刚做","我最近","我上次","我跳","我练","我接下来","我的手","我表现","我的动作","我的舞","我怎么","我为什么","我为啥","我该","我来","我做了","我有没有","我现在"],t){return false}
        }else if includes(["你爱看","你自己喜欢","你更喜欢","你最喜欢","你的偏好","你的口味"],t) {return false}
        if k == .why,let i=t.range(of:"为什么")?.lowerBound {
            let subject=String(t[..<i])
            if !subject.isEmpty && !actor && !includes(["舞","动作","刚才","这次","这回","前面","刚刚"],subject) {return false}
        }
        if k == .why && !includes(["考虑","怎么选","如何选","怎么挑","如何挑","为什么","原因","为啥","哪来的","理由","怎么想","灵感","动机","依据","出于","怎么决定","怎么定","是怎么","为何","怎么排","怎么编","选择","讲究","用意"],t){return false}
        if k == .recall && includes(["目的","为什么","初衷","为了","意图","原因","想要","想体现","想表达","意图","用意"],t){return false}
        return true
    }
    static func classify(_ text:String,context:RecallRobust.Context)->RecallRobust.Intent? {
        guard text.utf8.count<=320,let x=RecallRobust.extract(text),
              let v=RecallRobust.vote(x),let k=v.accepted(x,context),
              refersToMe(text,k,en:x.en) else{return nil}
        return k
    }
    static func answer(_ text:String,state:State,spoken:Bool=false,other:String="",nativeFinal:Bool=false)->RecallRobust.Intent? {
        guard let event=state.event,state.age.isFinite,state.age>=0,state.age<=360,state.idle else{return nil}
        let context=RecallRobust.Context(last:event,hasRationale:state.rationale,ratingCount:state.ratingCount,hasPlan:true)
        guard let result=classify(text,context:context) else{return nil}
        if spoken {
            guard nativeFinal,classify(other,context:context)==result else{return nil}
        }
        return result
    }
}
