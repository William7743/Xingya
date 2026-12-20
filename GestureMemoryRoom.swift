import Foundation
import AppKit

private enum GMRInk {
    static func color(_ rgb:UInt32,_ alpha:CGFloat=1)->NSColor {
        NSColor(srgbRed:CGFloat((rgb>>16)&255)/255,green:CGFloat((rgb>>8)&255)/255,
                blue:CGFloat(rgb&255)/255,alpha:alpha)
    }
    static let background=color(0x111629),cardFill=color(0x1A2237),edge=color(0x35415F)
    static let text=color(0xF1F2FF),muted=color(0xADBBD8),dim=color(0x8797B8)
    static let mint=color(0x88E9DA),lavender=color(0xC1B4FA),pink=color(0xF3A8CD)

    static func box(_ rect:NSRect,_ radius:CGFloat=12)->NSBezierPath {
        NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius)
    }
    static func card(_ rect:NSRect,fill:NSColor=GMRInk.cardFill,edge:NSColor=GMRInk.edge,radius:CGFloat=12){
        let shape=box(rect.insetBy(dx:0.5,dy:0.5),radius)
        fill.setFill();shape.fill();edge.setStroke();shape.lineWidth=1;shape.stroke()
    }
    static func text(_ value:String,_ rect:NSRect,size:CGFloat,color:NSColor=muted,
                     weight:NSFont.Weight = .regular,align:NSTextAlignment = .left,mono:Bool=false,wrap:Bool=false){
        let p=NSMutableParagraphStyle();p.alignment=align
        p.lineBreakMode=wrap ? .byWordWrapping:.byTruncatingTail
        let f=mono ? NSFont.monospacedDigitSystemFont(ofSize:size,weight:weight):NSFont.systemFont(ofSize:size,weight:weight)
        (value as NSString).draw(in:rect,withAttributes:[.font:f,.foregroundColor:color,.paragraphStyle:p])
    }
    static func circle(_ at:NSPoint,_ r:CGFloat,_ ink:NSColor){
        ink.setFill();NSBezierPath(ovalIn:NSRect(x:at.x-r,y:at.y-r,width:2*r,height:2*r)).fill()
    }
    static func line(_ a:NSPoint,_ b:NSPoint,_ ink:NSColor,_ width:CGFloat=1){
        let p=NSBezierPath();p.move(to:a);p.line(to:b);p.lineCapStyle = .round;p.lineWidth=width
        ink.setStroke();p.stroke()
    }
    static func name(_ gesture:VisionHandGesture)->String {gesture.message}
    static func sequence(_ gestures:[VisionHandGesture])->String {
        gestures.map{name($0)}.joined(separator:" → ")
    }
}

