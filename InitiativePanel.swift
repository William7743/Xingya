import Cocoa

struct InitiativeEvent {
    var time=""
    var title=""
    var detail=""
}
struct InitiativeSkill {
    var title=""
    var detail=""
    var before:Float=0
    var after:Float=0
}
struct InitiativeProposal {
    var title=""
    var detail=""
    var result=""
    var before:Float?=nil
    var after:Float?=nil
    var canTry=false
    var canAdopt=false
    var canUndo=false
}
struct InitiativeViewState {
    var enabled=false
    var aiEnabled=false
    var observation=""
    var goal=""
    var drive:Float=0
    var action=""
    var result=""
    var progress:Float=0
    /// Most recent first. The activity view displays at most five entries.
    var events:[InitiativeEvent]=[]
    var learned:[InitiativeSkill]=[]
    var proposal:InitiativeProposal?=nil
    var busy=false
    var status=""
}

private let initiativeInk=rgb(0xf5f2ff)
private let initiativeMuted=rgb(0xb6b0cb)
private let initiativeDim=rgb(0x9892b1)
private let initiativeViolet=rgb(0xc5afff)
private let initiativeCyan=rgb(0x83f1ee)
private let initiativeRose=rgb(0xffb0cf)

private func initiativeRound(_ rect:R,_ radius:G,_ color:C,_ stroke:C?=nil){
    let path=NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius)
    color.setFill();path.fill()
    if let stroke=stroke {stroke.setStroke();path.lineWidth=0.8;path.stroke()}
}
private func initiativeLine(_ a:P,_ b:P,_ color:C,width:G=0.75){
    let path=NSBezierPath();path.move(to:a);path.line(to:b)
    color.setStroke();path.lineWidth=width;path.stroke()
}
private func initiativeDot(_ point:P,_ diameter:G,_ color:C){
    color.setFill();NSBezierPath(ovalIn:R(x:point.x-diameter/2,y:point.y-diameter/2,width:diameter,height:diameter)).fill()
}
private func initiativeText(_ value:String,_ rect:R,_ font:NSFont,_ color:C,_ alignment:NSTextAlignment = .left,_ wrap:Bool=false){
    let paragraph=NSMutableParagraphStyle();paragraph.alignment=alignment;paragraph.lineBreakMode=wrap ? .byWordWrapping:.byTruncatingTail
    let attributes:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:color,.paragraphStyle:paragraph]
    if wrap {(value as NSString).draw(with:rect,options:[.usesLineFragmentOrigin,.truncatesLastVisibleLine],attributes:attributes)}
    else {(value as NSString).draw(in:rect,withAttributes:attributes)}
}
private func initiativeUnit(_ value:Float)->Float? {value.isFinite ? min(1,max(0,value)):nil}
private func initiativeScore(_ value:Float?)->String {
    guard let raw=value,let unit=initiativeUnit(raw) else{return "—"}
    return "\(Int((unit*100).rounded()))%"
}
private func initiativeChange(_ before:Float?,_ after:Float?)->(String,C){
    guard let b=before,let a=after,let first=initiativeUnit(b),let last=initiativeUnit(a) else{return ("—",initiativeDim)}
    let delta=Int((last*100).rounded())-Int((first*100).rounded())
    return (String(format:"%+d 个百分点",delta),delta>0 ? initiativeCyan:delta<0 ? initiativeRose:initiativeMuted)
}

