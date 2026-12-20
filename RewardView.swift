import Cocoa

/// Each small pip is one spike in that action population. The chart does
/// not convert currents, counts, or experimental margins into probabilities.
private final class ActionRace:NSView {
    var row:RewardObservation? {didSet{needsDisplay=true}}
    override func draw(_ dirtyRect:R){
        let width=(bounds.width-27)/4
        let cc=rgb(0xe8eafa),cold=rgb(0x9cabc8),light=rgb(0x80e9e0)
        let para=NSMutableParagraphStyle();para.alignment = .center
        let icons=["person.bust","hand.wave","hand.raised.fingers.spread","figure.cooldown"]
        for i in 0..<4 {
            let chosen=i==row?.winner
            let field=R(x:G(i)*(width+9),y:0,width:width,height:bounds.height).insetBy(dx:0.7,dy:0.7)
            let body=NSBezierPath(roundedRect:field,xRadius:12,yRadius:12)
            (chosen ? rgb(0x153941):rgb(0x1b2136)).setFill();body.fill()
            (chosen ? rgb(0x61cec9):rgb(0x303b56)).setStroke();body.stroke()
            let fg=chosen ? light:cc
            let name=RewardLesson.actions[i]
            let style=NSImage.SymbolConfiguration(pointSize:17,weight:.medium)
            if let icon=NSImage(systemSymbolName:icons[i],accessibilityDescription:nil)?.withSymbolConfiguration(style.applying(.init(paletteColors:[chosen ? light:cold]))) {
                let size=icon.size
                icon.draw(in:R(x:field.midX-size.width/2,y:field.minY+52+(22-size.height)/2,width:size.width,height:size.height))
            }else{
                (String(format:"%02d",i+1) as NSString).draw(in:R(x:field.minX,y:field.minY+50,width:width,height:22),withAttributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:16,weight:.medium),.foregroundColor:cold,.paragraphStyle:para])
            }
            (name as NSString).draw(in:R(x:field.minX,y:field.minY+26,width:width,height:22),withAttributes:[.font:NSFont.systemFont(ofSize:14,weight:.semibold),.foregroundColor:fg,.paragraphStyle:para])
            for j in 0...1 {
                let lit=(row?.spikes[i] ?? 0)>j
                let f=R(x:field.midX+G(j*24)-21,y:field.minY+13,width:18,height:4)
                (lit ? (chosen ? light:rgb(0xcab5fe)):rgb(0x39445e)).setFill()
                NSBezierPath(roundedRect:f,xRadius:2,yRadius:2).fill()
            }
        }
    }
}

private final class EvaluationStrip:NSView {
    var votes=[Bool]() {didSet{needsDisplay=true}}
    override func draw(_ dirtyRect:R){
        let from=bounds.maxX-8
        for i in 0..<18{
            let y=bounds.midY,x=from-G(17-i)*12
            let fill=i<votes.count ? rgb(votes[i] ? 0x85e8e6:0xfa9cbc):rgb(0x343e59)
            fill.setFill()
            NSBezierPath(ovalIn:R(x:x-3.4,y:y-3.4,width:6.8,height:6.8)).fill()
        }
    }
}