/// Four original palm-facing pictograms. The silhouette and digit count,
/// rather than color, identify each pose. These are diagrams, not captures.
private enum GMRHand {
    static func draw(_ gesture:VisionHandGesture,in rect:NSRect,color:NSColor){
        let side=min(rect.width,rect.height)
        guard side>0 else{return}
        let origin=NSPoint(x:rect.midX-side/2,y:rect.midY-side/2)
        func xy(_ x:CGFloat,_ y:CGFloat)->NSPoint {
            NSPoint(x:origin.x+x*side/100,y:origin.y+y*side/100)
        }
        let silhouette=NSBezierPath()
        func m(_ x:CGFloat,_ y:CGFloat){silhouette.move(to:xy(x,y))}
        func l(_ x:CGFloat,_ y:CGFloat){silhouette.line(to:xy(x,y))}
        func c(_ x:CGFloat,_ y:CGFloat,_ x1:CGFloat,_ y1:CGFloat,_ x2:CGFloat,_ y2:CGFloat){
            silhouette.curve(to:xy(x,y),controlPoint1:xy(x1,y1),controlPoint2:xy(x2,y2))
        }
        // All diagrams share the same wrist orientation and thumb on the left.
        switch gesture {
        case .openPalm:
            m(34,94);l(34,82);c(21,67,30,78,24,72);l(9,52)
            c(17,40,2,42,9,35);l(29,52);l(29,19);c(41,19,29,9,41,9)
            l(41,43);l(44,12);c(56,12,44,2,56,2);l(56,43);l(60,19)
            c(72,19,60,10,72,10);l(72,48);l(75,31);c(87,31,75,22,87,22)
            l(87,60);c(69,83,86,71,78,79);l(69,94);l(34,94)
        case .fist:
            m(33,94);l(33,83);c(19,70,29,79,23,76);c(15,48,11,62,9,52)
            c(23,34,13,42,16,36);c(38,29,25,25,34,24)
            c(54,25,40,20,49,19);c(69,29,57,20,66,23);c(84,39,78,27,85,31)
            l(85,61);c(70,83,84,73,77,79);l(70,94);l(33,94)
        case .point:
            m(33,94);l(33,83);c(20,70,29,79,23,76);c(14,49,12,63,8,52)
            c(30,42,17,40,24,38);l(30,12);c(46,12,30,1,46,1);l(46,43)
            c(60,39,50,35,57,34);c(72,43,64,35,70,37);c(85,51,78,39,86,43)
            l(85,63);c(70,83,84,73,77,79);l(70,94);l(33,94)
        case .peace:
            m(33,94);l(33,83);c(20,70,29,79,23,76);c(15,49,12,62,9,52)
            c(31,43,19,40,25,40);l(16,18);c(28,11,11,8,23,2)
            l(47,42);l(65,10);c(78,17,70,1,83,7);l(60,48)
            c(74,43,65,41,72,38);c(86,52,81,39,87,45);l(86,62)
            c(70,83,84,73,77,79);l(70,94);l(33,94)
        }
        silhouette.close();silhouette.lineJoinStyle = .round
        color.withAlphaComponent(0.86).setFill();silhouette.fill()
        color.setStroke();silhouette.lineWidth=max(0.7,side*0.025);silhouette.stroke()
        // Interior seam and palm creases make the folded fingers apparent.
        let seams=NSBezierPath()
        func sm(_ x:CGFloat,_ y:CGFloat){seams.move(to:xy(x,y))}
        func sl(_ x:CGFloat,_ y:CGFloat){seams.line(to:xy(x,y))}
        func sc(_ x:CGFloat,_ y:CGFloat,_ x1:CGFloat,_ y1:CGFloat,_ x2:CGFloat,_ y2:CGFloat){
            seams.curve(to:xy(x,y),controlPoint1:xy(x1,y1),controlPoint2:xy(x2,y2))
        }
        switch gesture {
        case .openPalm:
            sm(29,52);sc(43,72,37,58,40,65);sm(43,55);sc(72,57,53,50,65,52)
        case .fist:
            sm(38,31);sl(38,45);sm(54,27);sl(54,48);sm(69,31);sl(69,48)
            sm(19,51);sc(35,42,25,49,29,41);sc(53,55,43,40,55,45);sl(40,62);sc(60,68,46,63,53,67)
        case .point:
            sm(46,43);sl(46,53);sm(60,41);sl(60,53);sm(72,45);sl(72,56)
            sm(19,52);sc(36,44,25,50,30,43);sc(51,55,44,43,52,48);sl(40,63)
        case .peace:
            sm(47,42);sl(48,54);sm(60,48);sl(60,56);sm(74,45);sl(74,57)
            sm(19,53);sc(36,45,25,52,30,43);sc(51,56,44,43,52,49);sl(40,64)
        }
        GMRInk.background.withAlphaComponent(0.68).setStroke()
        seams.lineWidth=max(0.7,side*0.026);seams.lineCapStyle = .round;seams.stroke()
    }
}

private typealias GMRSnapshot = GestureSequence.Snapshot