private final class InitiativeButton:NSButton {
    enum Kind {case action,tab,close}
    let kind:Kind
    var tint:C
    var chosen=false
    private var hover=false
    private var tracking:NSTrackingArea?
    override var isFlipped:Bool {true}
    init(_ title:String,_ frame:R,id:String,kind:Kind,tint:C){
        self.kind=kind;self.tint=tint
        super.init(frame:frame)
        self.title=title;identifier=NSUserInterfaceItemIdentifier(id)
        isBordered=false;setButtonType(.momentaryPushIn);focusRingType = .default
        setAccessibilityLabel(title)
    }
    required init?(coder:NSCoder){fatalError()}
    func present(_ value:String){
        if title != value {title=value;setAccessibilityLabel(value)}
        needsDisplay=true
    }
    override func updateTrackingAreas(){
        if let tracking=tracking {removeTrackingArea(tracking)}
        let area=NSTrackingArea(rect:bounds,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil)
        tracking=area;addTrackingArea(area);super.updateTrackingAreas()
    }
    override func mouseEntered(with event:NSEvent){hover=true;needsDisplay=true}
    override func mouseExited(with event:NSEvent){hover=false;needsDisplay=true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func draw(_ dirtyRect:R){
        let box=bounds.insetBy(dx:0.6,dy:0.6),over=hover && isEnabled,down=cell?.isHighlighted == true
        if kind == .close {
            if over {initiativeRound(box,box.height/2,rgb(0xffffff,0.08))}
            let p=P(x:box.midX,y:box.midY),r:G=3.5,color=over ? initiativeInk:initiativeDim
            initiativeLine(P(x:p.x-r,y:p.y-r),P(x:p.x+r,y:p.y+r),color,width:1.2)
            initiativeLine(P(x:p.x+r,y:p.y-r),P(x:p.x-r,y:p.y+r),color,width:1.2)
            return
        }
        if kind == .tab {
            if chosen || over {initiativeRound(box,8,tint.withAlphaComponent(chosen ? 0.20:0.07),chosen ? tint.withAlphaComponent(0.32):nil)}
        } else {
            let alpha:G=isEnabled ? (down ? 0.23:over ? 0.15:0.07):0.025
            initiativeRound(box,8,tint.withAlphaComponent(alpha),tint.withAlphaComponent(isEnabled ? (over ? 0.64:0.32):0.14))
        }
        let font=NSFont.systemFont(ofSize:kind == .tab ? 11.5:11.5,weight:.semibold)
        let h=ceil(font.ascender-font.descender+font.leading)+1
        let color=isEnabled ? (kind == .tab ? (chosen ? initiativeInk:initiativeMuted):tint):initiativeDim.withAlphaComponent(0.69)
        initiativeText(title,R(x:1,y:(bounds.height-h)/2,width:bounds.width-2,height:h+1),font,color,.center)
    }
}

private final class InitiativeListView:NSView {
    private var events:[InitiativeEvent]=[]
    private var learned:[InitiativeSkill]=[]
    private var skills=false
    private let eventHeight:G=25.4
    private let skillHeight:G=36
    override var isFlipped:Bool {true}
    override var mouseDownCanMoveWindow:Bool {false}
    var displayedCount:Int {skills ? learned.count:events.count}
    func update(_ state:InitiativeViewState,skills:Bool,width:G,height:G){
        self.skills=skills;events=Array(state.events.prefix(5));learned=state.learned
        frame.size=NSSize(width:width,height:max(height,G(displayedCount)*(skills ? skillHeight:eventHeight)))
        needsDisplay=true
    }
    override func draw(_ dirtyRect:R){
        let rowHeight=skills ? skillHeight:eventHeight
        if displayedCount==0 {
            initiativeText(skills ? "还没有已学动作":"还没有观测事件",R(x:8,y:48,width:bounds.width-16,height:20),.systemFont(ofSize:12.5,weight:.medium),initiativeMuted,.center)
            return
        }
        let first=max(0,Int(dirtyRect.minY/rowHeight)),last=min(displayedCount,Int(ceil(dirtyRect.maxY/rowHeight)))
        guard first<last else{return}
        for i in first..<last {
            let y=G(i)*rowHeight
            if i>0 {initiativeLine(P(x:0,y:y),P(x:bounds.width,y:y),rgb(0x37364a),width:0.55)}
            if skills {
                let row=learned[i]
                initiativeDot(P(x:5,y:y+10),4,initiativeCyan)
                initiativeText(row.title,R(x:15,y:y+3,width:bounds.width-116,height:16),.systemFont(ofSize:12,weight:.semibold),initiativeInk)
                initiativeText("\(initiativeScore(row.before)) → \(initiativeScore(row.after))",R(x:bounds.width-96,y:y+4,width:96,height:16),.monospacedDigitSystemFont(ofSize:11.5,weight:.medium),initiativeChange(row.before,row.after).1,.right)
                initiativeText(row.detail,R(x:15,y:y+20,width:bounds.width-15,height:15),.systemFont(ofSize:10.3),initiativeMuted)
            } else {
                let row=events[i]
                initiativeDot(P(x:5,y:y+8),3.2,i==0 ? initiativeCyan:initiativeViolet.withAlphaComponent(0.74))
                initiativeText(row.title,R(x:15,y:y+1,width:bounds.width-94,height:15),.systemFont(ofSize:10.8,weight:.semibold),initiativeInk)
                initiativeText(row.time,R(x:bounds.width-85,y:y+1,width:85,height:15),.monospacedDigitSystemFont(ofSize:9.8,weight:.regular),initiativeDim,.right)
                initiativeText(row.detail,R(x:15,y:y+14,width:bounds.width-15,height:12),.systemFont(ofSize:9.8),initiativeMuted)
            }
        }
    }
}

final class InitiativeInspectorView:NSView {
    static let panelSize=NSSize(width:462,height:650)
    private let goalBox=R(x:15,y:70,width:432,height:174)
    private let proposalBox=R(x:15,y:253,width:432,height:192)
    private let recordBox=R(x:15,y:455,width:432,height:177)
    private let toggleButton=InitiativeButton("启用",R(x:363,y:25,width:57,height:25),id:"toggle",kind:.action,tint:initiativeCyan)
    private let closeButton=InitiativeButton("关闭",R(x:429,y:14,width:22,height:22),id:"close",kind:.close,tint:initiativeDim)
    private let aiButton=InitiativeButton("AI 提案 · 关",R(x:222,y:261,width:99,height:26),id:"toggle-ai",kind:.action,tint:initiativeViolet)
    private let proposeButton=InitiativeButton("请 Codex 提案",R(x:330,y:261,width:105,height:26),id:"propose",kind:.action,tint:initiativeCyan)
    private let tryButton=InitiativeButton("试做",R(x:27,y:408,width:126,height:29),id:"try",kind:.action,tint:initiativeViolet)
    private let adoptButton=InitiativeButton("采纳",R(x:168,y:408,width:126,height:29),id:"adopt",kind:.action,tint:initiativeCyan)
    private let undoButton=InitiativeButton("撤销",R(x:309,y:408,width:126,height:29),id:"undo",kind:.action,tint:initiativeRose)
    private let eventsButton=InitiativeButton("最近事件",R(x:27,y:464,width:85,height:24),id:"events",kind:.tab,tint:initiativeViolet)
    private let skillsButton=InitiativeButton("已学动作 0",R(x:115,y:464,width:108,height:24),id:"learned",kind:.tab,tint:initiativeViolet)
    private let clearButton=InitiativeButton("清除学习",R(x:347,y:465,width:88,height:23),id:"clear",kind:.action,tint:initiativeRose)
    private let cancelButton=InitiativeButton("取消",R(x:80,y:587,width:126,height:30),id:"cancel-clear",kind:.action,tint:initiativeViolet)
    private let confirmButton=InitiativeButton("确认清除",R(x:256,y:587,width:126,height:30),id:"confirm-clear",kind:.action,tint:initiativeRose)
    private let scroller=NSScrollView(frame:R(x:28,y:496,width:406,height:130))
    private let list=InitiativeListView()
    private(set) var state=InitiativeViewState()
    private(set) var showingSkills=false
    private(set) var confirmingClear=false
    var visibleRecords:Int {list.displayedCount}
    var onToggle:()->Void={}
    var onToggleAI:()->Void={}
    var onPropose:()->Void={}
    var onTry:()->Void={}
    var onAdopt:()->Void={}
    var onUndo:()->Void={}
    var onClear:()->Void={}
    var onClose:()->Void={}
    override var isFlipped:Bool {true}
    override var mouseDownCanMoveWindow:Bool {true}

