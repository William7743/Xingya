import Cocoa

/// The cue representation carries two arbitrary symbols and no teaching
/// labels. A dedicated test turn always discards its episode before movement.
struct PairWords:Equatable {
    let first,second:String
    var text:String {first+" "+second}
    static func parse(_ text:String)->PairWords?{
        guard text.utf8.count<=130 else{return nil}
        let s=text.trimmingCharacters(in:.whitespacesAndNewlines)
        var parts=s.split(omittingEmptySubsequences:true,whereSeparator:{" \t　".contains($0)}).map(String.init)
        if parts.count==1,s.count==2,s.unicodeScalars.allSatisfy({(0x4e00...0x9fff).contains($0.value)}) {
            parts=s.map(String.init)
        }
        guard parts.count==2,let a=RewardWord.parse(parts[0]),let b=RewardWord.parse(parts[1]),a != b else{return nil}
        return PairWords(first:a,second:b)
    }
}

private final class FactorChart:NSView {
    var row:RewardObservation? {didSet{needsDisplay=true}}
    override func draw(_ dirtyRect:R) {
        let w=(bounds.width-27)/4
        let muted=rgb(0x9aa7c5),teal=rgb(0x86e5e2),white=rgb(0xf2f0ff)
        let par=NSMutableParagraphStyle();par.alignment = .center
        let active=row?.pair?.chosen==true
        for i in 0...3 {
            let f=R(x:(w+9)*G(i),y:0,width:w,height:bounds.height).insetBy(dx:0.7,dy:0.7)
            let chosen=active && i==row?.winner
            let box=NSBezierPath(roundedRect:f,xRadius:11,yRadius:11)
            (chosen ? rgb(0x163b44):rgb(0x1c2136)).setFill();box.fill()
            (chosen ? rgb(0x69d4cb):rgb(0x343b59)).setStroke();box.stroke()
            let small=R(x:f.minX,y:f.minY+12,width:f.width,height:18)
            let title=R(x:f.minX,y:f.minY+34,width:f.width,height:23)
            let p=active ? row?.pair?.probabilities[i]:nil
            let sub=p.map{String(format:"%.0f",Double($0)*100)+"%"} ?? "—"
            (RewardLesson.pairActions[i] as NSString).draw(in:title,withAttributes:[
                .font:NSFont.systemFont(ofSize:14,weight:.semibold),.foregroundColor:chosen ? teal:white,.paragraphStyle:par])
            (sub as NSString).draw(in:small,withAttributes:[
                .font:NSFont.monospacedDigitSystemFont(ofSize:12.5,weight:.medium),.foregroundColor:chosen ? teal:muted,.paragraphStyle:par])
            if let p=p,p>0 {
                let span=f.width-29
                let bar=R(x:f.minX+14.5,y:f.minY+6,width:span*G(max(0,min(1,p))),height:2)
                (chosen ? teal:rgb(0xa594e6)).setFill()
                NSBezierPath(roundedRect:bar,xRadius:1,yRadius:1).fill()
            }
        }
    }
}

