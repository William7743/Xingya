// Public host/UI types are defined exactly in RuleRoom.swift.
// The host owns stimuli, contextual inference, feedback, scoring and vision.
import AppKit

enum RuleSign: Int, CaseIterable { case fist, palm, point, peace }
enum RuleStage: Equatable { case ready, release, observe, answer, timeout, noCamera }
struct RuleExchange: Equatable {
    let index: Int
    let cue: RuleSign
    let response: RuleSign
    let before: Float
    var correct: Bool? = nil
    var after: Float? = nil
}
struct RuleRoomState: Equatable {
    var camera = false
    var available = false
    var stage: RuleStage = .ready
    var progress: Float = 0
    var seconds: Int = 0
    var turn = 1
    var score = 0
    var graded = 0
    var tilt: Float = 0 // -1照做; -0.2...0.2试探; +1互换. Not a probability.
    var pending: RuleExchange? // only when stage == .answer
    var history = [RuleExchange]() // up to six completed exchanges, chronological; skip: correct=nil, after=before
}
enum RuleRoomAction {
    case present(RuleSign), judge(Bool), skip, restart, camera(Bool), retry, close
}
private enum RRInk {
    static func c(_ hex:UInt32,_ alpha:CGFloat=1)->NSColor {
        NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,
                blue:CGFloat(hex&255)/255,alpha:alpha)
    }
    static let base=c(0x101525),edge=c(0x344058),panel=c(0x182137),text=c(0xF1F2FC)
    static let muted=c(0xA9B6D1),dim=c(0x8291AF),mint=c(0x91E8D8),lilac=c(0xC2B5F5),rose=c(0xF3A9CA)
    static func box(_ rect:NSRect,_ radius:CGFloat=11)->NSBezierPath {
        NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius)
    }
    static func card(_ rect:NSRect,fill:NSColor=panel,edge:NSColor=RRInk.edge,radius:CGFloat=11){
        let p=box(rect.insetBy(dx:0.5,dy:0.5),radius);fill.setFill();p.fill();edge.setStroke();p.lineWidth=1;p.stroke()
    }
    static func line(_ a:NSPoint,_ b:NSPoint,_ color:NSColor,_ width:CGFloat=1){
        let path=NSBezierPath();path.move(to:a);path.line(to:b);path.lineWidth=width;path.lineCapStyle = .round;color.setStroke();path.stroke()
    }
    static func dot(_ p:NSPoint,_ radius:CGFloat,_ color:NSColor){
        color.setFill();NSBezierPath(ovalIn:NSRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2)).fill()
    }
    static func label(_ s:String,_ rect:NSRect,_ size:CGFloat,_ color:NSColor=muted,
                      _ weight:NSFont.Weight = .regular,_ align:NSTextAlignment = .left,mono:Bool=false,wrap:Bool=false){
        let style=NSMutableParagraphStyle();style.alignment=align;style.lineBreakMode=wrap ? .byWordWrapping:.byTruncatingTail
        let font=mono ? NSFont.monospacedDigitSystemFont(ofSize:size,weight:weight):NSFont.systemFont(ofSize:size,weight:weight)
        (s as NSString).draw(in:rect,withAttributes:[.font:font,.foregroundColor:color,.paragraphStyle:style])
    }
    static func height(_ s:String,width:CGFloat,size:CGFloat)->CGFloat {
        let style=NSMutableParagraphStyle();style.lineBreakMode = .byWordWrapping
        let r=(s as NSString).boundingRect(with:NSSize(width:max(16,width),height:2000),options:[.usesLineFragmentOrigin,.usesFontLeading],
            attributes:[.font:NSFont.systemFont(ofSize:size),.paragraphStyle:style])
        return ceil(r.height)+4
    }
    static func name(_ h:RuleSign)->String {
        switch h {case .fist:return "拳头";case .palm:return "手掌";case .point:return "食指";case .peace:return "比耶"}
    }
    static func tendency(_ value:Float)->String {
        if abs(value)<0.2 {return "试探"}
        return value<0 ? "照做" : "互换"
    }
    static func tiltText(_ value:Float)->String {String(format:"%+.2f",Double(value))}

}