final class RewardView:NSObject,NSTextFieldDelegate,NSWindowDelegate,TeachingWindow {
    private unowned let lesson:RewardLesson
    private let window=NSPanel(contentRect:R(x:0,y:0,width:510,height:490),styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:false)
    private let field=NSTextField(frame:R(x:34,y:359,width:187,height:27))
    private let subtitle=NSTextField(labelWithString:""),note=NSTextField(labelWithString:""),activity=NSTextField(labelWithString:"")
    private let count=NSTextField(labelWithString:""),stats=NSTextField(labelWithString:""),clock=NSTextField(labelWithString:"")
    private let chart=ActionRace(frame:R(x:22,y:232,width:466,height:86))
    private let history=EvaluationStrip(frame:R(x:269,y:103,width:219,height:20))
    private let record=StrokeKey("说暗号",R(x:240,y:353,width:107,height:40))
    private let start=StrokeKey("试一次",R(x:355,y:353,width:133,height:40))
    private let right=StrokeKey("对了",R(x:22,y:142,width:228,height:40))
    private let wrong=StrokeKey("不对 · 再试",R(x:260,y:142,width:228,height:40))
    private let drop=StrokeKey("清空练习",R(x:383,y:15,width:105,height:30))
    private var disarm:Timer?
    var visible:Bool {window.isVisible}
    var reviewView:NSView {render();return window.contentView!}
    init(_ lesson:RewardLesson) {
        self.lesson=lesson;super.init()
        let p=window
        p.delegate=self;p.title="星芽 · 教她认暗号";p.titleVisibility = .hidden
        p.titlebarAppearsTransparent=true;p.isMovableByWindowBackground=true;p.isReleasedWhenClosed=false
        p.sharingType = .none;p.hidesOnDeactivate=false;p.level = .floating
        p.appearance=NSAppearance(named:.darkAqua);p.backgroundColor=rgb(0x111525)
        let root=p.contentView!
        root.wantsLayer=true;root.layer?.backgroundColor=p.backgroundColor.cgColor
        let white=rgb(0xeff3ff),gray=rgb(0xaab6d0),teal=rgb(0x88e6e0)
        @discardableResult func line(_ s:String,_ x:G,_ y:G,_ w:G,_ font:G,_ c:C,_ weight:NSFont.Weight = .regular,_ f:NSTextField?=nil)->NSTextField {
            let label=f ?? NSTextField(labelWithString:"")
            label.stringValue=s;label.frame=R(x:x,y:y,width:w,height:font+9)
            label.font = .systemFont(ofSize:font,weight:weight);label.textColor=c;label.lineBreakMode = .byTruncatingTail
            root.addSubview(label);return label
        }
        func key(_ b:StrokeKey,_ selector:Selector,_ tint:StrokeKey.Tint = .quiet){
            b.tint=tint;b.action=selector;b.target=self;root.addSubview(b)
        }
        line("教她认暗号",22,433,240,21,white,.semibold)
        line("仅本次运行",184,435,170,12,gray,.medium,subtitle).alignment = .right
        let more=StrokeKey("举一反三   →",R(x:368,y:435,width:120,height:31))
        key(more,#selector(combinations))
        line("选一个词，心里定好动作。每轮只告诉她猜得对不对。",22,399,470,13,gray)
        let frame=NSView(frame:R(x:22,y:353,width:210,height:40))
        frame.wantsLayer=true;frame.layer?.backgroundColor=rgb(0x1b2238).cgColor
        frame.layer?.borderColor=rgb(0x475473).cgColor;frame.layer?.borderWidth=1;frame.layer?.cornerRadius=10
        root.addSubview(frame)
        field.delegate=self;field.isBezeled=false;field.drawsBackground=false;field.isEditable=true
        field.textColor=white;field.font = .systemFont(ofSize:16,weight:.medium)
        field.placeholderString="星河  或  Aurora"
        field.setAccessibilityLabel("练习用词，请勿输入真实密码")
        field.focusRingType = .none;field.usesSingleLineMode=true
        field.target=self;field.action=#selector(submit)
        root.addSubview(field)
        key(record,#selector(listen))
        record.toolTip="只在本机听一次。说「这次的暗号是森林」或 My code word is river。核对识别结果后再开始。"
        key(start,#selector(submit),.active)
        line("动作组放电",22,321,122,12.5,white,.medium)
        line("",121,321,367,12,gray,.regular,activity).alignment = .right
        chart.setAccessibilityElement(true);chart.setAccessibilityRole(.group)
        chart.toolTip="每个亮点代表一次真实的模拟放电。先发出两个脉冲的动作组胜出。"
        root.addSubview(chart)
        line("",22,194,408,13.2,teal,.medium,note)
        line("",432,194,56,12.5,gray,.medium,clock).alignment = .right
        key(right,#selector(correct),.primary);key(wrong,#selector(retry))
        right.toolTip="给当前动作一次正反馈，结束本轮。"
        wrong.toolTip="给当前动作一次负反馈，并让她用相同的暗号再猜一次。"
        line("",22,101,245,13,white,.medium,count)
        root.addSubview(history)
        history.toolTip="最近 18 次反馈。青色表示猜中，粉色表示需要再试。"
        line("",22,75,466,12.5,gray,.medium,stats)
        let sep=NSView(frame:R(x:22,y:59,width:466,height:1))
        sep.wantsLayer=true;sep.layer?.backgroundColor=rgb(0x28314b).cgColor;root.addSubview(sep)
        line("请用虚构词。权重留在内存，退出应用后清除。",22,15,353,12.2,gray)
        key(drop,#selector(erase),.danger)
        p.initialFirstResponder=field;p.center();render()
    }
    func show(){
        let host=lesson.host
        if !visible,let screen=host.pet.panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            let r=host.pet.panel.frame
            let x=r.midX<screen.midX ? r.maxX+14:r.minX-window.frame.width-14
            window.setFrameOrigin(fit(P(x:x,y:screen.midY-window.frame.height/2),window.frame.size,screen))
        }
        lesson.prepare()
        if !host.pet.testing {window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true);window.makeFirstResponder(field)}
        render()
    }
    func hide(){lesson.confirmUntil=0;disarm?.invalidate();disarm=nil;resetField();window.orderOut(nil)}
    func windowWillClose(_ notification:Notification){lesson.interrupt();hide()}
    func controlTextDidChange(_ obj:Notification){lesson.inputChanged()}
    func resetField(){field.stringValue=""}
    func syncField(_ text:String){field.stringValue=text}
    @objc private func combinations(){lesson.host.openPairLesson()}
    func renderClock(){
        let t=lesson.remaining
        let s=lesson.feedbackAvailable ? String(Int(ceil(t)))+" 秒":""
        if s != clock.stringValue {clock.stringValue=s}
    }
    func render(){
        let canGrade=lesson.feedbackAvailable
        let loading=lesson.phase == .computing || lesson.phase == .learning
        record.isEnabled = !loading
        record.tint=lesson.listening ? .danger:.quiet
        record.title=lesson.listening ? "结束聆听":canGrade ? "说评价":"说暗号"
        record.setAccessibilityLabel(record.title)
        record.toolTip=canGrade ? "可以说「猜中了」「猜错了」「再试试」或 Yes / Wrong / Try again。":"只在本机听一次。说「这次的暗号是森林」或 My code word is river，核对后点试一次。"
        start.isEnabled = !loading;right.isEnabled=canGrade;wrong.isEnabled=canGrade
        start.title=canGrade ? "跳过 · 重试":"试一次"
        start.setAccessibilityLabel(start.title)
        let row=lesson.observation
        chart.row=row;history.votes=lesson.recent
        if let r=row {
            activity.stringValue=String(r.cells)+" 个单元   ·   "+String(r.events)+" 次皮层放电"
            let items=r.spikes.enumerated().map{RewardLesson.actions[$0.offset]+" "+String($0.element)}
            chart.setAccessibilityLabel(items.joined(separator:"，")+"，选中"+RewardLesson.actions[r.winner])
            chart.toolTip="每一亮段为一次动作放电，先达到两次获选。本轮涉及 "+String(r.traces)+" 条可调整投射。"
        }else{
            activity.stringValue="每格一次放电，先亮两格的动作胜出"
            chart.setAccessibilityLabel("点头、挥右手、左手比耶、鞠躬四选一")
        }
        count.stringValue="尝试 "+String(lesson.seen)+" 次    ·    收到 "+String(lesson.accepted)+" 次反馈"
        note.stringValue=lesson.notice;note.toolTip=lesson.notice
        stats.stringValue=lesson.adjustment ?? "青色表示猜中，粉色表示再试。不给反馈，连接就不变。"
        if canGrade {
            stats.stringValue=(lesson.adjustment.map{$0+"  ·  "} ?? "")+"可说「猜中了」「猜错了」「再试试」"
            stats.toolTip="You can say Yes, Wrong or Try again."
        }
        drop.title=lesson.confirmUntil>now() ? "确定清空":"清空练习"
        drop.setAccessibilityLabel(drop.title)
        drop.isEnabled=lesson.seen>0 && !loading
        renderClock()
    }
    @objc func listen(){lesson.toggleListener()}
    var reviewText:String {field.stringValue}
    @objc func submit(){
        if lesson.start(field.stringValue) && !lesson.host.pet.testing {window.makeFirstResponder(field)}
    }
    @objc func correct(){_=lesson.grade(true)}
    @objc func retry(){_=lesson.grade(false,retry:true)}
    @objc func erase(){
        if now()<lesson.confirmUntil {disarm?.invalidate();disarm=nil;lesson.reset();return}
        lesson.confirmUntil=now()+5
        disarm?.invalidate()
        disarm=Timer.scheduledTimer(withTimeInterval:5.1,repeats:false){[weak self] _ in self?.render()}
        render()
    }
}

extension RewardLesson {
    func view()->RewardView {
        if let v=studio as? RewardView{return v}
        let v=RewardView(self);studio=v;return v
    }
}
