import Foundation
import AppKit

// MARK: - Host interface

enum StarRoomPhase: Equatable {
    case idle, training, exploring, aiming, adapting, success, stopped, failed
}
enum StarRoomAction: Equatable {
    case start, stop, changeWind, choose(SIMD2<Double>), clear
    case inertia(Bool)
}
struct StarRoomState {
    var phase: StarRoomPhase = .idle
    var star = SIMD2<Double>.zero
    var target = SIMD2<Double>(0.46,0.36)
    var predicted: SIMD2<Double>?
    var history: [SIMD2<Double>] = []
    var attempts = 0
    var examples = 0
    var error: Double?
    var notice = ""
    var inertia = false
}

private extension StarRoomPhase {
    var roomRunning: Bool {
        switch self {
        case .training,.exploring,.aiming,.adapting:return true
        default:return false
        }
    }
    var roomTitle: String {
        switch self {
        case .idle:return "待开始"
        case .training:return "试动学习"
        case .exploring:return "探索中"
        case .aiming:return "送星中"
        case .adapting:return "重新试探"
        case .success:return "已抵达"
        case .stopped:return "已停下"
        case .failed:return "未抵达"
        }
    }
    var roomTint: NSColor {
        switch self {
        case .training,.exploring:return StarRoomInk.lavender
        case .aiming,.success:return StarRoomInk.mint
        case .adapting:return StarRoomInk.gold
        case .failed:return StarRoomInk.pink
        default:return StarRoomInk.muted
        }
    }
    var roomNotice: String {
        switch self {
        case .idle:return "点选星图里的目的地，再点「开始送星星」。"
        case .training:return "星芽正在试动手指，学习手势怎样改变星点的位置。"
        case .exploring:return "星芽在尝试不同手势，比较预测与实测。"
        case .aiming:return "星芽正在根据经验尝试将星点送向目标星环。"
        case .adapting:return "星风已经改变，星芽正借助新的误差反馈重新试探。"
        case .success:return "星点到达了目的地。可以换一个星环，再试一次。"
        case .stopped:return "已停下。可以继续这一轮，或另选目的地。"
        case .failed:return "这次没有抵达目的地。可以继续尝试或更换目标。"
        }
    }
}

// MARK: - Native visual palette

private enum StarRoomInk {
    static func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed:CGFloat((hex>>16)&255)/255,
                green:CGFloat((hex>>8)&255)/255,
                blue:CGFloat(hex&255)/255,alpha:alpha)
    }
    static let background=color(0x101426)
    static let text=color(0xF1F2FF)
    static let muted=color(0xABB7D2)
    static let dim=color(0x8291B1)
    static let mint=color(0x88E9DA)
    static let lavender=color(0xC1B4FA)
    static let pink=color(0xF2A6CB)
    static let gold=color(0xFFD699)
    static let edge=color(0x34405B)

    static func round(_ rect:NSRect,_ radius:CGFloat=12)->NSBezierPath {
        NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius)
    }
    static func card(_ rect:NSRect,radius:CGFloat=14) {
        let shape=round(rect.insetBy(dx:0.6,dy:0.6),radius)
        NSGradient(starting:color(0x20263C),ending:color(0x171D32))?.draw(in:shape,angle:90)
        edge.setStroke();shape.lineWidth=1;shape.stroke()
    }
    static func string(_ text:String,_ rect:NSRect,size:CGFloat,ink:NSColor,
                       weight:NSFont.Weight = .regular,align:NSTextAlignment = .left,
                       mono:Bool=false,wrap:Bool=false) {
        let para=NSMutableParagraphStyle()
        para.alignment=align;para.lineBreakMode=wrap ? .byWordWrapping:.byTruncatingTail
        let font=mono ? NSFont.monospacedDigitSystemFont(ofSize:size,weight:weight):
            NSFont.systemFont(ofSize:size,weight:weight)
        (text as NSString).draw(in:rect,withAttributes:[
            .font:font,.foregroundColor:ink,.paragraphStyle:para
        ])
    }
    static func fit(_ text:String,width:CGFloat,height:CGFloat,size:CGFloat,
                    weight:NSFont.Weight)->String {
        let font=NSFont.systemFont(ofSize:size,weight:weight)
        let paragraph=NSMutableParagraphStyle();paragraph.lineBreakMode = .byWordWrapping
        let attrs:[NSAttributedString.Key:Any]=[.font:font,.paragraphStyle:paragraph]
        func fits(_ value:String)->Bool {
            (value as NSString).boundingRect(with:NSSize(width:width,height:10_000),
                options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attrs).height<=height+0.5
        }
        if fits(text) {return text}
        let chars=Array(text.prefix(400))
        var low=0,high=chars.count
        while low<high {
            let mid=(low+high+1)/2
            if fits(String(chars.prefix(mid))+"…"){low=mid}else{high=mid-1}
        }
        return String(chars.prefix(low))+"…"
    }
    static func line(_ a:NSPoint,_ b:NSPoint,color:NSColor,width:CGFloat=1,dash:[CGFloat]?=nil) {
        let p=NSBezierPath()
        p.move(to:a);p.line(to:b);p.lineCapStyle = .round;p.lineWidth=width
        if let dash {p.setLineDash(dash,count:dash.count,phase:0)}
        color.setStroke();p.stroke()
    }
    static func circle(_ p:NSPoint,radius:CGFloat,fill:NSColor?=nil,stroke:NSColor?=nil,
                       width:CGFloat=1,dash:[CGFloat]?=nil) {
        let ring=NSBezierPath(ovalIn:NSRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2))
        if let fill {fill.setFill();ring.fill()}
        if let stroke {
            ring.lineWidth=width
            if let dash {ring.setLineDash(dash,count:dash.count,phase:0)}
            stroke.setStroke();ring.stroke()
        }
    }
    static func sparkle(_ p:NSPoint,radius:CGFloat,color:NSColor) {
        let path=NSBezierPath()
        for i in 0..<8 {
            let a=CGFloat(i)*CGFloat.pi/4-CGFloat.pi/2
            let r=i%2==0 ? radius:radius*0.33
            let point=NSPoint(x:p.x+cos(a)*r,y:p.y+sin(a)*r)
            if i==0{path.move(to:point)}else{path.line(to:point)}
        }
        path.close();color.setFill();path.fill()
    }
}

private final class StarRoomRoot: NSView {
    var onLayout: ((NSSize)->Void)?
    override var isFlipped: Bool {true}
    override func setFrameSize(_ newSize:NSSize) {
        super.setFrameSize(newSize);needsLayout=true
    }
    override func layout() {
        super.layout();onLayout?(bounds.size)
    }
    override func draw(_ dirtyRect:NSRect) {
        NSGradient(starting:StarRoomInk.color(0x1A2036),ending:StarRoomInk.background)?
            .draw(in:bounds,angle:90)
    }
}

