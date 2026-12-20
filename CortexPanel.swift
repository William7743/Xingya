import Cocoa

/// One undirected MRI tractography connection between two atlas regions.
struct CortexLink {
    let a:Int,b:Int,weight:Float
}

let cortexInk=rgb(0xf5f2ff)
let cortexMuted=rgb(0xb5b1ca)
let cortexDim=rgb(0x9590ae)
let cortexViolet=rgb(0xbfa8ff)
let cortexCyan=rgb(0x83f1ee)
let cortexRose=rgb(0xffadd4)

func cortexRound(_ rect:R,_ radius:G,_ color:C,_ edge:C?=nil) {
    let path=NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius)
    color.setFill();path.fill()
    if let edge=edge {edge.setStroke();path.lineWidth=0.8;path.stroke()}
}
func cortexLine(_ a:P,_ b:P,_ color:C,width:G=0.65) {
    let path=NSBezierPath();path.move(to:a);path.line(to:b)
    color.setStroke();path.lineWidth=width;path.stroke()
}
func cortexDot(_ point:P,_ diameter:G,_ color:C) {
    color.setFill();NSBezierPath(ovalIn:R(x:point.x-diameter/2,y:point.y-diameter/2,width:diameter,height:diameter)).fill()
}
func cortexRing(_ point:P,_ diameter:G,_ color:C) {
    color.setStroke()
    let path=NSBezierPath(ovalIn:R(x:point.x-diameter/2,y:point.y-diameter/2,width:diameter,height:diameter))
    path.lineWidth=0.85;path.stroke()
}
func cortexText(_ title:String,_ rect:R,_ font:NSFont,_ color:C,_ align:NSTextAlignment = .left) {
    let style=NSMutableParagraphStyle();style.alignment=align;style.lineBreakMode = .byTruncatingTail
    (title as NSString).draw(in:rect,withAttributes:[.font:font,.foregroundColor:color,.paragraphStyle:style])
}

