import AppKit
import simd

private enum PenStyle {
    static let ink=rgb(0xa89afa),light=rgb(0x85e8e6),pink=rgb(0xf6a4c2)
    static let type=rgb(0xf0f0fb),subtle=rgb(0xa5a9c3)
    static func text(_ s:String,in rect:R,size:G,color:C,weight:NSFont.Weight = .regular,alignment:NSTextAlignment = .center) {
        let para=NSMutableParagraphStyle()
        para.alignment=alignment;para.lineBreakMode = .byTruncatingTail
        (s as NSString).draw(in:rect,withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color,.paragraphStyle:para])
    }
    static func circle(_ point:P,r:G,color:C) {
        color.setFill();NSBezierPath(ovalIn:R(x:point.x-r,y:point.y-r,width:2*r,height:2*r)).fill()
    }
    static func line(_ pts:[P],color:C,width:G,dash:Bool=false) {
        guard let first=pts.first,pts.count>1 else{return}
        let path=NSBezierPath()
        path.move(to:first);for p in pts.dropFirst(){path.line(to:p)}
        path.lineJoinStyle = .round;path.lineCapStyle = .round
        if dash {path.setLineDash([5,6],count:2,phase:0)}
        path.lineWidth=width;color.setStroke();path.stroke()
    }
}

