import Cocoa

struct FlightReadout {
    var running=false
    var note="正在载入"
    var spikes=0
    var active=0
    var left:Float=0
    var right:Float=0
    var walk:Float=0
    var alarm:Float=0
    var latency:Float=0
    var firing:[Int]=[]
    var status="静立"
    var footLeft:Float=0
    var footRight:Float=0
    var reverse:Float=0
    var wingLeft:Float=0,wingRight:Float=0,wingCount=0
    var descending=[Float](repeating:0,count:12)
    var ascending=[Float](repeating:0,count:12)
    var nervesShown=false
}

private let flightInk=rgb(0xf5efff)
private let flightMuted=rgb(0xa8a3c1)
private let flightDim=rgb(0x817e9b)
private let flightCyan=rgb(0x85f3ee)
private let flightRose=rgb(0xffa5d1)
private let flightViolet=rgb(0xc9b2ff)
private let flightDown=rgb(0xffad96)
private let flightUp=rgb(0x74d7ff)

private func flightRound(_ rect:R,_ radius:G,_ fill:C,_ stroke:C?=nil) {
    let path=NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius)
    fill.setFill();path.fill()
    if let stroke=stroke {stroke.setStroke();path.lineWidth=1;path.stroke()}
}

private func flightLine(_ from:P,_ to:P,_ color:C) {
    let path=NSBezierPath();path.move(to:from);path.line(to:to)
    color.setStroke();path.lineWidth=0.6;path.stroke()
}

private func flightDot(_ center:P,_ size:G,_ color:C) {
    color.setFill();NSBezierPath(ovalIn:R(x:center.x-size/2,y:center.y-size/2,width:size,height:size)).fill()
}

private func flightText(_ title:String,_ rect:R,_ font:NSFont,_ color:C,_ align:NSTextAlignment = .left) {
    let p=NSMutableParagraphStyle();p.alignment=align;p.lineBreakMode = .byTruncatingTail
    let attributes:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:color,.paragraphStyle:p]
    (title as NSString).draw(in:rect,withAttributes:attributes)
}

private struct FlightCell {
    let index:Int
    let root:UInt64
    let group:Int
    let side:Int
    let kind:Int
    var hemisphere:String {
        switch side {case 1:return "左半球";case 2:return "右半球";case 3:return "中央";default:return "未标注"}
    }
    var label:String {
        let groups=["","LC10a","AOTU019","AOTU025","DNa02","LC9","DNp09","PFL3","DNa01","LPLC2","LC4","DNp01","LC16","MDN","EPG","LPLC1","DNp03","DNp06","LC11","DNp02","DNa03","DNp04","LC6","LC12","DNp11","PFL2"]
        let classes=["其他","视叶","中枢","感觉","视觉投射","上行","下行","感觉上行","视觉离心","运动","内分泌"]
        if group>0 && groups.indices.contains(group){return groups[group]}
        return classes.indices.contains(kind) ? classes[kind]:"未分类"
    }
}
private struct FlightNeighbor {
    let cell:FlightCell
    let synapses:Int
}
private struct FlightCellDetails {
    let cell:FlightCell
    let targets:Int
    let synapses:Int
    let strongest:[FlightNeighbor]
}

// The immutable CSR table is memory-mapped only when a user inspects a cell.
// Access is restricted to the worker queue and to the selected cell's outgoing row.
private final class FlightGraphReader {
    private let data:Data
    private static let n=139255,m=22285323
    private static let nodes=32+2048*4
    private static let rows=nodes+n*24
    private static let edges=rows+(n+1)*4
    init?(url:URL) {
        guard let data=try? Data(contentsOf:url,options:.alwaysMapped),
              data.count==Self.edges+Self.m*4 else{return nil}
        let valid=data.withUnsafeBytes { b in
            b.prefix(8).elementsEqual("FW783A01".utf8) &&
            Self.u32(b,8)==Self.n && Self.u32(b,12)==Self.m &&
            b.loadUnaligned(fromByteOffset:16,as:UInt64.self).littleEndian==76944499 &&
            b.loadUnaligned(fromByteOffset:24,as:UInt64.self).littleEndian==19773733 &&
            Self.u32(b,Self.rows+Self.n*4)==Self.m
        }
        guard valid else{return nil}
        self.data=data
    }
    private static func u32(_ b:UnsafeRawBufferPointer,_ at:Int)->Int {
        Int(b.loadUnaligned(fromByteOffset:at,as:UInt32.self).littleEndian)
    }
    private static func cell(_ b:UnsafeRawBufferPointer,_ index:Int)->FlightCell {
        let at=nodes+index*24
        return FlightCell(index:index,root:b.loadUnaligned(fromByteOffset:at,as:UInt64.self).littleEndian,
                          group:Int(b[at+20]),side:Int(b[at+21]),kind:Int(b[at+22]))
    }
    func inspect(_ index:Int)->FlightCellDetails? {
        guard (0..<Self.n).contains(index) else{return nil}
        return data.withUnsafeBytes { b in
            let start=Self.u32(b,Self.rows+index*4),end=Self.u32(b,Self.rows+(index+1)*4)
            guard start<=end,end<=Self.m else{return nil}
            // Repeated targets are separate region rows in the source. Aggregate all
            // of their synapse counts before comparing neighbor strengths.
            var counts:[Int:Int]=[:],total=0
            for j in start..<end {
                let packed=Self.u32(b,Self.edges+j*4),target=packed>>14
                guard target<Self.n else{return nil}
                let strength=Self.u32(b,32+(packed&2047)*4)
                counts[target,default:0]+=strength;total+=strength
            }
            let sorted=counts.sorted { a,b in a.value==b.value ? a.key<b.key:a.value>b.value }
            let strongest=sorted.prefix(3).map { FlightNeighbor(cell:Self.cell(b,$0.key),synapses:$0.value) }
            return FlightCellDetails(cell:Self.cell(b,index),targets:counts.count,synapses:total,strongest:strongest)
        }
    }
}