final class CortexButton:NSButton {
    enum Kind {case projection,toggle,stimulus,close}
    let kind:Kind
    var tint:C
    var chosen=false
    private var hovered=false
    private var tracking:NSTrackingArea?
    override var isFlipped:Bool {true}
    init(_ title:String,_ frame:R,kind:Kind,tint:C,id:String){
        self.kind=kind;self.tint=tint
        super.init(frame:frame)
        self.title=title;identifier=NSUserInterfaceItemIdentifier(id)
        isBordered=false;setButtonType(.momentaryPushIn);focusRingType = .default
        setAccessibilityLabel(title)
    }
    required init?(coder:NSCoder){fatalError()}
    override func updateTrackingAreas(){
        if let tracking=tracking {removeTrackingArea(tracking)}
        let area=NSTrackingArea(rect:bounds,options:[.activeAlways,.mouseEnteredAndExited,.inVisibleRect],owner:self,userInfo:nil)
        tracking=area;addTrackingArea(area);super.updateTrackingAreas()
    }
    override func mouseEntered(with event:NSEvent){hovered=true;needsDisplay=true}
    override func mouseExited(with event:NSEvent){hovered=false;needsDisplay=true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func draw(_ dirtyRect:R){
        let over=hovered && isEnabled,down=cell?.isHighlighted == true
        let box=bounds.insetBy(dx:0.55,dy:0.55)
        if kind == .close {
            if over {cortexRound(box,box.height/2,rgb(0xffffff,0.08))}
            let p=P(x:box.midX,y:box.midY),r:G=3.5,color=over ? cortexInk:cortexDim
            cortexLine(P(x:p.x-r,y:p.y-r),P(x:p.x+r,y:p.y+r),color,width:1.2)
            cortexLine(P(x:p.x+r,y:p.y-r),P(x:p.x-r,y:p.y+r),color,width:1.2)
            return
        }
        if kind == .projection {
            if chosen || over {
                cortexRound(box,7,tint.withAlphaComponent(chosen ? 0.21:0.09),chosen ? tint.withAlphaComponent(0.38):nil)
            }
            let font=NSFont.systemFont(ofSize:11,weight:chosen ? .semibold:.medium)
            cortexText(title,R(x:1,y:2,width:bounds.width-2,height:bounds.height-2),font,chosen ? cortexInk:cortexMuted,.center)
            return
        }
        let opacity:G=isEnabled ? (down ? 0.23:over ? 0.145:0.065):0.026
        cortexRound(box,kind == .toggle ? 11:9,tint.withAlphaComponent(opacity),tint.withAlphaComponent(isEnabled ? (over ? 0.64:0.32):0.14))
        let size:G=kind == .toggle ? 11:12
        let font=NSFont.systemFont(ofSize:size,weight:.semibold)
        let h=ceil(font.ascender-font.descender+font.leading)+1
        cortexText(title,R(x:1,y:(bounds.height-h)/2,width:bounds.width-2,height:h+1),font,isEnabled ? tint:cortexDim,.center)
    }
}

private final class CortexChartHit:NSView {
    var pick:(P)->Void={_ in}
    var cycle:(Int)->Void={_ in}
    override var isFlipped:Bool {true}
    override var mouseDownCanMoveWindow:Bool {false}
    override var acceptsFirstResponder:Bool {true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func resetCursorRects(){addCursorRect(bounds,cursor:.crosshair)}
    override func mouseDown(with event:NSEvent){
        window?.makeFirstResponder(self)
        guard let parent=superview else{return}
        pick(parent.convert(event.locationInWindow,from:nil))
    }
    override func keyDown(with event:NSEvent){
        switch event.keyCode {
        case 123,126:cycle(-1)
        case 124,125:cycle(1)
        default:super.keyDown(with:event)
        }
    }
}

private final class CortexMonitorWindow:NSPanel {
    var onEscape:()->Void={}
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
    override func cancelOperation(_ sender:Any?){onEscape()}
}

enum CortexProjection {case axial,left,right}

final class CortexInspectorView:NSView {
    static let panelSize=NSSize(width:450,height:640)
    private let plot=R(x:31,y:116,width:388,height:182)
    private let mapBox=R(x:15,y:69,width:420,height:266)
    private let detailBox=R(x:15,y:345,width:420,height:108)
    private let metricsBox=R(x:15,y:463,width:420,height:115)
    private let axisButton=CortexButton("轴向",R(x:247,y:80,width:56,height:24),kind:.projection,tint:cortexViolet,id:"axial")
    private let leftButton=CortexButton("左侧",R(x:306,y:80,width:56,height:24),kind:.projection,tint:cortexViolet,id:"left")
    private let rightButton=CortexButton("右侧",R(x:365,y:80,width:56,height:24),kind:.projection,tint:cortexViolet,id:"right")
    private let toggleButton=CortexButton("启用",R(x:354,y:25,width:57,height:25),kind:.toggle,tint:cortexCyan,id:"toggle")
    private let cellButton=CortexButton("看细胞",R(x:188,y:349,width:66,height:22),kind:.toggle,tint:cortexCyan,id:"cell-detail")
    private let closeButton=CortexButton("关闭",R(x:417,y:14,width:22,height:22),kind:.close,tint:cortexDim,id:"close")
    private let stimLeft=CortexButton("←  左视觉",R(x:15,y:595,width:132,height:29),kind:.stimulus,tint:cortexCyan,id:"stim-left")
    private let stimRight=CortexButton("右视觉  →",R(x:159,y:595,width:132,height:29),kind:.stimulus,tint:cortexRose,id:"stim-right")
    private let stimNear=CortexButton("↔  靠近",R(x:303,y:595,width:132,height:29),kind:.stimulus,tint:cortexViolet,id:"stim-near")
    private lazy var hit=CortexChartHit(frame:plot.insetBy(dx:-10,dy:-4))
    private var labels:[String]=[],nodes:[CortexRegion]=[]
    private var links:[CortexLink]=[],adjacency:[[CortexLink]]=[]
    private(set) var selected:Int?
    private(set) var projection:CortexProjection = .axial
    private(set) var positions:[Int:P]=[:]
    private var mapScale:G=1,mapCenter=P.zero,mniCenter=P.zero
    private var projectedLinks:[CortexLink]=[]
    private var report=CortexReport(),hasReport=false,enabled=false,latency:Float=0,mode=""
    private var validCount=0
    private var maxWeight:Float=1
    var onCell:(Int?)->Void={_ in}
    var onToggle:()->Void={}
    var onClose:()->Void={}
    var onStimulus:(Int)->Void={_ in}
    private var running:Bool {enabled && hasReport && report.cells>0 && validCount>0}
    override var isFlipped:Bool {true}
    override var mouseDownCanMoveWindow:Bool {true}

