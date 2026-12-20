import Foundation
import AppKit

enum PlayRoomHand:Int,CaseIterable,Equatable { case rock=1,scissors=2,paper=3 }
enum PlayMode:Equatable { case manual,camera }
enum PlayPhase:Equatable { case locking,manualReady,cameraRelease,cameraReady,cameraStabilizing,revealed,timedOut,cameraUnavailable }
enum PlayOutcome:Equatable { case userWin,starWin,draw }
struct PlayScore:Equatable { var user=0;var star=0;var draws=0 }
struct PlayRound:Equatable {
    var number:Int
    var user:PlayRoomHand
    var star:PlayRoomHand
    var outcome:PlayOutcome
    var prediction:PlayRoomHand?=nil
    var evidence=""
    var counterfactual=""
}
struct PlayRoomState:Equatable {
    var mode:PlayMode = .manual
    var phase:PlayPhase = .locking
    var cameraAvailable=false
    var round=1
    var score=PlayScore()
    var result:PlayRound?=nil
    var history=[PlayRound]()
    var cameraProgress:Float?=nil
    var secondsRemaining:Int?=nil
}
enum PlayRoomAction { case choose(PlayRoomHand),setMode(PlayMode),next,restart,close }

private enum PRInk {
    static func c(_ hex:UInt32,_ alpha:CGFloat=1)->NSColor {
        NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,
                blue:CGFloat(hex&255)/255,alpha:alpha)
    }
    static let base=c(0x101525),edge=c(0x344058),panel=c(0x182137),text=c(0xF1F2FC)
    static let muted=c(0xA9B6D1),dim=c(0x8291AF),mint=c(0x91E8D8),lilac=c(0xC2B5F5),rose=c(0xF3A9CA)
    static func box(_ rect:NSRect,_ radius:CGFloat=11)->NSBezierPath {
        NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius)
    }
    static func card(_ rect:NSRect,fill:NSColor=panel,edge:NSColor=PRInk.edge,radius:CGFloat=11){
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
    static func name(_ h:PlayRoomHand)->String { switch h {case .rock:return "石头";case .scissors:return "剪刀";case .paper:return "布"} }
    static func result(_ r:PlayOutcome)->String {switch r {case .userWin:return "你赢了";case .starWin:return "星芽赢了";case .draw:return "平局"}}
    static func outcomeColor(_ r:PlayOutcome)->NSColor {switch r {case .userWin:return mint;case .starWin:return rose;case .draw:return muted}}
}

/// Palm-facing original icons, drawn in a common upright coordinate system.
private enum PRHandArt {
    static func paint(_ hand:PlayRoomHand,_ rect:NSRect,_ color:NSColor){
        let size=min(rect.width,rect.height);guard size>0 else{return}
        let origin=NSPoint(x:rect.midX-size/2,y:rect.midY-size/2)
        func xy(_ x:CGFloat,_ y:CGFloat)->NSPoint {NSPoint(x:origin.x+x*size/100,y:origin.y+y*size/100)}
        let form=NSBezierPath()
        func m(_ x:CGFloat,_ y:CGFloat){form.move(to:xy(x,y))}
        func l(_ x:CGFloat,_ y:CGFloat){form.line(to:xy(x,y))}
        func c(_ x:CGFloat,_ y:CGFloat,_ a:CGFloat,_ b:CGFloat,_ d:CGFloat,_ e:CGFloat){form.curve(to:xy(x,y),controlPoint1:xy(a,b),controlPoint2:xy(d,e))}
        switch hand {
        case .rock:
            m(31,94);l(31,83);c(15,66,27,80,18,74);c(12,43,10,58,8,48)
            c(23,32,14,37,18,32);c(35,26,23,23,32,22);c(50,23,39,18,46,19)
            c(64,25,55,19,62,20);c(80,30,69,22,78,24);c(87,45,87,34,89,39)
            l(87,61);c(71,83,87,72,80,80);l(71,94);l(31,94)
        case .scissors:
            m(32,94);l(32,82);c(16,66,24,77,18,73);c(13,47,10,57,10,50)
            c(32,43,17,38,26,37);l(19,14);c(30,8,15,5,25,2);l(48,39)
            l(64,9);c(76,15,68,1,82,4);l(62,47)
            c(74,40,66,41,71,38);c(85,49,80,40,85,44);l(86,61)
            c(70,82,86,72,79,79);l(70,94);l(32,94)
        case .paper:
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
        case .rock:
            sm(35,27);sl(35,45);sm(50,25);sl(50,47);sm(64,27);sl(64,48);sm(80,31);sl(80,49)
            sm(15,51);sc(36,44,25,43,30,40);sc(55,56,44,42,55,49);sl(42,63);sc(62,70,49,63,56,67)
        case .scissors:
            sm(33,45);sc(48,55,39,45,43,49);sm(62,47);sl(62,57);sm(74,43);sl(74,55)
            sm(17,52);sc(35,45,24,51,28,43);sc(52,56,44,43,53,49);sl(41,63)
        case .paper:
            sm(29,53);sc(43,70,35,57,40,66);sm(44,55);sc(71,56,53,50,62,51)
        }
        PRInk.base.withAlphaComponent(0.7).setStroke();seams.lineWidth=max(0.65,size*0.025);seams.lineCapStyle = .round;seams.stroke()
    }
    static func placeholder(_ rect:NSRect,locked:Bool,color:NSColor){
        let side=min(rect.width,rect.height),center=NSPoint(x:rect.midX,y:rect.midY)
        let tile=NSRect(x:center.x-side*0.42,y:center.y-side*0.42,width:side*0.84,height:side*0.84)
        let p=PRInk.box(tile,9);PRInk.c(0x25304B,0.68).setFill();p.fill();color.withAlphaComponent(0.36).setStroke();p.lineWidth=1;p.stroke()
        if locked {
            let w=side*0.34,h=side*0.27
            let body=PRInk.box(NSRect(x:center.x-w/2,y:center.y-h/2+3,width:w,height:h),3)
            color.withAlphaComponent(0.9).setFill();body.fill()
            let shackle=NSBezierPath();shackle.move(to:NSPoint(x:center.x-w*0.30,y:center.y-h*0.20));shackle.curve(to:NSPoint(x:center.x+w*0.30,y:center.y-h*0.20),controlPoint1:NSPoint(x:center.x-w*0.30,y:center.y-side*0.36),controlPoint2:NSPoint(x:center.x+w*0.30,y:center.y-side*0.36))
            color.setStroke();shackle.lineWidth=1.8;shackle.lineCapStyle = .round;shackle.stroke()
            PRInk.dot(NSPoint(x:center.x,y:center.y+3),max(1,side*0.037),PRInk.base)
        } else {
            for x in [-1,0,1] {PRInk.dot(NSPoint(x:center.x+CGFloat(x)*side*0.16,y:center.y),1.8,color.withAlphaComponent(0.64))}
        }
    }
}