    init(){
        super.init(frame:R(origin:.zero,size:Self.panelSize))
        appearance=NSAppearance(named:.darkAqua)
        wantsLayer=true;layer?.cornerRadius=20;layer?.masksToBounds=true
        scroller.drawsBackground=false;scroller.borderType = .noBorder
        scroller.autohidesScrollers=true;scroller.scrollerStyle = .overlay;scroller.hasHorizontalScroller=false
        scroller.identifier=NSUserInterfaceItemIdentifier("record-list");scroller.documentView=list
        addSubview(scroller)
        for b in [toggleButton,closeButton,aiButton,proposeButton,tryButton,adoptButton,undoButton,eventsButton,skillsButton,clearButton,cancelButton,confirmButton] {
            b.target=self;addSubview(b)
        }
        toggleButton.action=#selector(togglePressed);closeButton.action=#selector(closePressed)
        aiButton.action=#selector(aiPressed);proposeButton.action=#selector(proposePressed)
        tryButton.action=#selector(tryPressed);adoptButton.action=#selector(adoptPressed);undoButton.action=#selector(undoPressed)
        eventsButton.action=#selector(eventsPressed);skillsButton.action=#selector(skillsPressed)
        clearButton.action=#selector(clearPressed);cancelButton.action=#selector(cancelPressed);confirmButton.action=#selector(confirmPressed)
        aiButton.toolTip="控制自主发起 AI 能力提案"
        proposeButton.toolTip="请 Codex 提出一份能力升级方案，供随后试做与采纳"
        tryButton.toolTip="试做当前能力提案并记录评估结果"
        adoptButton.toolTip="采纳已完成评估的能力提案"
        undoButton.toolTip="撤销本次改进"
        clearButton.toolTip="清除已学动作，需再次确认"
        closeButton.toolTip="关闭自主成长面板"
        update(InitiativeViewState())
    }
    required init?(coder:NSCoder){fatalError()}
    @objc private func togglePressed(){onToggle()}
    @objc private func closePressed(){cancelConfirmation();onClose()}
    @objc private func aiPressed(){onToggleAI()}
    @objc private func proposePressed(){if proposeButton.isEnabled {onPropose()}}
    @objc private func tryPressed(){if tryButton.isEnabled {onTry()}}
    @objc private func adoptPressed(){if adoptButton.isEnabled {onAdopt()}}
    @objc private func undoPressed(){if undoButton.isEnabled {onUndo()}}
    @objc private func eventsPressed(){setSkills(false)}
    @objc private func skillsPressed(){setSkills(true)}
    @objc private func clearPressed(){
        guard clearButton.isEnabled else{return}
        confirmingClear=true;updateRecords(resetScroll:false)
    }
    @objc private func cancelPressed(){cancelConfirmation()}
    @objc private func confirmPressed(){
        guard confirmingClear && confirmButton.isEnabled else{return}
        confirmingClear=false;updateRecords(resetScroll:false);onClear()
    }
    @discardableResult func cancelConfirmation()->Bool {
        guard confirmingClear else{return false}
        confirmingClear=false;updateRecords(resetScroll:false);return true
    }
    func setSkills(_ selected:Bool){
        showingSkills=selected;confirmingClear=false;updateRecords(resetScroll:true)
    }
    func update(_ value:InitiativeViewState){
        state=value
        if state.busy || state.learned.isEmpty {confirmingClear=false}
        toggleButton.present(state.enabled ? "暂停":"启用")
        toggleButton.tint=state.enabled ? initiativeViolet:initiativeCyan
        toggleButton.toolTip=state.enabled ? "暂停自主目标生成":"启用自主目标生成"
        aiButton.present(state.aiEnabled ? "AI 提案 · 开":"AI 提案 · 关")
        aiButton.tint=state.aiEnabled ? initiativeCyan:initiativeViolet
        proposeButton.present(state.busy ? "处理中…":state.aiEnabled ? "请 Codex 提案":"本机试做")
        proposeButton.isEnabled = !state.busy
        tryButton.isEnabled = !state.busy && (state.proposal?.canTry ?? false)
        adoptButton.isEnabled = !state.busy && (state.proposal?.canAdopt ?? false)
        undoButton.isEnabled = !state.busy && (state.proposal?.canUndo ?? false)
        for b in [proposeButton,tryButton,adoptButton,undoButton]{b.needsDisplay=true}
        skillsButton.present("已学动作 \(state.learned.count)")
        updateRecords(resetScroll:false)
    }
    private func updateRecords(resetScroll:Bool){
        eventsButton.chosen = !showingSkills;skillsButton.chosen=showingSkills
        eventsButton.isEnabled = !confirmingClear;skillsButton.isEnabled = !confirmingClear
        clearButton.isEnabled = !confirmingClear && !state.busy && !state.learned.isEmpty
        for b in [eventsButton,skillsButton,clearButton]{b.needsDisplay=true}
        scroller.isHidden=confirmingClear;cancelButton.isHidden = !confirmingClear;confirmButton.isHidden = !confirmingClear
        confirmButton.isEnabled=confirmingClear && !state.busy && !state.learned.isEmpty
        confirmButton.needsDisplay=true
        let offset=scroller.contentView.bounds.origin
        scroller.hasVerticalScroller=showingSkills
        list.update(state,skills:showingSkills,width:scroller.contentSize.width,height:scroller.contentSize.height)
        let maxY=max(0,list.bounds.height-scroller.contentView.bounds.height)
        scroller.contentView.scroll(to:resetScroll ? .zero:P(x:0,y:min(maxY,max(0,offset.y))))
        scroller.reflectScrolledClipView(scroller.contentView);needsDisplay=true
    }
    private func text(_ value:String,_ x:G,_ y:G,_ width:G,_ size:G,_ color:C,_ weight:NSFont.Weight = .regular,_ align:NSTextAlignment = .left){
        initiativeText(value,R(x:x,y:y,width:width,height:ceil(size*1.6)),.systemFont(ofSize:size,weight:weight),color,align)
    }
    private func mono(_ value:String,_ x:G,_ y:G,_ width:G,_ size:G,_ color:C,_ weight:NSFont.Weight = .regular,_ align:NSTextAlignment = .left){
        initiativeText(value,R(x:x,y:y,width:width,height:ceil(size*1.55)),.monospacedDigitSystemFont(ofSize:size,weight:weight),color,align)
    }
    private func wrap(_ value:String,_ x:G,_ y:G,_ width:G,_ height:G,_ size:G,_ color:C,_ weight:NSFont.Weight = .regular){
        initiativeText(value,R(x:x,y:y,width:width,height:height),.systemFont(ofSize:size,weight:weight),color,.left,true)
    }
    private func display(_ value:String,_ fallback:String)->String {value.isEmpty ? fallback:value}
    private func base(){
        let outline=NSBezierPath(roundedRect:bounds.insetBy(dx:0.55,dy:0.55),xRadius:20,yRadius:20)
        NSGraphicsContext.saveGraphicsState();outline.addClip()
        NSGradient(colors:[rgb(0x272038),rgb(0x141522),rgb(0x171624)])?.draw(in:bounds,angle:72)
        NSGraphicsContext.restoreGraphicsState()
        rgb(0x4c4564).setStroke();outline.lineWidth=0.9;outline.stroke()
        let center=P(x:35,y:34)
        initiativeDot(center,34,rgb(0x392d51))
        let orbit=NSBezierPath(ovalIn:R(x:23,y:25,width:24,height:18));initiativeViolet.withAlphaComponent(0.60).setStroke();orbit.lineWidth=0.8;orbit.stroke()
        let points=[P(x:29,y:38),P(x:35,y:29),P(x:41,y:37),P(x:44,y:26)]
        for i in 0..<points.count-1 {initiativeLine(points[i],points[i+1],initiativeViolet,width:0.9)}
        for (i,p) in points.enumerated() {initiativeDot(p,i==3 ? 4:2.8,i==3 ? initiativeCyan:initiativeViolet)}
        text("自主目标与成长",59,14,235,21.5,initiativeInk,.semibold)
        text("观测反馈 · 行动与能力评估",60,43,258,11.5,initiativeMuted,.medium)
        let status=state.enabled ? "已启用":"已暂停",color=state.enabled ? initiativeCyan:initiativeDim
        initiativeDot(P(x:305,y:37),5,color);text(status,314,29,45,11,color,.semibold)
    }
    private func progressBar(_ title:String,_ value:Float,_ x:G,_ y:G,_ tint:C){
        text(title,x,y,33,11,tint,.medium)
        let box=R(x:x+37,y:y+6,width:120,height:5.5)
        initiativeRound(box,2.7,rgb(0x36374c))
        if let level=initiativeUnit(value),level>0 {
            var fill=box;fill.size.width=box.width*G(level);initiativeRound(fill,2.7,tint.withAlphaComponent(0.82))
        }
        mono(initiativeScore(value),x+158,y-1,44,12,initiativeInk,.semibold,.right)
    }
    private func goalCard(){
        initiativeRound(goalBox,14,rgb(0x171929),rgb(0x3b364e))
        text("自主目标",27,78,110,13.5,initiativeInk,.semibold)
        text(display(state.status,state.enabled ? "等待反馈":"自主已暂停"),149,81,286,10.8,state.enabled ? initiativeCyan:initiativeDim,.medium,.right)
        text("最近观察",27,99,64,10.8,initiativeMuted,.medium)
        wrap(display(state.observation,"等待新的可观察反馈"),100,98,335,31,11.5,initiativeInk)
        text("当前目标",27,132,64,10.8,initiativeMuted,.medium)
        text(display(state.goal,"暂无目标"),100,129,335,16,initiativeViolet,.semibold)
        progressBar("动机",state.drive,27,154,initiativeViolet)
        progressBar("进度",state.progress,233,154,initiativeCyan)
        initiativeLine(P(x:27,y:175),P(x:435,y:175),rgb(0x3b364e))
        text("行动",27,183,54,11,initiativeMuted,.medium)
        wrap(display(state.action,"尚未开始"),100,181,335,29,11.5,initiativeInk)
        text("结果",27,213,54,11,initiativeMuted,.medium)
        wrap(display(state.result,"等待评估"),100,211,335,28,11.5,initiativeInk)
    }
    private func proposalCard(){
        initiativeRound(proposalBox,14,rgb(0x1b192a),rgb(0x403950))
        text("新能力提案",27,265,169,14,initiativeInk,.semibold)
        let proposal=state.proposal
        text(display(proposal?.title ?? "",state.busy ? "正在准备方案":"暂无待评估提案"),27,294,408,16.5,proposal == nil ? initiativeMuted:initiativeViolet,.semibold)
        wrap(display(proposal?.detail ?? "","根据观察与评估记录，可请 Codex 制定下一项能力改进方案。"),27,318,408,28,11.5,initiativeInk)
        text("试做结果",27,351,71,11,initiativeMuted,.medium)
        wrap(display(proposal?.result ?? "","等待试做"),103,349,332,27,11.5,initiativeInk)
        initiativeLine(P(x:27,y:380),P(x:435,y:380),rgb(0x41394f))
        text("改进前",27,386,51,10.4,initiativeMuted,.medium)
        mono(initiativeScore(proposal?.before),78,382,63,15,initiativeInk,.semibold)
        text("→",144,383,25,14,initiativeDim,.semibold,.center)
        text("改进后",174,386,51,10.4,initiativeMuted,.medium)
        mono(initiativeScore(proposal?.after),225,382,81,15,initiativeInk,.semibold)
        let change=initiativeChange(proposal?.before,proposal?.after)
        mono(change.0,309,386,126,11.5,change.1,.medium,.right)
    }
    private func recordsCard(){
        initiativeRound(recordBox,14,rgb(0x181a29),rgb(0x3b364e))
        if confirmingClear {
            initiativeLine(P(x:27,y:496),P(x:435,y:496),rgb(0x453c54))
            initiativeDot(P(x:231,y:516),6,initiativeRose)
            text("清除全部已学动作？",52,528,358,16,initiativeInk,.semibold,.center)
            text("将清除动作、示范、手势与偏好，无法撤销。",46,555,370,12,initiativeMuted,.regular,.center)
        } else {
            let count=showingSkills ? state.learned.count:min(5,state.events.count)
            text(showingSkills ? "\(count) 项记录":"最新 \(count) 条",235,470,104,10.5,initiativeDim,.medium,.right)
            initiativeLine(P(x:27,y:492),P(x:435,y:492),rgb(0x37364a))
        }
    }
    override func draw(_ dirtyRect:R){
        base();goalCard();proposalCard();recordsCard()
        text("自主练习择优保存，手动提案由你采纳",20,635,422,10,initiativeDim,.medium,.center)
    }
}

private final class InitiativeWindow:NSPanel {
    var onEscape:()->Void={}
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
    override func cancelOperation(_ sender:Any?){onEscape()}
}

final class InitiativePanel {
    var toggle:()->Void={}
    var toggleAI:()->Void={}
    var tryProposal:()->Void={}
    var adopt:()->Void={}
    var undo:()->Void={}
    var clear:()->Void={}
    var propose:()->Void={}
    private let view=InitiativeInspectorView()
    var reviewView:NSView {view}
    private var window:InitiativeWindow?
    var visible:Bool {window?.isVisible == true}
    var screenRect:R? {visible ? window?.frame:nil}
    init(){
        view.onToggle={ [weak self] in self?.toggle() }
        view.onToggleAI={ [weak self] in self?.toggleAI() }
        view.onTry={ [weak self] in self?.tryProposal() }
        view.onAdopt={ [weak self] in self?.adopt() }
        view.onUndo={ [weak self] in self?.undo() }
        view.onClear={ [weak self] in self?.clear() }
        view.onPropose={ [weak self] in self?.propose() }
        view.onClose={ [weak self] in self?.hide() }
    }
    func show(near anchor:R){
        if !Thread.isMainThread {DispatchQueue.main.async{ [weak self] in self?.show(near:anchor) };return}
        let w:InitiativeWindow
        if let existing=window {w=existing}
        else {
            w=InitiativeWindow(contentRect:R(origin:.zero,size:InitiativeInspectorView.panelSize),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            w.contentView=view;w.title="自主目标与成长 · 星芽"
            w.isReleasedWhenClosed=false;w.hidesOnDeactivate=false;w.isOpaque=false;w.backgroundColor = .clear
            w.appearance=NSAppearance(named:.darkAqua);w.level = .floating;w.hasShadow=true;w.isMovableByWindowBackground=true
            w.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            w.onEscape={ [weak self] in guard let self=self else{return};if !self.view.cancelConfirmation(){self.hide()} }
            window=w
        }
        let screen=NSScreen.screens.first{$0.frame.contains(P(x:anchor.midX,y:anchor.midY))} ?? NSScreen.main
        if let area=screen?.visibleFrame {w.setFrameOrigin(CortexPanel.placement(near:anchor,in:area,size:w.frame.size))}
        w.orderFrontRegardless()
    }
    func hide(){
        if !Thread.isMainThread {DispatchQueue.main.async{ [weak self] in self?.hide() };return}
        view.cancelConfirmation();window?.orderOut(nil)
    }
    func update(_ state:InitiativeViewState){
        if !Thread.isMainThread {DispatchQueue.main.async{ [weak self] in self?.update(state) };return}
        view.update(state)
    }
}
