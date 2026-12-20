import AppKit
import simd

// MARK: - Host interface

enum ReachRoomPhase: Equatable {
    case idle, practicing, ready, performing, stopped, failed

    var busy: Bool { self == .practicing || self == .performing }
}

enum ReachRoomAction: Equatable {
    case practice
    case invent(left: Bool)
    case stop
    case send(String)
    case save
}

/// Pure view state. Coordinates are relative to Xingya's own body:
/// x = outward on the stated hand's side, y = up, z = forward, each -1...1.
/// errorMM is a measured RMS error supplied by the host, in millimetres.
struct ReachRoomState: Equatable {
    var phase: ReachRoomPhase = .idle
    var learned = false
    var trialCount = 0
    var planned: [SIMD3<Float>] = []
    var measured: [SIMD3<Float>] = []
    var errorMM: Float? = nil
    var pathLeft: Bool? = nil
    var routeTitle = ""
    var notice = ""
    var progress: Float? = nil
    var saved = false
    var locked = false
}

// MARK: - Shared visual treatment

private enum ReachInk {
    static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255)/255,
                green: CGFloat((hex >> 8) & 255)/255,
                blue: CGFloat(hex & 255)/255, alpha: alpha)
    }
    static let background = rgb(0x111525)
    static let edge = rgb(0x303A54)
    static let bright = rgb(0xF0F3FF)
    static let muted = rgb(0xA6B2CE)
    static let dim = rgb(0x73829F)
    static let mint = rgb(0x8DE7D7)
    static let pink = rgb(0xF3A4CF)
    static let lavender = rgb(0xC8B8F6)

    static func rounded(_ rect: NSRect, _ radius: CGFloat = 12) -> NSBezierPath {
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    }
    static func card(_ rect: NSRect, radius: CGFloat = 14) {
        let shape = rounded(rect.insetBy(dx: 0.65, dy: 0.65), radius)
        NSGradient(starting: rgb(0x1B2237), ending: rgb(0x171D30))?
            .draw(in: shape, angle: 90)
        edge.setStroke()
        shape.lineWidth = 1
        shape.stroke()
    }

    static func text(_ string: String, in rect: NSRect, size: CGFloat,
                     color: NSColor, weight: NSFont.Weight = .regular,
                     align: NSTextAlignment = .left, mono: Bool = false,
                     wrap: Bool = false) {
        let para = NSMutableParagraphStyle()
        para.alignment = align
        para.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
        let font = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                        : NSFont.systemFont(ofSize: size, weight: weight)
        (string as NSString).draw(in: rect, withAttributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: para
        ])
    }

    static func line(_ a: NSPoint, _ b: NSPoint, _ color: NSColor,
                     width: CGFloat = 1, dash: [CGFloat]? = nil) {
        let p = NSBezierPath()
        p.move(to: a); p.line(to: b)
        p.lineWidth = width
        p.lineCapStyle = .round
        if let dash { p.setLineDash(dash, count: dash.count, phase: 0) }
        color.setStroke(); p.stroke()
    }
}

private final class ReachRootView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSGradient(starting: ReachInk.rgb(0x171B2C), ending: ReachInk.background)?
            .draw(in: bounds, angle: 90)
    }
}

private final class ReachNoticeView: NSView {
    var message = "" {
        didSet {
            guard message != oldValue else{return}
            needsDisplay=true;toolTip=message;setAccessibilityLabel(message)
        }
    }
    var tint = ReachInk.mint { didSet { if tint != oldValue {needsDisplay=true} } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let bg = ReachInk.rounded(bounds.insetBy(dx: 0.5, dy: 0.5), 10)
        ReachInk.rgb(0x1B2636).setFill(); bg.fill()
        ReachInk.rgb(0x304458).setStroke(); bg.stroke()
        let dot = NSBezierPath(ovalIn: NSRect(x: 13, y: 17, width: 7, height: 7))
        tint.setFill(); dot.fill()
        let textRect=NSRect(x:30,y:6,width:bounds.width-44,height:35)
        let font=NSFont.systemFont(ofSize:12.5,weight:.medium)
        let paragraph=NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attrs:[NSAttributedString.Key:Any]=[.font:font,.paragraphStyle:paragraph]
        func fits(_ text:String)->Bool {
            let height=(text as NSString).boundingRect(with:NSSize(width:textRect.width,height:10_000),
                options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attrs).height
            return height<=textRect.height+0.5
        }
        var displayed=message
        if !fits(displayed) {
            let chars=Array(message.prefix(500))
            var low=0,high=chars.count
            while low<high {
                let mid=(low+high+1)/2
                if fits(String(chars.prefix(mid))+"…"){low=mid}else{high=mid-1}
            }
            displayed=String(chars.prefix(low))+"…"
        }
        ReachInk.text(displayed,in:textRect,size:12.5,color:ReachInk.bright,weight:.medium,wrap:true)
    }
}

private final class ReachPhaseBadge: NSView {
    var phase: ReachRoomPhase = .idle { didSet { if phase != oldValue {needsDisplay=true} } }
    var learned = false { didSet { if learned != oldValue {needsDisplay=true} } }
    override var isFlipped: Bool { true }

    var title: String {
        switch phase {
        case .idle: return learned ? "已学会" : "待试练"
        case .practicing: return "试练中"
        case .ready: return learned ? "已学会" : "尚未学稳"
        case .performing: return "执行中"
        case .stopped: return "已停下"
        case .failed: return "需要重试"
        }
    }
    var tint: NSColor {
        switch phase {
        case .practicing, .ready: return learned || phase == .practicing ? ReachInk.mint : ReachInk.lavender
        case .performing, .failed: return ReachInk.pink
        case .idle: return learned ? ReachInk.mint : ReachInk.muted
        case .stopped: return ReachInk.muted
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let body = ReachInk.rounded(bounds.insetBy(dx: 0.5, dy: 0.5), 15)
        let color = tint
        color.withAlphaComponent(0.10).setFill(); body.fill()
        color.withAlphaComponent(0.4).setStroke(); body.lineWidth = 1; body.stroke()
        let dot = NSBezierPath(ovalIn: NSRect(x: 13, y: bounds.midY-3, width: 6, height: 6))
        color.setFill(); dot.fill()
        ReachInk.text(title, in: NSRect(x: 24, y: 6, width: bounds.width-34, height: 19),
                      size: 12.5, color: color, weight: .semibold, align: .center)
        setAccessibilityLabel("学习状态："+title)
    }
}

private final class ReachKey: NSButton {
    enum Tone { case quiet, mint, pink, stop, selected }
    var tone: Tone = .quiet { didSet { if tone != oldValue {needsDisplay=true} } }
    let symbol: String?
    private var tracking: NSTrackingArea?
    private var hover = false

