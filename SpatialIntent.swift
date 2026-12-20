import Foundation

/// An explicitly claimed, bounded local spatial-path language. The only
/// output is a single hand and a numeric trajectory; it has no actuator,
/// tool, code execution, or general conversation interface.
enum SpatialIntent {
    enum Hand: String { case left, right }
    enum View: String {
        /// Horizontal words use the character's own anatomical left/right.
        case actor
        /// Horizontal words use a viewer standing face-to-face with her.
        case viewerFacing
    }

    struct Point: Equatable {
        let x: Float
        let y: Float
        let z: Float

        init(_ x: Float, _ y: Float, _ z: Float) { self.x=x; self.y=y; self.z=z }
        static let zero=Point(0,0,0)
        static func + (a: Point,b: Point)->Point{Point(a.x+b.x,a.y+b.y,a.z+b.z)}
        static func - (a: Point,b: Point)->Point{Point(a.x-b.x,a.y-b.y,a.z-b.z)}
        static func * (a: Point,s: Float)->Point{Point(a.x*s,a.y*s,a.z*s)}
        static func / (a: Point,s: Float)->Point{a*(1/s)}
        var length: Float { sqrt(x*x+y*y+z*z) }
        func dot(_ other:Point)->Float{x*other.x+y*other.y+z*other.z}
        var inWorkspace:Bool{
            x.isFinite && y.isFinite && z.isFinite &&
            abs(x)<=1.000001 && abs(y)<=1.000001 && abs(z)<=1.000001
        }
    }

    enum Rejection: String, Error, Equatable {
        case notClaimed, invalidInput, unsafeRequest, missingHand, multipleHands
        case referenceFrame, unknownPhrase, unknownPosition, contradictory, invalidAmount
        case outsideWorkspace, noMovement, tooManyWaypoints, tooComplex

        var messageZH:String {
            switch self {
            case .notClaimed:return "请先明确说“空间动作”或“空间练习”。"
            case .invalidInput:return "这条空间指令包含无法安全识别的格式。"
            case .unsafeRequest:return "空间指令只处理单手的局部移动，请单独说需要画出的路径。"
            case .missingHand:return "请明确用星芽的左手还是右手。"
            case .multipleHands:return "一次空间练习只指定一只手。"
            case .referenceFrame:return "请明确使用星芽自身视角，或面向星芽的观众视角。"
            case .unknownPhrase:return "我无法确定这一步空间移动，请说向哪里移动或到哪个位置。"
            case .unknownPosition:return "我没有识别出这个胸前局部位置。"
            case .contradictory:return "这一步有冲突的方向或参照，请明确一个方向。"
            case .invalidAmount:return "移动距离需要是一个明确的小范围数值或“一点”等量词。"
            case .outsideWorkspace:return "路径超出胸前的局部工作空间，请减小距离。"
            case .noMovement:return "这条路径没有有效的移动。"
            case .tooManyWaypoints:return "这条路径的步骤太多，请分成两条空间指令。"
            case .tooComplex:return "这条路径暂时无法在安全的速度与时长内完成。"
            }
        }
        var messageEN:String {
            switch self {
            case .notClaimed:return "Start with “space move” or “air path”."
            case .invalidInput:return "I couldn't safely parse that spatial instruction."
            case .unsafeRequest:return "Spatial instructions describe one hand's local movement. Please give the path on its own."
            case .missingHand:return "Which of my hands, left or right?"
            case .multipleHands:return "Please choose one hand for this path."
            case .referenceFrame:return "Choose my own left/right or a viewer facing me."
            case .unknownPhrase:return "I couldn't determine that movement. Tell me a direction or a destination."
            case .unknownPosition:return "I don't recognize that chest-local position."
            case .contradictory:return "The directions or references conflict. Please specify one."
            case .invalidAmount:return "Please use a small explicit distance or a phrase such as “a bit”."
            case .outsideWorkspace:return "That path exceeds my local workspace. Please reduce the distance."
            case .noMovement:return "That path contains no meaningful movement."
            case .tooManyWaypoints:return "That path has too many steps. Split it into two spatial instructions."
            case .tooComplex:return "I can't complete that path within the current movement limits."
            }
        }
    }

    struct Plan {
        let hand: Hand
        let view: View
        /// Logical endpoints, in order, including the initial point.
        let points: [Point]
        /// Actual rounded geometry sampled by arc length.
        let path: [Point]
        let startIsExplicit: Bool
        let containsArc: Bool
        let duration: Double
        let explanationZH: String
        let explanationEN: String
        var start:Point { points[0] }
        var end:Point { points.last! }

        private let track: Track
        private let timeScale: Double
        fileprivate init(hand:Hand,view:View,points:[Point],track:Track,explicit:Bool,arc:Bool) {
            self.hand=hand;self.view=view;self.points=points;path=track.points
            startIsExplicit=explicit;containsArc=arc;self.track=track
            timeScale=max(1,0.75/track.duration)
            duration=track.duration*timeScale
            let zhPerspective = view == .actor
                ? "左右方位按星芽自己的身体左右。"
                : "左右方位按您正对星芽时看到的左右。"
            let enPerspective = view == .actor
                ? "Left and right positions use my own body perspective."
                : "Left and right positions use your view while facing me."
            let zhHand=hand == .left ? "左手":"右手"
            let enHand=hand == .left ? "left hand":"right hand"
            let zhStart=explicit ? "从指定局部起点":"从胸前中性局部起点"
            let enStart=explicit ? "from the specified local start":"from the neutral chest-local point"
            let zhArc=arc ? "含弧线的":""
            let enArc=arc ? " including an arc":""
            let zhBend=arc ? "未指定拱向的弧线默认向上，近垂直的弧线默认向这只手的外侧拱。":""
            let enBend=arc ? " An unspecified arc bends upward, or outward for a nearly vertical chord.":""
            explanationZH="使用星芽解剖上的\(zhHand)。\(zhPerspective)局部 x 向这只手的身体外侧为正，y 向上，z 向星芽身体前方。向外和向内始终按身体算。\(zhStart)按顺序移动 \(points.count-1) 段\(zhArc)路径，拐点作平滑过渡。\(zhBend)"
            explanationEN="Using my anatomical \(enHand). \(enPerspective) Local x is outward from this hand's side of my body, y is up, and z is forward from my body. Outward and inward always refer to my body. I move \(enStart) through \(points.count-1) ordered segments\(enArc), with smoothly rounded turns.\(enBend)"
        }

