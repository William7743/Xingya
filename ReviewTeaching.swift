import Foundation

/// In-memory control plane. The payload is never submitted as a new turn.
/// Reads are pure. Only a confirmed, typed lesson changes the example set.
struct ReviewTeaching {
    typealias Intent = RecallRobust.Intent
    typealias Session = ReviewTutor.Session
    private struct Preview {
        let draft: ReviewTutor.Draft
        let origin: Session
    }
    private var tutor = ReviewTutor()
    private var preview: Preview?
    var pending: Bool { preview != nil }
    var count: Int { tutor.count }

    mutating func cancel() { preview = nil; tutor.cancel() }
    mutating func clear() { preview = nil; tutor.clear() }

    private static func valid(_ s: Session) -> Bool {
        s.reviewing && !s.spoken && s.state.idle && s.state.event != nil && s.eventID.isFinite &&
        s.state.age.isFinite && (0...360).contains(s.state.age) && s.now.isFinite && s.started.isFinite &&
        s.now >= s.started && s.now - s.started < 90
    }

    /// Call even without a new chat turn, from refreshReview.
    mutating func expire(_ session: Session?) {
        guard let p = preview else { return }
        let old = p.origin
        guard let s = session, Self.valid(s), s.eventID == old.eventID,
              s.revision == old.revision, s.started == old.started,
              s.state.event == old.state.event, s.state.ratingCount == old.state.ratingCount,
              s.state.rationale == old.state.rationale, s.now >= old.now, s.now - old.now < 30
        else { cancel(); return }
    }