private final class GMRButton:NSButton {
    enum Tone {case quiet,end,close}
    let tone:Tone
    private var hover=false
    private var tracking:NSTrackingArea?
    init(_ word:String,tone:Tone = .quiet){
        self.tone=tone
        super.init(frame:.zero);title=word;isBordered=false
        setButtonType(.momentaryPushIn);focusRingType = .none
        setAccessibilityLabel(word)
    }
    required init?(coder:NSCoder){fatalError("GestureMemoryRoom is programmatic")}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override var acceptsFirstResponder:Bool{isEnabled}
    override func accessibilityPerformPress()->Bool {
        guard isEnabled else{return false};performClick(nil);return true
    }
    override func updateTrackingAreas(){
        if let tracking{removeTrackingArea(tracking)}
        let t=NSTrackingArea(rect:bounds,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(t);tracking=t;super.updateTrackingAreas()
    }
    override func mouseEntered(with event:NSEvent){hover=true;needsDisplay=true}
    override func mouseExited(with event:NSEvent){hover=false;needsDisplay=true}
    override func becomeFirstResponder()->Bool{let ok=super.becomeFirstResponder();needsDisplay=true;return ok}
    override func resignFirstResponder()->Bool{let ok=super.resignFirstResponder();needsDisplay=true;return ok}
    override func resetCursorRects(){if isEnabled{addCursorRect(bounds,cursor:.pointingHand)}}
    override func draw(_ dirtyRect:NSRect){
        let lit=isEnabled && (hover || isHighlighted)
        let fill:NSColor,fg:NSColor,edge:NSColor
        if !isEnabled {fill=GMRInk.color(0x1B2235);fg=GMRInk.color(0x72809B);edge=GMRInk.color(0x31394F)}
        else {
            switch tone {
            case .quiet:
                fill=GMRInk.color(lit ? 0x38435D:0x252F49);fg=GMRInk.text;edge=GMRInk.color(lit ? 0x7887AC:0x485676)
            case .end:
                fill=GMRInk.color(lit ? 0x5B3851:0x392A43);fg=GMRInk.pink;edge=GMRInk.color(lit ? 0xD99CBF:0x805572)
            case .close:
                fill=GMRInk.color(lit ? 0x42475D:0x252B40);fg=GMRInk.muted;edge=GMRInk.color(0x414D69)
            }
        }
        let focused=window?.isKeyWindow==true && window?.firstResponder === self
        GMRInk.card(bounds,fill:fill,edge:focused ? GMRInk.lavender:edge,radius:tone == .close ? 7:9)
        if tone == .close {
            let c=NSPoint(x:bounds.midX,y:bounds.midY),r:CGFloat=4.3
            GMRInk.line(NSPoint(x:c.x-r,y:c.y-r),NSPoint(x:c.x+r,y:c.y+r),fg,1.6)
            GMRInk.line(NSPoint(x:c.x-r,y:c.y+r),NSPoint(x:c.x+r,y:c.y-r),fg,1.6)
        }else{
            GMRInk.text(title,NSRect(x:4,y:(bounds.height-20)/2,width:bounds.width-8,height:20),
                        size:13,color:fg,weight:.semibold,align:.center)
        }
    }
}

private class GMRSection:NSView {
    var state:GMRSnapshot {didSet {if state != oldValue {refreshAccessibility();needsDisplay=true}}}
    init(_ state:GMRSnapshot,identifier:String){
        self.state=state;super.init(frame:.zero)
        self.identifier=NSUserInterfaceItemIdentifier(identifier)
        setAccessibilityElement(true);setAccessibilityRole(.staticText)
    }
    required init?(coder:NSCoder){fatalError("GestureMemoryRoom is programmatic")}
    override var isFlipped:Bool{true}
    func refreshAccessibility(){}
    func title(_ label:String){
        GMRInk.text(label,NSRect(x:12,y:10,width:bounds.width-24,height:19),size:13.2,color:GMRInk.text,weight:.semibold)
    }
}

private final class GMRHeader:GMRSection {
    override func refreshAccessibility(){setAccessibilityLabel("手势短时记忆。"+(state.enabled ? "记忆已开启":"记忆未开启"))}
    override func draw(_ dirtyRect:NSRect){
        let compact=bounds.width<350
        GMRInk.text("手势短时记忆",NSRect(x:0,y:0,width:bounds.width-81,height:30),size:compact ? 20.5:23,
                    color:GMRInk.text,weight:.semibold)
        let badge=NSRect(x:bounds.width-74,y:2,width:74,height:25)
        let tint=state.enabled ? GMRInk.mint:GMRInk.dim
        GMRInk.card(badge,fill:tint.withAlphaComponent(0.075),edge:tint.withAlphaComponent(0.42),radius:12)
        GMRInk.circle(NSPoint(x:badge.minX+12,y:badge.midY),2.8,tint)
        GMRInk.text(state.enabled ? "记忆中":"未开启",NSRect(x:badge.minX+19,y:7,width:badge.width-24,height:16),
                    size:11.1,color:tint,weight:.medium,align:.center)
        GMRInk.text("单手手势 · 本轮短时记忆",NSRect(x:0,y:32,width:bounds.width,height:17),
                    size:11.5,color:GMRInk.dim)
    }
}

private final class GMRHistory:GMRSection {
    override func refreshAccessibility(){
        let recent=state.recent
        let word:String
        if !state.enabled {word="记忆尚未开启。相机开启后，说「记一下我的手势」开始。"}
        else if recent.isEmpty {word="暂无最近确认的手势。练法示例：单手张掌、握拳、比耶，每个一到两秒，重复四轮以上。"}
        else {word="最近确认 \(recent.count) 手，按先后顺序：\(GMRInk.sequence(recent))。最后确认：\(GMRInk.name(recent.last!))。"}
        setAccessibilityLabel(word);toolTip=word
    }
    override func draw(_ dirtyRect:NSRect){
        GMRInk.card(bounds)
        title("最近确认顺序")
        let recent=state.enabled ? Array(state.recent.suffix(12)):[]
        let latest=state.enabled ? recent.last.map{"最新："+GMRInk.name($0)} ?? "等待手势":"未开启"
        GMRInk.text(latest,NSRect(x:bounds.width-139,y:11,width:127,height:18),size:11.3,
                    color:recent.isEmpty ? GMRInk.dim:GMRInk.mint,weight:.medium,align:.right)
        if !state.enabled {
            GMRInk.text("相机开启后，说「记一下我的手势」",NSRect(x:10,y:65,width:bounds.width-20,height:22),
                        size:12.7,color:GMRInk.muted,align:.center)
            return
        }
        if recent.isEmpty {
            GMRInk.text("练法示例 · 每手保持 1–2 秒",NSRect(x:10,y:36,width:bounds.width-20,height:17),size:11.2,
                        color:GMRInk.dim,align:.center)
            let sample:[VisionHandGesture]=[.openPalm,.fist,.peace]
            let cell=min(CGFloat(86),(bounds.width-36)/3)
            let x0=(bounds.width-3*cell)/2
            for (i,gesture) in sample.enumerated(){
                let x=x0+CGFloat(i)*cell
                GMRHand.draw(gesture,in:NSRect(x:x+(cell-47)/2,y:58,width:47,height:47),color:GMRInk.lavender)
                GMRInk.text(GMRInk.name(gesture),NSRect(x:x,y:111,width:cell,height:17),size:11.4,color:GMRInk.muted,align:.center)
                if i<sample.count-1 {
                    GMRInk.text("→",NSRect(x:x+cell-7,y:76,width:14,height:19),size:13,color:GMRInk.dim,align:.center)
                }
            }
            return
        }
        let columns=min(6,max(3,recent.count))
        let rows=(recent.count+columns-1)/columns
        let content=bounds.width-16
        let cell=content/CGFloat(columns)
        let tileW=min(CGFloat(65),cell-4)
        let tileH:CGFloat=rows==1 ? 76:53
        let top:CGFloat=rows==1 ? 49:34
        for (i,gesture) in recent.enumerated(){
            let row=i/columns,col=i%columns
            let rowCount=min(columns,recent.count-row*columns)
            let rowStart=8+(content-CGFloat(rowCount)*cell)/2
            let x=rowStart+CGFloat(col)*cell+(cell-tileW)/2,y=top+CGFloat(row)*(tileH+3)
            let selected=i==recent.count-1
            let box=NSRect(x:x,y:y,width:tileW,height:tileH)
            if selected {GMRInk.card(box,fill:GMRInk.mint.withAlphaComponent(0.08),edge:GMRInk.mint.withAlphaComponent(0.58),radius:8)}
            let side:CGFloat=rows==1 ? min(40,tileW-5):min(29,tileW-5)
            let iconY=y+(rows==1 ? 8:3)
            GMRHand.draw(gesture,in:NSRect(x:box.midX-side/2,y:iconY,width:side,height:side),color:selected ? GMRInk.mint:GMRInk.muted)
            GMRInk.text(GMRInk.name(gesture),NSRect(x:x+1,y:y+tileH-18,width:tileW-2,height:16),size:10.6,
                        color:selected ? GMRInk.mint:GMRInk.muted,weight:selected ? .semibold:.regular,align:.center)
            if i<recent.count-1 && col<columns-1 && cell-tileW>=4 {
                let midpoint=x+tileW+(cell-tileW)/2,half=min(2.7,(cell-tileW)/2-0.5)
                let cy=y+tileH*0.43
                GMRInk.line(NSPoint(x:midpoint-half,y:cy-2.6),NSPoint(x:midpoint+half,y:cy),GMRInk.dim,1)
                GMRInk.line(NSPoint(x:midpoint+half,y:cy),NSPoint(x:midpoint-half,y:cy+2.6),GMRInk.dim,1)
            }
        }
    }
}

private final class GMRPrediction:GMRSection {
    override func refreshAccessibility(){
        let word:String
        if !state.enabled{word="下一个手势预测未开启。"}
        else if let g=state.guess {
            word="下一手暂时猜\(GMRInk.name(g.gesture))。在\(GMRInk.sequence(g.context))之后，有\(g.agreements)/\(g.examples)次接了它。此前\(g.correctChecks)/\(g.checks)次独立检验正确。"
        }else{word="下一手还没有足够把握，先不猜。可用一只手重复同一顺序，每个一到两秒，四轮以上。"}
        setAccessibilityLabel(word);toolTip=word
    }
    override func draw(_ dirtyRect:NSRect){
        let g=state.enabled ? state.guess:nil
        let tint=g == nil ? GMRInk.dim:GMRInk.lavender
        GMRInk.card(bounds,fill:g == nil ? GMRInk.cardFill:GMRInk.color(0x27243D),edge:tint.withAlphaComponent(0.44))
        title("下一手预测")
        if let g {
            let icon=NSRect(x:13,y:40,width:62,height:62)
            GMRInk.card(icon,fill:GMRInk.lavender.withAlphaComponent(0.09),edge:GMRInk.lavender.withAlphaComponent(0.31),radius:13)
            GMRHand.draw(g.gesture,in:icon.insetBy(dx:7,dy:7),color:GMRInk.lavender)
            let x:CGFloat=87,w=bounds.width-x-10
            GMRInk.text("暂时猜 \(GMRInk.name(g.gesture))",NSRect(x:x,y:33,width:w,height:26),size:20,
                        color:GMRInk.lavender,weight:.semibold)
            GMRInk.text("在 \(GMRInk.sequence(g.context)) 之后",NSRect(x:x,y:63,width:w,height:17),size:11.1,color:GMRInk.muted)
            GMRInk.text("近期 \(g.agreements)/\(g.examples) 次接了它",NSRect(x:x,y:82,width:w,height:18),size:11.8,
                        color:GMRInk.text,weight:.medium)
            GMRInk.text("先前独立检验 \(g.correctChecks)/\(g.checks) 次正确",NSRect(x:x,y:103,width:w,height:17),size:11,
                        color:GMRInk.dim)
        }else{
            let icon=NSRect(x:13,y:42,width:62,height:61)
            GMRInk.card(icon,fill:GMRInk.dim.withAlphaComponent(0.06),edge:GMRInk.dim.withAlphaComponent(0.25),radius:13)
            GMRInk.text("?",NSRect(x:icon.minX,y:icon.minY+9,width:icon.width,height:43),size:30,color:GMRInk.dim,
                        weight:.medium,align:.center)
            let x:CGFloat=87,w=bounds.width-x-10
            GMRInk.text(state.enabled ? "还没把握":"尚未开启",NSRect(x:x,y:38,width:w,height:25),size:20,
                        color:GMRInk.muted,weight:.semibold)
            GMRInk.text(state.enabled ? "先不猜，重复同一顺序试试。":"开启后会根据已确认顺序学习。",
                        NSRect(x:x,y:69,width:w,height:35),size:11.6,color:GMRInk.muted,wrap:true)
            if state.enabled {
                GMRInk.text("同一顺序练四轮以上",NSRect(x:x,y:105,width:w,height:17),size:11.3,color:GMRInk.dim)
            }
        }
    }
}

private final class GMROutcome:GMRSection {
    override func refreshAccessibility(){
        if state.enabled,let result=state.lastResult {
            let word="上次猜\(GMRInk.name(result.guess.gesture))，实际\(GMRInk.name(result.observed))，\(result.correct ? "猜中":"没猜中")。"
            setAccessibilityLabel(word);toolTip=word
        }else{setAccessibilityLabel("还没有已核对的猜测。");toolTip=nil}
    }
    override func draw(_ dirtyRect:NSRect){
        GMRInk.card(bounds)
        title("上一猜")
        guard state.enabled,let result=state.lastResult else {
            GMRInk.text("暂无已核对结果",NSRect(x:12,y:40,width:bounds.width-24,height:20),size:12.5,color:GMRInk.dim)
            return
        }
        let tint=result.correct ? GMRInk.mint:GMRInk.pink
        let badge=NSRect(x:bounds.width-84,y:8,width:72,height:23)
        GMRInk.card(badge,fill:tint.withAlphaComponent(0.08),edge:tint.withAlphaComponent(0.4),radius:11)
        GMRInk.text(result.correct ? "猜中了":"没猜中",NSRect(x:badge.minX+3,y:12,width:badge.width-6,height:16),
                    size:11.4,color:tint,weight:.semibold,align:.center)
        let w=(bounds.width-28)/2
        func choice(_ label:String,_ gesture:VisionHandGesture,x:CGFloat,tint:NSColor){
            GMRHand.draw(gesture,in:NSRect(x:x,y:34,width:31,height:31),color:tint)
            GMRInk.text(label+"："+GMRInk.name(gesture),NSRect(x:x+36,y:42,width:w-35,height:17),size:11.6,
                        color:tint,weight:.medium)
        }
        choice("猜",result.guess.gesture,x:12,tint:GMRInk.lavender)
        choice("实际",result.observed,x:16+w,tint:GMRInk.mint)
    }
}

private final class GMRScore:GMRSection {
    override func refreshAccessibility(){
        let word="本轮已核对预测，猜中 \(state.correct)/\(state.guessed) 次；已学习 \(state.trainedTransitions) 次有效手势转移；近期独立检验 \(state.correctContexts)/\(state.checkedContexts) 次正确。"
        setAccessibilityLabel(word);toolTip=word
    }
    override func draw(_ dirtyRect:NSRect){
        GMRInk.card(bounds)
        let names=["本轮猜中","近期独立检验","训练转移"]
        let values=[state.guessed>0 ? "\(state.correct)/\(state.guessed)":"—",
                    state.checkedContexts>0 ? "\(state.correctContexts)/\(state.checkedContexts)":"—",
                    "\(state.trainedTransitions)"]
        let cell=bounds.width/3
        for i in 0..<3 {
            let x=CGFloat(i)*cell
            if i>0{GMRInk.line(NSPoint(x:x,y:8),NSPoint(x:x,y:bounds.height-8),GMRInk.edge)}
            GMRInk.text(names[i],NSRect(x:x+4,y:6,width:cell-8,height:15),size:10.6,color:GMRInk.dim,align:.center)
            let raw=values[i] as NSString
            var font:CGFloat=17.5
            while font>9.5 && raw.size(withAttributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:font,weight:.semibold)]).width>cell-10 {font-=0.5}
            GMRInk.text(values[i],NSRect(x:x+4,y:22,width:cell-8,height:23),size:font,
                        color:i==0 ? GMRInk.mint:(i==1 ? GMRInk.lavender:GMRInk.text),weight:.semibold,align:.center,mono:true)
        }
    }
}