private final class StarRoomButton: NSButton {
    enum Tone {case quiet,primary,wind,danger,confirm,mode}
    var tone:Tone = .quiet {didSet{if tone != oldValue{needsDisplay=true}}}
    let symbol:String?
    var small=false
    private var hover=false
    private var tracking:NSTrackingArea?

    init(_ title:String, symbol:String?=nil, tone:Tone = .quiet) {
        self.symbol=symbol;self.tone=tone
        super.init(frame:.zero)
        self.title=title
        isBordered=false;setButtonType(.momentaryPushIn)
        focusRingType = .none
        setAccessibilityLabel(title)
    }
    required init?(coder:NSCoder){fatalError("StarRoom is programmatic")}
    override var acceptsFirstResponder:Bool {isEnabled}
    override func accessibilityValue()->Any? {
        if tone == .mode {return NSNumber(value:state == .on ? 1:0)}
        return super.accessibilityValue()
    }
    override func accessibilityPerformPress()->Bool {
        guard tone == .mode else{return super.accessibilityPerformPress()}
        guard isEnabled else{return false}
        performClick(nil)
        return true
    }
    override func becomeFirstResponder()->Bool {
        let ok=super.becomeFirstResponder();needsDisplay=true;return ok
    }
    override func resignFirstResponder()->Bool {
        let ok=super.resignFirstResponder();needsDisplay=true;return ok
    }
    override func updateTrackingAreas() {
        if let tracking{removeTrackingArea(tracking)}
        let area=NSTrackingArea(rect:bounds,options:[.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],
                                owner:self,userInfo:nil)
        addTrackingArea(area);tracking=area;super.updateTrackingAreas()
    }
    override func mouseEntered(with event:NSEvent){hover=true;needsDisplay=true}
    override func mouseExited(with event:NSEvent){hover=false;needsDisplay=true}
    override func resetCursorRects(){if isEnabled{addCursorRect(bounds,cursor:.pointingHand)}}
    override func draw(_ dirtyRect:NSRect){
        let lit=isEnabled && (hover || isHighlighted)
        let selected=tone == .mode && state == .on
        let bg:NSColor,fg:NSColor,edge:NSColor
        if !isEnabled {
            bg=StarRoomInk.color(selected ? 0x292943:0x1C2336)
            fg=StarRoomInk.color(selected ? 0xB0A3E2:0x77839C)
            edge=StarRoomInk.color(selected ? 0x6B6194:0x303950)
        }else{
            switch tone {
            case .quiet:
                bg=StarRoomInk.color(lit ? 0x303C55:0x222A42)
                fg=StarRoomInk.text;edge=StarRoomInk.color(lit ? 0x687CA2:0x414D6B)
            case .primary:
                bg=StarRoomInk.color(lit ? 0xB7F7E9:0x88E9DA)
                fg=StarRoomInk.color(0x112D35);edge=bg
            case .wind:
                bg=StarRoomInk.color(lit ? 0x494064:0x322F50)
                fg=StarRoomInk.lavender;edge=StarRoomInk.color(lit ? 0xBAABF6:0x75699E)
            case .danger:
                bg=StarRoomInk.color(lit ? 0x59374D:0x392A43)
                fg=StarRoomInk.pink;edge=StarRoomInk.color(lit ? 0xE4A0C7:0x79516D)
            case .confirm:
                bg=StarRoomInk.color(lit ? 0x8D4663:0x633C57)
                fg=StarRoomInk.color(0xFFE4F1);edge=StarRoomInk.pink
            case .mode:
                bg=StarRoomInk.color(selected ? (lit ? 0x50486F:0x3C355B):(lit ? 0x303C55:0x222A42))
                fg=selected ? StarRoomInk.lavender:StarRoomInk.muted
                edge=StarRoomInk.color(selected ? 0xA494E1:0x414D6B)
            }
        }
        let box=StarRoomInk.round(bounds.insetBy(dx:0.65,dy:0.65),small ? 8:11)
        bg.setFill();box.fill()
        let focused=window?.isKeyWindow==true && window?.firstResponder === self
        (focused && isEnabled ? StarRoomInk.gold:edge).setStroke();box.lineWidth=focused && isEnabled ? 1.8:1;box.stroke()
        let fontSize:CGFloat=small ? 12.2:13.6
        let font=NSFont.systemFont(ofSize:fontSize,weight:.semibold)
        let textWidth=(title as NSString).size(withAttributes:[.font:font]).width
        var image:NSImage?
        if let icon=selected ? "checkmark":symbol {
            image=NSImage(systemSymbolName:icon,accessibilityDescription:nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize:small ? 11.5:13.5,weight:.medium)
                    .applying(.init(paletteColors:[fg])))
        }
        let gap=CGFloat(image == nil ? 0:6)
        let iconW=image?.size.width ?? 0
        let start=max(5,(bounds.width-textWidth-iconW-gap)/2)
        if let image {
            image.draw(in:NSRect(x:start,y:bounds.midY-image.size.height/2,width:image.size.width,height:image.size.height))
        }
        let x=start+iconW+gap
        StarRoomInk.string(title,NSRect(x:x,y:(bounds.height-20)/2,width:max(1,bounds.width-x-4),height:20),
                           size:fontSize,ink:fg,weight:.semibold)
    }
}

private final class StarRoomBadge: NSView {
    var phase:StarRoomPhase = .idle {
        didSet{if phase != oldValue{needsDisplay=true};setAccessibilityLabel("状态："+phase.roomTitle)}
    }
    override var isFlipped:Bool{true}
    override func draw(_ dirtyRect:NSRect) {
        let p=StarRoomInk.round(bounds.insetBy(dx:0.5,dy:0.5),15)
        let color=phase.roomTint
        color.withAlphaComponent(0.10).setFill();p.fill()
        color.withAlphaComponent(0.46).setStroke();p.stroke()
        StarRoomInk.circle(NSPoint(x:13,y:bounds.midY),radius:3.0,fill:color)
        StarRoomInk.string(phase.roomTitle,NSRect(x:23,y:6,width:bounds.width-30,height:19),
                           size:12.2,ink:color,weight:.semibold,align:.center)
    }
}

