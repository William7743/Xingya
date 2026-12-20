import Foundation

/// An explicit, typed-question memory for the active practice review.
/// No command variant, callbacks, persistence, conversation observation or I/O.
struct ReviewTutor {
    typealias Intent = RecallRobust.Intent
    typealias Event = RecallRobust.Event
    struct Session {
        /// Use the host's actual review/idle gates. `started` and `now`
        /// must use the same monotonic clock as the host's review deadline.
        let state: GroundedRecall.State
        let eventID: Double
        let revision: Int
        let started: Double
        let now: Double
        let reviewing: Bool
        let spoken: Bool

        fileprivate var current: Event? {
            guard reviewing, !spoken, state.idle, eventID.isFinite,
                  state.age.isFinite, (0...360).contains(state.age),
                  now.isFinite, started.isFinite, now >= started, now-started < 90 else { return nil }
            return state.event
        }
        fileprivate func supports(_ label: Intent) -> Bool {
            guard let event = current else { return false }
            switch label {
            case .why: return event == .duet && state.rationale
            case .explain: return state.ratingCount > 0
            default: return true
            }
        }
    }
    struct Draft {
        let question: String
        let label: Intent
        fileprivate let id: UUID
    }
    private struct Pending {
        let draft: Draft
        let session: Session
        let phrase: Phrase
    }
    private struct Example {
        let label: Intent
        let event: Event
        let phrase: Phrase
    }
    private var examples = [Example]()
    private var pending: Pending?
    var count: Int { examples.count }
    static let limit = 24

    mutating func cancel() { pending = nil }
    mutating func clear() { cancel(); examples.removeAll() }
    mutating func undo() { cancel(); _ = examples.popLast() }

    /// Call ONLY from an explicit teaching UI, after the user chose a class.
    /// An unconfirmed draft is ignored by match. Never stage from conversation.
    mutating func stage(_ text: String, as label: Intent, in s: Session) -> Draft? {
        cancel()
        guard count < Self.limit, let e = s.current, s.supports(label),
              let p = Self.phrase(text, event: e), p.admits(label) else { return nil }
        if let known = GroundedRecall.answer(text, state: s.state), known != label { return nil }
        for entry in examples where entry.event == e && entry.phrase.en == p.en {
            if entry.phrase.literal == p.literal { return nil }
            if entry.label != label && p.matches(entry.phrase) { return nil }
        }
        let d = Draft(question: text, label: label, id: UUID())
        pending = Pending(draft: d, session: s, phrase: p)
        return d
    }
    /// A click confirms exactly the preview shown and consumes it once.
    @discardableResult mutating func confirm(_ d: Draft, in s: Session) -> Bool {
        guard let old = pending, old.draft.id == d.id else { return false }
        cancel()
        let prev = old.session
        guard let e = s.current, prev.current == e, s.supports(old.draft.label),
              s.eventID == prev.eventID, s.revision == prev.revision, s.started == prev.started,
              s.now >= prev.now, s.now-prev.now <= 30, count < Self.limit else { return false }
        examples.append(Example(label: old.draft.label, event: e, phrase: old.phrase))
        return true
    }

    /// Fallback only, after the host's command and GroundedRecall handlers.
    /// Permit transfer across reviews only within the same practice kind.
    func match(_ text: String, in s: Session) -> Intent? {
        guard !examples.isEmpty, let e = s.current,
              let p = Self.phrase(text, event: e),
              GroundedRecall.answer(text, state: s.state) == nil else { return nil }
        var found: Intent?
        for entry in examples where entry.event == e && entry.phrase.en == p.en {
            guard p.matches(entry.phrase) else { continue }
            if let other = found, other != entry.label { return nil }
            found = entry.label
        }
        guard let label = found, p.admits(label), s.supports(label) else { return nil }
        return label
    }
}

private extension ReviewTutor {
    typealias Cue = RecallRobust.Cue
    struct Phrase {
        let literal: String
        let en: Bool
        let words: [String]
        let topic: Set<String>
        let personal: Bool
        let future: Bool
        let recent: Bool
        let why: Bool
        let question: String
        let core: [String]