final class StrokeCanvas:NSView {
    typealias Point=SIMD2<Float>
    var submitted:(([Point])->Void)?
    var began:(()->Void)?
    var cancelled:(()->Void)?
    var accepting=true
    var guessing=false {didSet{needsDisplay=true}}
    var phase="" {didSet{needsDisplay=true}}
    private var active=false
    private(set) var raw=[Point]()
    private var model=[Point]()
    private var partial:Float?
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override var mouseDownCanMoveWindow:Bool {false}
    override func resetCursorRects(){if accepting{addCursorRect(bounds,cursor:.crosshair)}}
    func display(_ source:[Point],_ target:[Point]=[],prefix:Float?=nil){
        active=false;raw=source;model=target;partial=prefix;needsDisplay=true
    }
    private var pad:R {bounds.insetBy(dx:8,dy:8)}
    private func sample(_ event:NSEvent) {
        guard active else{return}
        let p=convert(event.locationInWindow,from:nil)
        guard bounds.insetBy(dx:-2,dy:-2).contains(p) else{
            display([]);cancelled?();return
        }
        let pt=Point(Float(max(0,min(1,(p.x-pad.minX)/pad.width))),Float(max(0,min(1,(p.y-pad.minY)/pad.height))))
        if let old=raw.last,simd_distance(old,pt)<0.0025{return}
        guard raw.count<900 else{display([]);cancelled?();return}
        raw.append(pt);needsDisplay=true
    }
    override func mouseDown(with e:NSEvent) {
        guard accepting else{return}
        began?();display([]);active=true;sample(e)
    }
    override func mouseDragged(with e:NSEvent){sample(e)}
    override func mouseUp(with e:NSEvent){
        sample(e);guard active else{return}
        active=false;submitted?(raw)
    }
    override func draw(_ dirtyRect:R) {
        let border=NSBezierPath(roundedRect:bounds.insetBy(dx:0.6,dy:0.6),xRadius:16,yRadius:16)
        NSGradient(starting:rgb(0x171c31),ending:rgb(0x0c1020))?.draw(in:border,angle:-64)
        (active ? PenStyle.light:rgb(0x353951)).setStroke()
        border.lineWidth=1;border.stroke()
        let size=pad.width
        func pos(_ p:Point)->P {P(x:pad.minX+G(p.x)*size,y:pad.minY+G(p.y)*size)}
        let m=pad.midX
        NSGraphicsContext.saveGraphicsState();border.addClip()
        for i in 1..<16 {
            for j in 1..<16 {
                let p=pos(Point(Float(i),Float(j))/16)
                PenStyle.circle(p,r:i==8 || j==8 ? 0.95:0.78,color:rgb(0x686fa8,i==8 || j==8 ? 0.60:0.32))
            }
        }
        if raw.isEmpty && model.isEmpty && phase.isEmpty {
            let path=NSBezierPath()
            path.move(to:P(x:m-16,y:m+20))
            path.curve(to:P(x:m-2,y:m+34),controlPoint1:P(x:m-30,y:m+11),controlPoint2:P(x:m-27,y:m+48))
            path.curve(to:P(x:m+19,y:m+46),controlPoint1:P(x:m+11,y:m+22),controlPoint2:P(x:m+15,y:m+37))
            path.lineCapStyle = .round;path.lineWidth=2.7;PenStyle.light.setStroke();path.stroke()
            PenStyle.circle(P(x:m+19,y:m+46),r:4,color:PenStyle.pink)
            let title=guessing ? "只画学过的开头":"在这里画一笔"
            let hint=guessing ? "留一半给星芽来猜":"按住鼠标或触控板，松开就学"
            PenStyle.text(title,in:R(x:6,y:m-19,width:bounds.width-12,height:26),size:17,color:PenStyle.type,weight:.medium)
            PenStyle.text(hint,in:R(x:6,y:m-45,width:bounds.width-12,height:20),size:12,color:PenStyle.subtle)
        }
        let a=raw.map(pos),b=model.map(pos)
        if !a.isEmpty {
            PenStyle.line(a,color:PenStyle.light.withAlphaComponent(0.09),width:8)
            PenStyle.line(a,color:PenStyle.light.withAlphaComponent(b.isEmpty ? 0.96:0.68),width:b.isEmpty ? 2.8:4)
            if let point=a.first {PenStyle.circle(point,r:4.4,color:PenStyle.light)}
            if let point=a.last {
                PenStyle.circle(point,r:7,color:PenStyle.light.withAlphaComponent(0.2))
                PenStyle.circle(point,r:3.5,color:PenStyle.type)
            }
        }
        if b.count>1 {
            var trace=b
            if let partial {
                // The observed prefix and template can differ in position and
                // scale. Show the entire original at low opacity for context.
                PenStyle.line(b,color:PenStyle.pink.withAlphaComponent(0.30),width:1.6,dash:true)
                let len=zip(model,model.dropFirst()).map{simd_distance($0.0,$0.1)}
                let until=partial*len.reduce(0,+)
                var acc:Float=0,i=0
                while i<len.count && acc+len[i]<until{acc+=len[i];i+=1}
                trace=Array(b.dropFirst(i))
            }
            PenStyle.line(trace,color:PenStyle.pink.withAlphaComponent(0.12),width:8)
            PenStyle.line(trace,color:PenStyle.pink,width:2.55,dash:partial != nil)
            if raw.isEmpty,let p=b.first {PenStyle.circle(p,r:4.3,color:PenStyle.light)}
            if let p=b.last {PenStyle.circle(p,r:3.2,color:PenStyle.pink)}
        }
        if !phase.isEmpty {
            let badge=R(x:m-104,y:bounds.height-53,width:208,height:32)
            rgb(0x272841,0.97).setFill();NSBezierPath(roundedRect:badge,xRadius:12,yRadius:12).fill()
            PenStyle.text(phase,in:badge.insetBy(dx:3,dy:6),size:13,color:PenStyle.light,weight:.medium)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

final class StrokeKey:NSButton {
    enum Tint {case quiet,active,primary,danger}
    var tint=Tint.quiet {didSet{needsDisplay=true}}
    var tile=false
    var stroke=[SIMD2<Float>]() {didSet{needsDisplay=true}}
    private var tracking:NSTrackingArea?
    private var hover=false
    init(_ name:String,_ frame:R){
        super.init(frame:frame);title=name;isBordered=false;setButtonType(.momentaryPushIn)
        setAccessibilityLabel(name);font=NSFont.systemFont(ofSize:13,weight:.medium)
    }
    required init?(coder:NSCoder){fatalError()}
    override func updateTrackingAreas(){
        if let area=tracking {removeTrackingArea(area)}
        let area=NSTrackingArea(rect:bounds,options:[.activeAlways,.mouseEnteredAndExited,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area);tracking=area;super.updateTrackingAreas()
    }
    override func mouseEntered(with e:NSEvent){hover=true;needsDisplay=true}
    override func mouseExited(with e:NSEvent){hover=false;needsDisplay=true}
    override func resetCursorRects(){if isEnabled {addCursorRect(bounds,cursor:.pointingHand)}}
    override func draw(_ dirtyRect:R) {
        let box=NSBezierPath(roundedRect:bounds.insetBy(dx:0.65,dy:0.65),xRadius:tile ? 11:9,yRadius:tile ? 11:9)
        let lit=isEnabled && (hover || isHighlighted)
        let bg:C,fg:C,edge:C
        switch tint {
        case .quiet: bg=rgb(lit ? 0x2b304a:0x20253b);fg=PenStyle.type;edge=rgb(lit ? 0x636996:0x343954)
        case .active: bg=rgb(lit ? 0x3c3a60:0x322f55);fg=rgb(0xe0d8ff);edge=rgb(0x9081e8)
        case .primary: bg=rgb(lit ? 0xa4f6f3:0x84e4df);fg=rgb(0x122839);edge=bg
        case .danger: bg=rgb(lit ? 0x593446:0x392738);fg=PenStyle.pink;edge=rgb(0x694152)
        }
        (isEnabled ? bg:rgb(tile ? 0x181d30:0x1b2034)).setFill();box.fill()
        (isEnabled ? edge:rgb(0x2b3046)).setStroke();box.stroke()
        let color=isEnabled ? fg:rgb(0x888da6)
        if !tile {
            PenStyle.text(title,in:R(x:2,y:(bounds.height-21)/2,width:bounds.width-4,height:21),size:13,color:color,weight:.medium)
            return
        }
        let center=P(x:bounds.midX,y:bounds.midY+7)
        if stroke.count>1 {
            var lo=stroke[0],hi=lo
            for p in stroke{lo=simd_min(lo,p);hi=simd_max(hi,p)}
            let size=hi-lo,factor=Float(min(bounds.width-21,bounds.height-36))/max(0.01,size.x,size.y)
            let mid=(lo+hi)*0.5
            let pts=stroke.map{p ->P in let v=(p-mid)*factor;return P(x:center.x+G(v.x),y:center.y+G(v.y))}
            PenStyle.line(pts,color:tint == .active ? PenStyle.light:PenStyle.pink,width:1.8)
            if let start=pts.first{PenStyle.circle(start,r:2.1,color:PenStyle.light)}
        } else {
            PenStyle.text("·",in:R(x:0,y:center.y-13,width:bounds.width,height:30),size:21,color:rgb(0x454d71))
        }
        PenStyle.text(title,in:R(x:4,y:3,width:bounds.width-8,height:17),size:11,color:color,weight:.medium)
    }
}