        func sample(_ seconds:Double)->Point {
            guard seconds.isFinite,seconds>0 else{return start}
            if seconds>=duration{return end}
            return track.sample(seconds/timeScale)
        }
    }

    /// Claims malformed as well as valid commands with an explicit prefix.
    /// A caller should keep any claimed rejection in this local handler.
    static func claims(_ text:String)->Bool { claimed(text) != nil }

    static func parse(_ text:String)->Result<Plan,Rejection>{
        guard let (language,initial)=claimed(text) else{return .failure(.notClaimed)}
        do {
            guard (1...240).contains(text.count),text.utf8.count<=720,
                  !text.unicodeScalars.contains(where:{
                      CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
                  }),
                  !text.contains("\u{E000}") else{throw Rejection.invalidInput}
            let normalized=normalizeBody(initial,language)
            guard !normalized.isEmpty,!unsafe(normalized,language) else{throw Rejection.unsafeRequest}
            var body=normalized
            var selectedView:View?
            if let (view,rest)=consumeView(body,language){selectedView=view;body=rest}
            let (hand,afterHand)=try consumeHand(body,language)
            body=afterHand
            if let (view,rest)=consumeView(body,language){
                guard selectedView==nil else{throw Rejection.referenceFrame}
                selectedView=view;body=rest
            }
            let view=selectedView ?? .actor
            if containsOtherHand(body,language){throw Rejection.multipleHands}
            if containsViewWords(body,language){throw Rejection.referenceFrame}
            let parts=try splitClauses(body,language)
            var builder=Builder(hand:hand,view:view,language:language)
            for part in parts {try builder.consume(part)}
            return .success(try builder.finish())
        }catch let rejection as Rejection{return .failure(rejection)}
        catch{return .failure(.invalidInput)}
    }

    private enum Language {case zh,en}
    private static let chinesePrefixes=["空间练习","空间动作","空间指令","空间路径","空间运动","空间移动"]
    private static let englishPrefixes=["spatial instruction","spatial practice","spatial movement","space movement",
                                         "spatial action","spatial move","space move","air path","air motion"]
    private static func claimed(_ raw:String)->(Language,String)?{
        let original=raw.precomposedStringWithCanonicalMapping.trimmingCharacters(in:.whitespacesAndNewlines)
        var zh=original.replacingOccurrences(of:#"\s+"#,with:"",options:.regularExpression)
        if zh.hasPrefix("星芽"){zh=dropLeadingSeparators(String(zh.dropFirst(2)))}
        if zh.hasPrefix("请"){zh=dropLeadingSeparators(String(zh.dropFirst()))}
        for p in chinesePrefixes where zh.hasPrefix(p){
            return (.zh,dropLeadingSeparators(String(zh.dropFirst(p.count))))
        }
        var en=original.lowercased().replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
        if let remainder=afterPrefix(en,"xingya",language:.en){en=dropLeadingSeparators(remainder)}
        if let remainder=afterPrefix(en,"please",language:.en){en=dropLeadingSeparators(remainder)}
        for p in englishPrefixes {
            if let remainder=afterPrefix(en,p,language:.en){return (.en,dropLeadingSeparators(remainder))}
        }
        return nil
    }
    private static func afterPrefix(_ input:String,_ prefix:String,language:Language)->String?{
        guard input.hasPrefix(prefix) else{return nil}
        let rest=String(input.dropFirst(prefix.count))
        if language == .en,let c=rest.first,c.isLetter || c.isNumber || c=="-" || c=="_" {return nil}
        return rest
    }
    private static func dropLeadingSeparators(_ s:String)->String {
        String(s.drop(while:{$0.isWhitespace || ",，:：;；".contains($0)}))
    }
    private static func normalizeBody(_ s:String,_ lang:Language)->String{
        var text=s.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of:"，",with:",").replacingOccurrences(of:"；",with:";")
            .replacingOccurrences(of:"：",with:":").replacingOccurrences(of:"（",with:"(")
            .replacingOccurrences(of:"）",with:")").replacingOccurrences(of:"。",with:".")
            .replacingOccurrences(of:"！",with:"!").replacingOccurrences(of:"’",with:"'")
        if lang == .zh{text=text.replacingOccurrences(of:#"\s+"#,with:"",options:.regularExpression)}
        else{text=text.lowercased().replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)}
        text=text.trimmingCharacters(in:.whitespaces)
        while let last=text.last, last=="." || last=="!" {text.removeLast();text=text.trimmingCharacters(in:.whitespaces)}
        return text
    }
    private static func regex(_ text:String,_ pattern:String)->[String]?{
        guard let re=try? NSRegularExpression(pattern:pattern),
              let m=re.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) else{return nil}
        return (0..<m.numberOfRanges).map{
            guard let r=Range(m.range(at:$0),in:text) else{return ""}
            return String(text[r])
        }
    }
    private static func has(_ text:String,_ pattern:String)->Bool{
        text.range(of:pattern,options:.regularExpression) != nil
    }
    private static func unsafe(_ text:String,_ lang:Language)->Bool{
        if text.contains("?") || text.contains("？") || text.contains("@") || text.contains("/") ||
           text.contains("\\") || text.contains("`") || text.contains("#") || text.contains("=") ||
           text.contains("[") || text.contains("]") || text.contains("{") || text.contains("}"){
            return true
        }
        let veto=lang == .zh
            ? #"不要|不许|禁止|不准|不能|不用|不需要|别|停止|停下|取消|如何|怎么|为什么|是否|能否|吗$|呢$|文件|路径文件|脚本|代码|命令|工具|浏览器|网页|链接|下载|上传|删除|保存|运行|执行|打开|账号|密码|摄像头|麦克风|鼠标|键盘|点击|触发|支付|转账|攻击|打人|武器|剑|刀|记录|日志"#
            : #"\b(?:not|never|don't|cannot|can't|avoid|instead|cancel|stop|why|how|what|whether|explain|file|folder|directory|tool|script|code|command|terminal|shell|browser|website|url|link|download|upload|delete|save|run|execute|open|password|camera|microphone|mouse|keyboard|click|attack|hurt|weapon|pay|transfer|record|log)\b"#
        return has(text,veto)
    }