private final class FlightGraphLookup {
    private let url:URL?
    private let queue=DispatchQueue(label:"local.xingya.flight-inspector",qos:.userInitiated)
    private var reader:FlightGraphReader?
    init(url:URL?){self.url=url}
    func inspect(_ index:Int,completion:@escaping (FlightCellDetails?)->Void){
        queue.async { [weak self] in
            guard let self=self else{return}
            if self.reader==nil,let url=self.url {self.reader=FlightGraphReader(url:url)}
            let cell=self.reader?.inspect(index)
            DispatchQueue.main.async{completion(cell)}
        }
    }
}

private final class FlightChartHitView:NSView {
    var select:(P)->Void={_ in}
    override var isFlipped:Bool {true}
    override var mouseDownCanMoveWindow:Bool {false}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func resetCursorRects(){addCursorRect(bounds,cursor:.crosshair)}
    override func mouseDown(with event:NSEvent){
        guard let parent=superview else{return}
        select(parent.convert(event.locationInWindow,from:nil))
    }
}

// Native control semantics, with a compact appearance matching the hand-drawn HUD.
private final class FlightButton:NSButton {
    enum Kind {case toggle,stimulus,close,tab}
    let kind:Kind
    var tint:C
    var chosen=false
    private var hover=false
    private var tracking:NSTrackingArea?
    override var isFlipped:Bool {true}
    init(_ title:String,frame:R,kind:Kind,tint:C) {
        self.kind=kind;self.tint=tint
        super.init(frame:frame)
        self.title=title;isBordered=false;setButtonType(.momentaryPushIn)
        focusRingType = .default
    }
    required init?(coder:NSCoder){fatalError()}
    override func updateTrackingAreas() {
        if let tracking=tracking {removeTrackingArea(tracking)}
        let area=NSTrackingArea(rect:bounds,options:[.activeAlways,.mouseEnteredAndExited,.inVisibleRect],owner:self,userInfo:nil)
        tracking=area;addTrackingArea(area);super.updateTrackingAreas()
    }
    override func mouseEntered(with event:NSEvent){hover=true;needsDisplay=true}
    override func mouseExited(with event:NSEvent){hover=false;needsDisplay=true}
    override func draw(_ dirtyRect:R) {
        let down=cell?.isHighlighted == true
        let over=isEnabled && hover
        let box=bounds.insetBy(dx:0.5,dy:0.5)
        if kind == .close {
            if over {flightRound(box,box.height/2,rgb(0xffffff,0.08))}
            let center=P(x:box.midX,y:box.midY),r:G=3.2
            let color=over ? flightInk:flightDim
            flightLine(P(x:center.x-r,y:center.y-r),P(x:center.x+r,y:center.y+r),color)
            flightLine(P(x:center.x+r,y:center.y-r),P(x:center.x-r,y:center.y+r),color)
            return
        }
        if kind == .tab {
            if chosen || over {
                flightRound(box,9,tint.withAlphaComponent(chosen ? 0.23:0.08),chosen ? tint.withAlphaComponent(0.36):nil)
            }
            flightText(title,R(x:1,y:2,width:bounds.width-2,height:bounds.height-3),.systemFont(ofSize:10,weight:chosen ? .semibold:.medium),chosen ? flightInk:flightMuted,.center)
            return
        }
        let opacity:G=isEnabled ? (down ? 0.26:over ? 0.17:0.065):0.025
        let edge=tint.withAlphaComponent(isEnabled ? (over ? 0.64:0.30):0.12)
        flightRound(box,kind == .toggle ? 12:8,tint.withAlphaComponent(opacity),edge)
        let color=isEnabled ? tint:flightDim
        let font=NSFont.systemFont(ofSize:kind == .toggle ? 10.5:12,weight:.semibold)
        let textHeight=ceil(font.ascender-font.descender+font.leading)+2
        flightText(title,R(x:1,y:(bounds.height-textHeight)/2,width:bounds.width-2,height:textHeight),font,color,.center)
    }
}