private final class GMRRoot:NSView {
    var arrange:((NSSize)->Void)?
    override var isFlipped:Bool{true}
    override func setFrameSize(_ newSize:NSSize){super.setFrameSize(newSize);needsLayout=true}
    override func layout(){super.layout();arrange?(bounds.size)}
    override func draw(_ dirtyRect:NSRect){
        let shape=GMRInk.box(bounds.insetBy(dx:0.5,dy:0.5),18)
        NSGradient(starting:GMRInk.color(0x20243B),ending:GMRInk.background)?.draw(in:shape,angle:90)
        GMRInk.edge.setStroke();shape.lineWidth=1;shape.stroke()
    }
}

private final class GMRPanel:NSPanel {
    override var canBecomeKey:Bool{true}
    override var canBecomeMain:Bool{false}
}

/// A read-only renderer of the host's real short-term session snapshots.
/// No camera access, memory mutation, classification, or persistence.
final class GestureMemoryRoom:NSObject,NSWindowDelegate {
    static let preferredSize=NSSize(width:442,height:570)
    private static let minimumWidth:CGFloat=310
    var onClear:(()->Void)?
    var onEnd:(()->Void)?
    var visible:Bool{window?.isVisible == true}
    var reviewView:NSView{root}
    private let root=GMRRoot(frame:NSRect(origin:.zero,size:GestureMemoryRoom.preferredSize))
    private var window:GMRPanel?
    private var state=GMRSnapshot(enabled:false,recent:[],guess:nil,lastResult:nil,correct:0,guessed:0,
                                  trainedTransitions:0,checkedContexts:0,correctContexts:0)
    private let header:GMRHeader
    private let history:GMRHistory
    private let prediction:GMRPrediction
    private let outcome:GMROutcome
    private let score:GMRScore
    private let clear=GMRButton("清空重学")
    private let end=GMRButton("结束记忆",tone:.end)
    private let close=GMRButton("关闭",tone:.close)
    private let footer=NSTextField(labelWithString:"结束记忆不会关闭相机。")