    init(_ title: String, symbol: String? = nil, frame: NSRect, tone: Tone = .quiet) {
        self.symbol = symbol
        self.tone = tone
        super.init(frame: frame)
        self.title = title
        isBordered = false
        setButtonType(.momentaryPushIn)
        font = .systemFont(ofSize: 13.5, weight: .medium)
        focusRingType = .none
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError("ReachKey is programmatically constructed") }
    override var acceptsFirstResponder: Bool { isEnabled }
    override func becomeFirstResponder() -> Bool {
        let value = super.becomeFirstResponder()
        needsDisplay = true
        return value
    }
    override func resignFirstResponder() -> Bool {
        let value = super.resignFirstResponder()
        needsDisplay = true
        return value
    }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow,.mouseEnteredAndExited,.inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area); tracking = area
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }
    override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds,cursor:.pointingHand) }
    }
    override func draw(_ dirtyRect: NSRect) {
        let lit = isEnabled && (hover || isHighlighted)
        let bg: NSColor, fg: NSColor, edge: NSColor
        if !isEnabled {
            if tone == .selected {
                bg=ReachInk.rgb(0x233341);fg=ReachInk.rgb(0x90B3B2);edge=ReachInk.rgb(0x446761)
            } else {
                bg = ReachInk.rgb(0x1C2234); fg = ReachInk.rgb(0x7C879F); edge = ReachInk.rgb(0x2B3448)
            }
        } else {
            switch tone {
            case .quiet:
                bg = ReachInk.rgb(lit ? 0x303B54 : 0x222A40)
                fg = ReachInk.bright; edge = ReachInk.rgb(lit ? 0x69799B : 0x3A465F)
            case .mint:
                bg = ReachInk.rgb(lit ? 0xB3F4E8 : 0x8DE7D7)
                fg = ReachInk.rgb(0x122C31); edge = bg
            case .pink:
                bg = ReachInk.rgb(lit ? 0x503453 : 0x3B2945)
                fg = ReachInk.pink; edge = ReachInk.rgb(lit ? 0xD5A0CD : 0xA171A5)
            case .stop:
                bg = ReachInk.rgb(lit ? 0x63364C : 0x39283F)
                fg = ReachInk.pink; edge = ReachInk.rgb(lit ? 0xECA3C8 : 0x76516D)
            case .selected:
                bg = ReachInk.rgb(lit ? 0x393C58 : 0x2D3B4C)
                fg = ReachInk.mint; edge = ReachInk.rgb(0x72CFC2)
            }
        }
        let shape = ReachInk.rounded(bounds.insetBy(dx: 0.75,dy: 0.75),9)
        bg.setFill(); shape.fill()
        let focused = window?.isKeyWindow == true && window?.firstResponder === self
        (focused && isEnabled ? ReachInk.lavender : edge).setStroke()
        shape.lineWidth = focused && isEnabled ? 1.8 : 1
        shape.stroke()

        let f = NSFont.systemFont(ofSize: 13.5,weight:.semibold)
        let w = (title as NSString).size(withAttributes:[.font:f]).width
        var icon: NSImage?
        if let symbol {
            icon = NSImage(systemSymbolName: symbol, accessibilityDescription:nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13,weight:.medium)
                    .applying(.init(paletteColors:[fg])))
        }
        let iconWidth: CGFloat = icon == nil ? 0 : 20
        let originX = max(8,(bounds.width-w-iconWidth)/2)
        if let icon {
            let size = icon.size
            icon.draw(in:NSRect(x:originX,y:bounds.midY-size.height/2,width:size.width,height:size.height))
        }
        let rect = NSRect(x:originX+iconWidth,y:(bounds.height-20)/2,width:min(w+5,bounds.width-originX-iconWidth-5),height:20)
        ReachInk.text(title,in:rect,size:13.5,color:fg,weight:.semibold)
    }
}

// MARK: - Three dimensional workspace

private final class ReachWorkspaceView: NSView {
    var state = ReachRoomState() { didSet { needsDisplay = true; updateAccessibility() } }
    var selectedLeft = false {
        didSet { if selectedLeft != oldValue {needsDisplay=true;updateAccessibility()} }
    }
    override var isFlipped: Bool { true }
    private var shownLeft: Bool { state.pathLeft ?? selectedLeft }
    private let limit = 1.000_01 as Float

    private func valid(_ p: SIMD3<Float>) -> Bool {
        p.x.isFinite && p.y.isFinite && p.z.isFinite &&
        abs(p.x) <= limit && abs(p.y) <= limit && abs(p.z) <= limit
    }
    private func point(_ p: SIMD3<Float>, center: NSPoint, scale: CGFloat) -> NSPoint {
        // A mirrored isometric projection: positive x always means outward
        // for the chosen hand, and positive z points toward Xingya's front.
        let x = CGFloat(max(-1,min(1,p.x)))
        let y = CGFloat(max(-1,min(1,p.y)))
        let z = CGFloat(max(-1,min(1,p.z)))
        let sign: CGFloat = shownLeft ? -1 : 1
        return NSPoint(x:center.x+sign*0.8660254*(x-z)*scale,
                       y:center.y+(-y+0.5*(x+z))*scale)
    }
    private func segments(_ source: [SIMD3<Float>]) -> [[SIMD3<Float>]] {
        // Separate invalid positions rather than drawing an invented line
        // across missing measurements. Decimation only controls drawing load.
        var result: [[SIMD3<Float>]] = []
        var current: [SIMD3<Float>] = []
        func appendSegment() {
            guard !current.isEmpty else { return }
            if current.count > 600 {
                let stride = Int(ceil(Double(current.count-1)/599))
                var sampled = current.indices.filter { $0 % stride == 0 }.map { current[$0] }
                if sampled.last != current.last { sampled.append(current.last!) }
                result.append(sampled)
            } else { result.append(current) }
            current.removeAll(keepingCapacity: true)
        }
        for p in source {
            if valid(p) { current.append(p) }
            else { appendSegment() }
        }
        appendSegment()
        return result
    }
    private func updateAccessibility() {
        let side = shownLeft ? "左手" : "右手"
        let planned = state.planned.reduce(0){$0+(valid($1) ? 1:0)}
        let measured = state.measured.reduce(0){$0+(valid($1) ? 1:0)}
        setAccessibilityLabel("\(side)立体工作区。相对星芽本人，x 向外、y 向上、z 向前，每轴负一到一。计划 \(planned) 点，指尖实测 \(measured) 点。")
        toolTip = state.routeTitle.isEmpty ? nil : state.routeTitle
    }