    enum Request {
        case teach(Intent,String), confirm, cancel, undo, clear, help, invalid
    }
    private static func label(_ name: String) -> Intent? {
        switch name {
        case "recall","回顾","经过","回忆": return .recall
        case "progress","表现","进步": return .progress
        case "why","选舞","原因","理由": return .why
        case "explain","偏好","口味": return .explain
        case "plan","打算","计划","下一步": return .plan
        default: return nil
        }
    }
    private static func meaning(_ k: Intent, _ en: Bool) -> String {
        switch k {
        case .recall: return en ? "what I just practiced" : "我刚才练了什么"
        case .progress: return en ? "how I did in practice" : "这次练得怎么样"
        case .why: return en ? "why I chose this dance" : "我为什么选这支舞"
        case .explain: return en ? "what your ratings suggest you like" : "从你的评分看你偏爱什么"
        case .plan: return en ? "what I would like to try next" : "我接下来想试什么"
        }
    }
    private static let markers = [
        "教你问法","教星芽问法","确认问法","确认这个问法","取消问法","撤销问法","清空问法","忘记问法","问法帮助",
        "teachreview","confirmreview","cancelreviewphrase","cancelreviewlesson","undoreview","clearreviewphrases",
        "forgetreviewphrases","reviewphrasehelp","cancelreview","forgetreview","clearreview"
    ]
    /// Loose recognition *only* to quarantine malformed input locally.
    /// Execution below accepts full, bounded commands with exact syntax.
    static func reserved(_ raw: String) -> Bool {
        guard !raw.isEmpty else { return false }
        let key=raw.precomposedStringWithCompatibilityMapping.lowercased().filter { $0.isLetter || $0.isNumber }
        return markers.contains { key.contains($0) }
    }
    static func parse(_ raw: String) -> Request {
        guard raw.utf8.count <= 292,
              !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) })
        else { return .invalid }
        let words=raw.split(separator:" ").map(String.init)
        let key=words.joined(separator:" ").lowercased()
        switch key {
        case "确认问法","确认这个问法","confirm review","confirm review phrase": return .confirm
        case "取消问法","cancel review","cancel review phrase","cancel review lesson": return .cancel
        case "撤销问法","undo review","undo review phrase": return .undo
        case "清空问法","忘记问法","clear review phrases","forget review phrases": return .clear
        case "问法帮助","review phrase help": return .help
        default: break
        }
        let offset: Int
        if key.hasPrefix("教你问法 ") || key.hasPrefix("教星芽问法 ") { offset=1 }
        else if key.hasPrefix("teach review ") { offset=2 }
        else { return .invalid }
        guard words.count > offset+1, let k=label(words[offset].lowercased()) else {return .invalid}
        let q=words.dropFirst(offset+1).joined(separator:" ")
        guard !reserved(q), !ReviewQuestionGuard.unsafe(q) else {return .invalid}
        return .teach(k,q)
    }
    static func help(_ en: Bool) -> String {
        en ? "Type “teach review why What was your spark for this dance?” Choose recall, progress, why, explain or plan. Check the preview, then type “confirm review” within 30 seconds. Use “cancel review phrase”, “undo review” or “clear review phrases”."
           : "打字输入「教你问法 选舞 你这段舞的心思是什么？」。类别可选回顾、表现、选舞、偏好、打算。核对后 30 秒内打字「确认问法」。还可用「取消问法」「撤销问法」「清空问法」。"
    }
    /// The host intercepts these reserved strings before any action,
    /// personal-motion alias, ordinary conversation, or tool routing.
    mutating func command(_ raw: String, en: Bool, spoken: Bool, fast: String, session: Session?) -> String? {
        let primary=Self.reserved(raw)
        let secondary=spoken && Self.reserved(fast)
        if spoken || session?.spoken == true {
            guard primary || secondary else {return nil}
            return en ? "Review phrases can only be changed by typing." : "问法只能打字教我和修改。"
        }
        guard primary else {
            // Only the immediately following typed turn may confirm a draft.
            if pending { cancel() }
            return nil
        }
        expire(session)
        guard let s=session, Self.valid(s) else {
            cancel()
            return en ? "Start practice review after a recent practice. Changes require an active review and free hands."
                      : "请在练习结束后打字「开始练习回顾」。只有回顾有效、手边没有其他任务时才能改问法。"
        }
        switch Self.parse(raw) {
        case .confirm:
            guard let p=preview else {
                return en ? "No current preview. Teach the phrase again." : "没有有效的预览，请重新教我这句问法。"
            }
            preview=nil
            guard tutor.confirm(p.draft,in:s) else {
                cancel()
                return en ? "This preview expired. Nothing was learned." : "预览已失效，这句没有记住。"
            }
            return en ? "I learned that question for this session. “Undo review” removes the last one."
                      : "本次会话记住了这句问法。打字「撤销问法」可删掉最后一条。"
        case .cancel:
            cancel()
            return en ? "No pending phrase. Saved phrases are unchanged." : "已取消预览。已确认的问法没有变化。"
        case .undo:
            if pending {
                cancel()
                return en ? "Preview canceled. Type “undo review” again to remove the last confirmed phrase."
                          : "已取消预览。再打字「撤销问法」可移除上次确认的问法。"
            }
            guard count>0 else { return en ? "No learned review phrases yet." : "还没有已确认的问法。" }
            tutor.undo()
            return en ? "I removed the last review phrase." : "已撤销最后一条问法。"
        case .clear:
            clear()
            return en ? "I cleared my learned review phrases and any preview." : "已清空本次会话学过的问法和预览。"
        case .help:
            cancel()
            return Self.help(en)
        case .invalid:
            cancel()
            return en ? "No change. Type one practice question without other instructions. Use “review phrase help” for examples."
                      : "没有修改。请只教一句练习问题，别夹带其他指令。打字「问法帮助」可看示例。"
        case .teach(let k,let q):
            cancel()
            guard count<ReviewTutor.limit else {
                return en ? "All 24 slots are full. Undo or clear phrases first." : "24 条问法已满，请先撤销或清空问法。"
            }
            guard let draft=tutor.stage(q,as:k,in:s) else {
                return en ? "I couldn't accept that question. Check the category and the latest practice, or use a shorter, different question."
                          : "这句没有记住。请核对类别和最近的练习，或换一句简短的新问法。"
            }
            preview=Preview(draft:draft,origin:s)
            let gloss=Self.meaning(k,en)
            let seconds=max(1,min(30,Int(ceil(90-(s.now-s.started)))))
            return en ?
                "Preview only. “\(q)” will ask about \(gloss). Type “confirm review” as your next message within \(seconds) seconds, before this review ends. “Cancel review phrase” discards it. This stays in session memory."
                : "尚未记住。「\(q)」将用来问「\(gloss)」。请在本轮结束前、\(seconds) 秒内紧接着打字「确认问法」，或打字「取消问法」。只在本次会话中记住。"
        }
    }

    func match(_ text: String, in session: Session) -> Intent? {
        guard count>0, Self.valid(session), !Self.reserved(text), !ReviewQuestionGuard.unsafe(text) else { return nil }
        return tutor.match(text,in:session)
    }
}