private final class FlightWindow:NSPanel {
    var onEscape:()->Void={}
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
    override func cancelOperation(_ sender:Any?){onEscape()}
}

private final class FlightMonitorView:NSView {
    static let size=NSSize(width:420,height:597)
    private let chart=R(x:16,y:64,width:388,height:240)
    private let brain=R(x:28,y:101,width:364,height:175.2)
    private var sample=FlightReadout()
    private var enabled=false
    private var positions:[P]=[]
    private var cloud:NSImage?
    private let lookup:FlightGraphLookup
    private enum Mode {case activity,reading,body}
    private var mode=Mode.activity
    private var selected:Int?
    private var detail:FlightCellDetails?
    private var lookupFailed=false
    private let activityButton=FlightButton("活动",frame:R(x:240,y:73,width:49,height:20),kind:.tab,tint:flightViolet)
    private let readButton=FlightButton("读图",frame:R(x:290,y:73,width:49,height:20),kind:.tab,tint:flightViolet)
    private let bodyButton=FlightButton("人体",frame:R(x:340,y:73,width:49,height:20),kind:.tab,tint:flightViolet)
    private let nervesButton=FlightButton("显示通路",frame:R(x:310,y:372,width:90,height:24),kind:.toggle,tint:flightUp)
    private lazy var chartHit=FlightChartHitView(frame:brain)
    private let toggleButton=FlightButton("启用",frame:R(x:328,y:24,width:55,height:24),kind:.toggle,tint:flightCyan)
    private let closeButton=FlightButton("关闭",frame:R(x:386,y:15,width:23,height:23),kind:.close,tint:flightDim)
    private let leftButton=FlightButton("←  左侧刺激",frame:R(x:19,y:533,width:120,height:31),kind:.stimulus,tint:flightCyan)
    private let rightButton=FlightButton("右侧刺激  →",frame:R(x:150,y:533,width:120,height:31),kind:.stimulus,tint:flightRose)
    private let approachButton=FlightButton("↔  双侧靠近",frame:R(x:281,y:533,width:120,height:31),kind:.stimulus,tint:flightViolet)
    var onStimulus:(Int)->Void={_ in}
    var onToggle:()->Void={}
    var onClose:()->Void={}
    var onNerves:()->Void={}
    override var isFlipped:Bool {true}
    override var mouseDownCanMoveWindow:Bool {true}
    private var live:Bool {enabled && sample.running}

    init(graphURL:URL?){
        lookup=FlightGraphLookup(url:graphURL)
        super.init(frame:R(origin:.zero,size:Self.size))
        appearance=NSAppearance(named:.darkAqua)
        wantsLayer=true
        layer?.cornerRadius=21
        layer?.masksToBounds=true
        chartHit.select={ [weak self] point in self?.select(at:point) }
        addSubview(chartHit)
        for b in [toggleButton,closeButton,activityButton,readButton,bodyButton,nervesButton,leftButton,rightButton,approachButton] {
            b.target=self;addSubview(b)
        }
        activityButton.action=#selector(activityPressed)
        activityButton.toolTip="实时果蝇神经活动"
        readButton.action=#selector(readPressed)
        bodyButton.action=#selector(bodyPressed)
        bodyButton.toolTip="人体近似运动与感觉的双向区域活动"
        nervesButton.action=#selector(nervesPressed)
        readButton.toolTip="读图与细胞检查：点击脑图查看最近真实坐标的神经元"
        toggleButton.action=#selector(togglePressed)
        closeButton.action=#selector(closePressed)
        leftButton.action=#selector(leftPressed)
        rightButton.action=#selector(rightPressed)
        approachButton.action=#selector(approachPressed)
        leftButton.toolTip="发送短时间的左侧模拟方向输入"
        rightButton.toolTip="发送短时间的右侧模拟方向输入"
        approachButton.toolTip="发送短时间的双侧模拟靠近输入"
        closeButton.toolTip="关闭神经活动面板"
        setMode(.activity)
        update(FlightReadout(),enabled:false)
    }
    required init?(coder:NSCoder){fatalError()}
    @objc private func activityPressed(){setMode(.activity)}
    @objc private func readPressed(){setMode(.reading)}
    @objc private func bodyPressed(){setMode(.body)}
    @objc private func nervesPressed(){onNerves()}
    private func setMode(_ value:Mode){
        mode=value
        activityButton.chosen=value == .activity
        readButton.chosen=value == .reading
        bodyButton.chosen=value == .body
        for b in [activityButton,readButton,bodyButton] {b.needsDisplay=true}
        for b in [leftButton,rightButton,approachButton] {b.isHidden=value == .reading}
        nervesButton.isHidden=value != .body
        needsDisplay=true
    }
    private func clearSelection(){
        selected=nil;detail=nil;lookupFailed=false;needsDisplay=true
    }
    private func select(at point:P){
        setMode(.reading)
        if let index=selected,positions.indices.contains(index) {
            let p=positions[index]
            if hypot(point.x-p.x,point.y-p.y)<4 {clearSelection();return}
        }
        var best:Int?,distance:G=7*7
        for (index,p) in positions.enumerated() {
            let dx=point.x-p.x,dy=point.y-p.y,d=dx*dx+dy*dy
            if d<distance {distance=d;best=index}
        }
        clearSelection()
        guard let best=best else{return}
        selected=best
        lookup.inspect(best) { [weak self] result in
            guard let self=self,self.selected==best else{return}
            self.detail=result;self.lookupFailed=result==nil;self.needsDisplay=true
        }
    }
    @objc private func togglePressed(){onToggle()}
    @objc private func closePressed(){onClose()}
    @objc private func leftPressed(){onStimulus(-1)}
    @objc private func rightPressed(){onStimulus(1)}
    @objc private func approachPressed(){onStimulus(2)}

