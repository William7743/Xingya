import Foundation

/// Only explicit, bounded drawing requests. The glyph itself is one
/// Unicode scalar. The original letter case matters to the outline.
enum StarRequest:Equatable {
    enum Subject:Equatable {
        case heart,star,circle,infinity,spiral,glyph(String),neural
        var zh:String{
            switch self{
            case .heart:return "爱心"
            case .star:return "五角星"
            case .circle:return "圆"
            case .infinity:return "无限符号"
            case .spiral:return "螺旋"
            case .glyph(let value):return value
            case .neural:return "此刻的星纹"
            }
        }
        var en:String {
            switch self{
            case .heart:return "a heart"
            case .star:return "a star"
            case .circle:return "a circle"
            case .infinity:return "an infinity sign"
            case .spiral:return "a spiral"
            case .glyph(let letter):return letter
            case .neural:return "a pattern from my activity"
            }
        }
    }
    case draw(Subject,LiveReachHand?)
    case stop,explain
    private static func match(_ s:String,_ expr:String)->[String]? {
        guard let re=try? NSRegularExpression(pattern:expr,options:[.caseInsensitive]),
              let m=re.firstMatch(in:s,range:NSRange(s.startIndex...,in:s)) else{return nil}
        let txt=s as NSString
        return (0..<m.numberOfRanges).map{i in let span=m.range(at:i);return span.location == NSNotFound ? "":txt.substring(with:span)}
    }
    static func parse(_ raw:String)->StarRequest?{
        guard (1...86).contains(raw.count),!raw.contains("\n") else{return nil}
        let body=raw.trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
        let zh=body.replacingOccurrences(of:" ",with:"")
        let key=body.lowercased()
        if ["别画了","停笔","停止写字","停止画画","停下画笔","停止绘制","收起星光笔"].contains(zh) || ["stop drawing","stop writing","put the pen away"].contains(key){return .stop}
        if ["怎么画的","你怎么画的","刚才是怎么画的","你画的是什么","这张图怎么来的","为什么画成这样","星纹怎么来的"].contains(zh) || ["how did you draw that","what did you draw","why that pattern"].contains(key){return .explain}
        guard !raw.contains("?"),!raw.contains("？") else{return nil}
        guard !key.contains("don't"),!key.contains("do not"),!key.contains("不要"),!key.contains("不许"),!key.contains("别画") else{return nil}
        if ["画出你的神经活动","画出你现在的神经活动","画一下你的神经活动","画出你的脑活动","用你的神经活动画个图案","自己想个图案画给我看","自己画个图案","即兴画个图案","随手画个图案","画一个你自己的图案","自己想个图案","画出此刻的星纹","画出你的星纹"].contains(zh) || ["draw your neural activity","draw your own pattern","draw me a pattern","improvise a drawing","draw what you feel","draw me a constellation"].contains(key){return .draw(.neural,nil)}
        let r=#"^(?:星芽[，,]?)?(?:请你?|帮我|给我|麻烦你|来)?(?:用|伸出)?(左手|右手)?(?:的)?(?:食指|指尖|手指)?(?:在|向|对着)?(?:空中|空里|空白处|空|天空)?(?:给我|帮我)?(?:用|拿)?(左手|右手)?(?:食指|手指|指尖)?(?:画|绘制|描|写)(?:一下|一个|一颗|一朵|一条|个|颗|出|下)?(?:大写字母|字母|数字|汉字)?[「“\"『]?([\p{Han}A-Za-z0-9∞☆★♡♥]{1,6})[」”\"』]?(?:给我看|给我|吧|字)?$"#
        var mark:String,hand:LiveReachHand?
        if let p=match(zh,r) {
            guard p[1].isEmpty || p[2].isEmpty else{return nil}
            let side=p[1]+p[2]
            hand=side.isEmpty ? nil:side=="左手" ? .left:.right
            mark=p[3]
            for ending in ["给我看","给我","吧","字"] where mark.hasSuffix(ending) && mark.count>ending.count {mark=String(mark.dropLast(ending.count))}
        }else if let p=match(body,#"^(?:xingya,?\s+)?(?:please\s+)?(?:use\s+your\s+(left|right)\s+(?:hand|index finger)\s+to\s+)?(?:draw|write|trace|air-write)(?:\s+me)?\s+(?:(?:a|an|the)\s+)?(?:(?:letter|digit|character|number)\s+)?[\"“‘']?([A-Za-z0-9\p{Han}∞★☆♡♥](?:[a-z]+(?: sign| symbol| point star)?)?)[\"”’']?(?:\s+in\s+(?:the\s+)?air)?(?:\s+with\s+your\s+(left|right)\s+(?:hand|index finger))?(?:\s+in\s+(?:the\s+)?air)?$"#){
            guard p[1].isEmpty || p[3].isEmpty else{return nil}
            let side=(p[1]+p[3]).lowercased()
            hand=side.isEmpty ? nil:side=="left" ? .left:.right
            mark=p[2]
        }else{return nil}
        let subject:Subject
        switch mark.lowercased(){
        case "星星","五角星","小星星","★","☆","star","five point star":subject = .star
        case "爱心","心形","心型","桃心","♡","♥","heart":subject = .heart
        case "圆","圆圈","圆形","圈","circle":subject = .circle
        case "无限","无限符号","无穷符号","无穷","∞","infinity","infinity sign","infinity symbol":subject = .infinity
        case "螺旋","螺旋线","spiral":subject = .spiral
        case "星纹","星图","星座","星光图案","pattern","constellation":subject = .neural
        default:
            guard mark.unicodeScalars.count==1,match(mark,#"^[\p{Han}A-Za-z0-9]$"#) != nil else{return nil}
            subject = .glyph(mark)
        }
        return .draw(subject,hand)
    }
}

#if TRACE_SENDER
enum LiveReachHand:Int {case right=0,left=1}
#endif
extension StarRequest {
    var wire:String? {
        switch self{
        case .stop:return "stop"
        case .explain:return nil
        case .draw(let subject,let hand):
            let id:Int
            switch subject {
            case .star:id=1
            case .heart:id=2
            case .circle:id=3
            case .spiral:id=4
            case .infinity:id=5
            case .neural:id=6
            case .glyph(let s):
                guard s.unicodeScalars.count==1,let c=s.unicodeScalars.first else{return nil}
                id=Int(c.value)
            }
            return TraceWire(hand:hand?.rawValue ?? 2,id:id)?.raw
        }
    }
    init?(trace:TraceWire){
        let subject:Subject
        switch trace.id {
        case 1:subject = .star
        case 2:subject = .heart
        case 3:subject = .circle
        case 4:subject = .spiral
        case 5:subject = .infinity
        case 6:subject = .neural
        default:
            guard let scalar=Unicode.Scalar(trace.id) else{return nil}
            subject = .glyph(String(scalar))
        }
        self = .draw(subject,LiveReachHand(rawValue:trace.hand))
    }
}