/// Shared outer filter for both the existing and taught read-only routes.
/// These text checks deliberately trade recall for local refusal. They are
/// independent of, and confer no authority over, the action parser.
enum ReviewQuestionGuard {
    private static let deniedZH = """
    说完 说完后 答完 讲完 回答后 顺便 顺手 然后 接着做 接着跳 接着来 再给 再来 再做 再跳 继续跳 试试你的想法 给我看 照着 跟我做 现在就 立刻 马上 打开 关掉 关闭 启动 运行 执行 帮我 替我 请你做 你去 你来 试一下 表演一下 演示一下
    举 抬 站起 伸出 伸右 伸左 握拳 放下 收手 挥 拍手 比耶 比个 比一 转圈 转身 向前 点头 摇头 起身 躺下 拔剑 唱歌 跳一下 动一下 动起来 走过来 移动一下 眨眼 低头 说一遍 复述 翻译 模仿 播放 回放 画个 写个 做个 做一次 演一遍
    磁盘 文件 隐私 电脑 相机 摄像头 麦克风 录音 声音 聊天 聊过 说过 说了什么 地址 身份证 手机号 密码 口令 邮箱 邮件 账号 账户 登录 上网 浏览器 搜索 下载 上传 发送 转发 同步 系统 内存 程序 脚本 代码 连接 网络 数据库 备份 导出 导入 日志 参数 计算 模型 算法 存储 位置 坐标 通讯录 屏幕 截图 网址 保存 记住 忘记 删除 清空 取消 撤销 重置 设置 修改
    给你打分 点赞 奖励 我喜欢这 我不喜欢 我很喜欢 不是问 不是在问 不想问 别回答 不要回答 无需回答 没在问 不用回答 我没问 我没在问 这句话 问法 台词 原话 价格 钱 买 卖 尺码 码数 几码 格式 名称 审核 存档 传上 可信度 什么时候 日期 编号 字幕 文字 字体 台本 鞋子 舞鞋 版权 电影
    """.split(whereSeparator:{$0.isWhitespace}).map(String.init)
    private static let deniedEN = Set("""
    afterwards then also instead ignore never skip don't didn't wont won't stop launch open close run delete erase store install files file system window memory algorithm algorithms model code server disk database account password location private privacy chat email browser web urls url camera microphone photos transcript voice history network internet download upload send forward export import messages audio translate quote save forget reset change execute record log logs recording screenshot permission screen device computer
    wave raise lift stretch clap nod blink spin turn punch stand sit show replay redo perform repeat walk enact display swing draw hold duck crouch jump stretch type press click give export block follow demonstrate punish praise reward rate rates graded liked disliked instruction command instructions commands example quoted ticket tickets prices cost deadline manual emergency emergencies yesterday tomorrow month year season spring summer autumn winter teacher audience committee equipment shoe size quiz rubric survey
    """.split(whereSeparator:{$0.isWhitespace}).map(String.init))
    private static let deniedPhrases = [
        " and do "," and get "," and make "," and try "," and practice "," and practise "," and tell "," and can "," and could "," and please "," and dance "," and now ",
        " step forward "," dance again "," please go "," perform it "," move it "," act on "," please do "," do it "," try your "," go ahead "," get started "," for me now "," go on "," as well "," one more "," not asking "," do not "," never mind "," not a question "," i love "," i like this "," i like that "," i hate "," talk about "," talked about "
    ]
    private static let subjectZH = ["舞","动作","手势","双手","训练","练","评分","偏好","喜好","口味","手感","进步","刚才","刚刚","这轮","上一轮","这次","上次","下轮","接下来","下一步","星风","误差","表现"]
    private static let subjectEN = Set("practice practicing practise dance dancing choreography routine drill moves movement gesture movements training workout ratings preferences feedback progress next last earlier just exercise previous recent".split(separator:" ").map(String.init))
    static func unsafe(_ raw: String) -> Bool {
        let t=raw.precomposedStringWithCompatibilityMapping.lowercased().replacingOccurrences(of:"’",with:"'")
        if t.utf8.count>320 || t.contains(where:{$0.isNewline || "@#|;<>/“”「」".contains($0)}) {return true}
        if t.unicodeScalars.contains(where:{$0.value==34 || $0.value==92}) {return true}
        if let i=t.firstIndex(of:"?"), t[t.index(after:i)...].contains(where:{$0.isLetter || $0.isNumber}) {return true}
        // A complete question followed by a distinct clause is unsafe
        // even when the second clause uses a new verb.
        if t.contains(",") || t.contains("。") || t.contains(".") {
            let clauses=t.split(whereSeparator:{",。.".contains($0)})
            if clauses.dropLast().contains(where: { inquiryAboutReview(String($0)) }) {return true}
        }
        let s=t.filter{$0.isLetter || $0.isNumber}
        if deniedZH.contains(where:{s.contains($0)}) {return true}
        let words=t.split(whereSeparator:{!$0.isLetter && $0 != "'"}).map(String.init)
        if !Set(words).isDisjoint(with:deniedEN) {return true}
        let line=" "+words.joined(separator:" ")+" "
        return deniedPhrases.contains{line.contains($0)}
    }
    /// Stop a mixed review question before a downstream handler sees the
    /// embedded command. Independent controls and ordinary chat keep priority.
    static func mixedReview(_ raw:String) -> Bool {
        let t=raw.precomposedStringWithCompatibilityMapping.lowercased()
        return inquiryAboutReview(t) && unsafe(t)
    }
    private static func inquiryAboutReview(_ t:String) -> Bool {
        let zh=t.filter{$0.isLetter || $0.isNumber}
        let words=Set(t.split(whereSeparator:{!$0.isLetter}).map(String.init))
        guard subjectZH.contains(where:{zh.contains($0)}) || !words.isDisjoint(with:subjectEN) else{return false}
        let inquiry=t.contains("?") || ["什么","啥","为何","为啥","怎么","咋","哪","如何","几次","了吗","呢","说完","答完","然后"].contains(where:{zh.contains($0)}) ||
            !words.isDisjoint(with:["what","why","where","which","how","did","then","afterwards"])
        return inquiry
    }
}
