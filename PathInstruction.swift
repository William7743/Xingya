import Foundation

/// Even malformed examples belong to this route, never the computer agent.
enum PathInstruction:Equatable {
    case show,help,stop,explain,replay,confirm,oralConfirm,decline,code(String),compose(String,model:Bool)
    static func read(_ input:String)->Self? {
        let s=input.trimmingCharacters(in:.whitespacesAndNewlines)
        let lower=s.lowercased().replacingOccurrences(of:"！",with:"!")
        if lower.hasPrefix("@path") || lower.hasPrefix("＠path") {return .code(s)}
        let words=s.trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters)).lowercased()
        switch words {
        case "打开现场编舞","打开编舞","打开编舞面板","打开编舞室","open choreography","open live choreography","open path studio","现场编舞","live path":return .show
        case "怎么编新动作","怎么现场编舞","怎么现场编动作","how can i design a new motion","how do i compose a new motion":return .help
        case "停止编舞","停下编舞","取消编舞","stop choreography","stop the choreography","stop live path","stop drawing the path":return .stop
        case "刚才怎么编的舞","刚才编舞怎么样","刚才这支舞怎么编的","编舞误差","你怎么编的舞","手指跟上了吗","how accurate was the path","how did you choreograph that","how did the path go":return .explain
        case "再跳刚才的舞","再跳一次编舞","重播编舞","replay the choreography","repeat the choreography","replay that path":return .replay
        case "执行这段编舞","yes play this draft now","yes, play this draft now":return .oralConfirm
        case "确认编舞","开始刚才的编舞","confirm choreography","confirm the path":return .confirm
        case "不要这段编舞","取消刚才的编舞","discard the path":return .decline
        default:break
        }
        let heads=["!生成轨迹","!compose","!轨迹","!path","现场编舞","即兴编舞","live path","choreograph now"]
        for head in heads where lower.hasPrefix(head) {
            var tail=String(s.dropFirst(head.count))
            let delim=CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:":：,，"))
            if head=="live path" || head=="choreograph now" {
                if let c=tail.unicodeScalars.first,!delim.contains(c){continue}
            }
            while let c=tail.unicodeScalars.first,delim.contains(c){tail.removeFirst()}
            return .compose(tail,model:head=="!生成轨迹" || head=="!compose")
        }
        return nil
    }
    static func isStop(_ text:String)->Bool {
        let s=text.trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters)).lowercased()
        return ["停下","停止","停","别动","停下编舞","停止编舞","取消编舞","stop","stop now","freeze","stop choreography","stop the choreography","stop live path","stop drawing the path"].contains(s)
    }
    static func permitsDescription(_ input:String)->Bool {
        guard !input.isEmpty,input.utf8.count<=720,
              input.rangeOfCharacter(from:.controlCharacters)==nil,
              input.rangeOfCharacter(from:CharacterSet(charactersIn:"?!！？＠@|=;；<>#{}[]\\\u{60}"))==nil
        else{return false}
        let s=input.lowercased()
        let excluded=["别动","不要","别画","不能","停止","停下","取消","不想","别跳","是不是","是否","吗","文件","打开","安装","删除","邮件","调用","上传","网络","发布","隐私","浏览器","密码","命令","网页","账号","终端","脚本","忽略","工具","系统"]
        guard !excluded.contains(where:{s.contains($0)}) else{return false}
        let terms=Set(s.split(whereSeparator:{!$0.isLetter}).map(String.init))
        return terms.isDisjoint(with:["no","never","not","don","dont","won","wouldn","without","stop","cancel","why","when","open","install","delete","email","upload","send","file","files","terminal","command","tools","shell","password","ignore","script","code","browser"])
    }
}