/// Palm-facing original icons, drawn in a common upright coordinate system.
private enum RRHandArt {
    static func paint(_ hand:RuleSign,_ rect:NSRect,_ color:NSColor){
        let size=min(rect.width,rect.height);guard size>0 else{return}
        let origin=NSPoint(x:rect.midX-size/2,y:rect.midY-size/2)
        func xy(_ x:CGFloat,_ y:CGFloat)->NSPoint {NSPoint(x:origin.x+x*size/100,y:origin.y+y*size/100)}
        let form=NSBezierPath()
        func m(_ x:CGFloat,_ y:CGFloat){form.move(to:xy(x,y))}
        func l(_ x:CGFloat,_ y:CGFloat){form.line(to:xy(x,y))}
        func c(_ x:CGFloat,_ y:CGFloat,_ a:CGFloat,_ b:CGFloat,_ d:CGFloat,_ e:CGFloat){form.curve(to:xy(x,y),controlPoint1:xy(a,b),controlPoint2:xy(d,e))}
        switch hand {
        case .fist:
            m(31,94);l(31,83);c(15,66,27,80,18,74);c(12,43,10,58,8,48)
            c(23,32,14,37,18,32);c(35,26,23,23,32,22);c(50,23,39,18,46,19)
            c(64,25,55,19,62,20);c(80,30,69,22,78,24);c(87,45,87,34,89,39)
            l(87,61);c(71,83,87,72,80,80);l(71,94);l(31,94)
        case .peace:
            m(32,94);l(32,82);c(16,66,24,77,18,73);c(13,47,10,57,10,50)
            c(32,43,17,38,26,37);l(19,14);c(30,8,15,5,25,2);l(48,39)
            l(64,9);c(76,15,68,1,82,4);l(62,47)
            c(74,40,66,41,71,38);c(85,49,80,40,85,44);l(86,61)
            c(70,82,86,72,79,79);l(70,94);l(32,94)
        case .point:
            m(32,94);l(32,82);c(16,66,24,77,18,73);c(13,47,10,57,10,50)
            c(32,43,18,38,26,37);l(32,13);c(46,13,32,3,46,3);l(47,44)
            c(60,40,50,38,58,38);c(72,43,64,37,70,39);c(85,49,78,40,85,44);l(86,61)
            c(70,82,86,72,79,79);l(70,94);l(32,94)
        case .palm:
            m(32,94);l(32,83);c(20,70,28,79,23,76);l(7,51);c(17,42,2,42,10,37)
            l(29,53);l(28,20);c(40,19,28,10,40,10);l(41,43);l(43,10)
            c(56,10,43,1,56,1);l(56,43);l(60,15);c(72,17,61,6,73,8)
            l(71,47);l(76,29);c(87,32,78,21,88,23);l(86,59)
            c(70,82,85,71,79,79);l(70,94);l(32,94)
        }
        form.close();form.lineJoinStyle = .round;form.lineCapStyle = .round
        color.withAlphaComponent(0.87).setFill();form.fill();color.setStroke();form.lineWidth=max(0.65,size*0.018);form.stroke()
        let seams=NSBezierPath()
        func sm(_ x:CGFloat,_ y:CGFloat){seams.move(to:xy(x,y))}
        func sl(_ x:CGFloat,_ y:CGFloat){seams.line(to:xy(x,y))}
        func sc(_ x:CGFloat,_ y:CGFloat,_ a:CGFloat,_ b:CGFloat,_ d:CGFloat,_ e:CGFloat){seams.curve(to:xy(x,y),controlPoint1:xy(a,b),controlPoint2:xy(d,e))}
        switch hand {
        case .fist:
            sm(35,27);sl(35,45);sm(50,25);sl(50,47);sm(64,27);sl(64,48);sm(80,31);sl(80,49)
            sm(15,51);sc(36,44,25,43,30,40);sc(55,56,44,42,55,49);sl(42,63);sc(62,70,49,63,56,67)
        case .peace:
            sm(33,45);sc(48,55,39,45,43,49);sm(62,47);sl(62,57);sm(74,43);sl(74,55)
            sm(17,52);sc(35,45,24,51,28,43);sc(52,56,44,43,53,49);sl(41,63)
        case .point:
            sm(33,45);sc(48,55,39,45,43,49);sm(60,43);sl(60,57);sm(72,44);sl(72,55)
            sm(17,52);sc(35,45,24,51,28,43);sc(52,56,44,43,53,49);sl(41,63)
        case .palm:
            sm(29,53);sc(43,70,35,57,40,66);sm(44,55);sc(71,56,53,50,62,51)
        }
        RRInk.base.withAlphaComponent(0.7).setStroke();seams.lineWidth=max(0.65,size*0.025);seams.lineCapStyle = .round;seams.stroke()
    }
    static func placeholder(_ rect:NSRect,locked:Bool,color:NSColor){
        let side=min(rect.width,rect.height),center=NSPoint(x:rect.midX,y:rect.midY)
        let tile=NSRect(x:center.x-side*0.42,y:center.y-side*0.42,width:side*0.84,height:side*0.84)
        let p=RRInk.box(tile,9);RRInk.c(0x25304B,0.68).setFill();p.fill();color.withAlphaComponent(0.36).setStroke();p.lineWidth=1;p.stroke()
        if locked {
            let w=side*0.34,h=side*0.27
            let body=RRInk.box(NSRect(x:center.x-w/2,y:center.y-h/2+3,width:w,height:h),3)
            color.withAlphaComponent(0.9).setFill();body.fill()
            let shackle=NSBezierPath();shackle.move(to:NSPoint(x:center.x-w*0.30,y:center.y-h*0.20));shackle.curve(to:NSPoint(x:center.x+w*0.30,y:center.y-h*0.20),controlPoint1:NSPoint(x:center.x-w*0.30,y:center.y-side*0.36),controlPoint2:NSPoint(x:center.x+w*0.30,y:center.y-side*0.36))
            color.setStroke();shackle.lineWidth=1.8;shackle.lineCapStyle = .round;shackle.stroke()
            RRInk.dot(NSPoint(x:center.x,y:center.y+3),max(1,side*0.037),RRInk.base)
        } else {
            for x in [-1,0,1] {RRInk.dot(NSPoint(x:center.x+CGFloat(x)*side*0.16,y:center.y),1.8,color.withAlphaComponent(0.64))}
        }
    }
}