final class PairStudy:NSObject,NSWindowDelegate,NSTextFieldDelegate,TeachingWindow {
    private unowned let lesson:RewardLesson
    private let window=NSPanel(contentRect:R(x:0,y:0,width:556,height:557),styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:false)
    private let field=NSTextField(frame:R(x:35,y:329,width:244,height:28))
    private let board=FactorChart(frame:R(x:22,y:209,width:512,height:67))
    private let trial=StrokeKey("练这一组",R(x:299,y:323,width:111,height:40))
    private let exam=StrokeKey("只考不教",R(x:419,y:323,width:115,height:40))
    private let correct=StrokeKey("对了",R(x:22,y:127,width:251,height:36))
    private let wrong=StrokeKey("不对 · 再试",R(x:283,y:127,width:251,height:36))
    private let auto=StrokeKey("示例自练",R(x:303,y:501,width:108,height:30))
    private let erase=StrokeKey("清空拼词",R(x:431,y:14,width:103,height:31))
    private let notice=NSTextField(labelWithString:""),clock=NSTextField(labelWithString:"")
    private let progress=NSTextField(labelWithString:""),support=NSTextField(labelWithString:""),activity=NSTextField(labelWithString:"")
    private let examples=["红 星","蓝 星","红 月","蓝 月"]
    private var tiles=[StrokeKey]()
    private var timer:Timer?
    private var selected:Int?
    var visible:Bool {window.isVisible}
    var reviewView:NSView {render();return window.contentView!}
    init(_ lesson:RewardLesson){
        self.lesson=lesson;super.init()
        let p=window,root=p.contentView!
        p.delegate=self;p.title="星芽 · 举一反三";p.titleVisibility = .hidden;p.titlebarAppearsTransparent=true
        p.isMovableByWindowBackground=true;p.hidesOnDeactivate=false;p.isReleasedWhenClosed=false;p.sharingType = .none
        p.appearance=NSAppearance(named:.darkAqua);p.backgroundColor=rgb(0x111525);p.level = .floating
        root.wantsLayer=true;root.layer?.backgroundColor=p.backgroundColor.cgColor
        let white=rgb(0xeff3ff),gray=rgb(0xa9b7d2),light=rgb(0x89e6e2),purple=rgb(0xc9bbff)
        @discardableResult func text(_ s:String,_ x:G,_ y:G,_ w:G,_ size:G,_ color:C,_ weight:NSFont.Weight = .regular,_ f:NSTextField?=nil)->NSTextField {
            let l=f ?? NSTextField(labelWithString:"")
            l.stringValue=s;l.frame=R(x:x,y:y,width:w,height:size+9)
            l.textColor=color;l.font = .systemFont(ofSize:size,weight:weight);l.lineBreakMode = .byTruncatingTail
            root.addSubview(l);return l
        }
        func key(_ b:StrokeKey,_ action:Selector,_ tint:StrokeKey.Tint = .quiet){
            b.action=action;b.target=self;b.tint=tint;root.addSubview(b)
        }
        text("举一反三",22,501,168,21,white,.semibold)
        text("仅本次运行",153,503,133,12,gray,.medium).alignment = .right
        key(auto,#selector(rehearse),.active)
        auto.toolTip="用独立骨架按示例练前三组，不评分第四种搭配。已有练习时不会启动。可随时取消。"
        key(StrokeKey("回到单词",R(x:420,y:501,width:114,height:30)),#selector(back))
        text("先定一套规则。比如红代表左手，蓝代表右手，星是挥手，月是比耶。",22,469,514,13,white)
        text("点前三组轮流教，只评价对错。留最后一组，看看她能不能自己推出来。",22,446,514,13,gray)
        for i in 0...3 {
            let b=StrokeKey(examples[i],R(x:22+G(i)*130,y:395,width:122,height:37))
            b.tag=i;tiles.append(b);key(b,#selector(example(_:)),i==3 ? .active:.quiet)
            b.toolTip=i==3 ? "直接考这组。无论是否答对，都不改动权重。":"给出这个组合，等星芽选择，再告诉她对或错。"
        }
        text("数字为评分次数。也可以点「示例自练」让她在独立骨架上练十二轮。",22,366,512,12,gray)
        let frame=NSView(frame:R(x:22,y:323,width:267,height:40))
        frame.wantsLayer=true;frame.layer?.backgroundColor=rgb(0x1b2238).cgColor;frame.layer?.borderColor=rgb(0x475473).cgColor
        frame.layer?.borderWidth=1;frame.layer?.cornerRadius=10;root.addSubview(frame)
        field.isEditable=true;field.isBezeled=false;field.drawsBackground=false;field.focusRingType = .none
        field.usesSingleLineMode=true;field.delegate=self;field.textColor=white;field.font = .systemFont(ofSize:16,weight:.medium)
        field.placeholderString="例如   红 星   或   blue moon"
        field.setAccessibilityLabel("两个不同的虚构词，用空格隔开")
        field.target=self;field.action=#selector(train);root.addSubview(field)
        key(trial,#selector(train));key(exam,#selector(test),.active)
        text("动作倾向",22,281,111,13,white,.medium)
        text("",133,281,401,12,gray,.regular,activity).alignment = .right
        board.setAccessibilityElement(true);board.setAccessibilityRole(.group)
        board.toolTip="显示模型对各动作的相对倾向，不能当作实际答对的概率。练习时会主动探索，选中的动作由青色标出。"
        root.addSubview(board)
        text("",22,171,450,13.3,light,.medium,notice)
        text("",474,171,60,12.5,gray,.medium,clock).alignment = .right
        key(correct,#selector(yes),.primary);key(wrong,#selector(retry))
        text("",22,89,512,13,white,.medium,progress)
        text("",22,65,512,12.5,purple,.regular,support)
        let sep=NSView(frame:R(x:22,y:55,width:512,height:1))
        sep.wantsLayer=true;sep.layer?.backgroundColor=rgb(0x28314b).cgColor;root.addSubview(sep)
        text("「只考不教」不会更新连接。线索不足时，她会跳过。",22,15,395,12.2,gray)
        key(erase,#selector(reset),.danger)
        p.initialFirstResponder=field;p.center();render()
    }
    func show(){
        let h=lesson.host
        if !visible,let screen=h.pet.panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            let r=h.pet.panel.frame
            let x=r.midX<screen.midX ? r.maxX+14:r.minX-window.frame.width-14
            window.setFrameOrigin(fit(P(x:x,y:screen.midY-window.frame.height/2),window.frame.size,screen))
        }
        lesson.prepare()
        if !h.pet.testing {window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true);window.makeFirstResponder(field)}
        render()
    }
    func hide(){timer?.invalidate();timer=nil;lesson.confirmUntil=0;resetField();window.orderOut(nil)}
    func windowWillClose(_ notification:Notification){lesson.interrupt();hide()}
    func resetField(){field.stringValue="";selected=nil}
    func syncField(_ text:String){field.stringValue=text;selected=nil}
    func controlTextDidChange(_ obj:Notification){selected=nil;lesson.inputChanged()}
    func renderClock(){
        let s=lesson.feedbackAvailable ? String(Int(ceil(lesson.remaining)))+" 秒":""
        if s != clock.stringValue {clock.stringValue=s}
    }
    func render(){
        let loading=lesson.phase == .computing || lesson.phase == .learning
        auto.title=lesson.listening ? "结束聆听":lesson.feedbackAvailable ? "说评价":lesson.practicing ? "取消自练":"示例自练"
        auto.tint=lesson.listening ? .danger:.active
        auto.isEnabled=lesson.feedbackAvailable || lesson.practicing || (lesson.phase == .quiet && lesson.accepted==0)
        auto.setAccessibilityLabel(auto.title)
        auto.toolTip=lesson.feedbackAvailable ? "只在本机听一次，只给当前动作评分。":"在独立骨架上练十二轮。不会教第四种搭配。已有练习时不会覆盖。"
        for i in tiles.indices {
            let b=tiles[i]
            b.isEnabled = !loading;b.tint=(selected==i || i==3) ? .active:.quiet
            b.title=examples[i]+(i==3 ? "   测验":"   ·   "+String(lesson.samples[i]))
            b.setAccessibilityLabel(b.title)
        }
        trial.isEnabled = !loading;exam.isEnabled = !loading
        correct.isEnabled=lesson.feedbackAvailable;wrong.isEnabled=lesson.feedbackAvailable
        erase.isEnabled = !loading && lesson.seen+lesson.exams>0
        erase.title=lesson.confirmUntil>now() ? "确定清空":"清空拼词"
        erase.setAccessibilityLabel(erase.title)
        let row=lesson.observation
        board.row=row
        let label=lesson.notice
        notice.stringValue=label;notice.toolTip=label;renderClock()
        let n=lesson.accepted
        progress.stringValue="反馈 "+String(n)+" 次     ·     测验 "+String(lesson.exams)+" 次     ·     跳过 "+String(lesson.declined)+" 次"
        if let r=row,let f=r.pair {
            let mode=f.exam ? "测验":"练习"
            activity.stringValue=mode+"   ·   两个词共 "+String(r.events)+" 次模拟皮层放电"
            let training=lesson.adjustment ?? "训练时会探索不同动作"
            if f.exam && f.chosen && f.roleConfidence>0.70 {
                support.stringValue=f.route==0 ? "当前推断为第一个词决定左右，第二个词决定手势。":"当前推断为第二个词决定左右，第一个词决定手势。"
            }else if f.exam && !f.chosen {
                support.stringValue="词还不熟、指向相同或证据不足。可以继续交替练习。"
            }else{support.stringValue=training+"   ·   百分比代表动作倾向"}
            board.setAccessibilityLabel(f.chosen ? "动作选择为"+lesson.actions[r.winner]:"跳过测验，未选择动作")
            if lesson.feedbackAvailable {support.stringValue="可说「猜中了」「猜错了」「再试试」或 Yes / Wrong / Try again。"}
        }else{
            activity.stringValue="青色表示选中，百分比表示模型倾向"
            if let result=lesson.lastPractice {
                support.stringValue="独立骨架测了 "+String(result.simulatedFrames)+" 帧，前三组示例累计调整 "+String(result.changed)+" 次连接。"
            }else{
                support.stringValue="可用空格隔开两个新词。调换规则前，建议先清空拼词。"
            }
            board.setAccessibilityLabel("左手或右手，挥手或比耶")
        }
    }
    @objc private func rehearse(){
        if lesson.feedbackAvailable || lesson.listening {lesson.toggleListener();return}
        _=lesson.practiceExamples()
    }
    @objc private func back(){lesson.host.openRewardLesson()}
    @objc private func example(_ b:StrokeKey){useExample(b.tag)}
    func useExample(_ i:Int){
        guard examples.indices.contains(i),lesson.phase != .computing,lesson.phase != .learning else{return}
        field.stringValue=examples[i];selected=i
        _=lesson.start(examples[i],exam:i==3,example:i<3 ? i:nil)
    }
    @objc private func train(){
        let index=examples.firstIndex(of:field.stringValue)
        selected=index
        _=lesson.start(field.stringValue,example:index)
    }
    @objc private func test(){_=lesson.start(field.stringValue,exam:true)}
    @objc private func yes(){_=lesson.grade(true)}
    @objc private func retry(){_=lesson.grade(false,retry:true)}
    @objc func reset(){
        if lesson.confirmUntil>now(){timer?.invalidate();timer=nil;lesson.reset();return}
        lesson.confirmUntil=now()+5;timer?.invalidate()
        timer=Timer.scheduledTimer(withTimeInterval:5.1,repeats:false){[weak self] _ in self?.render()}
        render()
    }
}

extension RewardLesson {
    func pairView()->PairStudy {
        if let v=studio as? PairStudy{return v}
        let view=PairStudy(self);studio=view;return view
    }
}