    init(){
        super.init(frame:R(origin:.zero,size:Self.panelSize))
        appearance=NSAppearance(named:.darkAqua)
        wantsLayer=true;layer?.cornerRadius=20;layer?.masksToBounds=true
        hit.identifier=NSUserInterfaceItemIdentifier("region-map")
        hit.toolTip="按图中位置检查真实 MNI 脑区中心；方向键遍历当前投影脑区"
        hit.pick={ [weak self] point in self?.select(at:point) }
        hit.cycle={ [weak self] delta in self?.cycle(delta) }
        addSubview(hit)
        for b in [axisButton,leftButton,rightButton,toggleButton,closeButton,cellButton,stimLeft,stimRight,stimNear] {
            b.target=self;addSubview(b)
        }
        cellButton.action=#selector(cellPressed)
        cellButton.toolTip="查看选定脑区里一颗兴奋性细胞的实时信号。未选择时查看右侧运动区。"
        axisButton.action=#selector(axialPressed);leftButton.action=#selector(leftPressed);rightButton.action=#selector(rightPressed)
        toggleButton.action=#selector(togglePressed);closeButton.action=#selector(closePressed)
        stimLeft.action=#selector(stimLeftPressed);stimRight.action=#selector(stimRightPressed);stimNear.action=#selector(stimNearPressed)
        axisButton.toolTip="MNI 轴向投影：左 / 右，前 / 后"
        leftButton.toolTip="左半球侧向投影：前 / 后，上 / 下"
        rightButton.toolTip="右半球侧向投影：前 / 后，上 / 下"
        stimLeft.toolTip="注入左视野输入";stimRight.toolTip="注入右视野输入";stimNear.toolTip="注入双侧视野靠近输入"
        closeButton.toolTip="关闭仿真人脑检查器"
        setProjection(.axial)
        update(CortexReport(),ms:0,enabled:false,mode:"")
    }
    required init?(coder:NSCoder){fatalError()}
    @objc private func cellPressed(){onCell(selected)}
    @objc private func axialPressed(){setProjection(.axial)}
    @objc private func leftPressed(){setProjection(.left)}
    @objc private func rightPressed(){setProjection(.right)}
    @objc private func togglePressed(){onToggle()}
    @objc private func closePressed(){onClose()}
    @objc private func stimLeftPressed(){onStimulus(-1)}
    @objc private func stimRightPressed(){onStimulus(1)}
    @objc private func stimNearPressed(){onStimulus(2)}

