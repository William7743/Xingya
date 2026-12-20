import AppKit
import Foundation
import simd

struct TipForecastFrame {
    let time: Double
    let position: SIMD3<Float>
    let guess100: SIMD3<Float>?
    let guess200: SIMD3<Float>?
    var actual100: SIMD3<Float>? = nil
    var actual200: SIMD3<Float>? = nil
}
struct ForesightState {
    var id = 0
    var live = false
    var left = [TipForecastFrame]()
    var right = [TipForecastFrame]()
}

/// Display-only validation and lookup. No prediction, interpolation, fitting or
/// actual-point substitution is performed by the panel.
enum ForesightData {
    static func valid(_ p:SIMD3<Float>)->Bool {p.x.isFinite && p.y.isFinite && p.z.isFinite}
    static func clean(_ input:[TipForecastFrame])->[TipForecastFrame] {
        var result=[TipForecastFrame](),previous = -Double.infinity
        for frame in input where frame.time.isFinite && frame.time>=0 && frame.time>previous && valid(frame.position) {
            func point(_ p:SIMD3<Float>?)->SIMD3<Float>? {p.flatMap{valid($0) ? $0:nil}}
            result.append(TipForecastFrame(time:frame.time,position:frame.position,
                guess100:point(frame.guess100),guess200:point(frame.guess200),
                actual100:point(frame.actual100),actual200:point(frame.actual200)))
            previous=frame.time
        }
        return result
    }
    static func frame(_ frames:[TipForecastFrame],at time:Double)->TipForecastFrame? {
        guard let first=frames.first,time>=first.time else{return nil}
        var lo=0,hi=frames.count
        while lo<hi {let mid=(lo+hi)/2;if frames[mid].time<=time+1e-9 {lo=mid+1}else{hi=mid}}
        return lo>0 ? frames[lo-1]:nil
    }
    static func guess(_ f:TipForecastFrame,_ horizon:Int)->SIMD3<Float>? {horizon==100 ? f.guess100:f.guess200}
    static func actual(_ f:TipForecastFrame,_ horizon:Int,through available:Double)->SIMD3<Float>? {
        guard available+1e-8>=f.time+Double(horizon)/1000,guess(f,horizon) != nil else{return nil}
        return horizon==100 ? f.actual100:f.actual200
    }
    static func errorMM(_ f:TipForecastFrame,_ horizon:Int,through available:Double)->Double? {
        guard let g=guess(f,horizon),let a=actual(f,horizon,through:available) else{return nil}
        return Double(simd_length(g-a))*1000
    }
    static func latestChecked(_ frames:[TipForecastFrame],_ horizon:Int)->TipForecastFrame? {
        let available=frames.last?.time ?? -1
        return frames.reversed().first{errorMM($0,horizon,through:available) != nil}
    }
}