    func update(_ value:FlightReadout,enabled:Bool){
        sample=value;self.enabled=enabled
        toggleButton.title=enabled ? "暂停":"启用"
        toggleButton.toolTip=enabled ? "暂停神经网络运行":"启用神经网络运行"
        toggleButton.tint=enabled ? flightViolet:flightCyan
        toggleButton.needsDisplay=true
        nervesButton.title=sample.nervesShown ? "收起通路":"显示通路"
        nervesButton.tint=sample.nervesShown ? flightViolet:flightUp
        nervesButton.toolTip=sample.nervesShown ? "收起星芽人体通路示意":"在星芽身体上显示运动与感觉通路示意"
        nervesButton.needsDisplay=true
        for b in [leftButton,rightButton,approachButton] {
            b.isEnabled=live;b.needsDisplay=true
        }
        needsDisplay=true
    }

    // Project every coordinate without downsampling. Z is encoded in the purple depth
    // gradient. The cached density texture and live highlights share the same transform.
    func setPositions(_ points:[SIMD3<Float>]) {
        let width=Int(brain.width*2),height=Int(ceil(brain.height*2))
        let count=width*height
        var density=[Float](repeating:0,count:count)
        var depth=[Float](repeating:0,count:count)
        clearSelection()
        positions=[];positions.reserveCapacity(points.count)
        for point in points {
            if !point.x.isFinite || !point.y.isFinite || !point.z.isFinite {
                positions.append(P(x:-1e6,y:-1e6));continue
            }
            let x=max(0,min(1,(point.x-87624)/813500))
            let y=max(0,min(1,(point.y-51340)/391548))
            let z=max(0,min(1,(point.z-640)/278480))
            positions.append(P(x:brain.minX+G(x)*brain.width,y:brain.minY+G(y)*brain.height))
            let px=x*Float(width-1),py=y*Float(height-1)
            let ix=Int(px),iy=Int(py)
            let dx=px-Float(ix),dy=py-Float(iy)
            for row in 0...1 where iy+row<height {
                let vertical=row == 0 ? 1-dy:dy
                for column in 0...1 where ix+column<width {
                    let amount=vertical*(column == 0 ? 1-dx:dx)
                    let index=(iy+row)*width+ix+column
                    density[index]+=amount;depth[index]+=amount*z
                }
            }
        }
        var bytes=[UInt8](repeating:0,count:count*4)
        for i in 0..<count where density[i]>0 {
            let d=min(1,depth[i]/density[i])
            let exposure:Float=1-exp(-density[i]*1.06)
            let opacity=min(0.96,exposure*0.88)
            let r=(0.38+0.44*d+0.17*exposure)*opacity
            let g=(0.36+0.33*d+0.17*exposure)*opacity
            let b=(0.77+0.16*d+0.06*exposure)*opacity
            bytes[4*i]=UInt8(min(1,r)*255)
            bytes[4*i+1]=UInt8(min(1,g)*255)
            bytes[4*i+2]=UInt8(min(1,b)*255)
            bytes[4*i+3]=UInt8(opacity*255)
        }
        if !points.isEmpty,
           let provider=CGDataProvider(data:Data(bytes) as CFData),
           let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,
                             space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue),
                             provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent) {
            cloud=NSImage(cgImage:image,size:brain.size)
        } else {cloud=nil}
        needsDisplay=true
    }

    private func text(_ title:String,_ x:G,_ y:G,_ w:G,_ size:G,_ color:C,_ weight:NSFont.Weight = .regular,_ align:NSTextAlignment = .left){
        flightText(title,R(x:x,y:y,width:w,height:ceil(size*1.55)),.systemFont(ofSize:size,weight:weight),color,align)
    }
    private func mono(_ title:String,_ x:G,_ y:G,_ w:G,_ size:G,_ color:C,_ weight:NSFont.Weight = .regular,_ align:NSTextAlignment = .left){
        flightText(title,R(x:x,y:y,width:w,height:ceil(size*1.42)),.monospacedDigitSystemFont(ofSize:size,weight:weight),color,align)
    }
    private func amount(_ n:Int)->String {
        let digits=String(max(0,n)).reversed().enumerated().map {index,char in index>0 && index%3==0 ? ",\(char)":"\(char)"}
        return String(digits.joined().reversed())
    }
    private func base(){
        let outline=NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:0.5),xRadius:20.5,yRadius:20.5)
        NSGraphicsContext.saveGraphicsState();outline.addClip()
        NSGradient(colors:[rgb(0x211c31),rgb(0x11121d),rgb(0x151420)])?.draw(in:bounds,angle:65)
        NSGraphicsContext.restoreGraphicsState()
        rgb(0x4b435f).setStroke();outline.lineWidth=1;outline.stroke()
        flightDot(P(x:35,y:33),28,rgb(0x342c4b))
        let mark=NSBezierPath(ovalIn:R(x:26.5,y:24.5,width:17,height:17));flightViolet.withAlphaComponent(0.57).setStroke();mark.lineWidth=1;mark.stroke()
        let orbit=NSBezierPath(ovalIn:R(x:23,y:29,width:24,height:8));flightViolet.withAlphaComponent(0.62).setStroke();orbit.lineWidth=0.75;orbit.stroke()
        flightDot(P(x:35,y:33),5,flightCyan)
        flightDot(P(x:43,y:30),3.3,flightRose)
        text("果蝇神经活动",57,14,191,20,flightInk,.semibold)
        text("FlyWire  /  FAFB · v783",58,40,186,10.5,flightMuted,.medium)
        let state=live ? "运行中":enabled || cloud==nil ? "待就绪":"已暂停"
        let stateColor=live ? flightCyan:flightMuted
        flightDot(P(x:264,y:36),5,stateColor)
        text(state,273,28,54,11,stateColor,.medium)
    }
    private func chartView(){
        let path=NSBezierPath(roundedRect:chart.insetBy(dx:0.5,dy:0.5),xRadius:14,yRadius:14)
        NSGraphicsContext.saveGraphicsState();path.addClip()
        NSGradient(colors:[rgb(0x0e1020),rgb(0x211930),rgb(0x10121e)])?.draw(in:chart,angle:20)
        // Fine reference grid stays visually subordinate to the anatomical point cloud.
        for f:G in [0.25,0.5,0.75] {
            let x=brain.minX+brain.width*f
            flightLine(P(x:x,y:brain.minY),P(x:x,y:brain.maxY),rgb(0xbba9ec,0.08))
        }
        for f:G in [0.25,0.5,0.75] {
            let y=brain.minY+brain.height*f
            flightLine(P(x:brain.minX,y:y),P(x:brain.maxX,y:y),rgb(0xbba9ec,0.08))
        }
        if let cloud=cloud {
            cloud.draw(in:brain,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:[.interpolation:NSImageInterpolation.high.rawValue])
            if live {activePoints()}
            if mode == .reading,let selected=selected {selectionOverlay(selected)}
        }else{
            text("等待真实坐标载入",brain.minX,brain.midY-12,brain.width,13,flightMuted,.medium,.center)
        }
        NSGraphicsContext.restoreGraphicsState()
        rgb(0x3a324c).setStroke();path.lineWidth=1;path.stroke()
        text("全脑神经元坐标",29,76,117,11.5,flightInk,.semibold)
        text("X→ Y↓ · Z 深度",146,78,87,9.5,flightMuted,.regular,.right)
        flightRound(R(x:238,y:71,width:153,height:24),12,rgb(0x29233a),rgb(0x443954))
        flightDot(P(x:33,y:290),5,rgb(0xae91ed))
        text("真实坐标",42,283,61,10,flightMuted)
        flightDot(P(x:115,y:290),5,flightCyan)
        flightDot(P(x:121,y:290),4.5,flightRose)
        text("近 100 ms 左/右屏发放",130,283,157,10,flightMuted)
        text(cloud==nil ? "待载入":amount(positions.count)+" 点",288,283,101,10,flightDim,.medium,.right)
    }
    private func activePoints(){
        guard let cg=NSGraphicsContext.current?.cgContext else{return}
        let halos=[CGMutablePath(),CGMutablePath()]
        let cores=[CGMutablePath(),CGMutablePath()]
        let colors=[flightCyan,flightRose]
        let radius:G=sample.firing.count>4000 ? 0.9:1.3
        for index in sample.firing where positions.indices.contains(index) {
            let p=positions[index]
            guard brain.insetBy(dx:-1,dy:-1).contains(p) else{continue}
            let side=p.x<brain.midX ? 0:1
            halos[side].addEllipse(in:R(x:p.x-2.2*radius,y:p.y-2.2*radius,width:4.4*radius,height:4.4*radius))
            cores[side].addEllipse(in:R(x:p.x-radius,y:p.y-radius,width:2*radius,height:2*radius))
        }
        for i in 0...1 {
            cg.addPath(halos[i]);cg.setFillColor(colors[i].withAlphaComponent(0.25).cgColor);cg.fillPath()
            cg.addPath(cores[i]);cg.setFillColor(colors[i].withAlphaComponent(0.95).cgColor);cg.fillPath()
        }
    }
    private func selectionOverlay(_ index:Int){
        guard positions.indices.contains(index) else{return}
        let source=positions[index]
        if let detail=detail {
            for neighbor in detail.strongest {
                let idx=neighbor.cell.index
                guard positions.indices.contains(idx) else{continue}
                let target=positions[idx]
                let color=rgb(0xf8f3ff,0.6)
                flightLine(source,target,color)
                let angle=atan2(target.y-source.y,target.x-source.x)
                if hypot(target.x-source.x,target.y-source.y)>8 {
                    for a in [-G.pi/5,G.pi/5] {
                        let tail=P(x:target.x-4*cos(angle+a),y:target.y-4*sin(angle+a))
                        flightLine(target,tail,color)
                    }
                }
                flightDot(target,3.5,flightInk)
            }
        }
        let circle=NSBezierPath(ovalIn:R(x:source.x-5,y:source.y-5,width:10,height:10))
        flightInk.setStroke();circle.lineWidth=1.25;circle.stroke()
        flightDot(source,3.5,flightInk)
    }
    private func total(_ value:String,_ caption:String,_ x:G,_ w:G){
        mono(value,x,315,w,18,flightInk,.semibold)
        text(caption,x,339,w,10.5,flightMuted)
    }
    private func stat(_ value:String,_ caption:String,_ x:G,_ w:G,_ color:C){
        mono(live ? value:"—",x,389,w,19,color,.semibold)
        text(caption,x,416,w,10.5,flightMuted)
    }
    private func signal(_ name:String,_ value:Float,_ x:G,_ y:G,_ color:C,_ w:G=180){
        let v=value.isFinite ? max(0,min(1,value)):0
        text(name,x,y,w-40,10.5,flightMuted,.medium)
        mono(live ? String(format:"%.2f",v):"—",x+w-45,y,45,10,live ? color:flightDim,.medium,.right)
        let bar=R(x:x,y:y+17,width:w,height:4)
        flightRound(bar,2,rgb(0x383345))
        if live && v>0 {
            flightRound(R(x:x,y:bar.minY,width:max(2,w*G(v)),height:bar.height),2,color)
        }
    }
    private func measurements(){
        total("139,255","神经元",20,110)
        total("19,773,733","有向连接对",145,126)
        total("76,944,499","突触计数",280,124)
        flightLine(P(x:135,y:318),P(x:135,y:347),rgb(0x3a334b))
        flightLine(P(x:270,y:318),P(x:270,y:347),rgb(0x3a334b))
        text("公开无阈值连接表汇总 · 含低置信记录 · 非身体仿真",20,354,380,9.5,flightDim)
        flightLine(P(x:20,y:367),P(x:400,y:367),rgb(0x3a334b))
        switch mode {
        case .reading:inspection();return
        case .body:bodyReadout();return
        case .activity:break
        }
        text("实时活动",20,375,91,13.5,flightInk,.semibold)
        text("近 100 ms",99,378,91,10,flightMuted)
        text(live ? "当前行为 · "+sample.status:"当前行为 · —",197,376,203,11,live ? flightViolet:flightDim,.medium,.right)
        stat(amount(sample.spikes),"发放脉冲数",20,113,flightCyan)
        stat(amount(sample.active),"发放神经元数",146,120,flightViolet)
        stat(sample.latency.isFinite && sample.latency>=0 ? String(format:"%.1f ms",sample.latency):"—","每轮耗时",280,120,flightInk)
        signal("DNa02 · 左",sample.left,20,440,flightCyan)
        signal("DNa02 · 右",sample.right,220,440,flightRose)
        signal("DNp09 · 行走",sample.walk,20,466,flightViolet)
        signal("DNp01 · 靠近相关",sample.alarm,220,466,flightRose)
        signal("足底反馈 左",sample.footLeft,20,492,flightCyan,116)
        signal("足底反馈 右",sample.footRight,152,492,flightRose,116)
        signal("MDN · 退行",sample.reverse,284,492,flightViolet,116)
        text("模拟视觉输入 · 短时刺激",20,518,225,10.5,flightMuted,.medium)
        text("信号均归一为 0–1",226,518,174,10,flightDim,.regular,.right)
        text(sample.note,20,577,380,10.5,live ? flightMuted:flightViolet,.medium)
    }
    private func regionValue(_ values:[Float],_ index:Int)->Float {
        guard values.indices.contains(index),values[index].isFinite else{return 0}
        return min(1,max(0,values[index]))
    }
    private func regionMeter(_ value:Float,_ x:G,_ y:G,_ color:C){
        let width:G=49
        mono(String(format:"%.2f",value),x,y,width,9.5,color,.medium,.center)
        flightRound(R(x:x,y:y+12.5,width:width,height:2.5),1.25,rgb(0x393246))
        if value>0 {
            flightRound(R(x:x,y:y+12.5,width:max(1.5,width*G(value)),height:2.5),1.25,color)
        }
    }
    private func region(_ name:String,_ index:Int,_ x:G,_ y:G){
        text(name,x,y,73,10.5,flightInk,.medium)
        regionMeter(regionValue(sample.descending,index),x+76,y,flightDown)
        regionMeter(regionValue(sample.ascending,index),x+132,y,flightUp)
    }
    private func bodyReadout(){
        text("人体近似运动、感觉控制",20,375,188,13.8,flightInk,.semibold)
        text("12 个区域",215,379,86,10.5,flightMuted,.medium)
        flightDot(P(x:24,y:405),5,flightDown)
        text("下行 · 运动",33,397,107,10.5,flightDown,.medium)
        flightDot(P(x:144,y:405),5,flightUp)
        text("上行 · 感觉",153,397,111,10.5,flightUp,.medium)
        text("区域强度 0–1",268,397,132,10,flightDim,.regular,.right)
        let rows:[((String,Int),(String,Int))]=[
            (("头面",0),("颈部",1)),(("胸腹",2),("腰盆",3)),
            (("左上臂",4),("右上臂",6)),(("左前臂手",5),("右前臂手",7)),
            (("左髋大腿",8),("右髋大腿",10)),(("左小腿足",9),("右小腿足",11))
        ]
        flightLine(P(x:210,y:417),P(x:210,y:514),rgb(0x3a334b))
        for (i,pair) in rows.enumerated(){
            let y:G=414+G(i)*17
            region(pair.0.0,pair.0.1,20,y)
            region(pair.1.0,pair.1.1,220,y)
        }
        text("模拟视觉输入 · 短时刺激",20,518,236,10.5,flightMuted,.medium)
        text("区域级工程映射",257,518,143,10,flightDim,.regular,.right)
        let v=String(format:"DNg02  相对膜电位峰值   左 %.3f   右 %.3f   ·   近 100 ms 放电 %d",sample.wingLeft,sample.wingRight,sample.wingCount)
        text(v,20,577,380,10.5,flightMuted)
    }
    private func inspection(){
        if selected==nil {
            text("怎样读这张图",20,375,200,15,flightInk,.semibold)
            text("点击脑图中的任意亮点",212,378,187,10.5,flightViolet,.medium,.right)
            text("紫色密度来自真实神经元坐标，Z 值表示深度。",20,402,380,11.5,flightMuted)
            text("青/粉亮点表示左/右半屏近 100 ms 发放。",20,419,380,11.5,flightMuted)
            flightLine(P(x:20,y:441),P(x:400,y:441),rgb(0x3a334b))
            let channels=[("DNa02","左右下行信号差映射转向"),("DNp09","下行信号映射步行"),("DNp01","靠近信号映射警觉、避让"),("足底 / MDN","上行细胞后突触反馈 / 退行映射")]
            for (i,row) in channels.enumerated(){
                let y=451+G(i)*26
                text(row.0,20,y,101,11.5,flightViolet,.semibold)
                text(row.1,123,y,277,11.5,flightInk)
            }
            text("以上为星芽工程映射；全脑连接来自 FlyWire v783。",20,550,380,10.5,flightDim)
            let v=String(format:"DNg02  相对膜电位峰值   左 %.3f   右 %.3f   ·   近 100 ms 放电 %d",sample.wingLeft,sample.wingRight,sample.wingCount)
        text(v,20,577,380,10.5,flightMuted)
            return
        }
        text("细胞检查",20,375,106,15,flightInk,.semibold)
        text("再点所选位置可取消",240,378,160,10.5,flightDim,.regular,.right)
        guard let detail=detail else {
            text(lookupFailed ? "连接组资料不可读取":"正在读取该神经元的直接出边…",20,417,380,13,flightMuted)
            text("按脑图中最近的 XY 投影选点。",20,446,380,11,flightDim)
            return
        }
        text("ROOT ID",20,399,100,10,flightDim,.medium)
        mono(String(detail.cell.root),20,411,267,19,flightInk,.semibold)
        let isFiring=live && sample.firing.contains(detail.cell.index)
        let recent=live ? (isFiring ? "近 100 ms 已发放":"近 100 ms 未发放"):"近期活动不可用"
        flightDot(P(x:293,y:422),5,isFiring ? flightInk:flightDim)
        text(recent,302,415,98,10,isFiring ? flightInk:flightMuted,.medium,.right)
        text(detail.cell.hemisphere+"  ·  "+detail.cell.label,20,439,166,11.5,flightViolet,.medium)
        text(amount(detail.targets)+" 个下游 · "+amount(detail.synapses)+" 突触",166,439,234,10.5,flightMuted,.regular,.right)
        flightLine(P(x:20,y:460),P(x:400,y:460),rgb(0x3a334b))
        text("最强直接下游 · ROOT ID",20,466,240,10.5,flightMuted,.medium)
        text("突触计数",286,466,114,10.5,flightDim,.regular,.right)
        if detail.strongest.isEmpty {text("公开表无直接出边",20,488,380,12,flightMuted)}
        for (i,neighbor) in detail.strongest.enumerated() {
            let y=482+G(i)*24
            text("→",21,y,16,12,flightViolet,.medium)
            mono(String(neighbor.cell.root),41,y,206,12,flightInk,.medium)
            text(neighbor.cell.label,251,y+1,63,10.5,flightMuted)
            mono(amount(neighbor.synapses),316,y,83,12,flightViolet,.semibold,.right)
        }
        text("近点为 XY 投影；直线示意下游，按跨区突触计数排名。",20,558,380,10.5,flightDim,.medium)
        let v=String(format:"DNg02  相对膜电位峰值   左 %.3f   右 %.3f   ·   近 100 ms 放电 %d",sample.wingLeft,sample.wingRight,sample.wingCount)
        text(v,20,577,380,10.5,flightMuted)
    }
    override func draw(_ dirtyRect:R){
        base();chartView();measurements()
    }
}