private class RRFlipped:NSView {override var isFlipped:Bool {true}}
private final class RRRoot:RRFlipped {
    var arrange:((NSSize)->Void)?
    override var acceptsFirstResponder:Bool {true}
    override var needsPanelToBecomeKey:Bool {true}
    override func setFrameSize(_ size:NSSize){super.setFrameSize(size);needsLayout=true}
    override func layout(){super.layout();arrange?(bounds.size)}
    override func mouseDown(with event:NSEvent) {
        window?.makeFirstResponder(self)
        if convert(event.locationInWindow,from:nil).y<54 {window?.performDrag(with:event)}
    }
    override func draw(_ dirtyRect:NSRect) {
        let p=RRInk.box(bounds.insetBy(dx:0.5,dy:0.5),18)
        NSGradient(starting:RRInk.c(0x242A44),ending:RRInk.base)?.draw(in:p,angle:90)
        RRInk.edge.setStroke();p.lineWidth=1;p.stroke()
    }
}
private final class RRPaint:RRFlipped {
    var paint:((NSRect)->Void)?
    override func draw(_ dirtyRect:NSRect){paint?(bounds)}
    func describe(_ value:String) {
        setAccessibilityElement(true);setAccessibilityRole(.staticText);setAccessibilityLabel(value)
        toolTip=value;needsDisplay=true
    }
}
private final class RRButton:NSButton {
    enum Style {case choice,quiet,segment,yes,no,close}
    let style:Style
    let sign:RuleSign?
    var selected=false {didSet{needsDisplay=true;setAccessibilityValue(selected ? "已选中":"未选中")}}
    private var tracking:NSTrackingArea?,hover=false
    init(_ title:String,_ style:Style = .quiet,sign:RuleSign?=nil) {
        self.style=style;self.sign=sign
        super.init(frame:.zero);self.title=title;isBordered=false;setButtonType(.momentaryPushIn);focusRingType = .none
        setAccessibilityLabel(title)
    }
    required init?(coder:NSCoder){fatalError("Programmatic view")}
    override var isFlipped:Bool {true}
    override var needsPanelToBecomeKey:Bool {true}
    override var acceptsFirstResponder:Bool {isEnabled}
    override var isEnabled:Bool {didSet{needsDisplay=true}}
    override func becomeFirstResponder()->Bool{needsDisplay=true;return super.becomeFirstResponder()}
    override func resignFirstResponder()->Bool{needsDisplay=true;return super.resignFirstResponder()}
    override func updateTrackingAreas() {
        if let tracking {removeTrackingArea(tracking)}
        let area=NSTrackingArea(rect:bounds,options:[.activeAlways,.mouseEnteredAndExited,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area);tracking=area;super.updateTrackingAreas()
    }
    override func mouseEntered(with event:NSEvent){hover=true;needsDisplay=true}
    override func mouseExited(with event:NSEvent){hover=false;needsDisplay=true}
    override func accessibilityPerformPress()->Bool {
        guard isEnabled else{return false};performClick(nil);return true
    }
    override func draw(_ dirtyRect:NSRect) {
        let bright=isEnabled && (hover || isHighlighted)
        let focus=window?.isKeyWindow==true && window?.firstResponder===self
        if style == .close {
            if bright || focus {RRInk.card(bounds,fill:RRInk.c(0x35405B),edge:focus ? RRInk.lilac:RRInk.edge,radius:7)}
            RRInk.line(NSPoint(x:bounds.midX-4,y:bounds.midY-4),NSPoint(x:bounds.midX+4,y:bounds.midY+4),RRInk.muted,1.5)
            RRInk.line(NSPoint(x:bounds.midX+4,y:bounds.midY-4),NSPoint(x:bounds.midX-4,y:bounds.midY+4),RRInk.muted,1.5)
            return
        }
        let color=style == .yes ? RRInk.mint:(style == .no ? RRInk.rose:RRInk.text)
        let foreground=selected ? RRInk.mint:(isEnabled ? color:RRInk.dim.withAlphaComponent(0.62))
        let bg=selected ? RRInk.c(0x35435F):RRInk.c(bright ? 0x303E58:0x202A40)
        let edge=focus ? RRInk.lilac:(selected || (bright && style == .choice) ? RRInk.mint:RRInk.edge)
        RRInk.card(bounds,fill:bg,edge:edge,radius:8)
        if let sign {
            let side=min(30,bounds.height-21)
            RRHandArt.paint(sign,NSRect(x:bounds.midX-side/2,y:3,width:side,height:side),isEnabled ? RRInk.mint:foreground)
            RRInk.label("\(sign.rawValue+1)",NSRect(x:6,y:5,width:14,height:15),10,foreground,.medium,.left,mono:true)
            RRInk.label(RRInk.name(sign),NSRect(x:2,y:bounds.height-19,width:bounds.width-4,height:17),12,foreground,.semibold,.center)
        } else {
            RRInk.label(title,NSRect(x:2,y:(bounds.height-17)/2,width:bounds.width-4,height:19),12,foreground,.semibold,.center)
        }
    }
}
private final class RRPanel:NSPanel {
    var shortcut:((NSEvent)->Bool)?
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
    override func sendEvent(_ event:NSEvent) {
        if event.type == .keyDown,shortcut?(event)==true{return}
        super.sendEvent(event)
    }
}

/// The room projects host snapshots and emits user intents. It has no camera,
/// model, scorer, global key listener or independent turn counter.
final class RuleRoom:NSObject,NSWindowDelegate {
    private static let preferred=NSSize(width:430,height:555)
    private static let minimum=NSSize(width:300,height:402)
    private let root=RRRoot(frame:NSRect(origin:.zero,size:preferred))
    private let scroll=NSScrollView(),document=RRFlipped()
    private let header=RRPaint(),intro=RRPaint(),modeHint=RRPaint(),stage=RRPaint(),tilt=RRPaint(),history=RRPaint(),footer=RRPaint()
    private let close=RRButton("关闭默契挑战",.close),restart=RRButton("清空记录")
    private let manual=RRButton("手动出题",.segment),camera=RRButton("镜头出题",.segment)
    private let choices=RuleSign.allCases.map{RRButton(RRInk.name($0),.choice,sign:$0)}
    private let yes=RRButton("对了 · Y",.yes),no=RRButton("不对 · N",.no),skip=RRButton("跳过 · S"),retry=RRButton("重试 · Space",.yes)
    private var panel:RRPanel?
    private var state:RuleRoomState
    private let onAction:(RuleRoomAction)->Void
    private var awaiting=false
    private var intentSerial=0
    private var lastIntent = -Double.infinity
    var visible:Bool {panel?.isVisible==true}
    var reviewView:NSView {root}