private enum FI {
    static func c(_ hex:UInt32,_ alpha:CGFloat=1)->NSColor {
        NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,
                blue:CGFloat(hex&255)/255,alpha:alpha)
    }
    static let base=c(0x101525),card=c(0x192237),edge=c(0x34425D),text=c(0xF0F3FF)
    static let muted=c(0xAFBCD4),dim=c(0x8494B4),mint=c(0x91E8D8),rose=c(0xF3ACCD),lilac=c(0xC5B8F8)
    static func box(_ r:NSRect,_ radius:CGFloat=12)->NSBezierPath {NSBezierPath(roundedRect:r,xRadius:radius,yRadius:radius)}
    static func fill(_ r:NSRect,_ color:NSColor,_ border:NSColor?=nil,_ radius:CGFloat=12) {
        let p=box(r.insetBy(dx:0.5,dy:0.5),radius);color.setFill();p.fill()
        if let border {border.setStroke();p.lineWidth=1;p.stroke()}
    }
    static func text(_ s:String,_ rect:NSRect,_ size:CGFloat=12,_ color:NSColor=muted,
                     _ weight:NSFont.Weight = .regular,_ align:NSTextAlignment = .left,wrap:Bool=false,mono:Bool=false) {
        let p=NSMutableParagraphStyle();p.alignment=align;p.lineBreakMode=wrap ? .byWordWrapping:.byTruncatingTail
        let f=mono ? NSFont.monospacedDigitSystemFont(ofSize:size,weight:weight):NSFont.systemFont(ofSize:size,weight:weight)
        (s as NSString).draw(in:rect,withAttributes:[.font:f,.foregroundColor:color,.paragraphStyle:p])
    }
    static func line(_ a:NSPoint,_ b:NSPoint,_ color:NSColor,_ width:CGFloat=1,dashed:Bool=false) {
        let p=NSBezierPath();p.move(to:a);p.line(to:b);p.lineWidth=width;p.lineCapStyle = .round
        if dashed {p.setLineDash([3,4],count:2,phase:0)}
        color.setStroke();p.stroke()
    }
    static func dot(_ p:NSPoint,_ radius:CGFloat,_ color:NSColor,ring:Bool=false) {
        let path=NSBezierPath(ovalIn:NSRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2))
        if ring {color.setStroke();path.lineWidth=1.5;path.stroke()}else{color.setFill();path.fill()}
    }
    static func diamond(_ p:NSPoint,_ color:NSColor) {
        let d=NSBezierPath();d.move(to:NSPoint(x:p.x,y:p.y-4));d.line(to:NSPoint(x:p.x+4,y:p.y))
        d.line(to:NSPoint(x:p.x,y:p.y+4));d.line(to:NSPoint(x:p.x-4,y:p.y));d.close()
        card.setFill();d.fill();color.setStroke();d.lineWidth=1.5;d.stroke()
    }
    static func seconds(_ t:Double)->String {String(format:"%.2f",t)}
    static func coordinates(_ p:SIMD3<Float>)->String {
        String(format:"外侧 %+.1f，高度 %+.1f，前方 %+.1f 毫米",Double(p.x)*1000,Double(p.y)*1000,Double(p.z)*1000)
    }
}
private class FFlipped:NSView {override var isFlipped:Bool{true}}
private final class FRoot:FFlipped {
    var arrange:((NSSize)->Void)?
    override var acceptsFirstResponder:Bool{true}
    override var needsPanelToBecomeKey:Bool{true}
    override func mouseDown(with event:NSEvent){
        window?.makeFirstResponder(self)
        if convert(event.locationInWindow,from:nil).y<71 {window?.performDrag(with:event)}
    }
    override func setFrameSize(_ newSize:NSSize){super.setFrameSize(newSize);needsLayout=true}
    override func layout(){super.layout();arrange?(bounds.size)}
    override func draw(_ dirtyRect:NSRect) {
        let path=FI.box(bounds.insetBy(dx:0.5,dy:0.5),18)
        NSGradient(starting:FI.c(0x242A44),ending:FI.base)?.draw(in:path,angle:90)
        FI.edge.setStroke();path.lineWidth=1;path.stroke()
    }
}
private final class FPaint:FFlipped {
    var paint:((NSRect)->Void)?
    override func draw(_ dirtyRect:NSRect){paint?(bounds)}
    func describe(_ value:String){setAccessibilityElement(true);setAccessibilityRole(.staticText);setAccessibilityLabel(value);toolTip=value;needsDisplay=true}
}
private final class FButton:NSButton {
    enum Style {case quiet,segment,primary,close,link}
    let style:Style
    var selected=false {didSet{needsDisplay=true;setAccessibilityValue(selected ? "已选中":"未选中")}}
    private var hovered=false,tracking:NSTrackingArea?
    init(_ title:String,_ style:Style = .quiet) {
        self.style=style;super.init(frame:.zero);self.title=title
        isBordered=false;setButtonType(.momentaryPushIn);focusRingType = .none
        setAccessibilityLabel(title)
    }
    required init?(coder:NSCoder){fatalError("Programmatic view")}
    override var acceptsFirstResponder:Bool{isEnabled}
    override var needsPanelToBecomeKey:Bool{true}
    override var isEnabled:Bool {didSet{needsDisplay=true}}
    override func becomeFirstResponder()->Bool{needsDisplay=true;return super.becomeFirstResponder()}
    override func resignFirstResponder()->Bool{needsDisplay=true;return super.resignFirstResponder()}
    override func updateTrackingAreas(){
        if let tracking {removeTrackingArea(tracking)}
        let area=NSTrackingArea(rect:bounds,options:[.activeAlways,.mouseEnteredAndExited,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area);tracking=area;super.updateTrackingAreas()
    }
    override func mouseEntered(with event:NSEvent){hovered=true;needsDisplay=true}
    override func mouseExited(with event:NSEvent){hovered=false;needsDisplay=true}
    override func accessibilityPerformPress()->Bool{guard isEnabled else{return false};performClick(nil);return true}
    override func draw(_ dirtyRect:NSRect) {
        let bright=isEnabled && (hovered || isHighlighted),focus=window?.isKeyWindow==true && window?.firstResponder===self
        if style == .close {
            if bright || focus {FI.fill(bounds,FI.c(0x35405B),focus ? FI.lilac:nil,7)}
            FI.line(NSPoint(x:bounds.midX-4,y:bounds.midY-4),NSPoint(x:bounds.midX+4,y:bounds.midY+4),FI.muted,1.5)
            FI.line(NSPoint(x:bounds.midX+4,y:bounds.midY-4),NSPoint(x:bounds.midX-4,y:bounds.midY+4),FI.muted,1.5)
            return
        }
        let fg:NSColor,bg:NSColor,edge:NSColor
        if style == .primary {
            bg=isEnabled ? (bright ? FI.c(0xB8F5E9):FI.mint):FI.c(0x26334A)
            fg=isEnabled ? FI.base:FI.dim;edge=bg
        }else{
            bg=selected ? FI.c(0x35435F):FI.c(bright ? 0x303B56:0x202A40)
            fg=isEnabled ? (selected ? FI.mint:(style == .link ? FI.lilac:FI.text)):FI.dim.withAlphaComponent(0.65)
            edge=selected ? FI.c(0x668F99):FI.edge
        }
        if style != .link || bright || focus {FI.fill(bounds,bg,focus ? FI.lilac:edge,8)}
        FI.text(title,NSRect(x:3,y:(bounds.height-17)/2,width:bounds.width-6,height:19),style == .primary ? 13:11.8,fg,.semibold,.center)
    }
}
private final class FPanel:NSPanel {
    var shortcut:((NSEvent)->Bool)?
    override var canBecomeKey:Bool{true}
    override var canBecomeMain:Bool{false}
    override func sendEvent(_ event:NSEvent){if event.type == .keyDown,shortcut?(event)==true{return};super.sendEvent(event)}
}
private struct FHandView {
    let left:Bool,history:[TipForecastFrame],origin:TipForecastFrame?
    var available:Double{history.last?.time ?? -1}
    var name:String{left ? "左手":"右手"}
    var color:NSColor{left ? FI.rose:FI.mint}
    func actual(_ horizon:Int)->SIMD3<Float>? {origin.flatMap{ForesightData.actual($0,horizon,through:available)}}
    func error(_ horizon:Int)->Double? {origin.flatMap{ForesightData.errorMM($0,horizon,through:available)}}
}

/// A native, nonactivating, display-only room. Feed the host's full immutable
/// history on the main thread at no more than 10 Hz. No devices or predictors.
final class ForesightRoom:NSObject,NSWindowDelegate {
    var onTry:(()->Void)?
    var onClose:(()->Void)?
    var visible:Bool{panel?.isVisible==true}
    var reviewView:NSView{root}
    private var panel:FPanel?
    private let root=FRoot(frame:NSRect(x:0,y:0,width:420,height:676))
    private let scroll=NSScrollView(),document=FFlipped()
    private let header=FPaint(),intro=FPaint(),plot=FPaint(),legend=FPaint(),verification=FPaint(),timeLabel=FPaint(),footer=FPaint()
    private let close=FButton("关闭",.close),tryButton=FButton("试一段",.primary)
    private let right=FButton("右手",.segment),left=FButton("左手",.segment),both=FButton("双手",.segment)
    private let short=FButton("100 毫秒",.segment),long=FButton("200 毫秒",.segment)
    private let followButton=FButton("停帧核对"),inspectButton=FButton("看这一笔",.link)
    private let slider=NSSlider(value:0,minValue:0,maxValue:1,target:nil,action:nil)
    private var state=ForesightState(),side=2,horizon=200,following=true,cursor:Double?
    private var initialized=false,wasReset=false,lastLayoutSize=NSSize.zero
    private var pending:ForesightState?,paintWork:DispatchWorkItem?,lastPaint = -Double.infinity
    private var displayed=[FHandView](),checked=[FHandView]()

