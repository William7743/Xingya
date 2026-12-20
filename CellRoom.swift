import AppKit

/// A native oscilloscope for a single real cell ID of the running simulation.
/// Only model ticks are plotted. No interpolation, animation or fake pulses.
final class CellRoom:NSView {
    private let areas=[9,21,68,32,46,62]
    private let names=["运动区","左视野","右视野","听觉区","记忆区","右体感"]
    private let maxCount=400
    private(set) var region=9
    private(set) var live=[CortexCellSample]()
    private(set) var held:[CortexCellSample]?
    private(set) var cursor=0
    var samples:[CortexCellSample] {held ?? live}
    var index:Int {held==nil ? max(0,live.count-1):cursor}
    var current:CortexCellSample? {let s=samples;return s.indices.contains(index) ? s[index]:nil}
    private var ready=false,enabled=false,detailed=false,failed=false,resting=false
    private var total=0,ms:Float=0
    private var capture:G?
    private var testName=""
    private var valid:Bool {ready && enabled && detailed && !resting && !failed}
    var onClose:()->Void={},onAtlas:()->Void={},onModel:()->Void={},onResume:()->Void={}
    var onSignal:(Int)->Void={_ in}
    private let connect=CortexButton("启用分区模型",R(x:128,y:343,width:194,height:35),kind:.stimulus,tint:cortexCyan,id:"cell-connect")
    private let back=CortexButton("返回脑图",R(x:324,y:18,width:78,height:26),kind:.toggle,tint:cortexViolet,id:"cell-map")
    private let close=CortexButton("关闭",R(x:413,y:18,width:22,height:22),kind:.close,tint:cortexDim,id:"cell-close")
    private let hold=CortexButton("定格",R(x:355,y:285,width:66,height:23),kind:.toggle,tint:cortexCyan,id:"cell-hold")
    private let spike=CortexButton("找脉冲",R(x:278,y:285,width:69,height:23),kind:.toggle,tint:cortexViolet,id:"cell-spike")
    private var tabs=[CortexButton](),signals=[CortexButton]()
    private var codes=[3,4,5]
    private let traceBox=R(x:16,y:278,width:418,height:239)
    private let x0:G=95,x1:G=419
    private let aqua=rgb(0x72ead5),lilac=rgb(0xb7a6ff),peach=rgb(0xf8b795),rose=rgb(0xff9ecb)
    private let grid=rgb(0x33354b)
    override var mouseDownCanMoveWindow:Bool {true}
    override var acceptsFirstResponder:Bool {true}
    override var isFlipped:Bool {true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    init(){
        super.init(frame:R(origin:.zero,size:CortexInspectorView.panelSize))
        appearance=NSAppearance(named:.darkAqua);wantsLayer=true;layer?.cornerRadius=20;layer?.masksToBounds=true
        for i in areas.indices {
            let b=CortexButton(names[i],R(x:19+G(i)*69,y:73,width:67,height:22),kind:.projection,tint:cortexCyan,id:"cell-area-\(i)")
            b.tag=i;b.action=#selector(areaPressed(_:));tabs.append(b)
        }
        for i in 0..<3{
            let b=CortexButton("",R(x:16+G(i)*142,y:557,width:134,height:32),kind:.stimulus,tint:[aqua,lilac,rose][i],id:"cell-pulse-\(i)")
            b.tag=i;b.action=#selector(pulsePressed(_:));signals.append(b)
        }
        close.action=#selector(dismiss);back.action=#selector(atlas);connect.action=#selector(enable)
        hold.action=#selector(freeze);spike.action=#selector(inspectSpike)
        hold.toolTip="只定格记录，仿真继续。点图或拖动可逐个时刻回看。"
        spike.toolTip="定位当前记录里最近一次从轴突起始段发出的脉冲"
        back.toolTip="回到 95 区脑图，可从其他区域进入"
        for b in tabs+signals+[back,close,hold,spike,connect] {b.target=self;addSubview(b)}
        select(9);setAccessibilityLabel("实时仿真神经元。拖动曲线定格，左右键每次移动两毫秒。")
    }
    required init?(coder:NSCoder){fatalError()}
    @objc private func atlas(){onAtlas()}
    @objc private func dismiss(){onClose()}
    @objc private func enable(){if !enabled{onResume()}else if !detailed{onModel()}}
    @objc private func areaPressed(_ sender:NSButton){select(areas[sender.tag])}
    @objc private func pulsePressed(_ sender:NSButton){probe(sender.tag)}
    func demoIfIdle(){
        guard region==9,capture==nil,held==nil,!live.isEmpty else{return}
        probe(2)
    }
    func probe(_ button:Int){
        guard valid,codes.indices.contains(button) else{return}
        held=nil;cursor=0;testName=signals[button].title
        capture=G(ProcessInfo.processInfo.systemUptime)+0.70
        onSignal(codes[button]);refresh()
    }
    @objc func freeze(){
        capture=nil;testName=""
        if held != nil {held=nil}
        else if !live.isEmpty {held=live;cursor=live.count-1}
        refresh()
    }
    @objc func inspectSpike(){
        guard let i=samples.lastIndex(where:{$0.fired != 0}) else{return}
        capture=nil
        if held==nil {held=live}
        cursor=i;refresh()
    }
    func select(_ n:Int){
        guard (0..<Int(cortex_count())).contains(n) else{return}
        if n != region {region=n;clear()}
        for i in areas.indices {tabs[i].chosen=areas[i]==region;tabs[i].needsDisplay=true}
        let labels:[String]
        switch region {
        case 9,56: labels=["运动输入","动作意图","同时输入"];codes=[3,4,5]
        case 21,68: labels=["左侧视觉","右侧视觉","快速靠近"];codes=[-1,1,2]
        case 15,62: labels=["左侧体感","右侧体感","双侧体感"];codes=[8,9,10]
        case 32,79: labels=["声音输入","动作意图","任务输入"];codes=[6,4,7]
        default:labels=["运动输入","声音输入","任务输入"];codes=[3,6,7]
        }
        for (i,b) in signals.enumerated(){
            b.title=labels[i];b.setAccessibilityLabel(b.title)
            b.toolTip="注入 620 毫秒合成信号，然后定格记录。不会启用硬件。"
        }
        refresh()
    }
    func clear(){
        live.removeAll(keepingCapacity:true);held=nil;cursor=0
        capture=nil;testName="";refresh()
    }
    func append(_ values:[CortexCellSample],area:Int){
        guard valid,area==region,!values.isEmpty else{return}
        for s in values {
            if let last=live.last,(last.cell != s.cell || s.tick != last.tick &+ 1) {
                live.removeAll(keepingCapacity:true)
                if held?.last?.cell != nil && held?.last?.cell != s.cell {held=nil;cursor=0}
            }
            live.append(s)
        }
        if live.count>maxCount {live.removeFirst(live.count-maxCount)}
        if let limit=capture,G(ProcessInfo.processInfo.systemUptime)>=limit {
            capture=nil;held=live
            cursor=live.lastIndex(where:{$0.fired != 0}) ?? max(0,live.count-1)
            refresh()
        }
    }
    func status(enabled:Bool,detailed:Bool,ready:Bool,failed:Bool,resting:Bool,total:Int,cost:Float){
        self.enabled=enabled;self.detailed=detailed;self.ready=ready;self.failed=failed
        self.resting=resting;self.total=total;self.ms=cost
        if !valid && (!live.isEmpty || held != nil) {clear()}
        refresh()
    }
    private func refresh(){
        connect.isHidden=valid || failed || (enabled && detailed)
        connect.title=enabled ? "启用分区模型":"恢复仿人脑"
        connect.setAccessibilityLabel(connect.title)
        for b in signals{b.isEnabled=valid;b.needsDisplay=true}
        hold.isHidden = !valid;spike.isHidden = !valid
        hold.isEnabled = !samples.isEmpty;hold.title=held==nil ? "定格":"回实时"
        hold.setAccessibilityLabel(hold.title);hold.needsDisplay=true
        spike.isEnabled=samples.contains(where:{$0.fired != 0});spike.needsDisplay=true
        needsDisplay=true
    }
    func seek(_ i:Int){
        guard !samples.isEmpty else{return}
        capture=nil
        if held==nil {held=live}
        cursor=min(max(0,i),samples.count-1);refresh()
    }
    private func seekPoint(_ p:P){
        let i=samples.count-1-Int(((x1-p.x)/(x1-x0)*G(maxCount)).rounded())
        seek(i)
    }
    private var scrubbing=false
    override func resetCursorRects(){
        super.resetCursorRects();addCursorRect(R(x:x0,y:314,width:x1-x0,height:188),cursor:.crosshair)
    }
    override func mouseDown(with event:NSEvent){
        let p=convert(event.locationInWindow,from:nil)
        if valid && p.y>=312 && p.y<=511 && p.x>=x0 && p.x<=x1 {
            scrubbing=true;window?.makeFirstResponder(self);seekPoint(p)
        }else{window?.performDrag(with:event)}
    }
    override func mouseDragged(with event:NSEvent){if scrubbing {seekPoint(convert(event.locationInWindow,from:nil))}}
    override func mouseUp(with event:NSEvent){scrubbing=false}
    override func keyDown(with event:NSEvent){
        switch event.keyCode {
        case 123:seek(index-1)
        case 124:seek(index+1)
        case 49:freeze()
        case 53:onClose()
        default:super.keyDown(with:event)
        }
    }
    private func text(_ value:String,_ x:G,_ y:G,_ w:G,_ size:G,_ ink:C,_ weight:NSFont.Weight = .regular,_ align:NSTextAlignment = .left,_ mono:Bool=false){
        let font=mono ? NSFont.monospacedDigitSystemFont(ofSize:size,weight:weight):NSFont.systemFont(ofSize:size,weight:weight)
        cortexText(value,R(x:x,y:y,width:w,height:ceil(size*1.6)+2),font,ink,align)
    }
    private func val(_ x:Float)->String{String(format:"%.3f",x)}
    private var regionName:String{
        switch region {
        case 9:return "右侧中央前回"
        case 21:return "右侧距状沟周围皮层"
        case 68:return "左侧距状沟周围皮层"
        case 32:return "右侧颞横回"
        case 46:return "右侧海马"
        case 62:return "左侧中央后回"
        case 15:return "右侧中央后回"
        default:return "#\(region+1) · "+String(cString:cortex_label(Int32(region)))
        }
    }
    private func base(){
        let clip=NSBezierPath(roundedRect:bounds.insetBy(dx:0.55,dy:0.55),xRadius:20,yRadius:20)
        NSGraphicsContext.saveGraphicsState();clip.addClip()
        NSGradient(colors:[rgb(0x201c34),rgb(0x121627),rgb(0x17192b)])?.draw(in:bounds,angle:80)
        NSGraphicsContext.restoreGraphicsState();rgb(0x484561).setStroke();clip.lineWidth=0.9;clip.stroke()
        text("神经元内部",20,12,142,21,cortexInk,.semibold)
        let state = !valid ? (failed ? "加载失败":!enabled ? "暂停中":!detailed ? "单点模式":resting ? "待机中":"准备中"):held != nil ? "定格回看":capture != nil ? "输入中":"实时采样"
        let tint=held==nil ? aqua:peach
        cortexDot(P(x:155,y:29),5,tint);text(state,166,20,103,11.5,tint,.semibold)
        let cell=current.map{"  ·  兴奋性 #"+String($0.cell+1)} ?? ""
        text(regionName+cell,20,44,327,11.5,cortexMuted,.medium)
        text(total==48640 ? "48,640 个细胞":"24,320 个细胞",328,44,102,11,cortexDim,.medium,.right)
        cortexRound(R(x:16,y:70,width:418,height:28),10,rgb(0x101322),grid)
    }
    private func schematic(_ s:CortexCellSample){
        cortexRound(R(x:16,y:106,width:418,height:163),14,rgb(0x111527),grid)
        func stroke(_ path:NSBezierPath,_ tint:C,_ width:G){
            path.lineCapStyle = .round
            tint.withAlphaComponent(0.11).setStroke();path.lineWidth=width+4;path.stroke()
            tint.setStroke();path.lineWidth=width;path.stroke()
        }
        func branch(_ a:P,_ b:P,_ color:C,_ width:G,_ bend:G=0){
            let z=NSBezierPath();z.move(to:a)
            let dx=b.x-a.x
            z.curve(to:b,controlPoint1:P(x:a.x+dx*0.35,y:a.y+bend),controlPoint2:P(x:b.x-dx*0.27,y:b.y-bend))
            stroke(z,color,width)
        }
        let y:G=184,soma=P(x:183,y:y),axon=P(x:309,y:y)
        func arbor(_ sign:G,_ tint:C,_ signal:Float){
            let strength=min(1,G(max(0,signal))*4),ink=tint.withAlphaComponent(0.53+0.47*strength)
            let mid=P(x:126,y:y+sign*19)
            branch(P(x:174,y:y+sign*4),mid,ink,2.0+strength*1.35,sign*0.5)
            let tips:[(G,G,G,G)]=[(75,12,38,8),(73,24,40,28),(86,33,60,36),(113,35,100,39)]
            for (j,d) in tips.enumerated(){
                let node=P(x:d.0,y:y+sign*d.1),tip=P(x:d.2,y:y+sign*d.3)
                branch(mid,node,ink,1.25+strength*0.7,G(j-2)*sign*2)
                branch(node,tip,ink,0.85,1.9*sign)
                let split=P(x:tip.x+11,y:tip.y+sign*(j%2==0 ? -6:3))
                branch(node,split,ink,0.8,1.1*sign)
                cortexDot(tip,3+strength*1.9,ink);cortexDot(split,2.4,ink)
            }
        }
        arbor(-1,lilac,s.apical);arbor(1,aqua,s.basal)
        let active=s.fired != 0
        let spark=active ? rose:peach
        branch(P(x:192,y:y),P(x:230,y:y),peach,3.8,-1)
        branch(P(x:227,y:y),P(x:251,y:y),spark,active ? 7:4.5)
        branch(P(x:257,y:y),axon,spark,1.8)
        for i in 0..<3 {
            let x=260+G(i)*16
            cortexRound(R(x:x,y:y-3.8,width:12,height:7.6),3.8,spark.withAlphaComponent(0.46))
        }
        for (j,d) in [G(-24),0,24].enumerated(){
            let joint=P(x:343+G(j%2)*9,y:y+d)
            let fired=j==1 ? s.nearArrivals:s.farArrivals
            let ink=fired>0 ? aqua:rose.withAlphaComponent(0.78)
            branch(axon,joint,ink,1.6,d*0.02)
            for side:G in [-1,1]{
                let tip=P(x:(side<0 ? 386:401)-G(j%2)*4,y:joint.y+side*7)
                branch(joint,tip,ink,1.1,side*1.5)
                cortexDot(tip,fired>0 ? 6.3:3.8,ink)
            }
        }
        let intensity=min(1,G(max(0,s.soma)))
        for radius:G in [53,42,31] {cortexDot(soma,radius,peach.withAlphaComponent(0.025+intensity*0.075))}
        cortexDot(soma,25,peach.withAlphaComponent(0.15+intensity*0.63));cortexRing(soma,26,peach)
        cortexDot(soma,11,rgb(0x472638));cortexRing(soma,12,peach.withAlphaComponent(0.75))
        text("远端树突   "+val(s.apical),28,114,125,11,lilac,.semibold,.left,true)
        text("基底树突   "+val(s.basal),28,230,128,11,aqua,.semibold,.left,true)
        text("胞体",151,114,62,11,peach,.semibold,.center)
        text(val(s.soma),145,130,74,12,peach,.medium,.center,true)
        text("轴突起始段",213,114,86,11,rose,.semibold,.center)
        text(val(s.initialSegment),213,130,86,12,rose,.medium,.center,true)
        text(active ? "发放脉冲":"轴突末梢",309,115,107,11,active ? rose:cortexMuted,.semibold,.right)
        text("近 \(s.nearArrivals)  ·  远 \(s.farArrivals)",303,227,113,11,cortexInk,.medium,.right,true)
        text("抑制 "+val(s.inhibition),150,226,119,10.5,cortexMuted,.medium,.center,true)
        text("协同增量 "+val(s.coincidence),150,244,119,10.5,cortexMuted,.medium,.center,true)
        text("突触到达数 / 步",295,244,121,10.5,cortexDim,.regular,.right)
        text("功能示意",28,245,101,10,cortexDim)
    }
    private func plot(){
        cortexRound(traceBox,14,rgb(0x111527),grid)
        let list=samples
        let distance=max(0,list.count-1-index)*2
        text("放电记录",28,287,79,13,cortexInk,.semibold)
        let count=list.reduce(0){$0+Int($1.fired)}
        let cursorLabel=held==nil ? "最近 \(list.count*2) ms":"回看 −\(distance) ms"
        text("\(cursorLabel)   ·   \(count) 次",103,288,174,11,cortexMuted,.medium,.left,true)
        for i in 0...4 {
            let x=x0+(x1-x0)*G(i)/4
            cortexLine(P(x:x,y:317),P(x:x,y:487),grid)
            let word=i==4 ? "0 ms":"−"+String((4-i)*200)
            text(word,x-26-(i==4 ? 11:0),493,50,10,cortexDim,.medium,.center,true)
        }
        let width=(x1-x0)/G(maxCount)
        func x(_ i:Int)->G{x1-G(list.count-1-i)*width}
        let top=max(0.04,list.reduce(Float(0)){max($0,$1.apical)})
        let bottom=max(0.30,list.reduce(Float(0)){max($0,$1.basal)})
        func line(_ label:String,_ ink:C,_ i:Int,_ lo:Float,_ hi:Float,_ sample:(CortexCellSample)->Float){
            let floor=G(344+i*33)
            text(label,28,floor-21,65,11,ink,.medium)
            cortexLine(P(x:x0,y:floor),P(x:x1,y:floor),grid,width:0.55)
            let p=NSBezierPath()
            for j in list.indices{
                let q=P(x:x(j),y:floor-26*G(min(1,max(0,(sample(list[j])-lo)/(hi-lo)))))
                if j==0 {p.move(to:q)}else{p.line(to:q)}
            }
            p.lineWidth=1.14;p.lineJoinStyle = .round;ink.setStroke();p.stroke()
        }
        line("远端树突",lilac,0,0,top){$0.apical}
        line("基底树突",aqua,1,0,bottom){$0.basal}
        line("胞体",peach,2,-0.28,1.15){$0.soma}
        line("轴突起始",rose,3,-0.28,1.15){$0.initialSegment}
        let threshold:G=443-26*1.28/1.43
        let dash=NSBezierPath();dash.move(to:P(x:x0,y:threshold));dash.line(to:P(x:x1,y:threshold))
        dash.setLineDash([3,4],count:2,phase:0);dash.lineWidth=0.65;rose.withAlphaComponent(0.62).setStroke();dash.stroke()
        text("脉冲",28,447,63,10.5,cortexInk,.medium)
        text("到达",28,468,63,10.5,aqua,.medium)
        for j in list.indices {
            let s=list[j],p=x(j)
            if s.fired != 0 {cortexLine(P(x:p,y:449),P(x:p,y:463),rose,width:1.85)}
            if s.nearArrivals>0 {cortexLine(P(x:p,y:469),P(x:p,y:477),aqua,width:1.4)}
            if s.farArrivals>0 {cortexLine(P(x:p,y:480),P(x:p,y:487),lilac,width:1.2)}
        }
        if held != nil,!list.isEmpty {
            let xx=x(index)
            cortexLine(P(x:xx,y:315),P(x:xx,y:489),rgb(0xffffff,0.64),width:0.85)
            cortexDot(P(x:xx,y:315),4.6,cortexInk)
        }
    }
    override func draw(_ dirtyRect:R){
        base()
        if valid,let s=current {
            schematic(s);plot()
        }else{
            cortexRound(R(x:16,y:106,width:418,height:411),14,rgb(0x111527),grid)
            let title=failed ? "区域模型未能载入":!enabled ? "仿人脑已暂停":!detailed ? "当前使用单点模型":resting ? "星芽在休息":"等候当前细胞的信号"
            text(title,25,252,400,18,cortexInk,.semibold,.center)
            let hint=failed ? "请用菜单切换网络规模再试。":!enabled ? "恢复后会从新的时刻开始采样。":!detailed ? "启用分区模型后，才能单独查看树突和轴突起始段。":resting ? "唤醒她后再来看看。":"每 2 毫秒仿真时间采样一次。"
            text(hint,25,289,400,12,cortexMuted,.regular,.center)
        }
        let hint=capture != nil ? "正在模拟「\(testName)」，稍后定格。":held != nil ? "拖动曲线或按 ← → 回看，仿真继续运行。":"点击曲线定格。下方可注入 620 毫秒模拟信号。"
        text(hint,19,529,411,11.5,cortexMuted,.medium)
        text("每步 2 ms  ·  树突分行缩放  ·  虚线为放电阈值",19,597,336,10.5,cortexDim)
        text("仿真单位，未复原树突形状  ·  青色为局部到达，紫色为跨区到达",19,614,411,10.3,cortexDim)
        if valid{text(String(format:"本批 %.1f ms",ms),331,596,98,10.5,cortexMuted,.medium,.right,true)}
    }
}