/// A passive title chip distinguishes the current exercise even while its
/// selector is disabled. The host is the sole owner of the mode.
private final class StarRoomModeTag: NSView {
    var inertia=false {
        didSet {
            needsDisplay=true
            setAccessibilityLabel(inertia ? "当前模式：惯性星风":"当前模式：普通星风")
        }
    }
    override var isFlipped:Bool{true}
    override func draw(_ dirtyRect:NSRect){
        let tint=inertia ? StarRoomInk.lavender:StarRoomInk.muted
        let shape=StarRoomInk.round(bounds.insetBy(dx:0.5,dy:0.5),12)
        tint.withAlphaComponent(inertia ? 0.12:0.06).setFill();shape.fill()
        tint.withAlphaComponent(inertia ? 0.55:0.28).setStroke();shape.stroke()
        let label=bounds.width>=83 ? (inertia ? "惯性星风":"普通星风"):(inertia ? "惯性":"普通")
        let fontSize:CGFloat=11.2
        let width=(label as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:fontSize,weight:.medium)]).width
        let icon=NSImage(systemSymbolName:inertia ? "arrow.triangle.2.circlepath":"wind",accessibilityDescription:nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize:11.5,weight:.medium)
                .applying(.init(paletteColors:[tint])))
        let iconW=icon?.size.width ?? 0
        let gap=iconW>0 ? CGFloat(4):0
        let left=max(4,(bounds.width-iconW-gap-width)/2)
        if let icon {
            icon.draw(in:NSRect(x:left,y:bounds.midY-icon.size.height/2,width:icon.size.width,height:icon.size.height))
        }
        let x=left+iconW+gap
        StarRoomInk.string(label,NSRect(x:x,y:4.5,width:max(1,bounds.width-x-3),height:17),
                           size:fontSize,ink:tint,weight:.medium)
    }
}

private final class StarRoomNotice: NSView {
    var message="" {
        didSet {
            if message != oldValue {needsDisplay=true;toolTip=message;setAccessibilityLabel(message)}
        }
    }
    var tint=StarRoomInk.mint {didSet{if oldValue != tint {needsDisplay=true}}}
    override var isFlipped:Bool{true}
    override func draw(_ dirtyRect:NSRect){
        let body=StarRoomInk.round(bounds.insetBy(dx:0.6,dy:0.6),10)
        StarRoomInk.color(0x1C273A).setFill();body.fill()
        tint.withAlphaComponent(0.26).setStroke();body.stroke()
        StarRoomInk.sparkle(NSPoint(x:15,y:bounds.midY),radius:5.2,color:tint)
        let rect=NSRect(x:28,y:6,width:bounds.width-42,height:bounds.height-11)
        let text=StarRoomInk.fit(message,width:rect.width,height:rect.height,size:12.3,weight:.medium)
        StarRoomInk.string(text,rect,size:12.3,ink:StarRoomInk.text,weight:.medium,wrap:true)
    }
}

// MARK: - Star map and explicit target selection

private final class StarRoomMap: NSView {
    static let targetRadius=0.78
    var state=StarRoomState() {
        didSet {
            if state.phase != oldValue.phase || state.target != oldValue.target || state.inertia != oldValue.inertia {
                cancelPendingClick()
            }
            if state.phase.roomRunning != oldValue.phase.roomRunning {
                window?.invalidateCursorRects(for:self)
                updateAccessibleActions()
            }
            updateAccessibilityText()
            needsDisplay=true
        }
    }
    var onChoose: ((SIMD2<Double>)->Void)?
    override var isFlipped:Bool{true}
    override var acceptsFirstResponder:Bool{true}
    private var editable:Bool{!state.phase.roomRunning}
    private var pendingClick:NSPoint?
    private static let clickTolerance:CGFloat=4

    func cancelPendingClick(){pendingClick=nil}
    override func setFrameSize(_ newSize:NSSize){
        if newSize != frame.size {cancelPendingClick()}
        super.setFrameSize(newSize)
    }

    private struct Dust {
        let x,y,r:CGFloat
        let tint:CGFloat
    }
    private static let dust:[Dust] = {
        // The small dim background stars are a fixed decorative field, not
        // samples, targets, rewards, or any part of the simulated state.
        var seed:UInt32=0x62af131d
        func next()->CGFloat {
            seed=seed &* 1664525 &+ 1013904223
            return CGFloat(Double(seed>>8)/Double(1<<24))
        }
        return (0..<68).map{_ in Dust(x:next(),y:next(),r:0.37+next()*0.76,tint:next())}
    }()