    override init() {
        super.init()
        root.appearance=NSAppearance(named:.darkAqua);root.arrange={[weak self] in self?.arrange($0)}
        root.setAccessibilityRole(.group);root.setAccessibilityLabel("星芽的指尖预判")
        scroll.drawsBackground=false;scroll.borderType = .noBorder;scroll.hasVerticalScroller=true
        scroll.scrollerStyle = .overlay;scroll.autohidesScrollers=true;scroll.horizontalScrollElasticity = .none
        scroll.documentView=document
        for view in [header,scroll,close,tryButton,footer] {root.addSubview(view)}
        for view in [intro,right,left,both,short,long,plot,legend,verification,timeLabel,followButton,inspectButton,slider] {document.addSubview(view)}
        func bind(_ b:FButton,_ id:String,_ action:Selector,_ hint:String) {
            b.identifier=NSUserInterfaceItemIdentifier(id);b.target=self;b.action=action;b.toolTip=hint;b.setAccessibilityHelp(hint)
        }
        bind(close,"foresight-close",#selector(closePressed),"关闭指尖预判面板。Escape。")
        bind(tryButton,"foresight-try",#selector(tryPressed),"请星芽试一段动作；由宿主决定如何开始。")
        for (b,tag) in [(right,0),(left,1),(both,2)] {b.tag=tag;bind(b,"foresight-hand-\(tag)",#selector(handPressed(_:)),"查看\(b.title)自己的指尖；左右均使用各自肩坐标。")}
        for (b,tag) in [(short,100),(long,200)] {b.tag=tag;bind(b,"foresight-horizon-\(tag)",#selector(horizonPressed(_:)),"选择向前 \(tag) 毫秒的已记录预测。快捷键 \(tag==100 ? "1":"2")。")}
        bind(followButton,"foresight-follow",#selector(followPressed),"停帧查看已记录的预测和到期实测；继续时跟随当前动作。空格。")
        bind(inspectButton,"foresight-inspect",#selector(inspectPressed),"把图停在下方已核对的预测起点。")
        slider.identifier=NSUserInterfaceItemIdentifier("foresight-time");slider.target=self;slider.action=#selector(scrubbed)
        slider.isContinuous=true;slider.controlSize = .small;slider.focusRingType = .default
        slider.setAccessibilityLabel("预测起点时间轴");slider.setAccessibilityHelp("左右方向键逐帧回看。拖动选择当时的预测，不重新计算预测。")
        for (v,id) in [(header,"foresight-header"),(intro,"foresight-intro"),(plot,"foresight-plot"),(legend,"foresight-legend"),(verification,"foresight-verification"),(timeLabel,"foresight-time-label"),(footer,"foresight-footer")] {v.identifier=NSUserInterfaceItemIdentifier(id)}
        header.paint={[weak self] in self?.drawHeader($0)};intro.paint={[weak self] in self?.drawIntro($0)}
        plot.paint={[weak self] in self?.drawPlot($0)};legend.paint={[weak self] in self?.drawLegend($0)}
        verification.paint={[weak self] in self?.drawVerification($0)};timeLabel.paint={[weak self] in self?.drawTime($0)}
        footer.paint={[weak self] in self?.drawFooter($0)}
        let keyViews:[NSView]=[close,right,left,both,short,long,followButton,slider,inspectButton,tryButton]
        for i in keyViews.indices {keyViews[i].nextKeyView=keyViews[(i+1)%keyViews.count]}
        refresh();arrange(root.bounds.size)
    }
    deinit {paintWork?.cancel()}

    private var latest:Double {max(state.left.last?.time ?? 0,state.right.last?.time ?? 0)}
    private var earliest:Double {min(state.left.first?.time ?? .infinity,state.right.first?.time ?? .infinity)}
    private var hasData:Bool{!state.left.isEmpty || !state.right.isEmpty}
    private var selectedTime:Double{following ? latest:(cursor ?? latest)}
    private var chosen:[(Bool,[TipForecastFrame])] {
        if side==0{return [(false,state.right)]};if side==1{return [(true,state.left)]}
        return [(false,state.right),(true,state.left)]
    }
    private var latestCheckedTime:Double? {chosen.compactMap{ForesightData.latestChecked($0.1,horizon)?.time}.min()}
    private var phase:String {
        if !hasData{return wasReset ? "已重置":"尚无记录"}
        return state.live ? "演出中":"动作已结束"
    }
    func update(_ s:ForesightState) {
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.update(s)};return}
        let now=ProcessInfo.processInfo.systemUptime
        let changed = !initialized || s.id != state.id || s.live != state.live
        if changed || now-lastPaint>=0.1 {paintWork?.cancel();paintWork=nil;pending=nil;accept(s);return}
        pending=s
        if paintWork==nil {
            let work=DispatchWorkItem{[weak self] in
                guard let self else{return};self.paintWork=nil
                if let next=self.pending {self.pending=nil;self.accept(next)}
            }
            paintWork=work;DispatchQueue.main.asyncAfter(deadline:.now()+max(0,0.1-(now-lastPaint)),execute:work)
        }
    }
    private func accept(_ incoming:ForesightState) {
        let changed = !initialized || incoming.id != state.id,ended=state.live && !incoming.live
        let oldInitialized=initialized
        state=ForesightState(id:incoming.id,live:incoming.live,left:ForesightData.clean(incoming.left),right:ForesightData.clean(incoming.right))
        initialized=true;lastPaint=ProcessInfo.processInfo.systemUptime
        if changed {
            wasReset=oldInitialized && !hasData;following=true;cursor=nil
            side=state.left.isEmpty ? 0:state.right.isEmpty ? 1:2
            scroll.contentView.scroll(to:.zero);scroll.reflectScrolledClipView(scroll.contentView)
        }
        if hasData {wasReset=false}
        if side==2 && (state.left.isEmpty || state.right.isEmpty) {side=state.left.isEmpty ? 0:1}
        if side==0 && state.right.isEmpty && !state.left.isEmpty {side=1}
        if side==1 && state.left.isEmpty && !state.right.isEmpty {side=0}
        if (changed || ended) && !state.live,let time=latestCheckedTime {following=false;cursor=time}
        if let cursor,hasData {self.cursor=min(latest,max(earliest,cursor))}
        refresh()
    }
    private func refresh() {
        displayed=chosen.map{FHandView(left:$0.0,history:$0.1,origin:ForesightData.frame($0.1,at:selectedTime))}
        checked=following ? chosen.map{FHandView(left:$0.0,history:$0.1,origin:ForesightData.latestChecked($0.1,horizon))}:displayed
        right.selected=side==0;left.selected=side==1;both.selected=side==2
        right.isEnabled = !state.right.isEmpty;left.isEnabled = !state.left.isEmpty;both.isEnabled = !state.right.isEmpty && !state.left.isEmpty
        short.selected=horizon==100;long.selected=horizon==200
        tryButton.isEnabled = !state.live
        followButton.title=following ? "停帧核对":"继续跟随";followButton.setAccessibilityLabel(followButton.title)
        followButton.isEnabled=hasData
        inspectButton.isHidden = !following || latestCheckedTime==nil
        slider.isEnabled=hasData && latest>earliest
        slider.minValue=hasData ? earliest:0;slider.maxValue=hasData ? max(earliest+0.0001,latest):1
        slider.doubleValue=selectedTime
        slider.setAccessibilityValueDescription(hasData ? "预测起点 \(FI.seconds(selectedTime)) 秒":"尚无记录")
        header.describe("下一瞬间。星芽的指尖预判。\(phase)。\(side==2 ? "双手":side==0 ? "右手":"左手")。")
        intro.describe("先预测，到时再核对。实线只到预测起点；虚线连接当时给定的预测端点。")
        legend.describe("实线是过去观测，虚线和菱形是当时预测，白色圆环是到期后实测。")
        timeLabel.describe(hasData ? "\(following ? "跟随现在":"停帧回看")，预测起点 \(FI.seconds(selectedTime)) 秒。时间轴只选择已有骨架时刻。":"尚无可回看的动作。")
        plot.describe(displayed.map{description($0)}.joined(separator:"。"))
        verification.describe(checked.map{errorDescription($0)}.joined(separator:"。"))
        footer.describe(state.live ? "演出还在继续。可以停帧核对，也可继续跟随。":"说「自己编一段舞」，或点「试一段」，开始一次新的观察。")
        arrange(root.bounds.size)
    }
    private func description(_ hand:FHandView)->String {
        guard let f=hand.origin else{return "\(hand.name)尚无指尖记录"}
        var text="\(hand.name)，各自肩坐标，外侧为x正向，上为y正向，前为z正向。预测起点 \(FI.seconds(f.time)) 秒。观测位置：\(FI.coordinates(f.position))。"
        if let g=ForesightData.guess(f,horizon) {text += "向前\(horizon)毫秒的预测：\(FI.coordinates(g))。"}
        else{text += "这一刻没有预测。"}
        if let actual=hand.actual(horizon) {text += "在\(FI.seconds(f.time+Double(horizon)/1000))秒到期的实测：\(FI.coordinates(actual))。"}
        text += errorDescription(hand)
        return text
    }
    private func errorDescription(_ hand:FHandView)->String {
        guard let f=hand.origin else{return "\(hand.name)：还没有到期的核对记录"}
        if let error=hand.error(horizon) {return String(format:"%@：在 %.2f 秒作出的预测，%.2f 秒核对，三维位置误差 %.2f 毫米。",hand.name,f.time,f.time+Double(horizon)/1000,error)}
        if ForesightData.guess(f,horizon)==nil{return "\(hand.name)：这一刻没有可核对的预测"}
        if hand.available+1e-8 < f.time+Double(horizon)/1000 {return "\(hand.name)：\(state.live ? "等待到期实测":"动作结尾尚未到期")，不显示误差"}
        return "\(hand.name)：缺少这笔预测的到期记录，不显示误差"
    }

    private func arrange(_ size:NSSize) {
        lastLayoutSize=size
        let margin:CGFloat=size.width<360 ? 12:16,w=max(220,size.width-2*margin)
        header.frame=NSRect(x:margin,y:14,width:w-36,height:55)
        close.frame=NSRect(x:size.width-margin-27,y:15,width:27,height:27)
        let footerY=max(120,size.height-55)
        tryButton.frame=NSRect(x:margin,y:footerY,width:86,height:35)
        footer.frame=NSRect(x:margin+98,y:footerY-1,width:w-98,height:40)
        scroll.frame=NSRect(x:margin,y:77,width:w,height:max(45,footerY-88))
        let contentW=w-8,wide=contentW>=350
        var y:CGFloat=0
        intro.frame=NSRect(x:0,y:y,width:contentW,height:39);y+=47
        let handW:CGFloat=wide ? 170:contentW
        let third=(handW-6)/3
        for (i,b) in [right,left,both].enumerated(){b.frame=NSRect(x:CGFloat(i)*(third+3),y:y,width:third,height:29)}
        let horizonX:CGFloat=wide ? handW+10:0,horizonY:CGFloat=wide ? y:y+36
        let horizonW:CGFloat=wide ? contentW-horizonX:contentW
        short.frame=NSRect(x:horizonX,y:horizonY,width:(horizonW-4)/2,height:29)
        long.frame=NSRect(x:short.frame.maxX+4,y:horizonY,width:(horizonW-4)/2,height:29)
        y=horizonY+42
        let plotH:CGFloat=wide ? 224:212
        plot.frame=NSRect(x:0,y:y,width:contentW,height:plotH);y+=plotH+7
        legend.frame=NSRect(x:2,y:y,width:contentW-4,height:21);y+=29
        verification.frame=NSRect(x:0,y:y,width:contentW,height:92)
        inspectButton.frame=NSRect(x:contentW-80,y:y+6,width:74,height:23);y+=104
        timeLabel.frame=NSRect(x:1,y:y,width:contentW-110,height:37)
        followButton.frame=NSRect(x:contentW-105,y:y+1,width:105,height:28);y+=40
        slider.frame=NSRect(x:1,y:y,width:contentW-2,height:22);y+=32
        document.frame=NSRect(x:0,y:0,width:contentW,height:max(y,scroll.contentSize.height))
        for view in [root,header,intro,plot,legend,verification,timeLabel,footer] {view.needsDisplay=true}
    }
    private func drawHeader(_ r:NSRect) {
        FI.text("下一瞬间",NSRect(x:0,y:0,width:r.width,height:28),22,FI.text,.semibold)
        FI.text("星芽的指尖预判",NSRect(x:1,y:31,width:124,height:17),11.7,FI.muted)
        let badge=NSRect(x:131,y:30,width:max(65,r.width-131),height:20)
        let color=state.live ? FI.mint:FI.lilac
        let pulse:CGFloat=state.live ? 0.72+0.18*CGFloat(sin(latest*2.5)):0.8
        FI.dot(NSPoint(x:badge.minX+4,y:badge.midY-1),2.5,color.withAlphaComponent(pulse))
        FI.text(phase,NSRect(x:badge.minX+12,y:badge.minY,width:badge.width-12,height:18),10.7,color)
    }
    private func drawIntro(_ r:NSRect) {
        FI.text("先预测，到时再核对",NSRect(x:0,y:0,width:r.width,height:20),13.3,FI.text,.medium)
        FI.text("先看走过的路，再等下一刻的指尖。",NSRect(x:0,y:22,width:r.width,height:17),11.3,FI.muted)
    }
    private func drawFooter(_ r:NSRect) {
        FI.text(state.live ? "演出还在继续":"说「自己编一段舞」",NSRect(x:0,y:0,width:r.width,height:19),11.7,FI.text,.medium)
        FI.text(state.live ? "停帧后也会等待到期核对":"或点左边，开始新的观察",NSRect(x:0,y:21,width:r.width,height:17),10.8,FI.dim)
    }
    private func drawLegend(_ r:NSRect) {
        let step=r.width/3
        for (i,text) in ["过去观测","当时预测","到期实测"].enumerated() {
            let x=CGFloat(i)*step
            if i==0 {FI.line(NSPoint(x:x,y:8),NSPoint(x:x+13,y:8),FI.mint,1.7)}
            if i==1 {FI.line(NSPoint(x:x,y:8),NSPoint(x:x+13,y:8),FI.lilac,1.5,dashed:true)}
            if i==2 {FI.dot(NSPoint(x:x+6,y:8),3.2,FI.text,ring:true)}
            FI.text(text,NSRect(x:x+18,y:0,width:step-18,height:18),10.2,FI.muted)
        }
    }
    private func drawTime(_ r:NSRect) {
        FI.text(hasData ? (following ? "跟随现在":"停帧回看")+"  "+FI.seconds(selectedTime)+" 秒":"尚无可回看的动作",NSRect(x:0,y:0,width:r.width,height:18),11.6,FI.text,.medium,mono:true)
        FI.text(hasData ? "拖动时间轴，选择预测起点":"动作记录会出现在这里",NSRect(x:0,y:21,width:r.width,height:15),10.3,FI.dim)
    }
    private func drawVerification(_ r:NSRect) {
        FI.fill(r,FI.card,FI.edge,12)
        FI.text(following ? "上一笔已核对":"这一笔的核对",NSRect(x:12,y:9,width:r.width-96,height:18),11.2,FI.muted,.medium)
        if checked.isEmpty || checked.allSatisfy({$0.origin==nil}) {
            FI.text("还没有到期的结果",NSRect(x:12,y:37,width:r.width-24,height:24),16,FI.text,.medium)
            FI.text("有对应的实测，才显示误差。",NSRect(x:12,y:66,width:r.width-24,height:16),10.5,FI.dim)
            return
        }
        let width=(r.width-24)/CGFloat(checked.count)
        for (i,hand) in checked.enumerated() {
            let x=12+CGFloat(i)*width
            FI.text(hand.name,NSRect(x:x,y:31,width:36,height:18),11,hand.color,.medium)
            if let error=hand.error(horizon),let f=hand.origin {
                FI.text(String(format:"%.1f",error),NSRect(x:x+37,y:28,width:width-72,height:27),21,FI.text,.medium,mono:true)
                FI.text("毫米",NSRect(x:x+width-34,y:37,width:32,height:17),10.6,FI.muted)
                FI.text(FI.seconds(f.time)+" → "+FI.seconds(f.time+Double(horizon)/1000)+" 秒",NSRect(x:x,y:64,width:width-6,height:16),10.2,FI.dim,mono:true)
            }else{
                let message:String
                if hand.origin.flatMap({ForesightData.guess($0,horizon)})==nil {message="没有可核对预判"}
                else if let f=hand.origin,hand.available<f.time+Double(horizon)/1000 {message=state.live ? "等待到期":"结尾未到期"}
                else{message="到期记录缺失"}
                FI.text("—",NSRect(x:x+40,y:29,width:width-44,height:25),20,FI.dim)
                FI.text(message,NSRect(x:x,y:64,width:width-5,height:16),10.2,FI.dim)
            }
        }
    }

    private func drawPlot(_ r:NSRect) {
        FI.fill(r,FI.c(0x141E32),FI.edge,13)
        if !hasData {
            let center=NSPoint(x:r.midX,y:r.midY-6)
            for radius:CGFloat in [21,39,58] {FI.dot(center,radius,FI.c(0x526381,0.18),ring:true)}
            FI.dot(center,4,FI.lilac.withAlphaComponent(0.7))
            FI.text(wasReset ? "从新的这一刻开始":"等一次真实的动作",NSRect(x:12,y:r.midY+66,width:r.width-24,height:23),14,FI.text,.medium,.center)
            FI.text("还没有曲线，也没有误差。",NSRect(x:12,y:r.midY+91,width:r.width-24,height:18),11,FI.dim,.regular,.center)
            return
        }
        FI.text("肩坐标 · 立体投影",NSRect(x:12,y:9,width:r.width-104,height:17),10.5,FI.dim)
        FI.text("过去最多 2 秒",NSRect(x:r.width-91,y:9,width:79,height:17),10.2,FI.dim,.regular,.right)
        let count=max(1,displayed.count),gap:CGFloat=12,slotW=(r.width-24-gap*CGFloat(count-1))/CGFloat(count)
        struct Plan {let hand:FHandView,history:[TipForecastFrame],points:[SIMD2<Float>],lo:SIMD2<Float>,hi:SIMD2<Float>}
        func project(_ p:SIMD3<Float>,left:Bool)->SIMD2<Float> {SIMD2((left ? 1:-1)*p.x+0.42*p.z,-p.y+0.20*p.z)}
        var plans=[Plan](),span=SIMD2<Float>(repeating:0.14)
        for hand in displayed {
            guard let f=hand.origin else{continue}
            let recent=hand.history.filter{$0.time<=f.time+1e-9 && $0.time>=f.time-2}
            let stride=max(1,Int(ceil(Double(recent.count)/150)))
            var history=recent.enumerated().filter{$0.offset%stride==0}.map{$0.element}
            if let last=recent.last,history.last?.time != last.time {history.append(last)}
            var positions=history.map{project($0.position,left:hand.left)}
            if let g=f.guess100 {positions.append(project(g,left:hand.left))}
            if horizon==200,let g=f.guess200 {positions.append(project(g,left:hand.left))}
            if let actual=hand.actual(horizon) {positions.append(project(actual,left:hand.left))}
            var lo=positions.first ?? .zero,hi=lo
            // Bounds use only observations through this origin, never future positions.
            for old in hand.history where old.time<=f.time+1e-9 {
                let p=project(old.position,left:hand.left);lo=simd_min(lo,p);hi=simd_max(hi,p)
            }
            for p in positions {lo=simd_min(lo,p);hi=simd_max(hi,p)}
            span=simd_max(span,(hi-lo)*1.20)
            plans.append(Plan(hand:hand,history:history,points:positions,lo:lo,hi:hi))
        }
        let areaH=max(60,r.height-79)
        let scale=min((slotW-18)/CGFloat(span.x),areaH/CGFloat(span.y))
        for (index,plan) in plans.enumerated() {
            let hand=plan.hand,slot=NSRect(x:12+CGFloat(index)*(slotW+gap),y:33,width:slotW,height:r.height-42)
            if index>0 {FI.line(NSPoint(x:slot.minX-gap/2,y:37),NSPoint(x:slot.minX-gap/2,y:r.height-13),FI.edge.withAlphaComponent(0.6))}
            FI.text(hand.name,NSRect(x:slot.minX,y:slot.minY,width:slotW,height:17),11.7,hand.color,.semibold)
            if let f=hand.origin {FI.text(FI.seconds(f.time)+" 秒",NSRect(x:slot.maxX-60,y:slot.minY+1,width:60,height:16),9.6,FI.dim,.regular,.right,mono:true)}
            let center=(plan.lo+plan.hi)/2
            let chart=NSRect(x:slot.minX+3,y:slot.minY+23,width:slotW-6,height:areaH-12)
            func point(_ p:SIMD3<Float>)->NSPoint {
                let v=project(p,left:hand.left)-center
                return NSPoint(x:chart.midX+CGFloat(v.x)*scale,y:chart.midY+CGFloat(v.y)*scale)
            }
            NSGraphicsContext.saveGraphicsState();NSBezierPath(rect:chart.insetBy(dx:-4,dy:-4)).addClip()
            // Quiet reference grid, shared metric scale for both anatomical hands.
            for u:CGFloat in [0.25,0.5,0.75] {
                FI.line(NSPoint(x:chart.minX+chart.width*u,y:chart.minY),NSPoint(x:chart.minX+chart.width*u,y:chart.maxY),FI.c(0x39445C,0.25))
                FI.line(NSPoint(x:chart.minX,y:chart.minY+chart.height*u),NSPoint(x:chart.maxX,y:chart.minY+chart.height*u),FI.c(0x39445C,0.25))
            }
            if plan.history.count>1 {
                for i in 1..<plan.history.count {
                    let alpha=0.22+0.68*CGFloat(i)/CGFloat(plan.history.count)
                    FI.line(point(plan.history[i-1].position),point(plan.history[i].position),hand.color.withAlphaComponent(alpha),1.8)
                }
            }
            if let f=hand.origin {
                let p=point(f.position)
                FI.dot(p,8,hand.color.withAlphaComponent(0.10));FI.dot(p,3.6,hand.color)
                var start=p
                if let g100=f.guess100 {
                    let q=point(g100);FI.line(start,q,FI.lilac,1.7,dashed:true)
                    if horizon==100 {FI.diamond(q,FI.lilac)}else{FI.dot(q,2,FI.lilac.withAlphaComponent(0.65))};start=q
                }
                if horizon==200,let g200=f.guess200 {let q=point(g200);FI.line(start,q,FI.lilac,1.7,dashed:true);FI.diamond(q,FI.lilac)}
                if let actual=hand.actual(horizon),let guess=ForesightData.guess(f,horizon) {
                    let target=point(actual);FI.line(point(guess),target,FI.rose.withAlphaComponent(0.85),1)
                    FI.dot(target,4.7,FI.text,ring:true);FI.dot(target,1.8,FI.text)
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            let bar=min(28,scale*0.02),base=NSPoint(x:slot.minX+3,y:r.height-19)
            FI.line(base,NSPoint(x:base.x+bar,y:base.y),FI.dim,1)
            FI.text(String(format:"%.0f mm",Double(bar/scale)*1000),NSRect(x:base.x+bar+4,y:base.y-7,width:47,height:15),9.2,FI.dim,mono:true)
            if let f=hand.origin {
                let label=hand.actual(horizon) != nil ? "已到期":ForesightData.guess(f,horizon)==nil ? "尚无预判":"待核对"
                FI.text(label,NSRect(x:slot.maxX-48,y:r.height-27,width:48,height:16),9.8,hand.actual(horizon) != nil ? FI.text:FI.lilac,.regular,.right)
            }
        }
    }

    @objc private func handPressed(_ sender:NSButton){side=sender.tag;refresh()}
    @objc private func horizonPressed(_ sender:NSButton){horizon=sender.tag;refresh()}
    @objc private func followPressed(){
        guard hasData else{return}
        if following {following=false;cursor=latestCheckedTime ?? latest}else{following=true;cursor=nil}
        refresh()
    }
    @objc private func inspectPressed(){guard let time=latestCheckedTime else{return};following=false;cursor=time;refresh()}
    @objc private func scrubbed(){
        guard hasData else{return}
        let reference=chosen.max{($0.1.last?.time ?? -1)<($1.1.last?.time ?? -1)}?.1 ?? []
        following=false;cursor=ForesightData.frame(reference,at:slider.doubleValue)?.time ?? earliest;refresh()
    }
    @objc private func tryPressed(){guard !state.live else{return};onTry?()}
    @objc private func closePressed(){hide()}
    private func step(_ direction:Int) {
        let frames=chosen.flatMap{$0.1.map{$0.time}}.sorted()
        guard !frames.isEmpty else{return}
        let current=selectedTime
        cursor=direction<0 ? (frames.last{$0<current-1e-7} ?? frames[0]):(frames.first{$0>current+1e-7} ?? frames.last!)
        following=false;refresh()
    }
    private func shortcut(_ event:NSEvent)->Bool {
        if event.keyCode==53 {hide();return true}
        if event.keyCode==123 {step(-1);return true};if event.keyCode==124 {step(1);return true}
        if event.charactersIgnoringModifiers=="1" {horizon=100;refresh();return true}
        if event.charactersIgnoringModifiers=="2" {horizon=200;refresh();return true}
        if event.charactersIgnoringModifiers==" ",!(panel?.firstResponder is NSButton) {followPressed();return true}
        return false
    }
    static func placement(near anchor:NSRect,in area:NSRect)->NSRect {
        let width=min(420,max(1,area.width)),height=min(676,max(1,area.height))
        let right=area.maxX-anchor.maxX-12,left=anchor.minX-area.minX-12
        let x=right>=width || right>=left ? anchor.maxX+12:anchor.minX-width-12
        return NSRect(x:max(area.minX,min(x,area.maxX-width)),y:max(area.minY,min(anchor.midY-height/2,area.maxY-height)),width:width,height:height)
    }
    func show(near anchor:NSRect) {
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.show(near:anchor)};return}
        if panel==nil {
            let window=FPanel(contentRect:root.frame,styleMask:[.borderless,.resizable,.nonactivatingPanel],backing:.buffered,defer:false)
            window.contentView=root;window.isOpaque=false;window.backgroundColor = .clear;window.hasShadow=true
            window.level = .floating;window.hidesOnDeactivate=false;window.isFloatingPanel=true;window.becomesKeyOnlyIfNeeded=true
            window.isMovableByWindowBackground=true;window.isReleasedWhenClosed=false
            window.minSize=NSSize(width:300,height:390);window.maxSize=NSSize(width:470,height:1000)
            window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary];window.delegate=self
            window.title="星芽的指尖预判";window.shortcut={[weak self] in self?.shortcut($0) ?? false};panel=window
        }
        if let area=(NSScreen.screens.first{$0.frame.contains(NSPoint(x:anchor.midX,y:anchor.midY))} ?? NSScreen.main)?.visibleFrame {
            panel?.setFrame(Self.placement(near:anchor,in:area),display:false)
        }
        root.layoutSubtreeIfNeeded();panel?.orderFront(nil)
        // Deliberately no activate(), makeKeyAndOrderFront(), or global key monitor.
    }
    func hide() {
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.hide()};return}
        let wasVisible=visible;panel?.orderOut(nil);paintWork?.cancel();paintWork=nil
        if let pending {self.pending=nil;accept(pending)}
        if wasVisible {onClose?()}
    }
    func windowShouldClose(_ sender:NSWindow)->Bool{hide();return false}
}