    init(state:RuleRoomState,_ onAction:@escaping (RuleRoomAction)->Void) {
        self.state=state;self.onAction=onAction
        super.init()
        root.appearance=NSAppearance(named:.darkAqua)
        root.setAccessibilityRole(.group);root.setAccessibilityLabel("星芽的默契挑战")
        root.arrange={[weak self] in self?.arrange($0)}
        scroll.documentView=document;scroll.drawsBackground=false;scroll.borderType = .noBorder
        scroll.hasVerticalScroller=true;scroll.scrollerStyle = .overlay;scroll.autohidesScrollers=true
        scroll.horizontalScrollElasticity = .none
        for view in [header,scroll,footer,close,restart] {root.addSubview(view)}
        for view in [intro,manual,camera,modeHint,stage,tilt,history,yes,no,skip,retry]+choices {document.addSubview(view)}
        func bind(_ button:RRButton,_ id:String,_ action:Selector,_ help:String) {
            button.identifier=NSUserInterfaceItemIdentifier("rule-"+id);button.target=self;button.action=action
            button.toolTip=help;button.setAccessibilityHelp(help)
        }
        bind(close,"close",#selector(closePressed),"关闭面板（Esc）")
        bind(restart,"restart",#selector(restartPressed),"清空轮次和反馈，重新开始")
        bind(manual,"manual",#selector(manualPressed),"按钮、口令或键盘出题")
        bind(camera,"camera",#selector(cameraPressed),"在你已开启星芽视觉时使用镜头出题")
        for (button,sign) in zip(choices,RuleSign.allCases) {
            button.tag=sign.rawValue;bind(button,"present-\(sign.rawValue)",#selector(presentPressed(_:)),"出\(RRInk.name(sign))（\(sign.rawValue+1)）")
        }
        bind(yes,"correct",#selector(yesPressed),"这次的手势合乎你心里的规则（Y）")
        bind(no,"wrong",#selector(noPressed),"这次的手势不合乎你心里的规则（N）")
        bind(skip,"skip",#selector(skipPressed),"跳过这一轮，不作判断（S）")
        bind(retry,"retry",#selector(retryPressed),"再试一次镜头识别（空格）")
        let views:[(RRPaint,String,(NSRect)->Void)] = [
            (header,"header",{[weak self] in self?.drawHeader($0)}),
            (intro,"intro",{[weak self] in self?.drawIntro($0)}),
            (modeHint,"mode-hint",{[weak self] in self?.drawModeHint($0)}),
            (stage,"stage",{[weak self] in self?.drawStage($0)}),
            (tilt,"tilt",{[weak self] in self?.drawTilt($0)}),
            (history,"history",{[weak self] in self?.drawHistory($0)}),
            (footer,"footer",{[weak self] in self?.drawFooter($0)})
        ]
        for (v,id,draw) in views {v.identifier=NSUserInterfaceItemIdentifier("rule-"+id);v.paint=draw}
        let keyViews:[NSView]=[manual,camera]+choices+[yes,no,skip,retry,restart,close]
        for i in keyViews.indices {keyViews[i].nextKeyView=keyViews[(i+1)%keyViews.count]}
        refresh();arrange(root.bounds.size)
    }

    private var canPresent:Bool {!awaiting && !state.camera && state.stage == .ready}
    private var exchange:RuleExchange? {state.stage == .answer ? state.pending:nil}
    private var canJudge:Bool {!awaiting && exchange != nil}
    private var canRetry:Bool {!awaiting && state.camera && (state.stage == .timeout || state.stage == .noCamera)}
    private var canChangeMode:Bool {!awaiting && state.stage != .answer}
    private var canCamera:Bool {canChangeMode && state.available && !state.camera}
    private var shownHistory:[RuleExchange] {Array(state.history.suffix(6))}
    private var phaseText:String {
        if awaiting {return "正在处理…"}
        switch state.stage {
        case .ready:return state.camera ? "请向镜头出手势":"请出题"
        case .release:return "请先放下手，准备下一题"
        case .observe:return "正在识别手势…"
        case .answer:return "请按心里的规则给星芽反馈"
        case .timeout:return "本轮未识别到手势"
        case .noCamera:return "镜头暂不可用"
        }
    }
    private func evidence(_ item:RuleExchange)->String {
        if item.cue == .point || item.cue == .peace {return "固定照做，与隐藏规则无关"}
        let motion=item.cue==item.response ? "照做":"互换"
        return abs(item.before)<0.2 ? "规则尚不明确，试着"+motion:"此前反馈倾向"+RRInk.tendency(item.before)+"，这次选择"+motion
    }
    private func delta(_ item:RuleExchange)->String {
        let a=item.after ?? item.before
        return RRInk.tiltText(item.before)+" → "+RRInk.tiltText(a)
    }
    func update(_ s:RuleRoomState) {
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.update(s)};return}
        let changed=state.stage != s.stage || state.camera != s.camera || state.turn != s.turn || state.pending != s.pending || state.history != s.history || state.available != s.available
        if changed {awaiting=false;intentSerial += 1}
        if s != state || changed {
            state=s;refresh();arrange(root.bounds.size)
        }
    }
    private func refresh() {
        manual.selected = !state.camera;camera.selected=state.camera
        manual.isEnabled=canChangeMode && state.camera;camera.isEnabled=canCamera
        for button in choices {button.isEnabled=canPresent;button.isHidden=state.camera}
        yes.isEnabled=canJudge;no.isEnabled=canJudge;skip.isEnabled=canJudge
        yes.isHidden=exchange==nil;no.isHidden=exchange==nil;skip.isHidden=exchange==nil
        retry.isHidden = !(state.camera && (state.stage == .timeout || state.stage == .noCamera));retry.isEnabled=canRetry
        header.describe("默契挑战。第 \(state.turn) 轮，答对 \(state.score) / \(state.graded)")
        intro.describe("心里选照做或互换，随时悄悄换。出拳头或手掌，星芽用右手答，只需告诉它对不对。食指和比耶总是照做。")
        modeHint.describe(modeText)
        if let item=exchange {
            stage.describe("看到 \(RRInk.name(item.cue))，星芽右手回答 \(RRInk.name(item.response))。\(evidence(item))。\(phaseText)")
        }else{stage.describe(phaseText)}
        tilt.describe(tiltDescription)
        history.describe(shownHistory.isEmpty ? "还没有反馈记录":shownHistory.map{"第 \($0.index) 轮，\(RRInk.name($0.cue))到\(RRInk.name($0.response))，\(result($0))，倾向 \(delta($0))"}.joined(separator:"。"))
        footer.describe("手动模式支持中英口令。关闭或清空记录。")
    }
    private var modeText:String {
        if state.camera {return state.available ? "镜头出题 · 等星芽认出一个手势":"请先开启星芽视觉，再重试或切回手动"}
        return state.available ? "按键 1–4，或说「我出拳头」等口令":"按键 1–4 或口令 · 开启星芽视觉后可用镜头"
    }
    private var tiltDescription:String {
        let current=RRInk.tendency(state.tilt)+" "+RRInk.tiltText(state.tilt)
        return "规则倾向 \(current)。"+(shownHistory.last.map{"上轮倾向 \(delta($0))，\(result($0))"} ?? "还未收到反馈")
    }
    private func result(_ item:RuleExchange)->String {
        if let correct=item.correct {return correct ? "对了":"不对"}
        return "跳过"
    }

    private func arrange(_ size:NSSize) {
        let w=size.width,h=size.height,margin:CGFloat=12,content=w-2*margin
        header.frame=NSRect(x:margin,y:10,width:content-28,height:42)
        close.frame=NSRect(x:w-39,y:10,width:27,height:27)
        footer.frame=NSRect(x:margin,y:h-32,width:max(20,content-78),height:24)
        restart.frame=NSRect(x:w-margin-76,y:h-35,width:76,height:26)
        scroll.frame=NSRect(x:0,y:55,width:w,height:max(10,h-95))
        var y:CGFloat=0
        func place(_ view:NSView,_ height:CGFloat) {
            view.frame=NSRect(x:margin,y:y,width:content,height:height);y+=height+7
        }
        let compact=h<480
        let introHeight:CGFloat = w<350 ? (compact ? 46:57):34
        place(intro,introHeight)
        let half=(content-6)/2
        manual.frame=NSRect(x:margin,y:y,width:half,height:28)
        camera.frame=NSRect(x:margin+half+6,y:y,width:half,height:28);y += 30
        place(modeHint,18)
        if !state.camera {
            let width=(content-15)/4
            let buttonHeight:CGFloat=compact ? 40:49
            for (i,b) in choices.enumerated() {b.frame=NSRect(x:margin+CGFloat(i)*(width+5),y:y,width:width,height:buttonHeight)}
            y+=buttonHeight+7
        }
        place(stage,exchange==nil ? (compact ? 74:82):(compact ? 89:109))
        if exchange != nil {
            let width=(content-12)/3
            for (i,b) in [yes,no,skip].enumerated(){b.frame=NSRect(x:margin+CGFloat(i)*(width+6),y:y,width:width,height:30)}
            y+=37
        } else if !retry.isHidden {place(retry,30)}
        place(tilt,74)
        place(history,shownHistory.isEmpty ? 51:CGFloat(24+shownHistory.count*19))
        document.setFrameSize(NSSize(width:w,height:max(y,scroll.contentSize.height)))
        root.needsDisplay=true
        for v in [header,intro,modeHint,stage,tilt,history,footer] {v.needsDisplay=true}
    }

    private func drawHeader(_ r:NSRect) {
        RRInk.label("星芽 · 默契挑战",NSRect(x:0,y:0,width:r.width,height:26),19,RRInk.text,.semibold)
        RRInk.label("第 \(state.turn) 轮   ·   答对 \(state.score) / \(state.graded)",NSRect(x:0,y:27,width:r.width,height:17),11.7,RRInk.mint,.medium)
    }
    private func drawIntro(_ r:NSRect) {
        RRInk.label("心里选照做或互换，随时悄悄换。你出拳头或手掌，星芽用右手回答，靠反馈摸索规则。食指、比耶总是照做。",r,12,RRInk.muted,.regular,.left,wrap:true)
    }
    private func drawModeHint(_ r:NSRect) {
        RRInk.label(modeText,r,r.width<310 ? 10.1:11,RRInk.dim)
    }
    private func drawStage(_ r:NSRect) {
        RRInk.card(r)
        if let item=exchange {
            let w=r.width/2,side:CGFloat=r.height<100 ? 34:43
            for (i,caption,sign,color) in [(0,"你出题",item.cue,RRInk.lilac),(1,"星芽右手",item.response,RRInk.mint)] {
                let x=CGFloat(i)*w
                RRInk.label(caption,NSRect(x:x,y:7,width:w,height:15),11,RRInk.muted,.medium,.center)
                RRHandArt.paint(sign,NSRect(x:x+w/2-side/2,y:22,width:side,height:side),color)
                RRInk.label(RRInk.name(sign),NSRect(x:x,y:22+side,width:w,height:17),13,color,.semibold,.center)
            }
            RRInk.label("→",NSRect(x:r.midX-12,y:40,width:24,height:22),19,RRInk.dim,.medium,.center)
            RRInk.label(evidence(item),NSRect(x:7,y:r.height-21,width:r.width-14,height:17),12,RRInk.lilac,.medium,.center)
        }else{
            let side:CGFloat=r.height<80 ? 30:36
            RRHandArt.placeholder(NSRect(x:r.midX-side/2,y:4,width:side,height:side),locked:false,color:RRInk.lilac)
            RRInk.label(phaseText,NSRect(x:8,y:side+7,width:r.width-16,height:20),13,RRInk.text,.semibold,.center)
            if state.camera && (state.stage == .observe || state.stage == .release || state.stage == .ready) {
                let fraction=CGFloat(min(1,max(0,state.progress.isFinite ? state.progress:0)))
                let track=NSRect(x:15,y:r.height-10,width:r.width-55,height:4)
                RRInk.card(track,fill:RRInk.c(0x34415B),edge:RRInk.edge,radius:2)
                if fraction>0 {
                    let fill=RRInk.box(NSRect(x:track.minX,y:track.minY,width:track.width*fraction,height:4),2);RRInk.mint.setFill();fill.fill()
                }
                RRInk.label("\(max(0,state.seconds))秒",NSRect(x:r.width-36,y:r.height-15,width:32,height:16),10,RRInk.dim,.regular,.right)
            }else{
                RRInk.label(state.camera ? "请重试或切回手动":"选一个手势，星芽就会出右手",NSRect(x:8,y:r.height-18,width:r.width-16,height:15),11,RRInk.dim,.regular,.center)
            }
        }
    }
    private func drawTilt(_ r:NSRect) {
        RRInk.card(r)
        RRInk.label("规则倾向",NSRect(x:10,y:7,width:82,height:18),12,RRInk.text,.semibold)
        RRInk.label(RRInk.tendency(state.tilt)+"  "+RRInk.tiltText(state.tilt),NSRect(x:92,y:7,width:r.width-103,height:18),12,RRInk.mint,.semibold,.right)
        let left:CGFloat=14,right=r.width-14,center=r.midX,y:CGFloat=36
        RRInk.line(NSPoint(x:left,y:y),NSPoint(x:right,y:y),RRInk.c(0x48536F),4)
        RRInk.line(NSPoint(x:left,y:y),NSPoint(x:center-(right-left)*0.1,y:y),RRInk.lilac.withAlphaComponent(0.72),4)
        RRInk.line(NSPoint(x:center+(right-left)*0.1,y:y),NSPoint(x:right,y:y),RRInk.mint.withAlphaComponent(0.72),4)
        let value=CGFloat(min(1,max(-1,state.tilt.isFinite ? state.tilt:0)))
        RRInk.dot(NSPoint(x:center+(right-left)*value/2,y:y),5.5,RRInk.text)
        RRInk.label("照做",NSRect(x:10,y:45,width:64,height:15),10.8,RRInk.lilac)
        RRInk.label("试探",NSRect(x:center-35,y:45,width:70,height:15),10.8,RRInk.muted,.regular,.center)
        RRInk.label("互换",NSRect(x:r.width-74,y:45,width:64,height:15),10.8,RRInk.mint,.regular,.right)
        let last=shownHistory.last.map{"上轮 "+delta($0)+" · "+result($0)} ?? "等待反馈"
        RRInk.label(last,NSRect(x:9,y:59,width:r.width-18,height:14),10.5,RRInk.dim,.regular,.center)
    }
    private func drawHistory(_ r:NSRect) {
        RRInk.label("最近反馈",NSRect(x:0,y:0,width:100,height:18),12,RRInk.text,.semibold)
        RRInk.label("看到 / 回答 / 倾向变化",NSRect(x:100,y:0,width:r.width-100,height:18),10.8,RRInk.dim,.regular,.right)
        if shownHistory.isEmpty {
            RRInk.card(NSRect(x:0,y:21,width:r.width,height:29))
            RRInk.label("完成一轮后，这里会留下记录。",NSRect(x:7,y:28,width:r.width-14,height:16),11,RRInk.dim,.regular,.center)
            return
        }
        RRInk.card(NSRect(x:0,y:21,width:r.width,height:r.height-21),radius:8)
        for (i,item) in shownHistory.reversed().enumerated() {
            let y=CGFloat(23+i*19),small=r.width<340
            if i>0 {RRInk.line(NSPoint(x:7,y:y-3),NSPoint(x:r.width-7,y:y-3),RRInk.edge.withAlphaComponent(0.65))}
            let numWidth:CGFloat=small ? 24:32
            RRInk.label("#\(item.index)",NSRect(x:6,y:y,width:numWidth,height:17),10.5,RRInk.dim,.medium,mono:true)
            let pairWidth:CGFloat=small ? 82:110
            RRInk.label(RRInk.name(item.cue)+" → "+RRInk.name(item.response),NSRect(x:6+numWidth,y:y,width:pairWidth,height:17),small ? 10.5:11.5,RRInk.text)
            let color=item.correct==true ? RRInk.mint:(item.correct==false ? RRInk.rose:RRInk.dim)
            let resultWidth:CGFloat=38
            RRInk.label(result(item),NSRect(x:r.width-resultWidth-6,y:y,width:resultWidth,height:17),11,color,.medium,.right)
            let deltaX=6+numWidth+pairWidth
            RRInk.label(delta(item),NSRect(x:deltaX,y:y,width:r.width-deltaX-resultWidth-7,height:17),small ? 10:11,RRInk.muted,.regular,.right,mono:true)
        }
    }
    private func drawFooter(_ r:NSRect) {
        RRInk.label("口令：fist / palm / point / peace",NSRect(x:0,y:0,width:r.width,height:15),10.5,RRInk.dim)
        RRInk.label("反馈：correct / wrong / skip",NSRect(x:0,y:13,width:r.width,height:14),10.5,RRInk.dim)
    }

    private func fire(_ action:RuleRoomAction,wait:Bool=true) {
        let now=ProcessInfo.processInfo.systemUptime
        guard !awaiting,now-lastIntent>=0.16 else{return}
        lastIntent=now
        if wait {
            awaiting=true;intentSerial += 1;let serial=intentSerial
            refresh()
            // An ignored intent must not permanently lock the panel. Normal
            // acceptance clears this immediately via the host's new snapshot.
            DispatchQueue.main.asyncAfter(deadline:.now()+0.8){[weak self] in
                guard let self,self.intentSerial==serial,self.awaiting else{return}
                self.awaiting=false;self.refresh()
            }
        }
        onAction(action)
    }
    @objc private func presentPressed(_ sender:NSButton) {if canPresent,let sign=RuleSign(rawValue:sender.tag){fire(.present(sign))}}
    @objc private func yesPressed(){if canJudge{fire(.judge(true))}}
    @objc private func noPressed(){if canJudge{fire(.judge(false))}}
    @objc private func skipPressed(){if canJudge{fire(.skip)}}
    @objc private func manualPressed(){if canChangeMode && state.camera{fire(.camera(false))}}
    @objc private func cameraPressed(){if canCamera{fire(.camera(true))}}
    @objc private func retryPressed(){if canRetry{fire(.retry)}}
    @objc private func restartPressed(){fire(.restart,wait:false)}
    @objc private func closePressed(){hide();onAction(.close)}
    private func shortcut(_ event:NSEvent)->Bool {
        guard panel?.isKeyWindow==true,event.modifierFlags.intersection([.command,.control,.option]).isEmpty else{return false}
        if event.keyCode==53 {if !event.isARepeat{closePressed()};return true}
        let key=(event.charactersIgnoringModifiers ?? "").lowercased()
        if let n=Int(key),let sign=RuleSign(rawValue:n-1) {
            if canPresent && !event.isARepeat{fire(.present(sign))};return true
        }
        switch key {
        case "y":if !event.isARepeat {yesPressed()};return true
        case "n":if !event.isARepeat {noPressed()};return true
        case "s":if !event.isARepeat {skipPressed()};return true
        case " ":if canRetry {if !event.isARepeat{retryPressed()};return true}
        default:break
        }
        return false
    }

    private func makePanel()->RRPanel {
        let p=RRPanel(contentRect:root.frame,styleMask:[.borderless,.resizable,.nonactivatingPanel],backing:.buffered,defer:false)
        p.contentView=root;root.autoresizingMask=[.width,.height];p.title="星芽 · 默契挑战"
        p.appearance=NSAppearance(named:.darkAqua);p.backgroundColor = .clear;p.isOpaque=false;p.hasShadow=true
        p.level = .floating;p.isFloatingPanel=true;p.isReleasedWhenClosed=false;p.hidesOnDeactivate=false;p.sharingType = .none
        p.becomesKeyOnlyIfNeeded=true;p.minSize=Self.minimum;p.maxSize=NSSize(width:500,height:800)
        p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle];p.delegate=self
        p.shortcut={[weak self] in self?.shortcut($0) ?? false}
        return p
    }
    private static func placement(near anchor:NSRect,in area:NSRect)->NSRect {
        let w=min(preferred.width,area.width),h=min(preferred.height,area.height)
        let right=area.maxX-anchor.maxX-12,left=anchor.minX-area.minX-12
        let x=right>=w || right>=left ? anchor.maxX+12:anchor.minX-w-12
        return NSRect(x:max(area.minX,min(x,area.maxX-w)),y:max(area.minY,min(anchor.midY-h/2,area.maxY-h)),width:w,height:h)
    }
    func show(near anchor:NSRect) {
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.show(near:anchor)};return}
        guard let area=(NSScreen.screens.first{$0.frame.contains(NSPoint(x:anchor.midX,y:anchor.midY))} ?? NSScreen.main)?.visibleFrame else{return}
        let p=panel ?? makePanel();panel=p
        p.setFrame(Self.placement(near:anchor,in:area),display:false)
        root.needsLayout=true;root.layoutSubtreeIfNeeded();p.orderFront(nil)
    }
    func hide() {
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.hide()};return}
        panel?.orderOut(nil);awaiting=false;intentSerial += 1;refresh()
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {closePressed();return false}
}