    override init(){
        let initial=GMRSnapshot(enabled:false,recent:[],guess:nil,lastResult:nil,correct:0,guessed:0,
                               trainedTransitions:0,checkedContexts:0,correctContexts:0)
        header=GMRHeader(initial,identifier:"gesture-memory-header")
        history=GMRHistory(initial,identifier:"gesture-memory-history")
        prediction=GMRPrediction(initial,identifier:"gesture-memory-prediction")
        outcome=GMROutcome(initial,identifier:"gesture-memory-outcome")
        score=GMRScore(initial,identifier:"gesture-memory-score")
        super.init()
        root.appearance=NSAppearance(named:.darkAqua)
        for section in [header,history,prediction,outcome,score] as [GMRSection] {
            section.refreshAccessibility();root.addSubview(section)
        }
        func key(_ button:GMRButton,_ id:String,_ action:Selector,_ help:String){
            button.identifier=NSUserInterfaceItemIdentifier(id);button.target=self;button.action=action
            button.toolTip=help;button.setAccessibilityHelp(help);root.addSubview(button)
        }
        key(clear,"gesture-memory-clear",#selector(clearPressed),"清空当前短时手势记忆，继续本轮重新学习。")
        key(end,"gesture-memory-end",#selector(endPressed),"结束当前手势记忆，不改变相机开关。")
        key(close,"gesture-memory-close",#selector(endPressed),"关闭面板并结束手势记忆，不改变相机开关。")
        close.setAccessibilityLabel("关闭并结束记忆")
        footer.identifier=NSUserInterfaceItemIdentifier("gesture-memory-footer")
        footer.font=NSFont.systemFont(ofSize:11.1);footer.textColor=GMRInk.dim
        footer.alignment = .center;footer.isSelectable=false;root.addSubview(footer)
        clear.isEnabled=false
        root.arrange={[weak self] size in self?.arrange(size)}
        clear.nextKeyView=end;end.nextKeyView=close;close.nextKeyView=clear
        arrange(root.bounds.size)
    }
    private func arrange(_ size:NSSize){
        let margin:CGFloat=size.width<380 ? 12:16
        let w=size.width-2*margin
        close.frame=NSRect(x:size.width-margin-27,y:13,width:27,height:27)
        header.frame=NSRect(x:margin,y:13,width:w-36,height:49)
        history.frame=NSRect(x:margin,y:68,width:w,height:148)
        prediction.frame=NSRect(x:margin,y:227,width:w,height:132)
        outcome.frame=NSRect(x:margin,y:370,width:w,height:76)
        score.frame=NSRect(x:margin,y:457,width:w,height:48)
        let gap:CGFloat=9,left=floor((w-gap)/2)
        clear.frame=NSRect(x:margin,y:513,width:left,height:33)
        end.frame=NSRect(x:clear.frame.maxX+gap,y:513,width:w-left-gap,height:33)
        footer.frame=NSRect(x:margin,y:549,width:w,height:17)
        root.needsDisplay=true
        for view in root.subviews{view.needsDisplay=true}
    }
    func update(_ state:GestureSequence.Snapshot){
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.update(state)};return}
        guard state != self.state else{return}
        self.state=state
        for section in [header,history,prediction,outcome,score] as [GMRSection] {section.state=state}
        clear.isEnabled=state.enabled;clear.needsDisplay=true
    }
    /// A suitable panel rectangle must fit wholly inside a free region next
    /// to the anchor. If none fits, leave the conversation unobstructed.
    static func placement(near anchor:NSRect,in area:NSRect)->NSRect? {
        let size=preferredSize,gap:CGFloat=12
        guard area.width>=minimumWidth,area.height>=size.height else{return nil}
        let clipped=anchor.intersection(area)
        if clipped.isNull || clipped.isEmpty {
            return NSRect(x:area.minX,y:area.midY-size.height/2,width:min(size.width,area.width),height:size.height)
        }
        let sides=[NSRect(x:area.minX,y:area.minY,width:max(0,clipped.minX-area.minX-gap),height:area.height),
                   NSRect(x:clipped.maxX+gap,y:area.minY,width:max(0,area.maxX-clipped.maxX-gap),height:area.height)]
        let vertical=[NSRect(x:area.minX,y:clipped.maxY+gap,width:area.width,height:max(0,area.maxY-clipped.maxY-gap)),
                      NSRect(x:area.minX,y:area.minY,width:area.width,height:max(0,clipped.minY-area.minY-gap))]
        // Prefer the side with more available width. A vertical placement is
        // a fallback when the conversation leaves less room on either side.
        for region in sides.sorted(by:{$0.width>$1.width})+vertical.sorted(by:{$0.height>$1.height}) {
            guard region.width>=minimumWidth,region.height>=size.height else{continue}
            let w=min(size.width,region.width)
            let idealX=region.maxX<=clipped.minX ? region.maxX-w:(region.minX>=clipped.maxX ? region.minX:clipped.midX-w/2)
            let idealY=clipped.midY-size.height/2
            let result=NSRect(x:max(region.minX,min(idealX,region.maxX-w)),
                              y:max(region.minY,min(idealY,region.maxY-size.height)),width:w,height:size.height)
            if area.contains(result) && !result.intersects(anchor){return result}
        }
        return nil
    }
    private func makePanel()->GMRPanel {
        let panel=GMRPanel(contentRect:NSRect(origin:.zero,size:Self.preferredSize),
            styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.title="星芽 · 手势短时记忆";panel.contentView=root
        root.autoresizingMask=[.width,.height]
        panel.appearance=NSAppearance(named:.darkAqua);panel.backgroundColor = .clear
        panel.isOpaque=false;panel.hasShadow=true;panel.level = .floating
        panel.isReleasedWhenClosed=false;panel.hidesOnDeactivate=false;panel.sharingType = .none
        panel.isMovableByWindowBackground=true;panel.becomesKeyOnlyIfNeeded=true
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.delegate=self
        return panel
    }
    func show(near anchor:NSRect){
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.show(near:anchor)};return}
        let screen=NSScreen.screens.first{$0.frame.contains(NSPoint(x:anchor.midX,y:anchor.midY))} ?? NSScreen.main
        guard let area=screen?.visibleFrame,let frame=Self.placement(near:anchor,in:area) else{hide();return}
        let panel=window ?? makePanel();window=panel
        panel.setFrame(frame,display:false);root.needsLayout=true;root.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
    }
    func hide(){
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.hide()};return}
        window?.orderOut(nil)
    }
    @objc private func clearPressed(){guard state.enabled else{return};onClear?()}
    @objc private func endPressed(){hide();onEnd?()}
    func windowShouldClose(_ sender:NSWindow)->Bool{endPressed();return false}
}