        func admits(_ k: Intent) -> Bool {
            if personal { return k == .explain && !future && !why }
            if future { return k == .plan && !why }
            if why { return k == .why }
            return recent && (k == .recall || k == .progress || k == .why)
        }
        func matches(_ b: Phrase) -> Bool {
            guard en == b.en, personal == b.personal, future == b.future else { return false }
            if literal == b.literal || words == b.words { return true }
            // No new open-class token is licensed. Preserve their order,
            // including unknown personal idioms. Only closed grammatical slots
            // and a small equivalence lexicon can change around that spine.
            guard topic == b.topic, !core.isEmpty, core == b.core else { return false }
            if why != b.why { return false }
            if question == b.question || question.isEmpty || b.question.isEmpty { return true }
            return core.contains(where: { $0.hasPrefix("#") }) || core.count >= (en ? 2:3)
        }
    }

    static let zhPrefix = ["小星芽","星芽","嗨","嘿","哎","诶","欸","嗯","唉","那个","话说","对了","那么","所以","冒昧问一下","顺便问一下","我有点好奇","有点好奇","我好奇","我想知道","我想问一下","想问一下","我想问问","我想问","想问问","请问一下","请问","问一下","问下","你觉得","您觉得","我想听听"]
    static let zhSuffix = ["来着","到底","好吗","可以吗","呢","呀","啊","哈","嘛","呗","啦","哇","哦","额","哟","喔"]
    static let enPrefix = ["hey","hi","hello","xingya","xing ya","so","well","okay","ok","please","quick question","just curious","out of curiosity","i was wondering","i wonder","i am curious","i'm curious","i want to know","i'd like to know","can you tell me","could you tell me","tell me","remind me"]
    static let enSuffix = ["please","xingya","exactly"]
    static let bannedEN = Set("""
    i me mine we us our yours his her him they their everyone people
    someone nobody no none never nor avoid without not neither hardly don dont cannot
    can't wont skip ignore stop won't negative n't and or also plus instead though
    but after before then unless if else suppose whatever about again repeat immediately carry
    hurry redo perform show explain draw run click print upload save forget replay send
    display add erase set play write read open close go now rate change copy
    pause another every always history mean quoting actually somebody schedule scheduled scheduling cost price
    fee worth download attitude feelings feel felt teach made built written meaning called quiz
    location venue color colour competition drawing drawings school wrong truth true false real translate
    award give name day hour screen press wave lift raise lower clap turn touch
    shake permission could would should may sure please timestamp recordings reward replace switch quit
    end cancel shut remove access share record reset note keep create mute listen film
    search email call pay drive charge money export fix prove start begin jump sit
    stand walk sleep greet nod spin bend rotate watch freeze follow try grab release
    bring join back actual outside agree confirm remember lock beyond public social city yesterday
    town today operator
    """.split(whereSeparator: { $0.isWhitespace }).map(String.init))
    static let bannedZH = Set("不没无非别勿莫否或且又再也都全还并请让帮教要把给该需想必应立刻快去叫来做跳换改转动放手拿按曾每谁它和先后读念聊")
    static let allowedExtraZH = ["动作","双手","手势","手舞","手指","手臂","刚做的","刚跳的","跳的","做的","跳得","做得","有没","有没有","是不是","能否","你想","想法","还想","想试","怎么想的","来着","接下来","接下去","接着","下一步","从哪来","哪里来","哪来的","意图","为啥","我的","我给的"]
    /// Longest-first token aliases. Explicit teaching changes only examples.
    static let zhUnits: [String:String] = vocab([
        ("@dance","原创双手舞 双手舞 原创舞 编舞 手舞 舞蹈 舞步 舞段 舞"),
        ("@motion","双手动作 动作 手势 手臂 双手 指尖 手指 轨迹 曲线"),
        ("@practice","练习 练的 练得 训练 练 试练 排练 尝试 演练"),
        ("@star","星风 星光 星点 追星"),
        ("?why","为什么 为何 为啥 咋会 何故"),
        ("?what","什么样子 什么样 哪一种 哪一个 哪一支 哪一段 什么 哪个 哪样 哪种 哪段 哪支 啥 哪些 哪项 哪一"),
        ("?how","怎么样 咋样 如何 怎样 怎么 咋 多大 多少"),
        ("?if","有没有 是不是 是否 有没 有无 吗 么"),
        ("#reason","出发点 理由 原因 动机 用意 缘由 初衷"),
        ("#review","小结 回顾 复盘 摘要 总结"),
        ("#quality","成绩 成绩单 表现 成果 结果 战绩 成效"),
        ("#progress","改善 进展 进步 提升"),
        ("#taste","偏好 喜好 口味 审美 品味 倾向"),
        ("#style","风格 类型 款式"),
        ("#future","主意 计划 想法 打算 点子"),
        ("","您 你 我 您的 你的 我的 你自己 的 地 得 了 那个 那种 那支 那一支 这一支 这一段 这支 这个 这种 这段 那段 这一回 那一轮 上一轮 刚才 刚刚 刚 最近 方才 这次 那次 上回 上次 本次 这回 这轮 那轮 那么 这 那 轮 段 组 个 支 套 对于 关于 具体 究竟 到底 大概 是 有 在 新 下次 下一个 下一轮 接下来 下一步 下回 下轮 待会 接着 接下去 之后 里 中 上 从 看 一下 说来 你说 你想 想 你觉得")
    ])
    static let enUnits: [String:String] = vocab([
        ("@dance","dance dances routine routines choreography duet dancing danced"),
        ("@motion","movement movements move moves gesture gestures fingers hands hand motion path paths"),
        ("@practice","rehearsal practice practise practiced practised practicing practising training drill session workout exercise"),
        ("@star","star starlight"),
        ("?what","what what's whats which"),
        ("?why","why"),
        ("?how","how how's"),
        ("?if","have has can would could"),
        ("#review","recap rundown overview summary review"),
        ("#quality","results result performance outcome score scores"),
        ("#progress","progress improvement improvements"),
        ("#reason","reason reasoning reasons motive rationale motivation"),
        ("#taste","preferences preference taste tastes liking"),
        ("#style","style styles kind sort type"),
        ("#future","plan plans idea ideas intention intentions"),
        ("","you your my this that these those just last most latest recent round earlier previous recently next upcoming new actually exactly specifically really the a an in at of on from for out to like look looks did does do is are was were be been it it's as up there")
    ])
    static func vocab(_ rows: [(String,String)]) -> [String:String] {
        var v = [String:String]()
        for (value, words) in rows {
            for w in words.split(separator: " ") { v[String(w)] = value }
        }
        return v
    }