    override init(frame:NSRect){
        super.init(frame:frame)
        identifier=NSUserInterfaceItemIdentifier("star-room-map")
        setAccessibilityElement(true);setAccessibilityRole(.group)
        updateAccessibilityText();updateAccessibleActions()
    }
    required init?(coder:NSCoder){fatalError("StarRoom is programmatic")}
    private var sky:NSRect {
        NSRect(x:10,y:31,width:max(1,bounds.width-20),height:max(1,bounds.height-76))
    }
    private var plot:NSRect {
        // Uniform scale in a square, independently of the surrounding card.
        let s=max(1,min(sky.width,sky.height)-12)
        return NSRect(x:sky.midX-s/2,y:sky.midY-s/2,width:s,height:s)
    }
    private func valid(_ p:SIMD2<Double>)->Bool {
        p.x.isFinite && p.y.isFinite && abs(p.x)<=1.000001 && abs(p.y)<=1.000001
    }
    private func validTarget(_ p:SIMD2<Double>)->Bool {
        valid(p) && hypot(p.x,p.y)<=Self.targetRadius+1e-8
    }
    private func toView(_ p:SIMD2<Double>)->NSPoint {
        let r=plot
        return NSPoint(x:r.midX+CGFloat(max(-1,min(1,p.x)))*r.width/2,
                       y:r.midY-CGFloat(max(-1,min(1,p.y)))*r.height/2)
    }
    private func toValue(_ p:NSPoint)->SIMD2<Double> {
        let r=plot
        return SIMD2(Double((p.x-r.midX)/(r.width/2)),Double((r.midY-p.y)/(r.height/2)))
    }
    private func pointText(_ p:SIMD2<Double>?)->String {
        guard let p,valid(p) else{return "暂无"}
        return String(format:"x %+.2f，y %+.2f",p.x,p.y)
    }
    private func updateAccessibilityText() {
        let predicted=pointText(state.predicted)
        let target=validTarget(state.target) ? pointText(state.target):"暂无有效目标"
        let description="星图。当前星点 "+pointText(state.star)+"；目标 "+target
            + "；预测点 "+predicted+"。每轴负一到正一，横向向右为正，纵向向上为正。"
        setAccessibilityLabel(description)
        let hint=editable ? "在半径0.78以内的虚线范围内点击，或用方向键微调目的地。":"试练中，目的地暂时锁定。"
        setAccessibilityHelp(hint)
        toolTip=hint
    }
    private func updateAccessibleActions() {
        if !editable {setAccessibilityCustomActions([]);return}
        let directions:[(String,SIMD2<Double>)]=[
            ("向左移动目的地",SIMD2(-0.08,0)),("向右移动目的地",SIMD2(0.08,0)),
            ("向上移动目的地",SIMD2(0,0.08)),("向下移动目的地",SIMD2(0,-0.08))]
        setAccessibilityCustomActions(directions.map { name,delta in
            NSAccessibilityCustomAction(name:name,handler:{[weak self] in self?.nudge(delta) ?? false})
        })
    }
    @discardableResult private func chooseValue(_ value:SIMD2<Double>)->Bool {
        guard editable,validTarget(value),let notify=onChoose else{return false}
        let r=hypot(value.x,value.y)
        // Boundary pixels and floating-point rounding may differ by a few
        // ulps; every dispatched coordinate is strictly within the radius.
        let bounded=r>Self.targetRadius ? value*((Self.targetRadius-1e-12)/r):value
        // A repeated direction at the limit should not reset an unchanged goal.
        if validTarget(state.target),hypot(bounded.x-state.target.x,bounded.y-state.target.y)<1e-8{return false}
        notify(bounded);return true
    }
    @discardableResult private func nudge(_ delta:SIMD2<Double>)->Bool {
        guard editable,onChoose != nil else{return false}
        let start=validTarget(state.target) ? state.target:.zero
        var value=start+delta
        let r=hypot(value.x,value.y)
        if r>Self.targetRadius {value *= (Self.targetRadius-1e-12)/r}
        return chooseValue(value)
    }
    override func becomeFirstResponder()->Bool {
        let ok=super.becomeFirstResponder();needsDisplay=true;return ok
    }
    override func resignFirstResponder()->Bool {
        cancelPendingClick()
        let ok=super.resignFirstResponder();needsDisplay=true;return ok
    }
    override func resetCursorRects() {
        if editable{addCursorRect(plot,cursor:.crosshair)}
    }
    override func mouseDown(with event:NSEvent) {
        cancelPendingClick()
        let at=convert(event.locationInWindow,from:nil)
        guard event.clickCount==1,sky.contains(at) else{return}
        window?.makeFirstResponder(self)
        guard editable,plot.contains(at),validTarget(toValue(at)) else{return}
        pendingClick=at
    }
    override func mouseDragged(with event:NSEvent) {
        guard let press=pendingClick else{return}
        let at=convert(event.locationInWindow,from:nil)
        if hypot(at.x-press.x,at.y-press.y)>Self.clickTolerance {cancelPendingClick()}
    }
    override func mouseUp(with event:NSEvent) {
        guard let press=pendingClick else{return}
        cancelPendingClick()
        let at=convert(event.locationInWindow,from:nil)
        guard editable,plot.contains(at),event.clickCount<=1,
              hypot(at.x-press.x,at.y-press.y)<=Self.clickTolerance else{return}
        // A click on the existing marker is not a new destination. Otherwise
        // the backend would erase the round's attempts and trail unnecessarily.
        if validTarget(state.target) {
            let target=toView(state.target)
            if hypot(at.x-target.x,at.y-target.y)<=Self.clickTolerance{return}
        }
        // The target/ring stays unchanged until the host supplies its state.
        _=chooseValue(toValue(at))
    }
    override func keyDown(with event:NSEvent) {
        let delta:SIMD2<Double>?
        switch event.keyCode{
        case 123:delta=SIMD2(-0.08,0)
        case 124:delta=SIMD2(0.08,0)
        case 125:delta=SIMD2(0,-0.08)
        case 126:delta=SIMD2(0,0.08)
        default:delta=nil
        }
        if let delta {_=nudge(delta);return}
        super.keyDown(with:event)
    }

    override func draw(_ dirtyRect:NSRect) {
        StarRoomInk.card(bounds)
        let r=sky
        let clip=StarRoomInk.round(r,12)
        StarRoomInk.color(0x0C1227).setFill();clip.fill()
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        drawSky(r)
        drawDomain()
        drawRoute()
        if let point=state.predicted,valid(point){drawPrediction(toView(point))}
        if validTarget(state.target){drawTarget(toView(state.target))}
        if valid(state.star){drawStar(toView(state.star))}
        NSGraphicsContext.restoreGraphicsState()
        drawMapLabels(r)
        let focused=window?.isKeyWindow==true && window?.firstResponder===self
        (focused ? StarRoomInk.lavender:StarRoomInk.color(0x3B486D)).setStroke()
        clip.lineWidth=focused ? 1.3:0.85;clip.stroke()
        drawLegend()
    }

    private func drawSky(_ rect:NSRect) {
        // Muted fixed nebulae, fine stars, and a contrasting central domain.
        let purple=NSGradient(starting:StarRoomInk.color(0x554181,alpha:0.27),
                              ending:StarRoomInk.color(0x15172F,alpha:0))
        purple?.draw(fromCenter:NSPoint(x:rect.minX+rect.width*0.2,y:rect.minY+rect.height*0.23),radius:1,
            toCenter:NSPoint(x:rect.minX+rect.width*0.2,y:rect.minY+rect.height*0.23),
            radius:rect.width*0.60,options:[.drawsBeforeStartingLocation])
        let blue=NSGradient(starting:StarRoomInk.color(0x25617D,alpha:0.18),
                            ending:StarRoomInk.color(0x0C1227,alpha:0))
        blue?.draw(fromCenter:NSPoint(x:rect.maxX-rect.width*0.1,y:rect.maxY-rect.height*0.15),radius:1,
            toCenter:NSPoint(x:rect.maxX-rect.width*0.1,y:rect.maxY-rect.height*0.15),
            radius:rect.width*0.62,options:[.drawsBeforeStartingLocation])
        for (i,d) in Self.dust.enumerated() {
            let p=NSPoint(x:rect.minX+6+d.x*(rect.width-12),y:rect.minY+6+d.y*(rect.height-12))
            let ink=(i%5==0 ? StarRoomInk.lavender:StarRoomInk.color(0xA4B5CD))
                .withAlphaComponent(0.15+d.tint*0.27)
            if i%19==0 {StarRoomInk.sparkle(p,radius:d.r*1.9,color:ink)}
            else {StarRoomInk.circle(p,radius:d.r,fill:ink)}
        }
    }
    private func drawDomain() {
        let r=plot
        // Four quiet corners identify the square coordinate plane; no grid.
        let d:CGFloat=10
        let color=StarRoomInk.color(0x65799C,alpha:0.38)
        for (x,y,dx,dy) in [(r.minX,r.minY,d,d),(r.maxX,r.minY,-d,d),
                             (r.minX,r.maxY,d,-d),(r.maxX,r.maxY,-d,-d)] {
            StarRoomInk.line(NSPoint(x:x,y:y),NSPoint(x:x+dx,y:y),color:color,width:0.9)
            StarRoomInk.line(NSPoint(x:x,y:y),NSPoint(x:x,y:y+dy),color:color,width:0.9)
        }
        let center=NSPoint(x:r.midX,y:r.midY)
        StarRoomInk.circle(center,radius:r.width*CGFloat(Self.targetRadius)/2,
            stroke:StarRoomInk.color(0x8B9BC2,alpha:editable ? 0.31:0.17),width:0.9,dash:[2,5])
        StarRoomInk.circle(center,radius:1.7,fill:StarRoomInk.color(0x8798B8,alpha:0.35))
    }

