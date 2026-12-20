import Foundation

/// The last movement in this conversation. It contains a validated, local
/// performance script only, and never launches or performs an action itself.
final class MotionContext {
    private var previous:String?
    private var previousScore:Score?
    var lastProgram:String? {previous}

    init() {}

    func remember(_ code:String) {
        guard let score=Score(code) else{return}
        previous=code
        previousScore=score
    }

    func reset() {
        previous=nil
        previousScore=nil
    }

    var summary:String {
        guard let previous else{return ""}
        return "上一段已执行的角色动作："+previous
    }

    private static let blocked=try! NSRegularExpression(pattern:#"[?？“”「」«»@]|不要|不用|不必|不能|不想|没有|没让|无须|无需|勿|禁止|取消|(?<!分)别|吗(?:[。！!\s]*)$|是不是|是否|能否|能不能|怎么|怎样|如何|为什么|什么|意思|含义|解释|翻译|举例|假如|如果|刚才|昨晚|昨天|我(?:的|在|刚|已经|会)|\b(?:no|not|never|without|avoid|don['’ ]?t|dont|cannot|can['’]?t|shouldn['’]?t|wouldn['’]?t|won['’]?t|explain|translate|example|how|why|what|whether|if|yesterday|earlier|could|would|can|will|is|are|was|were|i|my|we|he|she|they|his|her|their)\b"#,options:.caseInsensitive)
    private static let outside=try! NSRegularExpression(pattern:#"文件|文件夹|目录|代码|程序|软件|应用|浏览器|网页|网站|系统|终端|脚本|命令行|键盘|鼠标|安装|卸载|启动|运行|编译|构建|调试|删除|搜索|查询|查找|上传|下载|保存|复制|粘贴|发送|邮件|消息|文档|正文|文字|文章|报告|字体|幻灯片|图片|视频|照片|相机|摄像头|麦克风|音量|设置|窗口|网盘|数据库|表格|服务器|工作区|项目|任务|\b(?:file|files|folder|folders|directory|code|script|program|app|application|browser|website|webpage|web|terminal|command|system|software|keyboard|mouse|window|install|uninstall|compile|debug|delete|search|upload|download|save|copy|paste|send|email|message|document|text|paragraph|font|layout|article|report|sheet|slide|photo|image|video|camera|microphone|volume|settings|database|server|project|task|spreadsheet|repository|repo|github|tool)\b"#,options:.caseInsensitive)
    private static func normalized(_ source:String)->String {
        source.lowercased()
            .trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"。.!！")))
            .cueRegexReplace(of:#"(?<=\p{Han})\s+(?=\p{Han})"#,with:"",options:.regularExpression)
            .cueRegexReplace(of:#"\s+"#,with:" ",options:.regularExpression)
    }
    private static func accepts(_ text:String)->Bool {
        guard !text.isEmpty,text.count<=180 else{return false}
        let range=NSRange(text.startIndex...,in:text)
        return blocked.firstMatch(in:text,range:range)==nil && outside.firstMatch(in:text,range:range)==nil
    }
    private static func matches(_ phrase:String,_ pattern:String)->Bool {
        phrase.cueRegexRange(of:pattern,options:.regularExpression) != nil
    }

    func continuation(_ text:String)->String? {
        let phrase=Self.normalized(text).cueRegexReplace(of:#"^(?:(?:星芽|请你?|麻烦你?)\s*[，,]?)?刚才(?:的|那个|这个)?动作(?:，|,)?"#,with:"",options:.regularExpression)
        guard Self.accepts(phrase),let previousScore else{return nil}
        let p=phrase.cueRegexReplace(of:#"^(?:(?:星芽|请你?|麻烦你?|帮我|给我|你)[，,、\s]*)*|(?:(?:吧|呀|啦|啊)|\s+please)$"#,with:"",options:.regularExpression)
            .cueRegexReplace(of:#"^(?:please|kindly)[,\s]+"#,with:"",options:.regularExpression)
            .cueRegexReplace(of:#"(另(?:外)?一)[支隻]手"#,with:"$1只手",options:.regularExpression)
        if Self.matches(p,#"^(?:再(?:做|试|来|表演)(?:一(?:次|下|遍|回)|一遍儿)?|重复一遍|重复一次|重来|do it again|do that again|do the same again|try again|try that again|once more|repeat it|repeat that|repeat the last movement|repeat|again|one more time)$"#) {
            return previous
        }
        if Self.matches(p,#"^(?:(?:换|用|换成|换到)?(?:另(?:外)?一只手|另一只手|另外那只手|另外一边手)(?:也|再)?(?:做|来|试|表演|一样)?(?:一下|一次|一遍)?|换(?:个|只)?手|switch hands?|switch to (?:the|your) other hand|use (?:your|the) other hand|do (?:it|that) with (?:your|the) other hand|(?:the |your )?other hand(?: too| as well)?|other hand also)$"#) {
            guard previousScore.tracks.contains(where:{Self.isHand($0.key)}) else{return nil}
            return script(Self.mirror(previousScore.tracks))
        }
        if Self.matches(p,#"^(?:(?:换|用|换到|换成)?(?:另一边|另外一边|另一侧|另外一侧|对面|反方向)(?:也|再)?(?:做|来|试)?(?:一下|一次|一遍)?|换(?:一)?边|左右交换|左右互换|左右反过来|镜像(?:一下|一次)?|other side|the other side|switch sides|switch to the other side|on the other side|do (?:it|that) on (?:the )?other side|mirror it|mirror that|mirror|(?:the )?opposite side|in the opposite direction)$"#) {
            return script(Self.mirror(previousScore.tracks))
        }
        if Self.matches(p,#"^(?:反过来(?:做|一下|再做一次)?|倒过来(?:做|一下)?|反向(?:做|一下)?|反着做|reverse it|reverse that|reverse direction|opposite direction|the reverse)$"#) {
            return script(Self.opposite(previousScore.tracks))
        }
        if Self.matches(p,#"^(?:(?:再|动作|稍微)?慢(?:一)?点(?:点|儿)?|慢些|放慢(?:一点|点)?|速度慢(?:一点|点)|(?:再(?:做|来|试)一次)[，,]?慢(?:一)?点|slower|a little slower|a little bit slower|a bit slower|slightly slower|more slowly|slow down|do it (?:more )?slowly|do (?:it|that) again,? but slower)$"#) {
            return retime(previousScore,requested:1.38)
        }
        if Self.matches(p,#"^(?:(?:再|动作|稍微)?快(?:一)?点(?:点|儿)?|快些|加快(?:一点|点)?|速度快(?:一点|点)|faster|a little faster|a little bit faster|a bit faster|slightly faster|more quickly|speed up|do it (?:more )?quickly|do (?:it|that) again,? but faster)$"#) {
            return retime(previousScore,requested:0.73)
        }
        if Self.matches(p,#"^(?:(?:(?:动作)?幅度|动作)?小(?:一)?点(?:儿)?|稍微小(?:一)?点|小幅度一点|轻(?:一)?点|轻一些|smaller|a little smaller|smaller movements?|less amplitude|less movement|more gently|a little less)$"#) {
            return resize(previousScore,factor:0.72)
        }
        if Self.matches(p,#"^(?:(?:(?:动作)?幅度|动作)?大(?:一)?点(?:儿)?|稍微大(?:一)?点|大幅度一点|大些|larger|a little larger|bigger|a little bigger|larger movements?|more amplitude|more movement)$"#) {
            return resize(previousScore,factor:1.3)
        }
        if let count=Self.repetitionRequest(p) {
            return repeatScore(previousScore,count:count)
        }
        return nil
    }

    private static func isHand(_ key:String)->Bool {
        if ["left","right","wave","reach","curl"].contains(key) || Score.goalKeys.contains(key) || Score.offsetKeys.contains(key) || JointTracks.fingers[key] != nil {return true}
        return (key.hasPrefix("l") || key.hasPrefix("r")) && ["shoulder","spread","elbow","twist","wrist","wristout","fist","thumb","index","middle","ring","little","splay","wave"].contains(String(key.dropFirst()))
    }
    private static func swapSide(_ name:String)->String {
        if name.hasPrefix("l") {return "r"+name.dropFirst()}
        if name.hasPrefix("r") {return "l"+name.dropFirst()}
        return name
    }
    private static func expandedReach(_ track:Track)->[Track] {
        let sign:Float=track.a>=0 ? 1:-1
        let values:[(String,Float)]=[
            ("rtospace",abs(track.a)),
            ("roffx",sign>0 ? -0.326/0.45:-0.085/0.45),
            ("roffy",-0.100/0.45),
            ("roffz",0.237/0.45)
        ]
        return values.map{Track(key:$0.0,t:track.t,d:track.d,a:$0.1,n:track.n)}
    }
    private static func mirror(_ tracks:[Track])->[Track] {
        let lateral:Set<String>=["yaw","tilt","lean","turn","chest","spin","walk","slash"]
        return tracks.flatMap { track -> [Track] in
            var key=track.key,amount=track.a
            if key=="left" {key="right"}
            else if key=="right" {key="left"}
            else if key=="wave" {key="rwave"}
            else if key=="curl" {key="lelbow"}
            else if key=="reach" {return expandedReach(track)}
            else if Score.goalKeys.contains(key) {
                let target=String(key.dropFirst(3))
                let opposite=Score.handTargets.contains(swapSide(target)) ? swapSide(target):target
                key=swapSide(String(key.prefix(1)))+"to"+opposite
            } else if Score.offsetKeys.contains(key) {
                key=swapSide(key)
                if key.hasSuffix("x") {amount = -amount}
            } else if lateral.contains(key) || (key.hasPrefix("sp") && (key.hasSuffix("side") || key.hasSuffix("twist"))) {
                amount = -amount
            } else {
                let opposite=swapSide(key)
                if Score.names.contains(opposite) {key=opposite}
            }
            return [Track(key:key,t:track.t,d:track.d,a:amount,n:track.n)]
        }
    }
    private static func trackID(_ track:Track)->String {
        "\(track.key) \(track.t) \(track.d) \(track.a) \(track.n)"
    }
    private static func equivalent(_ a:[Track],_ b:[Track])->Bool {
        a.map(trackID).sorted()==b.map(trackID).sorted()
    }
    private static func opposite(_ tracks:[Track])->[Track] {
        let reflected=mirror(tracks)
        if !equivalent(reflected,tracks) {return reflected}
        let reversible:Set<String>=Score.wingPoses.union(["recline","drawblade"])
        return tracks.map{track in
            Track(key:track.key,t:track.t,d:track.d,a:reversible.contains(track.key) ? -track.a:track.a,n:track.n)
        }
    }
    private func script(_ tracks:[Track],allowSame:Bool=false)->String? {
        guard !tracks.isEmpty,tracks.count<=24 else{return nil}
        if !allowSame,let previousScore,Self.equivalent(tracks,previousScore.tracks) {return nil}
        let source="@motion "+tracks.map(Self.trackID).joined(separator:";")
        return Score(source)==nil ? nil:source
    }
    private func retime(_ score:Score,requested:Float)->String? {
        var low:Float=0,high:Float=14.9999/max(score.duration,0.12)
        for t in score.tracks {
            let minimum:Float=t.key=="jump" ? 0.42:t.key=="spin" ? 0.65:t.key=="walk" ? 0.5:0.12
            low=max(low,minimum/t.d)
            if t.key=="jump" {high=min(high,1.5/t.d)}
        }
        guard high>=low else{return nil}
        let ratio=min(high,max(low,requested))
        guard requested>1 ? ratio>1.001:ratio<0.999 else{return nil}
        return script(score.tracks.map{Track(key:$0.key,t:$0.t*ratio,d:$0.d*ratio,a:$0.a,n:$0.n)})
    }
    private func resize(_ score:Score,factor:Float)->String? {
        // Sign is the operation itself on these channels. Scaling it would
        // not produce a smaller version of the same discrete action.
        let discrete:Set<String>=["spin","slash","drawblade","recline"]
        return script(score.tracks.map {
            Track(key:$0.key,t:$0.t,d:$0.d,a:discrete.contains($0.key) ? $0.a:limit($0.a*factor,-1,1),n:$0.n)
        })
    }
    private static func repetitionRequest(_ phrase:String)->Int? {
        let zh=["一|1","二|两|俩|2","三|3","四|4","五|5","六|6","七|7","八|8"]
        let en=["one|1","two|2","three|3","four|4","five|5","six|6","seven|7","eight|8"]
        for i in 0..<8 {
            if matches(phrase,"^(?:(?:多来|再来|再做|多做|重复|再试)(?:"+zh[i]+")(?:次|遍|下))$") ||
                matches(phrase,"^(?:(?:do (?:it|that) |repeat (?:it|that) )?(?:"+en[i]+") (?:more )?times?(?: more)?|(?:"+en[i]+") more)$") {return i+1}
        }
        if matches(phrase,#"^(?:twice more|(?:do (?:it|that) |repeat (?:it|that) )twice(?: more| again)?)$"#) {return 2}
        return nil
    }
    private func repeatScore(_ score:Score,count:Int)->String? {
        guard count>0 else{return nil}
        if count==1{return previous}
        // Repeated sword strikes share their own draw/sheath schedule. Keep
        // the native score compact instead of drawing the sword every time.
        if score.tracks.count==1,let track=score.tracks.first,track.key=="slash" {
            return script([Track(key:"slash",t:0,d:4.5+1.2*Float(count-1),a:track.a,n:Float(count))],allowSame:true)
        }
        // A single oscillating movement (possibly with a held arm and smile)
        // can repeat exactly the requested number of cycles.
        let cyclic=score.tracks.filter{$0.n>0}
        if cyclic.count==1,let cycle=cyclic.first,!["jump","spin"].contains(cycle.key) {
            let length=cycle.d*Float(count)/cycle.n
            let change=length-cycle.d
            let oldEnd=cycle.t+cycle.d
            let revised=score.tracks.map{track -> Track in
                if track.key==cycle.key && track.t==cycle.t && track.n==cycle.n {
                    return Track(key:track.key,t:track.t,d:max(0.12,length),a:track.a,n:Float(count))
                }
                if track.t>=oldEnd {return Track(key:track.key,t:max(0,track.t+change),d:track.d,a:track.a,n:track.n)}
                if track.t+track.d>=oldEnd {
                    return Track(key:track.key,t:track.t,d:max(0.12,track.d+change),a:track.a,n:track.n)
                }
                return track
            }
            if let result=script(revised,allowSame:true) {return result}
        }
        let interval=score.duration+0.08
        guard score.tracks.count*count<=24,interval*Float(count-1)+score.duration<=15 else{return nil}
        let tracks=(0..<count).flatMap { index in
            score.tracks.map{Track(key:$0.key,t:$0.t+Float(index)*interval,d:$0.d,a:$0.a,n:$0.n)}
        }
        return script(tracks,allowSame:true)
    }

    /// Only classifies explicit physical performance requests. The model can
    /// elaborate approximate human-language descriptions with a tool-free
    /// motion script; related discussion and software tasks stay in chat.
    static func likelyMotion(_ text:String)->Bool {
        let p=normalized(text)
        guard accepts(p) else{return false}
        if let cue=Cue(p),cue.score != nil || cue.stop {return true}
        let zh=p.cueRegexReplace(of:#"^(?:(?:星芽|请你?|麻烦你?|让你的?|你|帮我|给我|试着|试试|先|来个|做个|表演一下|表演|(?:向|朝|往)(?:左|右|前|后|上|下)(?:边|侧|方)?)[，,、\s]*)*"#,with:"",options:.regularExpression)
        let body=#"头|脸|眼|嘴|脖|颈|肩|肘|腕|手|臂|指|拳|胸|腹|腰|背|身体|身子|腿|膝|髋|脚|趾|翅膀|羽翼|双翼|宝剑|剑"#
        let action=#"摸|触碰|碰|接触|贴|放|伸|抬|举|转|扭|晃|弯|屈|踢|蹲|跳|摆|走|跑|躺|翻身|站|跪|爬|坐|挥|甩|摇|眨|闭|张|耸|点|展|扇|收|拔|握|压|俯|蹬|踩|踏|拍|抱|拉|推|拽|勾|交叉|绕|并拢|弓|倾|比|捧|指向"#
        if matches(zh,"^(?:"+action+").*(?:"+body+")") || matches(zh,"^(?:(?:左|右|两|双|一|单|侧|全)(?:边|只|侧|个)?)?(?:"+body+").*(?:"+action+")") {return true}
        if matches(zh,#"^(?:跳(?:个)?舞|跳起来|飞起来|前空翻|后空翻|侧空翻|翻跟头|翻(?:个)?身|坐下(?:来)?|跪下|趴下|爬起来|跑起来|蹲下|转(?:个)?圈|转身|旋转|作揖|鞠躬|鼓掌|拍手|抱抱|拥抱|握手|打(?:个)?招呼|敬礼|深蹲|俯卧撑|仰卧起坐|站立|伸懒腰|摆(?:个)?姿势|做(?:个|一下)?动作|跳跃|立正|稍息)(?:一下|一遍|一次|吧|呀|啦|啊)?$"#) {return true}
        let en=p.cueRegexReplace(of:#"^(?:(?:please|kindly|now|first|try to|try and|show me how to)\s+)*"#,with:"",options:.regularExpression)
        let enVerb=#"(?:touch|tap|raise|lift|move|bend|flex|rotate|twist|extend|stretch|point|reach|clench|open|close|spread|fold|flap|draw|sheathe|swing|wave|blink|wink|lean|tilt|turn|look|roll|hold|bring|press|place|put|shake|cross|lower|rest|kick|pull|push|show|use)"#
        let enBody=#"(?:heads?|face|eyes?|mouth|jaw|neck|shoulders?|arms?|elbows?|wrists?|hands?|palms?|fingers?|thumbs?|chest|waist|torso|body|legs?|knees?|hips?|ankles?|feet|foot|toes?|wings?|sword|blade)"#
        if matches(en,"^"+enVerb+"\\b.*\\b"+enBody+"\\b") {return true}
        if matches(en,#"^(?:jump|hop|dance|bow|crouch|squat|kneel|sit down|lie down|stand up|get up|spin|turn around|roll over|do (?:a|an|some) (?:push[ -]?ups?|sit[ -]?ups?|somersault|backflip|frontflip|cartwheel|squat|dance|bow)|give me a hug|hug me|clap|clap your hands|salute|strike a pose|show me a pose)(?:\s+(?:once|twice|please|now|slowly|quickly))?$"#) {return true}
        return false
    }
}