    static func strip(_ t: String, en: Bool) -> String? {
        let trim = CharacterSet(charactersIn: " ,")
        var body = t
        for _ in 0..<5 {
            guard let p = (en ? enPrefix:zhPrefix).first(where: {
                en ? body.hasPrefix($0+" ") || body.hasPrefix($0+",") : body.hasPrefix($0)
            }) else { break }
            body = String(body.dropFirst(p.count)).trimmingCharacters(in: trim)
        }
        for _ in 0..<3 {
            guard let p = (en ? enSuffix:zhSuffix).first(where: {
                en ? body.hasSuffix(" "+$0) : body.hasSuffix($0)
            }) else { break }
            body = String(body.dropLast(p.count)).trimmingCharacters(in: trim)
        }
        if body.isEmpty || body.contains(",") { return nil }
        return body
    }
    static func phrase(_ text: String, event: Event) -> Phrase? {
        guard !text.isEmpty, text.utf8.count <= 192,
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }) else { return nil }
        let folded = text.precomposedStringWithCompatibilityMapping.lowercased().replacingOccurrences(of: "’",with: "'")
        var literal = folded.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let mark = literal.last == "?"
        if mark { literal.removeLast() }
        guard !literal.isEmpty, literal.unicodeScalars.allSatisfy({
            let n=$0.value
            return (97...122).contains(n) || (0x3400...0x9fff).contains(n) || " ,'".unicodeScalars.contains($0)
        }) else { return nil }
        let en = literal.unicodeScalars.contains(where: { (97...122).contains($0.value) })
        if !en { literal.removeAll(where: { $0 == " " }) }
        guard let body = strip(literal,en:en),
              let p = RecallRobust.extract(literal + (mark ? "?" : ""),diagnostic: true),
              ["ok","sparse","evidence"].contains(p.reason), p.en == en, p.domain.contains(event),
              CreativeLanguage.read(literal.filter({$0 != ","})) == nil else { return nil }
        let flags = Set(p.ids)
        func has(_ cues: Cue...) -> Bool { cues.contains { flags.contains($0.rawValue) } }
        guard !has(.other,.group,.userAct,.imperative,.direct,.repeatAction,.mutate,.negation,.compliment,.judgment,.correction,.reportSpeech,.quotation,.andThen,.contrast,.alternate,.teaching,.ability,.asksUser) else { return nil }
        let words = en ? body.split(separator: " ").map(String.init) : body.map(String.init)
        var personal = false
        if en {
            guard (3...20).contains(words.count), Set(words).isDisjoint(with:bannedEN),
                  !words.contains(where: { $0.hasSuffix("n't") || $0.hasPrefix("'") || $0.hasSuffix("'") }),
                  let start = words.first, ["what","what's","whats","which","how","how's","why","did","has","have","was","were","is","are","any","where","does","do"].contains(start) else { return nil }
            if start == "where" && !words.contains("from") { return nil }
            if start == "do" && !words.contains("you") { return nil }
            personal = words.contains("my")
            if personal && (words.contains("your") || words.contains("you")) { return nil }
        } else {
            guard (4...36).contains(words.count),
                  mark || has(.how,.what,.why,.yesno) || literal.hasSuffix("呢") else { return nil }
            if ["导出","导入","文件","尺寸","长度","字数","大小","多大","费用","多少钱","说完","再说","顺便","顺手","硬盘","图标","内容是","现场","几号","何时","时间","写","信吗","笑","靠谱吗","字体","谁的","别的","别人","当然","难道","反正","是不是该","能不能","可以","怎么办","翻译","抄","念","嚷","录音","什么叫","叫什么","举","抬","起来","走开","等着","奖励","喜欢这","好棒","点赞","挥","删","启动","执行","今天","这周","回放","看看","听听","说一遍","快点","照着","真棒","同样","从前","曾经","刚说","懂吗","赶紧","立即","现在","紧接","马上","存到","反过来","反着","哼","摇","点头","退","躺","坐下","站","唱","展示","保存","开始","结束","求你","带我","没问","停","起身","跳吧","吧","加油","弹","播","忘","滚","照做","操作","口音","哪个人","地址","坐标","地点"].contains(where:{body.contains($0)}) { return nil }
            var checked = body
            for exempt in allowedExtraZH where checked.contains(exempt) {
                checked = checked.replacingOccurrences(of: exempt,with:"|")
            }
            if !bannedZH.isDisjoint(with:checked) { return nil }
            personal = body.contains("我")
            if personal && !["我的","我偏","我爱","我好","我对","我最","我给的","按我","我更","我喜欢"].contains(where: { body.contains($0) }) { return nil }
        }
        var topic = Set<String>(), question = "", core = [String]()
        var i = 0
        while i < words.count {
            var token = words[i], n = 1
            if !en {
                for size in stride(from: min(5,words.count-i),through: 2,by: -1) {
                    let w = words[i..<(i+size)].joined()
                    if zhUnits[w] != nil { token=w; n=size; break }
                }
            }
            i += n
            let key = (en ? enUnits[token]:zhUnits[token]) ?? token
            if key.hasPrefix("@") { topic.insert(key) }
            else if key.hasPrefix("?") { if !question.isEmpty && question != key { return nil }; question=key }
            else if !key.isEmpty { core.append(key) }
        }
        guard !topic.isEmpty else { return nil }
        // No chained private clauses or opaque long strings in a teaching.
        let residual = core.filter { !$0.hasPrefix("#") }.count
        guard residual <= (en ? 2:5), core.count <= (en ? 4:6) else { return nil }
        let future = has(.later,.futureActor,.prospect)
        let recent = has(.recent,.past,.now,.comparison,.trial)
        if personal && !has(.approval,.alignment,.taste,.rated,.style,.fondness) { return nil }
        if !personal && !future && !recent && !has(.selfActor) { return nil }
        return Phrase(literal: literal,en: en,words: words,topic: topic,personal: personal,future:future,
                      recent: recent || has(.selfActor),why:has(.why),question:question,core:core)
    }
}