    private func routeSegments()->[[SIMD2<Double>]] {
        var all=state.history
        if all.last != state.star{all.append(state.star)}
        if all.isEmpty{return []}
        var segments:[[SIMD2<Double>]]=[]
        var current:[SIMD2<Double>]=[]
        func append(){
            guard !current.isEmpty else{return}
            if current.count>650 {
                let stride=Int(ceil(Double(current.count-1)/649))
                var sample=current.indices.filter{$0 % stride == 0}.map{current[$0]}
                if sample.last != current.last{sample.append(current.last!)}
                segments.append(sample)
            }else{segments.append(current)}
            current.removeAll(keepingCapacity:true)
        }
        for value in all {
            if valid(value){current.append(value)}else{append()}
        }
        append();return segments
    }
    private func drawRoute() {
        let paths=routeSegments()
        for segment in paths where segment.count>1 {
            let path=NSBezierPath()
            path.move(to:toView(segment[0]))
            for p in segment.dropFirst(){path.line(to:toView(p))}
            path.lineJoinStyle = .round;path.lineCapStyle = .round
            for (width,opacity) in [(8.5,0.065),(5.3,0.13),(3.5,0.21)] {
                path.lineWidth=width
                StarRoomInk.gold.withAlphaComponent(opacity*0.75).setStroke();path.stroke()
            }
            path.lineWidth=1.8;StarRoomInk.gold.withAlphaComponent(0.60).setStroke();path.stroke()
            StarRoomInk.circle(toView(segment[0]),radius:2.1,fill:StarRoomInk.gold.withAlphaComponent(0.48))
        }
    }
    private func drawPrediction(_ at:NSPoint) {
        StarRoomInk.circle(at,radius:11.5,stroke:StarRoomInk.lavender.withAlphaComponent(0.11),width:3)
        StarRoomInk.circle(at,radius:7.0,
                           stroke:StarRoomInk.lavender.withAlphaComponent(0.76),width:1.45,dash:[2,2])
    }
    private func drawTarget(_ at:NSPoint) {
        StarRoomInk.circle(at,radius:23,fill:StarRoomInk.mint.withAlphaComponent(0.055))
        StarRoomInk.circle(at,radius:18,fill:StarRoomInk.mint.withAlphaComponent(0.07),
                           stroke:StarRoomInk.mint.withAlphaComponent(0.20),width:0.9)
        StarRoomInk.circle(at,radius:13,stroke:StarRoomInk.mint.withAlphaComponent(0.96),width:1.7)
        StarRoomInk.circle(at,radius:8.7,stroke:StarRoomInk.mint.withAlphaComponent(0.40),width:0.95,dash:[2,3])
        for i in 0..<4 {
            let a=CGFloat(i)*CGFloat.pi/2
            let p=NSPoint(x:at.x+cos(a)*18,y:at.y+sin(a)*18)
            StarRoomInk.circle(p,radius:1.9,fill:StarRoomInk.mint.withAlphaComponent(0.8))
        }
    }
    private func drawStar(_ at:NSPoint) {
        // Current actual point, visibly distinct from both the decorative
        // background specks and the uncertain pale prediction.
        for (radius,alpha) in [(22.0,0.035),(16.0,0.07),(10.9,0.15)] {
            StarRoomInk.circle(at,radius:radius,fill:StarRoomInk.gold.withAlphaComponent(alpha))
        }
        StarRoomInk.sparkle(at,radius:9.0,color:StarRoomInk.gold)
        StarRoomInk.sparkle(at,radius:5.4,color:StarRoomInk.color(0xFFF6E2))
        StarRoomInk.circle(at,radius:2.3,fill:StarRoomInk.color(0xFFFAF0))
    }
    private func drawMapLabels(_ r:NSRect) {
        let invalid = !validTarget(state.target) || !valid(state.star) ||
            state.history.contains(where:{!valid($0)}) || (state.predicted.map{!valid($0)} ?? false)
        let label=invalid ? "无效坐标已略过":(editable ? "点圆内选择目的地":"当前目的地已锁定")
        StarRoomInk.string(label,NSRect(x:14,y:8,width:bounds.width-155,height:19),
                           size:11.5,ink:invalid ? StarRoomInk.pink:StarRoomInk.muted,weight:.medium)
        let axes="−1…+1  ·  x →  y ↑"
        StarRoomInk.string(axes,NSRect(x:bounds.width-141,y:9,width:126,height:17),
                           size:10.4,ink:StarRoomInk.dim,align:.right,mono:true)
    }
    private func drawLegend() {
        let x=12 as CGFloat, w=(bounds.width-24)/3
        let y=bounds.height-27
        let labels=["实测轨迹","预测点","目标星环"]
        for i in 0..<3 {
            let cx=x+w*CGFloat(i)+13
            let at=NSPoint(x:cx,y:y)
            if i==0 {
                StarRoomInk.line(NSPoint(x:cx-9,y:y),NSPoint(x:cx+9,y:y),color:StarRoomInk.gold.withAlphaComponent(0.18),width:5)
                StarRoomInk.line(NSPoint(x:cx-9,y:y),NSPoint(x:cx+9,y:y),color:StarRoomInk.gold.withAlphaComponent(0.70),width:2)
                StarRoomInk.sparkle(NSPoint(x:cx+9,y:y),radius:4.2,color:StarRoomInk.gold)
            }else if i==1 {
                StarRoomInk.circle(at,radius:5.4,stroke:StarRoomInk.lavender,width:1.1,dash:[2,2])
            }else{
                StarRoomInk.circle(at,radius:5.5,stroke:StarRoomInk.mint,width:1.4)
                StarRoomInk.circle(at,radius:2.8,stroke:StarRoomInk.mint.withAlphaComponent(0.44),width:0.7)
            }
            StarRoomInk.string(labels[i],NSRect(x:cx+17,y:y-8,width:w-31,height:18),
                               size:11.7,ink:StarRoomInk.muted,weight:.medium)
        }
    }
}

// MARK: - Measurements

