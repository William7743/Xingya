import Foundation

/// Closed compositional front end for temporary mathematical hand paths.
/// The caller supplies text after an explicit choreography prefix.
enum PathWords {
    private enum Side {case left,right,both}
    private enum Shape {
        case circle,horizontalEight,verticalEight,wave,spiral,upDown,downUp,outIn,inOut,forwardBack,backForward
        var isSequence:Bool {
            switch self {
            case .upDown,.downUp,.outIn,.inOut,.forwardBack,.backForward:return true
            default:return false
            }
        }
        var isRotational:Bool {
            switch self {
            case .circle,.horizontalEight,.verticalEight,.spiral:return true
            default:return false
            }
        }
    }
    private enum Turn {case clockwise,counterclockwise
        var opposite:Turn {self == .clockwise ? .counterclockwise:.clockwise}
    }
    private enum Tempo {case fast,normal,slow}
    private enum Size {case small,normal,large
        var radius:String {
            switch self {case .small:return "0.18";case .normal:return "0.32";case .large:return "0.48"}
        }
        var half:String {
            switch self {case .small:return "0.09";case .normal:return "0.16";case .large:return "0.24"}
        }
        var cross:String {
            switch self {case .small:return "0.10";case .normal:return "0.18";case .large:return "0.26"}
        }
    }
    private enum Verb {case draw,turn,move}
    private enum CountUnit {case generic,loop}
    private enum Token {
        case shape(Shape),verb(Verb),turn(Turn),tempo(Tempo),size(Size)
        case times(Int,CountUnit),oppositeDirection,oppositePhase,article,each,repeatMarker
    }
    private struct Lexeme {let word:String;let token:Token}
    private struct Spec {
        let side:Side
        let shape:Shape
        let count:Int
        let tempo:Tempo?
        let size:Size
        var turn:Turn?
        let opposed:Bool
        let phase:Bool
    }
    private static let invalidZH=try! NSRegularExpression(pattern:
        #"不|没|别|取消|停止|禁止|勿|是否|能否|吗|呢|么|为什么|怎么|如何|解释|翻译|举例|假如|如果|文件|代码|工具|系统|权限|命令|执行|运行|打开|关闭|删除|保存|上传|下载|摄像头|麦克风|武器|攻击|密码|记录"#)
    private static let invalidEN=try! NSRegularExpression(pattern:
        #"\b(?:no|not|never|dont|don't|cannot|can't|without|instead|stop|cancel|avoid|what|why|how|whether|can|could|would|should|will|is|are|explain|translate|example|file|folder|directory|code|script|command|tool|terminal|shell|system|password|run|execute|delete|save|open|close|download|upload|camera|microphone|attack|hurt|weapon|record)\b"#)
    private static let zhNumber=try! NSRegularExpression(pattern:#"^([1-9][0-9]?|[一二两三四五六七八九十])([圈次遍个])"#)
    private static let enNumber=try! NSRegularExpression(pattern:#"^([1-9][0-9]?)(?:\s+(times?|rounds?))?(?=\s|$)"#)
    private static let zhBoundary=try! NSRegularExpression(pattern:#"(?:请?(?:用|让)?(?:你的|星芽的)?)?(?:左手|右手|左臂|右臂)"#)
    private static let enBoundary=try! NSRegularExpression(pattern:#"(?<![a-z])(?:(?:please|use|with|your|the|let)\s+){0,3}(?:left|right)\s+(?:hand|arm)(?=\s|$)"#)

    private static let chineseHeads:[(String,Side)] = heads(
        left:["请用你的左手","请用左手","用你的左手","用星芽的左手","让左手","用左手","请左手","左手","左臂"],
        right:["请用你的右手","请用右手","用你的右手","用星芽的右手","让右手","用右手","请右手","右手","右臂"],
        both:["请用双手","请用两只手","用你的双手","用双手","用两只手","用左右手","让双手","请双手","两只手","左右手","双手","两手","双臂"])
    private static let englishHeads:[(String,Side)] = heads(
        left:["use your left hand","use the left hand","use left hand","with your left hand","with the left hand","with left hand",
              "let your left hand","the left hand","your left hand","left hand","left arm"],
        right:["use your right hand","use the right hand","use right hand","with your right hand","with the right hand","with right hand",
               "let your right hand","the right hand","your right hand","right hand","right arm"],
        both:["use both of your hands","use both hands","with both of your hands","with both hands","both of your hands","both hands","both arms"])
    private static func heads(left:[String],right:[String],both:[String])->[(String,Side)]{
        (left.map{($0,Side.left)}+right.map{($0,Side.right)}+both.map{($0,Side.both)}).sorted{$0.0.count>$1.0.count}
    }
    private static let chinese:[Lexeme] = {
        var a:[Lexeme]=[]
        func add(_ token:Token,_ words:[String]) {a += words.map{Lexeme(word:$0,token:token)}}
        add(.shape(.circle),["圆形轨迹","圆圈形","圆圈","圆形","圆","圈"])
        add(.shape(.horizontalEight),["横着的八字","横着的8字","横着的八","横着的8","横向的八字","横向八字","横向8字","横着八字","横八字","横8字","横向八","横8","横八","无限符号","无穷符号","∞"])
        add(.shape(.verticalEight),["竖着的八字","竖着的8字","竖着的八","竖着的8","竖向的八字","竖向八字","竖向8字","竖着八字","竖八字","竖8字","竖向八","竖8","竖八","数字八","数字8","八字","8字"])
        add(.shape(.wave),["正弦波浪线","正弦波","波浪线","波浪","波形","波纹"])
        add(.shape(.spiral),["向前的螺旋线","螺旋轨迹","螺旋线","螺旋形","螺旋"])
        add(.shape(.upDown),["先向上再向下","先往上再往下","先向上然后向下","向上再向下","往上再往下","上去再下来","上下往复","上下摆动"])
        add(.shape(.downUp),["先向下再向上","先往下再往上","先向下然后向上","向下再向上","往下再往上","下去再上来"])
        add(.shape(.outIn),["先向外再向内","先往外再往里","向外再向内","往外再往里","外伸再收回","外内往复"])
        add(.shape(.inOut),["先向内再向外","先往里再往外","向内再向外","往里再往外"])
        add(.shape(.forwardBack),["先向前再向后","先往前再往后","向前再向后","往前再往后","前后往复"])
        add(.shape(.backForward),["先向后再向前","先往后再往前","向后再向前","往后再往前"])
        add(.verb(.draw),["画出","绘制","描绘","勾勒","画","描","绘"])
        add(.verb(.turn),["旋转","转动","转","绕"])
        add(.verb(.move),["移动","伸动","伸"])
        add(.turn(.clockwise),["顺时针方向","顺时针地","顺时针","順時針"])
        add(.turn(.counterclockwise),["逆时针方向","逆时针地","反时针方向","反时针","逆时针","逆時針"])
        add(.tempo(.fast),["以较快速度","快速地","快一点","快一些","快些","快速","快"])
        add(.tempo(.slow),["以较慢速度","缓慢地","慢慢地","慢一点","慢一些","慢些","缓慢","慢慢","慢速","慢"])
        add(.tempo(.normal),["正常速度","匀速"])
        add(.size(.small),["小幅度的","小一点的","小一些的","小幅度","幅度小一点","幅度小些","半径小一点","小一点","小一些","小幅","小号","小"])
        add(.size(.normal),["中等大小的","中等幅度的","中等幅度","中等大小","普通大小","中等"])
        add(.size(.large),["大幅度的","大一点的","大一些的","大幅度","幅度大一点","幅度大些","半径大一点","大一点","大一些","大幅","大号","大"])
        add(.oppositeDirection,["相反方向的","反向的","旋向相反","方向相反","反向","相反方向"])
        add(.oppositePhase,["反相地","相位相反地","相位相反","相反相位","错开半圈","半周期错开","反相位","反相"])
        add(.each,["同时","各自","分别","同步","各"])
        add(.article,["一条","一幅"])
        add(.repeatMarker,["重复"])
        return a.sorted{$0.word.count>$1.word.count}
    }()
    private static let english:[Lexeme] = {
        var a:[Lexeme]=[]
        func add(_ token:Token,_ words:[String]) {a += words.map{Lexeme(word:$0,token:token)}}
        add(.shape(.circle),["in a circle","in circles","circle shape","circular path","circles","circle","loops","loop"])
        add(.shape(.horizontalEight),["horizontal figure of eights","horizontal figure of eight","horizontal figure eights","horizontal figure eight","horizontal figure 8","sideways figure of eight","sideways figure eights","sideways figure eight","sideways figure 8","horizontal eight","horizontal 8s","horizontal 8","sideways eight","sideways 8","infinity symbol","infinity sign","infinity shape","infinity"])
        add(.shape(.verticalEight),["vertical figure of eights","vertical figure of eight","vertical figure eights","vertical figure eight","vertical figure 8","upright figure eight","upright figure 8","vertical eight","vertical 8s","vertical 8","figure of eights","figure of eight","figure eights","figure eight","figure 8"])
        add(.shape(.wave),["sine waves","sine wave","wave lines","wave line","waves","wave"])
        add(.shape(.spiral),["forward spirals","forward spiral","spiral shapes","spiral shape","spirals","spiral","helices","helix"])
        add(.shape(.upDown),["first up and then down","first up then down","up and then down","up then down","up and down"])
        add(.shape(.downUp),["first down and then up","first down then up","down and then up","down then up"])
        add(.shape(.outIn),["first outward then inward","outward and then inward","outward then inward","out then in","out and in"])
        add(.shape(.inOut),["first inward then outward","inward and then outward","inward then outward","in then out"])
        add(.shape(.forwardBack),["first forward then back","forward and then backward","forward then backward","forward and then back","forward then back","back and forth"])
        add(.shape(.backForward),["first back then forward","backward then forward","back and then forward","back then forward"])
        add(.verb(.draw),["draws","draw","traces","trace","sketches","sketch","makes","make","paints","paint"])
        add(.verb(.turn),["rotates","rotate","turns","turn","spins","spin"])
        add(.verb(.move),["moves","move","goes","go","extends","extend"])
        add(.turn(.clockwise),["in a clockwise direction","clockwise direction","clockwise"])
        add(.turn(.counterclockwise),["in a counterclockwise direction","counterclockwise direction","counter clockwise","counterclockwise","anticlockwise","anti clockwise"])
        add(.tempo(.fast),["at a fast pace","at high speed","a little faster","quickly","rapidly","faster","fast","quick"])
        add(.tempo(.slow),["at a slow pace","at low speed","a little slower","slowly","slower","slow"])
        add(.tempo(.normal),["at normal speed","at a normal pace","normal speed"])
        add(.size(.small),["a little smaller","slightly smaller","small sized","small size","smaller","small","tiny","tight"])
        add(.size(.normal),["medium sized","medium size","medium","normal sized"])
        add(.size(.large),["a little larger","slightly larger","large sized","large size","bigger","larger","large","big","wide"])
        add(.oppositeDirection,["in opposite directions","in the opposite direction","opposite directions","opposite direction","oppositely","opposite spins"])
        add(.oppositePhase,["180 degrees out of phase","half a cycle out of phase","half a cycle apart","in opposite phase","out of phase","opposite phase","anti phase","antiphase"])
        add(.each,["at the same time","independently","simultaneously","synchronously","together","each"])
        add(.repeatMarker,["repeat","repeated"])
        add(.article,["a","an"])
        for (i,word) in ["one","two","three","four","five","six","seven","eight","nine","ten"].enumerated(){
            let n=i+1
            add(.times(n,.generic),[word+" times",word+" time",word])
            add(.times(n,.loop),[word+" rounds",word+" round"])
        }
        add(.times(1,.generic),["once"])
        add(.times(2,.generic),["twice"])
        return a.sorted{$0.word.count>$1.word.count}
    }()

    static func encode(_ words:String)->String?{resolve(words).source}
    /// A recognized but contradictory/too-fast request stays rejected.
    /// Only an affirmative phrase outside the grammar may reach the author.
    static func resolve(_ words:String)->(source:String?,declined:Bool){
        var blocked=true
        let source=scan(words,blocked:&blocked)
        return (source,source==nil && blocked)
    }
    private static func scan(_ words:String,blocked:inout Bool)->String?{
        guard !words.isEmpty,words.count<=240,words.utf8.count<=600,
              !words.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)}),
              !words.contains(where:{"?？@|\"“”「」『』‘’{}[]<>/\\#".contains($0)}) else{return nil}
        let isZH=words.unicodeScalars.contains{(0x3400...0x9fff).contains($0.value)}
        var text=words.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
        if let last=text.last,"。.!！".contains(last){text.removeLast();text=text.trimmingCharacters(in:.whitespaces)}
        if isZH{
            text=text.replacingOccurrences(of:#"\s+"#,with:"",options:.regularExpression)
            text=text.replacingOccurrences(of:#"[,，](?=(?:再|然后)(?:向|往))"#,with:"",options:.regularExpression)
        }
        else{
            text=text.replacingOccurrences(of:"’",with:"'")
                .replacingOccurrences(of:"left-hand",with:"left hand").replacingOccurrences(of:"right-hand",with:"right hand")
                .replacingOccurrences(of:"figure-eight",with:"figure eight").replacingOccurrences(of:"counter-clockwise",with:"counterclockwise")
                .replacingOccurrences(of:"anti-clockwise",with:"anticlockwise").replacingOccurrences(of:"anti-phase",with:"antiphase")
                .replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
                .replacingOccurrences(of:#",\s*(?=(?:and )?then (?:up|down|outward|inward|forward|back(?:ward)?)(?:\s|$))"#,with:" ",options:.regularExpression)
                .replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
        }
        let unsafe=isZH ? invalidZH:invalidEN
        guard !text.isEmpty,unsafe.firstMatch(in:text,range:NSRange(text.startIndex...,in:text))==nil else{return nil}
        if let one=parseClause(text,zh:isZH){return program(one)}
        // A second explicit hand may follow punctuation, a simultaneous join,
        // or an unpunctuated, fully parsed first clause.
        let boundary=isZH ? zhBoundary:enBoundary
        var matches:[(Spec,Spec)]=[]
        for m in boundary.matches(in:text,range:NSRange(text.startIndex...,in:text)){
            guard let range=Range(m.range,in:text),range.lowerBound != text.startIndex else{continue}
            guard let first=parseClause(trimJoin(String(text[..<range.lowerBound]),zh:isZH),zh:isZH),
                  let second=parseClause(String(text[range.lowerBound...]),zh:isZH),
                  first.side != .both,second.side != .both,first.side != second.side else{continue}
            matches.append((first,second))
        }
        guard matches.count==1 else{
            let excessive=words.lowercased().range(of:#"(?:[五六七八九十百]|[5-9]|[0-9]{2,})\s*[次圈遍]|\b(?:five|six|seven|eight|nine|ten|[5-9]|[0-9]{2,})\s+(?:times|circles|loops|rounds)\b"#,options:.regularExpression) != nil
            blocked = !matches.isEmpty || excessive
            return nil
        }
        let (a,b)=matches[0]
        return pair(left:a.side == .left ? a:b,right:a.side == .right ? a:b)
    }

    private static func starts(_ text:String,_ word:String,zh:Bool)->Bool{
        guard text.hasPrefix(word) else{return false}
        if zh || text.count==word.count{return true}
        return text.dropFirst(word.count).first?.isWhitespace==true
    }
    private static func trimJoin(_ raw:String,zh:Bool)->String{
        var s=raw.trimmingCharacters(in:.whitespaces)
        let joins=zh ? ["与此同时","并同时","同时","并且","而","和","与"]:["at the same time","while","whereas","and"]
        for w in joins{
            guard s.hasSuffix(w) else{continue}
            if !zh,s.count>w.count,s.dropLast(w.count).last?.isWhitespace != true{continue}
            s=String(s.dropLast(w.count)).trimmingCharacters(in:.whitespaces);break
        }
        if let last=s.last,",，;；、".contains(last){s.removeLast()}
        return s.trimmingCharacters(in:.whitespaces)
    }
    private static func parseClause(_ raw:String,zh:Bool)->Spec?{
        var rest=raw.trimmingCharacters(in:.whitespaces)
        if !zh,starts(rest,"please",zh:false){rest=String(rest.dropFirst(6)).trimmingCharacters(in:.whitespaces)}
        let heads=zh ? chineseHeads:englishHeads
        guard let head=heads.first(where:{ item in
            guard rest.hasPrefix(item.0) else{return false}
            if zh || rest.count==item.0.count{return true}
            guard let next=rest.dropFirst(item.0.count).first else{return true}
            return next.isWhitespace || ",:，：".contains(next)
        }) else{return nil}
        rest=String(rest.dropFirst(head.0.count)).trimmingCharacters(in:.whitespaces)
        if let first=rest.first,",:，：".contains(first){rest.removeFirst();rest=rest.trimmingCharacters(in:.whitespaces)}
        if !zh,(head.0.hasPrefix("use ") || head.0.hasPrefix("with ")),starts(rest,"to",zh:false){
            rest=String(rest.dropFirst(2)).trimmingCharacters(in:.whitespaces)
        }
        guard !rest.isEmpty else{return nil}
        var shape:Shape?,verb:Verb?,count:Int?,unit=CountUnit.generic,turn:Turn?,tempo:Tempo?,size:Size?
        var opposed=false,phase=false,each=false,article=false,articlePending=false,repeatMarker=false
        while !rest.isEmpty {
            let token:Token
            let length:Int
            if let num=number(rest,zh:zh){token=num.0;length=num.1}
            else if let lex=(zh ? chinese:english).first(where:{starts(rest,$0.word,zh:zh)}){
                token=lex.token;length=lex.word.count
            }else{return nil}
            rest=String(rest.dropFirst(length)).trimmingCharacters(in:.whitespaces)
            switch token{
            case .shape(let s):guard shape==nil,verb != nil || s.isSequence else{return nil};shape=s;articlePending=false
            case .verb(let v):guard verb==nil,!articlePending else{return nil};verb=v
            case .turn(let d):guard turn==nil else{return nil};turn=d
            case .tempo(let p):guard tempo==nil else{return nil};tempo=p
            case .size(let z):guard size==nil else{return nil};size=z
            case .times(let n,let u):guard count==nil,!articlePending,(1...4).contains(n) else{return nil};count=n;unit=u
            case .oppositeDirection:guard !opposed else{return nil};opposed=true
            case .oppositePhase:guard !phase else{return nil};phase=true
            case .article:guard !article,shape==nil else{return nil};article=true;articlePending=true
            case .each:guard !each,head.1 == .both else{return nil};each=true
            case .repeatMarker:guard !repeatMarker,count==nil,shape != nil || verb == .turn else{return nil};repeatMarker=true
            }
        }
        guard !articlePending,!repeatMarker || count != nil else{return nil}
        if shape==nil,let verb,count != nil,(verb == .turn || unit == .loop){shape = .circle}
        guard let shape,verb != nil || shape.isSequence else{return nil}
        if (verb == .turn || unit == .loop) && !shape.isRotational{return nil}
        if (turn != nil || opposed) && !shape.isRotational{return nil}
        return Spec(side:head.1,shape:shape,count:count ?? 1,tempo:tempo,size:size ?? .normal,turn:turn,opposed:opposed,phase:phase)
    }
    private static func number(_ text:String,zh:Bool)->(Token,Int)?{
        let regex=zh ? zhNumber:enNumber
        guard let m=regex.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)),
              let all=Range(m.range,in:text),let a=Range(m.range(at:1),in:text) else{return nil}
        let raw=String(text[a])
        let digits=["一":1,"二":2,"两":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9,"十":10]
        guard let n=Int(raw) ?? digits[raw] else{return nil}
        let suffix=Range(m.range(at:2),in:text).map{String(text[$0])} ?? ""
        let unit:CountUnit=(suffix=="圈" || suffix.hasPrefix("round")) ? .loop:.generic
        return (.times(n,unit),text[all].count)
    }

    private static func program(_ s:Spec)->String?{
        if s.side == .both {
            let left=Spec(side:.left,shape:s.shape,count:s.count,tempo:s.tempo,size:s.size,turn:s.turn,opposed:s.opposed,phase:s.phase)
            let right=Spec(side:.right,shape:s.shape,count:s.count,tempo:s.tempo,size:s.size,turn:s.opposed ? nil:s.turn,opposed:false,phase:false)
            return pair(left:left,right:right)
        }
        guard !s.opposed,!s.phase,admissible(s) else{return nil}
        return "@path "+(s.side == .left ? "left":"right")+" "+seconds(requested(s,s.tempo ?? .normal))+" | "+axes(s,phase:false).joined(separator:" | ")
    }
    private static func pair(left:Spec,right:Spec)->String?{
        var a=left,b=right
        guard admissible(a),admissible(b),!(a.phase || b.phase) || a.count==b.count else{return nil}
        if a.opposed || b.opposed {
            guard a.shape==b.shape,a.shape.isRotational else{return nil}
            if let l=a.turn,let r=b.turn,r != l.opposite{return nil}
            if let l=a.turn{b.turn=l.opposite}
            else if let r=b.turn{a.turn=r.opposite}
            else{a.turn = .counterclockwise;b.turn = .clockwise}
        }
        if let ap=a.tempo,let bp=b.tempo,ap != bp {
            // The shared clock can express different relative speeds when
            // their explicit cycle counts agree with that ordering.
            let aRank=rank(ap),bRank=rank(bp)
            guard (aRank>bRank && a.count>b.count) || (aRank<bRank && a.count<b.count) else{return nil}
        }
        let at=a.tempo ?? b.tempo ?? .normal,bt=b.tempo ?? a.tempo ?? .normal
        let length=max(requested(a,at),requested(b,bt))
        return "@path both "+seconds(length)+" | "+(axes(a,phase:false)+axes(b,phase:a.phase || b.phase)).joined(separator:" | ")
    }
    private static func rank(_ p:Tempo)->Int{
        switch p{case .slow:return 0;case .normal:return 1;case .fast:return 2}
    }
    private static func requested(_ s:Spec,_ p:Tempo)->Double{
        let n=Double(s.count-1)
        switch p {
        case .fast:return min(14,3+1.4*n)
        case .normal:return min(14,4.5+1.8*n)
        case .slow:return min(14,6.5+2.2*n)
        }
    }
    private static func seconds(_ duration:Double)->String{
        String(format:"%.1f",locale:Locale(identifier:"en_US_POSIX"),duration)
    }
    private static func admissible(_ s:Spec)->Bool{
        // A four-cycle large circle and the fastest large figure-eight
        // families could exceed the compiler's 14-second limit. These
        // conservative bounds preserve the requested size and repetitions.
        let limit:Int
        switch s.shape {
        case .circle:limit=s.size == .large ? 3:4
        case .horizontalEight,.verticalEight:
            switch s.size {case .small:limit=4;case .normal:limit=3;case .large:limit=2}
        default:limit=4
        }
        return (1...limit).contains(s.count)
    }
    private static func axes(_ s:Spec,phase:Bool)->[String]{
        let turn=s.turn ?? .counterclockwise
        // Screen x is local +x for left and local -x for right. A positive
        // unmirrored mathematical angle is counterclockwise.
        let sign=s.shape.isRotational ? (s.side == .left ? 1:-1)*(turn == .counterclockwise ? 1:-1):1
        func angle(_ harm:Int=1)->String{
            String(sign*s.count*harm)+"*tau*t"+(phase ? (harm == 1 ? "+pi":"+tau"):"")
        }
        let r=s.size.radius,h=s.size.half,c=s.size.cross
        let p=angle(),q=angle(2)
        switch s.shape {
        case .circle:return [r+"*cos("+p+")",r+"*sin("+p+")","0"]
        case .horizontalEight:return [r+"*sin("+p+")",c+"*sin("+q+")","0"]
        case .verticalEight:return [c+"*sin("+q+")",r+"*sin("+p+")","0"]
        case .wave:return [r+"*(2*t-1)",c+"*sin("+p+")","0"]
        case .spiral:return [r+"*t*cos("+p+")",r+"*t*sin("+p+")",h+"*t"]
        case .upDown:return ["0",h+"*(1-cos("+p+"))","0"]
        case .downUp:return ["0","-"+h+"*(1-cos("+p+"))","0"]
        case .outIn:return [h+"*(1-cos("+p+"))","0","0"]
        case .inOut:return ["-"+h+"*(1-cos("+p+"))","0","0"]
        case .forwardBack:return ["0","0",h+"*(1-cos("+p+"))"]
        case .backForward:return ["0","0","-"+h+"*(1-cos("+p+"))"]
        }
    }
}