    private func valid(_ n:CortexRegion)->Bool {n.x.isFinite && n.y.isFinite && n.z.isFinite}
    private func label(_ i:Int)->String {labels.indices.contains(i) && !labels[i].isEmpty ? labels[i]:"区域 \(i+1)"}
    private func other(_ e:CortexLink,_ i:Int)->Int {e.a==i ? e.b:e.a}
    private func hemisphere(_ i:Int)->String {nodes[i].x < -2 ? "左半球":nodes[i].x > 2 ? "右半球":"中线"}
    private func sidePrefix(_ i:Int)->String {nodes[i].x < -2 ? "L":nodes[i].x > 2 ? "R":"M"}
    func neighbors(_ i:Int)->[CortexLink] {adjacency.indices.contains(i) ? adjacency[i]:[]}
    private func coordinate(_ n:CortexRegion,_ proj:CortexProjection)->P {
        switch proj {
        case .axial:return P(x:G(n.x),y:-G(n.y))
        case .left:return P(x:-G(n.y),y:-G(n.z))
        case .right:return P(x:G(n.y),y:-G(n.z))
        }
    }
    private func inProjection(_ n:CortexRegion)->Bool {
        switch projection {
        case .axial:return true
        case .left:return n.x<=2
        case .right:return n.x>=(-2)
        }
    }
    func configure(_ labels:[String],_ nodes:[CortexRegion],_ edges:[CortexLink]){
        self.labels=labels;self.nodes=nodes;selected=nil
        validCount=nodes.filter(valid).count
        // The atlas is undirected. Keep a single valid record per pair so duplicated
        // rows cannot accidentally dominate either the rendering or neighbor table.
        struct Pair:Hashable {let a:Int,b:Int}
        var weights:[Pair:Float]=[:]
        for e in edges where e.a != e.b && e.weight.isFinite && e.weight>0 && nodes.indices.contains(e.a) && nodes.indices.contains(e.b) && valid(nodes[e.a]) && valid(nodes[e.b]) {
            let key=Pair(a:min(e.a,e.b),b:max(e.a,e.b))
            weights[key]=max(weights[key,default:0],e.weight)
        }
        links=weights.map { CortexLink(a:$0.key.a,b:$0.key.b,weight:$0.value) }.sorted {
            if $0.weight != $1.weight {return $0.weight>$1.weight}
            return $0.a == $1.a ? $0.b<$1.b:$0.a<$1.a
        }
        maxWeight=max(1,links.first?.weight ?? 1)
        adjacency=Array(repeating:[],count:nodes.count)
        for e in links {adjacency[e.a].append(e);adjacency[e.b].append(e)}
        rebuildProjection()
        updateControls()
    }
    func activity(_ updated:[CortexRegion]){
        guard updated.count == nodes.count else{return}
        for i in nodes.indices {nodes[i].activity=updated[i].activity}
        needsDisplay=true
    }
    func update(_ value:CortexReport,ms:Float,enabled:Bool,mode:String){
        report=value;hasReport=value.cells>0;self.enabled=enabled;latency=ms;self.mode=mode
        updateControls();needsDisplay=true
    }
    private func updateControls(){
        toggleButton.title=enabled ? "暂停":"启用"
        toggleButton.setAccessibilityLabel(toggleButton.title)
        toggleButton.toolTip=enabled ? "暂停区域脉冲网络":"启用区域脉冲网络"
        toggleButton.tint=enabled ? cortexViolet:cortexCyan;toggleButton.needsDisplay=true
        for b in [stimLeft,stimRight,stimNear] {b.isEnabled=running;b.needsDisplay=true}
    }
    func setProjection(_ value:CortexProjection){
        projection=value
        axisButton.chosen=value == .axial;leftButton.chosen=value == .left;rightButton.chosen=value == .right
        for b in [axisButton,leftButton,rightButton]{b.needsDisplay=true}
        rebuildProjection()
        if let selected=selected,positions[selected]==nil {self.selected=nil}
        updateSelectionHelp()
    }
    private func rebuildProjection(){
        positions=[:];projectedLinks=[]
        // A single orthographic scale for both axes preserves millimetre distances
        // within each projection. Both side views fit the full source extent.
        let all=nodes.filter(valid).map{coordinate($0,projection)}
        guard let loX=all.map(\.x).min(),let hiX=all.map(\.x).max(),let loY=all.map(\.y).min(),let hiY=all.map(\.y).max() else{needsDisplay=true;return}
        mniCenter=P(x:(loX+hiX)/2,y:(loY+hiY)/2);mapCenter=P(x:plot.midX,y:plot.midY)
        mapScale=min((plot.width-22)/max(48,hiX-loX),(plot.height-16)/max(48,hiY-loY))
        for (i,node) in nodes.enumerated() where valid(node) && inProjection(node) {
            positions[i]=project(coordinate(node,projection))
        }
        projectedLinks=Array(links.lazy.filter{[self] in positions[$0.a] != nil && positions[$0.b] != nil}.prefix(projection == .axial ? 35:25))
        needsDisplay=true
    }
    private func project(_ p:P)->P {
        P(x:mapCenter.x+(p.x-mniCenter.x)*mapScale,y:mapCenter.y+(p.y-mniCenter.y)*mapScale)
    }
    func select(at point:P){
        let nearest=positions.compactMap { index,p -> (Int,G)? in
            let d=hypot(point.x-p.x,point.y-p.y)
            return d<=10 ? (index,d):nil
        }.sorted { $0.1 == $1.1 ? $0.0<$1.0:$0.1<$1.1 }
        if nearest.isEmpty {selected=nil}
        else if let old=selected,nearest.count>1,let j=nearest.firstIndex(where:{$0.0==old}),nearest[j].1<=nearest[0].1+3 {
            // Repeated clicks cycle centroids sharing the same projected spot.
            let clustered=nearest.filter{$0.1<=nearest[0].1+3}
            let k=clustered.firstIndex(where:{$0.0==old}) ?? 0
            selected=clustered[(k+1)%clustered.count].0
        } else {selected=nearest.first?.0}
        updateSelectionHelp()
    }
    func cycle(_ delta:Int){
        let visible=positions.keys.sorted();guard !visible.isEmpty else{return}
        if let old=selected,let i=visible.firstIndex(of:old) {selected=visible[(i+(delta<0 ? -1:1)+visible.count)%visible.count]}
        else {selected=delta<0 ? visible.last:visible.first}
        updateSelectionHelp()
    }
    private func selectHelp(_ i:Int)->String {
        let n=nodes[i]
        return "\(sidePrefix(i)) · \(label(i)) · MNI \(String(format:"%.0f, %.0f, %.0f",n.x,n.y,n.z)) · \(neighbors(i).count) 个结构邻区"
    }
    private func updateSelectionHelp(){
        if let i=selected, nodes.indices.contains(i) {hit.toolTip=selectHelp(i)}
        else {hit.toolTip="按图中位置检查真实 MNI 脑区中心；方向键遍历当前投影脑区"}
        needsDisplay=true
    }
    private func text(_ value:String,_ x:G,_ y:G,_ width:G,_ size:G,_ color:C,_ weight:NSFont.Weight = .regular,_ align:NSTextAlignment = .left){
        cortexText(value,R(x:x,y:y,width:width,height:ceil(size*1.6)),.systemFont(ofSize:size,weight:weight),color,align)
    }
    private func fitted(_ value:String,_ x:G,_ y:G,_ width:G,_ size:G,_ color:C,_ weight:NSFont.Weight){
        var font=NSFont.systemFont(ofSize:size,weight:weight)
        while (value as NSString).size(withAttributes:[.font:font]).width>width && font.pointSize>10 {
            font=NSFont.systemFont(ofSize:font.pointSize-0.5,weight:weight)
        }
        cortexText(value,R(x:x,y:y+(size-font.pointSize)/2,width:width,height:ceil(size*1.55)),font,color)
    }
    private func mono(_ value:String,_ x:G,_ y:G,_ width:G,_ size:G,_ color:C,_ weight:NSFont.Weight = .regular,_ align:NSTextAlignment = .left){
        cortexText(value,R(x:x,y:y,width:width,height:ceil(size*1.55)),.monospacedDigitSystemFont(ofSize:size,weight:weight),color,align)
    }
    private func amount<T:BinaryInteger>(_ n:T)->String {
        let digits=String(n).reversed().enumerated().map{index,char in index>0 && index%3==0 ? ",\(char)":"\(char)"}
        return String(digits.joined().reversed())
    }
    private func rate(_ value:Float)->String {value.isFinite && value>=0 ? String(format:"%.1f",value):"—"}
    private func weight(_ value:Float)->String {
        guard value.isFinite && value>=0 else{return "—"}
        return String(format:"%.1f",value)
    }
    private func activityLevel(_ n:CortexRegion)->G {n.activity.isFinite ? G(max(0,min(1,n.activity/15))):0}
    private func base(){
        let path=NSBezierPath(roundedRect:bounds.insetBy(dx:0.55,dy:0.55),xRadius:20,yRadius:20)
        NSGraphicsContext.saveGraphicsState();path.addClip()
        NSGradient(colors:[rgb(0x251f37),rgb(0x141522),rgb(0x171624)])?.draw(in:bounds,angle:71)
        NSGraphicsContext.restoreGraphicsState()
        rgb(0x4c4564).setStroke();path.lineWidth=0.9;path.stroke()
        let center=P(x:35,y:34)
        cortexDot(center,34,rgb(0x392d51));cortexRing(center,23,cortexViolet.withAlphaComponent(0.48))
        let p=[P(x:29,y:29),P(x:35,y:24),P(x:43,y:30),P(x:32,y:39),P(x:42,y:40)]
        for (a,b) in [(0,1),(1,2),(0,3),(2,4),(3,4),(1,3),(1,4)] {cortexLine(p[a],p[b],cortexViolet.withAlphaComponent(0.65))}
        for (i,v) in p.enumerated(){cortexDot(v,i==3 ? 4:2.4,i==3 ? cortexCyan:cortexViolet)}
        text("仿真人脑",59,15,178,22,cortexInk,.semibold)
        text("MRI 区域结构 · 合成脉冲网络",60,43,214,11.5,cortexMuted,.medium)
        let status=running ? "运行中":validCount==0 || (enabled && !hasReport) ? "待就绪":"已暂停"
        let tint=running ? cortexCyan:cortexDim
        cortexDot(P(x:303,y:37),5,tint)
        text(status,315,29,39,11,tint,.semibold)
    }
    private func chart(){
        cortexRound(mapBox,14,rgb(0x111522),rgb(0x37344e))
        text("MRI 区域结构",28,83,154,14,cortexInk,.semibold)
        text(positions.isEmpty ? "MNI mm":"MNI mm · \(positions.count) 区 · \(projectedLinks.count) 条主连接",28,101,214,10,cortexDim,.medium)
        let gridColor=rgb(0x7180b0,0.13)
        if !positions.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect:plot.insetBy(dx:-7,dy:-3)).addClip()
            for offset in stride(from:-120,through:120,by:20) {
                let x=project(P(x:G(offset),y:0)).x,y=project(P(x:0,y:G(offset))).y
                cortexLine(P(x:x,y:plot.minY-2),P(x:x,y:plot.maxY+2),offset==0 ? rgb(0xa9b4df,0.23):gridColor,width:offset==0 ? 0.75:0.45)
                cortexLine(P(x:plot.minX,y:y),P(x:plot.maxX,y:y),offset==0 ? rgb(0xa9b4df,0.23):gridColor,width:offset==0 ? 0.75:0.45)
            }
            for e in projectedLinks.reversed() {
                guard let a=positions[e.a],let b=positions[e.b] else{continue}
                let intensity=G(log1p(e.weight)/log1p(maxWeight))
                cortexLine(a,b,cortexViolet.withAlphaComponent(0.045+intensity*0.12),width:0.38+intensity*0.45)
            }
            if let i=selected,let a=positions[i] {
                for e in neighbors(i).lazy.filter({ [self] in positions[other($0,i)] != nil }).prefix(6) {
                    guard let b=positions[other(e,i)] else{continue}
                    cortexLine(a,b,cortexCyan.withAlphaComponent(0.49),width:0.9)
                    cortexRing(b,9,cortexViolet.withAlphaComponent(0.68))
                }
            }
            for i in positions.keys.sorted(by:{activityLevel(nodes[$0]) == activityLevel(nodes[$1]) ? $0<$1:activityLevel(nodes[$0])<activityLevel(nodes[$1])}) {
                guard let p=positions[i] else{continue}
                let n=nodes[i],activity=activityLevel(n),base=n.x < -2 ? cortexViolet:n.x > 2 ? cortexRose:cortexMuted
                if activity>0.08 {
                    cortexDot(p,6+activity*7,cortexCyan.withAlphaComponent(0.055+activity*0.15))
                }
                let color=base.blended(withFraction:activity,of:cortexCyan) ?? base
                cortexDot(p,3.4+activity*2.1,color.withAlphaComponent(0.62+activity*0.37))
            }
            if let i=selected,let p=positions[i] {
                cortexRing(p,15,cortexCyan.withAlphaComponent(0.8));cortexDot(p,5.4,cortexInk)
            }
            NSGraphicsContext.restoreGraphicsState()
            let h=projection == .axial ? ("L · 左","R · 右"):projection == .left ? ("A · 前","P · 后"):("P · 后","A · 前")
            let v=projection == .axial ? ("A · 前","P · 后"):("S · 上","I · 下")
            text(h.0,28,196,50,10,projection == .axial ? cortexViolet:cortexDim,.medium)
            text(h.1,371,196,50,10,projection == .axial ? cortexRose:cortexDim,.medium,.right)
            text(v.0,175,111,38,10,cortexDim,.medium,.right)
            text(v.1,175,294,38,10,cortexDim,.medium,.right)
            let s=mapScale*20
            cortexLine(P(x:30,y:290),P(x:30+s,y:290),cortexDim,width:0.8)
            cortexLine(P(x:30,y:287),P(x:30,y:293),cortexDim,width:0.8)
            cortexLine(P(x:30+s,y:287),P(x:30+s,y:293),cortexDim,width:0.8)
            text("20 mm",30,294,50,9,cortexDim)
        } else {
            text("等待区域结构资料",60,196,330,13,cortexMuted,.medium,.center)
        }
        cortexLine(P(x:28,y:308),P(x:422,y:308),rgb(0x34364d))
        cortexDot(P(x:32,y:321),5,cortexViolet);text("区域中心",41,314,72,10.5,cortexMuted)
        cortexLine(P(x:121,y:321),P(x:137,y:321),cortexViolet.withAlphaComponent(0.62));text("强结构连接",144,314,92,10.5,cortexMuted)
        cortexDot(P(x:277,y:321),7,cortexCyan);text("放电率 0–15+ Hz",287,314,135,10.5,cortexMuted,.regular,.right)
    }
    private func details(){
        cortexRound(detailBox,13,rgb(0x181a2a),rgb(0x36354b))
        text("区域检查",27,352,110,13,cortexInk,.semibold)
        guard let i=selected,nodes.indices.contains(i) else {
            text("点击选择 · 方向键切换",262,355,160,10.5,cortexDim,.medium,.right)
            text("MultiConn · Lausanne scale 1",27,375,395,15,cortexViolet,.semibold)
            text("\(validCount) 个区域 · \(amount(links.count)) 条结构连接",27,398,395,12,cortexInk,.medium)
            text("66 位健康成人 MRI 区域统计 · 不含小脑",27,424,395,11,cortexMuted)
            return
        }
        let n=nodes[i]
        text("· \(hemisphere(i))",82,354,100,11,cortexDim,.medium)
        mono(hasReport ? "模拟 \(rate(n.activity)) Hz":"— Hz",280,352,142,13,cortexCyan,.semibold,.right)
        fitted(label(i),27,374,395,15,cortexViolet,.semibold)
        text(String(format:"MNI  X %+.1f  Y %+.1f  Z %+.1f mm",n.x,n.y,n.z),27,397,227,10.5,cortexMuted,.medium)
        text("\(neighbors(i).count) 个邻区 · 最强两条",257,397,165,10.5,cortexMuted,.regular,.right)
        let top=neighbors(i).prefix(2)
        if top.isEmpty {text("该区域暂无连接数据",27,422,395,11,cortexDim);return}
        for (j,e) in top.enumerated() {
            let y=416+G(j)*16
            let neighbor=other(e,i)
            text(sidePrefix(neighbor),27,y,15,10,cortexDim,.medium)
            fitted(label(neighbor),43,y,259,11,cortexInk,.medium)
            mono(weight(e.weight),303,y,60,11,cortexViolet,.medium,.right)
            text("平均流线",369,y,53,10,cortexDim,.regular,.right)
        }
    }
    private func metric(_ name:String,_ value:String,_ x:G,_ width:G){
        text(name,x,487,width,10.5,cortexMuted,.medium)
        mono(value,x,501,width,17,cortexInk,.semibold)
    }
    private func metrics(){
        cortexRound(metricsBox,13,rgb(0x181827),rgb(0x37354c))
        text("合成脉冲网络",27,470,128,13,cortexInk,.semibold)
        text(mode.isEmpty ? "等待运行":mode,166,472,143,10.5,cortexViolet,.medium,.right)
        mono(hasReport && latency.isFinite && latency>=0 ? String(format:"%.2f ms",latency):"— ms",315,471,107,12,cortexMuted,.medium,.right)
        metric("模型神经元",hasReport ? amount(report.cells):"—",27,130)
        metric("模型突触",hasReport ? amount(report.synapses):"—",162,130)
        metric("近100ms 脉冲",hasReport ? amount(report.spikes):"—",297,125)
        cortexLine(P(x:27,y:523),P(x:422,y:523),rgb(0x34334b))
        text("近100ms 活跃神经元",27,529,135,11,cortexMuted)
        mono(hasReport ? amount(report.active):"—",164,528,90,12,cortexInk,.medium)
        text("累计传递",261,529,67,11,cortexMuted)
        mono(hasReport ? amount(report.deliveries):"—",330,528,92,12,cortexInk,.medium,.right)
        let hi=max(15,max(report.excitation.isFinite ? report.excitation:0,report.inhibition.isFinite ? report.inhibition:0))
        rateBar("兴奋",report.excitation,hi,27,548,cortexCyan)
        rateBar("抑制",report.inhibition,hi,226,548,cortexRose)
        text("细胞群平均放电率 · 共用量程 \(rate(hi)) Hz",27,565,395,9.6,cortexDim,.regular,.right)
    }
    private func rateBar(_ name:String,_ value:Float,_ high:Float,_ x:G,_ y:G,_ tint:C){
        text(name,x,y,32,11.5,tint,.medium)
        let bar=R(x:x+36,y:y+6,width:86,height:5)
        cortexRound(bar,2.5,rgb(0x36374b))
        if hasReport && value.isFinite && value>0 {
            var fill=bar;fill.size.width=bar.width*G(min(1,value/high))
            cortexRound(fill,2.5,tint.withAlphaComponent(0.83))
        }
        mono(hasReport ? "\(rate(value)) Hz":"— Hz",x+125,y,71,11,cortexInk,.medium,.right)
    }
    override func draw(_ dirtyRect:R){
        base();chart();details();metrics()
        text("测试输入",20,581,80,10.5,cortexMuted,.medium)
        text("MultiConn · DOI 10.1038/s41597-022-01624-8",18,627,414,9,cortexDim,.regular,.center)
    }
}