private final class StarRoomMetrics: NSView {
    var state=StarRoomState() {
        didSet{needsDisplay=true;updateAccessibility()}
    }
    override var isFlipped:Bool {true}
    private var attemptText:String{String(max(0,state.attempts))}
    private var exampleText:String{String(max(0,state.examples))}
    private var errorText:String{
        guard let e=state.error,e.isFinite,e>=0 else{return "—"}
        if e>0 && e<0.01{return "<0.01"}
        if e>=1000{return String(format:"%.2g",e)}
        return String(format:"%.2f",e)
    }
    private func updateAccessibility() {
        let e=state.error.map{$0.isFinite && $0>=0 ? errorText:"尚无"} ?? "尚无"
        setAccessibilityLabel("本轮手势 \(attemptText) 次，保留经验 \(exampleText) 例，上次预测误差 \(e)，一单位等于星图半宽。")
        toolTip=state.error == nil ? "预测误差记录尚无。":"误差为上一次预测与实测之间的星图坐标距离；1 为半宽。"
    }
    private func metricValue(_ value:String,unit:String?,color:NSColor,in rect:NSRect,
                             size:CGFloat,unitSize:CGFloat,align:NSTextAlignment){
        let paragraph=NSMutableParagraphStyle()
        paragraph.alignment=align
        paragraph.lineBreakMode = .byClipping
        func line(_ numberSize:CGFloat)->NSAttributedString {
            let result=NSMutableAttributedString(string:value,attributes:[
                .font:NSFont.monospacedDigitSystemFont(ofSize:numberSize,weight:.semibold),
                .foregroundColor:color,.paragraphStyle:paragraph
            ])
            if let unit {
                // A single attributed line aligns SF numerals and the smaller
                // Chinese counter to the same typographic baseline.
                result.append(NSAttributedString(string:" "+unit,attributes:[
                    .font:NSFont.systemFont(ofSize:unitSize,weight:.medium),
                    .foregroundColor:StarRoomInk.muted,.paragraphStyle:paragraph
                ]))
            }
            return result
        }
        var font=size
        var text=line(font)
        while text.size().width>rect.width && font>7 {
            font-=0.5;text=line(font)
        }
        text.draw(in:rect)
    }
    override func draw(_ dirtyRect:NSRect){
        let values=[attemptText,exampleText,errorText]
        let labels=["本轮手势","保留经验","上次预测误差"]
        let colors=[StarRoomInk.text,StarRoomInk.lavender,errorText=="—" ? StarRoomInk.dim:StarRoomInk.mint]
        let counters:[String?]=["次","例",nil]
        if bounds.width>bounds.height*2 {
            // Keep all three headings and readings on matching vertical rows.
            // Only the error's unit definition needs a second line.
            let tile=(bounds.width-16)/3
            for i in 0..<3 {
                let box=NSRect(x:CGFloat(i)*(tile+8),y:0,width:tile,height:bounds.height)
                StarRoomInk.card(box,radius:10)
                StarRoomInk.string(labels[i],NSRect(x:box.minX+5,y:8,width:tile-10,height:16),
                                   size:11.1,ink:StarRoomInk.muted,weight:.medium,align:.center)
                metricValue(values[i],unit:counters[i],color:colors[i],
                    in:NSRect(x:box.minX+6,y:24,width:tile-12,height:29),
                    size:23.5,unitSize:11.0,align:.center)
                if i==2 {
                    StarRoomInk.string("1 = 星图半宽",NSRect(x:box.minX+4,y:bounds.height-18,width:tile-8,height:15),
                                       size:10.3,ink:StarRoomInk.dim,align:.center)
                }
            }
        }else{
            StarRoomInk.card(bounds)
            let w=bounds.width,inset:CGFloat=16
            StarRoomInk.string("练习记录",NSRect(x:inset,y:14,width:w-32,height:22),
                               size:15.2,ink:StarRoomInk.text,weight:.semibold)
            // The first two rows no longer need an isolated unit line, leaving
            // a little more space for the error's coordinate explanation.
            let start:CGFloat=47
            let span=bounds.height-start-16
            let short=span*0.315
            let tops=[start,start+short,start+2*short]
            for i in 0..<3 {
                let top=tops[i]
                StarRoomInk.string(labels[i],NSRect(x:inset,y:top+3,width:w-32,height:18),
                                   size:12.4,ink:StarRoomInk.muted,weight:.medium)
                metricValue(values[i],unit:counters[i],color:colors[i],
                    in:NSRect(x:inset,y:top+25,width:w-32,height:41),
                    size:31,unitSize:13.2,align:.left)
                if i<2 {
                    StarRoomInk.line(NSPoint(x:inset,y:top+short-6),
                        NSPoint(x:w-inset,y:top+short-6),color:StarRoomInk.edge,width:1)
                }else{
                    StarRoomInk.string("1 = 星图半宽",NSRect(x:inset,y:top+70,width:w-32,height:19),
                                       size:11.5,ink:StarRoomInk.dim)
                }
            }
        }
    }
}

// MARK: - Window/controller

private final class StarRoomPanel: NSPanel {
    var onEscape:(()->Void)?
    override var canBecomeKey:Bool{true}
    override var canBecomeMain:Bool{false}
    override func cancelOperation(_ sender:Any?){onEscape?()}
}

final class StarRoom: NSObject,NSWindowDelegate {
    static let preferredSize=NSSize(width:612,height:662)
    private static let minimumWidth:CGFloat=330
    private static let style:NSWindow.StyleMask=[.titled,.closable,.fullSizeContentView]

    private let window:StarRoomPanel
    private let root=StarRoomRoot(frame:.zero)
    private let title=NSTextField(labelWithString:"送星星回家")
    private let subtitle=NSTextField(labelWithString:"点一下星图选目的地，让星芽自己试着送过去。")
    private let badge=StarRoomBadge()
    private let modeTag=StarRoomModeTag(frame:.zero)
    private let map=StarRoomMap(frame:.zero)
    private let metrics=StarRoomMetrics()
    private let notice=StarRoomNotice()
    private let start=StarRoomButton("开始送星星",symbol:"play.fill",tone:.primary)
    private let wind=StarRoomButton("换星风",symbol:"wind",tone:.wind)
    private let stop=StarRoomButton("停下",symbol:"stop.circle",tone:.danger)
    private let clear=StarRoomButton("清空记忆",symbol:"trash",tone:.quiet)
    private let modeLabel=NSTextField(labelWithString:"练习模式")
    private let ordinary=StarRoomButton("普通",tone:.mode)
    private let inertia=StarRoomButton("惯性",tone:.mode)
    private let footer=NSTextField(labelWithString:"")
    private let separator=NSView()
    private var state:StarRoomState
    private let onAction:(StarRoomAction)->Void
    private var rendered=false
    private var clearUntil:TimeInterval=0
    private var clearTimer:Timer?

    var onClose:(()->Void)?
    var visible:Bool {window.isVisible}
    var reviewView:NSView {root}

    init(state:StarRoomState,onAction:@escaping (StarRoomAction)->Void) {
        self.state=state;self.onAction=onAction
        window=StarRoomPanel(contentRect:NSRect(origin:.zero,size:Self.preferredSize),styleMask:Self.style,
                             backing:.buffered,defer:false)
        super.init()
        configure()
        update(state)
    }
    deinit {clearTimer?.invalidate()}