final class NeuralPanel {
    var stimulate:(Int)->Void={_ in}
    var toggle:()->Void={}
    var toggleNerves:()->Void={}
    private let view:FlightMonitorView
    private var window:FlightWindow?
    var visible:Bool {window?.isVisible == true}
    var screenRect:R? {visible ? window?.frame:nil}
    convenience init(){
        self.init(graphURL:Bundle.main.resourceURL?.appendingPathComponent("FAFB783.bin"))
    }
    init(graphURL:URL?){
        view=FlightMonitorView(graphURL:graphURL)
        view.onStimulus={ [weak self] direction in self?.stimulate(direction) }
        view.onToggle={ [weak self] in self?.toggle() }
        view.onNerves={ [weak self] in self?.toggleNerves() }
        view.onClose={ [weak self] in self?.hide() }
    }
    func show(near anchor:R){
        if !Thread.isMainThread {DispatchQueue.main.async { [weak self] in self?.show(near:anchor) };return}
        let w:FlightWindow
        if let existing=window {w=existing}
        else {
            w=FlightWindow(contentRect:R(origin:.zero,size:FlightMonitorView.size),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            w.contentView=view;w.title="果蝇神经活动 · FlyWire v783"
            w.isReleasedWhenClosed=false;w.hidesOnDeactivate=false;w.isOpaque=false;w.backgroundColor = .clear
            w.appearance=NSAppearance(named:.darkAqua);w.level = .floating;w.hasShadow=true;w.isMovableByWindowBackground=true
            w.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            w.onEscape={ [weak self] in self?.hide() };window=w
        }
        let screen=NSScreen.screens.first{$0.frame.contains(P(x:anchor.midX,y:anchor.midY))} ?? NSScreen.main
        if let area=screen?.visibleFrame {
            let size=w.frame.size,spacing:G=12
            let left=anchor.minX-size.width-spacing
            let right=anchor.maxX+spacing
            let x=left>=area.minX+8 || anchor.midX>=area.midX ? left:right
            let origin=P(x:max(area.minX+8,min(x,area.maxX-size.width-8)),
                         y:max(area.minY+8,min(anchor.maxY-size.height,area.maxY-size.height-8)))
            w.setFrameOrigin(origin)
        }
        w.orderFrontRegardless()
    }
    func hide(){
        if !Thread.isMainThread {DispatchQueue.main.async { [weak self] in self?.hide() };return}
        window?.orderOut(nil)
    }
    func update(_ sample:FlightReadout,enabled:Bool){
        if !Thread.isMainThread {DispatchQueue.main.async { [weak self] in self?.update(sample,enabled:enabled) };return}
        view.update(sample,enabled:enabled)
    }
    func setPositions(_ points:[SIMD3<Float>]){
        if !Thread.isMainThread {DispatchQueue.main.async { [weak self] in self?.setPositions(points) };return}
        view.setPositions(points)
    }
}