private class PRFlipped:NSView { override var isFlipped:Bool{true} }
private final class PRRoot:PRFlipped {
    var arrange:((NSSize)->Void)?
    override var needsPanelToBecomeKey:Bool{true}
    override func setFrameSize(_ newSize:NSSize){super.setFrameSize(newSize);needsLayout=true}
    override func layout(){super.layout();arrange?(bounds.size)}
    override func draw(_ dirtyRect:NSRect){
        let p=PRInk.box(bounds.insetBy(dx:0.5,dy:0.5),18)
        NSGradient(starting:PRInk.c(0x22283E),ending:PRInk.base)?.draw(in:p,angle:90)
        PRInk.edge.setStroke();p.lineWidth=1;p.stroke()
    }
}
private final class PRButton:NSButton {
    enum Style {case segment,choice,quiet,primary,close,evidence}
    let style:Style
    let hand:PlayRoomHand?
    var selected=false{didSet{if oldValue != selected{needsDisplay=true;setAccessibilityValue(selected ? "已选中":"未选中")}}}
    private var hover=false
    private var tracking:NSTrackingArea?
    init(_ title:String,style:Style,hand:PlayRoomHand?=nil){
        self.style=style;self.hand=hand
        super.init(frame:.zero);self.title=title;setButtonType(.momentaryPushIn);isBordered=false;focusRingType = .none
        setAccessibilityLabel(title)
    }
    required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
    override var isFlipped:Bool{true}
    override var needsPanelToBecomeKey:Bool{true}
    override var isEnabled:Bool{didSet{needsDisplay=true}}
    override func updateTrackingAreas(){
        super.updateTrackingAreas();if let t=tracking{removeTrackingArea(t)}
        let t=NSTrackingArea(rect:bounds,options:[.activeAlways,.mouseEnteredAndExited,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(t);tracking=t
    }
    override func mouseEntered(with event:NSEvent){hover=true;needsDisplay=true}
    override func mouseExited(with event:NSEvent){hover=false;needsDisplay=true}
    override func draw(_ dirtyRect:NSRect){
        let pressed=cell?.isHighlighted == true,active=isEnabled,bright=active && (hover || pressed)
        switch style {
        case .close:
            if bright {PRInk.card(bounds,fill:PRInk.c(0x2D344B),edge:PRInk.edge,radius:7)}
            let x=bounds.midX,y=bounds.midY;let ink=active ? PRInk.muted:PRInk.dim
            PRInk.line(NSPoint(x:x-4,y:y-4),NSPoint(x:x+4,y:y+4),ink,1.5)
            PRInk.line(NSPoint(x:x+4,y:y-4),NSPoint(x:x-4,y:y+4),ink,1.5)
        case .choice:
            let fill=active ? (bright ? PRInk.c(0x32425B):PRInk.c(0x222E46)):PRInk.c(0x182035)
            let edge=active ? (bright ? PRInk.mint:PRInk.c(0x435674)):PRInk.c(0x2B3650)
            PRInk.card(bounds,fill:fill,edge:edge,radius:10)
            if let h=hand {
                let side=min(bounds.height-25,33),ink=active ? PRInk.mint:PRInk.dim.withAlphaComponent(0.54)
                PRHandArt.paint(h,NSRect(x:bounds.midX-side/2,y:5,width:side,height:side),ink)
                PRInk.label("\(h.rawValue)",NSRect(x:7,y:6,width:16,height:14),10,active ? PRInk.dim:PRInk.dim.withAlphaComponent(0.52),.medium,.left,mono:true)
                PRInk.label(PRInk.name(h),NSRect(x:0,y:bounds.height-19,width:bounds.width,height:17),12,active ? PRInk.text:PRInk.dim,.semibold,.center)
            }
        case .segment:
            if selected || bright {PRInk.card(bounds,fill:selected ? PRInk.c(0x354660):PRInk.c(0x263249),edge:selected ? PRInk.c(0x608D96):PRInk.edge,radius:7)}
            PRInk.label(title,NSRect(x:2,y:(bounds.height-16)/2,width:bounds.width-4,height:17),12,selected ? PRInk.mint:(active ? PRInk.muted:PRInk.dim.withAlphaComponent(0.65)),.semibold,.center)
        case .primary:
            let fill=active ? (bright ? PRInk.c(0xB4F5E9):PRInk.mint):PRInk.c(0x27344A)
            PRInk.card(bounds,fill:fill,edge:active ? PRInk.mint:PRInk.c(0x39465C),radius:9)
            PRInk.label(title,NSRect(x:4,y:(bounds.height-18)/2,width:bounds.width-8,height:19),13,active ? PRInk.base:PRInk.dim,.semibold,.center)
        case .quiet,.evidence:
            if style == .quiet || bright{PRInk.card(bounds,fill:bright ? PRInk.c(0x2B3953):PRInk.c(0x202A40),edge:PRInk.edge,radius:8)}
            PRInk.label(title,NSRect(x:3,y:(bounds.height-17)/2,width:bounds.width-6,height:18),12,active ? (style == .evidence ? PRInk.lilac:PRInk.text):PRInk.dim,.medium,.center)
        }
    }
}

private final class PRTextView:PRFlipped {
    var paint:((NSRect)->Void)?
    override var needsPanelToBecomeKey:Bool{true}
    override func draw(_ dirtyRect:NSRect){paint?(bounds)}
    func describe(_ value:String){setAccessibilityElement(true);setAccessibilityRole(.staticText);setAccessibilityLabel(value);needsDisplay=true}
}
private final class PRDocument:PRFlipped {}
private final class PRPanel:NSPanel {
    var shortcut:((NSEvent)->Bool)?
    override var canBecomeKey:Bool{true}
    override var canBecomeMain:Bool{false}
    override func sendEvent(_ event:NSEvent){
        if event.type == .keyDown,shortcut?(event) == true{return}
        super.sendEvent(event)
    }
}

/// A projection of the host's committed and revealed round snapshots. This view
/// neither picks a hand nor evaluates camera frames or learns any model.
final class PlayRoom:NSObject,NSWindowDelegate {
    static let preferredSize=NSSize(width:430,height:526)
    private static let minimumSize=NSSize(width:304,height:402)
    var visible:Bool{window?.isVisible == true}
    var reviewView:NSView{root}
    private let root=PRRoot(frame:NSRect(origin:.zero,size:preferredSize))
    private let scroll=NSScrollView(frame:.zero)
    private let document=PRDocument(frame:.zero)
    private let header=PRTextView(frame:.zero)
    private let score=PRTextView(frame:.zero)
    private let modeBackground=PRTextView(frame:.zero)
    private let stage=PRTextView(frame:.zero)
    private let cameraHelp=PRTextView(frame:.zero)
    private let historyHeading=PRTextView(frame:.zero)
    private let history=PRTextView(frame:.zero)
    private let evidence=PRTextView(frame:.zero)
    private let close=PRButton("关闭猜拳",style:.close)
    private let manual=PRButton("手动出拳",style:.segment)
    private let camera=PRButton("镜头出拳",style:.segment)
    private let choices=PlayRoomHand.allCases.map{PRButton(PRInk.name($0),style:.choice,hand:$0)}
    private let expand=PRButton("查看依据  ▾",style:.evidence)
    private let restart=PRButton("重开",style:.quiet)
    private let next=PRButton("下一局  ·  Space",style:.primary)
    private var window:PRPanel?
    private var state:PlayRoomState
    private let onAction:(PlayRoomAction)->Void
    private var expanded=false
    private var pending=false
    private var lastLayoutSize=NSSize.zero

    init(state:PlayRoomState,onAction:@escaping (PlayRoomAction)->Void){
        self.state=state;self.onAction=onAction
        super.init()
        root.appearance=NSAppearance(named:.darkAqua);root.arrange={[weak self] in self?.arrange($0)}
        scroll.drawsBackground=false;scroll.borderType = .noBorder;scroll.hasVerticalScroller=true
        scroll.scrollerStyle = .overlay;scroll.autohidesScrollers=true;scroll.horizontalScrollElasticity = .none
        scroll.documentView=document
        root.addSubview(header);root.addSubview(scroll);root.addSubview(close);root.addSubview(restart);root.addSubview(next)
        for view in [score,modeBackground,stage,cameraHelp,historyHeading,history,evidence] {document.addSubview(view)}
        func bind(_ b:PRButton,_ id:String,_ selector:Selector,_ parent:NSView,_ hint:String){
            b.identifier=NSUserInterfaceItemIdentifier(id);b.target=self;b.action=selector;b.toolTip=hint;b.setAccessibilityHelp(hint)
            if b.superview == nil {parent.addSubview(b)}
        }
        bind(close,"play-close",#selector(closePressed),root,"关闭面板并结束猜拳，不改变视觉开关。")
        bind(manual,"play-manual",#selector(manualPressed),document,"使用鼠标或 1、2、3 出拳。更换模式会重新锁手。")
        bind(camera,"play-camera",#selector(cameraPressed),document,"只在视觉已开启后可用。切换将取消上轮并重新锁手。")
        for b in choices {
            let h=b.hand!;b.tag=h.rawValue
            bind(b,"play-choice-\(h.rawValue)",#selector(choicePressed(_:)),document,"\(PRInk.name(h))，按 \(h.rawValue) 或点击出拳。")
        }
        bind(expand,"play-evidence",#selector(expandPressed),document,"展开这一局已揭晓后的真实依据。")
        bind(restart,"play-restart",#selector(restartPressed),root,"重新开始这次猜拳，对局分数和记录归零。")
        bind(next,"play-next",#selector(nextPressed),root,"揭晓后点击或按空格进入下一局。")
        for (view,id) in [(header,"play-header"),(score,"play-score"),(stage,"play-stage"),(cameraHelp,"play-camera-help"),(historyHeading,"play-history-heading"),(history,"play-history"),(evidence,"play-evidence-text")] {view.identifier=NSUserInterfaceItemIdentifier(id)}
        header.paint={[weak self] in self?.drawHeader($0)};score.paint={[weak self] in self?.drawScore($0)}
        modeBackground.paint={PRInk.card($0,fill:PRInk.c(0x141D30),edge:PRInk.c(0x303C54),radius:9)}
        stage.paint={[weak self] in self?.drawStage($0)};cameraHelp.paint={[weak self] in self?.drawCamera($0)}
        historyHeading.paint={PRInk.label("最近对局",NSRect(x:0,y:3,width:$0.width,height:18),13,PRInk.text,.semibold)}
        history.paint={[weak self] in self?.drawHistory($0)};evidence.paint={[weak self] in self?.drawEvidence($0)}
        stage.toolTip="点击面板后可用 1、2、3 出拳，揭晓后按空格进入下一局。"
        stage.setAccessibilityHelp(stage.toolTip)
        refresh();arrange(root.bounds.size)
    }

    // The current result and its prediction are deliberately inaccessible until
    // the committed round is revealed by the host. Earlier rounds are sanitized
    // separately; a future/current row in history cannot leak the current hand.
    private var revealed:PlayRound? {
        guard state.phase == .revealed,let r=state.result,r.number==state.round else{return nil}
        return r
    }
    private var safeHistory:[PlayRound] {
        var seen=Set<Int>()
        var rows=state.history.filter{$0.number<state.round}.sorted{$0.number>$1.number}
        if let r=revealed{rows.insert(r,at:0)}
        return Array(rows.filter{seen.insert($0.number).inserted}.prefix(3))
    }
    private var canChoose:Bool{state.mode == .manual && state.phase == .manualReady && !pending}
    private var canNext:Bool{!pending && (revealed != nil || state.phase == .timedOut || state.phase == .cameraUnavailable)}
    private var canExplain:Bool{guard let r=revealed else{return false};return !r.evidence.isEmpty || !r.counterfactual.isEmpty}
    private var showsRoundControls:Bool{state.phase != .revealed}
    private var committed:Bool {
        if state.mode == .manual {return state.phase == .manualReady}
        return state.phase == .cameraRelease || state.phase == .cameraReady || state.phase == .cameraStabilizing
    }
    private var phaseTitle:String {
        if let r=revealed{return PRInk.result(r.outcome)}
        switch state.phase {
        case .locking:return "星芽正在准备出拳"
        case .manualReady:return committed ? "星芽已锁手 · 轮到你":"等待锁手"
        case .cameraRelease:return "星芽已锁手 · 先放下手"
        case .cameraReady:return "举起一只手 · 轮到你"
        case .cameraStabilizing:return "保持手势 · 等待确认"
        case .revealed:return "等待本局结果"
        case .timedOut:return "本局超时"
        case .cameraUnavailable:return "视觉尚未开启"
        }
    }
    private var predictionText:String {
        guard let r=revealed,let guess=r.prediction else{return ""}
        return "本局预猜：\(PRInk.name(guess)) · \(guess==r.user ? "命中":"未中")"
    }
    private var evidenceLines:[(String,String)] {
        guard let r=revealed,expanded else{return []}
        var lines=[(String,String)]()
        if !r.evidence.isEmpty{lines.append(("选择依据",r.evidence))}
        if !r.counterfactual.isEmpty{lines.append(("对照结果",r.counterfactual))}
        return lines
    }
    private var cameraInstruction:String {
        switch state.phase {
        case .locking:return "等星芽锁好手势后，再开始。"
        case .cameraRelease:return "把手放下，等本轮检测开始。"
        case .cameraReady:return "让一只手完整入镜，出石头、剪刀或布。"
        case .cameraStabilizing:return "保持当前手势，稳定确认后才会揭晓。"
        case .revealed:return revealed == nil ? "等待本局结果。":"点下一局继续。"
        case .timedOut:return "本局没有确认手势。点下一局重试。"
        case .cameraUnavailable:return "在聊天窗口开启视觉，或切回手动。"
        case .manualReady:return "请切换手动模式或等待星芽准备。"
        }
    }
    private func refresh(){
        if !canExplain{expanded=false}
        manual.selected=state.mode == .manual;camera.selected=state.mode == .camera
        manual.isEnabled=state.mode != .manual && !pending
        camera.isEnabled=state.cameraAvailable && state.mode != .camera && !pending
        camera.title=state.cameraAvailable ? "镜头出拳":"镜头 · 需开视觉"
        camera.setAccessibilityLabel(state.cameraAvailable ? "镜头出拳":"镜头出拳，先开启视觉")
        camera.toolTip=state.cameraAvailable ? "切换镜头出拳并重新锁手。":"请先在聊天窗口手动开启视觉。"
        for b in choices{b.isHidden=state.mode != .manual || !showsRoundControls;b.isEnabled=canChoose}
        cameraHelp.isHidden=state.mode != .camera || !showsRoundControls
        next.isEnabled=canNext
        next.title=canNext ? "下一局  ·  Space":(state.phase == .locking ? "准备中":"等待本局结束")
        restart.isEnabled=true
        expand.isHidden = !canExplain;expand.isEnabled=canExplain
        expand.title=expanded ? "收起依据  ▴":"查看依据  ▾"
        expand.setAccessibilityLabel(expanded ? "收起依据":"查看依据")
        evidence.isHidden = !expanded || evidenceLines.isEmpty
        header.describe("猜拳，第\(state.round)局")
        score.describe("比分，你 \(max(0,state.score.user))，星芽 \(max(0,state.score.star))，平局 \(max(0,state.score.draws))")
        var stageLabel=phaseTitle
        if let r=revealed{stageLabel += "。你出\(PRInk.name(r.user))，星芽出\(PRInk.name(r.star))。"+predictionText}
        else if committed && !stageLabel.contains("锁手"){stageLabel += "。星芽已锁手。"}
        stage.describe(stageLabel);cameraHelp.describe(cameraInstruction)
        historyHeading.describe("最近对局")
        history.describe(safeHistory.isEmpty ? "还没有完成的对局":safeHistory.map{"第\($0.number)局，你出\(PRInk.name($0.user))，星芽出\(PRInk.name($0.star))，\(PRInk.result($0.outcome))"}.joined(separator:"。"))
        evidence.describe(evidenceLines.map{$0.0+"："+$0.1}.joined(separator:"。"))
        next.setAccessibilityLabel(next.title)
        arrange(root.bounds.size)
    }
    func update(_ state:PlayRoomState){
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.update(state)};return}
        if self.state==state{return}
        var previous=self.state
        previous.cameraProgress=state.cameraProgress;previous.secondsRemaining=state.secondsRemaining
        if previous==state {
            self.state=state;cameraHelp.needsDisplay=true
            if let remaining=state.secondsRemaining{cameraHelp.describe(cameraInstruction+" \(remaining) 秒")}
            else{cameraHelp.describe(cameraInstruction)}
            return
        }
        let reset=state.round != self.state.round || state.phase != self.state.phase || state.mode != self.state.mode
        if reset{expanded=false;pending=false}
        self.state=state;refresh()
        if reset {scroll.contentView.scroll(to:.zero);scroll.reflectScrolledClipView(scroll.contentView)}
    }
    private func arrange(_ size:NSSize){
        let resized=size != lastLayoutSize;lastLayoutSize=size
        let compact=size.height<487,margin:CGFloat=size.width<365 ? 12:16,fullWidth=max(120,size.width-2*margin)
        let footerH:CGFloat=compact ? 34:36,footerY=size.height-footerH-12,headerTop:CGFloat=12
        header.frame=NSRect(x:margin,y:headerTop,width:fullWidth-37,height:42)
        close.frame=NSRect(x:size.width-margin-28,y:headerTop+3,width:28,height:28)
        scroll.frame=NSRect(x:margin,y:55,width:fullWidth,height:max(110,footerY-63))
        let restartW:CGFloat=82
        restart.frame=NSRect(x:margin,y:footerY,width:restartW,height:footerH)
        next.frame=NSRect(x:margin+restartW+9,y:footerY,width:fullWidth-restartW-9,height:footerH)
        let scoreH:CGFloat=compact ? 45:53
        let stageH:CGFloat=compact ? 112:129,choiceH:CGFloat=compact ? 52:58
        let rows=safeHistory.count,historyH:CGFloat=rows==0 ? 32:CGFloat(rows)*22+22
        func evidenceHeight(_ width:CGFloat)->CGFloat {
            let lines=evidenceLines
            guard !lines.isEmpty else{return 0}
            return 13+lines.reduce(CGFloat(0)){$0+25+PRInk.height($1.1,width:width-22,size:11.4)}
        }
        let baseHeight=1+scoreH+8+39+stageH+8+(showsRoundControls ? choiceH+10:4)+25+historyH+5
        let needsGutter=baseHeight+evidenceHeight(fullWidth)>scroll.contentSize.height
        let w=fullWidth-(needsGutter ? 9:0)
        var y:CGFloat=1
        score.frame=NSRect(x:0,y:y,width:w,height:scoreH);y += scoreH+8
        modeBackground.frame=NSRect(x:0,y:y,width:w,height:31)
        let modeW=floor((w-8)/2)
        manual.frame=NSRect(x:3,y:y+3,width:modeW,height:25)
        camera.frame=NSRect(x:manual.frame.maxX+2,y:y+3,width:w-5-modeW-3,height:25);y += 39
        stage.frame=NSRect(x:0,y:y,width:w,height:stageH);y += stageH+8
        let gap:CGFloat=7,choiceW=floor((w-2*gap)/3)
        for (i,b) in choices.enumerated(){b.frame=NSRect(x:CGFloat(i)*(choiceW+gap),y:y,width:i == 2 ? w-CGFloat(i)*(choiceW+gap):choiceW,height:choiceH)}
        cameraHelp.frame=NSRect(x:0,y:y,width:w,height:choiceH);y += showsRoundControls ? choiceH+10:4
        historyHeading.frame=NSRect(x:0,y:y,width:w-110,height:23)
        expand.frame=NSRect(x:w-108,y:y,width:108,height:22);y += 25
        history.frame=NSRect(x:0,y:y,width:w,height:historyH);y += historyH+5
        let evidenceH=evidenceHeight(w)
        if evidenceH>0 {evidence.frame=NSRect(x:0,y:y,width:w,height:evidenceH);y += evidenceH+4}
        document.setFrameSize(NSSize(width:w,height:max(y,scroll.contentSize.height)))
        if resized && expanded{scrollToEvidence()}
        root.needsDisplay=true
        for v in [header,score,modeBackground,stage,cameraHelp,historyHeading,history,evidence] {v.needsDisplay=true}
        for b in choices+[manual,camera,close,expand,next,restart]{b.needsDisplay=true}
    }
    private func drawHeader(_ r:NSRect){
        PRInk.label("猜拳",NSRect(x:0,y:0,width:r.width-70,height:29),23,PRInk.text,.semibold)
        PRInk.label("第 \(max(1,state.round)) 局",NSRect(x:r.width-70,y:6,width:70,height:19),12,PRInk.lilac,.semibold,.right,mono:true)
        PRInk.label("石头 · 剪刀 · 布",NSRect(x:1,y:28,width:r.width,height:15),11,PRInk.muted)
    }
    private func drawScore(_ r:NSRect){
        PRInk.card(r,fill:PRInk.c(0x182237),edge:PRInk.c(0x39475F),radius:10)
        let w=r.width/3,top:CGFloat=r.height<50 ? 4:6
        for (i,label,value,color) in [(0,"你",state.score.user,PRInk.mint),(1,"平局",state.score.draws,PRInk.muted),(2,"星芽",state.score.star,PRInk.rose)] {
            let x=CGFloat(i)*w
            PRInk.label(label,NSRect(x:x,y:top,width:w,height:14),10.5,PRInk.muted,.medium,.center)
            PRInk.label("\(max(0,value))",NSRect(x:x,y:top+13,width:w,height:r.height-top-13),r.height<50 ? 22:25,color,.semibold,.center,mono:true)
            if i>0{PRInk.line(NSPoint(x:x,y:9),NSPoint(x:x,y:r.height-9),PRInk.edge)}
        }
    }
    private func drawStage(_ r:NSRect){
        let plate=PRInk.box(r.insetBy(dx:0.5,dy:0.5),12)
        NSGradient(starting:PRInk.c(0x25324C),ending:PRInk.c(0x182137))?.draw(in:plate,angle:90)
        PRInk.c(0x41516D).setStroke();plate.lineWidth=1;plate.stroke()
        let result=revealed,compact=r.height<120
        let statusColor=result.map{PRInk.outcomeColor($0.outcome)} ?? (committed ? PRInk.mint:PRInk.muted)
        PRInk.label(phaseTitle,NSRect(x:8,y:7,width:r.width-16,height:20),14,statusColor,.semibold,.center)
        let side:CGFloat=compact ? 39:46,iconY:CGFloat=compact ? 28:29
        let centerLeft=r.width*0.263,centerRight=r.width*0.737
        let left=NSRect(x:centerLeft-side/2,y:iconY,width:side,height:side)
        let right=NSRect(x:centerRight-side/2,y:iconY,width:side,height:side)
        PRInk.label("VS",NSRect(x:r.midX-21,y:iconY+side/2-8,width:42,height:16),11,PRInk.dim,.semibold,.center)
        if let r=result{PRHandArt.paint(r.user,left,PRInk.mint);PRHandArt.paint(r.star,right,PRInk.rose)}
        else{PRHandArt.placeholder(left,locked:false,color:PRInk.muted);PRHandArt.placeholder(right,locked:committed,color:committed ? PRInk.lilac:PRInk.dim)}
        let labelY=iconY+side+4,span=r.width*0.46
        let userLabel=result.map{"你 · "+PRInk.name($0.user)} ?? "你 · 待出拳"
        let starLabel=result.map{"星芽 · "+PRInk.name($0.star)} ?? (committed ? "星芽 · 已锁手":"星芽 · 等待")
        PRInk.label(userLabel,NSRect(x:centerLeft-span/2,y:labelY,width:span,height:17),12,PRInk.text,.medium,.center)
        PRInk.label(starLabel,NSRect(x:centerRight-span/2,y:labelY,width:span,height:17),12,PRInk.text,.medium,.center)
        let lower: String
        if result != nil {lower=predictionText.isEmpty ? "本局已揭晓":predictionText}
        else if committed {lower="她的选择在揭晓前保持隐藏"}
        else {lower=state.phase == .timedOut ? "本局未计分，可重试":state.phase == .cameraUnavailable ? "可以全程手动进行":"等锁好后再出拳"}
        PRInk.label(lower,NSRect(x:8,y:r.height-17,width:r.width-16,height:15),10.5,PRInk.dim,.regular,.center)
    }
    private func drawCamera(_ r:NSRect){
        PRInk.card(r,fill:PRInk.c(0x172236),edge:PRInk.c(0x35465E),radius:10)
        let active=state.phase == .cameraReady || state.phase == .cameraRelease || state.phase == .cameraStabilizing
        let countdown=active ? state.secondsRemaining.map{"\(max(0,$0)) 秒"}:nil
        let textW=r.width-(countdown==nil ? 22:85)
        PRInk.label(cameraInstruction,NSRect(x:11,y:9,width:textW,height:32),11.7,PRInk.muted,.medium,.left,wrap:true)
        if let countdown=countdown{PRInk.label(countdown,NSRect(x:r.width-66,y:9,width:55,height:16),11.5,PRInk.lilac,.semibold,.right,mono:true)}
        if state.phase == .cameraStabilizing,let p=state.cameraProgress,p.isFinite{
            let track=NSRect(x:11,y:r.height-11,width:r.width-22,height:4)
            PRInk.c(0x35435B).setFill();PRInk.box(track,2).fill()
            let progress=CGFloat(max(0,min(1,p)));if progress>0 {PRInk.mint.setFill();PRInk.box(NSRect(x:track.minX,y:track.minY,width:track.width*progress,height:4),2).fill()}
        }
    }
    private func drawHistory(_ r:NSRect){
        let rows=safeHistory
        if rows.isEmpty {PRInk.label("完成第一局后，这里显示最近结果。",NSRect(x:3,y:5,width:r.width-6,height:18),11,PRInk.dim);return}
        let cellW=(r.width-48-76)/2
        PRInk.label("局",NSRect(x:5,y:0,width:35,height:16),10.2,PRInk.dim,.medium)
        PRInk.label("你",NSRect(x:43,y:0,width:cellW,height:16),10.2,PRInk.dim,.medium)
        PRInk.label("星芽",NSRect(x:43+cellW,y:0,width:cellW,height:16),10.2,PRInk.dim,.medium)
        PRInk.label("结果",NSRect(x:r.width-78,y:0,width:74,height:16),10.2,PRInk.dim,.medium,.right)
        for (i,row) in rows.enumerated(){
            let y=18+CGFloat(i)*22
            PRInk.line(NSPoint(x:3,y:y),NSPoint(x:r.width-3,y:y),PRInk.edge.withAlphaComponent(0.58))
            PRInk.label("\(row.number)",NSRect(x:5,y:y+3,width:35,height:17),11,PRInk.dim,.medium,.left,mono:true)
            func hand(_ hand:PlayRoomHand,_ x:CGFloat,_ color:NSColor){
                PRHandArt.paint(hand,NSRect(x:x,y:y+3,width:16,height:16),color)
                PRInk.label(PRInk.name(hand),NSRect(x:x+20,y:y+3,width:max(12,cellW-21),height:17),11.5,PRInk.muted,.medium)
            }
            hand(row.user,43,PRInk.mint);hand(row.star,43+cellW,PRInk.rose)
            PRInk.label(PRInk.result(row.outcome),NSRect(x:r.width-78,y:y+3,width:74,height:17),11.3,PRInk.outcomeColor(row.outcome),.semibold,.right)
        }
    }
    private func drawEvidence(_ r:NSRect){
        guard expanded,revealed != nil else{return}
        PRInk.card(r,fill:PRInk.c(0x1B253D),edge:PRInk.c(0x3F4B67),radius:10)
        var y:CGFloat=9
        for line in evidenceLines {
            PRInk.label(line.0,NSRect(x:11,y:y,width:r.width-22,height:17),11.5,PRInk.lilac,.semibold);y += 19
            let h=PRInk.height(line.1,width:r.width-22,size:11.4)
            PRInk.label(line.1,NSRect(x:11,y:y,width:r.width-22,height:h),11.4,PRInk.muted,.regular,.left,wrap:true);y += h+6
        }
    }
    private func fire(_ action:PlayRoomAction,wait:Bool=true){
        if wait{pending=true;refresh()};onAction(action)
    }
    @objc private func choicePressed(_ sender:NSButton){guard canChoose,let h=PlayRoomHand(rawValue:sender.tag) else{return};fire(.choose(h))}
    @objc private func manualPressed(){guard manual.isEnabled else{return};fire(.setMode(.manual))}
    @objc private func cameraPressed(){guard camera.isEnabled else{return};fire(.setMode(.camera))}
    @objc private func nextPressed(){guard canNext else{return};fire(.next)}
    @objc private func restartPressed(){pending=false;refresh();fire(.restart,wait:false)}
    @objc private func closePressed(){hide();onAction(.close)}
    @objc private func expandPressed(){
        guard canExplain else{return};expanded.toggle();refresh()
        if expanded {scrollToEvidence()}
        else{scroll.contentView.scroll(to:.zero);scroll.reflectScrolledClipView(scroll.contentView)}
    }
    private func scrollToEvidence(){
        let viewport=scroll.contentSize.height
        let desired=evidence.frame.height>viewport ? evidence.frame.minY : max(0,evidence.frame.maxY-viewport+4)
        scroll.contentView.scroll(to:NSPoint(x:0,y:min(desired,max(0,document.frame.height-viewport))))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    func key(_ key:String,repeated:Bool=false)->Bool {
        if key==" "{if canNext && !repeated{nextPressed()};return true}
        if let n=Int(key),let h=PlayRoomHand(rawValue:n){if canChoose && !repeated{fire(.choose(h))};return true}
        return false
    }
    private func makePanel()->PRPanel {
        let panel=PRPanel(contentRect:NSRect(origin:.zero,size:Self.preferredSize),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.title="星芽 · 猜拳";panel.contentView=root;root.autoresizingMask=[.width,.height]
        panel.appearance=NSAppearance(named:.darkAqua);panel.backgroundColor = .clear;panel.isOpaque=false;panel.hasShadow=true
        panel.level = .floating;panel.isReleasedWhenClosed=false;panel.hidesOnDeactivate=false;panel.sharingType = .none
        panel.isMovableByWindowBackground=true;panel.becomesKeyOnlyIfNeeded=true
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle];panel.delegate=self
        panel.shortcut={[weak self] event in
            guard event.modifierFlags.intersection([.command,.control,.option]).isEmpty else{return false}
            return self?.key(event.charactersIgnoringModifiers ?? "",repeated:event.isARepeat) ?? false
        }
        return panel
    }
    static func placement(near anchor:NSRect,in area:NSRect)->NSRect? {
        let gap:CGFloat=12,min=minimumSize,preferred=preferredSize
        guard area.width>=min.width,area.height>=min.height else{return nil}
        let clipped=anchor.intersection(area)
        if clipped.isNull || clipped.isEmpty {
            let w=Swift.min(preferred.width,area.width),h=Swift.min(preferred.height,area.height)
            return NSRect(x:area.midX-w/2,y:area.midY-h/2,width:w,height:h)
        }
        let sides=[NSRect(x:area.minX,y:area.minY,width:max(0,clipped.minX-area.minX-gap),height:area.height),NSRect(x:clipped.maxX+gap,y:area.minY,width:max(0,area.maxX-clipped.maxX-gap),height:area.height)]
        let vertical=[NSRect(x:area.minX,y:clipped.maxY+gap,width:area.width,height:max(0,area.maxY-clipped.maxY-gap)),NSRect(x:area.minX,y:area.minY,width:area.width,height:max(0,clipped.minY-area.minY-gap))]
        // Full-size nearby placements first, followed by genuinely usable compact ones.
        let regions=sides.sorted{$0.width>$1.width}+vertical.sorted{$0.height>$1.height}
        for requireFull in [true,false] {
            for region in regions {
                let minimum=requireFull ? preferred:min
                guard region.width>=minimum.width,region.height>=minimum.height else{continue}
                let w=Swift.min(preferred.width,region.width),h=Swift.min(preferred.height,region.height)
                let x=region.maxX<=clipped.minX ? region.maxX-w:(region.minX>=clipped.maxX ? region.minX:clipped.midX-w/2)
                let y=clipped.midY-h/2
                let frame=NSRect(x:max(region.minX,Swift.min(x,region.maxX-w)),y:max(region.minY,Swift.min(y,region.maxY-h)),width:w,height:h)
                if area.contains(frame) && !frame.intersects(anchor){return frame}
            }
        }
        return nil
    }
    func show(near anchor:NSRect){
        if !Thread.isMainThread{DispatchQueue.main.async{[weak self] in self?.show(near:anchor)};return}
        let screen=NSScreen.screens.first{$0.frame.contains(NSPoint(x:anchor.midX,y:anchor.midY))} ?? NSScreen.main
        guard let area=screen?.visibleFrame,let rect=Self.placement(near:anchor,in:area) else{hide();return}
        let panel=window ?? makePanel();window=panel;panel.setFrame(rect,display:false)
        root.needsLayout=true;root.layoutSubtreeIfNeeded();panel.orderFrontRegardless()
    }
    func hide(){
        if !Thread.isMainThread{DispatchQueue.main.async{[weak self] in self?.hide()};return}
        window?.orderOut(nil)
    }
    func windowShouldClose(_ sender:NSWindow)->Bool{closePressed();return false}
}