    private func configure(){
        window.title="星芽 · 送星星回家"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent=true
        window.backgroundColor=StarRoomInk.background
        window.appearance=NSAppearance(named:.darkAqua)
        window.isMovableByWindowBackground=true
        window.isReleasedWhenClosed=false
        window.hidesOnDeactivate=false
        window.sharingType = .none
        window.level = .floating
        window.delegate=self
        root.frame=NSRect(origin:.zero,size:Self.preferredSize);root.autoresizingMask=[.width,.height]
        window.contentView=root
        root.onLayout={[weak self] size in self?.layout(size)}
        title.textColor=StarRoomInk.text;title.lineBreakMode = .byTruncatingTail
        subtitle.textColor=StarRoomInk.muted;subtitle.lineBreakMode = .byTruncatingTail
        footer.textColor=StarRoomInk.dim;footer.lineBreakMode = .byTruncatingTail
        footer.font=NSFont.systemFont(ofSize:11.5)
        footer.identifier=NSUserInterfaceItemIdentifier("star-room-mode-note")
        modeLabel.textColor=StarRoomInk.muted
        modeLabel.font=NSFont.systemFont(ofSize:12,weight:.medium)
        for label in [title,subtitle,modeLabel,footer] {
            label.isSelectable=false;root.addSubview(label)
        }
        badge.setAccessibilityElement(true);badge.setAccessibilityRole(.staticText)
        root.addSubview(badge)
        modeTag.identifier=NSUserInterfaceItemIdentifier("star-room-mode-tag")
        modeTag.setAccessibilityElement(true);modeTag.setAccessibilityRole(.staticText)
        root.addSubview(modeTag)
        map.onChoose={[weak self] point in
            guard let self,!self.state.phase.roomRunning else{return}
            self.disarmClear();self.onAction(.choose(point))
        }
        root.addSubview(map)
        metrics.identifier=NSUserInterfaceItemIdentifier("star-room-metrics")
        metrics.setAccessibilityElement(true);metrics.setAccessibilityRole(.group);root.addSubview(metrics)
        notice.identifier=NSUserInterfaceItemIdentifier("star-room-notice")
        notice.setAccessibilityElement(true);notice.setAccessibilityRole(.staticText);root.addSubview(notice)
        separator.wantsLayer=true;separator.layer?.backgroundColor=StarRoomInk.edge.cgColor
        root.addSubview(separator)
        func key(_ button:StarRoomButton,_ identifier:String,_ action:Selector,_ help:String){
            button.identifier=NSUserInterfaceItemIdentifier(identifier)
            button.target=self;button.action=action;button.toolTip=help
            button.setAccessibilityHelp(help);root.addSubview(button)
        }
        key(start,"star-room-start",#selector(startPressed),"开始或继续向当前目的地送星星。")
        key(wind,"star-room-wind",#selector(windPressed),"改变星风；保留现有经验，让星芽通过误差反馈重新试探。")
        key(stop,"star-room-stop",#selector(stopPressed),"停止当前试动或送星（Esc）。")
        key(clear,"star-room-clear",#selector(clearPressed),"仅清除当前模式的学习经验；需要再次确认。")
        key(ordinary,"star-room-ordinary",#selector(ordinaryPressed),"普通星风。切换会保留两种模式的各自经验，练习时不可切换。")
        key(inertia,"star-room-inertia",#selector(inertiaPressed),"惯性星风。上一笔会影响下一笔；切换会保留各自经验，练习时不可切换。")
        clear.small=true
        for (button,label) in [(ordinary,"普通星风模式"),(inertia,"惯性星风模式")] {
            button.small=true;button.setButtonType(.radio)
            button.setAccessibilityRole(.radioButton);button.setAccessibilityLabel(label)
        }
        start.keyEquivalent="\r";start.keyEquivalentModifierMask=[]
        stop.keyEquivalent="\u{1b}";stop.keyEquivalentModifierMask=[]
        window.onEscape={[weak self] in
            guard let self else{return}
            if self.state.phase.roomRunning{self.stopPressed()}
            else{self.disarmClear()}
        }
        let chain:[NSView]=[map,start,wind,stop,ordinary,inertia,clear]
        for i in chain.indices{chain[i].nextKeyView=chain[(i+1)%chain.count]}
        window.initialFirstResponder=map
        layout(root.bounds.size)
        window.center()
    }

    private func layout(_ size:NSSize) {
        let w=size.width
        let compact=w<530
        let margin:CGFloat=compact ? 16:24
        let content=w-margin*2
        title.font=NSFont.systemFont(ofSize:compact ? 23:25,weight:.semibold)
        subtitle.font=NSFont.systemFont(ofSize:compact ? 12:13,weight:.regular)
        let badgeW:CGFloat=compact ? 104:119
        let titleSpace=content-badgeW-12
        let titleWidth=min((title.stringValue as NSString).size(withAttributes:[.font:title.font!]).width+8,
                           max(1,titleSpace-51-7))
        title.frame=NSRect(x:margin,y:30,width:titleWidth,height:35)
        modeTag.frame=NSRect(x:title.frame.maxX+7,y:35,width:max(1,min(95,titleSpace-titleWidth-7)),height:25)
        badge.frame=NSRect(x:w-margin-badgeW,y:34,width:badgeW,height:30)
        subtitle.frame=NSRect(x:margin,y:67,width:content,height:20)
        if compact {
            map.frame=NSRect(x:margin,y:93,width:content,height:303)
            metrics.frame=NSRect(x:margin,y:406,width:content,height:72)
            notice.frame=NSRect(x:margin,y:488,width:content,height:43)
        }else{
            let rail:CGFloat=164,gap:CGFloat=12
            map.frame=NSRect(x:margin,y:96,width:content-rail-gap,height:364)
            metrics.frame=NSRect(x:map.frame.maxX+gap,y:96,width:rail,height:364)
            notice.frame=NSRect(x:margin,y:472,width:content,height:43)
        }
        let buttonY:CGFloat=compact ? 542:529
        let buttonGap:CGFloat=compact ? 8:12
        let available=content-2*buttonGap
        let startW=round(available*(compact ? 0.42:0.43))
        let windW=round(available*0.30)
        start.frame=NSRect(x:margin,y:buttonY,width:startW,height:42)
        wind.frame=NSRect(x:start.frame.maxX+buttonGap,y:buttonY,width:windW,height:42)
        stop.frame=NSRect(x:wind.frame.maxX+buttonGap,y:buttonY,width:w-margin-(wind.frame.maxX+buttonGap),height:42)
        let footerY:CGFloat=compact ? 595:582
        separator.frame=NSRect(x:margin,y:footerY,width:content,height:1)
        let clearW:CGFloat=compact ? 110:121
        clear.frame=NSRect(x:w-margin-clearW,y:footerY+6,width:clearW,height:29)
        modeLabel.stringValue=compact ? "模式":"练习模式"
        modeLabel.frame=NSRect(x:margin,y:footerY+12,width:compact ? 31:63,height:17)
        let modeW:CGFloat=compact ? 58:68
        ordinary.frame=NSRect(x:modeLabel.frame.maxX+6,y:footerY+6,width:modeW,height:29)
        inertia.frame=NSRect(x:ordinary.frame.maxX+5,y:footerY+6,width:modeW,height:29)
        footer.frame=NSRect(x:margin,y:footerY+40,width:content,height:18)
        for button in [start,wind,stop,ordinary,inertia,clear]{button.needsDisplay=true}
        for view in [map,metrics,notice,badge,modeTag]{view.needsDisplay=true}
    }

    /// Window-frame layout on a given screen. Shrink to a compact layout if
    /// neither side of Xingya can accommodate the preferred width.
    static func placement(near anchor:NSRect,in area:NSRect)->NSRect {
        let gap:CGFloat=12
        let left=max(0,anchor.minX-area.minX-gap)
        let right=max(0,area.maxX-anchor.maxX-gap)
        let preferRight=anchor.midX<area.midX
        let useRight:Bool
        if preferRight && right>=preferredSize.width {useRight=true}
        else if !preferRight && left>=preferredSize.width {useRight=false}
        else {useRight=right>=left}
        let room=useRight ? right:left
        let width=max(1,min(preferredSize.width,area.width,max(minimumWidth,room)))
        let content=NSRect(x:0,y:0,width:width,height:preferredSize.height)
        let frame=NSWindow.frameRect(forContentRect:content,styleMask:style).size
        let plannedX=useRight ? anchor.maxX+gap:anchor.minX-frame.width-gap
        let x=max(area.minX,min(plannedX,area.maxX-frame.width))
        let y=max(area.minY,min(anchor.midY-frame.height/2,area.maxY-frame.height))
        return NSRect(x:x,y:y,width:frame.width,height:frame.height)
    }

    func show(near anchor:NSRect?){
        if !Thread.isMainThread {
            DispatchQueue.main.async{[weak self] in self?.show(near:anchor)};return
        }
        if let anchor,let screen=NSScreen.screens.first(where:{$0.frame.contains(NSPoint(x:anchor.midX,y:anchor.midY))}) ?? NSScreen.main {
            window.setFrame(Self.placement(near:anchor,in:screen.visibleFrame),display:false)
            root.needsLayout=true;root.layoutSubtreeIfNeeded()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        window.makeFirstResponder(map)
    }
    func hide(){
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.hide()};return}
        map.cancelPendingClick();disarmClear();window.orderOut(nil)
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {
        hide();onClose?();return false
    }

    func update(_ state:StarRoomState){
        if !Thread.isMainThread{DispatchQueue.main.async{[weak self] in self?.update(state)};return}
        let prior=self.state
        let first = !rendered
        self.state=state;rendered=true
        if first || prior.phase != state.phase {
            badge.phase=state.phase
            subtitle.stringValue=state.phase.roomRunning ? "先预测再试动，比较星点实测位置和预测。" :
                (state.phase == .idle ? "点一下星图选目的地，让星芽自己试着送过去。":"继续这一轮，或点星图选择新的目的地。")
            subtitle.toolTip=subtitle.stringValue
        }
        if first || prior.inertia != state.inertia {
            modeTag.inertia=state.inertia
            footer.stringValue=state.inertia ? "上一笔会影响下一笔，经验分别保留至退出。":"两种经验分别保留至退出，清空仅限当前模式。"
            footer.toolTip="两种模式的经验仅在本机分别保留至退出。惯性星风的上一笔会影响下一笔；清空仅限当前模式。"
        }
        map.state=state
        if first || prior.attempts != state.attempts || prior.examples != state.examples || prior.error != state.error {
            metrics.state=state
        }
        if state.phase.roomRunning || state.examples<=0 || prior.phase != state.phase ||
            prior.examples != state.examples || prior.notice != state.notice || prior.inertia != state.inertia {disarmClear()}
        if first || prior.phase != state.phase || prior.examples != state.examples || prior.inertia != state.inertia {refreshControls()}
        if first || prior.phase != state.phase || prior.notice != state.notice || prior.inertia != state.inertia {refreshNotice()}
    }
    private var armed:Bool{clearUntil>ProcessInfo.processInfo.systemUptime}
    private func refreshControls(){
        let busy=state.phase.roomRunning
        switch state.phase {
        case .stopped:start.title="继续送星星"
        case .success:start.title="再送一次"
        case .failed:start.title="再试一次"
        default:start.title=busy ? "正在尝试":"开始送星星"
        }
        start.isEnabled = !busy
        wind.isEnabled = !busy
        stop.isEnabled=busy
        ordinary.isEnabled = !busy
        inertia.isEnabled = !busy
        ordinary.state=state.inertia ? .off:.on
        inertia.state=state.inertia ? .on:.off
        ordinary.needsDisplay=true;inertia.needsDisplay=true
        clear.isEnabled = !busy && state.examples>0
        clear.title=armed ? "确定清空":"清空记忆"
        clear.tone=armed ? .confirm:.quiet
        for b in [start,wind,stop,clear]{b.setAccessibilityLabel(b.title);b.needsDisplay=true}
    }
    private func refreshNotice(){
        if armed {
            let mode=state.inertia ? "惯性":"普通"
            notice.message="再点「确定清空」，清除当前\(mode)模式经验。"
            notice.tint=StarRoomInk.pink
        }else {
            let text=state.notice.trimmingCharacters(in:.whitespacesAndNewlines)
            notice.message=text.isEmpty ? state.phase.roomNotice:state.notice
            notice.tint=state.phase.roomTint
        }
    }
    private func disarmClear(){
        guard clearUntil != 0 || clearTimer != nil else{return}
        clearUntil=0;clearTimer?.invalidate();clearTimer=nil
        refreshControls();refreshNotice()
    }
    @objc private func startPressed(){
        guard !state.phase.roomRunning else{return}
        disarmClear();onAction(.start)
    }
    @objc private func windPressed(){
        guard !state.phase.roomRunning else{return}
        disarmClear();onAction(.changeWind)
    }
    @objc private func stopPressed(){
        guard state.phase.roomRunning else{return}
        disarmClear();onAction(.stop)
    }
    @objc private func ordinaryPressed(){selectMode(false)}
    @objc private func inertiaPressed(){selectMode(true)}
    private func selectMode(_ value:Bool){
        // NSButton's radio state may have changed during the click. Restore
        // the host state until it explicitly publishes a new mode.
        refreshControls()
        guard !state.phase.roomRunning,state.inertia != value else{return}
        map.cancelPendingClick();disarmClear();onAction(.inertia(value))
    }
    @objc private func clearPressed(){
        guard !state.phase.roomRunning,state.examples>0 else{return}
        if armed {
            disarmClear();onAction(.clear);return
        }
        clearUntil=ProcessInfo.processInfo.systemUptime+5
        clearTimer?.invalidate()
        clearTimer=Timer.scheduledTimer(withTimeInterval:5.1,repeats:false){[weak self] _ in self?.disarmClear()}
        refreshControls();refreshNotice()
    }
}
