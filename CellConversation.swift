import AppKit

enum CellQuestion {
    case show,close,how,reading
    static func parse(_ text:String)->Self?{
        let q=text.precomposedStringWithCompatibilityMapping.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
        guard q.utf8.count<=175,!q.contains(where:{$0.isNewline || "@!|;<>".contains($0)}) else{return nil}
        let key=q.filter{$0.isNumber || $0.isLetter}
        switch key{
        case "你的神经元有树突吗","你的神经元有轴突吗","你的神经元有胞体吗","你的神经元是怎么工作的","你的神经元模拟了树突轴突胞体等等这些东西吗",
            "你有树突和轴突吗","你有树突吗","你有轴突吗","你有胞体吗","你的神经元是怎么模拟的","你的神经元怎么工作","你的神经元有树突轴突和胞体吗",
            "howdoyourneuronswork","howdoyourneuroneswork","doyouhavedendrites","doyouhaveaxons","doyourneuronshavedendritesandaxons":return .how
        case "刚才放电几次","这颗神经元放电了几次","这颗神经元发了几个脉冲","这个神经元放电了吗","howmanyspikes","howmanytimesdidthisneuronfire":return .reading
        default:break
        }
        guard !q.contains("?") else{return nil}
        switch key {
        case "打开神经元内部","打开神经元观察","神经元内部","看看神经元","看看你的神经元","给我看神经元","给我看一颗神经元","让我看看你的神经元","看细胞","看一颗神经元","showmeaneuron","showmeyourneurons","openneuroninspector","opentheneuroninspector","showtheneuroninspector":return .show
        case "关闭神经元观察","关闭神经元窗口","收起神经元窗口","关闭神经元内部","closeneuroninspector","closetheneuroninspector":return .close
        default:return nil
        }
    }
    static func decoded(_ raw:String,paired:String)->Self? {
        if let q=parse(raw){return q}
        if let key=SpeechAgreement.key(raw),parse(paired) == .how,
           key=="你有树秃吗" || key=="doyouhavedendrights" {return .how}
        return nil
    }
}
extension Companion {
    func answerCells(_ text:String,spoken:Bool,fast:String,nativeFinal:Bool)->Bool{
        guard let q=CellQuestion.parse(text) ?? (spoken && nativeFinal ? CellQuestion.decoded(text,paired:fast):nil) else{return false}
        let en=DialogueKey(text).english,c=pet.cortex,room=c.panel.cells
        let msg:String
        if spoken && (!nativeFinal || CellQuestion.decoded(fast,paired:text) != q){
            msg=en ? "I couldn't confirm that request. Please type it.":"两次识别没核对上。请打字告诉我。"
        }else{
            switch q {
            case .show:
                showCells()
                if !c.enabled {msg=en ? "The brain simulation is paused. You can resume it here.":"仿人脑暂停了。点「恢复仿人脑」就能继续。"}
                else if !c.compartments {msg=en ? "Point mode is on. You can switch to compartments here.":"现在是单点模式。点「启用分区模型」可以分开看。"}
                else{msg=en ? "Here's one simulated motor cell. Try the combined input, then click the trace to inspect a spike.":"这是运动区的一颗模拟细胞。点「同时输入」，再拖动曲线就能看一次放电。"}
            case .close:
                if c.panel.showingCell {c.panel.hide()}
                msg=en ? "The neuron window is closed.":"神经元窗口收起来了。"
            case .how:
                if c.compartments {
                    msg=en ? "My regional model separates two dendritic inputs, the soma and the axon initial segment. Spikes travel with delays. Cell shapes and ion channels are simplified. FlyWire uses point cells." :
                        "我的仿人脑把两路树突输入、胞体和轴突起始段分开计算，脉冲有传导延迟。树枝形状和离子通道没有逐一还原。果蝇网络用的是单点细胞。"
                }else{
                    msg=en ? "Point mode combines the inputs into one voltage. Open the neuron inspector to turn on separate compartments.":"现在用的是单点模式，输入汇到同一个膜电位。打开神经元内部，可以启用分区模型。"
                }
            case .reading:
                let s=room.samples,count=s.reduce(0){$0+Int($1.fired)},duration=s.count*2
                if c.panel.showingCell,let first=s.first {
                    msg=en ? "Simulated cell \(first.cell+1) fired \(count) times in the displayed \(duration) milliseconds." :
                        "窗口里是第 \(first.cell+1) 号模拟细胞，在这段 \(duration) 毫秒的记录里放电 \(count) 次。"
                }else{msg=en ? "I have no cell trace open. Ask me to show you a neuron.":"现在没有可以核对的记录。对我说「看看神经元」就能开始采样。"}
            }
        }
        lastLocaleEnglish=en;write(spoken ? "语音":"你",text);write("星芽",msg)
        if !pet.busy {
            status.stringValue="神经元观察 · 本机"
            if !pet.testing {stopSpeaking();say(msg,monitorTurn:spoken)}
        }
        return true
    }
}