final class CortexPanel {
    var toggle:()->Void={}
    var stimulate:(Int)->Void={_ in}
    let cells=CellRoom()
    var switchModel:()->Void={}
    var refreshMode:()->Void={}
    private(set) var showingCell=false
    private let view=CortexInspectorView()
    var reviewView:NSView {view}
    private var window:CortexMonitorWindow?
    var visible:Bool {window?.isVisible == true}
    var screenRect:R? {visible ? window?.frame:nil}
    init(){
        view.onCell={ [weak self] r in self?.switchView(true,r ?? 9) }
        cells.onAtlas={ [weak self] in self?.switchView(false,nil) }
        cells.onModel={ [weak self] in self?.switchModel() }
        cells.onResume={ [weak self] in self?.toggle() }
        cells.onSignal={ [weak self] code in self?.stimulate(code) }
        cells.onClose={ [weak self] in self?.hide() }
        view.onToggle={ [weak self] in self?.toggle() }
        view.onStimulus={ [weak self] direction in self?.stimulate(direction) }
        view.onClose={ [weak self] in self?.hide() }
    }
    static func placement(near anchor:R,in area:R,size:NSSize)->P {
        let gap:G=12,pad:G=8
        let left=P(x:anchor.minX-size.width-gap,y:anchor.maxY-size.height)
        let right=P(x:anchor.maxX+gap,y:anchor.maxY-size.height)
        let above=P(x:anchor.midX-size.width/2,y:anchor.maxY+gap)
        let below=P(x:anchor.midX-size.width/2,y:anchor.minY-size.height-gap)
        let options=anchor.midX>=area.midX ? [left,right,above,below]:[right,left,above,below]
        var best=options[0],score=G.greatestFiniteMagnitude
        for (i,p) in options.enumerated() {
            // Prefer a gap around the avatar. On smaller displays allow touching
            // the screen boundary if that is needed to eliminate overlap.
            for margin in [pad,G(0)] {
                let x=max(area.minX+margin,min(p.x,area.maxX-size.width-margin))
                let y=max(area.minY+margin,min(p.y,area.maxY-size.height-margin))
                let overlap=R(origin:P(x:x,y:y),size:size).intersection(anchor)
                let cost=(overlap.isNull ? 0:overlap.width*overlap.height)*1000+G(i)+(margin==0 ? 10:0)
                if cost<score {best=P(x:x,y:y);score=cost}
            }
        }
        return best
    }
    private func switchView(_ flag:Bool,_ area:Int?){
        showingCell=flag
        if let area {cells.select(area)}
        if !flag {cells.clear()}
        window?.title=flag ? "神经元内部 · 星芽":"仿真人脑 · MultiConn"
        window?.contentView=flag ? cells as NSView:view
        refreshMode()
    }
    func show(near anchor:R,cell:Bool=false){
        if !Thread.isMainThread {DispatchQueue.main.async{ [weak self] in self?.show(near:anchor,cell:cell) };return}
        let w:CortexMonitorWindow
        if let existing=window {w=existing}
        else {
            w=CortexMonitorWindow(contentRect:R(origin:.zero,size:CortexInspectorView.panelSize),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            w.contentView=view;w.title="仿真人脑 · MultiConn"
            w.isReleasedWhenClosed=false;w.hidesOnDeactivate=false;w.isOpaque=false;w.backgroundColor = .clear
            w.appearance=NSAppearance(named:.darkAqua);w.level = .floating;w.hasShadow=true;w.isMovableByWindowBackground=true
            w.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            w.onEscape={ [weak self] in self?.hide() };window=w
        }
        switchView(cell,cell ? 9:nil)
        let screen=NSScreen.screens.first{$0.frame.contains(P(x:anchor.midX,y:anchor.midY))} ?? NSScreen.main
        if let area=screen?.visibleFrame {w.setFrameOrigin(Self.placement(near:anchor,in:area,size:w.frame.size))}
        w.orderFrontRegardless()
    }
    func hide(){
        if !Thread.isMainThread {DispatchQueue.main.async{ [weak self] in self?.hide() };return}
        window?.orderOut(nil);cells.clear();showingCell=false
    }
    func configure(_ labels:[String],_ nodes:[CortexRegion],_ edges:[CortexLink]){
        if !Thread.isMainThread {DispatchQueue.main.async{ [weak self] in self?.configure(labels,nodes,edges) };return}
        view.configure(labels,nodes,edges)
    }
    func update(_ report:CortexReport,ms:Float,enabled:Bool,mode:String){
        if !Thread.isMainThread {DispatchQueue.main.async{ [weak self] in self?.update(report,ms:ms,enabled:enabled,mode:mode) };return}
        view.update(report,ms:ms,enabled:enabled,mode:mode)
    }
    func activity(_ nodes:[CortexRegion]){
        if !Thread.isMainThread {DispatchQueue.main.async{ [weak self] in self?.activity(nodes) };return}
        view.activity(nodes)
    }
}