    private func polygon(_ pts: [SIMD3<Float>], center: NSPoint, scale: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        guard let start = pts.first else { return p }
        p.move(to:point(start,center:center,scale:scale))
        for next in pts.dropFirst() { p.line(to:point(next,center:center,scale:scale)) }
        p.close()
        return p
    }
    private func projectedLine(_ a: SIMD3<Float>, _ b: SIMD3<Float>,
                               center: NSPoint, scale: CGFloat, color: NSColor, width: CGFloat = 1,
                               dash: [CGFloat]? = nil) {
        ReachInk.line(point(a,center:center,scale:scale),point(b,center:center,scale:scale),color,width:width,dash:dash)
    }
    private func arrow(_ a: NSPoint, _ b: NSPoint, color: NSColor) {
        ReachInk.line(a,b,color,width:1.35)
        let d = hypot(b.x-a.x,b.y-a.y)
        guard d > 0.1 else { return }
        let ux = (b.x-a.x)/d, uy = (b.y-a.y)/d
        let left = NSPoint(x:b.x-6*ux-3*uy,y:b.y-6*uy+3*ux)
        let right = NSPoint(x:b.x-6*ux+3*uy,y:b.y-6*uy-3*ux)
        ReachInk.line(b,left,color,width:1.35)
        ReachInk.line(b,right,color,width:1.35)
    }
    private func dot(_ p: NSPoint, radius: CGFloat, fill: NSColor?, edge: NSColor? = nil, width: CGFloat = 1) {
        let shape = NSBezierPath(ovalIn:NSRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2))
        if let fill { fill.setFill();shape.fill() }
        if let edge { edge.setStroke();shape.lineWidth=width;shape.stroke() }
    }

    override func draw(_ dirtyRect: NSRect) {
        ReachInk.card(bounds)
        let w = bounds.width
        ReachInk.text("立体工作区",in:NSRect(x:16,y:13,width:175,height:23),size:15.5,color:ReachInk.bright,weight:.semibold)
        let sideName=shownLeft ? "左手":"右手"
        let hand=state.pathLeft == nil ? "选定"+sideName :
            sideName+(state.phase == .practicing ? "试动":"路线")
        let badge = ReachInk.rounded(NSRect(x:w-111,y:12,width:95,height:25),12.5)
        ReachInk.rgb(0x253548).setFill();badge.fill()
        ReachInk.text(hand,in:NSRect(x:w-107,y:17,width:87,height:17),size:11.5,color:ReachInk.mint,weight:.medium,align:.center)
        let title = state.routeTitle.trimmingCharacters(in:.whitespacesAndNewlines)
        ReachInk.text(title.isEmpty ? "三维路线 · 归一化坐标" : title,
                      in:NSRect(x:16,y:40,width:w-32,height:19),size:12,color:ReachInk.muted)

        let graph = NSRect(x: 15,y: 61,width: w-30,height: bounds.height-106)
        let graphClip = ReachInk.rounded(graph, 11)
        ReachInk.rgb(0x12192A,alpha:0.85).setFill(); graphClip.fill()
        ReachInk.rgb(0x273149).setStroke(); graphClip.lineWidth=0.8; graphClip.stroke()
        NSGraphicsContext.saveGraphicsState()
        graphClip.addClip()
        // Center the cube with enough room for the little axis guide on the left.
        let center = NSPoint(x:graph.midX+19,y:graph.midY+1)
        let scale = min((graph.width-66)/3.46,(graph.height-16)/4)
        if scale > 0 {
            drawCube(center:center,scale:scale)
            drawPaths(center:center,scale:scale)
            drawAxisGuide(in:graph)
            drawLatest(in:graph)
            if state.planned.isEmpty && state.measured.isEmpty {
                let caption = state.learned ? "等待新路线" : (state.phase == .practicing ? "等待试动数据" : "等待第一次试练")
                let pill = ReachInk.rounded(NSRect(x:center.x-72,y:center.y-13,width:144,height:27),13)
                ReachInk.rgb(0x172136,alpha:0.94).setFill(); pill.fill()
                ReachInk.text(caption,in:NSRect(x:center.x-72,y:center.y-8,width:144,height:19),
                              size:12,color:ReachInk.muted,weight:.medium,align:.center)
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        // Line samples differ in stroke style as well as color.
        let ly = bounds.height-34
        ReachInk.line(NSPoint(x:18,y:ly+8),NSPoint(x:47,y:ly+8),ReachInk.pink,width:2,dash:[5,4])
        ReachInk.text("计划路线",in:NSRect(x:53,y:ly,width:92,height:18),size:11.5,color:ReachInk.muted,weight:.medium)
        ReachInk.line(NSPoint(x:153,y:ly+8),NSPoint(x:182,y:ly+8),ReachInk.mint.withAlphaComponent(0.23),width:6)
        ReachInk.line(NSPoint(x:153,y:ly+8),NSPoint(x:182,y:ly+8),ReachInk.mint,width:2.4)
        ReachInk.text("指尖实测",in:NSRect(x:188,y:ly,width:93,height:18),size:11.5,color:ReachInk.muted,weight:.medium)
        let invalid = state.planned.contains { !valid($0) } || state.measured.contains { !valid($0) }
        let foot = invalid ? "已略过无效坐标" : "x 同侧外 · y 上 · z 前"
        ReachInk.text(foot,in:NSRect(x:282,y:ly,width:w-298,height:18),size:11.2,
                      color:invalid ? ReachInk.pink : ReachInk.dim,align:.right)
    }

    private func drawCube(center: NSPoint, scale: CGFloat) {
        let floor = [SIMD3<Float>(-1,-1,-1),SIMD3<Float>(1,-1,-1),
                     SIMD3<Float>(1,-1,1),SIMD3<Float>(-1,-1,1)]
        let back = [SIMD3<Float>(-1,-1,-1),SIMD3<Float>(1,-1,-1),
                    SIMD3<Float>(1,1,-1),SIMD3<Float>(-1,1,-1)]
        let inner = [SIMD3<Float>(-1,-1,-1),SIMD3<Float>(-1,-1,1),
                     SIMD3<Float>(-1,1,1),SIMD3<Float>(-1,1,-1)]
        for (face,color) in [(back,ReachInk.rgb(0x27344B,alpha:0.36)),
                             (inner,ReachInk.rgb(0x29354B,alpha:0.30)),
                             (floor,ReachInk.rgb(0x24414A,alpha:0.38))] {
            color.setFill(); polygon(face,center:center,scale:scale).fill()
        }
        for a in [-0.5 as Float,0,0.5] {
            let grid = ReachInk.rgb(0x536985,alpha:a == 0 ? 0.42 : 0.24)
            projectedLine(SIMD3(a,-1,-1),SIMD3(a,-1,1),center:center,scale:scale,color:grid,width:0.7)
            projectedLine(SIMD3(-1,-1,a),SIMD3(1,-1,a),center:center,scale:scale,color:grid,width:0.7)
            projectedLine(SIMD3(a,-1,-1),SIMD3(a,1,-1),center:center,scale:scale,color:grid,width:0.65)
            projectedLine(SIMD3(-1,a,-1),SIMD3(1,a,-1),center:center,scale:scale,color:grid,width:0.65)
            projectedLine(SIMD3(-1,-1,a),SIMD3(-1,1,a),center:center,scale:scale,color:grid,width:0.65)
            projectedLine(SIMD3(-1,a,-1),SIMD3(-1,a,1),center:center,scale:scale,color:grid,width:0.65)
        }
        for y in [-1 as Float,1] {
            for z in [-1 as Float,1] {
                projectedLine(SIMD3(-1,y,z),SIMD3(1,y,z),center:center,scale:scale,
                              color:ReachInk.rgb(0x8799BA,alpha:z == -1 ? 0.55 : 0.68),width:1)
            }
            for x in [-1 as Float,1] {
                projectedLine(SIMD3(x,y,-1),SIMD3(x,y,1),center:center,scale:scale,
                              color:ReachInk.rgb(0x8799BA,alpha:x == -1 ? 0.55 : 0.68),width:1)
            }
        }
        for x in [-1 as Float,1] {
            for z in [-1 as Float,1] {
                projectedLine(SIMD3(x,-1,z),SIMD3(x,1,z),center:center,scale:scale,
                              color:ReachInk.rgb(0x8799BA,alpha:x == -1 && z == -1 ? 0.45 : 0.7),width:1)
            }
        }

        let origin = point(.zero,center:center,scale:scale)
        let axes: [(SIMD3<Float>,NSColor)] = [
            (SIMD3(1,0,0),ReachInk.lavender.withAlphaComponent(0.63)),
            (SIMD3(0,1,0),ReachInk.mint.withAlphaComponent(0.63)),
            (SIMD3(0,0,1),ReachInk.rgb(0xA6B7EC,alpha:0.7))
        ]
        for (a,color) in axes {
            projectedLine(-a,.zero,center:center,scale:scale,color:color.withAlphaComponent(0.30),width:0.8,dash:[3,4])
            arrow(origin,point(a,center:center,scale:scale),color:color)
        }
        dot(origin,radius:2.3,fill:ReachInk.rgb(0x92A4C1))
    }

    private func drawPaths(center: NSPoint, scale: CGFloat) {
        func path(_ points: [SIMD3<Float>]) -> NSBezierPath {
            let line = NSBezierPath()
            if let first=points.first {
                line.move(to:point(first,center:center,scale:scale))
                for p in points.dropFirst() { line.line(to:point(p,center:center,scale:scale)) }
            }
            line.lineCapStyle = .round; line.lineJoinStyle = .round
            return line
        }
        let plan = segments(state.planned)
        for segment in plan {
            let line = path(segment)
            line.lineWidth=2.7
            let d:[CGFloat] = [5,4]
            line.setLineDash(d,count:d.count,phase:0)
            ReachInk.pink.setStroke(); line.stroke()
            if let first=segment.first {
                dot(point(first,center:center,scale:scale),radius:3.4,
                    fill:ReachInk.rgb(0x182035),edge:ReachInk.pink,width:1.2)
            }
            if segment.count>2 && segment.count<=10 {
                for waypoint in segment.dropFirst().dropLast() {
                    dot(point(waypoint,center:center,scale:scale),radius:2.4,
                        fill:ReachInk.rgb(0x182035),edge:ReachInk.pink,width:1)
                }
            }
            if let last=segment.last {
                dot(point(last,center:center,scale:scale),radius:5,
                    fill:ReachInk.rgb(0x182035),edge:ReachInk.pink,width:1.4)
            }
        }
        for segment in segments(state.measured) {
            let line=path(segment)
            for (width,alpha) in [(9.0,0.055),(5.8,0.13),(3.6,0.24)] {
                line.lineWidth=width
                ReachInk.mint.withAlphaComponent(alpha).setStroke();line.stroke()
            }
            line.lineWidth=2.4
            ReachInk.mint.setStroke();line.stroke()
            if let first=segment.first {
                dot(point(first,center:center,scale:scale),radius:2.8,
                    fill:ReachInk.mint.withAlphaComponent(0.8))
            }
            if let last=segment.last {
                let end=point(last,center:center,scale:scale)
                dot(end,radius:8.2,fill:ReachInk.mint.withAlphaComponent(0.10))
                dot(end,radius:5.3,fill:ReachInk.mint.withAlphaComponent(0.26))
                dot(end,radius:3.1,fill:ReachInk.mint,edge:ReachInk.bright,width:0.7)
            }
        }
    }

    private func drawAxisGuide(in graph: NSRect) {
        let origin=NSPoint(x:graph.minX+57,y:graph.maxY-44)
        let size:CGFloat=23
        let sign:CGFloat=shownLeft ? -1:1
        let endX=NSPoint(x:origin.x+sign*0.866*size,y:origin.y+0.5*size)
        let endY=NSPoint(x:origin.x,y:origin.y-size)
        let endZ=NSPoint(x:origin.x-sign*0.866*size,y:origin.y+0.5*size)
        arrow(origin,endX,color:ReachInk.lavender)
        arrow(origin,endY,color:ReachInk.mint)
        arrow(origin,endZ,color:ReachInk.rgb(0xA6B7EC))
        dot(origin,radius:2.2,fill:ReachInk.muted)
        ReachInk.text("y 上",in:NSRect(x:endY.x-16,y:endY.y-17,width:36,height:16),size:10.5,color:ReachInk.mint,align:.center)
        let lx=NSRect(x:endX.x-19+(shownLeft ? -10:10),y:endX.y+4,width:38,height:16)
        let lz=NSRect(x:endZ.x-19+(shownLeft ? 10:-10),y:endZ.y+4,width:38,height:16)
        ReachInk.text("x 外",in:lx,size:10.5,color:ReachInk.lavender,align:.center)
        ReachInk.text("z 前",in:lz,size:10.5,color:ReachInk.rgb(0xA6B7EC),align:.center)
        ReachInk.text("相对星芽本人",in:NSRect(x:graph.minX+12,y:graph.minY+10,width:111,height:17),
                      size:10.8,color:ReachInk.muted,weight:.medium)
        ReachInk.text("每轴 −1…+1",in:NSRect(x:graph.minX+12,y:graph.minY+27,width:111,height:17),
                      size:10.5,color:ReachInk.dim,mono:true)
    }

    private func drawLatest(in graph:NSRect) {
        guard let latest=state.measured.last(where:{valid($0)}) else{return}
        let box=NSRect(x:graph.maxX-91,y:graph.minY+43,width:81,height:83)
        let border=ReachInk.rounded(box,9)
        ReachInk.rgb(0x1B2B3C,alpha:0.90).setFill();border.fill()
        ReachInk.rgb(0x34485A).setStroke();border.lineWidth=0.8;border.stroke()
        let lastValid=state.measured.last.map(valid) ?? false
        ReachInk.text(lastValid ? "末端实测":"有效末点",
                      in:NSRect(x:box.minX+9,y:box.minY+7,width:box.width-18,height:17),
                      size:10.3,color:ReachInk.mint,weight:.medium)
        let rows:[(String,Float,NSColor)]=[
            ("x",latest.x,ReachInk.lavender),("y",latest.y,ReachInk.mint),("z",latest.z,ReachInk.rgb(0xA6B7EC))]
        for (i,row) in rows.enumerated() {
            let y=box.minY+25+CGFloat(i)*17
            ReachInk.text(row.0,in:NSRect(x:box.minX+10,y:y,width:15,height:15),size:10.5,color:row.2,
                          weight:.medium,mono:true)
            let value=abs(row.1)<0.005 ? 0:row.1
            ReachInk.text(String(format:"%+.2f",Double(value)),
                in:NSRect(x:box.minX+25,y:y,width:box.width-34,height:15),size:11.2,color:ReachInk.bright,
                weight:.medium,align:.right,mono:true)
        }
    }
}

// MARK: - Measurements

private final class ReachMetricsView: NSView {
    var state = ReachRoomState() { didSet { needsDisplay = true; updateAccessibility() } }
    override var isFlipped: Bool { true }
    private var countText: String { String(max(0,state.trialCount)) }
    private var errorText: String {
        guard let error=state.errorMM,error.isFinite,error>=0 else{return "—"}
        if error>0 && error<0.01 {return "<0.01"}
        if error>=10_000 {return String(format:"%.2g",Double(error))}
        return String(format:"%.2f",Double(error))
    }
    private var hasError: Bool {
        guard let error=state.errorMM else{return false}
        return error.isFinite && error>=0
    }
    private func updateAccessibility() {
        let error=hasError ? errorText+" 毫米":"尚无实测"
        setAccessibilityLabel("随机试动 \(countText) 次；实测均方根误差 \(error)；"+(state.learned ? "已学会":"尚未学会"))
        toolTip = "试动 "+countText+" 次 · "+(hasError ? "均方根误差 "+errorText+" mm":"尚无实测误差")
    }
    private func sized(_ text:String, maxWidth:CGFloat, initial:CGFloat)->CGFloat {
        var size=initial
        while size>12 && (text as NSString).size(withAttributes:[
            .font:NSFont.monospacedDigitSystemFont(ofSize:size,weight:.semibold)
        ]).width>maxWidth {size-=1}
        return size
    }
    override func draw(_ dirtyRect:NSRect) {
        ReachInk.card(bounds)
        let w=bounds.width
        let inset:CGFloat=16
        ReachInk.text("本次学习",in:NSRect(x:inset,y:13,width:w-32,height:22),size:15.5,color:ReachInk.bright,weight:.semibold)
        ReachInk.text("随机试动次数",in:NSRect(x:inset,y:45,width:w-32,height:19),size:12.2,color:ReachInk.muted,weight:.medium)
        let big=sized(countText,maxWidth:w-32,initial:31)
        ReachInk.text(countText,in:NSRect(x:inset,y:65,width:w-32,height:40),size:big,color:ReachInk.bright,
                      weight:.semibold,mono:true)
        ReachInk.text("次 · 肩肘自由试动",in:NSRect(x:inset,y:107,width:w-32,height:17),size:11.5,color:ReachInk.dim)
        ReachInk.line(NSPoint(x:inset,y:134),NSPoint(x:w-inset,y:134),ReachInk.edge,width:1)

        ReachInk.text("实测均方根误差",in:NSRect(x:inset,y:148,width:w-32,height:19),size:12.2,color:ReachInk.muted,weight:.medium)
        let value=errorText
        let fs=sized(value,maxWidth:w-32,initial:28)
        ReachInk.text(value,in:NSRect(x:inset,y:172,width:w-32,height:37),size:fs,
                      color:hasError ? ReachInk.mint:ReachInk.dim,weight:.semibold,mono:true)
        ReachInk.text(hasError ? "mm · 指尖位置误差":"尚无实测数据",
                      in:NSRect(x:inset,y:210,width:w-32,height:18),size:11.5,color:ReachInk.dim)
        ReachInk.line(NSPoint(x:inset,y:239),NSPoint(x:w-inset,y:239),ReachInk.edge,width:1)

        let readiness:String, readinessColor:NSColor, detail:String
        switch state.phase {
        case .practicing:
            readiness="正在探索空间映射";readinessColor=ReachInk.lavender;detail="随机试动进行中"
        case .performing:
            readiness="正在跟踪指尖";readinessColor=ReachInk.mint;detail="可以随时停下"
        case .failed:
            readiness="本次未完成";readinessColor=ReachInk.pink;detail=state.learned ? "可重新出题":"重新试练"
        default:
            readiness=state.learned ? "可尝试新路线":"先学习空间映射"
            readinessColor=state.learned ? ReachInk.mint:ReachInk.lavender
            detail=state.learned ? "仅在你发出指令后尝试":"从头试练后再出题"
        }
        ReachInk.text(readiness,in:NSRect(x:inset,y:252,width:w-32,height:20),
                      size:12.4,color:readinessColor,weight:.semibold)
        if state.phase != .performing,let progress=state.progress,progress.isFinite {
            let p=CGFloat(max(0,min(1,progress)))
            let y=bounds.height-20
            ReachInk.rgb(0x30394F).setFill()
            ReachInk.rounded(NSRect(x:inset,y:y,width:w-32,height:5),2.5).fill()
            if p>0 {
                readinessColor.setFill()
                ReachInk.rounded(NSRect(x:inset,y:y,width:max(3,(w-32)*p),height:5),2.5).fill()
            }
            ReachInk.text(String(format:"学习进度 %.0f%%",Double(p*100)),
                          in:NSRect(x:inset,y:y-17,width:w-32,height:16),size:11.3,color:ReachInk.muted,mono:true)
        } else {
            ReachInk.text(detail,in:NSRect(x:inset,y:bounds.height-29,width:w-32,height:18),
                          size:11.2,color:ReachInk.dim)
        }
    }
}

// MARK: - Independent panel

final class ReachRoom: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    static let panelSize = NSSize(width:680,height:696)
    private let window: NSPanel
    private let root: ReachRootView
    private let title = NSTextField(labelWithString:"学会伸手")
    private let subtitle = NSTextField(labelWithString:"先试动学习肩肘和指尖的位置关系，再挑战没有练过的三维路线。")
    private let phaseBadge = ReachPhaseBadge()
    private let workspace = ReachWorkspaceView()
    private let metrics = ReachMetricsView()
    private let noticeView = ReachNoticeView()
    private let practice: ReachKey
    private let left: ReachKey
    private let right: ReachKey
    private let invent: ReachKey
    private let stop: ReachKey
    private let send: ReachKey
    private let save: ReachKey
    private let storageLabel=NSTextField(labelWithString:"")

    private let field = NSTextField()
    private(set) var voiceDraft:String?
    private let speechControl=NSButton(checkboxWithTitle:"语音直控路线",target:nil,action:nil)
    var directSpeech:Bool {speechControl.state == .on}
    func disableDirectSpeech(){speechControl.state = .off}
    @objc private func directPressed(){
        // A mode change never executes or approves an existing proposal.
        refreshControls()
    }
    /// Use only our own route field. Preserve a manual edit and any pending
    /// input-method composition even while the panel has keyboard focus.
    @discardableResult func offerVoiceDraft(_ text:String)->Bool{
        guard !text.isEmpty,text.utf8.count<=560,!state.phase.busy,
              field.stringValue.isEmpty || field.stringValue==voiceDraft else{return false}
        if let edit=field.currentEditor() as? NSTextView {
            guard !edit.hasMarkedText(),edit.string.isEmpty || edit.string==voiceDraft else{return false}
            edit.string=text
            edit.setSelectedRange(NSRange(location:(text as NSString).length,length:0))
        }
        field.stringValue=text;voiceDraft=text;refreshControls();return true
    }
    func clearVoiceDraft(){
        if let old=voiceDraft,field.stringValue==old {
            if let edit=field.currentEditor() as? NSTextView {
                if !edit.hasMarkedText() && edit.string==old {edit.string="";field.stringValue=""}
            }else {field.stringValue=""}
        }
        voiceDraft=nil;refreshControls()
    }
    private let fieldBorder = NSView()
    private let routeHint = NSTextField(labelWithString:"")
    private(set) var selectedLeft = false
    private(set) var state: ReachRoomState
    private var rendered=false
    var onAction: ((ReachRoomAction)->Void)?
    var onClose: (() -> Void)?
    var visible: Bool { window.isVisible }
    var reviewView: NSView { root }

    init(state: ReachRoomState = ReachRoomState(), onAction: ((ReachRoomAction)->Void)? = nil) {
        self.state = state
        self.onAction = onAction
        let size = Self.panelSize
        window=NSPanel(contentRect:NSRect(origin:.zero,size:size),
                       styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:false)
        root=ReachRootView(frame:NSRect(origin:.zero,size:size))
        practice=ReachKey("从头试练",symbol:"arrow.counterclockwise",frame:NSRect(x:24,y:474,width:145,height:40),tone:.mint)
        left=ReachKey("左手",frame:NSRect(x:240,y:477,width:56,height:34))
        right=ReachKey("右手",frame:NSRect(x:300,y:477,width:56,height:34))
        invent=ReachKey("自己出题",symbol:"sparkles",frame:NSRect(x:369,y:474,width:149,height:40),tone:.pink)
        stop=ReachKey("停下",symbol:"stop.circle",frame:NSRect(x:557,y:474,width:99,height:40),tone:.stop)
        send=ReachKey("发送路线",symbol:"arrow.up.right",frame:NSRect(x:548,y:550,width:108,height:42),tone:.mint)
        save=ReachKey("记住练习",symbol:"bookmark",frame:NSRect(x:548,y:653,width:108,height:31))
        super.init()
        configureWindow()
        configureViews()
        update(state)
    }

    private func configureWindow() {
        window.title="星芽 · 学会伸手"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent=true
        window.isMovableByWindowBackground=true
        window.hidesOnDeactivate=false
        window.isReleasedWhenClosed=false
        window.sharingType = .none
        window.backgroundColor=ReachInk.background
        window.appearance=NSAppearance(named:.darkAqua)
        window.level = .floating
        window.delegate=self
        window.contentView=root
        window.center()
    }
    private func configureViews() {
        @discardableResult func label(_ text:String,_ frame:NSRect,_ size:CGFloat,
                                      _ color:NSColor,_ weight:NSFont.Weight = .regular,
                                      using existing:NSTextField?=nil)->NSTextField {
            let f=existing ?? NSTextField(labelWithString:text)
            f.frame=frame;f.stringValue=text;f.textColor=color
            f.font = .systemFont(ofSize:size,weight:weight)
            f.lineBreakMode = .byTruncatingTail
            f.isSelectable=false
            root.addSubview(f)
            return f
        }
        label(title.stringValue,NSRect(x:24,y:30,width:380,height:34),25,ReachInk.bright,.semibold,using:title)
        label(subtitle.stringValue,NSRect(x:24,y:66,width:632,height:20),13,ReachInk.muted,using:subtitle)
        phaseBadge.frame=NSRect(x:535,y:34,width:121,height:31)
        phaseBadge.setAccessibilityElement(true);phaseBadge.setAccessibilityRole(.staticText)
        root.addSubview(phaseBadge)
        workspace.frame=NSRect(x:24,y:97,width:438,height:310)
        workspace.identifier=NSUserInterfaceItemIdentifier("reach-workspace")
        workspace.setAccessibilityElement(true);workspace.setAccessibilityRole(.group)
        root.addSubview(workspace)
        metrics.frame=NSRect(x:476,y:97,width:180,height:310)
        metrics.identifier=NSUserInterfaceItemIdentifier("reach-metrics")
        metrics.setAccessibilityElement(true);metrics.setAccessibilityRole(.group)
        root.addSubview(metrics)
        noticeView.frame=NSRect(x:24,y:418,width:632,height:43)
        noticeView.identifier=NSUserInterfaceItemIdentifier("reach-notice")
        noticeView.setAccessibilityElement(true);noticeView.setAccessibilityRole(.staticText)
        root.addSubview(noticeView)
        func key(_ button:ReachKey,_ id:String,_ action:Selector) {
            button.identifier=NSUserInterfaceItemIdentifier(id)
            button.target=self;button.action=action;root.addSubview(button)
        }
        key(practice,"reach-practice",#selector(practicePressed))
        practice.toolTip="重新在仿真骨架上探索肩肘的角度与指尖位置。"
        label("出题用手",NSRect(x:182,y:486,width:54,height:17),11.5,ReachInk.muted,.medium)
        key(left,"reach-left",#selector(leftPressed))
        key(right,"reach-right",#selector(rightPressed))
        left.setButtonType(.radio);right.setButtonType(.radio)
        left.setAccessibilityLabel("自己出题：左手")
        right.setAccessibilityLabel("自己出题：右手")
        key(invent,"reach-invent",#selector(inventPressed))
        invent.toolTip="用已学得的空间映射为选定的一只手规划一条新路线。"
        key(stop,"reach-stop",#selector(stopPressed))
        stop.keyEquivalent="\u{1b}";stop.keyEquivalentModifierMask=[]
        stop.toolTip="中止当前试练或正在执行的路线（Esc）。"

        label("自选路线",NSRect(x:24,y:529,width:157,height:22),14.3,ReachInk.bright,.semibold)
        label("",NSRect(x:333,y:531,width:323,height:18),11.8,ReachInk.dim,.medium,using:routeHint).alignment = .right
        fieldBorder.frame=NSRect(x:24,y:550,width:512,height:42)
        fieldBorder.wantsLayer=true
        fieldBorder.layer?.backgroundColor=ReachInk.rgb(0x1C2539).cgColor
        fieldBorder.layer?.borderColor=ReachInk.rgb(0x475571).cgColor
        fieldBorder.layer?.borderWidth=1
        fieldBorder.layer?.cornerRadius=10
        root.addSubview(fieldBorder)
        field.frame=NSRect(x:36,y:559,width:488,height:25)
        field.isBezeled=false;field.isBordered=false;field.drawsBackground=false
        field.isEditable=true;field.isSelectable=true;field.usesSingleLineMode=true
        field.focusRingType = .none
        field.textColor=ReachInk.bright
        field.font=NSFont.systemFont(ofSize:14,weight:.medium)
        field.cell?.isScrollable=true
        field.lineBreakMode = .byTruncatingTail
        field.placeholderAttributedString=NSAttributedString(string:"输入希望她走的路线…",
            attributes:[.font:NSFont.systemFont(ofSize:14),.foregroundColor:ReachInk.dim])
        field.identifier=NSUserInterfaceItemIdentifier("reach-route")
        field.setAccessibilityLabel("输入左手或右手的三维路线")
        field.setAccessibilityHelp("输入路线后按回车发送；已学习且空闲时可提交。")
        field.delegate=self;field.target=self;field.action=#selector(sendPressed)
        root.addSubview(field)
        key(send,"reach-send",#selector(sendPressed))
        send.keyEquivalent="\r";send.keyEquivalentModifierMask=[]
        send.toolTip="将文字原样送给本机路线后端（回车）。"
        label("例句   右手先向外，再向上，最后向前",
              NSRect(x:24,y:601,width:354,height:19),12.1,ReachInk.muted)
        label("           left hand from top left to bottom right",
              NSRect(x:24,y:622,width:354,height:18),12.1,ReachInk.muted)
        speechControl.frame=NSRect(x:386,y:599,width:268,height:22)
        speechControl.identifier=NSUserInterfaceItemIdentifier("reach-direct")
        speechControl.contentTintColor=ReachInk.mint
        speechControl.attributedTitle=NSAttributedString(string:"语音直控路线 · 仅本次运行",attributes:[
            .foregroundColor:ReachInk.bright,.font:NSFont.systemFont(ofSize:12.1,weight:.medium)])
        speechControl.target=self;speechControl.action=#selector(directPressed)
        speechControl.toolTip="已学会后，两路识别一致时，明确的路线指令可直接执行。疑问语调可能被听成命令。不会开启麦克风。"
        speechControl.setAccessibilityLabel("语音直接执行明确的空间路线，仅本次运行")
        root.addSubview(speechControl)
        label("问句也可能被听成命令",NSRect(x:407,y:622,width:244,height:18),11.4,ReachInk.muted)
        let separator=NSView(frame:NSRect(x:24,y:646,width:632,height:1))
        separator.wantsLayer=true;separator.layer?.backgroundColor=ReachInk.rgb(0x29334A).cgColor;root.addSubview(separator)
        label("",NSRect(x:24,y:652,width:512,height:18),11.4,ReachInk.muted,using:storageLabel)
        label("不会自动开启摄像头或麦克风。",
              NSRect(x:24,y:672,width:512,height:18),11.4,ReachInk.dim)
        key(save,"reach-save",#selector(savePressed))
        // Explicit keyboard order works even when the panel is shown again.
        let chain:[NSView]=[field,send,practice,left,right,invent,stop,speechControl,save]
        for i in chain.indices {chain[i].nextKeyView=chain[(i+1)%chain.count]}
        window.initialFirstResponder=field
    }

    func show(near anchor:NSRect? = nil) {
        if !visible,let anchor {
            let screen=NSScreen.screens.first{ $0.frame.intersects(anchor) } ?? NSScreen.main
            if let area=screen?.visibleFrame {
                let size=window.frame.size
                let preferred=anchor.midX<area.midX ? anchor.maxX+14:anchor.minX-size.width-14
                let x=max(area.minX,min(preferred,area.maxX-size.width))
                let y=max(area.minY,min(area.midY-size.height/2,area.maxY-size.height))
                window.setFrameOrigin(NSPoint(x:x,y:y))
            }
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        window.makeFirstResponder(field)
    }

    /// Host hide only. User close is separately signalled through onClose.
    func hide() { window.orderOut(nil);clearVoiceDraft() }

    func windowShouldClose(_ sender:NSWindow)->Bool {
        hide()
        onClose?()
        return false
    }

    func update(_ state:ReachRoomState) {
        let old=self.state
        let first = !rendered
        self.state=state
        rendered=true
        phaseBadge.phase=state.phase;phaseBadge.learned=state.learned
        workspace.state=state
        // Streaming positions frequently change while controls, text, and
        // counters stay the same. Keep their invalidation independent.
        if first || old.phase != state.phase || old.learned != state.learned ||
            old.trialCount != state.trialCount || old.errorMM != state.errorMM ||
            old.progress != state.progress {
            metrics.state=state
        }
        if first || old.phase != state.phase || old.learned != state.learned ||
            old.saved != state.saved || old.locked != state.locked {
            refreshControls()
        }
        if first || old.phase != state.phase || old.learned != state.learned || old.notice != state.notice {
            refreshNotice()
        }
    }

    private var canRoute:Bool { state.learned && !state.phase.busy }
    private var inputText:String { field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines) }
    private func refreshControls() {
        practice.isEnabled = !state.phase.busy
        practice.tone = state.learned ? .quiet:.mint
        left.isEnabled = !state.phase.busy
        right.isEnabled = !state.phase.busy
        left.tone=selectedLeft ? .selected:.quiet
        right.tone=selectedLeft ? .quiet:.selected
        left.state=selectedLeft ? .on:.off
        right.state=selectedLeft ? .off:.on
        invent.isEnabled=canRoute
        stop.isEnabled=state.phase.busy
        send.isEnabled=canRoute && !inputText.isEmpty
        save.isEnabled=canRoute && !state.saved && !state.locked
        save.title=state.saved ? "已记住":"记住练习"
        save.setAccessibilityLabel(save.title)
        save.toolTip=state.locked ? "练习存储不可用，现有资料不会被覆盖。":
            (state.saved ? "当前练习已记住。":"仅在点击后将当前练习资料留在本机，下次可用。")
        storageLabel.stringValue=state.locked ? "资料仅留在本机 · 当前无法保存练习。":
            (state.saved ? "本次练习已记住，下次可继续。":"资料仅留在本机；主动记住练习后，下次可用。")
        storageLabel.toolTip=storageLabel.stringValue
        routeHint.stringValue = state.phase.busy ? "当前任务结束后再发送" : (state.learned ? "按回车发送 · Return" : "先学会空间映射，即可试新路线")
        let draft=voiceDraft != nil && voiceDraft==field.stringValue
        send.title=draft ? "确认路线":"发送路线"
        send.setAccessibilityLabel(send.title)
        if draft && !state.phase.busy {
            routeHint.stringValue=state.learned ? "语音草稿 · 先核对手和方向":"语音草稿 · 请先从头试练"
        }
        field.toolTip=field.stringValue.isEmpty ? nil:field.stringValue
        for button in [practice,left,right,invent,stop,send,save] {button.needsDisplay=true}
    }
    private func refreshNotice() {
        if !state.notice.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            noticeView.message=state.notice
        } else {
            switch state.phase {
            case .practicing: noticeView.message="正在用肩肘的随机试动学习三维位置关系。可以随时停下。"
            case .performing: noticeView.message="正在尝试路线。粉色虚线是计划，薄荷色实线是食指的实测位置。"
            case .stopped: noticeView.message=state.learned ? "已停止。你可以重新出题或输入一条新路线。":"已停止试练。再次从头试练，准备好后就能走新路线。"
            case .failed: noticeView.message="本次任务未完成。请重新试练，或给出一条清楚、较短的路线。"
            default: noticeView.message=state.learned ? "已经学会空间映射。选一只手让我自己出题，或输入一条新路线。":"请先点「从头试练」。学会两手的空间映射后，就能尝试没有学过的路线。"
            }
        }
        noticeView.tint=state.phase == .failed ? ReachInk.pink : (state.learned || state.phase.busy ? ReachInk.mint:ReachInk.lavender)
    }

    func controlTextDidChange(_ obj:Notification) { voiceDraft=nil;refreshControls() }
    func controlTextDidBeginEditing(_ obj:Notification) {
        fieldBorder.layer?.borderColor=ReachInk.lavender.cgColor
    }
    func controlTextDidEndEditing(_ obj:Notification) {
        fieldBorder.layer?.borderColor=ReachInk.rgb(0x475571).cgColor
        refreshControls()
    }
    @objc private func practicePressed() {
        guard !state.phase.busy else{return}
        onAction?(.practice)
    }
    @objc private func inventPressed() {
        guard canRoute else {refreshNotice();return}
        onAction?(.invent(left:selectedLeft))
    }
    @objc private func stopPressed() {
        guard state.phase.busy else{return}
        onAction?(.stop)
    }
    @objc private func leftPressed() {
        guard !state.phase.busy else{return}
        selectedLeft=true;workspace.selectedLeft=true;refreshControls()
    }
    @objc private func rightPressed() {
        guard !state.phase.busy else{return}
        selectedLeft=false;workspace.selectedLeft=false;refreshControls()
    }
    @objc private func savePressed() {
        guard canRoute,!state.saved,!state.locked else{return}
        onAction?(.save)
    }
    @objc private func sendPressed() {
        guard canRoute else{refreshNotice();return}
        let text=field.stringValue
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
        // Do not parse, rename, or attach a hand selection to this text.
        // Reset only after the user's deliberate send; retaining it in the
        // backend is entirely the host's choice.
        field.stringValue="";voiceDraft=nil
        refreshControls()
        onAction?(.send(text))
    }
}