    private static let zhActorViews=["从星芽自己的视角看","从星芽自己的视角","按星芽自己的视角","以星芽自己的视角",
                                     "按你自己的视角","从你自己的视角看","从你自己的视角","用你自己的视角",
                                     "以角色自己的视角","按角色视角","角色视角","星芽视角","自身视角","自己的视角",
                                     "按你自己的左右","按星芽的左右"]
    private static let zhViewerViews=["按观众面向星芽的视角","从观众正对星芽的视角看","从观众正对星芽的视角",
                                      "按我正对你的视角","从我正对你的视角看","从我正对你的视角",
                                      "按照我面对你的视角","按我的正面观察视角","按面向星芽的观众视角",
                                      "从观众视角","按观众视角","观众视角","观察者视角","正面观察视角","按我的视角","从我的视角看","从我的视角","我的视角"]
    private static let enActorViews=["from xingya's own perspective","from xingya's perspective","from your own perspective",
                                     "from your perspective","from the actor's perspective",
                                     "from actor view","from the actor view","actor perspective","actor view","body view"]
    private static let enViewerViews=["from the viewer's facing view","from viewer's facing view","from the viewer's facing perspective",
                                      "from a viewer facing you","from a viewer facing xingya","from my perspective facing you",
                                      "from my facing perspective","from the viewer's perspective","from viewer perspective",
                                      "viewer facing view","viewer-facing view","viewer perspective","viewer view","from my perspective","from my view","my view"]
    private static func consumeView(_ text:String,_ lang:Language)->(View,String)?{
        let a=lang == .zh ? zhActorViews:enActorViews,b=lang == .zh ? zhViewerViews:enViewerViews
        let views=(a.map{($0,View.actor)}+b.map{($0,View.viewerFacing)}).sorted{$0.0.count>$1.0.count}
        for (word,view) in views{
            if let rest=afterPrefix(text,word,language:lang){return(view,dropLeadingSeparators(rest))}
        }
        return nil
    }
    private static func containsViewWords(_ text:String,_ lang:Language)->Bool{
        has(text,lang == .zh ? #"视角|观察者|观众|我的左|我的右|你的左边|你的右边"# :
            #"\b(?:perspective|viewer|viewpoint|my\s+left|my\s+right)\b"#)
    }
    private static func consumeHand(_ text:String,_ lang:Language)throws->(Hand,String){
        let pattern=lang == .zh
            ? #"^(?:请|麻烦你|帮我)?(?:让|使用|用|把)?(?:星芽的|你的)?(左手|右手|左边的手|右边的手|左臂|右臂|左胳膊|右胳膊)(.*)$"#
            : #"^(?:please\s+)?(?:(?:use|move|guide|with)\s+)?(?:your\s+|the\s+|xingya's\s+)?(left|right)(?:\s+|-)(?:hand|arm)(?=$|[\s,:;])(.*)$"#
        guard let g=regex(text,pattern) else{
            if has(text,lang == .zh ? #"双手|两手|左右手"# : #"\b(?:both\s+hands|both\s+arms|two\s+hands)\b"#){throw Rejection.multipleHands}
            throw Rejection.missingHand
        }
        let hand=(g[1].hasPrefix("左") || g[1]=="left") ? Hand.left:.right
        return(hand,dropLeadingSeparators(g[2]))
    }
    private static func containsOtherHand(_ text:String,_ lang:Language)->Bool{
        has(text,lang == .zh ? #"左手|右手|左臂|右臂|双手|两手|另一只手|左右手|左胳膊|右胳膊"# :
            #"\b(?:left|right|both|other|another|two)\s+(?:hands?|arms?)\b"#)
    }

    private static func splitClauses(_ raw:String,_ lang:Language)throws->[String]{
        var text=raw.trimmingCharacters(in:.whitespaces)
        if lang == .zh,text.hasPrefix("先"){text=dropLeadingSeparators(String(text.dropFirst()))}
        if lang == .en,let rest=afterPrefix(text,"first",language:lang){text=dropLeadingSeparators(rest)}
        guard !text.isEmpty else{throw Rejection.noMovement}
        // Keep coordinate commas inside a single clause; parentheses are
        // subsequently accepted only by the constrained coordinate grammar.
        var protected="",depth=0
        for c in text{
            if c=="("{guard depth==0 else{throw Rejection.invalidInput};depth=1;protected.append(c)}
            else if c==")"{guard depth==1 else{throw Rejection.invalidInput};depth=0;protected.append(c)}
            else if c=="," && depth==1{protected.append("\u{E000}")}
            else{protected.append(c)}
        }
        guard depth==0 else{throw Rejection.invalidInput}
        let sep=lang == .zh
            ? #"(?:(?:,|;)\s*)?(?:(?:然后|接着|接下来|随后|之后|最后)再?|再)(?:\s*[,;])?|[,;]"#
            : #"(?:(?:,|;)\s*)?\b(?:and\s+then|after\s+that|followed\s+by|then|next|finally)\b(?:\s*[,;])?|[,;]"#
        let re=try NSRegularExpression(pattern:sep)
        let matches=re.matches(in:protected,range:NSRange(protected.startIndex...,in:protected))
        var parts:[String]=[],cursor=protected.startIndex
        func unprotect(_ s:Substring)->String{
            String(s).replacingOccurrences(of:"\u{E000}",with:",").trimmingCharacters(in:.whitespaces)
        }
        for m in matches{
            guard let range=Range(m.range,in:protected) else{throw Rejection.invalidInput}
            let part=unprotect(protected[cursor..<range.lowerBound])
            guard !part.isEmpty else{throw Rejection.unknownPhrase}
            parts.append(part);cursor=range.upperBound
        }
        let tail=unprotect(protected[cursor...])
        guard !tail.isEmpty else{throw Rejection.unknownPhrase}
        parts.append(tail)
        guard parts.count<=8 else{throw Rejection.tooManyWaypoints}
        return parts
    }

    // MARK: bounded spatial vocabulary

    private enum AxisWord {case left,right,out,inward,up,down,front,back}
    private static func direction(_ raw:String,_ lang:Language,hand:Hand,view:View)throws->Point{
        var words:[AxisWord]=[]
        var diagonal=false
        if lang == .zh{
            var s=raw
            if s.hasPrefix("斜"){diagonal=true;s.removeFirst()}
            for (phrase,token) in [("左边","左"),("右边","右"),("外侧","外"),("内侧","内"),("里面","内"),
                                   ("前面","前"),("后面","后"),("上面","上"),("下面","下")]{
                s=s.replacingOccurrences(of:phrase,with:token)
            }
            if s.hasPrefix("正"){s.removeFirst()}
            let suffixes=["方向","一侧","边上","边","侧","方","角","的位置"]
            for suffix in suffixes where s.hasSuffix(suffix){s=String(s.dropLast(suffix.count));break}
            if ["中上","上中"].contains(s){s="上"}
            if ["中下","下中"].contains(s){s="下"}
            if ["左中","中左"].contains(s){s="左"}
            if ["右中","中右"].contains(s){s="右"}
            let table:[Character:AxisWord]=["左":.left,"右":.right,"外":.out,"内":.inward,"里":.inward,
                                                  "上":.up,"下":.down,"高":.up,"低":.down,"前":.front,"后":.back]
            guard (1...3).contains(s.count) else{throw Rejection.unknownPhrase}
            for c in s{guard let w=table[c] else{throw Rejection.unknownPhrase};words.append(w)}
        }else{
            var s=raw.trimmingCharacters(in:.whitespaces)
            if s.hasPrefix("the "){s=String(s.dropFirst(4))}
            if s.hasPrefix("diagonally "){diagonal=true;s=String(s.dropFirst("diagonally ".count))}
            if ["away from your body","away from the body","away from my body"].contains(s){s="outward"}
            if ["toward your body","towards your body","toward the body","towards the body"].contains(s){s="inward"}
            s=s.replacingOccurrences(of:"-",with:" ")
            var tokens=s.split(separator:" ").map(String.init)
            if let last=tokens.last,["corner","edge","side","position","point"].contains(last){tokens.removeLast()}
            let table:[String:AxisWord]=["left":.left,"right":.right,"out":.out,"outward":.out,"outwards":.out,"outside":.out,
                                            "in":.inward,"inward":.inward,"inwards":.inward,"inside":.inward,
                                            "up":.up,"upward":.up,"upwards":.up,"top":.up,"upper":.up,"higher":.up,
                                            "down":.down,"downward":.down,"downwards":.down,"bottom":.down,"lower":.down,
                                            "front":.front,"forward":.front,"forwards":.front,"ahead":.front,
                                            "back":.back,"backward":.back,"backwards":.back,"rear":.back]
            guard !tokens.isEmpty,tokens.first != "and",tokens.last != "and" else{throw Rejection.unknownPhrase}
            var lastAnd=false
            for token in tokens{
                if token=="and"{guard !lastAnd else{throw Rejection.unknownPhrase};lastAnd=true;continue}
                guard let w=table[token] else{throw Rejection.unknownPhrase}
                words.append(w);lastAnd=false
            }
            guard (1...3).contains(words.count) else{throw Rejection.unknownPhrase}
        }
        if diagonal && words.count<2{throw Rejection.contradictory}
        var x:Float?,y:Float?,z:Float?
        let handSign:Float=hand == .right ? 1:-1
        let viewSign:Float=view == .actor ? 1:-1
        for word in words{
            switch word{
            case .left,.right,.out,.inward:
                guard x==nil else{throw Rejection.contradictory}
                switch word{
                case .left:x = -handSign*viewSign
                case .right:x = handSign*viewSign
                case .out:x=1
                default:x = -1
                }
            case .up,.down:
                guard y==nil else{throw Rejection.contradictory};y=word == .up ? 1:-1
            case .front,.back:
                guard z==nil else{throw Rejection.contradictory};z=word == .front ? 1:-1
            }
        }
        return Point(x ?? 0,y ?? 0,z ?? 0)
    }

    private static let number=#"[-+]?(?:[0-9]{1,2}(?:\.[0-9]{1,3})?|\.[0-9]{1,3})"#
    private static func location(_ raw:String,_ lang:Language,hand:Hand,view:View,start:Point)throws->Point{
        var s=raw.trimmingCharacters(in:.whitespaces)
        let aliases:[String:String] = lang == .zh
            ? ["底部":"下","最下面":"下","最下方":"下","最底下":"下","最底部":"下","最低处":"下","底端":"下",
               "顶端":"上","顶部":"上","最上面":"上","最上方":"上","最高处":"上","顶部中间":"上",
               "上边中间":"上","上方中间":"上","上方中央":"上","中间上方":"上","中上方":"上",
               "下边中间":"下","下方中间":"下","下方中央":"下","中间下方":"下","中下方":"下","底部中间":"下",
               "最左边":"左","左端":"左","左边缘":"左","左侧中间":"左","左边中间":"左",
               "最右边":"右","右端":"右","右边缘":"右","右侧中间":"右","右边中间":"右"]
            : ["upper center":"up","upper centre":"up","upper middle":"up","top center":"up","top centre":"up","top middle":"up",
               "center top":"up","centre top":"up","middle top":"up","very top":"up","topmost point":"up","highest point":"up",
               "lower center":"down","lower centre":"down","lower middle":"down","bottom center":"down","bottom centre":"down","bottom middle":"down",
               "center bottom":"down","centre bottom":"down","middle bottom":"down","very bottom":"down","bottommost point":"down","lowest point":"down",
               "middle left":"left","center left":"left","centre left":"left","left center":"left","left centre":"left","far left":"left","leftmost point":"left",
               "middle right":"right","center right":"right","centre right":"right","right center":"right","right centre":"right","far right":"right","rightmost point":"right"]
        let aliasKey=lang == .en && s.hasPrefix("the ") ? String(s.dropFirst(4)):s
        if let alias=aliases[aliasKey]{s=alias}
        let zeroWords=lang == .zh
            ? ["中间","正中","正中间","正中央","中心","中心点","中央","胸前","胸前中间","胸前中央","胸前中心","胸前正中","中点","原点","中性点","中性位置"]
            : ["center","centre","middle","the center","the centre","the middle","neutral","neutral point","chest center","chest centre","center of your chest","in front of your chest"]
        let startWords=lang == .zh
            ? ["起点","开始的位置","原来的起点","原来的点","原来的位置","一开始的位置","一开始的点","最初的位置","最初的点","起始点","起始位置","原位"]
            : ["start","the start","starting point","the starting point","my starting point","starting position","the starting position",
               "original point","the original point","original position","the original position","initial point","the initial point","initial position","the initial position",
               "where you started","where you began","the point you started from"]
        if zeroWords.contains(s){return .zero}
        if startWords.contains(s){return start}
        let n=number
        let coordinatePrefix=lang == .zh ? #"(?:局部坐标|局部点)"# : #"(?:local point|local coordinates?)\s*"#
        let coordinatePattern="^"+coordinatePrefix+"\\(\\s*("+n+")\\s*,\\s*("+n+")\\s*,\\s*("+n+")\\s*\\)$"
        if let g=regex(s,coordinatePattern),let x=Float(g[1]),let y=Float(g[2]),let z=Float(g[3]){
            let p=Point(x,y,z)
            guard p.inWorkspace else{throw Rejection.outsideWorkspace};return p
        }
        if s.contains("(") || s.contains(")") {throw Rejection.unknownPosition}
        do{
            let d=try direction(s,lang,hand:hand,view:view)
            return Point(d.x*0.65,d.y*0.65,d.z*0.55)
        }catch Rejection.contradictory{throw Rejection.contradictory}
        catch{throw Rejection.unknownPosition}
    }

    private static func relative(_ raw:String,_ lang:Language,hand:Hand,view:View)throws->Point{
        var s=raw.trimmingCharacters(in:.whitespaces),amount:Float?
        let magnitudes:[(String,Float)] = lang == .zh
            ? [("一点点",0.18),("一点儿",0.18),("一小步",0.18),("一小格",0.18),("稍微",0.18),("稍稍",0.18),("稍许",0.18),("略微",0.18),("一丁点",0.18),
               ("小幅",0.18),("一点",0.18),("少许",0.18),("一些",0.18),("半格",0.18),("半步",0.18),
               ("多一点",0.52),("大一点",0.52),("大幅",0.52),("一大步",0.52),("一大格",0.52),
               ("一格",0.35),("一步",0.35),("两格",0.65),("二格",0.65),("两步",0.65),("二步",0.65)]
            : [("a little bit",0.18),("a tiny bit",0.18),("just a bit",0.18),("only a little",0.18),("a little more",0.18),("slightly more",0.18),
               ("a small step",0.18),("half a step",0.18),("a little",0.18),("a bit",0.18),
               ("slightly",0.18),("a touch",0.18),("a big step",0.52),("a large step",0.52),("a lot",0.52),
               ("farther",0.52),("further",0.52),("one step",0.35),("two steps",0.65)]
        let sorted=magnitudes.sorted{$0.0.count>$1.0.count}
        func setAmount(_ value:Float)throws{
            guard amount==nil else{throw Rejection.invalidAmount};amount=value
        }
        func stripMagnitudePrefix()throws{
            for (word,value) in sorted{
                if let rest=afterPrefix(s,word,language:lang),!rest.isEmpty{
                    try setAmount(value);s=rest.trimmingCharacters(in:.whitespaces);return
                }
            }
        }
        func stripMagnitudeSuffix()throws{
            for (word,value) in sorted where s.hasSuffix(word){
                let prefix=String(s.dropLast(word.count))
                if lang == .en && !prefix.isEmpty && prefix.last?.isWhitespace != true{continue}
                guard !prefix.isEmpty else{continue}
                try setAmount(value);s=prefix.trimmingCharacters(in:.whitespaces);return
            }
        }
        if lang == .zh{
            try stripMagnitudePrefix()
            if let g=regex(s,#"^(?:移动|移|伸|抬|收)?斜(?:着)?(?:向|往|朝)(.+)$"#){s="斜"+g[1]}
            else if let g=regex(s,#"^(?:移动|移|伸|抬|收)?(?:向|往|朝)(.+)$"#){s=g[1]}
            else if let g=regex(s,#"^(?:抬高|抬起)(.*)$"#){s="上"+g[1]}
            else if let g=regex(s,#"^(?:降低|放低)(.*)$"#){s="下"+g[1]}
            try stripMagnitudePrefix();try stripMagnitudeSuffix()
            if let g=regex(s,"^(.+?)("+number+")(?:单位)?$"){
                guard let value=Float(g[2]),(0.05...0.70).contains(value) else{throw Rejection.invalidAmount}
                try setAmount(value);s=g[1]
            }
            if s.hasSuffix("移动"),s.count>2{s=String(s.dropLast(2))}
            else if let last=s.last,"移伸抬收走".contains(last),s.count>1{s.removeLast()}
        }else{
            try stripMagnitudePrefix()
            if let g=regex(s,#"^(?:move|go|reach|shift|extend|bring|take)\s+(.+)$"#){s=g[1]}
            else if let g=regex(s,#"^(?:raise|lift)(?:\s+(?:up|upward|upwards))?(?:\s+(.*))?$"#){s="up"+(g[1].isEmpty ? "":" "+g[1])}
            else if let g=regex(s,#"^lower(?:\s+(?:down|downward|downwards))?(?:\s+(.*))?$"#){s="down"+(g[1].isEmpty ? "":" "+g[1])}
            try stripMagnitudePrefix();try stripMagnitudeSuffix()
            if let g=regex(s,"^(.+?)\\s+("+number+")(?:\\s+units?)?$"){
                guard let value=Float(g[2]),(0.05...0.70).contains(value) else{throw Rejection.invalidAmount}
                try setAmount(value);s=g[1]
            }
            if ["toward your body","towards your body","toward the body","towards the body"].contains(s){s="inward"}
            else if let g=regex(s,#"^(?:to|toward|towards)\s+(.+)$"#){s=g[1]}
        }
        // A named corner or edge denotes an absolute destination. Do not
        // silently turn an unparsed destination into a relative increment.
        if has(s,lang == .zh ? #"角|边缘"# : #"\b(?:corner|edge)\b"#){throw Rejection.unknownPhrase}
        let d=try direction(s,lang,hand:hand,view:view)
        guard d.length>0 else{throw Rejection.noMovement}
        return d/d.length*(amount ?? 0.35)
    }

    // MARK: statements and geometry construction

    private enum Segment {case line(Point),arc(Point,Point)}
    private struct Builder {
        let hand:Hand
        let view:View
        let language:Language
        var points:[Point]=[.zero]
        var segments:[Segment]=[]
        var exactPoints:[Point]=[]
        var explicit=false
        var hasArc=false
        var current:Point{points.last!}
        func loc(_ s:String)throws->Point{
            try location(s,language,hand:hand,view:view,start:points[0])
        }
        mutating func setStart(_ p:Point)throws{
            guard !explicit,segments.isEmpty else{throw Rejection.contradictory}
            guard p.inWorkspace else{throw Rejection.outsideWorkspace}
            explicit=true;points[0]=p
        }
        mutating func append(_ p:Point,bend:String?=nil,exact:Bool=true)throws{
            guard p.inWorkspace else{throw Rejection.outsideWorkspace}
            guard (p-current).length>=0.015 else{throw Rejection.noMovement}
            guard points.count<8 else{throw Rejection.tooManyWaypoints}
            if let bend=bend{
                let chord=p-current,unit=chord/chord.length
                let preferred:Point
                if bend.isEmpty{
                    // Default arc bends upward in the chest plane. For a
                    // nearly vertical chord, bend toward this hand's exterior.
                    preferred=abs(unit.y)<0.88 ? Point(0,1,0):Point(1,0,0)
                }else{
                    preferred=try direction(bend,language,hand:hand,view:view)
                }
                let perpendicular=preferred-unit*preferred.dot(unit)
                guard perpendicular.length>0.1 else{throw Rejection.contradictory}
                let normal=perpendicular/perpendicular.length,mid=(current+p)*0.5
                var size=min(0.42,max(0.12,chord.length*0.42))
                var control=mid+normal*size
                while !control.inWorkspace && size>=0.07{size*=0.82;control=mid+normal*size}
                guard size>=0.06,control.inWorkspace else{throw Rejection.outsideWorkspace}
                segments.append(.arc(control,p));hasArc=true
            }else{segments.append(.line(p))}
            points.append(p)
            if exact{exactPoints.append(p)}
        }
        mutating func vertical(_ target:Point,up:Bool)throws{
            let difference=target.y-current.y
            guard up ? difference>0.015:difference < -0.015 else{throw Rejection.contradictory}
            try append(target)
        }
        mutating func consume(_ input:String)throws{
            var s=input
            if language == .zh,s.hasPrefix("先"){s=String(s.dropFirst())}
            if language == .en,let rest=afterPrefix(s,"first",language:.en){s=dropLeadingSeparators(rest)}
            let casualReturn=language == .zh
                ? ["退回来","退回去","收回来","收回去","返回来","回来","回去"]
                : ["come back","go back","return","return back","come back again"]
            if casualReturn.contains(s){
                // A single previous move makes a return target determinate.
                // In a multi-leg path the previous point and initial point
                // differ, so the user must explicitly name the return point.
                guard segments.count==1 else{throw Rejection.contradictory}
                try append(points[0]);return
            }
            if language == .zh{
                if ["回原位","恢复原位","收回原位"].contains(s){try append(points[0]);return}
                let arcDescriptor=#"(?:沿(?:着)?|画(?:一条)?|走(?:一条)?)(?:(?:向)([左右上下前后外内])(?:拱|弯|凸)(?:的)?)?弧(?:线|形)?"#
                if let g=regex(s,"^从(.+?)"+arcDescriptor+"到(.+)$"){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[3]);try append(b,bend:g[2]);return
                }
                if let g=regex(s,#"^从(.+?)(?:经过|经由|经)(.+?)(?:移动到|移到|伸到|走到|到达|到)(.+)$"#){
                    let a=try loc(g[1]);try setStart(a)
                    let b=try loc(g[2]),c=try loc(g[3]);try append(b);try append(c);return
                }
                if let g=regex(s,#"^从(.+?)(?:经过|经由|经)(.+)$"#),!g[2].contains("到"){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[2]);try append(b);return
                }
                if let g=regex(s,#"^从(.+?)(抬起到|抬到|提高到|放低到|降到)(.+)$"#){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[3])
                    try vertical(b,up:g[2].hasPrefix("抬") || g[2].hasPrefix("提"));return
                }
                let destinationConnector=#"(?:一直到|直到|移动到|移到|伸到|走到|挪到|滑到|放到|到达|到)"#
                if let g=regex(s,"^从(.+?)"+destinationConnector+"(.+?)"+arcDescriptor+"$"){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[2]);try append(b,bend:g[3]);return
                }
                if let g=regex(s,"^从(.+?)"+destinationConnector+"(.+)$"){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[2]);try append(b);return
                }
                if let g=regex(s,#"^从(.+?)(?:向|往|朝)(.+?(?:角|中心|中央|中间)|最上面|最下面|最上方|最下方|最高处|最低处|顶部|底部|顶端|底端|最左边|最右边|左边缘|右边缘)(?:移动|移|走|伸)?$"#){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[2]);try append(b);return
                }
                if let g=regex(s,#"^从(.+?)(?:开始|出发|起步)?$"#){
                    let a=try loc(g[1]);try setStart(a);return
                }
                if let g=regex(s,"^"+arcDescriptor+"到(.+)$"){
                    let target=try loc(g[2]);try append(target,bend:g[1]);return
                }
                if let g=regex(s,#"^(?:经过|经由|经)(.+)$"#){
                    guard explicit,segments.isEmpty else{throw Rejection.contradictory}
                    let target=try loc(g[1]);try append(target);return
                }
                if let g=regex(s,#"^(抬起到|抬到|提高到|放低到|降到)(.+)$"#){
                    let target=try loc(g[2]);try vertical(target,up:g[1].hasPrefix("抬") || g[1].hasPrefix("提"));return
                }
                if let g=regex(s,#"^(?:收回到|退回到|放回到|收回至|退回至|放回至|收回|退回|放回|移动到|移到|伸到|挪到|滑到|放到|到达|走到|回到|返回到|返回|回|到)(.+)$"#){
                    let target=try loc(g[1]);try append(target);return
                }
                if let g=regex(s,#"^(?:移动|移|伸|走)?(?:向|往|朝)(最上面|最下面|最上方|最下方|最高处|最低处|顶部|底部|顶端|底端|最左边|最右边)$"#){
                    let target=try loc(g[1]);try append(target);return
                }
                if let g=regex(s,#"^(?:移动|移|伸|抬|走)?(?:向|往|朝)(.+角)$"#){let target=try loc(g[1]);try append(target);return}
                if s.hasSuffix("角") && !has(s,#"向|往|朝|移|伸"#){
                    let target=try loc(s);try append(target);return
                }
            }else{
                if s.hasPrefix("starting from "){s=String(s.dropFirst("starting ".count))}
                if let g=regex(s,#"^(?:start|starting) at (.+?) and (?:end|ending) at (.+)$"#){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[2]);try append(b);return
                }
                if let g=regex(s,#"^(?:start|starting) at (.+)$"#){
                    let a=try loc(g[1]);try setStart(a);return
                }
                let arcDescriptor=#"(?:along|in|on)\s+(?:an?\s+)?(?:(?:smooth|gentle)\s+)?(?:(upward|downward|forward|backward|outward|inward|leftward|rightward)\s+)?(?:(?:smooth|gentle)\s+)?arc"#
                if let g=regex(s,"^from (.+?) "+arcDescriptor+" to (.+)$"){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[3]);try append(b,bend:arcDirection(g[2]));return
                }
                if let g=regex(s,#"^from (.+?) (?:curve|arc) to (.+)$"#){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[2]);try append(b,bend:"");return
                }
                if let g=regex(s,#"^from (.+?) (?:via|through) (.+?) to (.+)$"#){
                    let a=try loc(g[1]);try setStart(a)
                    let b=try loc(g[2]),c=try loc(g[3]);try append(b);try append(c);return
                }
                if let g=regex(s,#"^from (.+?) (?:via|through) (.+)$"#),!g[2].contains(" to "){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[2]);try append(b);return
                }
                if let g=regex(s,"^from (.+?) to (.+?) "+arcDescriptor+"$"){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[2]);try append(b,bend:arcDirection(g[3]));return
                }
                if let g=regex(s,#"^from (.+?) (up|down) to (.+)$"#){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[3]);try vertical(b,up:g[2]=="up");return
                }
                if let g=regex(s,#"^from (.+?) (?:over to|across to|to) (.+)$"#){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[2]);try append(b);return
                }
                if let g=regex(s,#"^from (.+?) (?:toward|towards) (.+(?:corner|edge)|(?:the )?(?:top center|bottom center|upper center|lower center|top centre|bottom centre|upper centre|lower centre|top middle|bottom middle|upper middle|lower middle|center left|center right|centre left|centre right|middle left|middle right|very top|very bottom|highest point|lowest point|far left|far right))$"#){
                    let a=try loc(g[1]);try setStart(a);let b=try loc(g[2]);try append(b);return
                }
                if let g=regex(s,#"^from (.+?)(?: to begin| as a start)?$"#){
                    let target=try loc(g[1]);try setStart(target);return
                }
                if let g=regex(s,"^(?:(?:move|go|reach) )?"+arcDescriptor+" to (.+)$"){
                    let target=try loc(g[2]);try append(target,bend:arcDirection(g[1]));return
                }
                if let g=regex(s,#"^(?:curve|arc) to (.+)$"#){
                    let target=try loc(g[1]);try append(target,bend:"");return
                }
                if let g=regex(s,#"^(?:via|through) (.+)$"#){
                    guard explicit,segments.isEmpty else{throw Rejection.contradictory}
                    let target=try loc(g[1]);try append(target);return
                }
                if let g=regex(s,#"^(?:(?:move|go|reach|shift) )?(up|down) to (.+)$"#){
                    let target=try loc(g[2]);try vertical(target,up:g[1]=="up");return
                }
                if let g=regex(s,#"^(raise|lift)(?: up)? to (.+)$"#){
                    let target=try loc(g[2]);try vertical(target,up:true);return
                }
                if let g=regex(s,#"^lower(?: down)? to (.+)$"#){
                    let target=try loc(g[1]);try vertical(target,up:false);return
                }
                if let g=regex(s,#"^(?:(?:move|go|shift|reach|return|come) )?(?:back to|to) (.+)$"#){
                    let target=try loc(g[1]);try append(target);return
                }
                if let g=regex(s,#"^(?:(?:move|go|reach|shift|extend) )?(?:toward|towards) (.+(?:corner|edge)|(?:the )?(?:center|centre|middle|very top|very bottom|top center|bottom center|upper center|lower center|top middle|bottom middle|center left|center right|middle left|middle right))$"#){
                    let target=try loc(g[1]);try append(target);return
                }
                if s.hasSuffix(" corner") || s.hasSuffix(" edge"){
                    let target=try loc(s);try append(target);return
                }
            }
            let delta=try relative(s,language,hand:hand,view:view)
            try append(current+delta,exact:false)
        }
        private func arcDirection(_ text:String)->String{
            if text=="leftward"{return "left"}
            if text=="rightward"{return "right"}
            return text
        }
        func finish()throws->Plan{
            guard !segments.isEmpty else{throw Rejection.noMovement}
            var geometry:[Point]=[points[0]]
            for segment in segments{
                switch segment{
                case .line(let end):geometry.append(end)
                case .arc(let control,let end):
                    let start=geometry.last!
                    let count=max(16,min(120,Int(ceil(((control-start).length+(end-control).length)/0.025))))
                    for i in 1...count{
                        let t=Float(i)/Float(count),a=1-t
                        geometry.append(start*(a*a)+control*(2*a*t)+end*(t*t))
                    }
                }
            }
            let rounded=roundCorners(geometry,exact:exactPoints)
            guard let track=Track(rounded),track.duration<=12 else{throw Rejection.tooComplex}
            return Plan(hand:hand,view:view,points:points,track:track,explicit:explicit,arc:hasArc)
        }
    }

    private static func roundCorners(_ input:[Point],exact:[Point])->[Point]{
        guard input.count>2 else{return input}
        var out:[Point]=[input[0]]
        for i in 1..<(input.count-1){
            let previous=input[i-1],v=input[i],next=input[i+1]
            if exact.contains(v){out.append(v);continue}
            let a=v-previous,b=next-v,al=a.length,bl=b.length
            guard al>0.00001,bl>0.00001 else{out.append(v);continue}
            let dot=(a/al).dot(b/bl)
            // Exact reversals stay as a stop-and-return point.
            guard dot<0.985,dot > -0.94 else{out.append(v);continue}
            let trim=min(0.12,al*0.28,bl*0.28)
            let enter=v-a/al*trim,leave=v+b/bl*trim
            out.append(enter)
            for j in 1...10{
                let t=Float(j)/10,s=1-t
                out.append(enter*(s*s)+v*(2*s*t)+leave*(t*t))
            }
        }
        out.append(input.last!)
        return out
    }

    /// A local, finite arc-length clock. Speed falls at tight turns and
    /// reversals; each endpoint rests. Cubic controls are kept inside the
    /// cube and common vertex tangents maintain velocity continuity.
    fileprivate struct Track {
        let points:[Point]
        let distances:[Float]
        let speeds:[Float]
        let tangents:[Point]
        let times:[Double]
        var duration:Double{times.last!}
        init?(_ raw:[Point]){
            guard raw.count>=2,raw.allSatisfy(\.inWorkspace) else{return nil}
            // Subdivide each edge, keeping original corner vertices exactly.
            var compact:[Point]=[raw[0]]
            for p in raw.dropFirst(){
                let a=compact.last!,d=p-a,length=d.length
                if length<0.000001{continue}
                let steps=max(1,Int(ceil(length/0.018)))
                for j in 1...steps{
                    compact.append(j==steps ? p:a+d*(Float(j)/Float(steps)))
                }
            }
            guard compact.count>=3,compact.count<=1500 else{return nil}
            var distance:[Float]=[0],dir:[Point]=[]
            for i in 1..<compact.count{
                let d=compact[i]-compact[i-1],ds=d.length
                guard ds>0.0000001 else{return nil}
                distance.append(distance.last!+ds);dir.append(d/ds)
            }
            guard let total=distance.last,total>=0.015,total<=5 else{return nil}
            let cruise:Float=1.30,tangential:Float=3.0,centripetal:Float=3.8
            var v=[Float](repeating:cruise,count:compact.count)
            v[0]=0;v[v.count-1]=0
            var tangent=[Point](repeating:.zero,count:compact.count)
            tangent[0]=dir[0];tangent[tangent.count-1]=dir.last!
            for i in 1..<(compact.count-1){
                let angle=acos(max(-1,min(1,dir[i-1].dot(dir[i]))))
                let ds=(distance[i+1]-distance[i-1])*0.5
                let sum=dir[i-1]+dir[i]
                if angle>2.65 || sum.length<0.12{v[i]=0}
                else{
                    tangent[i]=sum/sum.length
                    if angle>0.001{v[i]=min(v[i],sqrt(centripetal*ds/angle))}
                }
            }
            // Hermite tangents become Bezier controls at ± one third
            // adjacent arc distance. Bound them together to preserve shared
            // derivatives and keep every interpolated point in the cube.
            for i in compact.indices{
                let span=max(i>0 ? distance[i]-distance[i-1]:0,
                             i+1<compact.count ? distance[i+1]-distance[i]:0)/3
                let p=compact[i],t=tangent[i]
                func allowed(_ coordinate:Float,_ direction:Float)->Float{
                    let reach=abs(direction)*span
                    if reach<0.0000001{return 1}
                    return max(0,min(1,(1-abs(coordinate))/reach))
                }
                let scale=min(allowed(p.x,t.x),allowed(p.y,t.y),allowed(p.z,t.z))
                tangent[i]=t*scale
                if scale<0.90{v[i]=min(v[i],cruise*scale)}
            }
            for i in 1..<compact.count{
                let ds=distance[i]-distance[i-1]
                v[i]=min(v[i],sqrt(v[i-1]*v[i-1]+2*tangential*ds))
            }
            for i in stride(from:compact.count-2,through:0,by:-1){
                let ds=distance[i+1]-distance[i]
                v[i]=min(v[i],sqrt(v[i+1]*v[i+1]+2*tangential*ds))
            }
            var clock:[Double]=[0]
            for i in 1..<compact.count{
                let sum=v[i-1]+v[i]
                guard sum>0.000001 else{return nil}
                clock.append(clock.last!+2*Double(distance[i]-distance[i-1])/Double(sum))
            }
            guard clock.last?.isFinite==true else{return nil}
            points=compact;distances=distance;speeds=v;tangents=tangent;times=clock
        }
        func sample(_ t:Double)->Point{
            if t<=0{return points[0]}
            if t>=duration{return points.last!}
            var lo=0,hi=times.count-1
            while lo+1<hi{let mid=(lo+hi)/2;if times[mid]<=t{lo=mid}else{hi=mid}}
            let elapsed=Float(t-times[lo]),interval=Float(times[hi]-times[lo])
            let a=(speeds[hi]-speeds[lo])/interval
            let ds=distances[hi]-distances[lo]
            let u=max(0,min(1,(speeds[lo]*elapsed+0.5*a*elapsed*elapsed)/ds))
            let w=1-u
            let a0=points[lo],a3=points[hi]
            let a1=a0+tangents[lo]*(ds/3),a2=a3-tangents[hi]*(ds/3)
            return a0*(w*w*w)+a1*(3*w*w*u)+a2*(3*w*u*u)+a3*(u*u*u)
        }
    }
}
